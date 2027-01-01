import { createServer } from 'node:http';
import { execFile, execFileSync, spawn } from 'node:child_process';
import { promisify } from 'node:util';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  KEY as THINKING_KEY,
  stateVersion as thinkingStateVersion,
  initState as initThinkingState,
  parseState as parseThinkingState,
  fold as foldThinking,
  viewOf as viewThinking,
  parseView as parseThinkingView,
} from './thinking/lib/projection.mjs';

export const name = 'dsh-island-thinking';

const execFileAsync = promisify(execFile);
const MODULE_DIR = path.dirname(fileURLToPath(import.meta.url));
export const CONTROL_PORT = 47913;
// 生产环境固定回环端口；只有测试进程可以用 DSH_ISLAND_TEST_MODE=1 临时改端口，避免用户环境出现两个端口真值。
export function controlPortForEnv(env = process.env) {
  if (env && env.DSH_ISLAND_TEST_MODE === '1' && env.DSH_ISLAND_CONTROL_PORT) {
    const port = Number(env.DSH_ISLAND_CONTROL_PORT);
    if (Number.isInteger(port) && port > 0 && port < 65536) return port;
  }
  return CONTROL_PORT;
}
const PORT = controlPortForEnv();
const ISLAND_SCRIPT = process.env.DSH_ISLAND_SCRIPT || path.join(MODULE_DIR, 'island', 'DshIsland.ps1');
const PWSH = process.env.DSH_PWSH || 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
const STATE_DIR = path.join(process.env.APPDATA || process.env.USERPROFILE || '.', 'DshIsland');
const SETTINGS_FILE = path.join(STATE_DIR, 'settings.json');
const PID_FILE = path.join(STATE_DIR, 'island-pids.json');
// 默认值单一来源：island/defaults.json（PS 侧的 DshIsland.ps1 也读同一份）。
function clampScale(value) { const n = Number(value); return Number.isFinite(n) ? Math.max(0.8, Math.min(1, n)) : 1; }
const DEFAULTS = (() => { try { const r = JSON.parse(fs.readFileSync(path.join(MODULE_DIR, 'island', 'defaults.json'), 'utf8')); return { enabled: r.enabled !== false, backgroundOnly: r.backgroundOnly !== false, transparent: r.transparent !== false, clickThrough: r.clickThrough === true, completionPulse: r.completionPulse !== false, scale: clampScale(r.scale), hotkey: typeof r.hotkey === 'string' ? r.hotkey : '', backdrop: r.backdrop === 'acrylic' ? 'acrylic' : 'solid' }; } catch { return { enabled: true, backgroundOnly: true, transparent: true, clickThrough: false, completionPulse: true, scale: 1, hotkey: '', backdrop: 'solid' }; } })();
const WATCHDOG_MS = Math.max(1000, Number(process.env.DSH_ISLAND_WATCHDOG_MS || 3000));
const START_COOLDOWN_MS = Math.max(0, Number(process.env.DSH_ISLAND_START_COOLDOWN_MS || 2000));
const STOP_WAIT_MS = 5000;
const MAX_BODY_BYTES = 16384;
const PROJECTION_TIMEOUT_MS = Math.max(50, Number(process.env.DSH_ISLAND_PROJECTION_TIMEOUT_MS || 1500));
// 陈旧清扫要现起一个 pwsh 做 CIM 枚举（实测约 0.5s CPU）；孤儿岛进程只在崩溃后才出现，10 分钟足够。
const STALE_SWEEP_MS = Math.max(10000, Number(process.env.DSH_ISLAND_STALE_SWEEP_MS || 600000));
const LISTEN_RETRY_MS = 1500;
const DISCOVERY_TTL_MS = 20000;

function withThinkingProjections(ctx, timeoutMs = PROJECTION_TIMEOUT_MS) {
  return new Promise(resolve => {
    let settled = false;
    let timer = null;
    const finish = value => {
      if (settled) return;
      settled = true;
      if (timer) clearTimeout(timer);
      resolve(value);
    };
    try {
      if (typeof ctx?.get === 'function') {
        const direct = ctx.get('sessionProjections');
        if (direct && typeof direct.register === 'function') {
          finish({ sessionProjections: direct });
          return;
        }
      }
      if (typeof ctx?.inject === 'function') {
        timer = setTimeout(() => {
          console.warn('[dsh-island-thinking] sessionProjections 注入超时：思考面板停用');
          finish(null);
        }, timeoutMs);
        ctx.inject(['sessionProjections'], scoped => finish(scoped));
        return;
      }
    } catch { /* 退回直接取服务 */ }
    finish(ctx);
  });
}

