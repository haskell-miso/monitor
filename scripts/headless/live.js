// Runs the real desktop host without a display and mirrors it into a browser:
// the DevTool screencast becomes an MJPEG stream, and the page sends mouse and
// keyboard input back. This is how to use Pulse on Linux, where Lynxtron cannot
// open a window yet. See live.sh.
//
//   LIVE_PORT    port for the viewer (default 8787), bound to 127.0.0.1
//   LIVE_TOKEN   required in the URL, so other local pages cannot drive the app
'use strict';
const http = require('node:http');
const { app, devtool, LynxWindow } = require('lynxtron');
const { captureScreenshot } = require('./screenshot.cjs');

const port = Number(process.env.LIVE_PORT || 8787);
const token = process.env.LIVE_TOKEN || '';
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const forever = new Promise(() => {});

devtool.setDevToolEnabled(true);
process.env.PULSE_WINDOWLESS = '1';
require('../../desktop/main.js');

const viewers = new Set();   // open /stream responses
let lastFrame = null;        // latest JPEG, for viewers that join later
let cdp = null;              // set once the DevTool session is up

function push(res, jpeg) {
  res.write(`--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${jpeg.length}\r\n\r\n`);
  res.write(jpeg);
  res.write('\r\n');
}

const page = (width, height) => `<!doctype html>
<meta charset="utf-8">
<title>Pulse (live)</title>
<style>
  html, body { margin: 0; height: 100%; background: #05070c; overflow: hidden; }
  body { display: flex; align-items: center; justify-content: center; }
  #view { max-width: 100vw; max-height: 100vh; user-select: none; -webkit-user-drag: none; touch-action: none; }
  #hint { position: fixed; left: 12px; bottom: 10px; font: 12px system-ui, sans-serif; color: #566080; }
</style>
<img id="view" src="stream?token=${token}" draggable="false" alt="Pulse">
<div id="hint">connecting</div>
<script>
  const view = document.getElementById('view');
  const hint = document.getElementById('hint');
  // One request at a time, so a release can never overtake its press.
  let queue = Promise.resolve();
  const send = (path, body, note) => {
    queue = queue
      .then(() => fetch(path + '?token=${token}', { method: 'POST', body: JSON.stringify(body) }))
      .then((res) => { hint.textContent = res.ok ? note : 'input rejected (' + res.status + ')'; })
      .catch(() => { hint.textContent = 'lost contact with Pulse; is it still running?'; });
  };
  // the app is laid out in CSS pixels; the image is those pixels scaled
  const at = (e) => {
    const r = view.getBoundingClientRect();
    return { x: Math.round((e.clientX - r.left) * ${width} / r.width), y: Math.round((e.clientY - r.top) * ${height} / r.height) };
  };
  let press = null;       // where the button went down, while it is down
  let dragging = false;   // moved far enough from there to be a drag, not a click
  view.addEventListener('pointerdown', (e) => {
    if (e.button !== 0) return;
    e.preventDefault();
    view.setPointerCapture(e.pointerId);
    press = at(e);
    dragging = false;
    send('mouse', { type: 'mousePressed', ...press }, 'click at ' + press.x + ', ' + press.y);
  });
  view.addEventListener('pointermove', (e) => {
    if (!press) return;
    const p = at(e);
    if (!dragging && Math.hypot(p.x - press.x, p.y - press.y) < 6) return;
    dragging = true;
    send('mouse', { type: 'mouseMoved', ...p }, 'dragging');
  });
  const release = (e) => {
    if (!press) return;
    // a click that wobbled a pixel or two is still a click: release where it was pressed
    const p = dragging ? at(e) : press;
    press = null;
    send('mouse', { type: 'mouseReleased', ...p }, 'ready');
  };
  view.addEventListener('pointerup', release);
  view.addEventListener('pointercancel', release);
  view.addEventListener('load', () => { if (hint.textContent === 'connecting') hint.textContent = 'ready: click, drag to scroll, type to filter'; });
  window.addEventListener('keydown', (e) => {
    if (e.ctrlKey || e.metaKey || e.altKey || e.key.length !== 1) return;
    e.preventDefault();
    send('text', { text: e.key }, 'typed ' + e.key);
  });
</script>`;

function body(req) {
  return new Promise((resolve) => {
    let text = '';
    req.on('data', (chunk) => { text += chunk; });
    req.on('end', () => { try { resolve(JSON.parse(text)); } catch { resolve({}); } });
  });
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://localhost');
  if (url.searchParams.get('token') !== token) { res.writeHead(403).end('wrong token'); return; }

  if (req.method === 'GET' && url.pathname === '/') {
    const [width, height] = LynxWindow.getAllWindows()[0].getContentSize();
    res.writeHead(200, { 'Content-Type': 'text/html' }).end(page(width, height));
  } else if (req.method === 'GET' && url.pathname === '/stream') {
    res.writeHead(200, { 'Content-Type': 'multipart/x-mixed-replace; boundary=frame', 'Cache-Control': 'no-store' });
    viewers.add(res);
    req.on('close', () => viewers.delete(res));
    if (lastFrame) push(res, lastFrame);
  } else if (req.method === 'POST' && cdp && url.pathname === '/mouse') {
    const { type, x, y } = await body(req);
    if (type !== 'mouseMoved') console.log(`[live] ${type} ${x},${y}`);
    cdp.cdpSend('Input.emulateTouchFromMouseEvent', { type, x, y, button: 'left', clickCount: 1 });
    res.writeHead(204).end();
  } else if (req.method === 'POST' && cdp && url.pathname === '/text') {
    const { text } = await body(req);
    cdp.cdpSend('Input.insertText', { text: String(text || '') });
    res.writeHead(204).end();
  } else {
    res.writeHead(404).end();
  }
});

app.whenReady().then(async () => {
  await sleep(1500);   // let the window load its bundle
  server.listen(port, '127.0.0.1', () => console.log(`[live] http://127.0.0.1:${port}/?token=${token}`));
  try {
    // The session helper is built for one screenshot; its `before` hook is the
    // way in to the open DevTool session, so stay inside it and stream.
    await captureScreenshot({
      outFile: '/dev/null',
      timeoutMs: 15000,
      before: async (session) => {
        cdp = session;
        session.onEvent((event) => {
          if (event.method !== 'Page.screencastFrame') return;
          session.cdpSend('Page.screencastFrameAck');
          const data = event.params && event.params.data;
          if (!data) return;
          lastFrame = Buffer.from(data, 'base64');
          for (const res of viewers) push(res, lastFrame);
        });
        session.cdpSend('Page.startScreencast', { format: 'jpeg', quality: 85, mode: 'lynxview' });
        await forever;
      },
    });
  } catch (err) {
    console.error('[live] failed:', (err && err.stack) || err);
    app.exit(1);
  }
});
