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
  '$mismatch = Get-IslandCompletionState -PreviousActive $true -PreviousDone 5 -PreviousTotal 5 -CurrentActive $false -CurrentDone 5 -CurrentTotal 5 -Paused $false -NowMs 1000 -Until 6000 -PreviousSessionId \'a\' -CurrentSessionId \'b\'',
  '$same = Get-IslandCompletionState -PreviousActive $true -PreviousDone 5 -PreviousTotal 5 -CurrentActive $false -CurrentDone 5 -CurrentTotal 5 -Paused $false -NowMs 1000 -Until 6000 -PreviousSessionId \'a\' -CurrentSessionId \'a\'',
  '$tmp = [IO.Path]::GetTempFileName()',
  '[IO.File]::WriteAllText($tmp, \'{"record":{"rows":{"title":{"val":"T"},"titleSnapshot":{"val":{"title":"TS"}},"sessionListMetadata":{"val":{"lastPromptAt":123.5}},"thinkingLog":{"val":{"turnWork":true,"idle":false}},"deepPtcTask":{"val":{"paused":true}},"sessionStats":{"val":{"openStep":{"step":2}}}}}}\', [Text.UTF8Encoding]::new($false))',
  '$summary = Read-IslandSessionSummaryRows $tmp',
  '[IO.File]::WriteAllText($tmp, \'{bad json\', [Text.UTF8Encoding]::new($false))',
  '$bad = Read-IslandSessionSummaryRows $tmp',
  'Remove-Item -LiteralPath $tmp -Force',
  '[pscustomobject]@{ mismatch=$mismatch; same=$same; summary=$summary; badNull=($null -eq $bad) } | ConvertTo-Json -Compress -Depth 6',
].join('\n');
const raw = execFileSync(pwsh, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', command], { encoding: 'utf8', windowsHide: true, timeout: 20000 });
const data = JSON.parse(String(raw).trim());
const source = fs.readFileSync(islandScript, 'utf8');
const checks = {
  mismatchHidden: data.mismatch.CompletionUntil === 0 && data.mismatch.Show === false,
  sameShows: data.same.CompletionUntil === 6000 && data.same.Show === true,
  summaryFields: data.summary.title.val === 'T' && data.summary.titleSnapshot.val.title === 'TS' && data.summary.thinkingLog.val.turnWork === true && data.summary.deepPtcTask.val.paused === true && data.summary.sessionStats.val.openStep.step === 2,
  badJsonNull: data.badNull === true,
  placeholderFallback: source.includes('New-IslandEmptySnapshot') && source.includes('if ($null -eq $rows)'),
};
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
