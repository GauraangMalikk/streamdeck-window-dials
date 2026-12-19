'use strict';
// What the knobs and the key do, with no Stream Deck or Mac code in it. Part of streamdeck-window-dials (MIT license).
// Hammerspoon does the work (hammerspoon/window-dials.lua). This side opens its URLs and reads its one-line answers:
//   open(url)    opens a hammerspoon:// URL in the background
//   read(file)   the answer file's text, or '' if there is none yet
// so the tests can stand in for Hammerspoon.
const path = require('node:path');

const HOLD = 450; // ms: a longer push is a hold
const REST = 6000; // ms after the last action, the strip goes back to its hint
const COLOR = { pick: '#C9CED6', sent: '#4CD964', fill: '#64B5FF', back: '#64B5FF', error: '#FF9F0A' };
const NO_ANSWER = { app: 'No answer', status: 'Is Hammerspoon on?', kind: 'error', icon: '' };
const KNOBS = {
  window: { hs: 'wd-window', file: 'window.txt', wait: 1200, step: 'pick', title: 'Window', rest: ['Turn to pick', 'Push send · Hold fill'], empty: 'No window', shorten: true },
  tabs: { hs: 'wd-tabs', file: 'tabs.txt', wait: 2500, step: 'step', title: 'Tabs', rest: ['Turn to switch', 'Push: last tab'], empty: 'Tabs', shorten: false },
};