export function registerThinkingProjection(ctx, options = {}) {
  let projection = null;
  let closed = false;

  Promise.resolve()
    .then(() => withThinkingProjections(ctx, options.timeoutMs))
    .then((scoped) => {
      const projections = scoped === null ? null : scoped.sessionProjections;
      if (!projections || typeof projections.register !== 'function') {
        console.warn('[dsh-island-thinking] 宿主没有 sessionProjections：思考面板停用');
        return null;
      }
      return projections.register({
        key: THINKING_KEY,
        stateVersion: thinkingStateVersion,
        stateSchema: { parse: parseThinkingState },
        init: header => initThinkingState(header),
        apply: foldThinking,
        wire: { viewSchema: { parse: parseThinkingView }, view: viewThinking, summary: false },
      });
    })
    .then((registered) => {
      if (closed) {
        try { registered?.dispose?.(); } catch { /* already gone */ }
        return;
      }
      projection = registered;
    })
    .catch((error) => {
      console.error('[dsh-island-thinking] thinking projection register failed:', error?.message ?? error);
    });

  return () => {
    closed = true;
    try { projection?.dispose?.(); } catch { /* ignore */ }
  };
}

let watchdogTimer = null;
let listenRetryTimer = null;
let disposed = false;
let starting = null;
let startingGeneration = -1;
let lastStartAttempt = 0;
let runtimeGeneration = 0;
let stopEpoch = 0;
const launchedPids = new Set();
let persistedPidsUnverified = false;
for (const pid of readPidFile()) { launchedPids.add(pid); persistedPidsUnverified = true; }
let runningProbe = null;
let runningCacheAt = 0;
let runningCacheValue = false;
let watchdogBusy = false;
let staleSweepAt = 0;
let lastDiscoveryAt = 0;

function delay(ms) { return new Promise(resolve => setTimeout(resolve, ms)); }

function readPidFile() {
  try {
    const value = JSON.parse(fs.readFileSync(PID_FILE, 'utf8'));
    const list = Array.isArray(value) ? value : value?.pids;
    return Array.isArray(list)
      ? list.map(Number).filter(pid => Number.isInteger(pid) && pid > 0)
      : [];
  } catch {
    return [];
  }
}

function writePidFile() {
  try {
    fs.mkdirSync(STATE_DIR, { recursive: true });
    const temp = PID_FILE + '.tmp-' + process.pid;
    fs.writeFileSync(temp, JSON.stringify([...launchedPids]), 'utf8');
    fs.renameSync(temp, PID_FILE);
  } catch { /* 状态文件只是加速提示，失败不影响控制服务 */ }
}

function rememberPids(pids) {
  let changed = false;
  for (const pid of pids) {
    if (Number.isInteger(pid) && pid > 0 && !launchedPids.has(pid)) { launchedPids.add(pid); changed = true; }
  }
  if (changed) writePidFile();
}

function forgetPids(pids) {
  let changed = false;
  for (const pid of pids) if (launchedPids.delete(pid)) changed = true;
  if (changed) writePidFile();
}

export function isPidAlive(pid) {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    return error?.code === 'EPERM';
  }
}

function killPid(pid, signal = 'SIGTERM') {
  try { process.kill(pid, signal); } catch { /* 已退出或无权限 */ }
}

// 五个布尔开关的唯一归一化入口：类型不对就落回 base —— 写设置时 base 是当前已保存的值，
// 读文件时是 defaults。写错一个键的类型不该把别的键（或同名键）重置成默认。
function normalizeSettings(raw, base = DEFAULTS) {
  const source = raw && typeof raw === 'object' ? raw : {};
  const value = {};
  for (const key of Object.keys(DEFAULTS)) {
    if (typeof DEFAULTS[key] === 'boolean') {
      const fallback = typeof base?.[key] === 'boolean' ? base[key] : DEFAULTS[key];
      value[key] = typeof source[key] === 'boolean' ? source[key] : fallback;
    } else if (key === 'scale') {
      // 尺寸是 0.8–1.0 的数字；传进来别的东西就落回当前值（写设置）/默认值（读文件）。
      const fallback = Number.isFinite(Number(base?.[key])) ? Number(base[key]) : DEFAULTS.scale;
      value[key] = clampScale(typeof source[key] === 'number' && Number.isFinite(source[key]) ? source[key] : fallback);
    } else if (key === 'backdrop') {
      // 只有 solid / acrylic 两个值，别的都落回当前值（写设置）或默认值（读文件）。
      const fallback = base?.backdrop === 'acrylic' ? 'acrylic' : DEFAULTS.backdrop;
      value[key] = source[key] === 'acrylic' || source[key] === 'solid' ? source[key] : fallback;
    } else {
      // 快捷键是字符串（如 "Ctrl+Alt+I"，空 = 用内置候选），长度截断防脏数据。
      const fallback = typeof base?.[key] === 'string' ? base[key] : DEFAULTS.hotkey;
      value[key] = typeof source[key] === 'string' ? source[key].trim().slice(0, 32) : fallback;
    }
  }
  return value;
}

function readSettings() {
  try {
    return normalizeSettings(JSON.parse(fs.readFileSync(SETTINGS_FILE, 'utf8')));
  } catch {
    return { ...DEFAULTS };
  }
}

