# 💓 monitor — Pulse

**A desktop system monitor written in Haskell.** The interface is a
[miso](https://github.com/dmjio/miso) app compiled to a Lynx bundle; the
window, the tray icon and the menus come from
[Lynxtron](https://lynxjs.org/lynxtron), which hosts Lynx the way Electron
hosts a web page. No web view, no DOM: miso's virtual DOM drives native Lynx
elements.

![Pulse during a build](docs/pulse.png)

- 📈 **Live CPU, memory, network and disk**, with a minute of history
- 🧮 **Every core** as a tile that heats from cyan to red, each with its own
  spark bars
- 📋 **A process table** you can sort (PID, name, CPU, memory), filter as you
  type, and act on: select a row, press *End process*, confirm
- ⏸ **Pause**, and a choice of sampling interval from half a second to five
- 🖥 **Desktop citizenship**: a draggable custom title bar, an application menu
  with shortcuts (`⌘1`–`⌘4` to sort, `⌘P` to pause), and a tray icon showing
  CPU load
- 🎭 **A demo mode** (`PULSE_DEMO=1`) that fakes a busy machine, for
  screenshots that do not show the world what you are running

![Ending a process](docs/end-process.png)

## How it is put together

```
┌──────────────────────────────┐  stats, resize, command   ┌──────────────────────────────┐
│ Lynxtron main process (Node) │ ────────────────────────▶ │ Lynx card (Haskell, miso)    │
│ desktop/main.js              │                           │ src/Pulse/*.hs               │
│  · samples the machine       │ ◀──────────────────────── │  · owns all the state        │
│  · signals processes         │  system-info, window-size │  · draws all of the UI       │
│  · window, tray, menus       │  kill, set-paused,        │                              │
│                              │  set-interval             │                              │
└──────────────────────────────┘                           └──────────────────────────────┘
```

The two halves talk over `Miso.Native.Lynxtron`:

| Direction | Haskell | Node | Used for |
|---|---|---|---|
| node → card | `nodeEventSub "stats"` | `win.sendGlobalEvent('stats', sample)` | a reading, every tick |
| node → card | `nodeEventSub "command"` | `win.sendGlobalEvent('command', name)` | menu and tray items |
| card → node, reply | `invokeNode "kill" …` | `lynxBridge.handle('kill', …)` | ending a process |
| card → node | `sendNode "set-interval" ms` | `lynxBridge.on('set-interval', …)` | changing the sampling rate |

The card is the single owner of state. A menu item does not pause anything by
itself: it sends `toggle-pause` to the card, whose `update` flips the model and
tells the host to stop sampling. The wire types are ordinary Haskell records
with derived `FromJSON` instances ([`src/Pulse/Types.hs`](src/Pulse/Types.hs)),
written out by hand for MicroHs, which has no generics; their field names are
the JSON keys that [`desktop/sampler.js`](desktop/sampler.js) emits.

### Charts without a canvas

Lynxtron's renderer has no `<canvas>`, and its `<svg>` element drew nothing in
the builds this was developed against. So the charts in
[`src/Pulse/Chart.hs`](src/Pulse/Chart.hs) are made of plain `<view>`s:

- a **line chart** is a run of 2-pixel-tall views, each positioned at one
  sample and rotated (`atan2`) to reach the next, over gradient columns for
  the fill;
- a **gauge** is forty ticks rotated around a shared centre;
- **spark bars** are a flex row.

It is all pure functions from numbers to `View`, re-rendered on every sample
and diffed by miso.

## Building and running

The Haskell side builds two ways, into the same kind of `main.lynx.bundle`:

- **GHC's JavaScript backend**, with [Nix](https://nixos.org) (flakes):

  ```sh
  nix build                 # GHC's JS backend + rspeedy -> result/main.lynx.bundle
  ```

- **MicroHs**, with the [miso tool](https://github.com/haskell-miso/cli)
  (0.5.0 or later), [emscripten](https://emscripten.org) and Node:

  ```sh
  miso build                # MicroHs + rspeedy -> dist/main.lynx.bundle
  ```

  [`miso.yml`](miso.yml) describes the program. The first build installs miso
  and Lynx's bundler, rspeedy (`npm install` in this directory).
  [`lynx.config.mjs`](lynx.config.mjs) and [`lynx-entry.js`](lynx-entry.js)
  bundle the program with `styles.css`, as `nix build` does.

Then run the host, which needs Node:

```sh
cd desktop
npm install               # fetches the Lynxtron runtime
npm start                 # or: npm run demo
```

It loads `result/main.lynx.bundle`. `MISO_BUNDLE=/path/to/main.lynx.bundle`
points it at another bundle, for example
`MISO_BUNDLE=$PWD/../dist/main.lynx.bundle npm start` for the MicroHs one.

CI builds both bundles on every push and pull request.

To typecheck quickly with a native GHC instead of rebuilding the bundle, run
`cabal build pulse --project-dir=<this directory>` from the `nix develop`
shell of a miso checkout. It stops at the link step, since static pointers do
not link natively; reaching that step means the code compiled.

### Linux

Lynxtron cannot open a window on Linux yet, so `npm start` is for macOS and
Windows. On Linux Pulse runs headless in a container and is **mirrored into
your browser**, live and clickable:

```sh
# an unpacked lynxtron-v0.0.34-linux-x64-devtool.zip from the Lynxtron releases page
scripts/headless/live.sh ~/lynxtron-linux-devtool
# -> [live] http://127.0.0.1:8787/?token=…
```

The page shows the app's own frames (the DevTool screencast) and sends your
clicks, drags and typing back as touch events. The container shares the
host's process and network namespaces, so what you see, and what *End
process* acts on, is this machine. Add `PULSE_DEMO=1` for the made-up one.

Expect it to be heavy: without a GPU every pixel is drawn in software, which
costs a few cores at one update a second. `PULSE_SCALE=2` doubles the
sharpness and roughly the cost.

The same setup takes screenshots, which is how the images above were made:

```sh
scripts/headless/run.sh ~/lynxtron-linux-devtool docs/pulse.png
```

`SHOT_TRACE=1` prints what the card sends over the bridge,
`SHOT_COMMANDS=sort-mem,toggle-pause` sends menu commands before the capture,
and `SHOT_TAPS="300,514;1108,718"` taps the window (here: select the second
process, then press *End process*). Both scripts use an Ubuntu 24.04
container (Docker), because the prebuilt runtime expects an FHS distribution.

## Status

Pulse was built and tested on Linux through the headless paths above: the
bundle loading, the bridge in both directions, sorting, filtering, selection,
pause, interval changes, window resizing, and ending a process (the demo's
and a real one). **It has not yet been run in a window on macOS or Windows**,
so the title bar insets, the tray, the menus themselves (their commands were
tested by sending them directly) and the `ps` / PowerShell process readers
are written to the documented APIs but unproven.

It also depends on work that is not in a miso release yet: the Lynxtron bridge
from [dmjio/miso#1753](https://github.com/dmjio/miso/pull/1753). `flake.nix`
follows its branch,
[`lynxtron-rebased`](https://github.com/dmjio/miso/tree/lynxtron-rebased), and
`flake.lock`, `cabal.project` and `miso.yml` pin the same commit of it.

The MicroHs bundle builds, but with that commit it stops drawing once samples
arrive quickly (as they do at startup), because the main thread spends too
long decoding the model miso copies to it after every update.
[dmjio/miso#1757](https://github.com/dmjio/miso/pull/1757) fixes that; with it,
the MicroHs bundle runs like the GHC one.

## Layout

```
src/Main.hs            entry point: one component, no props, no parent
src/Pulse/Types.hs     model, actions, and the records shared with the host
src/Pulse/Update.hs    state transitions, subscriptions, calls to the host
src/Pulse/View.hs      the window
src/Pulse/Chart.hs     charts made of views
src/Pulse/Format.hs    numbers to short strings
styles.css             the page background; everything else is inline
miso.yml               the MicroHs build, for the miso tool
lynx.config.mjs        rspeedy's configuration for that build
lynx-entry.js          its entry: styles.css and the program MicroHs makes
package.json           rspeedy, for that build
desktop/main.js        Lynxtron main process
desktop/sampler.js     CPU, memory, network, disk and processes, per platform
desktop/demo.js        the made-up machine
scripts/headless/      run without a display: screenshots, and a live mirror
```
