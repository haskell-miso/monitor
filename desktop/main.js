// Lynxtron main process for Pulse. Pairs with the miso card in ../src.
//
// The card (Haskell, compiled to a Lynx bundle) owns the state and draws the
// UI. This process does what only Node can: read the machine, signal
// processes, and own the window, tray and menus. The two talk over the bridge
// described at the top of ../src/Pulse/Update.hs.
//
//   npm start                    the real machine
//   PULSE_DEMO=1 npm start       a made-up machine, for screenshots
//   MISO_BUNDLE=/path npm start  a bundle other than ../result/main.lynx.bundle
'use strict';

// `lynxtron` is built into the runtime, as `electron` is in Electron.
const { app, LynxWindow, lynxBridge, Menu, Tray, nativeImage } = require('lynxtron');
const fs = require('node:fs');
const path = require('node:path');
const { Sampler, info } = require('./sampler');
const { DemoFeed } = require('./demo');

const bundle = process.env.MISO_BUNDLE || path.resolve(__dirname, '../result/main.lynx.bundle');
const isMac = process.platform === 'darwin';
// Lynxtron has no windowed mode on Linux yet; PULSE_WINDOWLESS overrides.
const windowless = process.env.PULSE_WINDOWLESS
  ? process.env.PULSE_WINDOWLESS === '1'
  : process.platform === 'linux';

const demo = process.env.PULSE_DEMO === '1' ? new DemoFeed() : null;
const sampler = demo ? null : new Sampler({ procLimit: 60 });

const WIDTH = 1200, HEIGHT = 780;

let win = null;
let tray = null;
let timer = null;
let intervalMs = 1000;
let paused = false;
let streaming = false;

const alive = () => win !== null && !win.isDestroyed();

// node -> card, global event: Haskell `nodeEventSub name`.
const emit = (name, payload) => { if (alive()) win.sendGlobalEvent(name, payload); };

// ------------------------------------------------------------------- the feed

async function tick() {
  const sample = demo ? demo.sample(intervalMs / 1000) : await sampler.sample();
  if (!sample) return;          // the previous reading is still in flight
  emit('stats', sample);
  updateTray(sample);
}

function schedule() {
  clearInterval(timer);
  timer = paused ? null : setInterval(tick, intervalMs);
}

// Called when the card first asks for `system-info`, which is how we know it
// is up and listening; anything sent earlier would be dropped.
function startStreaming() {
  if (streaming) return;
  streaming = true;
  // give the demo a minute of history so its charts start out full
  if (demo) for (let i = 0; i < 60; i++) emit('stats', demo.sample(1));
  tick();
  schedule();
}

// ----------------------------------------------------------------- the bridge

const windowSize = () => {
  const [width, height] = alive() ? win.getContentSize() : [WIDTH, HEIGHT];
  return { width: width || WIDTH, height: height || HEIGHT };
};

// card -> node, request/reply: Haskell `invokeNode name params`.
lynxBridge.handle('system-info', () => {
  startStreaming();
  return demo ? demo.info() : info();
});

lynxBridge.handle('window-size', windowSize);

lynxBridge.handle('kill', (_event, args) => {
  const pid = Number(args && args.pid);
  if (demo) return demo.kill(pid);
  if (!Number.isInteger(pid) || pid <= 1 || pid === process.pid) {
    return { ok: false, message: `Pulse will not end process ${pid}` };
  }
  try {
    process.kill(pid, 'SIGTERM');
    return { ok: true, message: `Asked process ${pid} to quit` };
  } catch (err) {
    const why =
      err.code === 'EPERM' ? `You do not have permission to end process ${pid}`
      : err.code === 'ESRCH' ? `Process ${pid} has already exited`
      : `Could not end process ${pid}: ${err.message}`;
    return { ok: false, message: why };
  }
});

// card -> node, fire-and-forget: Haskell `sendNode name params`.
function onCardMessage(name, params) {
  if (name === 'set-paused') {
    paused = params === true;
    schedule();
    buildTrayMenu();
  } else if (name === 'set-interval') {
    const ms = Number(params);
    if (ms >= 250 && ms <= 60000) intervalMs = ms;
    schedule();
  }
}

// ------------------------------------------------------------- menus and tray

