// Screenshot of a Lynx / Lynxtron view via the Lynx DevTool "debug router".
// Node builtins only. Works inside the Lynxtron main process or standalone:
//
//   const { captureScreenshot } = require('./screenshot.cjs');
//   await captureScreenshot({ outFile: '/out/shot.jpg' });
//
//   node screenshot.cjs out.jpg [port]
//
// Wire protocol (TCP, 127.0.0.1:8901-8910 or $LYNX_DEBUG_ROUTER_PORT):
//   frame   = 20-byte big-endian header + UTF-8 JSON body
//   header  = u32 1 (version), u32 101 (type), u32 0 (tag), u32 len+4, u32 len
//   -> {event:"Initialize", data:<port>}            <- {event:"Register", data:{id, info}}
//   -> {event:"Customized", data:{type:"ListSession", ...}}
//                                                   <- {..., data:{type:"SessionList", data:[{session_id,url,type}]}}
//   -> {event:"Customized", data:{type:"CDP", data:{client_id, session_id, message:{id,method,params}}, sender}}
//                                                   <- same envelope, data.data.message = JSON *string*
//   CDP: Page.startScreencast -> event Page.screencastFrame {data: base64} -> Page.screencastFrameAck
//        -> Page.stopScreencast
'use strict';
const net = require('node:net');
const fs = require('node:fs');

const DEFAULT_PORTS = Array.from({ length: 10 }, (_, i) => 8901 + i);
const debug = process.env.LYNX_SHOT_DEBUG
  ? (...a) => console.error('[screenshot ' + (Date.now() % 100000) + ']', ...a)
  : () => {};

function encodeFrame(message) {
  const body = Buffer.from(JSON.stringify(message), 'utf8');
  const head = Buffer.alloc(20);
  head.writeUInt32BE(1, 0);
  head.writeUInt32BE(101, 4);
  head.writeUInt32BE(0, 8);
  head.writeUInt32BE(body.length + 4, 12);
  head.writeUInt32BE(body.length, 16);
  return Buffer.concat([head, body]);
}

function sniffFormat(buf) {
  if (buf.length > 3 && buf[0] === 0xff && buf[1] === 0xd8) return 'jpeg';
  if (buf.length > 8 && buf.readUInt32BE(0) === 0x89504e47) return 'png';
  if (buf.length > 12 && buf.toString('latin1', 8, 12) === 'WEBP') return 'webp';
  return 'unknown';
}

// Pixel size from the PNG IHDR chunk or the JPEG SOFn marker.
function imageSize(buf, format) {
  if (format === 'png') return { width: buf.readUInt32BE(16), height: buf.readUInt32BE(20) };
  if (format !== 'jpeg') return {};
  for (let i = 2; i + 9 < buf.length;) {
    if (buf[i] !== 0xff) { i++; continue; }
    const m = buf[i + 1];
    if (m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc)
      return { width: buf.readUInt16BE(i + 7), height: buf.readUInt16BE(i + 5) };
    i += 2 + buf.readUInt16BE(i + 2);
  }
  return {};
}

