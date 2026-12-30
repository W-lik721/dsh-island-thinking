import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { pathToFileURL } from 'node:url';
import { fileURLToPath } from 'node:url';
import { pickPort } from './port-pick.mjs';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-exit-'));
const appdata = path.join(root, 'appdata');
fs.mkdirSync(appdata, { recursive: true });
const script = path.join(root, 'DshIsland.ps1');
fs.writeFileSync(script, 'param([switch]$Smoke,[switch]$UiSmoke)\nStart-Sleep -Seconds 600\n', 'utf8');
const marker = path.join(root, 'child-ready.txt');
const childFile = path.join(root, 'child.mjs');
const childSource = [
  "import fs from 'node:fs';",
  "const api = await import(process.env.DSH_ISLAND_INDEX_URL + '?child=' + Date.now());",
  "api.apply({ effect() {} });",
  "const port = process.env.DSH_ISLAND_CONTROL_PORT;",
  "const started = Date.now();",
  "while (Date.now() - started < 12000) {",
  "  try {",
  "    const state = await (await fetch('http://127.0.0.1:' + port + '/state')).json();",
  "    if (state.running) { fs.writeFileSync(process.env.DSH_ISLAND_MARKER, 'running', 'utf8'); process.exit(0); }",
  "  } catch {}",
  "  await new Promise((resolve) => setTimeout(resolve, 200));",
  "}",
  "process.exit(2);",
  ""
].join('\n');
fs.writeFileSync(childFile, childSource, 'utf8');
const node = process.execPath;
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
const port = await pickPort();
process.env.APPDATA = appdata;
process.env.DSH_ISLAND_SCRIPT = script;
process.env.DSH_ISLAND_TEST_MODE = '1';
process.env.DSH_ISLAND_CONTROL_PORT = String(port);
process.env.DSH_ISLAND_SKIP_STALE = '1';
process.env.DSH_ISLAND_WATCHDOG_MS = '800';
process.env.DSH_PWSH = pwsh;
process.env.DSH_ISLAND_MARKER = marker;
process.env.DSH_ISLAND_INDEX_URL = pathToFileURL(path.join(path.dirname(fileURLToPath(import.meta.url)), 'index.js')).href;
function listPids() {
  const target = script.replace(/'/g, "''");
  const query = 'Get-CimInstance Win32_Process -Filter "Name=\'pwsh.exe\'" | Where-Object { $_.CommandLine -and $_.CommandLine.Contains(\'' + target + '\') -and $_.CommandLine -notmatch \'-Command\s\' } | Select-Object -ExpandProperty ProcessId';
  try { const out = execFileSync(pwsh, ['-NoProfile', '-Command', query], { encoding: 'utf8', windowsHide: true, timeout: 5000 }); return String(out).split(/\s+/).map(Number).filter(Boolean); } catch { return []; }
}
const checks = {};
try {
  execFileSync(node, [childFile], { env: { ...process.env }, encoding: 'utf8', windowsHide: true, timeout: 20000 });
  checks.childReportedRunning = fs.existsSync(marker) && fs.readFileSync(marker, 'utf8') === 'running';
  await new Promise((resolve) => setTimeout(resolve, 1200));
  checks.exitCleanupStopped = listPids().length === 0;
  checks.all = Object.values(checks).every(Boolean);
} catch (error) {
  checks.error = String(error?.stack || error);
  checks.all = false;
} finally {
  try { fs.rmSync(root, { recursive: true, force: true }); } catch {}
}
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
