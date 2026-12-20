// System metrics for the Pulse monitor. Node builtins only, so it runs in the
// Lynxtron main process as-is (and under plain node/bun for testing).
//
// Everything that touches the disk or spawns a process is async: the Lynxtron
// main process shares its thread with the UI, so nothing here may block.
'use strict';

const os = require('node:os');
const fs = require('node:fs');
const path = require('node:path');
const { execFile } = require('node:child_process');

const PLATFORM = process.platform;
const CLK_TCK = 100;      // Linux USER_HZ; fixed at 100 on every mainstream arch
const PAGE_SIZE = 4096;   // Linux page size for /proc/<pid>/stat rss

const run = (cmd, args, opts = {}) =>
  new Promise((resolve) => {
    execFile(cmd, args, { maxBuffer: 16 << 20, windowsHide: true, timeout: 4000, ...opts },
      (err, stdout) => resolve(err ? null : stdout));
  });

const readText = (file) => fs.promises.readFile(file, 'utf8').catch(() => null);

// ---------------------------------------------------------------- static info

function info() {
  const cpus = os.cpus();
  return {
    hostname: os.hostname(),
    osPlatform: PLATFORM,
    osArch: process.arch,
    cpuModel: cpus.length ? cpus[0].model.replace(/\s+/g, ' ').trim() : 'unknown',
    nodeVersion: process.versions.node,
  };
}

// ------------------------------------------------------------------------ cpu

const cpuTimes = () =>
  os.cpus().map(({ times: t }) => ({ idle: t.idle, total: t.user + t.nice + t.sys + t.idle + t.irq }));

function cpuUsage(prev, next) {
  const cores = next.map((n, i) => {
    const p = prev[i] || n;
    const total = n.total - p.total;
    return total > 0 ? Math.max(0, Math.min(100, 100 * (1 - (n.idle - p.idle) / total))) : 0;
  });
  const total = cores.length ? cores.reduce((a, b) => a + b, 0) / cores.length : 0;
  return { total, cores };
}

// --------------------------------------------------------------------- memory

async function memory() {
  const total = os.totalmem();
  if (PLATFORM === 'linux') {
    const text = await readText('/proc/meminfo');
    if (text) {
      const kb = (key) => {
        const m = text.match(new RegExp('^' + key + ':\\s+(\\d+)', 'm'));
        return m ? Number(m[1]) * 1024 : 0;
      };
      const avail = kb('MemAvailable');
      const swapTotal = kb('SwapTotal');
      return { total, used: total - avail, swapTotal, swapUsed: swapTotal - kb('SwapFree') };
    }
  }
  if (PLATFORM === 'darwin') {
    // os.freemem() ignores the file cache on macOS; count what Activity Monitor
    // calls "memory used": app (active) + wired + compressed pages.
    const text = await run('vm_stat', []);
    if (text) {
      const pageSize = Number((text.match(/page size of (\d+) bytes/) || [])[1]) || 16384;
      const pages = (label) => Number((text.match(new RegExp(label + ':\\s+(\\d+)')) || [])[1]) || 0;
      const used = (pages('Pages active') + pages('Pages wired down') + pages('Pages occupied by compressor')) * pageSize;
      if (used > 0) return { total, used: Math.min(used, total), swapTotal: 0, swapUsed: 0 };
    }
  }
  return { total, used: total - os.freemem(), swapTotal: 0, swapUsed: 0 };
}

// -------------------------------------------------------------------- network