// Connects and resolves with a tiny message-oriented wrapper around the socket.
function connect(host, port, timeoutMs) {
  return new Promise((resolve, reject) => {
    const socket = net.createConnection({ host, port });
    const listeners = new Set();
    let buf = Buffer.alloc(0);
    const timer = setTimeout(() => socket.destroy(new Error(`connect ${host}:${port} timed out`)), timeoutMs);
    socket.once('connect', () => {
      clearTimeout(timer);
      resolve({
        port,
        send(msg) { debug('->', JSON.stringify(msg).slice(0, 300)); socket.write(encodeFrame(msg)); },
        // listener(msg) returns true once it is done and wants to be removed.
        on(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        close() { socket.destroy(); },
        socket,
      });
    });
    socket.once('error', (e) => { clearTimeout(timer); reject(e); });
    socket.on('data', (chunk) => {
      buf = buf.length ? Buffer.concat([buf, chunk]) : chunk;
      while (buf.length >= 20) {
        const len = buf.readUInt32BE(16);
        if (buf.length < 20 + len) break;
        const text = buf.toString('utf8', 20, 20 + len);
        buf = buf.subarray(20 + len);
        let msg;
        try { msg = JSON.parse(text); } catch { debug('unparseable frame', text.slice(0, 200)); continue; }
        debug('<-', text.length > 300 ? text.slice(0, 300) + `... (${text.length} chars)` : text);
        for (const l of [...listeners]) if (l(msg) === true) listeners.delete(l);
      }
    });
  });
}

function waitFor(conn, what, deadline, match) {
  return new Promise((resolve, reject) => {
    const ms = deadline - Date.now();
    const off = conn.on((msg) => {
      const r = match(msg);
      if (r === undefined) return false;
      clearTimeout(timer); conn.socket.off('close', onClose);
      resolve(r);
      return true;
    });
    const onClose = () => { clearTimeout(timer); off(); reject(new Error(`connection closed while waiting for ${what}`)); };
    const timer = setTimeout(() => { off(); conn.socket.off('close', onClose); reject(new Error(`timed out waiting for ${what}`)); }, Math.max(ms, 1));
    conn.socket.once('close', onClose);
  });
}

// Returns the parsed CDP message carried by a Customized/CDP envelope, else undefined.
function cdpOf(msg) {
  if (!msg || msg.event !== 'Customized' || !msg.data || msg.data.type !== 'CDP') return undefined;
  const m = msg.data.data && msg.data.data.message;
  if (typeof m !== 'string') return m || undefined;
  try { return JSON.parse(m); } catch { return undefined; }
}

let nextId = 1;

async function captureScreenshot(opts) {
  const {
    outFile,
    host = '127.0.0.1',
    timeoutMs = 10000,
    format = 'jpeg',         // 'jpeg' | 'png'
    quality = 80,
    mode = 'lynxview',       // 'lynxview' | 'fullscreen'
    sessionId,               // default: first session
    before,                  // async ({ cdpCall, cdpSend, onEvent }) => {}, run before the capture
  } = opts || {};
  if (!outFile) throw new TypeError('captureScreenshot: outFile is required');
  const deadline = Date.now() + timeoutMs;
  const envPort = Number(process.env.LYNX_DEBUG_ROUTER_PORT);
  const ports = opts.port ? [Number(opts.port)] : envPort ? [envPort] : DEFAULT_PORTS;

  // 1. connect + Initialize/Register handshake on the first port that answers
  let conn, register, lastErr;
  for (const port of ports) {
    try {
      conn = await connect(host, port, 1000);
      const reg = waitFor(conn, 'Register', Math.min(deadline, Date.now() + 3000),
        (m) => (m.event === 'Register' ? m : undefined));
      conn.send({ event: 'Initialize', data: port });
      register = await reg;
      break;
    } catch (e) { lastErr = e; if (conn) conn.close(); conn = undefined; }
  }
  if (!conn) throw new Error(`no Lynx debug router on ${host}:${ports.join(',')} (${lastErr && lastErr.message})`);

  const customized = (type, data, id) => conn.send({
    event: 'Customized',
    data: { type, ...(id === undefined ? {} : { id }), data: { ...data, client_id: conn.port }, sender: conn.port },
    from: -1,
  });
  let sid;
  const cdpSend = (method, params) => {
    const id = nextId++;
    customized('CDP', { session_id: sid, message: { id, method, ...(params ? { params } : {}) } });
    return id;
  };
  const cdpCall = (method, params, until = deadline) => {
    let id;
    const p = waitFor(conn, method, until, (m) => {
      const c = cdpOf(m);
      return c && c.id === id ? c : undefined;
    });
    id = cdpSend(method, params);
    return p;
  };

  let started = false;
  try {
    // 2. find the session (one per LynxView)
    sid = sessionId;
    if (sid === undefined) {
      const id = nextId++;
      const list = waitFor(conn, 'SessionList', deadline, (m) =>
        (m.event === 'Customized' && m.data && m.data.type === 'SessionList' && Array.isArray(m.data.data)
          ? m.data.data : undefined));
      customized('ListSession', {}, id);
      const sessions = await list;
      if (!sessions.length) throw new Error('debug router reports no sessions (no LynxView loaded yet?)');
      sid = sessions[0].session_id;
      debug('sessions', JSON.stringify(sessions));
    }

    if (before) {
      const onEvent = (listener) => conn.on((m) => { const c = cdpOf(m); if (c && c.method) listener(c); return false; });
      await before({ cdpCall, cdpSend, onEvent });
    }

    // 3. one screencast frame
    const frame = waitFor(conn, 'Page.screencastFrame', deadline, (m) => {
      const c = cdpOf(m);
      if (!c || c.method !== 'Page.screencastFrame') return undefined;
      cdpSend('Page.screencastFrameAck');
      const data = c.params && c.params.data;
      return typeof data === 'string' && data.length > 0 ? c.params : undefined;
    });
    const params = { format, quality, mode };
    started = true;
    cdpSend('Page.startScreencast', params);
    // The reference client re-sends startScreencast if a static page yields no
    // frame. Lynxtron delivers the first frame ~1.1 s after the request, so wait
    // longer than that before nudging.
    const nudge = setTimeout(() => cdpSend('Page.startScreencast', params), 2500);
    let result;
    try { result = await frame; } finally { clearTimeout(nudge); }

    const bytes = Buffer.from(result.data, 'base64');
    fs.writeFileSync(outFile, bytes);
    const actual = sniffFormat(bytes);
    return {
      file: outFile, bytes: bytes.length, format: actual, ...imageSize(bytes, actual),
      port: conn.port, sessionId: sid, metadata: result.metadata,
      app: register && register.data && register.data.info,
    };
  } finally {
    if (started) {
      try { await cdpCall('Page.stopScreencast', undefined, Date.now() + 1000); } catch (e) { debug('stopScreencast:', e.message); }
    }
    conn.close();
  }
}

module.exports = { captureScreenshot, encodeFrame };

if (require.main === module) {
  const [outFile, port] = process.argv.slice(2);
  if (!outFile) { console.error('usage: node screenshot.cjs <outFile> [port]'); process.exit(2); }
  captureScreenshot({ outFile, port: port && Number(port), format: /\.png$/i.test(outFile) ? 'png' : 'jpeg' })
    .then((r) => { console.log(JSON.stringify(r)); }, (e) => { console.error(String(e && e.stack || e)); process.exit(1); });
}
