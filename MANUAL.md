# Patching by hand

Use this when `patch.ps1` fails alias discovery after an extension update, or if you
just want to understand the patch. All edits go in `assets/service-worker.ts-<hash>.js`
of your extracted copy (delete the `_metadata/` folder from the copy first — it's the
store's integrity data and blocks loading edited files).

The bundle is minified to one line; a formatter (Prettier, Notepad++ JSTool, etc.)
makes it readable. Formatting doesn't affect behavior.

There are two independent fixes; apply **one**. Sidebar-persist is a single edit and is
the easier one to do by hand.

---

# Sidebar-persist mode (one edit)

Keep the native docked side panel but stop Edge from closing it on tab switch.

Search for `sidePanel.setOptions(`. You'll find one or more per-tab enable calls (v1.0.79
has two):

```js
chrome.sidePanel.setOptions({tabId:t,path:`sidepanel.html?tabId=${encodeURIComponent(t)}`,enabled:!0})
```

Delete the `tabId:<var>,` part from **each** such call so the panel is enabled globally
instead of per-tab — but leave `?tabId=` inside the path string alone:

```js
chrome.sidePanel.setOptions({path:`sidepanel.html?tabId=${encodeURIComponent(t)}`,enabled:!0})
```

Leave the matching `chrome.sidePanel.open({tabId:t})` calls untouched. That's the entire
fix: every tab now has the panel enabled, so Edge never closes it on switch, and the
`?tabId=` in the path keeps the session bound to its tab. Nothing else changes.

---

# Window mode

## 1. Find the minified aliases

Identifier names change every release. Recover them from the scheduled-task window-mode
path, which already exists in the shipped code. Search for `TARGET_TAB_ID` — you'll find
something like (v1.0.79 shown):

```js
await C.initialize(!0);await C.createGroup(r.id);await y(I.TARGET_TAB_ID,r.id),...
chrome.runtime.getURL(`sidepanel.html?mode=window&sessionId=...`)
```

From that one spot:

| Role | v1.0.79 name | How to spot it |
|---|---|---|
| storage setter | `y` | called as `y(I.TARGET_TAB_ID, tabId)` |
| storage keys namespace | `I` | owns `.TARGET_TAB_ID` |
| tab-group manager | `C` | has `.initialize`, `.createGroup`, `.findGroupByTab` |

## 2. Neutralize the stock click handler

Search for `chrome.action.onClicked.addListener(`. Depending on the version the handler
is a named function (`K` in 1.0.68, `z` in 1.0.71) or inline (1.0.79):

```js
chrome.action.onClicked.addListener(async function(e){const t=e.id;if(!t)return;await at(t)})
```

Replace only the registration call, leaving the handler expression intact:

```js
((__ignored)=>{})(async function(e){const t=e.id;if(!t)return;await at(t)})
```

This works for named handlers too: `((__ignored)=>{})(K)`.

## 3. Append the window-mode handler

At the very end of the file, append (substituting `y`, `I`, `C` with the names you found
in step 1):

```js
try{if(chrome.sidePanel&&chrome.sidePanel.setPanelBehavior){chrome.sidePanel.setPanelBehavior({openPanelOnActionClick:!1}).catch(function(){})}}catch(_e){}
chrome.action.onClicked.addListener(async function(tab){
  var tabId = tab && tab.id;
  if (!tabId) return;
  try {
    // optional but nice: keep the extension's tab-grouping behavior
    try {
      await C.initialize(!0);
      var g = await C.findGroupByTab(tabId);
      if (g) {
        if (g.isUnmanaged && C.adoptOrphanedGroup) { try { await C.adoptOrphanedGroup(tabId, g.chromeGroupId) } catch(_e) {} }
      } else {
        try { await C.createGroup(tabId) } catch(_e) {}
      }
    } catch(_e) {}
    await y(I.TARGET_TAB_ID, tabId);
    await chrome.windows.create({
      url: chrome.runtime.getURL("sidepanel.html?mode=window"),
      type: "popup", width: 500, height: 768, focused: true
    });
  } catch(err) { console.error("[claude-edge-window-mode] failed:", err) }
});
```

Function-style `import` declarations are hoisted in ES modules, so appended code can use
the module's imported aliases directly.

Why this works: in window mode the sidepanel resolves its target tab from storage when
the `?tabId=` URL param is absent — in the sidepanel bundle you can find:

```js
const s=e.get("tabId");let r;if(s)r=parseInt(s);else if("window"===e.get("mode")){const e=await b(k.TARGET_TAB_ID);e&&(r=e)}
```

## 4. Load it

`edge://extensions` → Developer mode → disable the store Claude → **Load unpacked** →
select your patched folder. Click the Claude icon: a persistent window opens, bound to
the tab you clicked from.

## Sanity checks if something breaks

- **Sidebar-persist:** panel still closes on tab switch → you missed one `setOptions` call
  (v1.0.79 has two), or you removed `tabId` from the *path* instead of just the options
  object. The path must still contain `?tabId=`.
- Open the service worker console from `edge://extensions` (the "service worker" link)
  and look for `[claude-edge-window-mode]` errors.
- `sidePanel.open() may only be called in response to a user gesture` — you edited the
  wrong handler; the stock side-panel path is still registered.
- Window opens but shows "no tab connected" — the `TARGET_TAB_ID` write isn't happening;
  re-check the setter/namespace aliases from step 1.

---

# Settings-page mode

This one is really a script job — it adds two files (`agw-settings.html` + `agw-settings.js`),
a `contextMenus` manifest permission, a unified click handler, and a context-menu item,
which is impractical to do by hand. Run `./patch.ps1 -SettingsPage` from a full clone.

In short it: neutralizes the stock click handler; appends a handler that reads `agwSettings`
from `chrome.storage.local` and opens a window (`sidepanel.html?mode=window`) or a global
side panel (`setOptions({path, enabled})` + `open`) per the stored `mode`; adds a
`contextMenus` item that opens `agw-settings.html`; and inserts `"contextMenus"` into the
manifest `permissions`. The HIGH RISK banner (removed upstream ~v1.0.80) is gated on an
`agwHideBanner` URL param when present. See the `if ($SettingsPage)` block in `patch.ps1`
for the exact injected code.

---

# Taming the agent indicator (`-TameAgentIndicator`)

Two independent edits, both easy by hand:

**Side-panel border** (in `assets/sidepanel-*.js`): find the auto-mode border, drawn as

```js
style:{border:"2px solid #F7CE46",borderRadius:"16px",boxSizing:"border-box"}   // yellow solid
...strokeColor:"#31290E"...                                                      // dashed marching-ants
```

Change `#F7CE46` and `#31290E` to `transparent`. Both colors are used only here, so the
border disappears with no structural change.

**Page glow border** (in `assets/agent-visual-indicator*.js`): the content script appends
`#claude-agent-glow-border` to `document.body`. Either prepend a hide style, or add
`display:none;` to the front of that element's `.style.cssText` (the show-code only sets
`opacity`, so it sticks).

**Amber label** (optional, in `assets/sidepanel-*.js`): wrap the "Act without asking"
`formatMessage(...)` in a coloured span so a subtle cue remains, e.g.
`r=jsx("span",{style:{color:"#E0A82E"},children:i.formatMessage({...})})` — using whatever
the minified jsx/intl vars are next to it.
