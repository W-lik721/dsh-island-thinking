import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const source = path.dirname(fileURLToPath(import.meta.url));
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-scope-'));
const cacheDir = path.join(root, 'sessions');
const stateDir = path.join(root, 'state');
fs.mkdirSync(cacheDir, { recursive: true });
fs.mkdirSync(stateDir, { recursive: true });

const session = (title, snapshot) => ({
  record: {
    rows: {
      title: title ? { val: title } : undefined,
      titleSnapshot: snapshot ? { val: { title: snapshot } } : undefined,
      sessionListMetadata: { val: { lastPromptAt: 1700000000000 } },
      thinkingLog: { val: { turnWork: false, idle: true } },
      sessionStats: { val: {} },
      deepPtcTask: { val: { paused: false } },
    },
  },
});

const activeSession = session('C盘清理与整理', '');
activeSession.record.rows.thinkingLog = { val: { turnWork: true, idle: false } };
activeSession.record.rows.sessionStats = { val: { openStep: { step: 1 } } };
const files = [
  ['session-aaaa1111-1111-1111-1111-111111111111.json', activeSession],
  ['session-bbbb2222-2222-2222-2222-222222222222.json', session('', '旧标题回退')],
  ['session-cccc3333-3333-3333-3333-333333333333.json', session('已归档会话', '')],
];
for (const [name, body] of files) fs.writeFileSync(path.join(cacheDir, name), JSON.stringify(body), 'utf8');

const workspace = {
  unit: 'workspace',
  global: {
    defaultWorkspaceId: 'workspace-test',
    archivedSessionIds: ['session-cccc3333-3333-3333-3333-333333333333'],
  },
  tables: {
    workspaces: {
      'workspace-test': {
        path: 'D:\\test\\workspace',
        title: '测试工作区',
        sessionIds: [
          'session-aaaa1111-1111-1111-1111-111111111111',
          'session-bbbb2222-2222-2222-2222-222222222222',
          'session-cccc3333-3333-3333-3333-333333333333',
        ],
      },
    },
  },
};
const workspaceFile = path.join(root, 'workspace.json');
fs.writeFileSync(workspaceFile, JSON.stringify(workspace), 'utf8');

const psQuote = (value) => "'" + String(value).replaceAll("'", "''") + "'";
const outFile = path.join(root, 'out.json');
const harness = [
  "$ErrorActionPreference = 'Stop'",
  '[Console]::OutputEncoding = [System.Text.Encoding]::UTF8',
  '$OutputEncoding = [System.Text.Encoding]::UTF8',
  `$script:CacheDir = ${psQuote(cacheDir)}`,
  `$script:IslandWorkspaceFile = ${psQuote(workspaceFile)}`,
  `$script:IslandSelectionFile = ${psQuote(path.join(stateDir, 'sessions.json'))}`,
  '$script:IslandSessionCache = @{}',
  `. ${psQuote(path.join(source, 'island', 'DshIslandSessions.ps1'))}`,
  "$stalePath = ([IO.FileInfo]::new((@([IO.Directory]::EnumerateFiles($script:CacheDir, 'session-aaaa1111-1111-1111-1111-111111111111.json') | Select-Object -First 1)[0]))).FullName",
  "$staleFirst = Read-IslandSessionSummary $stalePath",
  "$staleActiveBefore = [bool]$staleFirst.Active",
  "$script:IslandSessionCache[$stalePath].MtimeUtc = [DateTime]::UtcNow.AddSeconds(-1801)",
  "$scopeBefore = Read-IslandWorkspaceScope",
  "Set-Content -LiteralPath $stalePath -Value '{bad json' -Encoding UTF8 -NoNewline",
  "(Get-Item -LiteralPath $stalePath).LastWriteTimeUtc = [DateTime]::UtcNow.AddSeconds(2)",
  "$staleSecond = Read-IslandSessionSummary $stalePath",
  "$staleActiveAfter = [bool]$staleSecond.Active",
  "Set-Content -LiteralPath $script:IslandWorkspaceFile -Value '{bad json' -Encoding UTF8 -NoNewline",
  "(Get-Item -LiteralPath $script:IslandWorkspaceFile).LastWriteTimeUtc = [DateTime]::UtcNow.AddSeconds(2)",
  "$scopeAfter = Read-IslandWorkspaceScope",
  '$list = @(Get-IslandSessionRegistry -Force)',
  '$view = Get-IslandSessionView $null',
  '$o = [pscustomobject]@{ count = @($list).Count; ids = @($list | ForEach-Object { $_.Id }); titles = @($list | ForEach-Object { $_.Title }); viewCount = $view.Count; viewItems = @($view.Items | ForEach-Object { [pscustomobject]@{ id = $_.id; title = $_.title } }) }',
  '$o | Add-Member -NotePropertyName staleActiveBefore -NotePropertyValue $staleActiveBefore',
  '$o | Add-Member -NotePropertyName staleActiveAfter -NotePropertyValue $staleActiveAfter',
  '$o | Add-Member -NotePropertyName workspaceBeforeHas -NotePropertyValue ([bool]$scopeBefore.HasWorkspace)',
  '$o | Add-Member -NotePropertyName workspaceAfterHas -NotePropertyValue ([bool]$scopeAfter.HasWorkspace)',
  `$o | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath ${psQuote(outFile)} -Encoding UTF8`,
].join('\n');
const harnessFile = path.join(root, 'run-scope.ps1');
fs.writeFileSync(harnessFile, harness, 'utf8');

const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
const checks = {};
try {
  try {
    execFileSync(pwsh, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', harnessFile], {
      encoding: 'utf8', windowsHide: true, timeout: 30000,
    });
  } catch (err) {
    if (!fs.existsSync(outFile)) throw err;
  }
  const result = JSON.parse(fs.readFileSync(outFile, 'utf8').replace(/^\uFEFF/, ''));
  console.log(JSON.stringify(result));
  checks.onlyCurrentWorkspace = result.count === 2;
  checks.archivedExcluded = !result.ids.includes('cccc3333-3333-3333-3333-333333333333');
  checks.liveTitle = result.titles.includes('C盘清理与整理');
  checks.snapshotFallback = result.titles.includes('旧标题回退');
  checks.viewAtMostSix = result.viewCount === 2;
  checks.staleActiveRecovered = result.staleActiveBefore === true && result.staleActiveAfter === false;
  checks.workspaceRetainedOnFailure = result.workspaceBeforeHas === true && result.workspaceAfterHas === true;
  checks.all = Object.values(checks).every(Boolean);
} catch (error) {
  checks.error = String(error?.stack || error);
  checks.all = false;
} finally {
  try { fs.rmSync(root, { recursive: true, force: true }); } catch {}
}
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