function writeSettings(next) {
  fs.mkdirSync(STATE_DIR, { recursive: true });
  let prev = {};
  try { const raw = JSON.parse(fs.readFileSync(SETTINGS_FILE, 'utf8')); if (raw && typeof raw === 'object') prev = raw; } catch {}
  const value = { ...prev, ...normalizeSettings(next, prev) };
  const temp = SETTINGS_FILE + '.tmp-' + process.pid + '-' + Date.now();
  fs.writeFileSync(temp, JSON.stringify(value, null, 2) + '\n', 'utf8');
  try {
    fs.renameSync(temp, SETTINGS_FILE);
  } catch (error) {
    try { fs.rmSync(temp, { force: true }); } catch {}
    throw error;
  }
  return value;
}

function ensureSettings() {
  if (!fs.existsSync(SETTINGS_FILE)) writeSettings(DEFAULTS);
  return readSettings();
}

function buildPidScript({ stale = false } = {}) {
  const target = "'" + String(ISLAND_SCRIPT).replace(/'/g, "''") + "'";
  const base = "Get-CimInstance Win32_Process -Filter \"Name='pwsh.exe'\" | Where-Object { $_.CommandLine -and $_.CommandLine -match '-File\\s+.*DshIsland\\.ps1' -and $_.CommandLine -notmatch '-Command\\s'";
  if (stale) {
    return base + " -and (-not $_.CommandLine.Contains(" + target + ")) } | Select-Object -ExpandProperty ProcessId";
  }
  return base + " -and $_.CommandLine.Contains(" + target + ") } | Select-Object -ExpandProperty ProcessId";
}

function parsePids(stdout) {
  return String(stdout || '').split(/\s+/).map(v => Number(v)).filter(v => Number.isInteger(v) && v > 0);
}

async function islandPids(options = {}) {
  try {
    const { stdout } = await execFileAsync(PWSH, ['-NoProfile', '-Command', buildPidScript(options)], { windowsHide: true, timeout: 5000 });
    return parsePids(stdout);
  } catch {
    return [];
  }
}

function islandPidsSync(options = {}) {
  try {
    const stdout = execFileSync(PWSH, ['-NoProfile', '-Command', buildPidScript(options)], { windowsHide: true, timeout: 5000, encoding: 'utf8' });
    return parsePids(stdout);
  } catch {
    return [];
  }
}

async function pidsAlive(pids) {
  return pids.filter(isPidAlive);
}

async function isRunning() {
  const now = Date.now();
  if (now - runningCacheAt < 1200) return runningCacheValue;
  if (runningProbe) return runningProbe;
  runningProbe = (async () => {
    if (persistedPidsUnverified) {
      persistedPidsUnverified = false;
      const discovered = new Set(await islandPids());
      for (const pid of [...launchedPids]) if (!discovered.has(pid)) launchedPids.delete(pid);
      for (const pid of discovered) launchedPids.add(pid);
      writePidFile();
    }
    const known = [...launchedPids];
    if (known.length) {
      const alive = await pidsAlive(known);
      for (const pid of known) if (!alive.includes(pid)) launchedPids.delete(pid);
      if (alive.length !== known.length) writePidFile();
      if (alive.length > 0) return true;
    }
    // 兜底的全量 CIM 发现很贵（每次 spawn 一个 pwsh）。只在 pidfile 缺失/失效且上次发现已过 TTL 时才做，
    // 避免 watchdog/面板轮询在稳态下每几秒起一个 pwsh。
    const discoveryNow = Date.now();
    if (discoveryNow - lastDiscoveryAt < DISCOVERY_TTL_MS) return false;
    lastDiscoveryAt = discoveryNow;
    const discovered = await islandPids();
    if (discovered.length) rememberPids(discovered);
    return discovered.length > 0;
  })();
  try {
    const value = await runningProbe;
    runningCacheAt = Date.now();
    runningCacheValue = value;
    return value;
  } finally {
    runningProbe = null;
  }
}

async function stopPids(pids) {
  const list = [...new Set(pids)].filter(isPidAlive);
  if (!list.length) { forgetPids(pids); return; }
  for (const pid of list) killPid(pid);
  const deadline = Date.now() + STOP_WAIT_MS;
  let alive = list;
  while (Date.now() < deadline) {
    alive = await pidsAlive(list);
    if (alive.length === 0) { forgetPids(list); return; }
    await delay(100);
  }
  for (const pid of alive) killPid(pid, 'SIGKILL');
  await delay(50);
  forgetPids(list);
}

function stopPidsSync(pids) {
  const list = [...new Set(pids)].filter(isPidAlive);
  for (const pid of list) killPid(pid, 'SIGTERM');
  forgetPids(pids);
}

function spawnIslandProcess() {
  return new Promise((resolve, reject) => {
    const args = ['-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ISLAND_SCRIPT];
    const child = spawn(PWSH, args, {
      cwd: path.dirname(ISLAND_SCRIPT),
      windowsHide: true,
      stdio: 'ignore',
      env: { ...process.env, DSH_ISLAND_CONTROL_PORT: String(controlPortForEnv()) },
    });
    let settled = false;
    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      try { child.unref(); } catch {}
      resolve(child.pid);
    }, 3000);
    if (typeof timer.unref === 'function') timer.unref();
    child.once('error', error => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      reject(error);
    });
    child.once('spawn', () => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      try { child.unref(); } catch {}
      resolve(child.pid);
    });
  });
}

