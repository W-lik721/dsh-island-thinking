$ErrorActionPreference = 'Stop'
$OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new()
$StateDir = 'C:\Temp\dsh-island-test'
$script:DshHome = 'D:\dsh-data'
$script:IslandWorkspaceFile = 'C:\Temp\workspace.json'
. (Join-Path $PSScriptRoot 'island\DshIslandSessions.ps1')

# 走真实解析路径：把投影写成 JSON，Read-IslandSessionRows 负责数条目，Get-IslandWaitingState 只判优先级。
function New-Fixture($uq, $inb, $cards) {
  $rows = [ordered]@{
    thinkingLog = @{ val = @{ turnCursor = 1; turnWork = $false; idle = $true; lines = @() } }
    title = @{ val = 'T' }
  }
  if ($null -ne $uq) { $rows.userQuestions = @{ val = @{ questions = @{ active = @(1..$uq | ForEach-Object { @{ id = ('q' + $_) } }); settled = @() } } } }
  if ($null -ne $inb) { $rows.inbox = @{ val = @{ queues = @{ 'next-turn' = @(); 'next-step' = @(1..$inb | ForEach-Object { @{ id = ('i' + $_) } }) }; claim = @{ pending = @() } } } }
  if ($null -ne $cards) {
    $ps = [ordered]@{}
    1..$cards | ForEach-Object { $ps['k' + $_] = @{ status = 'pending' } }
    $rows.actionCards = @{ val = @{ pendingStatus = $ps } }
  }
  $payload = @{ record = @{ rows = $rows } } | ConvertTo-Json -Depth 20 -Compress
  $tmp = [IO.Path]::GetTempFileName()
  [IO.File]::WriteAllText($tmp, $payload, [Text.UTF8Encoding]::new($false))
  return $tmp
}

$files = @()
try {
  $f0 = New-Fixture $null $null $null
  $f1 = New-Fixture 2 $null $null
  $f2 = New-Fixture $null 2 $null
  $f3 = New-Fixture $null 3 1
  $f4 = New-Fixture 1 $null 2
  $files = @($f0, $f1, $f2, $f3, $f4)
  $w0 = Get-IslandWaitingState (Read-IslandSessionRows $f0).waiting
  $w1 = Get-IslandWaitingState (Read-IslandSessionRows $f1).waiting
  $w2 = Get-IslandWaitingState (Read-IslandSessionRows $f2).waiting
  $w3 = Get-IslandWaitingState (Read-IslandSessionRows $f3).waiting
  $w4 = Get-IslandWaitingState (Read-IslandSessionRows $f4).waiting
  # 共享判定：只有「空闲且未暂停」才把氛围切到等待态。
  $snapA = [pscustomobject]@{ idle = $true; paused = $false; state = '空闲'; color = '#64D2FF'; narr = '空闲'; waiting = [pscustomobject]@{ kind = 'answer'; text = '等你回答'; count = 1 } }
  Set-IslandWaitingState $snapA
  $snapB = [pscustomobject]@{ idle = $true; paused = $true; state = '已暂停'; color = '#FFD60A'; narr = '已暂停'; waiting = [pscustomobject]@{ kind = 'answer'; text = '等你回答'; count = 1 } }
  Set-IslandWaitingState $snapB
  $snapC = [pscustomobject]@{ idle = $false; paused = $false; state = '思考中'; color = '#BF5AF2'; narr = 'x'; waiting = [pscustomobject]@{ kind = 'answer'; text = '等你回答'; count = 1 } }
  Set-IslandWaitingState $snapC
  $checks = [pscustomobject]@{
    emptyIdle = ($w0.kind -eq '' -and [int]$w0.count -eq 0)
    answer = ($w1.kind -eq 'answer' -and $w1.text -eq '等你回答' -and [int]$w1.count -eq 2)
    inbox = ($w2.kind -eq 'inbox' -and $w2.text -eq '有待处理' -and [int]$w2.count -eq 2)
    confirmBeatsInbox = ($w3.kind -eq 'confirm' -and $w3.text -eq '等你确认' -and [int]$w3.count -eq 1)
    answerBeatsCards = ($w4.kind -eq 'answer' -and [int]$w4.count -eq 1)
    waitingApplied = ($snapA.state -eq '等你回答' -and $snapA.color -eq '#FFD60A' -and $snapA.narr -eq '等你回答')
    pausedKeeps = ($snapB.state -eq '已暂停')
    busyKeeps = ($snapC.state -eq '思考中')
  }
  $checks | ConvertTo-Json -Compress
  if ($checks.emptyIdle -and $checks.answer -and $checks.inbox -and $checks.confirmBeatsInbox -and $checks.answerBeatsCards -and $checks.waitingApplied -and $checks.pausedKeeps -and $checks.busyKeeps) { exit 0 } else { exit 1 }
} finally {
  foreach ($f in $files) { if (Test-Path $f) { Remove-Item -LiteralPath $f -Force } }
}
