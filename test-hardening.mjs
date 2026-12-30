import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { pickPort } from './port-pick.mjs';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-hardening-'));
const appdata = path.join(root, 'appdata');
fs.mkdirSync(path.join(appdata, 'DshIsland'), { recursive: true });
fs.writeFileSync(path.join(appdata, 'DshIsland', 'settings.json'), JSON.stringify({ enabled: false, backgroundOnly: true }), 'utf8');
const script = path.join(root, 'DshIsland.ps1');
fs.writeFileSync(script, 'param([switch]$Smoke,[switch]$UiSmoke)\nStart-Sleep -Seconds 600\n', 'utf8');
const port = await pickPort();
process.env.APPDATA = appdata;
process.env.DSH_ISLAND_SCRIPT = script;
process.env.DSH_ISLAND_TEST_MODE = '1';
process.env.DSH_ISLAND_CONTROL_PORT = String(port);
process.env.DSH_ISLAND_SKIP_STALE = '1';
process.env.DSH_ISLAND_WATCHDOG_MS = '10000';

const csc = 'C:/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe';
const fakeExe = path.join(root, 'fakepwsh.exe');
const fakeCs = path.join(root, 'fake.cs');
fs.writeFileSync(fakeCs, [
  'using System;',
  'using System.IO;',
  'public class ProbePwsh {',
  '  public static int Main(string[] args) {',
  '    var log = Environment.GetEnvironmentVariable("DSH_ISLAND_PROBE_LOG");',
  '    if (!string.IsNullOrEmpty(log)) File.AppendAllText(log, "probe\\n");',
  '    return 1;',
  '  }',
  '}',
].join('\n'), 'utf8');
execFileSync(csc, ['/nologo', '/target:exe', '/out:' + fakeExe, fakeCs], { windowsHide: true, timeout: 120000 });
const probeLog = path.join(root, 'probes.log');
process.env.DSH_PWSH = fakeExe;
process.env.DSH_ISLAND_PROBE_LOG = probeLog;
const countProbes = () => { try { return fs.readFileSync(probeLog, 'utf8').split('\n').filter(Boolean).length; } catch { return 0; } };
const api = await import('./index.js?test=' + Date.now());

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const checks = {};
let cleanup = null;
try {
  api.apply({ effect(fn) { cleanup = fn(); } });
  checks.pidAliveSelf = api.isPidAlive(process.pid) === true;
  checks.pidAliveMissing = api.isPidAlive(0x7fffffff) === false;
  const stateUrl = 'http://127.0.0.1:' + port + '/state';
  for (let i = 0; i < 50; i += 1) {
    try { await fetch(stateUrl, { signal: AbortSignal.timeout(300) }); break; } catch { await sleep(100); }
  }
  const afterFirst = countProbes();
  await Promise.all(Array.from({ length: 6 }, () => fetch(stateUrl).then((r) => r.json())));
  checks.cacheDedup = countProbes() - afterFirst === 0;
  checks.dedupProbes = afterFirst + '->' + countProbes();
  // 1200ms 现值缓存过期后仍不该再起 pwsh：CIM 全量发现受 DISCOVERY_TTL_MS(20s) 保护。
  // /state 每 3 秒被面板轮询，绝不能退化成每 3 秒 spawn 一个 pwsh 扫进程。
  await sleep(1300);
  const beforeExpire = countProbes();
  await fetch(stateUrl).then((r) => r.json());
  checks.discoveryTtlGuard = countProbes() - beforeExpire === 0;
  checks.expireProbes = beforeExpire + '->' + countProbes();

  const bad = await fetch(stateUrl.replace('/state', '/settings'), { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{bad json' });
  checks.invalidJson400 = bad.status === 400;
  const empty = await fetch(stateUrl.replace('/state', '/settings'), { method: 'POST' });
  checks.emptyBody200 = empty.status === 200;
  const originBlocked = await fetch(stateUrl.replace('/state', '/settings'), {
    method: 'POST', headers: { 'Content-Type': 'application/json', Origin: 'https://evil.example' }, body: '{}',
  });
  checks.originBlocked403 = originBlocked.status === 403;
  const originAllowed = await fetch(stateUrl.replace('/state', '/settings'), {
    method: 'POST', headers: { 'Content-Type': 'application/json', Origin: 'https://evil.example', 'X-Dsh-Island-Client': '1' }, body: '{}',
  });
  checks.originAllowed200 = originAllowed.status === 200;

  let warned = false;
  const realWarn = console.warn;
  console.warn = (...args) => { if (String(args[0] || '').includes('注入超时')) warned = true; };
  const disposeTimeout = api.registerThinkingProjection({ inject() {} }, { timeoutMs: 40 });
  await sleep(120);
  console.warn = realWarn;
  checks.projectionTimeoutWarns = warned;
  disposeTimeout();

  let registered = false;
  let disposed = false;
  const svc = { register() { registered = true; return { dispose() { disposed = true; } }; } };
  const disposeDirect = api.registerThinkingProjection({ get(name) { return name === 'sessionProjections' ? svc : undefined; } }, { timeoutMs: 40 });
  await sleep(80);
  disposeDirect();
  await sleep(10);
  checks.projectionDirectRegister = registered;
  checks.projectionDispose = disposed;
  checks.all = Object.values(checks).every(Boolean);
} catch (error) {
  checks.error = String(error?.stack || error);
  checks.all = false;
} finally {
  try { if (cleanup) cleanup(); } catch {}
  try { fs.rmSync(root, { recursive: true, force: true }); } catch {}
}
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