async function startIsland(gen = runtimeGeneration) {
  if (disposed || gen !== runtimeGeneration) return;
  if (await isRunning()) return;
  if (disposed || gen !== runtimeGeneration) return;
  if (!fs.existsSync(ISLAND_SCRIPT)) throw new Error('找不到灵动岛脚本: ' + ISLAND_SCRIPT);
  if (!readSettings().enabled) return;
  const now = Date.now();
  if (now - lastStartAttempt < START_COOLDOWN_MS) return;
  lastStartAttempt = now;
  const epoch = stopEpoch;
  const pid = await spawnIslandProcess();
  const launched = Number.isInteger(pid) && pid > 0 ? [pid] : [];
  rememberPids(launched);
  runningCacheAt = 0;
  runningCacheValue = false;
  if (disposed || gen !== runtimeGeneration || epoch !== stopEpoch || !readSettings().enabled) {
    try { await stopPids(launched); } catch {}
  }
}

async function ensureStarted(gen = runtimeGeneration) {
  if (starting && startingGeneration === gen) return starting;
  const promise = (async () => {
    if (disposed || gen !== runtimeGeneration) return;
    if (await isRunning()) return;
    if (disposed || gen !== runtimeGeneration) return;
    await startIsland(gen);
  })().finally(() => {
    if (starting === promise) {
      starting = null;
      startingGeneration = -1;
    }
  });
  starting = promise;
  startingGeneration = gen;
  return promise;
}

async function stopIsland() {
  stopEpoch += 1;
  const pending = starting;
  if (pending) { try { await pending; } catch {} }
  const known = [...launchedPids];
  if (known.some(isPidAlive)) await stopPids(known);
  // pidfile 里有 pid 时不用再起 pwsh 做全量 CIM 发现：自己拉起的岛都记在 pidfile 里，
  // 孤儿进程交给 watchdog 的陈旧清扫（10 分钟一次）。
  else { if (known.length) forgetPids(known); await stopPids(await islandPids()); }
  runningCacheAt = 0;
  runningCacheValue = false;
}

function stopIslandSync() {
  const known = [...launchedPids];
  const aliveKnown = known.filter(isPidAlive);
  if (aliveKnown.length) {
    stopPidsSync(aliveKnown);
    forgetPids(known);
    return;
  }
  // 已知 PID 全为死 PID 时，PID 文件可能是陈旧的；再按 CIM 扫描一次真实进程。
  if (known.length) forgetPids(known);
  const discovered = islandPidsSync();
  if (discovered.length) stopPidsSync(discovered);
}

async function cleanupStaleIsland() {
  const stale = await islandPids({ stale: true });
  if (stale.length) await stopPids(stale);
}

function stopWatchdog() {
  if (watchdogTimer) {
    clearInterval(watchdogTimer);
    watchdogTimer = null;
  }
}

function startWatchdog(gen = runtimeGeneration) {
  stopWatchdog();
  watchdogTimer = setInterval(async () => {
    if (disposed || gen !== runtimeGeneration || watchdogBusy) return;
    watchdogBusy = true;
    try {
      const settings = readSettings();
      if (settings.enabled) {
        if (Date.now() - staleSweepAt >= STALE_SWEEP_MS) {
          staleSweepAt = Date.now();
          await cleanupStaleIsland();
        }
        if (!(await isRunning())) await ensureStarted(gen);
      } else if (await isRunning()) {
        await stopIsland();
      }
    } catch (error) {
      console.error('[dsh-island-thinking] watchdog failed:', error?.message ?? error);
    } finally {
      watchdogBusy = false;
    }
  }, WATCHDOG_MS);
  if (typeof watchdogTimer.unref === 'function') watchdogTimer.unref();
}

async function bootstrap(gen = runtimeGeneration) {
  if (disposed || gen !== runtimeGeneration) return;
  try {
    if (process.env.DSH_ISLAND_SKIP_STALE !== '1') await cleanupStaleIsland();
    staleSweepAt = Date.now();
    if (disposed || gen !== runtimeGeneration) return;
    const settings = readSettings();
    if (settings.enabled) await ensureStarted(gen);
  } catch (error) {
    console.error('[dsh-island-thinking] bootstrap failed:', error?.message ?? error);
  }
}

async function snapshot() {
  const settings = readSettings();
  // 这里不要绕过 CIM 发现 TTL：面板每 3 秒轮询一次 /state，岛停着时每次都要现起一个 pwsh
  // 去扫进程（几百毫秒 CPU）。pidfile 里的活进程判断本来就是实时的，够用。
  return { settings, running: await isRunning(), port: PORT, script: ISLAND_SCRIPT, watchdogMs: WATCHDOG_MS };
}

