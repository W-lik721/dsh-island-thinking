import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const ps1 = path.join(here, 'test-waiting-state.ps1');
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
const raw = execFileSync(pwsh, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ps1], { encoding: 'utf8', windowsHide: true, timeout: 30000 });
const data = JSON.parse(String(raw).trim());
// 断言项直接取 ps1 输出里的布尔键，新增用例不必再改这个文件。
const checks = Object.fromEntries(Object.entries(data).map(([k, v]) => [k, v === true]));
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
