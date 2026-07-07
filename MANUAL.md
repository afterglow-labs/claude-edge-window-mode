# Patching by hand

Use this when `patch.ps1` fails alias discovery after an extension update, or if you
just want to understand the patch. All edits go in `assets/service-worker.ts-<hash>.js`
of your extracted copy (delete the `_metadata/` folder from the copy first — it's the
store's integrity data and blocks loading edited files).

The bundle is minified to one line; a formatter (Prettier, Notepad++ JSTool, etc.)
makes it readable. Formatting doesn't affect behavior.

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

- Open the service worker console from `edge://extensions` (the "service worker" link)
  and look for `[claude-edge-window-mode]` errors.
- `sidePanel.open() may only be called in response to a user gesture` — you edited the
  wrong handler; the stock side-panel path is still registered.
- Window opens but shows "no tab connected" — the `TARGET_TAB_ID` write isn't happening;
  re-check the setter/namespace aliases from step 1.