export function allowedOrigin(origin) {
  if (!origin) return null;
  try {
    const url = new URL(origin);
    // DSH Desktop loads its renderer from the registered dsh-app:// scheme.
    // The settings card must be able to fetch the loopback control API, so
    // echo that origin back as well; the server still binds to 127.0.0.1.
    if (url.protocol === 'dsh-app:' || url.protocol === 'app:' || url.protocol === 'file:') return origin;
    return url.hostname === '127.0.0.1' || url.hostname === 'localhost' || url.hostname === '[::1]' || url.hostname === '::1' ? origin : null;
  } catch {
    return null;
  }
}

function cors(req, res) {
  const origin = allowedOrigin(req.headers.origin);
  if (origin) {
    res.setHeader('Access-Control-Allow-Origin', origin);
    res.setHeader('Vary', 'Origin');
  }
  res.setHeader('Access-Control-Allow-Methods', 'GET,POST,OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, X-Dsh-Island-Client');
  res.setHeader('Access-Control-Max-Age', '600');
}

function send(req, res, status, value) {
  cors(req, res);
  res.statusCode = status;
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  res.end(JSON.stringify(value));
}

async function readBody(req) {
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > MAX_BODY_BYTES) {
      const error = new Error('request body too large');
      error.statusCode = 413;
      throw error;
    }
    chunks.push(chunk);
  }
  if (!chunks.length) return {};
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch {
    const error = new Error('invalid json body');
    error.statusCode = 400;
    throw error;
  }
}

function closeServer(server) {
  return new Promise(resolve => {
    if (!server || typeof server.close !== 'function') return resolve();
    let settled = false;
    const finish = () => {
      if (settled) return;
      settled = true;
      resolve();
    };
    try { if (typeof server.closeIdleConnections === 'function') server.closeIdleConnections(); } catch {}
    try { if (typeof server.closeAllConnections === 'function') server.closeAllConnections(); } catch {}
    try { server.close(finish); } catch { finish(); }
    const timer = setTimeout(finish, 2000);
    if (typeof timer.unref === 'function') timer.unref();
  });
}

function listenServer(server) {
  return new Promise((resolve, reject) => {
    const onError = error => {
      server.off('listening', onListening);
      reject(error);
    };
    const onListening = () => {
      server.off('error', onError);
      resolve();
    };
    server.once('error', onError);
    server.once('listening', onListening);
    server.listen(PORT, '127.0.0.1');
  });
}

function ensureExitHandler() {
  if (globalThis.__dshIslandExitHandlerInstalled) return;
  globalThis.__dshIslandExitHandlerInstalled = true;
  // 热重载会替换 __dshIslandControlCleanup；退出时读全局最新清理函数，不能闭包绑定首次加载的 launchedPids。
  process.once('exit', () => {
    try {
      if (typeof globalThis.__dshIslandControlCleanup === 'function') globalThis.__dshIslandControlCleanup();
      else stopIslandSync();
    } catch {}
  });
}

// 宿主服务的候选源解析（ctx.agents / ctx.get('agents') / ctx.reflect / ctx.root）。
function resolveService(ctx, key) {
  const cands = [];
  try { cands.push(ctx?.[key]); } catch {}
  try { cands.push(typeof ctx?.get === 'function' ? ctx.get(key) : undefined); } catch {}
  try { cands.push(ctx?.reflect && typeof ctx.reflect.get === 'function' ? ctx.reflect.get(key) : undefined); } catch {}
  try { cands.push(ctx?.root && ctx.root[key]); } catch {}
  for (const it of cands) { if (it && typeof it === 'object') return it; }
  return null;
}
// 宿主里 agent 的 id 是 'session-<uuid>'，而快照和接口传的是裸 uuid：两种都得命中。
// 只查裸 uuid 会让 agents.get() 永远 undefined —— 打断退化成「当前没有在跑的回复」，暂停退化成 no-agent。
function findAgent(agents, sessionId) {
  if (!agents || !sessionId) return null;
  const ids = [sessionId, 'session-' + sessionId];
  if (typeof agents.get === 'function') {
    for (const id of ids) { try { const hit = agents.get(id); if (hit) return hit; } catch {} }
  }
  let list = [];
  try { list = typeof agents.list === 'function' ? agents.list() : []; } catch {}
  for (const it of Array.isArray(list) ? list : []) {
    if (!it) continue;
    const sid = it.session && it.session.id;
    if (ids.includes(it.id) || ids.includes(sid)) return it;
  }
  return null;
}