// Menu and tray items do not change state here. They tell the card, which owns
// the state and answers with `set-paused` / `set-interval` if need be.
const command = (name) => () => emit('command', name);

function buildAppMenu() {
  const template = [
    {
      label: 'View',
      submenu: [
        { label: 'Sort by CPU', accelerator: 'CmdOrCtrl+1', click: command('sort-cpu') },
        { label: 'Sort by Memory', accelerator: 'CmdOrCtrl+2', click: command('sort-mem') },
        { label: 'Sort by Name', accelerator: 'CmdOrCtrl+3', click: command('sort-name') },
        { label: 'Sort by PID', accelerator: 'CmdOrCtrl+4', click: command('sort-pid') },
        { type: 'separator' },
        { label: 'Pause or Resume', accelerator: 'CmdOrCtrl+P', click: command('toggle-pause') },
        {
          label: 'Update Every',
          submenu: [
            { label: 'Half a Second', click: command('interval-500') },
            { label: 'Second', click: command('interval-1000') },
            { label: '2 Seconds', click: command('interval-2000') },
            { label: '5 Seconds', click: command('interval-5000') },
          ],
        },
      ],
    },
  ];
  if (isMac) {
    template.unshift({ label: app.name, submenu: [{ role: 'about' }, { type: 'separator' }, { role: 'quit' }] });
    template.push({ label: 'Window', submenu: [{ role: 'minimize' }, { role: 'zoom' }] });
  } else {
    template.unshift({ label: 'File', submenu: [{ role: 'quit' }] });
  }
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

function showWindow() {
  if (!alive()) return;
  if (win.isMinimized()) win.restore();
  win.show();
  win.focus();
}

function buildTrayMenu() {
  if (!tray) return;
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: 'Show Pulse', click: showWindow },
    { label: paused ? 'Resume' : 'Pause', click: command('toggle-pause') },
    { type: 'separator' },
    { label: 'Quit Pulse', click: () => app.quit() },
  ]));
}

function createTray() {
  // "Template" in the file name makes macOS tint the icon for the menu bar.
  tray = new Tray(nativeImage.createFromPath(path.join(__dirname, 'assets', 'trayTemplate.png')));
  tray.setToolTip('Pulse');
  tray.on('click', showWindow);
  buildTrayMenu();
}

function updateTray(sample) {
  if (!tray || tray.isDestroyed()) return;
  const cpu = `${Math.round(sample.cpuTotal)}%`;
  const mem = `${Math.round(100 * sample.memUsed / sample.memTotal)}%`;
  // Only macOS shows text beside a tray icon; elsewhere it goes in the tooltip.
  if (isMac) tray.setTitle(` ${cpu}`, { fontType: 'monospacedDigit' });
  tray.setToolTip(`Pulse: CPU ${cpu}, memory ${mem}`);
}

// ------------------------------------------------------------------ the window

function createWindow() {
  if (!fs.existsSync(bundle)) {
    console.error(`Pulse: no bundle at ${bundle}\nBuild it from the repository root with: nix build`);
    app.exit(1);
    return;
  }

  win = new LynxWindow({
    width: WIDTH,
    height: HEIGHT,
    minWidth: 980,
    minHeight: 640,
    useContentSize: true,
    title: 'Pulse',
    backgroundColor: '#090c16',
    windowless,
    // Pixels per CSS pixel. Worth lowering to 1 when rendering in software.
    ...(process.env.PULSE_SCALE ? { deviceScaleFactor: Number(process.env.PULSE_SCALE) } : {}),
    // The card draws its own title bar (a <title-bar-view> drag region), so on
    // macOS keep only the traffic lights, set into it.
    ...(isMac ? { titleBarStyle: 'hiddenInset', trafficLightPosition: { x: 20, y: 19 } } : {}),
  });

  win.on('-lynx-message', onCardMessage);
  win.on('resize', () => emit('resize', windowSize()));
  win.on('closed', () => { clearInterval(timer); win = null; });

  buildAppMenu();
  // A windowless host has no desktop to put a tray icon on.
  if (!windowless) createTray();

  win.loadFile(bundle);
  if (!windowless) win.show();
}

app.whenReady().then(createWindow);
app.on('window-all-closed', () => app.quit());
