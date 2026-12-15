import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const ps1 = path.join(here, 'test-island-json-light.ps1');
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
const raw = execFileSync(pwsh, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ps1], { encoding: 'utf8', windowsHide: true, timeout: 20000 });
const data = JSON.parse(String(raw).trim());
const checks = {
  onlyLatestVersion: data.onlyLatestVersion === true,
  onlyToday: data.onlyToday === true,
  badJsonNull: data.badJsonNull === true,
};
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);