// 打断：0.4.x 宿主走 agents 服务的 cancel()（只停当前轮，保留待处理 inbox）。
// 旧版宿主没有 agents 服务，才退回 client.js 那套「retain → ready → session.cancel()/steer」逻辑；
// client.js 是浏览器 CJS bundle（require('react')）、这里是 node ESM，无法共享模块而不动打包边界，
// 所以那套保留一份副本 —— 改它时请同步 client.js 的 ready 超时(4000)与文本。
async function abortSession(ctx, sessionId) {
  if (!sessionId) return { ok: false, reason: 'no-session-id' };
  const agents = resolveService(ctx, 'agents');
  if (agents && (typeof agents.get === 'function' || typeof agents.list === 'function')) {
    try {
      const agent = findAgent(agents, sessionId);
      if (!agent) return { ok: false, reason: 'no-agent' };
      if (agent.status !== 'running') return { ok: false, reason: 'not-running' };
      agent.cancel({ kind: 'user' }, { keepInbox: true });
      return { ok: true, via: 'agent-cancel' };
    } catch (error) {
      return { ok: false, reason: String(error?.message ?? error) };
    }
  }
  const sessions = resolveService(ctx, 'sessions');
  if (!sessions || typeof sessions.retain !== 'function') return { ok: false, reason: 'no-sessions-service' };
  let ref = null;
  try {
    ref = sessions.retain(sessionId, { source: 'island-abort' });
    const held = await Promise.race([
      Promise.resolve(ref.ready),
      delay(3500).then(() => { throw new Error('session-ready-timeout'); }),
    ]);
    const session = held && typeof held.prompt === 'function' ? held : (held && (held.session ?? held.binding));
    // 优先用会话原生 cancel()：只停止当前轮并保留待处理 inbox，不会把一条文字当成新的用户输入再跑一轮。
    if (session && typeof session.cancel === 'function') {
      const result = await session.cancel();
      if (result && result.ok === false) throw new Error(result.error?.message || 'cancel-rejected');
      return { ok: true, via: 'cancel' };
    }
    // 旧版 DSH 没有 cancel()：退回 steer，文本压到最小，避免污染会话历史。
    if (!session || typeof session.prompt !== 'function') throw new Error('no-session-handle');
    await session.prompt([{ type: 'text', text: '（灵动岛）中断' }], 'steer');
    return { ok: true, via: 'steer' };
  } catch (error) {
    return { ok: false, reason: String(error?.message ?? error) };
  } finally {
    try { if (ref && typeof ref.release === 'function') ref.release(); } catch {}
  }
}

// 暂停/恢复：和宿主面板同一个入口 —— commands 服务执行 /deep-ptc-task-control。
// 以前是在 DSH 窗口里按名字找「暂停」按钮再点像素坐标，宿主根本没有这个按钮，永远点空。
// 副作用：命令处理器自己会做 rev 校验与 kick（恢复后自动续跑一轮），这里不要重复实现。
export async function taskControl(ctx, { sessionId, op, rev }) {
  if (!sessionId) return { ok: false, reason: 'no-session-id' };
  // 只读探针：给「暂停按钮为什么没生效」这类现场问题一条可测的路，不写任何状态。
  if (op === 'probe') {
    const agents = resolveService(ctx, 'agents');
    const commands = resolveService(ctx, 'commands');
    const agent = findAgent(agents, sessionId);
    return { ok: true, op: 'probe', hasAgent: Boolean(agent), status: agent ? agent.status : undefined,
      hasAgents: Boolean(agents), hasCommands: Boolean(commands && typeof commands.execute === 'function') };
  }
  if (op !== 'pause' && op !== 'resume') return { ok: false, reason: 'bad-op' };
  if (op === 'resume' && !Number.isSafeInteger(rev)) return { ok: false, reason: 'no-rev' };
  const agents = resolveService(ctx, 'agents');
  const commands = resolveService(ctx, 'commands');
  if (!agents || typeof agents.get !== 'function') return { ok: false, reason: 'no-agents-service' };
  if (!commands || typeof commands.execute !== 'function') return { ok: false, reason: 'no-commands-service' };
  const agent = findAgent(agents, sessionId);
  if (!agent) return { ok: false, reason: 'no-agent', text: '这条会话没有正在运行的 agent' };
  const request = { op, sessionId, via: 'panel' };
  if (op === 'resume') request.rev = rev;
  try {
    const out = await commands.execute(agent, '/deep-ptc-task-control ' + JSON.stringify(request), [], new AbortController().signal);
    // commands.execute() 返回 { commandId, result: { kind, text } } —— 不是处理器的返回值本身。
    // 直接读 out.kind 会永远 undefined，于是 stale/not-paused 都被当成成功，按钮就开始说谎。
    if (!out) return { ok: false, reason: 'no-command', text: '' };
    const settled = out.result && typeof out.result === 'object' ? out.result : out;
    const text = typeof settled.text === 'string' ? settled.text : '';
    if (settled.kind === 'error') return { ok: false, reason: 'rejected', text };
    return { ok: true, via: 'task-control', text };
  } catch (error) {
    return { ok: false, reason: String(error?.message ?? error) };
  }
}

