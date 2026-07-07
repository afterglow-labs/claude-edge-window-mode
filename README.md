# Claude on Edge — window-mode patch

Unofficial workaround for [anthropics/claude-code#30873](https://github.com/anthropics/claude-code/issues/30873):
in Microsoft Edge, the **Claude in Chrome** extension's side panel closes every time you
switch or open a tab, killing your session and conversation history.

This patch makes the Claude toolbar icon open Claude in its **own persistent window**
instead of the side panel. The window survives tab switches, new tabs, and minimizing —
the session never disconnects.

![window mode](https://img.shields.io/badge/status-working%20on%20v1.0.79-brightgreen)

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

Tab activation isn't a user gesture, so the per-tab side panel model can't be rescued
from inside the extension. But the extension already ships a full **window mode**
(`sidepanel.html?mode=window`, used internally for scheduled tasks) with a storage-based
tab binding (`TARGET_TAB_ID`). The patch simply wires the toolbar icon to that existing
code path.

## Usage

```powershell
git clone https://github.com/afterglow-labs/claude-edge-window-mode
cd claude-edge-window-mode
./patch.ps1
```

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
| `-WindowWidth` / `-WindowHeight` | 500 × 768 | Popup window size |
| `-HideRiskBanner` | off | Suppress the persistent "HIGH RISK" banner in skip-permissions mode (see below) |
| `-Force` | off | Overwrite an existing output folder |

### `-HideRiskBanner` (optional)

When you run the extension in skip-all-permissions mode, it shows a persistent
**HIGH RISK** banner that eats vertical space and re-appears on every new session.
It is *not* a per-session danger classifier — it renders purely from a settings
check (`permissionMode === "skip_all_permission_checks" && !warningDismissed`), so
hiding it removes only the static nag, not any real-time safety signal. This flag is
**off by default**; a clone won't silently lose the warning unless you ask for it.
Only use it if you understand and accept what skip-permissions mode does.

## What the patch does

Three edits to `assets/service-worker.ts-<hash>.js`:

1. **Neutralizes the stock click handler** — the `chrome.action.onClicked.addListener(...)`
   registration is swapped for a no-op, leaving the original handler code untouched.
2. **Registers a window-mode handler** — on icon click, it stores the clicked tab as
   `TARGET_TAB_ID` (the same storage key the extension's scheduled-task window mode reads),
   adopts/creates the tab group like the stock flow, then opens
   `sidepanel.html?mode=window` in a popup window.
3. **Sets `openPanelOnActionClick: false`** defensively.

Minified identifier names change every release, so the script *discovers* them from the
code itself (the scheduled-task path contains a `setter(keys.TARGET_TAB_ID, tabId)` call
and the group manager's `findGroupByTab`). If discovery fails after an extension update,
the script says so — see [MANUAL.md](MANUAL.md) to patch by hand, and please open an issue.

## Bonus: parallel sessions

Each click on the Claude icon opens an independent window bound to the tab you clicked
from. You can run multiple Claude sessions against different tabs simultaneously —
something the side panel cannot do at all. (Don't point two windows at the same tab;
they will interfere with each other.)

## Known quirks

- **Ctrl+E / Cmd+E** still triggers the legacy side-panel path (it's a separate handler).
  Use the toolbar icon.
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
