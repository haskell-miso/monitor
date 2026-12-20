// A synthetic machine for Pulse: the same shapes sampler.js produces, but made
// up. Run the app with PULSE_DEMO=1 to use it. It exists so screenshots and
// screen recordings look lively and do not leak what is running on your
// machine, and so the UI can be developed without a real workload.
//
// Everything is driven by one seeded generator and a virtual clock, so a run
// looks the same every time.
'use strict';

const GB = 1024 ** 3, MB = 1024 ** 2, KB = 1024;

// mulberry32: small, fast, good enough for wobble
function prng(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const clamp = (x, lo, hi) => Math.max(lo, Math.min(hi, x));

// name, typical % of one core, typical resident bytes, how much it joins in
// when the "build" below is running
const CAST = [
  ['ghc', 4, 1.9 * GB, 95], ['cabal', 1, 310 * MB, 9], ['firefox', 14, 2.4 * GB, 0],
  ['Web Content', 9, 890 * MB, 0], ['Isolated Web Co', 6, 640 * MB, 0], ['code', 7, 1.1 * GB, 2],
  ['haskell-language-server', 5, 3.2 * GB, 30], ['node', 3, 420 * MB, 6], ['lynxtron', 6, 380 * MB, 0],
  ['pulse', 2, 96 * MB, 0], ['kitty', 1.5, 140 * MB, 1], ['zsh', 0.1, 9 * MB, 0],
  ['postgres', 1.2, 260 * MB, 0], ['dockerd', 0.8, 180 * MB, 0], ['containerd', 0.5, 92 * MB, 0],
  ['spotify', 2.4, 510 * MB, 0], ['slack', 1.8, 720 * MB, 0], ['pipewire', 1.1, 28 * MB, 0],
  ['wireplumber', 0.2, 19 * MB, 0], ['Xwayland', 1.6, 210 * MB, 0], ['sway', 1.3, 160 * MB, 0],
  ['waybar', 0.4, 64 * MB, 0], ['nix-daemon', 0.3, 48 * MB, 12], ['systemd', 0.1, 14 * MB, 0],
  ['systemd-journald', 0.2, 52 * MB, 0], ['NetworkManager', 0.1, 22 * MB, 0], ['tailscaled', 0.6, 78 * MB, 0],
  ['sshd', 0, 8 * MB, 0], ['dbus-daemon', 0.2, 7 * MB, 0], ['rust-analyzer', 2.2, 1.4 * GB, 0],
  ['emacs', 0.9, 330 * MB, 0], ['tmux: server', 0.1, 12 * MB, 0], ['htop', 0.7, 6 * MB, 0],
  ['redis-server', 0.4, 31 * MB, 0], ['nginx', 0.1, 11 * MB, 0], ['syncthing', 0.9, 150 * MB, 0],
  ['gpg-agent', 0, 4 * MB, 0], ['ssh-agent', 0, 5 * MB, 0], ['bluetoothd', 0, 9 * MB, 0],
  ['cupsd', 0, 10 * MB, 0], ['udisksd', 0, 13 * MB, 0], ['polkitd', 0, 12 * MB, 0],
  ['thermald', 0.1, 6 * MB, 0], ['irqbalance', 0, 3 * MB, 0], ['chronyd', 0, 4 * MB, 0],
  ['xdg-desktop-portal', 0.1, 26 * MB, 0], ['mako', 0, 18 * MB, 0], ['fcitx5', 0.2, 44 * MB, 0],
  ['direnv', 0, 15 * MB, 0], ['ghciwatch', 0.3, 36 * MB, 4], ['esbuild', 0.2, 58 * MB, 8],
  ['bun', 0.6, 120 * MB, 5], ['git', 0, 16 * MB, 0], ['less', 0, 3 * MB, 0],
];

class DemoFeed {
  constructor({ cores = 12, seed = 20261220 } = {}) {
    this.rand = prng(seed);
    this.cores = cores;
    // virtual seconds; starts where a minute of history ends mid-build
    this.t = 15;
    this.load = [1.4, 1.2, 1.1];
    this.phase = Array.from({ length: cores }, () => this.rand() * Math.PI * 2);
    // pids ascend roughly with "start order", like a real process table
    let pid = 1;
    this.procs = CAST
      .map(([pname, cpu, rss, build]) => ({ pname, cpu, rss, build, wobble: this.rand() * 10 }))
      .sort(() => this.rand() - 0.5)
      .map((p) => ({ ...p, pid: (pid += 1 + Math.floor(this.rand() * 420)) }));
  }

  info() {
    return {
      hostname: 'aurora',
      osPlatform: process.platform,
      osArch: process.arch,
      cpuModel: `Demo CPU, ${this.cores} cores @ 4.20 GHz`,
      nodeVersion: process.versions.node,
    };
  }

  // 0..1: a build kicks off every 48 virtual seconds and runs for about 14
  build() {
    const at = this.t % 48;
    return clamp(Math.min((at - 22) / 2, (38 - at) / 3), 0, 1);
  }

  // 0..1: a large download, on a different beat from the build
  download() {
    const at = this.t % 67;
    return clamp(Math.min((at - 8) / 4, (31 - at) / 5), 0, 1);
  }

  // Advance the virtual clock and return the next sample.
  sample(stepSeconds = 1) {
    this.t += stepSeconds;
    const { t, rand } = this;
    const build = this.build(), download = this.download();

    const cpuCores = this.phase.map((ph, i) => {
      const drift = 16 + 11 * Math.sin(t / 11 + ph) + 7 * Math.sin(t / 3.1 + ph * 2);
      // a build saturates most cores, but never quite all of them at once
      const busy = build * (58 + 26 * Math.sin(t / 1.7 + i));
      return clamp(drift + busy + (rand() - 0.5) * 9 + (i === 3 ? 12 : 0), 1, 100);
    });
    const cpuTotal = cpuCores.reduce((a, b) => a + b, 0) / cpuCores.length;

    const running = cpuTotal / 100 * this.cores;
    this.load = [60, 300, 900].map((window, i) =>
      this.load[i] + (running - this.load[i]) * (1 - Math.exp(-stepSeconds / window)));

    const procs = this.procs.map((p) => ({
      pid: p.pid,
      pname: p.pname,
      pcpu: Math.max(0, p.cpu * (0.55 + 0.9 * rand()) + 2 * Math.sin(t / 5 + p.wobble) * Math.min(1, p.cpu)
        + build * p.build * (5.2 + rand())),
      rss: p.rss * (1 + 0.04 * Math.sin(t / 19 + p.wobble) + build * (p.build ? 0.35 : 0)),
      pstate: p.cpu > 4 || build * p.build > 1 ? 'R' : 'S',
    }));

    const memTotal = 32 * GB;
    return {
      uptime: 3 * 86400 + 7 * 3600 + 12 * 60 + t,
      cpuTotal,
      cpuCores,
      loadAvg: this.load,
      memTotal,
      memUsed: (13.6 + 0.5 * Math.sin(t / 37) + 3.1 * build) * GB,
      swapTotal: 8 * GB,
      swapUsed: 412 * MB,
      netRx: (140 + 90 * rand()) * KB + download * (7.4 + 1.5 * Math.sin(t / 2.2) + rand()) * MB,
      netTx: (50 + 40 * rand()) * KB + download * 190 * KB + (t % 23 < 3 ? (0.9 + rand()) * MB : 0),
      diskTotal: 931 * GB,
      diskUsed: 412.6 * GB + t * 2 * MB,
      procCount: 387 + Math.round(4 * Math.sin(t / 13)),
      procs,
    };
  }

  // Pretend to end a process: it just leaves the cast.
  kill(pid) {
    const found = this.procs.find((p) => p.pid === pid);
    if (!found) return { ok: false, message: `Process ${pid} has already exited` };
    this.procs = this.procs.filter((p) => p.pid !== pid);
    return { ok: true, message: `Ended ${found.pname} (demo data, nothing was harmed)` };
  }
}

module.exports = { DemoFeed };