// 等待态卡片：岛上直接回答/确认，走宿主同一条命令 /deep-ptc-card-act。
// 只放行 answer 与 act：dismiss、unanswer 和 message 语义的伪回答都不从岛上发。
// 不传 sessionId：宿主拿它和 session.id 比对，传裸 uuid 反而会被判成「另一条会话」。
export async function cardAction(ctx, { sessionId, id, rev, action, answers, key }) {
  if (!sessionId) return { ok: false, reason: 'no-session-id' };
  if (!id) return { ok: false, reason: 'no-card-id' };
  if (!Number.isSafeInteger(rev) || rev < 0) return { ok: false, reason: 'no-rev' };
  if (action !== 'answer' && action !== 'act') return { ok: false, reason: 'bad-action' };
  if (action === 'act' && (typeof key !== 'string' || !key)) return { ok: false, reason: 'no-key' };
  const agents = resolveService(ctx, 'agents');
  const commands = resolveService(ctx, 'commands');
  if (!agents || typeof agents.get !== 'function') return { ok: false, reason: 'no-agents-service' };
  if (!commands || typeof commands.execute !== 'function') return { ok: false, reason: 'no-commands-service' };
  const agent = findAgent(agents, sessionId);
  if (!agent) return { ok: false, reason: 'no-agent', text: '这条会话没有正在运行的 agent' };
  const request = { id, rev, action, via: 'island' };
  if (action === 'answer') request.answers = answers && typeof answers === 'object' ? answers : {};
  else request.key = key;
  try {
    const out = await commands.execute(agent, '/deep-ptc-card-act ' + JSON.stringify(request), [], new AbortController().signal);
    if (!out) return { ok: false, reason: 'no-command', text: '' };
    const settled = out.result && typeof out.result === 'object' ? out.result : out;
    const text = typeof settled.text === 'string' ? settled.text : '';
    if (settled.kind === 'error') return { ok: false, reason: 'rejected', text };
    return { ok: true, via: 'card-act', text };
  } catch (error) {
    return { ok: false, reason: String(error?.message ?? error) };
  }
}

// 岛靠 projcache 文件的 mtime 感知等待卡，而宿主默认 writeIntervalMs=5000 才落盘：
// 发卡后要等满 5 秒岛才展开，作答后卡片还要赖 5 秒才消失。
// 卡片事件一出现就立刻 checkpoint 一次，把这 5 秒压到一次写盘（实测 ~300ms 岛就刷新）。
const CARD_FLUSH_EVENTS = new Set([
  'plugin:dsh-deep-ptc-mode/cards',
  'plugin:dsh-deep-ptc-mode/project-proposal',
  // 用户一开口，ledger 会把还开着的卡打断：状态变化挂在 user/message 上，没有单独的卡片事件。
  'user/message',
]);
export function flushCardCheckpoint(ctx, session, event) {
  if (!CARD_FLUSH_EVENTS.has(event?.type)) return false;
  const cache = resolveService(ctx, 'sessionProjectionCache');
  if (!cache || typeof cache.write !== 'function') return false;
  // 监听器里投影状态可能还没折完：放到下一轮事件循环再写，读到的才是新状态。
  setImmediate(() => {
    try {
      const pending = cache.write(session);
      if (pending && typeof pending.catch === 'function') pending.catch(() => {});
    } catch {}
  });
  return true;
}

// POST /settings 之后的进程动作：backdrop 只在建窗口时读一次，改了必须重启岛进程才生效。
export function settingsEffect(prev, next) {
  return { stop: !next.enabled, restart: !!next.enabled && next.backdrop !== prev.backdrop };
}

