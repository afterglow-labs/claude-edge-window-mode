<#
.SYNOPSIS
  Patches your own locally-obtained copy of the "Claude in Chrome" extension to fix
  the side panel closing on every tab switch in Microsoft Edge
  (anthropics/claude-code#30873). Two modes: window mode (default) and
  sidebar-persist (-SidebarPersist).

.DESCRIPTION
  The script downloads the current extension version from Google's official Chrome
  Web Store update endpoint (the same place your browser gets it), extracts it, and
  patches the service worker. Pick one of two fixes:

  WINDOW MODE (default): opens Claude in the extension's own built-in window mode
  (sidepanel.html?mode=window) bound to the clicked tab, instead of the side panel.
  Detached, always visible, and supports multiple parallel sessions on different
  tabs. Uses the TARGET_TAB_ID storage path the extension already ships for its
  scheduled-task window mode.

  SIDEBAR-PERSIST MODE (-SidebarPersist): keeps the native docked side panel but
  enables it globally (removes the per-tab tabId key from setOptions) so Edge stops
  closing it on tab switch. The session stays bound to the tab it was opened on.

  This repository contains no Anthropic code. The script modifies a copy that YOU
  obtain, on YOUR machine, for your own use.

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
  Size of the Claude popup window in window mode. Default 500x768. Ignored with
  -SidebarPersist.

.PARAMETER SettingsPage
  Build the runtime settings-page variant: adds a settings page (reachable by
  right-clicking the Claude icon) that toggles window vs. docked side panel, window
  size, and the HIGH RISK banner live, storing prefs in chrome.storage.local. Requires
  running from a full clone (uses page\agw-settings.*). Makes -SidebarPersist and
  -HideRiskBanner runtime-configurable instead of baked in at patch time.

.PARAMETER SidebarPersist
  Use sidebar-persist mode instead of window mode: keep the native docked side panel
  but stop Edge from closing it on tab switch.

.PARAMETER HideRiskBanner
  Suppress the persistent "HIGH RISK" banner shown in skip-all-permissions mode.
  Off by default. See README.

.PARAMETER TameAgentIndicator
  Quiet the auto/agentic-mode indicator: make the side-panel border and page glow
  border transparent, and tint the "Act without asking" label amber as a subtle cue.
  Off by default; composes with any mode. See README.

.PARAMETER Force
  Overwrite an existing output folder.

.EXAMPLE
  ./patch.ps1
  ./patch.ps1 -SidebarPersist
  ./patch.ps1 -SettingsPage
  ./patch.ps1 -SettingsPage -TameAgentIndicator
  ./patch.ps1 -SourcePath "C:\path\to\extracted\extension"
  ./patch.ps1 -WindowWidth 560 -WindowHeight 900 -HideRiskBanner -Force
#>
[CmdletBinding()]
param(
    [string]$SourcePath,
    [string]$OutputPath,
    [int]$WindowWidth = 500,
    [int]$WindowHeight = 768,
    [switch]$SettingsPage,
    [switch]$SidebarPersist,
    [switch]$HideRiskBanner,
    [switch]$TameAgentIndicator,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$ExtensionId = 'fcoeoabgfenejglbffodgkkbkcdhcgfn'
$Marker = if ($SettingsPage) { 'AGW_SETTINGS' } elseif ($SidebarPersist) { 'AGW_SIDEBAR_PERSIST' } else { 'AGW_EDGE_WINDOW_MODE' }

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

    if ($SettingsPage) {
        # --- Settings-page mode: runtime-configurable window/sidebar + options UI -
        # Adds a settings page (right-click the Claude icon) whose prefs live in
        # chrome.storage.local ("agwSettings"). A unified action handler reads them on
        # each click and opens Claude as a window or a persistent (globally-enabled)
        # side panel. The HIGH RISK banner obeys an agwHideBanner URL param, so the
        # toggle is race-free (no async storage read before the sync render check).

        # Discover minified aliases (same sources as window mode).
        $m = [regex]::Match($sw, 'await\s+([A-Za-z_$][\w$]*)\(([A-Za-z_$][\w$]*)\.TARGET_TAB_ID\s*,')
        if (-not $m.Success) { $m = [regex]::Match($sw, '([A-Za-z_$][\w$]*)\(([A-Za-z_$][\w$]*)\.TARGET_TAB_ID\s*,') }
        if (-not $m.Success) { Fail "Could not find the TARGET_TAB_ID setter call in the service worker." }
        $setter = $m.Groups[1].Value
        $keys = $m.Groups[2].Value
        Write-Host "Discovered aliases: storage setter '$setter', keys namespace '$keys'"

        $groupAlias = $null
        $gm = [regex]::Matches($sw, '([A-Za-z_$][\w$]*)\.findGroupByTab') |
            ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        if (@($gm).Count -eq 1) {
            $groupAlias = @($gm)[0]
            Write-Host "Discovered aliases: tab-group manager '$groupAlias'"
        }
        else {
            Write-Host "WARNING: tab-group manager not uniquely identified; tab-grouping skipped (cosmetic)." -ForegroundColor Yellow
        }

        # The settings page files must sit next to patch.ps1.
        $pgHtml = Join-Path $PSScriptRoot 'page\agw-settings.html'
        $pgJs = Join-Path $PSScriptRoot 'page\agw-settings.js'
        if (-not (Test-Path $pgHtml) -or -not (Test-Path $pgJs)) {
            Fail "Settings page files not found (expected page\agw-settings.html and page\agw-settings.js next to patch.ps1). Run from a full clone of the repo."
        }

        # Neutralize the stock action-click handler; we register our own unified one.
        $needle = 'chrome.action.onClicked.addListener('
        $cnt = ([regex]::Matches($sw, [regex]::Escape($needle))).Count
        if ($cnt -lt 1) { Fail "Could not find chrome.action.onClicked.addListener in the service worker." }
        $sw = $sw.Replace($needle, '((__agwOriginalHandler)=>{})(')

        $grp = ''
        if ($groupAlias) {
            $grp = 'try{await GRP.initialize(!0);var __g=await GRP.findGroupByTab(__t);if(__g){if(__g.isUnmanaged&&GRP.adoptOrphanedGroup){try{await GRP.adoptOrphanedGroup(__t,__g.chromeGroupId)}catch(_e){}}}else{try{await GRP.createGroup(__t)}catch(_e){}}}catch(_e){}'.Replace('GRP', $groupAlias)
        }

        $payload = @'

/*__MARKER__ v2 - settings-page patch for Microsoft Edge (anthropics/claude-code#30873).
  Applied locally by patch.ps1. Adds a runtime settings page (right-click the Claude
  icon) toggling window vs. persistent side panel, window size, and the HIGH RISK
  banner. Prefs live in chrome.storage.local under "agwSettings". The click handler is
  SYNCHRONOUS: sidePanel.open() must run inside the user gesture, and awaiting storage
  first would consume the gesture. So the mode/size/banner are cached in memory and
  refreshed via storage.onChanged. Default mode is the docked side panel.*/
try{if(chrome.sidePanel&&chrome.sidePanel.setPanelBehavior){chrome.sidePanel.setPanelBehavior({openPanelOnActionClick:!1}).catch(function(){})}}catch(_e){}
var __agwMode="sidebar",__agwBanner=!1,__agwW=500,__agwH=768;
function __agwLoad(){try{chrome.storage.local.get("agwSettings").then(function(r){var s=r.agwSettings||{};__agwMode=(s.mode==="window")?"window":"sidebar";__agwBanner=!!s.hideRiskBanner;__agwW=s.windowWidth||500;__agwH=s.windowHeight||768}).catch(function(){})}catch(_e){}}
__agwLoad();
try{chrome.runtime.onStartup.addListener(__agwLoad)}catch(_e){}
try{chrome.storage.onChanged.addListener(function(__c,__a){if(__a==="local"&&__c&&__c.agwSettings)__agwLoad()})}catch(_e){}
async function __agwGroup(__t){__GROUPING__}
chrome.action.onClicked.addListener(function(__tab){
  var __t=__tab&&__tab.id; if(!__t) return;
  var __bf=__agwBanner?"&agwHideBanner=1":"";
  if(__agwMode==="sidebar"){
    try{chrome.sidePanel.setOptions({path:"sidepanel.html?tabId="+encodeURIComponent(__t)+__bf,enabled:!0});chrome.sidePanel.open({tabId:__t})}catch(__e){console.error("[claude-edge-window-mode]",__e)}
    Promise.resolve().then(function(){return __agwGroup(__t)}).catch(function(){});
  }else{
    (async function(){try{await __agwGroup(__t);await __SETTER__(__KEYS__.TARGET_TAB_ID,__t);await chrome.windows.create({url:chrome.runtime.getURL("sidepanel.html?mode=window"+__bf),type:"popup",width:__agwW,height:__agwH,focused:!0})}catch(__e){console.error("[claude-edge-window-mode]",__e)}})();
  }
});
function __agwMenu(){try{chrome.contextMenus.removeAll(function(){chrome.contextMenus.create({id:"agw-settings",title:"Claude on Edge settings",contexts:["action"]})})}catch(_e){}}
try{chrome.runtime.onInstalled.addListener(__agwMenu)}catch(_e){}
try{chrome.runtime.onStartup.addListener(__agwMenu)}catch(_e){}
__agwMenu();
try{chrome.contextMenus.onClicked.addListener(function(__i){if(__i.menuItemId==="agw-settings"){chrome.tabs.create({url:chrome.runtime.getURL("agw-settings.html")})}})}catch(_e){}
'@
        $payload = $payload.Replace('__MARKER__', $Marker).Replace('__GROUPING__', $grp).Replace('__SETTER__', $setter).Replace('__KEYS__', $keys)
        $sw = $sw + $payload
        [IO.File]::WriteAllText($swPath, $sw)

        # Copy the settings page into the extension root.
        Copy-Item $pgHtml (Join-Path $OutputPath 'agw-settings.html') -Force
        Copy-Item $pgJs (Join-Path $OutputPath 'agw-settings.js') -Force
        Write-Host "Added agw-settings.html + agw-settings.js"

        # Add the contextMenus permission to the manifest.
        $mfPath = Join-Path $OutputPath 'manifest.json'
        $mf = [IO.File]::ReadAllText($mfPath)
        if ($mf -notmatch '"contextMenus"') {
            $mf2 = [regex]::Replace($mf, '("permissions"\s*:\s*\[\s*)', '${1}"contextMenus", ', 1)
            if ($mf2 -eq $mf) { Fail "Could not add the contextMenus permission to manifest.json." }
            [IO.File]::WriteAllText($mfPath, $mf2)
            Write-Host "Added contextMenus permission to manifest.json"
        }

        # Wire the HIGH RISK banner to the agwHideBanner URL param (race-free toggle).
        $spFiles = @(Get-ChildItem (Join-Path $OutputPath 'assets') -Filter 'sidepanel-*.js')
        if ($spFiles.Count -eq 1) {
            $spPath = $spFiles[0].FullName
            $sp = [IO.File]::ReadAllText($spPath)
            $anchor = 'if("highRisk"==='
            $hits = ([regex]::Matches($sp, [regex]::Escape($anchor))).Count
            if ($hits -eq 1) {
                $sp = $sp.Replace($anchor, 'if(!new URLSearchParams(location.search).has("agwHideBanner")/*AGW_HIDE_RISK*/&&"highRisk"===')
                [IO.File]::WriteAllText($spPath, $sp)
                Write-Host "Wired the HIGH RISK banner to the settings toggle."
            }
            elseif ($hits -eq 0) {
                Write-Host "No HIGH RISK banner in this version (removed upstream around 1.0.80); banner toggle is inactive, nothing to hide."
            }
            else {
                Write-Host "WARNING: banner anchor matched $hits times (expected 1); banner toggle left inactive." -ForegroundColor Yellow
            }
        }
        else {
            Write-Host "WARNING: sidepanel bundle not found; banner toggle inactive." -ForegroundColor Yellow
        }
    }
    elseif ($SidebarPersist) {
        # --- Sidebar-persist mode (alternative to the default window mode) -------
        # Edge closes the side panel on tab switch because the extension enables it
        # per-tab:
        #   chrome.sidePanel.setOptions({tabId:X, path:`sidepanel.html?tabId=${X}`, enabled:true})
        # Dropping the tabId KEY (while keeping tabId inside the path string) enables
        # the panel GLOBALLY, so every tab has it enabled and Edge never lands on a
        # disabled tab -> the panel stays open. The session stays bound to the tab it
        # was opened on via the path's ?tabId=, so the conversation is not lost.
        $rx = [regex]'chrome\.sidePanel\.setOptions\(\{\s*tabId\s*:\s*[A-Za-z_$][\w$]*\s*,\s*path\s*:'
        $hits = $rx.Matches($sw).Count
        if ($hits -lt 1) {
            Fail "Could not find a per-tab sidePanel.setOptions({tabId,path,...}) call to globalize. See MANUAL.md."
        }
        $sw = $rx.Replace($sw, 'chrome.sidePanel.setOptions({path:')
        Write-Host "Globalized $hits per-tab side-panel setOptions call(s)."
        $sw = $sw + "`n/*$Marker v1 - sidebar-persist patch for Microsoft Edge (anthropics/claude-code#30873)." +
            " Side panel enabled globally (tabId key removed from setOptions) so it survives tab" +
            " switches; session stays bound to its original tab via the path's ?tabId=.*/`n"
        [IO.File]::WriteAllText($swPath, $sw)
    }
    else {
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
    }

    # --- 6b. Optionally hide the HIGH RISK banner (sidepanel) --------------------
    # That banner is not a per-session danger classifier — it renders purely from
    #   if ("skip_all_permission_checks" === permissionMode && !warningDismissed)
    # i.e. a settings boolean. This makes the render branch dead so it never shows.
    if ($HideRiskBanner -and -not $SettingsPage) {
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

    # --- 6c. Optionally tame the auto-mode agent indicator ----------------------
    # In "Act without asking" (skip_all_permission_checks) mode the extension draws
    # a pulsing full-window glow border on the controlled page (agent-visual-indicator)
    # and shows the mode label in the sidepanel. This:
    #   (a) hides the glow border via an injected `display:none !important` style, and
    #   (b) tints the "Act without asking" label amber as a quieter cue.
    # The stop button and phantom cursor (different element ids) are left intact.
    if ($TameAgentIndicator) {
        # (a) Hide the glow border. A static !important rule beats the indicator's
        #     inline `style.display=""`, so it never shows regardless of internals.
        $aviFiles = @(Get-ChildItem (Join-Path $OutputPath 'assets') -Filter 'agent-visual-indicator*.js')
        if ($aviFiles.Count -ne 1) {
            Write-Host "WARNING: expected one assets\agent-visual-indicator*.js, found $($aviFiles.Count); skipping border hide." -ForegroundColor Yellow
        }
        else {
            $aviPath = $aviFiles[0].FullName
            $avi = [IO.File]::ReadAllText($aviPath)
            if ($avi.Contains('AGW_HIDE_BORDER')) {
                Write-Host "Agent glow border already hidden."
            }
            else {
                # Belt-and-suspenders: (1) set display:none directly on the glow-border
                # element's own inline cssText (the show-code only touches opacity, so this
                # sticks and doesn't depend on any cascade), and (2) also inject a global
                # !important style as a backstop. Targets only the outer container (the
                # trailing "," after the id distinguishes it from ...-glow-border-inner);
                # hiding the parent hides the inner box-shadow too.
                $avi = [regex]::Replace($avi, '("claude-agent-glow-border",)(\w[\w$]*)(\.style\.cssText=")', '${1}${2}${3}display:none;')
                $inject = '/*AGW_HIDE_BORDER*/(function(){try{var s=document.createElement("style");s.textContent="#claude-agent-glow-border,#claude-agent-glow-border-inner{display:none !important}";(document.head||document.documentElement||document).appendChild(s)}catch(_e){}})();'
                [IO.File]::WriteAllText($aviPath, $inject + $avi)
                Write-Host "Agent glow border hidden (agent-visual-indicator)." -ForegroundColor Green
            }
        }

        # (b) Tint the "Act without asking" label amber. Discover the minified jsx
        #     runtime var and the label assignment, then wrap the formatMessage call
        #     in a styled <span>. Warn-and-skip (never fail) if the shape changed.
        $spFiles2 = @(Get-ChildItem (Join-Path $OutputPath 'assets') -Filter 'sidepanel-*.js')
        if ($spFiles2.Count -ne 1) {
            Write-Host "WARNING: expected one assets\sidepanel-*.js, found $($spFiles2.Count); skipping label tint." -ForegroundColor Yellow
        }
        else {
            $spPath2 = $spFiles2[0].FullName
            $sp2 = [IO.File]::ReadAllText($spPath2)
            $spChanged = $false

            # (b1) Neutralize the auto-mode side-panel border. When "isActive" the panel
            #      draws a yellow (#F7CE46) solid border plus a dark (#31290E) dashed
            #      marching-ants overlay around itself. Both colors are used only here, so
            #      making them transparent removes the border with zero structural change.
            if ($sp2.Contains('border:"2px solid #F7CE46"')) {
                $sp2 = $sp2.Replace('border:"2px solid #F7CE46"', 'border:"2px solid transparent"')
                $sp2 = $sp2.Replace('strokeColor:"#31290E"', 'strokeColor:"transparent"')
                $spChanged = $true
                Write-Host "Auto-mode side-panel border neutralized (sidepanel)." -ForegroundColor Green
            }
            else {
                Write-Host "Auto-mode side-panel border already neutralized (or shape changed)."
            }

            # (b2) Tint the "Act without asking" label amber as the quieter cue.
            if ($sp2.Contains('AGW_TAME_LABEL')) {
                Write-Host "'Act without asking' label already tinted."
            }
            else {
                $jsxM = [regex]::Match($sp2, '([A-Za-z_$][\w$]*)\.jsx\("span",\{className:"text-xs"')
                $lblM = [regex]::Match($sp2, '([A-Za-z_$][\w$]*)=([A-Za-z_$][\w$]*)\.formatMessage\(\{defaultMessage:"Act without asking",id:"([^"]*)"\}\)')
                if (-not $jsxM.Success -or -not $lblM.Success) {
                    Write-Host "WARNING: could not locate the 'Act without asking' label/jsx anchors; skipping label tint. See MANUAL.md." -ForegroundColor Yellow
                }
                else {
                    $jsx = $jsxM.Groups[1].Value
                    $lvar = $lblM.Groups[1].Value
                    $ivar = $lblM.Groups[2].Value
                    $mid = $lblM.Groups[3].Value
                    $orig = "$lvar=$ivar.formatMessage({defaultMessage:`"Act without asking`",id:`"$mid`"})"
                    $repl = "$lvar=$jsx.jsx(`"span`",{className:`"AGW_TAME_LABEL`",style:{color:`"#E0A82E`"},children:$ivar.formatMessage({defaultMessage:`"Act without asking`",id:`"$mid`"})})"
                    if (-not $sp2.Contains($orig)) {
                        Write-Host "WARNING: 'Act without asking' assignment shape changed; skipping label tint. See MANUAL.md." -ForegroundColor Yellow
                    }
                    else {
                        $sp2 = $sp2.Replace($orig, $repl)
                        $spChanged = $true
                        Write-Host "'Act without asking' label tinted amber (sidepanel)." -ForegroundColor Green
                    }
                }
            }

            if ($spChanged) { [IO.File]::WriteAllText($spPath2, $sp2) }
        }
    }

    # --- 7. Done ------------------------------------------------------------------

    Write-Host ""
    Write-Host "Patched successfully." -ForegroundColor Green
    Write-Host ""
    Write-Host "  Extension version : $version"
    Write-Host "  Mode              : $(if ($SettingsPage) { 'settings-page' } elseif ($SidebarPersist) { 'sidebar-persist' } else { 'window' })"
    if ($TameAgentIndicator) { Write-Host "  Agent indicator   : tamed (glow border hidden, 'Act without asking' amber)" }
    Write-Host "  Load-unpacked dir : $OutputPath"
    Write-Host ""
    Write-Host "Next steps in Edge:"
    Write-Host "  1. Open edge://extensions and enable Developer mode."
    Write-Host "  2. Disable (or remove) the store-installed Claude extension."
    Write-Host "  3. Click 'Load unpacked' and select the folder above."
    if ($SettingsPage) {
        Write-Host "  4. Click the Claude icon to open Claude; RIGHT-click it and choose"
        Write-Host "     'Claude on Edge settings' to switch window / docked-panel modes anytime."
    }
    elseif ($SidebarPersist) {
        Write-Host "  4. Click the Claude toolbar icon: the side panel opens and now stays open"
        Write-Host "     across tab switches and new tabs (it stays bound to its original tab)."
    }
    else {
        Write-Host "  4. Click the Claude toolbar icon on any tab: Claude opens in its own window."
        Write-Host ""
        Write-Host "Tip: PowerToys 'Always On Top' (Win+Ctrl+T) keeps the Claude window visible."
    }
}
finally {
    if (Test-Path $workDir) { Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue }
}
