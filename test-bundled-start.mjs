import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { pickPort } from './port-pick.mjs';
const source = path.dirname(fileURLToPath(import.meta.url));
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-bundled-'));
const pkg = path.join(root, 'dsh-island-thinking');
fs.mkdirSync(path.join(pkg, 'island'), { recursive: true });
fs.mkdirSync(path.join(pkg, 'thinking', 'lib'), { recursive: true });
fs.copyFileSync(path.join(source, 'index.js'), path.join(pkg, 'index.js'));
fs.copyFileSync(path.join(source, 'package.json'), path.join(pkg, 'package.json'));
fs.copyFileSync(path.join(source, 'thinking', 'lib', 'projection.mjs'), path.join(pkg, 'thinking', 'lib', 'projection.mjs'));
fs.copyFileSync(path.join(source, 'thinking', 'thoughts.json'), path.join(pkg, 'thinking', 'thoughts.json'));
fs.copyFileSync(path.join(source, 'island', 'deepseek.svg'), path.join(pkg, 'island', 'deepseek.svg'));
fs.writeFileSync(path.join(pkg, 'island', 'DshIsland.ps1'), 'param([switch]$Smoke,[switch]$UiSmoke)\nStart-Sleep -Seconds 600\n', 'utf8');
const appdata = path.join(root, 'appdata'); fs.mkdirSync(appdata, { recursive: true });
const port = await pickPort();
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
process.env.APPDATA = appdata;
process.env.DSH_ISLAND_TEST_MODE = '1';
process.env.DSH_ISLAND_CONTROL_PORT = String(port);
process.env.DSH_ISLAND_SKIP_STALE = '1';
process.env.DSH_ISLAND_WATCHDOG_MS = '1000';
process.env.DSH_PWSH = pwsh;
delete process.env.DSH_ISLAND_SCRIPT;
const api = await import('file:///' + pkg.replace(/\\/g, '/') + '/index.js?test=' + Date.now());
let cleanup = null;
api.apply({ effect(fn) { cleanup = fn(); } });
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
async function waitFor(fn, timeout = 12000) { const t = Date.now(); let last; while (Date.now() - t < timeout) { try { last = await fn(); if (last) return last; } catch {} await sleep(250); } throw new Error('timeout'); }
function listBundledPids() {
  const target = path.join(pkg, 'island', 'DshIsland.ps1').replace(/'/g, "''");
  const query = 'Get-CimInstance Win32_Process -Filter "Name=\'pwsh.exe\'" | Where-Object { $_.CommandLine -and $_.CommandLine.Contains(\'' + target + '\') -and $_.CommandLine -notmatch \'-Command\s\' } | Select-Object -ExpandProperty ProcessId';
  try { const out = execFileSync(pwsh, ['-NoProfile','-Command',query], {encoding:'utf8',windowsHide:true,timeout:5000}); return String(out).split(/\s+/).map(Number).filter(Boolean); } catch { return []; }
}
const checks = {};
try {
  const s = await waitFor(async () => { const st = await fetch('http://127.0.0.1:' + port + '/state').then(r => r.json()); return st.running && listBundledPids().length >= 1 ? st : null; });
  checks.defaultScriptIsBundled = s.script === path.join(pkg, 'island', 'DshIsland.ps1');
  checks.bundledProcessStarted = listBundledPids().length >= 1;
  checks.bundledSvg = fs.existsSync(path.join(pkg, 'island', 'deepseek.svg'));
  const pkgFiles = JSON.parse(fs.readFileSync(path.join(pkg, 'package.json'), 'utf8')).files;
  checks.packageListsSvg = (pkgFiles.includes('island') || pkgFiles.includes('island/deepseek.svg')) && fs.existsSync(path.join(pkg, 'island', 'deepseek.svg'));
  if (cleanup) cleanup();
  await sleep(700);
  checks.cleanupStops = listBundledPids().length === 0;
  checks.all = Object.values(checks).every(Boolean);
} catch (e) { checks.error = String(e?.stack || e); checks.all = false; }
finally { try { if (cleanup) cleanup(); } catch {} try { fs.rmSync(root, {recursive:true,force:true}); } catch {} }
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