// Cumulative { rx, tx } byte counters across physical interfaces, or null.
async function netCounters() {
  if (PLATFORM === 'linux') {
    const text = await readText('/proc/net/dev');
    if (!text) return null;
    let rx = 0, tx = 0;
    for (const line of text.split('\n').slice(2)) {
      const [name, rest] = line.split(':');
      if (!rest || name.trim() === 'lo') continue;
      const f = rest.trim().split(/\s+/).map(Number);
      rx += f[0] || 0;
      tx += f[8] || 0;
    }
    return { rx, tx };
  }
  if (PLATFORM === 'darwin') {
    const text = await run('netstat', ['-ibn']);
    if (!text) return null;
    const lines = text.split('\n');
    const head = lines[0].trim().split(/\s+/);
    const iIn = head.indexOf('Ibytes'), iOut = head.indexOf('Obytes');
    if (iIn < 0 || iOut < 0) return null;
    let rx = 0, tx = 0;
    const seen = new Set();
    for (const line of lines.slice(1)) {
      const f = line.trim().split(/\s+/);
      // one <Link#n> row per interface carries the totals; address rows repeat them
      if (f.length < head.length || !/^<Link#/.test(f[2]) || f[0].startsWith('lo') || seen.has(f[0])) continue;
      seen.add(f[0]);
      rx += Number(f[iIn]) || 0;
      tx += Number(f[iOut]) || 0;
    }
    return { rx, tx };
  }
  return null;
}

// ----------------------------------------------------------------------- disk

async function disk() {
  try {
    const s = await fs.promises.statfs(PLATFORM === 'win32' ? process.cwd().slice(0, 3) : '/');
    const total = s.blocks * s.bsize;
    return { total, used: total - s.bavail * s.bsize };
  } catch {
    return null;
  }
}

// ------------------------------------------------------------------ processes

// Each reader resolves to [{ pid, pname, pcpu, rss, pstate }] where `pcpu` is
// percent of one core (so it can exceed 100) and `rss` is resident bytes.

// Linux: read /proc directly. `prev` maps pid -> cumulative cpu ticks.
async function linuxProcs(prev, dtSeconds) {
  const names = await fs.promises.readdir('/proc').catch(() => []);
  const pids = names.filter((n) => n.charCodeAt(0) >= 48 && n.charCodeAt(0) <= 57);
  const next = new Map();
  const rows = await Promise.all(pids.map(async (pid) => {
    const stat = await readText(`/proc/${pid}/stat`);
    if (!stat) return null;
    // "pid (comm) state ..." — comm may contain spaces and parentheses
    const open = stat.indexOf('('), close = stat.lastIndexOf(')');
    if (open < 0 || close < 0) return null;
    const f = stat.slice(close + 2).split(' ');
    const ticks = Number(f[11]) + Number(f[12]);           // utime + stime
    const id = Number(pid);
    next.set(id, ticks);
    const before = prev.get(id);
    const cpu = before === undefined || dtSeconds <= 0
      ? 0 : Math.max(0, (ticks - before) / CLK_TCK / dtSeconds * 100);
    return { pid: id, pname: stat.slice(open + 1, close), pcpu: cpu, rss: Number(f[21]) * PAGE_SIZE, pstate: f[0] };
  }));
  return { rows: rows.filter(Boolean), next };
}

// macOS (and other unixes): ps. Its %cpu is already a short moving average.
async function psProcs() {
  const text = await run('ps', ['-axo', 'pid=,pcpu=,rss=,state=,comm=']);
  if (!text) return [];
  const rows = [];
  for (const line of text.split('\n')) {
    const m = line.match(/^\s*(\d+)\s+([\d.,]+)\s+(\d+)\s+(\S+)\s+(.+)$/);
    if (!m) continue;
    rows.push({
      pid: Number(m[1]),
      pname: path.basename(m[5].trim()),
      pcpu: Number(m[2].replace(',', '.')) || 0,
      rss: Number(m[3]) * 1024,
      pstate: m[4][0],
    });
  }
  return rows;
}

// Windows: PowerShell reports cumulative CPU seconds; diff them like Linux ticks.
async function windowsProcs(prev, dtSeconds) {
  const text = await run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
    'Get-Process | Select-Object Id,ProcessName,CPU,WorkingSet64 | ConvertTo-Json -Compress'], { timeout: 8000 });
  const next = new Map();
  if (!text) return { rows: [], next };
  let list;
  try { list = JSON.parse(text); } catch { return { rows: [], next }; }
  const rows = (Array.isArray(list) ? list : [list]).map((p) => {
    const secs = Number(p.CPU) || 0;
    next.set(p.Id, secs);
    const before = prev.get(p.Id);
    const cpu = before === undefined || dtSeconds <= 0 ? 0 : Math.max(0, (secs - before) / dtSeconds * 100);
    return { pid: p.Id, pname: String(p.ProcessName), pcpu: cpu, rss: Number(p.WorkingSet64) || 0, pstate: 'R' };
  });
  return { rows, next };
}

// The card sorts and filters, so send enough rows for either ordering to be
// right near the top without shipping every idle kernel thread each second.
function topProcs(rows, limit) {
  const keep = new Map();
  const take = (sorted) => { for (const r of sorted.slice(0, limit)) keep.set(r.pid, r); };
  take([...rows].sort((a, b) => b.pcpu - a.pcpu));
  take([...rows].sort((a, b) => b.rss - a.rss));
  return [...keep.values()];
}

// -------------------------------------------------------------------- sampler

class Sampler {
  constructor({ procLimit = 80 } = {}) {
    this.procLimit = procLimit;
    this.prevCpu = cpuTimes();
    this.prevNet = null;
    this.prevProcs = new Map();
    this.prevAt = Date.now();
    this.busy = false;
  }

  // One snapshot of everything, with rates computed against the previous call.
  // Resolves to null if the previous sample is still in flight.
  async sample() {
    if (this.busy) return null;
    this.busy = true;
    try {
      const now = Date.now();
      const dt = Math.max(0.001, (now - this.prevAt) / 1000);

      const nextCpu = cpuTimes();
      const cpu = cpuUsage(this.prevCpu, nextCpu);
      this.prevCpu = nextCpu;

      const procsP =
        PLATFORM === 'linux' ? linuxProcs(this.prevProcs, dt)
        : PLATFORM === 'win32' ? windowsProcs(this.prevProcs, dt)
        : psProcs().then((rows) => ({ rows, next: new Map() }));

      const [mem, counters, dsk, procs] = await Promise.all([memory(), netCounters(), disk(), procsP]);

      // Rates need two readings; report 0 for the first one.
      let rates = null;
      if (counters) {
        rates = this.prevNet
          ? { rx: Math.max(0, (counters.rx - this.prevNet.rx) / dt),
              tx: Math.max(0, (counters.tx - this.prevNet.tx) / dt) }
          : { rx: 0, tx: 0 };
        this.prevNet = counters;
      }

      this.prevProcs = procs.next;
      this.prevAt = now;

      // The keys are the field names of `Sample` in src/Pulse/Types.hs, whose
      // generic FromJSON instance decodes this; the two must stay in step.
      // `null` marks a metric this platform cannot provide.
      return {
        uptime: os.uptime(),
        cpuTotal: cpu.total,
        cpuCores: cpu.cores,
        loadAvg: os.loadavg(),
        memTotal: mem.total,
        memUsed: mem.used,
        swapTotal: mem.swapTotal,
        swapUsed: mem.swapUsed,
        netRx: rates ? rates.rx : null,
        netTx: rates ? rates.tx : null,
        diskTotal: dsk ? dsk.total : null,
        diskUsed: dsk ? dsk.used : null,
        procCount: procs.rows.length,
        procs: topProcs(procs.rows, this.procLimit),
      };
    } finally {
      this.busy = false;
    }
  }
}

module.exports = { Sampler, info, cpuUsage, topProcs };
