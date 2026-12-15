import path from 'node:path';
import fs from 'node:fs';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const sessions = path.join(here, 'island', 'DshIslandSessions.ps1').replace(/'/g, "''");
const islandScript = path.join(here, 'island', 'DshIsland.ps1');
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
const command = [
  '$OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new()',
  '$StateDir = \'C:\\Temp\\dsh-island-test\'',
  '$script:DshHome = \'D:\\dsh-data\'',
  '$script:IslandWorkspaceFile = \'C:\\Temp\\workspace.json\'',
  ". '" + sessions + "'",
  '$completed = Get-IslandCompletionState -PreviousActive $true -PreviousDone 4 -PreviousTotal 5 -CurrentActive $false -CurrentDone 5 -CurrentTotal 5 -Paused $false -NowMs 1000 -Until 0',
  '$still = Get-IslandCompletionState -PreviousActive $false -PreviousDone 5 -PreviousTotal 5 -CurrentActive $false -CurrentDone 5 -CurrentTotal 5 -Paused $false -NowMs 2000 -Until 6000',
  '$paused = Get-IslandCompletionState -PreviousActive $true -PreviousDone 5 -PreviousTotal 5 -CurrentActive $true -CurrentDone 5 -CurrentTotal 5 -Paused $true -NowMs 1000 -Until 0',
  '$incomplete = Get-IslandCompletionState -PreviousActive $true -PreviousDone 2 -PreviousTotal 5 -CurrentActive $false -CurrentDone 2 -CurrentTotal 5 -Paused $false -NowMs 1000 -Until 0',
  '$expired = Get-IslandCompletionState -PreviousActive $false -PreviousDone 5 -PreviousTotal 5 -CurrentActive $false -CurrentDone 5 -CurrentTotal 5 -Paused $false -NowMs 6001 -Until 6000',
  '[pscustomobject]@{ completed=$completed; still=$still; paused=$paused; incomplete=$incomplete; expired=$expired } | ConvertTo-Json -Compress -Depth 4',
].join('\n');
const raw = execFileSync(pwsh, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', command], { encoding: 'utf8', windowsHide: true, timeout: 20000 });
const data = JSON.parse(String(raw).trim());
const source = fs.readFileSync(islandScript, 'utf8');
const checks = {
  completedShows: data.completed.CompletionUntil === 6000 && data.completed.Show === true,
  stillShows: data.still.CompletionUntil === 6000 && data.still.Show === true,
  pausedHidden: data.paused.CompletionUntil === 0 && data.paused.Show === false,
  incompleteHidden: data.incomplete.CompletionUntil === 0 && data.incomplete.Show === false,
  expiredHidden: data.expired.CompletionUntil === 6000 && data.expired.Show === false,
  contextThresholds: source.includes('$contextPct -ge 85') && source.includes('$contextPct -ge 70') && source.includes('#FF453A') && source.includes('#FFD60A') && source.includes('$ringColor'),
};
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
