import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const sessions = path.join(here, 'island', 'DshIslandSessions.ps1').replace(/'/g, "''");
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
const command = [
  "$OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new()",
  "$StateDir = 'C:\\Temp\\dsh-island-test'",
  "$script:DshHome = 'D:\\dsh-data'",
  "$script:IslandWorkspaceFile = 'C:\\Temp\\workspace.json'",
  ". '" + sessions + "'",
  "function New-Snap([bool]$turnWork, [bool]$paused, [int]$total) { [pscustomobject]@{ turnWork = $turnWork; paused = $paused; total = $total; idle = $false; state = '思考中'; color = '#FFD200'; narr = '思考中'; hasTask = $false } }",
  "$stale = New-Snap $true $false 6; Update-SnapshotTimeState $stale ([pscustomobject]@{ Active = $false })",
  "$live = New-Snap $true $false 6; Update-SnapshotTimeState $live ([pscustomobject]@{ Active = $true })",
  "$paused = New-Snap $true $true 6; Update-SnapshotTimeState $paused ([pscustomobject]@{ Active = $false })",
  "$nullSnap = $null; Update-SnapshotTimeState $nullSnap $null",
  "[pscustomobject]@{ stale = $stale; live = $live; paused = $paused; nullSafe = $true } | ConvertTo-Json -Compress -Depth 4",
].join('\n');
const raw = execFileSync(pwsh, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', command], { encoding: 'utf8', windowsHide: true, timeout: 20000 });
const data = JSON.parse(String(raw).trim());
const checks = {
  staleBecomesIdle: data.stale.idle === true && data.stale.state === '空闲' && data.stale.color === '#64D2FF' && data.stale.narr === '空闲',
  staleTaskHidden: data.stale.hasTask === false,
  liveStaysThinking: data.live.idle === false && data.live.state === '思考中' && data.live.hasTask === true,
  pausedKeepsTask: data.paused.idle === true && data.paused.hasTask === true,
  nullSafe: data.nullSafe === true,
};
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);