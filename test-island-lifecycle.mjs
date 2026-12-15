import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-lifecycle-'));
const appdata = path.join(root, 'appdata');
fs.mkdirSync(appdata, { recursive: true });
const script = path.join(root, 'DshIsland.ps1');
fs.writeFileSync(script, 'param([switch]$Smoke,[switch]$UiSmoke)\nStart-Sleep -Seconds 600\n', 'utf8');
const port = 48000 + Math.floor(Math.random() * 1000);
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
process.env.APPDATA = appdata;
process.env.DSH_ISLAND_SCRIPT = script;
process.env.DSH_ISLAND_TEST_MODE = '1';
process.env.DSH_ISLAND_CONTROL_PORT = String(port);
process.env.DSH_ISLAND_SKIP_STALE = '1';
process.env.DSH_ISLAND_WATCHDOG_MS = '1000';
process.env.DSH_ISLAND_START_COOLDOWN_MS = '200';
process.env.DSH_PWSH = pwsh;

const api = await import('./index.js?test=' + Date.now());
let cleanup = null;
api.apply({ effect(fn) { cleanup = fn(); } });

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
async function state() {
  const res = await fetch('http://127.0.0.1:' + port + '/state');
  return await res.json();
}
async function waitFor(fn, timeout = 12000) {
  const started = Date.now();
  let last;
  while (Date.now() - started < timeout) {
    try { last = await fn(); if (last) return last; } catch (e) { last = e; }
    await sleep(250);
  }
  throw new Error('timeout: ' + String(last));
}
function listFakePids() {
  const target = script.replace(/'/g, "''");
  const query = 'Get-CimInstance Win32_Process -Filter "Name=\'pwsh.exe\'" | Where-Object { $_.CommandLine -and $_.CommandLine.Contains(\'' + target + '\') -and $_.CommandLine -notmatch \'-Command\s\' } | Select-Object -ExpandProperty ProcessId';
  try {
    const out = execFileSync(pwsh, ['-NoProfile', '-Command', query], { encoding: 'utf8', windowsHide: true, timeout: 5000 });
    return String(out).split(/\s+/).map(Number).filter(Boolean);
  } catch { return []; }
}
function killPid(pid) {
  try { execFileSync('taskkill', ['/PID', String(pid), '/F'], { windowsHide: true, stdio: 'ignore' }); } catch {}
}
const checks = {};
try {
  const s1 = await waitFor(async () => { const s = await state(); return s.running && listFakePids().length >= 1 ? s : null; });
  checks.initialStarted = s1.running === true && listFakePids().length >= 1;
  const firstPid = listFakePids()[0];
  killPid(firstPid);
  const s2 = await waitFor(async () => { const p = listFakePids(); return p.some((pid) => pid !== firstPid) ? await state() : null; });
  checks.watchdogRestarted = s2.running === true && listFakePids().some((pid) => pid !== firstPid);
  const beforeStop = listFakePids().length;
  const stopRes = await fetch('http://127.0.0.1:' + port + '/stop', { method: 'POST' });
  const stopped = await stopRes.json();
  await sleep(1800);
  checks.stopDisabled = stopped.settings.enabled === false && stopped.running === false;
  checks.stopNoRestart = await waitFor(async () => {
    const s = await state();
    return s.running === false && listFakePids().length === 0 ? true : null;
  }, 5000).then(() => true).catch(() => false);
  const startRes = await fetch('http://127.0.0.1:' + port + '/start', { method: 'POST' });
  const started = await startRes.json();
  await waitFor(async () => { const s = await state(); return s.running && listFakePids().length >= 1 ? s : null; });
  checks.startReenabled = started.settings.enabled === true && (await state()).running === true;
  if (cleanup) cleanup();
  await sleep(700);
  checks.cleanupStops = (await state().catch(() => ({ running: false }))).running === false && listFakePids().length === 0;
  checks.portClosed = await fetch('http://127.0.0.1:' + port + '/state').then(() => false).catch(() => true);
  checks.all = Object.entries(checks).every(([k, v]) => k === 'all' || v === true);
} catch (error) {
  checks.error = String(error?.stack || error);
  checks.all = false;
} finally {
  try { if (cleanup) cleanup(); } catch {}
  try { fs.rmSync(root, { recursive: true, force: true }); } catch {}
}
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
