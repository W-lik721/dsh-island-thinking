import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { execFileSync } from 'node:child_process';
import { pickPort } from './port-pick.mjs';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-port-'));
const appdata = path.join(root, 'appdata');
fs.mkdirSync(appdata, { recursive: true });
const script = path.join(root, 'DshIsland.ps1');
fs.writeFileSync(script, 'param([switch]$Smoke,[switch]$UiSmoke)\nStart-Sleep -Seconds 600\n', 'utf8');
const port = await pickPort();
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
process.env.APPDATA = appdata;
process.env.DSH_ISLAND_SCRIPT = script;
process.env.DSH_ISLAND_TEST_MODE = '1';
process.env.DSH_ISLAND_CONTROL_PORT = String(port);
process.env.DSH_ISLAND_SKIP_STALE = '1';
process.env.DSH_ISLAND_WATCHDOG_MS = '800';
process.env.DSH_PWSH = pwsh;

const api = await import('./index.js?test=' + Date.now());
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const state = async () => (await fetch('http://127.0.0.1:' + port + '/state')).json();
function listPids() {
  const target = script.replace(/'/g, "''");
  const query = 'Get-CimInstance Win32_Process -Filter "Name=\'pwsh.exe\'" | Where-Object { $_.CommandLine -and $_.CommandLine.Contains(\'' + target + '\') -and $_.CommandLine -notmatch \'-Command\s\' } | Select-Object -ExpandProperty ProcessId';
  try { const out = execFileSync(pwsh, ['-NoProfile', '-Command', query], { encoding: 'utf8', windowsHide: true, timeout: 5000 }); return String(out).split(/\s+/).map(Number).filter(Boolean); } catch { return []; }
}
async function waitFor(fn, timeout = 12000) { const started = Date.now(); let last; while (Date.now() - started < timeout) { try { last = await fn(); if (last) return last; } catch (e) { last = e; } await sleep(250); } throw new Error('timeout: ' + String(last)); }
const checks = {};
const blocker = net.createServer();
const blockerSockets = new Set();
blocker.on('connection', (socket) => {
  blockerSockets.add(socket);
  socket.on('close', () => blockerSockets.delete(socket));
});
await new Promise((resolve, reject) => { blocker.once('error', reject); blocker.listen(port, '127.0.0.1', resolve); });
let cleanup1 = null, cleanup2 = null;
try {
  api.apply({ effect(fn) { cleanup1 = fn(); } });
  await sleep(900);
  checks.blockedPortRejected = await fetch('http://127.0.0.1:' + port + '/state', { signal: AbortSignal.timeout(800) }).then(() => false).catch(() => true);
  checks.noIslandWhileBlocked = listPids().length === 0;
  for (const socket of blockerSockets) socket.destroy();
  await new Promise((resolve) => blocker.close(resolve));
  api.apply({ effect(fn) { cleanup2 = fn(); } });
  await waitFor(async () => { const s = await state(); return s.running && listPids().length >= 1 ? s : null; });
  checks.recoversAfterPortRelease = true;
  cleanup2();
  await sleep(1000);
  checks.cleanupStops = listPids().length === 0;
  checks.portClosed = await fetch('http://127.0.0.1:' + port + '/state').then(() => false).catch(() => true);
  checks.all = Object.values(checks).every(Boolean);
} catch (error) {
  checks.error = String(error?.stack || error);
  checks.all = false;
} finally {
  try { blocker.close(); } catch {}
  try { if (cleanup1) cleanup1(); } catch {}
  try { if (cleanup2) cleanup2(); } catch {}
  try { fs.rmSync(root, { recursive: true, force: true }); } catch {}
}
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