export function apply(ctx) {
  const previousCleanup = globalThis.__dshIslandControlCleanup;
  const previousServer = globalThis.__dshIslandControlServer;
  if (typeof previousCleanup === 'function') {
    try {
      const pending = previousCleanup();
      if (pending && typeof pending.catch === 'function') pending.catch(() => {});
    } catch {}
  }

  const gen = ++runtimeGeneration;
  disposed = false;
  lastStartAttempt = 0;
  starting = null;
  startingGeneration = -1;
  let disposeThinking = null;
  let offCardFlush = null;
  ensureSettings();

  const server = createServer(async (req, res) => {
    try {
      if (req.method === 'OPTIONS') { send(req, res, 204, {}); return; }
      if (disposed || gen !== runtimeGeneration) { send(req, res, 503, { error: 'island control is not active' }); return; }
      // 浏览器来源的写操作必须带自定义头，阻止任意网页跨站 POST；本机进程调用（无 Origin）保持兼容。
      if (req.method !== 'GET' && req.headers.origin && req.headers['x-dsh-island-client'] !== '1') {
        send(req, res, 403, { error: 'forbidden origin' });
        return;
      }
      const url = new URL(req.url || '/', 'http://127.0.0.1');
      if (req.method === 'GET' && (url.pathname === '/state' || url.pathname === '/api/state')) {
        send(req, res, 200, await snapshot());
        return;
      }
      if (req.method === 'POST' && (url.pathname === '/settings' || url.pathname === '/api/settings')) {
        const body = await readBody(req);
        const prev = readSettings();
        const next = writeSettings({ ...prev, ...body });
        if (url.searchParams.get('fast') === '1') {
          send(req, res, 200, { settings: next });
          return;
        }
        const effect = settingsEffect(prev, next);
        if (effect.stop) await stopIsland();
        else { if (effect.restart) await stopIsland(); await ensureStarted(gen); }
        send(req, res, 200, await snapshot());
        return;
      }
      if (req.method === 'POST' && (url.pathname === '/start' || url.pathname === '/api/start')) {
        const next = writeSettings({ ...readSettings(), enabled: true });
        await ensureStarted(gen);
        send(req, res, 200, { ...(await snapshot()), settings: next });
        return;
      }
      if (req.method === 'POST' && (url.pathname === '/stop' || url.pathname === '/api/stop')) {
        writeSettings({ ...readSettings(), enabled: false });
        await stopIsland();
        send(req, res, 200, await snapshot());
        return;
      }
      if (req.method === 'POST' && (url.pathname === '/task-control' || url.pathname === '/api/task-control')) {
        const body = await readBody(req);
        const result = await taskControl(ctx, {
          sessionId: String(body?.sessionId || ''),
          op: String(body?.op || ''),
          rev: Number.isSafeInteger(body?.rev) ? body.rev : undefined,
        });
        send(req, res, result.ok ? 200 : 202, result);
        return;
      }
      if (req.method === 'POST' && (url.pathname === '/card-act' || url.pathname === '/api/card-act')) {
        const body = await readBody(req);
        const result = await cardAction(ctx, {
          sessionId: String(body?.sessionId || ''),
          id: String(body?.id || ''),
          rev: Number(body?.rev),
          action: String(body?.action || ''),
          answers: body?.answers,
          key: body?.key === undefined ? undefined : String(body.key),
        });
        send(req, res, result.ok ? 200 : 202, result);
        return;
      }
      if (req.method === 'POST' && (url.pathname === '/abort' || url.pathname === '/api/abort')) {
        const body = await readBody(req);
        const result = await abortSession(ctx, String(body?.sessionId || ''));
        send(req, res, result.ok ? 200 : 202, result);
        return;
      }
      send(req, res, 404, { error: 'not found' });
    } catch (error) {
      send(req, res, error?.statusCode || 500, { error: error?.message ?? String(error) });
    }
  });
  server.on('error', error => console.error('[dsh-island-thinking] server error:', error?.message ?? error));

  const cleanup = () => {
    if (gen !== runtimeGeneration) return undefined;
    disposed = true;
    runtimeGeneration += 1;
    stopWatchdog();
    if (listenRetryTimer) { clearTimeout(listenRetryTimer); listenRetryTimer = null; }
    try { if (typeof disposeThinking === 'function') disposeThinking(); } catch {}
    try { if (typeof offCardFlush === 'function') offCardFlush(); } catch {}
    offCardFlush = null;
    const close = closeServer(server);
    try { stopIslandSync(); } catch {}
    try { if (globalThis.__dshIslandControlServer === server) globalThis.__dshIslandControlServer = null; } catch {}
    try { if (globalThis.__dshIslandControlCleanup === cleanup) globalThis.__dshIslandControlCleanup = null; } catch {}
    return close;
  };

  globalThis.__dshIslandControlServer = server;
  globalThis.__dshIslandControlCleanup = cleanup;
  ensureExitHandler();
  disposeThinking = registerThinkingProjection(ctx);
  // 宿主 ctx 的监听器随 fiber 自动回收；这里留 disposer 是为了热重载时立刻摘掉旧的。
  try {
    offCardFlush = typeof ctx?.on === 'function'
      ? ctx.on('session/event', (session, event) => { try { flushCardCheckpoint(ctx, session, event); } catch {} })
      : null;
  } catch { offCardFlush = null; }

  const activate = async () => {
    try {
      if (previousServer && previousServer !== server) await closeServer(previousServer);
      if (disposed || gen !== runtimeGeneration) return;
      await listenServer(server);
      if (disposed || gen !== runtimeGeneration) { try { server.close(); } catch {} return; }
      startWatchdog(gen);
      void bootstrap(gen).catch(error => console.error('[dsh-island-thinking] start failed:', error?.message ?? error));
    } catch (error) {
      console.error('[dsh-island-thinking] server start failed:', error?.message ?? error);
      if (!disposed && gen === runtimeGeneration && listenRetryTimer === null) {
        listenRetryTimer = setTimeout(() => {
          listenRetryTimer = null;
          if (disposed || gen !== runtimeGeneration) return;
          void activate();
        }, LISTEN_RETRY_MS);
        if (typeof listenRetryTimer.unref === 'function') listenRetryTimer.unref();
      }
    }
  };
  void activate();

  if (typeof ctx?.effect === 'function') {
    ctx.effect(() => cleanup);
  }
}
