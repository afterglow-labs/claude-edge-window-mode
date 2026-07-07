<#
.SYNOPSIS
  Patches your own locally-obtained copy of the "Claude in Chrome" extension so it
  opens in a persistent popup window instead of the per-tab side panel that
  Microsoft Edge closes on every tab switch (anthropics/claude-code#30873).

.DESCRIPTION
  By default the script downloads the current extension version from Google's
  official Chrome Web Store update endpoint (the same place your browser gets it),
  extracts it, and applies three small edits to the service worker:

    1. Neutralizes the existing action-icon click handler.
    2. Registers a new handler that opens the extension's own built-in window
       mode (sidepanel.html?mode=window) bound to the clicked tab.
    3. Disables openPanelOnActionClick defensively.

  The window-mode code path and its TARGET_TAB_ID storage fallback already exist
  in the shipped extension (used internally for scheduled tasks); this patch just
  wires the action icon to it. No functionality is added that Anthropic didn't ship.

  This repository contains no Anthropic code. The script modifies a copy that YOU
  obtain, on YOUR machine, for your own use.

.PARAMETER SourcePath
  Use an already-extracted extension folder (must contain manifest.json) instead
  of downloading from the Web Store.

.PARAMETER OutputPath
  Where the patched, load-unpacked-ready copy is written.
  Default: %LOCALAPPDATA%\claude-edge-window-mode\<version>

.PARAMETER WindowWidth
.PARAMETER WindowHeight
  Size of the Claude popup window. Default 500x768.

.PARAMETER Force
  Overwrite an existing output folder.

.EXAMPLE
  ./patch.ps1
  ./patch.ps1 -SourcePath "C:\path\to\extracted\extension"
  ./patch.ps1 -WindowWidth 560 -WindowHeight 900 -Force
#>
[CmdletBinding()]
param(
    [string]$SourcePath,
    [string]$OutputPath,
    [int]$WindowWidth = 500,
    [int]$WindowHeight = 768,
    [switch]$HideRiskBanner,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$ExtensionId = 'fcoeoabgfenejglbffodgkkbkcdhcgfn'
$Marker = 'AGW_EDGE_WINDOW_MODE'

function Fail($msg) {
    Write-Host ""
    Write-Host "ERROR: $msg" -ForegroundColor Red
    Write-Host "The extension internals likely changed in a new release."
    Write-Host "See MANUAL.md for how to apply the patch by hand, and please open an issue."
    exit 1
}

function Extract-Crx([string]$CrxFile, [string]$Dest) {
    # CRX3 = protobuf header followed by a plain ZIP; find the ZIP magic and extract.
    $bytes = [IO.File]::ReadAllBytes($CrxFile)
    $zipStart = -1
    $limit = [Math]::Min($bytes.Length - 4, 10000)
    for ($i = 0; $i -lt $limit; $i++) {
        if ($bytes[$i] -eq 0x50 -and $bytes[$i + 1] -eq 0x4B -and $bytes[$i + 2] -eq 0x03 -and $bytes[$i + 3] -eq 0x04) {
            $zipStart = $i
            break
        }
    }
    if ($zipStart -lt 0) { Fail "Downloaded file does not contain a ZIP payload (not a valid CRX?)." }
    $zipFile = "$CrxFile.zip"
    [IO.File]::WriteAllBytes($zipFile, $bytes[$zipStart..($bytes.Length - 1)])
    Expand-Archive -Path $zipFile -DestinationPath $Dest -Force
    Remove-Item $zipFile -Force
}

# --- 1. Obtain the extension ---------------------------------------------------

$workDir = Join-Path ([IO.Path]::GetTempPath()) "claude-edge-window-mode-$(Get-Random)"
New-Item -ItemType Directory -Path $workDir -Force | Out-Null

try {
    if ($SourcePath) {
        if (-not (Test-Path (Join-Path $SourcePath 'manifest.json'))) {
            Fail "No manifest.json found in -SourcePath '$SourcePath'."
        }
        $extracted = $SourcePath
        Write-Host "Using local source: $SourcePath"
    }
    else {
        $url = "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=137.0.0.0&acceptformat=crx3&x=id%3D$ExtensionId%26uc"
        Write-Host "Downloading current extension from the Chrome Web Store update service..."
        $crx = Join-Path $workDir 'claude.crx'
        Invoke-WebRequest -Uri $url -OutFile $crx -MaximumRedirection 5 | Out-Null
        $extracted = Join-Path $workDir 'extracted'
        Extract-Crx $crx $extracted
    }

    $manifest = Get-Content (Join-Path $extracted 'manifest.json') -Raw | ConvertFrom-Json
    $version = $manifest.version
    Write-Host "Extension version: $version"

    # --- 2. Copy to output ------------------------------------------------------

    if (-not $OutputPath) {
        $OutputPath = Join-Path $env:LOCALAPPDATA "claude-edge-window-mode\$version"
    }
    if (Test-Path $OutputPath) {
        if (-not $Force) { Fail "Output folder already exists: $OutputPath  (use -Force to overwrite)" }
        Remove-Item $OutputPath -Recurse -Force
    }
    New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null
    Copy-Item -Path (Join-Path $extracted '*') -Destination $OutputPath -Recurse -Force

    # _metadata is the store's integrity data; unpacked extensions must not have it.
    $metaDir = Join-Path $OutputPath '_metadata'
    if (Test-Path $metaDir) { Remove-Item $metaDir -Recurse -Force }

    # --- 3. Locate the service worker bundle ------------------------------------

    $swFiles = @(Get-ChildItem (Join-Path $OutputPath 'assets') -Filter 'service-worker*.js')
    if ($swFiles.Count -ne 1) { Fail "Expected exactly one assets\service-worker*.js, found $($swFiles.Count)." }
    $swPath = $swFiles[0].FullName
    $sw = [IO.File]::ReadAllText($swPath)
    Write-Host "Service worker: assets\$($swFiles[0].Name)"

    if ($sw.Contains($Marker)) {
        Write-Host "Already patched. Nothing to do." -ForegroundColor Green
        Write-Host "Load-unpacked folder: $OutputPath"
        exit 0
    }

    # --- 4. Discover minified aliases -------------------------------------------
    # The scheduled-task code path already does exactly what we need:
    #   await y(I.TARGET_TAB_ID, tabId)   -> y = storage setter, I = keys namespace
    #   C.initialize / C.findGroupByTab   -> C = tab-group manager
    # Letters change every release, so recover them from the code itself.

    $m = [regex]::Match($sw, 'await\s+([A-Za-z_$][\w$]*)\(([A-Za-z_$][\w$]*)\.TARGET_TAB_ID\s*,')
    if (-not $m.Success) {
        $m = [regex]::Match($sw, '([A-Za-z_$][\w$]*)\(([A-Za-z_$][\w$]*)\.TARGET_TAB_ID\s*,')
    }
    if (-not $m.Success) { Fail "Could not find the TARGET_TAB_ID setter call in the service worker." }
    $setter = $m.Groups[1].Value
    $keys = $m.Groups[2].Value
    Write-Host "Discovered aliases: storage setter '$setter', keys namespace '$keys'"

    $groupAlias = $null
    $groupMatches = [regex]::Matches($sw, '([A-Za-z_$][\w$]*)\.findGroupByTab') |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    if (@($groupMatches).Count -eq 1) {
        $groupAlias = @($groupMatches)[0]
        Write-Host "Discovered aliases: tab-group manager '$groupAlias'"
    }
    else {
        Write-Host "WARNING: could not uniquely identify the tab-group manager; skipping tab-grouping (cosmetic only)." -ForegroundColor Yellow
    }

    # --- 5. Neutralize the original action-click handler ------------------------
    # Swap the registration target: addListener(handler) becomes a no-op arrow IIFE
    # that swallows the original handler expression untouched (works for both named
    # and inline handlers). Our replacement handler is registered in the appended code.

    $needle = 'chrome.action.onClicked.addListener('
    $count = ([regex]::Matches($sw, [regex]::Escape($needle))).Count
    if ($count -lt 1) { Fail "Could not find chrome.action.onClicked.addListener in the service worker." }
    if ($count -gt 1) { Write-Host "WARNING: $count onClicked registrations found; neutralizing all of them." -ForegroundColor Yellow }
    $sw = $sw.Replace($needle, '((__agwOriginalHandler)=>{})(')

    # --- 6. Append the window-mode handler ---------------------------------------

    $grouping = ''
    if ($groupAlias) {
        $grouping = 'try{await __AGW_GRP__.initialize(!0);var __agwG=await __AGW_GRP__.findGroupByTab(__agwTabId);if(__agwG){if(__agwG.isUnmanaged&&__AGW_GRP__.adoptOrphanedGroup){try{await __AGW_GRP__.adoptOrphanedGroup(__agwTabId,__agwG.chromeGroupId)}catch(_e){}}}else{try{await __AGW_GRP__.createGroup(__agwTabId)}catch(_e){}}}catch(_e){}'
        $grouping = $grouping.Replace('__AGW_GRP__', $groupAlias)
    }

    $payload = @'

/*__MARKER__ v1 — window-mode patch for Microsoft Edge (anthropics/claude-code#30873).
  Applied locally by patch.ps1. Opens Claude in the extension's own built-in window
  mode instead of the per-tab side panel that Edge closes on tab switch.*/
try{if(chrome.sidePanel&&chrome.sidePanel.setPanelBehavior){chrome.sidePanel.setPanelBehavior({openPanelOnActionClick:!1}).catch(function(){})}}catch(_e){}
chrome.action.onClicked.addListener(async function(__agwTab){var __agwTabId=__agwTab&&__agwTab.id;if(!__agwTabId)return;try{__GROUPING__
await __SETTER__(__KEYS__.TARGET_TAB_ID,__agwTabId);await chrome.windows.create({url:chrome.runtime.getURL("sidepanel.html?mode=window"),type:"popup",width:__WIDTH__,height:__HEIGHT__,focused:!0})}catch(__agwErr){console.error("[claude-edge-window-mode] failed to open window:",__agwErr)}});
'@
    $payload = $payload.Replace('__MARKER__', $Marker)
    $payload = $payload.Replace('__GROUPING__', $grouping)
    $payload = $payload.Replace('__SETTER__', $setter)
    $payload = $payload.Replace('__KEYS__', $keys)
    $payload = $payload.Replace('__WIDTH__', [string]$WindowWidth)
    $payload = $payload.Replace('__HEIGHT__', [string]$WindowHeight)

    $sw = $sw + $payload
    [IO.File]::WriteAllText($swPath, $sw)

    # --- 6b. Optionally hide the HIGH RISK banner (sidepanel) --------------------
    # That banner is not a per-session danger classifier — it renders purely from
    #   if ("skip_all_permission_checks" === permissionMode && !warningDismissed)
    # i.e. a settings boolean. This makes the render branch dead so it never shows.
    if ($HideRiskBanner) {
        $spFiles = @(Get-ChildItem (Join-Path $OutputPath 'assets') -Filter 'sidepanel-*.js')
        if ($spFiles.Count -ne 1) {
            Write-Host "WARNING: expected one assets\sidepanel-*.js, found $($spFiles.Count); skipping -HideRiskBanner." -ForegroundColor Yellow
        }
        else {
            $spPath = $spFiles[0].FullName
            $sp = [IO.File]::ReadAllText($spPath)
            if ($sp.Contains('AGW_HIDE_RISK')) {
                Write-Host "HIGH RISK banner already hidden."
            }
            else {
                $anchor = 'if("highRisk"==='
                $hits = ([regex]::Matches($sp, [regex]::Escape($anchor))).Count
                if ($hits -ne 1) {
                    Write-Host "WARNING: risk-banner anchor matched $hits times (expected 1); skipping to avoid breakage. See MANUAL.md." -ForegroundColor Yellow
                }
                else {
                    $sp = $sp.Replace($anchor, 'if(!1/*AGW_HIDE_RISK*/&&"highRisk"===')
                    [IO.File]::WriteAllText($spPath, $sp)
                    Write-Host "HIGH RISK banner hidden (sidepanel)." -ForegroundColor Green
                }
            }
        }
    }

    # --- 7. Done ------------------------------------------------------------------

    Write-Host ""
    Write-Host "Patched successfully." -ForegroundColor Green
    Write-Host ""
    Write-Host "  Extension version : $version"
    Write-Host "  Load-unpacked dir : $OutputPath"
    Write-Host ""
    Write-Host "Next steps in Edge:"
    Write-Host "  1. Open edge://extensions and enable Developer mode."
    Write-Host "  2. Disable (or remove) the store-installed Claude extension."
    Write-Host "  3. Click 'Load unpacked' and select the folder above."
    Write-Host "  4. Click the Claude toolbar icon on any tab: Claude opens in its own window."
    Write-Host ""
    Write-Host "Tip: PowerToys 'Always On Top' (Win+Ctrl+T) keeps the Claude window visible."
}
finally {
    if (Test-Path $workDir) { Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue }
}
