import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-debug-'));
const appdata = path.join(root, 'appdata'); fs.mkdirSync(appdata, {recursive:true});
const script = path.join(root, 'DshIsland.ps1');
const pidsFile = path.join(root, 'pids.txt');
fs.writeFileSync(script, 'param([switch]$Smoke,[switch]$UiSmoke)\n$pid | Set-Content -LiteralPath "' + pidsFile + '" -Append\nStart-Sleep -Seconds 600\n');
const port = 49123;
process.env.APPDATA = appdata;
process.env.DSH_ISLAND_SCRIPT = script;
process.env.DSH_ISLAND_TEST_MODE = '1';
process.env.DSH_ISLAND_CONTROL_PORT = String(port);
process.env.DSH_ISLAND_SKIP_STALE = '1';
process.env.DSH_ISLAND_WATCHDOG_MS = '1000';
process.env.DSH_ISLAND_START_COOLDOWN_MS = '200';
process.env.DSH_PWSH = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
console.log('script=', script);
const api = await import('./index.js?debug=' + Date.now());
let cleanup = null;
api.apply({ effect(fn) { cleanup = fn(); } });
setTimeout(async () => {
  try {
    const res = await fetch('http://127.0.0.1:' + port + '/state');
    console.log('state=', JSON.stringify(await res.json()));
  } catch (e) { console.log('state error=', String(e)); }
  console.log('pidsfile=', fs.existsSync(pidsFile) ? fs.readFileSync(pidsFile, 'utf8') : 'NONE');
  try {
    const out = execFileSync('C:\\Program Files\\PowerShell\\7\\pwsh.exe', ['-NoProfile','-Command', 'Get-CimInstance Win32_Process -Filter "Name=\'pwsh.exe\'" | Where-Object { $_.CommandLine -like "*DshIsland.ps1*" } | Select-Object ProcessId,CommandLine | ConvertTo-Json -Compress'], {encoding:'utf8'});
    console.log('pslist=', out);
  } catch (e) { console.log('pslist error=', String(e)); }
  console.log('root=', root);
  process.exit(0);
}, 4000);
