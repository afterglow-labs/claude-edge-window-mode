# Claude on Edge — tab-switch fix

Unofficial workaround for [anthropics/claude-code#30873](https://github.com/anthropics/claude-code/issues/30873):
in Microsoft Edge, the **Claude in Chrome** extension's side panel closes every time you
switch or open a tab, killing your session and conversation history.

The patcher offers three fixes — the first two are static (chosen at patch time); the
third adds a UI to switch between them:

- **Window mode (default):** the toolbar icon opens Claude in its own persistent
  window instead of the side panel. Detached, always visible, survives tab switches and
  minimize, and lets you run multiple sessions on different tabs at once.
- **Sidebar-persist mode (`-SidebarPersist`):** keeps the native docked side panel but
  stops Edge from closing it on tab switch. The session stays bound to the tab you opened
  it on.
- **Settings page (`-SettingsPage`):** adds a small settings page — reachable by
  right-clicking the Claude icon — that switches between the two modes live, sets the
  window size, and toggles the legacy HIGH RISK banner. Patch once, change your mind in
  the UI.

<p align="center"><img src="docs/settings-page.png" alt="Claude on Edge settings page" width="380"></p>

![status](https://img.shields.io/badge/status-working%20on%20v1.0.80-brightgreen)

## Why a patch instead of a PR

The extension is closed-source (the `anthropics/claude-code` repo hosts issues and docs,
not the extension code), so there is nothing to send a pull request against. This script
modifies a copy of the extension that **you** obtain on **your own machine** — this
repository contains no Anthropic code.

## Why the "obvious" fix doesn't work

The issue thread suggests re-opening the panel from a `tabs.onActivated` listener.
Edge (and Chrome) hard-block that:

```
Error: `sidePanel.open()` may only be called in response to a user gesture.
```

Tab activation isn't a user gesture, so you can't *re-open* the panel on switch. Two
things do work, though — the patcher's two modes:

- **Sidebar-persist:** the panel closes on switch only because the extension enables it
  *per-tab* (`setOptions({tabId, path, enabled})`). Enabling it **globally** instead —
  dropping the `tabId` key while keeping `tabId` inside the `path` — means every tab has
  the panel enabled, so Edge never closes it. No re-opening, no user gesture needed. (The
  earlier thinking that this needs a full sidepanel rewrite was wrong: only the `tabId`
  *key* in the `setOptions` call is dropped, not the `?tabId=` in the URL, so the panel
  code still finds its tab.)
- **Window mode:** the extension already ships a full window mode
  (`sidepanel.html?mode=window`, used internally for scheduled tasks) with a storage-based
  tab binding (`TARGET_TAB_ID`). The patch wires the toolbar icon to that existing path.

## Usage

```powershell
git clone https://github.com/afterglow-labs/claude-edge-window-mode
cd claude-edge-window-mode
./patch.ps1
```

Add `-SidebarPersist` for the docked-panel fix instead of a window: `./patch.ps1 -SidebarPersist`.
Or `-SettingsPage` for a UI that switches modes on the fly (right-click the Claude icon
after loading): `./patch.ps1 -SettingsPage`. Append `-TameAgentIndicator` to any of these
to quiet the auto-mode border down to just an amber "Act without asking" label, e.g.
`./patch.ps1 -SettingsPage -TameAgentIndicator`.

The script:

1. Downloads the current extension version from Google's official Chrome Web Store
   update endpoint (same source your browser uses). Use `-SourcePath <dir>` to patch
   an already-extracted copy instead.
2. Extracts it and applies the patch to the service worker.
3. Writes a ready-to-load folder to `%LOCALAPPDATA%\claude-edge-window-mode\<version>`.

Then in Edge:

1. Open `edge://extensions` and enable **Developer mode**.
2. **Disable** (or remove) the store-installed Claude extension.
3. Click **Load unpacked** and select the folder the script printed.
4. Click the Claude toolbar icon on any tab — Claude opens in its own window.

Sign in and connect as usual. Tip: [PowerToys](https://learn.microsoft.com/en-us/windows/powertoys/)
**Always On Top** (Win+Ctrl+T) keeps the Claude window pinned above the browser.

### Options

| Parameter | Default | Description |
|---|---|---|
| `-SourcePath` | (download) | Patch a local extracted extension folder instead of downloading |
| `-OutputPath` | `%LOCALAPPDATA%\claude-edge-window-mode\<version>` | Where to write the patched copy |
| `-SidebarPersist` | off (window mode) | Use sidebar-persist mode instead of window mode |
| `-SettingsPage` | off | Build the runtime settings-page variant (UI to switch modes live) |
| `-WindowWidth` / `-WindowHeight` | 500 × 768 | Popup window size (window mode only) |
| `-HideRiskBanner` | off | Suppress the persistent "HIGH RISK" banner in skip-permissions mode (see below) |
| `-TameAgentIndicator` | off | Hide the auto-mode indicator border and tint the "Act without asking" label amber (see below) |
| `-Force` | off | Overwrite an existing output folder |

### `-HideRiskBanner` (optional)

When you run the extension in skip-all-permissions mode, it shows a persistent
**HIGH RISK** banner that eats vertical space and re-appears on every new session.
It is *not* a per-session danger classifier — it renders purely from a settings
check (`permissionMode === "skip_all_permission_checks" && !warningDismissed`), so
hiding it removes only the static nag, not any real-time safety signal. This flag is
**off by default**; a clone won't silently lose the warning unless you ask for it.
Only use it if you understand and accept what skip-permissions mode does.

### `-TameAgentIndicator` (optional)

In "Act without asking" (auto/agentic) mode the extension frames the side panel in a
pulsing yellow + dashed marching-ants border, and draws a matching glow border on the
controlled web page. This flag quiets that down to a single subtle cue: it makes the
side-panel and page borders transparent, and tints the **"Act without asking"** toggle
label amber so you can still tell auto mode is on at a glance. The Stop button and
cursor indicator are left intact. Like `-HideRiskBanner`, it's **off by default** and
composes with any mode (`-SettingsPage`, `-SidebarPersist`, or window). The border
edits are anchored on the two indicator colors (`#F7CE46` / `#31290E`) and the label
edit discovers the minified React vars, so both survive version bumps; if a future
release changes the shape, the script warns and skips rather than breaking the build.

## What the patch does

All edits are to `assets/service-worker.ts-<hash>.js`.

**Window mode (default):**

1. **Neutralizes the stock click handler** — the `chrome.action.onClicked.addListener(...)`
   registration is swapped for a no-op, leaving the original handler code untouched.
2. **Registers a window-mode handler** — on icon click, it stores the clicked tab as
   `TARGET_TAB_ID` (the same storage key the extension's scheduled-task window mode reads),
   adopts/creates the tab group like the stock flow, then opens
   `sidepanel.html?mode=window` in a popup window.
3. **Sets `openPanelOnActionClick: false`** defensively.

Minified identifier names change every release, so the script *discovers* them from the
code itself (the scheduled-task path contains a `setter(keys.TARGET_TAB_ID, tabId)` call
and the group manager's `findGroupByTab`).

**Sidebar-persist mode (`-SidebarPersist`):**

A single change: every per-tab `sidePanel.setOptions({tabId, path, enabled})` becomes a
global `sidePanel.setOptions({path, enabled})` — the `tabId` key is dropped, the `?tabId=`
in the path is kept. The stock click handler is left untouched. That's the whole fix.

**Settings-page mode (`-SettingsPage`):**

Adds `agw-settings.html` + `agw-settings.js` (our files), a `contextMenus` permission, and
a context-menu item on the Claude icon that opens the page. The stock click handler is
neutralized and replaced by a unified one that reads `agwSettings` from
`chrome.storage.local` on each click and opens a window *or* a globally-enabled side panel
accordingly. Window size comes from the stored prefs; the HIGH RISK banner is gated on an
`agwHideBanner` URL param (race-free). Note: **Anthropic removed the HIGH RISK banner
upstream around v1.0.80**, so on current versions that toggle is a no-op (the patcher tells
you) — it stays for older versions.

If discovery/anchors fail after an extension update, the script says so — see
[MANUAL.md](MANUAL.md) to patch by hand, and please open an issue.

## Bonus: parallel sessions (window mode)

In window mode, each click on the Claude icon opens an independent window bound to the
tab you clicked from. You can run multiple Claude sessions against different tabs
simultaneously — something the side panel cannot do at all. (Don't point two windows at
the same tab; they will interfere with each other.)

## Known quirks

- **Sidebar-persist mode** keeps the panel pinned to the tab you opened it on; it does not
  *follow* the active tab. (Following would need a larger sidepanel patch.) Opening the
  panel from a different tab re-binds it to that tab.
- **Window mode:** **Ctrl+E / Cmd+E** still triggers the legacy side-panel path (it's a
  separate handler). Use the toolbar icon.
- Unpacked extensions don't auto-update. When Anthropic ships a new version, re-run
  `./patch.ps1` and reload.
- Edge shows the usual "disable developer mode extensions" nag for unpacked extensions.

## If Anthropic fixes it upstream

If a future release keeps the panel open across tab switches in Edge (or exposes window
mode as a setting — please do, it's a two-line change on your side!), test the stock
store version first and retire this patch.

## Legal

- This repo contains **only** this script and documentation (MIT licensed). It does not
  contain, and will never contain, any Anthropic code or assets.
- The script downloads the extension from Google's official update endpoint to your
  machine and modifies your local copy for personal use / interoperability.
- Not affiliated with or endorsed by Anthropic. Use at your own risk. Anthropic's
  [consumer terms](https://www.anthropic.com/legal/consumer-terms) still govern your use
  of Claude itself.
