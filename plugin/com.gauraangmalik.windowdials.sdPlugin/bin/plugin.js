'use strict';
/**
 * Window Dials: a Stream Deck plugin (SDK 2, the Node 20 that comes with Stream Deck, no dependencies).
 * Part of streamdeck-window-dials (MIT license).
 *
 * Window knob: turn to pick a window, push to send it to the next screen, hold the push (or tap) to fill its screen.
 * Tabs knob: turn to switch tabs in any app, push to go back to the tab you came from.
 * Apps knob: turn through your apps like Command-Tab, push to switch.
 * Copy / Paste key: copies when something new is selected, otherwise pastes. Hold: always paste.
 * Hammerspoon does the work (hammerspoon/window-dials.lua); the logic on this side is in dials.js.
 * Log: ~/Library/Logs/WindowDials/plugin.log
 */

const net = require('node:net');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');

const PREFIX = 'com.gauraangmalik.windowdials.';
const DIR = process.env.WINDOWDIALS_DIR || path.join(os.homedir(), 'Library', 'Application Support', 'WindowDials');
const LOG = process.env.WINDOWDIALS_LOG || path.join(os.homedir(), 'Library', 'Logs', 'WindowDials', 'plugin.log');

function log(...parts) {
  const line = `${new Date().toISOString()} ${parts.map((p) => (typeof p === 'string' ? p : JSON.stringify(p))).join(' ')}\n`;
  try {
    fs.mkdirSync(path.dirname(LOG), { recursive: true });
    try { if (fs.statSync(LOG).size > 512 * 1024) fs.truncateSync(LOG, 0); } catch { /* no log yet */ }
    fs.appendFileSync(LOG, line);
  } catch { /* logging must never break the plugin */ }
}

// --------------------------------------------------------------- commands --

function run(cmd, args = [], { input = '', timeoutMs = 20000, binary = false } = {}) {
  return new Promise((resolve, reject) => {
    let child;
    try { child = spawn(cmd, args, { env: { ...process.env, PATH: `${process.env.PATH || ''}:/usr/bin:/bin:/usr/sbin:/sbin` } }); } catch (e) { reject(e); return; }
    let out = '', err = '';
    const chunks = [];
    const timer = setTimeout(() => child.kill('SIGKILL'), timeoutMs);
    child.stdout.on('data', (d) => { if (binary) chunks.push(d); else out += d; });
    child.stderr.on('data', (d) => { err += d; });
    child.on('error', (e) => { clearTimeout(timer); reject(e); });
    child.on('close', (code, signal) => {
      clearTimeout(timer);
      if (code === 0) resolve(binary ? Buffer.concat(chunks) : out.trim());
      else reject(new Error(`${path.basename(cmd)} failed (${signal || code}): ${(err || out).trim()}`));
    });
    child.stdin.on('error', () => { /* it may exit before reading */ });
    child.stdin.end(input);
  });
}

// ------------------------------------------------- minimal WebSocket client --
// Stream Deck talks to plugins over a local WebSocket. Node 20 has no built-in client, so this implements the small part
// of RFC 6455 needed here: handshake, masked client frames, text, fragments, ping/pong, close.

class WSClient {
  constructor(port, { onOpen, onMessage, onClose }) {
    Object.assign(this, { port, onOpen, onMessage, onClose, buf: Buffer.alloc(0), isOpen: false, fragments: null });
  }
  connect() {
    this.key = crypto.randomBytes(16).toString('base64');
    this.sock = net.connect({ host: '127.0.0.1', port: this.port });
    this.sock.setNoDelay(true);
    this.sock.on('connect', () => this.sock.write(['GET / HTTP/1.1', `Host: 127.0.0.1:${this.port}`, 'Upgrade: websocket', 'Connection: Upgrade',
      `Sec-WebSocket-Key: ${this.key}`, 'Sec-WebSocket-Version: 13', '', ''].join('\r\n')));
    this.sock.on('data', (chunk) => this._onData(chunk));
    this.sock.on('error', (e) => log('socket error:', e.message));
    this.sock.on('close', () => this.onClose());
  }
  sendJSON(obj) { if (this.isOpen) this._send(0x1, Buffer.from(JSON.stringify(obj), 'utf8')); }
  _onData(chunk) {
    this.buf = Buffer.concat([this.buf, chunk]);
    if (!this.isOpen) {
      const end = this.buf.indexOf('\r\n\r\n');
      if (end < 0) return;
      const head = this.buf.subarray(0, end).toString('latin1');
      const expected = crypto.createHash('sha1').update(`${this.key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`).digest('base64');
      if (!/^HTTP\/1\.1 101/.test(head) || (head.match(/^sec-websocket-accept:\s*(\S+)/im) || [])[1] !== expected) {
        log('handshake failed:', head.split('\r\n')[0]);
        this.sock.destroy();
        return;
      }
      this.buf = this.buf.subarray(end + 4);
      this.isOpen = true;
      this.onOpen();
    }
    for (;;) {
      if (this.buf.length < 2) return;
      const b0 = this.buf[0], b1 = this.buf[1];
      let len = b1 & 0x7f, off = 2;
      if (len === 126) { if (this.buf.length < 4) return; len = this.buf.readUInt16BE(2); off = 4; }
      else if (len === 127) { if (this.buf.length < 10) return; len = Number(this.buf.readBigUInt64BE(2)); off = 10; }
      const masked = (b1 & 0x80) !== 0, maskOff = off;
      if (masked) off += 4;
      if (this.buf.length < off + len) return;
      const payload = Buffer.from(this.buf.subarray(off, off + len));
      if (masked) for (let i = 0; i < len; i++) payload[i] ^= this.buf[maskOff + (i & 3)];
      this.buf = this.buf.subarray(off + len);
      this._onFrame((b0 & 0x80) !== 0, b0 & 0x0f, payload);
    }
  }
  _onFrame(fin, op, payload) {
    if (op === 0x8) { this._send(0x8, payload.subarray(0, 2)); this.sock.end(); return; }
    if (op === 0x9) { this._send(0xa, payload); return; }
    if (op === 0x1 || op === 0x2) { if (fin) this.onMessage(payload.toString('utf8')); else this.fragments = [payload]; return; }
    if (op === 0x0 && this.fragments) {
      this.fragments.push(payload);
      if (fin) { const whole = Buffer.concat(this.fragments); this.fragments = null; this.onMessage(whole.toString('utf8')); }
    }
  }
  _send(op, payload) {
    const len = payload.length;
    let header;
    if (len < 126) { header = Buffer.alloc(2); header[1] = 0x80 | len; }
    else if (len < 65536) { header = Buffer.alloc(4); header[1] = 0x80 | 126; header.writeUInt16BE(len, 2); }
    else { header = Buffer.alloc(10); header[1] = 0x80 | 127; header.writeBigUInt64BE(BigInt(len), 2); }
    header[0] = 0x80 | op;
    const mask = crypto.randomBytes(4), body = Buffer.alloc(len);
    for (let i = 0; i < len; i++) body[i] = payload[i] ^ mask[i & 3];
    this.sock.write(Buffer.concat([header, mask, body]));
  }
}




