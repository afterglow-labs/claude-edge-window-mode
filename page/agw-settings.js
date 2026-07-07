// Settings page for the "Claude on Edge" patch (anthropics/claude-code#30873).
// Reads/writes chrome.storage.local under the key `agwSettings`. The patched service
// worker reads the same key on each toolbar-icon click. No Anthropic code here.

const KEY = 'agwSettings';
const DEFAULTS = { mode: 'sidebar', windowWidth: 500, windowHeight: 768, hideRiskBanner: false };

const $ = (id) => document.getElementById(id);

function reflectModeState() {
  const mode = document.querySelector('input[name="mode"]:checked')?.value;
  // Window size only matters in window mode; dim it in sidebar mode.
  $('sizeRow').classList.toggle('dim', mode !== 'window');
}

async function load() {
  let stored = {};
  try {
    stored = (await chrome.storage.local.get(KEY))[KEY] || {};
  } catch (_e) { /* first run / no storage */ }
  const s = Object.assign({}, DEFAULTS, stored);

  const radio = document.querySelector(`input[name="mode"][value="${s.mode}"]`)
    || document.querySelector('input[name="mode"][value="window"]');
  radio.checked = true;
  $('w').value = s.windowWidth;
  $('h').value = s.windowHeight;
  $('hideBanner').checked = !!s.hideRiskBanner;
  reflectModeState();

  try {
    const v = chrome.runtime.getManifest().version;
    if (v) $('ver').textContent = '· v' + v;
  } catch (_e) { /* ignore */ }
}

function clamp(n, lo, hi, dflt) {
  n = parseInt(n, 10);
  if (isNaN(n)) return dflt;
  return Math.min(hi, Math.max(lo, n));
}

async function save() {
  const s = {
    mode: document.querySelector('input[name="mode"]:checked').value,
    windowWidth: clamp($('w').value, 200, 3000, 500),
    windowHeight: clamp($('h').value, 200, 3000, 768),
    hideRiskBanner: $('hideBanner').checked,
  };
  await chrome.storage.local.set({ [KEY]: s });
  // Normalize any clamped values back into the fields.
  $('w').value = s.windowWidth;
  $('h').value = s.windowHeight;
  const status = $('status');
  status.classList.add('show');
  setTimeout(() => status.classList.remove('show'), 1800);
}

document.querySelectorAll('input[name="mode"]').forEach((el) =>
  el.addEventListener('change', reflectModeState));
$('save').addEventListener('click', save);
load();
