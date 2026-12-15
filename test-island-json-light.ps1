$ErrorActionPreference = 'Stop'
$OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new()
$StateDir = 'C:\Temp\dsh-island-test'
$script:DshHome = 'D:\dsh-data'
$script:IslandWorkspaceFile = 'C:\Temp\workspace.json'
. (Join-Path $PSScriptRoot 'island\DshIslandSessions.ps1')
$today = (Get-Date).ToString('yyyy-MM-dd')
$versions = @()
1..40 | ForEach-Object {
  $i = $_
  $versions += [pscustomobject]@{ v = $i; items = @(
    [pscustomobject]@{ id = ('G' + $i); section = 'goal'; text = ('v' + $i); inferred = $false },
    [pscustomobject]@{ id = ('A' + $i); section = 'acceptance'; text = ('a' + $i); inferred = $false }
  ) }
}
$days = [ordered]@{}
$days[$today] = [pscustomobject]@{ turns = 1; toolCalls = 2; tokens = 3; wallMs = 4 }
$days['1999-01-01'] = [pscustomobject]@{ turns = 9; toolCalls = 9; tokens = 9; wallMs = 9 }
$payload = [pscustomobject]@{ record = [pscustomobject]@{ rows = [pscustomobject]@{
  title = [pscustomobject]@{ val = 'T' }
  titleSnapshot = [pscustomobject]@{ val = [pscustomobject]@{ title = 'TS' } }
  sessionListMetadata = [pscustomobject]@{ val = [pscustomobject]@{ lastPromptAt = 123.5 } }
  thinkingLog = [pscustomobject]@{ val = [pscustomobject]@{ turnCursor = 1; turnWork = $true; idle = $false; lines = @([pscustomobject]@{ text = 'x'; internal = $false; turn = 1 }) } }
  deepPtcTask = [pscustomobject]@{ val = [pscustomobject]@{ paused = $false; versions = $versions; progress = [pscustomobject]@{} } }
  sessionStats = [pscustomobject]@{ val = [pscustomobject]@{ steps = 3; openStep = [pscustomobject]@{ step = 2 } } }
  contextPressure = [pscustomobject]@{ val = [pscustomobject]@{ surfaceTokens = 100; pressureTokens = 70; contextWindow = 1000 } }
  modelSelection = [pscustomobject]@{ val = [pscustomobject]@{ lastUsed = [pscustomobject]@{ model = 'm' } } }
  contextActivity = [pscustomobject]@{ val = [pscustomobject]@{ days = $days } }
} } }
$tmp = [IO.Path]::GetTempFileName()
$badTmp = [IO.Path]::GetTempFileName()
try {
  [IO.File]::WriteAllText($tmp, ($payload | ConvertTo-Json -Depth 20 -Compress), [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText($badTmp, '{bad json', [Text.UTF8Encoding]::new($false))
  $rows = Read-IslandSessionRows $tmp
  $bad = Read-IslandSessionRows $badTmp
  $vers = @($rows.deepPtcTask.val.versions)
  $dayNames = @($rows.contextActivity.val.days.PSObject.Properties.Name)
  $checks = [pscustomobject]@{
    onlyLatestVersion = ($vers.Count -eq 1 -and $vers[0].v -eq 40 -and @($vers[0].items).Count -eq 2)
    onlyToday = ($dayNames.Count -eq 1 -and $dayNames[0] -eq $today)
    badJsonNull = ($null -eq $bad)
  }
  $checks | ConvertTo-Json -Compress
  if ($checks.onlyLatestVersion -and $checks.onlyToday -and $checks.badJsonNull) { exit 0 } else { exit 1 }
} finally {
  if (Test-Path $tmp) { Remove-Item -LiteralPath $tmp -Force }
  if (Test-Path $badTmp) { Remove-Item -LiteralPath $badTmp -Force }
}