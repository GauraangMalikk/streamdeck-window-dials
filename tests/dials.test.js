'use strict';
// The knobs and the key, with a stand-in for Hammerspoon: it answers in the same file, in the same format.
// No window, tab, app or clipboard is touched. Run: node --test tests/dials.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const D = require(path.join(__dirname, '..', 'plugin', 'com.gauraangmalik.windowdials.sdPlugin', 'bin', 'dials.js'));

function rig(answer = () => null) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'wd-'));
  const opened = [], sent = [];
  const open = async (url) => {
    opened.push(url);
    const u = new URL(url), name = u.hostname, p = Object.fromEntries(u.searchParams);
    const a = answer(name, p);
    if (a == null) return;
    const file = { 'wd-window': 'window.txt', 'wd-tabs': 'tabs.txt', 'wd-copy': 'copy.txt' }[name];
    const text = typeof a === 'string' ? `${p.token} ${a}` : [p.token, a.app, a.status, a.kind, a.icon || ''].join('\t');
    setTimeout(() => fs.writeFileSync(path.join(dir, file), text), 5); // Hammerspoon answers a moment later
  };
  const read = (file) => { try { return fs.readFileSync(file, 'utf8'); } catch { return ''; } };
  const dials = D.attach({ open, read, dir, send: (m) => sent.push(m) });
  return { dials, opened, sent, feedback: () => sent.filter((m) => m.event === 'setFeedback').map((m) => m.payload) };
}
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

test('URLs: parameters are encoded', () => {
  assert.equal(D.url('wd-tabs', { action: 'step', step: -2 }), 'hammerspoon://wd-tabs?action=step&step=-2');
  assert.equal(D.url('wd-apps', { dir: 'commit' }), 'hammerspoon://wd-apps?dir=commit');
  assert.equal(D.url('x', { a: 'b&c' }), 'hammerspoon://x?a=b%26c');
});

test('names are shortened for the strip', () => {
  assert.equal(D.shortName('Microsoft Outlook'), 'Outlook');
  assert.equal(D.shortName('Google Chrome'), 'Chrome');
  assert.equal(D.shortName('Notes'), 'Notes');
});

test('the strips start with a hint', () => {
  const r = rig();
  r.dials.show('w', 'window'); r.dials.show('t', 'tabs'); r.dials.show('a', 'apps');
  assert.deepEqual(r.feedback().map((p) => p.app.value), ['Turn to pick', 'Turn to switch', 'Turn to pick']);
});

test('window: a turn picks, and the strip shows the answer', async () => {
  const r = rig((name, p) => (name === 'wd-window' && p.action === 'pick' ? { app: 'Microsoft Word', status: `Picked 2/5 · Laptop`, kind: 'pick' } : null));
  r.dials.show('w', 'window');
  await r.dials.turn('w', 1);
  const last = r.feedback().at(-1);
  assert.equal(last.app.value, 'Word');
  assert.equal(last.status.value, 'Picked 2/5 · Laptop');
  assert.match(r.opened[0], /^hammerspoon:\/\/wd-window\?action=pick&step=1&token=[a-z0-9]+$/);
});

test('window: a fast spin is added up while Hammerspoon answers', async () => {
  const r = rig((name, p) => ({ app: 'Notes', status: `step ${p.step}`, kind: 'pick' }));
  r.dials.show('w', 'window');
  const done = r.dials.turn('w', 1);
  r.dials.turn('w', 1); r.dials.turn('w', 1);
  await done;
  assert.deepEqual(r.opened.map((u) => new URL(u).searchParams.get('step')), ['1', '2']);
});

test('window: push sends, a hold fills, a turn while pushed is only a turn', async () => {
  const r = rig((name, p) => ({ app: 'Notes', status: p.action, kind: p.action === 'send' ? 'sent' : 'fill' }));
  r.dials.show('w', 'window');
  r.dials.down('w'); await r.dials.up('w');
  assert.equal(new URL(r.opened.at(-1)).searchParams.get('action'), 'send');
  r.dials.down('w'); await wait(D.HOLD + 100); await r.dials.up('w'); await wait(80);
  assert.equal(new URL(r.opened.at(-1)).searchParams.get('action'), 'fill');
  const before = r.opened.length;
  r.dials.down('w'); await r.dials.turn('w', 1, true); await r.dials.up('w'); await wait(D.HOLD + 50);
  assert.deepEqual(r.opened.slice(before).map((u) => new URL(u).searchParams.get('action')), ['pick']);
});

test('no answer: the strip says to check Hammerspoon', async () => {
  const r = rig(() => null);
  r.dials.show('t', 'tabs');
  await r.dials.turn('t', 1);
  assert.equal(r.feedback().at(-1).status.value, 'Is Hammerspoon on?');
});

test('tabs: push goes back, tap only shows where you are', async () => {
  const r = rig((name, p) => ({ app: 'Release notes', status: p.action, kind: 'pick' }));
  r.dials.show('t', 'tabs');
  r.dials.down('t'); await r.dials.up('t');
  await r.dials.tap('t');
  assert.deepEqual(r.opened.map((u) => [new URL(u).searchParams.get('action'), new URL(u).searchParams.get('step')]), [['push', null], ['step', '0']]);
});

test('apps: turns step through, the push switches after the last turn', async () => {
  const r = rig();
  r.dials.show('a', 'apps');
  const done = r.dials.turn('a', 1);
  r.dials.turn('a', 1);
  r.dials.down('a'); r.dials.up('a');
  await done; await wait(10);
  assert.deepEqual(r.opened.map((u) => new URL(u).search), ['?dir=next&steps=1', '?dir=next&steps=1', '?dir=commit']);
});

test('copy key: says Copied or Pasted; a hold always pastes', async () => {
  let next = 'copied';
  const r = rig((name, p) => (name === 'wd-copy' ? (p.mode === 'paste' ? 'pasted' : next) : null));
  r.dials.show('k', 'copy');
  r.dials.down('k'); await r.dials.up('k');
  assert.equal(r.sent.filter((m) => m.event === 'setTitle')[0].payload.title, 'Copied');
  r.dials.down('k'); await wait(D.HOLD + 100); r.dials.up('k');
  assert.equal(new URL(r.opened.at(-1)).searchParams.get('mode'), 'paste');
});
