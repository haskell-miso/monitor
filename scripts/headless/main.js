// Runs the real desktop host (../../desktop/main.js) without a display, waits
// for the UI to settle, saves a screenshot and exits. See run.sh.
//
//   SHOT_OUT          where to write the PNG
//   SHOT_SETTLE_MS    how long to let the app run first (default 3000)
//   SHOT_COMMANDS     comma-separated host commands to send before the capture,
//                     e.g. "sort-mem,toggle-pause" (see HostCommand in Update.hs)
//   SHOT_TAPS         taps to make before the capture, in CSS pixels: "x,y;x,y"
//   SHOT_TRACE=1      log what crosses the bridge
'use strict';
const { app, devtool, lynxBridge, LynxWindow } = require('lynxtron');
const { captureScreenshot } = require('./screenshot.cjs');

const out = process.env.SHOT_OUT || '/out/pulse.png';
const settleMs = Number(process.env.SHOT_SETTLE_MS || 3000);
const commands = (process.env.SHOT_COMMANDS || '').split(',').filter(Boolean);
const taps = (process.env.SHOT_TAPS || '').split(';').filter(Boolean).map((tap) => tap.split(',').map(Number));
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// The screenshot comes from the DevTool screencast, so this needs a "devtool"
// build of the runtime.
devtool.setDevToolEnabled(true);
process.env.PULSE_WINDOWLESS = '1';

const trace = process.env.SHOT_TRACE === '1';
const brief = (value) => (JSON.stringify(value) || 'undefined').slice(0, 160);
if (trace) {
  // wrap the handlers the host is about to register
  const handle = lynxBridge.handle.bind(lynxBridge);
  lynxBridge.handle = (name, handler) => handle(name, async (event, args) => {
    const reply = await handler(event, args);
    console.log(`[bridge] invoke ${name} ${brief(args)} -> ${brief(reply)}`);
    return reply;
  });
}

require('../../desktop/main.js');

app.whenReady().then(async () => {
  let code = 0;
  try {
    await sleep(settleMs);
    const [win] = LynxWindow.getAllWindows();
    if (trace) win.on('-lynx-message', (name, params) => console.log(`[bridge] message ${name} ${brief(params)}`));
    for (const name of commands) win.sendGlobalEvent('command', name);
    if (commands.length) await sleep(800);
    const shot = await captureScreenshot({
      outFile: out,
      format: 'png',
      timeoutMs: 10000 + taps.length * 1000,
      // The DevTool protocol can inject touches, which is how a tap is made here.
      before: async ({ cdpCall }) => {
        for (const [x, y] of taps) {
          for (const type of ['mousePressed', 'mouseReleased']) {
            await cdpCall('Input.emulateTouchFromMouseEvent', { type, x, y, button: 'left', clickCount: 1 });
          }
          await sleep(700);
        }
      },
    });
    console.log(`[headless] wrote ${shot.file} (${shot.width}x${shot.height})`);
  } catch (err) {
    code = 1;
    console.error('[headless] failed:', (err && err.stack) || err);
  }
  app.exit(code);
});
