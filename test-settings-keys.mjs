import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const ps1 = path.join(here, 'test-settings-keys.ps1');
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
const raw = execFileSync(pwsh, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ps1], { encoding: 'utf8', windowsHide: true, timeout: 120000 });
const data = JSON.parse(String(raw).trim().split(/\r?\n/).filter(l => l.trim().startsWith('{')).pop());
const checks = Object.fromEntries(Object.entries(data).map(([k, v]) => [k, v === true]));
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
