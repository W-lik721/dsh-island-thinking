import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const sessionsScript = path.join(here, 'island', 'DshIslandSessions.ps1');
const pwsh = 'C:/Program Files/PowerShell/7/pwsh.exe';
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'island-throttle-'));
const cache = path.join(root, 'cache');
fs.mkdirSync(cache, { recursive: true });
for (let i = 1; i <= 3; i += 1) {
  fs.writeFileSync(path.join(cache, `session-000${i}.json`), JSON.stringify({ record: { rows: { title: { val: `s${i}` } } } }), 'utf8');
}
// 工作区里没有登记任何会话：注册表结果为空，节流仍必须生效。
const workspace = path.join(root, 'workspace.json');
fs.writeFileSync(workspace, JSON.stringify({ global: { defaultWorkspaceId: 'w1' }, tables: { workspaces: { w1: { path: 'X', sessionIds: [] } } } }), 'utf8');

const probe = [
  `$ErrorActionPreference='Stop'`,
  `$script:DshHome = '${root.replace(/'/g, "''")}'`,
  `$script:CacheDir = '${cache.replace(/'/g, "''")}'`,
  `$StateDir = '${root.replace(/'/g, "''")}'`,
  `$script:IslandSelectionFile = Join-Path $StateDir 'sessions.json'`,
  `$script:IslandWorkspaceFile = '${workspace.replace(/'/g, "''")}'`,
  `. '${sessionsScript.replace(/'/g, "''")}'`,
  `$n1 = @(Get-IslandSessionRegistry -Force).Count`,
  `$t1 = $script:IslandSessionScanAt.Ticks`,
  `$n2 = @(Get-IslandSessionRegistry).Count`,
  `$t2 = $script:IslandSessionScanAt.Ticks`,
  `[pscustomobject]@{ visible = $n1; secondCall = $n2; rescanned = ($t2 -ne $t1) } | ConvertTo-Json -Compress`,
].join('\n');

let out = '';
try {
  out = execFileSync(pwsh, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', probe], { encoding: 'utf8', windowsHide: true, timeout: 60000 });
} finally {
  fs.rmSync(root, { recursive: true, force: true });
}
const result = JSON.parse(out.trim().split(/\r?\n/).pop());
const checks = {
  emptyListVisible: result.visible === 0 && result.secondCall === 0,
  throttledWhenEmpty: result.rescanned === false,
};
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);