// "Microsoft Outlook" -> "Outlook", "Google Chrome" -> "Chrome": a name has about 130 px on the strip.
const shortName = (name) => String(name || '').replace(/^(Microsoft|Google|Adobe|Apple)\s+/, '').trim();
const url = (name, params) => `hammerspoon://${name}${Object.keys(params).length ? `?${Object.entries(params).map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&')}` : ''}`;
let counter = 0;
const newToken = () => `${Date.now().toString(36)}${(counter++).toString(36)}${Math.random().toString(36).slice(2, 6)}`;

/** options: open, read, dir, send, log, iconOf(file) -> data URI, glyph(kind) -> data URI, later, clear */
function attach({ open, read, dir, send, log = () => {}, iconOf = () => null, glyph = () => null, later = setTimeout, clear = clearTimeout }) {
  const contexts = new Map(); // context -> { kind, down, turned, held, hold }
  const strips = { window: { pending: 0, busy: false, rest: null }, tabs: { pending: 0, busy: false, rest: null } };
  const apps = { pending: 0, busy: false, commit: false };
  const titles = new Map();

  // Ask Hammerspoon and wait for its answer: { app, status, kind, icon }, the copy key's word, or null.
  async function ask(name, params, file, wait) {
    const token = newToken();
    await open(url(name, { ...params, token }));
    const at = Date.now(), where = path.join(dir, file);
    while (Date.now() - at < wait) {
      const text = read(where);
      if (text.startsWith(`${token}\t`)) { const [, app, status, kind, icon] = text.split('\t'); return { app, status, kind, icon }; }
      if (text.startsWith(`${token} `)) return text.slice(token.length + 1).trim();
      await new Promise((r) => later(r, 30));
    }
    return null;
  }

  function paint(kind, r) {
    const k = KNOBS[kind], st = strips[kind];
    const payload = r
      ? { title: k.title, app: { value: (k.shorten ? shortName(r.app) : String(r.app || '').trim()) || k.empty, color: '#FFFFFF' }, status: { value: r.status || '', color: COLOR[r.kind] || '#9DA3AB' } }
      : { title: k.title, app: { value: k.rest[0], color: '#FFFFFF' }, status: { value: k.rest[1], color: '#9DA3AB' } };
    const icon = (r && iconOf(r.icon)) || glyph(kind);
    if (icon) payload.icon = icon;
    for (const [context, c] of contexts) if (c.kind === kind) send({ event: 'setFeedback', context, payload });
    clear(st.rest);
    if (r) st.rest = later(() => paint(kind), REST);
  }

  // Turns that arrive while Hammerspoon is answering are added up and sent as one step.
  function turnStrip(kind, ticks) {
    const st = strips[kind], k = KNOBS[kind];
    st.pending += ticks;
    if (st.busy) return st.done;
    st.busy = true;
    st.done = (async () => {
      try {
        while (st.pending !== 0) {
          const n = st.pending;
          st.pending = 0;
          paint(kind, (await ask(k.hs, { action: k.step, step: n }, k.file, k.wait)) || NO_ANSWER);
        }
      } catch (e) { st.pending = 0; log(`${kind} failed: ${e.message}`); } finally { st.busy = false; }
    })();
    return st.done;
  }

  async function act(kind, action, extra = {}, context = null) {
    const k = KNOBS[kind];
    if (strips[kind].busy) await strips[kind].done; // a push right after a turn acts on what the turn picked
    try {
      const r = await ask(k.hs, { action, ...extra }, k.file, k.wait);
      paint(kind, r || NO_ANSWER);
      log(`${kind}: ${action}${r ? ` ${r.app}: ${r.status}` : ' (no answer)'}`);
    } catch (e) { log(`${kind} failed: ${e.message}`); if (context) send({ event: 'showAlert', context }); }
  }

  // Apps: like holding Command and pressing Tab. No answer to wait for.
  function turnApps(ticks) {
    apps.pending += ticks;
    if (apps.busy) return apps.done;
    apps.busy = true;
    apps.done = (async () => {
      try {
        while (apps.pending !== 0) {
          const n = apps.pending;
          apps.pending = 0;
          await open(url('wd-apps', { dir: n > 0 ? 'next' : 'prev', steps: Math.min(20, Math.abs(n)) }));
        }
        if (apps.commit) { apps.commit = false; await open(url('wd-apps', { dir: 'commit' })); }
      } catch (e) { apps.pending = 0; log(`apps failed: ${e.message}`); } finally { apps.busy = false; }
    })();
    return apps.done;
  }
  function commitApps() {
    if (apps.busy) { apps.commit = true; return apps.done; } // after the last turn lands
    return open(url('wd-apps', { dir: 'commit' })).catch((e) => log(`apps failed: ${e.message}`));
  }

  // Copy / Paste key: shows "Copied" or "Pasted" for a moment.
  function flash(context, title) {
    clear(titles.get(context));
    send({ event: 'setTitle', context, payload: { title, target: 0 } });
    titles.set(context, later(() => { titles.delete(context); send({ event: 'setTitle', context, payload: { title: '', target: 0 } }); }, 900));
  }
  async function copy(context, mode) {
    const what = await ask('wd-copy', { mode }, 'copy.txt', 1500).catch(() => null);
    log(`copy: ${what || 'no answer from Hammerspoon'}`);
    if (what === 'copied') flash(context, 'Copied');
    else if (what === 'pasted') flash(context, 'Pasted');
    else send({ event: 'showAlert', context });
  }

  return {
    show(context, kind) {
      contexts.set(context, { kind });
      if (KNOBS[kind]) paint(kind);
      else if (kind === 'apps') send({ event: 'setFeedback', context, payload: { title: 'Apps', app: { value: 'Turn to pick', color: '#FFFFFF' }, status: { value: 'Push to switch', color: '#9DA3AB' }, ...(glyph('apps') ? { icon: glyph('apps') } : {}) } });
    },
    hide(context) { const c = contexts.get(context); if (c) clear(c.hold); contexts.delete(context); },
    turn(context, ticks, pressed) {
      const c = contexts.get(context); if (!c) return null;
      if (pressed) { c.turned = true; clear(c.hold); }
      if (c.kind === 'apps') return turnApps(ticks);
      return KNOBS[c.kind] ? turnStrip(c.kind, ticks) : null;
    },
    down(context) {
      const c = contexts.get(context); if (!c) return;
      Object.assign(c, { down: true, turned: false, held: false });
      if (c.kind === 'window') c.hold = later(() => { c.held = true; act('window', 'fill', {}, context); }, HOLD);
      if (c.kind === 'copy') c.hold = later(() => { c.held = true; copy(context, 'paste'); }, HOLD);
    },
    up(context) {
      const c = contexts.get(context); if (!c || !c.down) return null;
      c.down = false; clear(c.hold);
      if (c.held || c.turned) return null; // the hold already acted; a turn while pushed is only a turn
      if (c.kind === 'window') return act('window', 'send', {}, context);
      if (c.kind === 'tabs') return act('tabs', 'push', {}, context);
      if (c.kind === 'apps') return commitApps();
      if (c.kind === 'copy') return copy(context, 'smart');
      return null;
    },
    tap(context) {
      const c = contexts.get(context); if (!c) return null;
      if (c.kind === 'window') return act('window', 'fill', {}, context);
      if (c.kind === 'tabs') return act('tabs', 'step', { step: 0 }, context); // only shows where you are
      if (c.kind === 'apps') return commitApps();
      return null;
    },
  };
}

module.exports = { attach, shortName, url, HOLD, KNOBS };