// ------------------------------------------------------------------ parts --

let sd = null;
const send = (msg) => sd && sd.sendJSON(msg);
const read = (file) => { try { return fs.readFileSync(file, 'utf8'); } catch { return ''; } };
const dataUri = (file) => { try { return `data:image/png;base64,${fs.readFileSync(file).toString('base64')}`; } catch { return null; } };
const GLYPHS = { window: dataUri(path.join(__dirname, '..', 'imgs', 'window@2x.png')), tabs: dataUri(path.join(__dirname, '..', 'imgs', 'tabs@2x.png')), apps: dataUri(path.join(__dirname, '..', 'imgs', 'apps@2x.png')) };
const icons = new Map(); // app icon file -> { mtime, uri }
function iconOf(file) {
  if (!file || !file.startsWith(DIR)) return null; // only the icons Hammerspoon saved for this plugin
  try {
    const mtime = fs.statSync(file).mtimeMs, hit = icons.get(file);
    if (hit && hit.mtime === mtime) return hit.uri;
    const uri = dataUri(file);
    icons.set(file, { mtime, uri });
    return uri;
  } catch { return null; }
}
const dials = require('./dials.js').attach({
  open: (url) => run('/usr/bin/open', ['-g', url], { timeoutMs: 5000 }),
  read, dir: DIR, send, log, iconOf, glyph: (k) => GLYPHS[k],
});

function handle(msg) {
  const kind = typeof msg.action === 'string' && msg.action.startsWith(PREFIX) ? msg.action.slice(PREFIX.length) : null;
  const p = msg.payload || {};
  switch (msg.event) {
    case 'willAppear': if (kind && !p.isInMultiAction) dials.show(msg.context, kind); return;
    case 'willDisappear': dials.hide(msg.context); return;
    case 'dialRotate': dials.turn(msg.context, Number(p.ticks) || 0, !!p.pressed); return;
    case 'dialDown': case 'keyDown': dials.down(msg.context); return;
    case 'dialUp': case 'keyUp': dials.up(msg.context); return;
    case 'touchTap': dials.tap(msg.context); return;
    default:
  }
}

function main() {
  const args = {};
  const argv = process.argv.slice(2);
  for (let i = 0; i < argv.length - 1; i++) if (argv[i].startsWith('-')) args[argv[i].replace(/^-+/, '')] = argv[++i];
  if (!Number(args.port) || !args.pluginUUID || !args.registerEvent) { log('missing launch arguments: Stream Deck starts this'); process.exit(1); }
  process.on('uncaughtException', (e) => log('uncaught:', e.stack || e.message));
  process.on('unhandledRejection', (e) => log('unhandled:', (e && e.stack) || String(e)));
  fs.mkdirSync(DIR, { recursive: true });
  log(`starting (node ${process.version})`);
  sd = new WSClient(Number(args.port), {
    onOpen: () => { sd.sendJSON({ event: args.registerEvent, uuid: args.pluginUUID }); log('registered with Stream Deck'); },
    onMessage: (text) => { let msg; try { msg = JSON.parse(text); } catch { return; } try { handle(msg); } catch (e) { log('handler error:', e.stack || e.message); } },
    onClose: () => { log('Stream Deck closed the connection'); process.exit(0); },
  });
  sd.connect();
}

main();
