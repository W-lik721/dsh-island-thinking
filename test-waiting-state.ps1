$ErrorActionPreference = 'Stop'
$OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new()
$StateDir = 'C:\Temp\dsh-island-test'
$script:DshHome = 'D:\dsh-data'
$script:IslandWorkspaceFile = 'C:\Temp\workspace.json'
. (Join-Path $PSScriptRoot 'island\DshIslandSessions.ps1')

# 走真实解析路径：把投影写成 JSON，Read-IslandSessionRows 负责数条目，Get-IslandWaitingState 只判优先级。
function New-Fixture($uq, $inb, $cards, $ledger) {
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
  if ($null -ne $ledger) { $rows.deepPtcCards = @{ val = $ledger } }
  $payload = @{ record = @{ rows = $rows } } | ConvertTo-Json -Depth 20 -Compress
  $tmp = [IO.Path]::GetTempFileName()
  [IO.File]::WriteAllText($tmp, $payload, [Text.UTF8Encoding]::new($false))
  return $tmp
}

$files = @()
try {
  $f0 = New-Fixture $null $null $null $null
  $f1 = New-Fixture 2 $null $null $null
  $f2 = New-Fixture $null 2 $null $null
  $f3 = New-Fixture $null 3 1 $null
  $f4 = New-Fixture 1 $null 2 $null
  # 账本：question 卡（单题单选，两个选项）
  $f5 = New-Fixture $null $null $null @{ versions = @(
    @{ id = 'qcard'; rev = 3; kind = 'question'; phase = 'open'; posted = 10; title = '要你挑一个'; subtitle = '副标题';
       questions = @(@{ id = 'pick'; prompt = '选哪个？'; type = 'single'; options = @(@{ value = 'a'; label = 'A' }, @{ value = 'b'; label = 'B' }) }) }
  ) }
  # 账本：card 带 3 个按钮 —— 只有纯回复的 2 个能在岛上点（run 命令、{占位} 各排除一个）
  $f6 = New-Fixture $null $null $null @{ versions = @(
    @{ id = 'actcard'; rev = 2; kind = 'card'; phase = 'open'; posted = 10; title = '按钮卡';
       actions = @(
         @{ id = 'go'; label = '按勾选执行'; reply = '按勾选处理：{groups}' },
         @{ id = 'skip'; label = '先不动'; reply = '暂不动' },
         @{ id = 'run'; label = '跑命令'; run = @{ command = 'echo hi' } },
         @{ id = 'ok'; label = '知道了'; reply = '收到' }
       ) }
  ) }
  # 账本：纯展示卡（card 无按钮、无 result）不等待
  $f7 = New-Fixture $null $null $null @{ versions = @(
    @{ id = 'disp'; rev = 1; kind = 'card'; phase = 'open'; posted = 10; title = '展示' }
  ) }
  # 账本：task-confirm 等待确认
  $f8 = New-Fixture $null $null $null @{ versions = @(
    @{ id = 'tc'; rev = 4; kind = 'task-confirm'; phase = 'open'; posted = 10; title = '确认开始' }
  ) }
  # 账本：side 会话继承来的旧卡（posted < own）只读，不算等待
  $f9 = New-Fixture $null $null $null @{ side = $true; own = 50; versions = @(
    @{ id = 'old'; rev = 1; kind = 'question'; phase = 'open'; posted = 10; title = '继承来的';
       questions = @(@{ id = 'x'; prompt = 'x'; type = 'single'; options = @(@{ value = 'a'; label = 'A' }) }) }
  ) }
  # 账本：phase=stopping 的卡（宿主正在执行按钮动作，不能作答）
  $f10 = New-Fixture $null $null $null @{ versions = @(
    @{ id = 'stopcard'; rev = 5; kind = 'question'; phase = 'stopping'; posted = 10; title = '执行中';
       questions = @(@{ id = 'pick'; prompt = '选哪个？'; type = 'single'; options = @(@{ value = 'a'; label = 'A' }) }) }
  ) }
  # 账本：全 optional 题（岛上允许空白提交，宿主 readAnswers 也允许）
  $f11 = New-Fixture $null $null $null @{ versions = @(
    @{ id = 'optcard'; rev = 6; kind = 'question'; phase = 'open'; posted = 10; title = '可选题';
       questions = @(@{ id = 'note'; prompt = '补充说明'; type = 'text'; optional = $true }, @{ id = 'pick'; prompt = '选哪个？'; type = 'single'; optional = $true; options = @(@{ value = 'a'; label = 'A' }) }) }
  ) }
  # 账本：requiresHostShutdown 的 task-confirm（宿主拒绝确认，岛不显示确认按钮）
  $f12 = New-Fixture $null $null $null @{ versions = @(
    @{ id = 'tc2'; rev = 7; kind = 'task-confirm'; phase = 'open'; posted = 10; title = '要改任务'; requiresHostShutdown = $true }
  ) }
  # 账本：task-adjust 带 rows（岛上必须把要改的条目显示出来，否则等于盲确认）
  $f13 = New-Fixture $null $null $null @{ versions = @(
    @{ id = 'adj'; rev = 8; kind = 'task-adjust'; phase = 'open'; posted = 10; title = '要改任务';
       rows = @(
         @{ key = 'r1'; op = 'add'; section = 'goal'; after = '增加一条新目标'; because = '用户要求' },
         @{ key = 'r2'; op = 'edit'; after = '改验收项' },
         @{ key = 'r3'; op = 'drop' },
         @{ key = 'r4'; op = 'add'; section = 'goal'; after = '第四条应被截断' },
         @{ key = 'r5'; op = 'add'; section = 'goal'; after = '第五条应被截断' },
         @{ key = 'r6'; op = 'add'; section = 'goal'; after = '第六条应被截断' },
         @{ key = 'r7'; op = 'add'; section = 'goal'; after = '第七条应被截断' }
       ) }
  ) }
  # 账本：sleep-confirm 带 rows（label/value）
  $f14 = New-Fixture $null $null $null @{ versions = @(
    @{ id = 'slp'; rev = 9; kind = 'sleep-confirm'; phase = 'open'; posted = 10; title = '本轮要做什么';
       rows = @(
         @{ label = '目标'; value = '修四个问题' },
         @{ label = '约束'; value = '只动 island 目录' }
       ) }
  ) }
  # 账本：两张卡同时等待（岛上要有选择行，否则只能看到第一张）
  $f15 = New-Fixture $null $null $null @{ versions = @(
    @{ id = 'two-a'; rev = 1; kind = 'task-confirm'; phase = 'open'; posted = 10; title = '第一张' },
    @{ id = 'two-b'; rev = 2; kind = 'task-confirm'; phase = 'open'; posted = 10; title = '第二张' }
  ) }
  $files = @($f0, $f1, $f2, $f3, $f4, $f5, $f6, $f7, $f8, $f9, $f10, $f11, $f12, $f13, $f14, $f15)
  $r5 = Read-IslandSessionRows $f5
  $r6 = Read-IslandSessionRows $f6
  $r7 = Read-IslandSessionRows $f7
  $r8 = Read-IslandSessionRows $f8
  $r9 = Read-IslandSessionRows $f9
  $r10 = Read-IslandSessionRows $f10
  $r11 = Read-IslandSessionRows $f11
  $r12 = Read-IslandSessionRows $f12
  $r13 = Read-IslandSessionRows $f13
  $r14 = Read-IslandSessionRows $f14
  $r15 = Read-IslandSessionRows $f15
  $w0 = Get-IslandWaitingState (Read-IslandSessionRows $f0).waiting
  $w1 = Get-IslandWaitingState (Read-IslandSessionRows $f1).waiting
  $w2 = Get-IslandWaitingState (Read-IslandSessionRows $f2).waiting
  $w3 = Get-IslandWaitingState (Read-IslandSessionRows $f3).waiting
  $w4 = Get-IslandWaitingState (Read-IslandSessionRows $f4).waiting
  $w5 = Get-IslandWaitingState $r5.waiting
  $w6 = Get-IslandWaitingState $r6.waiting
  $w7 = Get-IslandWaitingState $r7.waiting
  $w8 = Get-IslandWaitingState $r8.waiting
  $w9 = Get-IslandWaitingState $r9.waiting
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
    questionCardCounts = ($w5.kind -eq 'answer' -and [int]$w5.count -eq 1)
    questionCardShape = (@($r5.waitingCards).Count -eq 1 -and $r5.waitingCards[0].id -eq 'qcard' -and [int]$r5.waitingCards[0].rev -eq 3 -and $r5.waitingCards[0].kind -eq 'question' -and @($r5.waitingCards[0].questions).Count -eq 1 -and $r5.waitingCards[0].questions[0].type -eq 'single' -and @($r5.waitingCards[0].questions[0].options).Count -eq 2 -and $r5.waitingCards[0].questions[0].options[1].value -eq 'b')
    actionCardCounts = ($w6.kind -eq 'confirm' -and [int]$w6.count -eq 1)
    actionCardFiltered = (@($r6.waitingCards).Count -eq 1 -and @($r6.waitingCards[0].actions).Count -eq 2 -and $r6.waitingCards[0].actions[0].id -eq 'skip' -and $r6.waitingCards[0].actions[1].id -eq 'ok')
    displayCardIgnored = ($w7.kind -eq '' -and @($r7.waitingCards).Count -eq 0)
    taskConfirmCounts = ($w8.kind -eq 'confirm' -and [int]$w8.count -eq 1 -and @($r8.waitingCards).Count -eq 1 -and $r8.waitingCards[0].kind -eq 'task-confirm')
    sideInheritedIgnored = ($w9.kind -eq '' -and @($r9.waitingCards).Count -eq 0)
    stoppingCardKept = (@($r10.waitingCards).Count -eq 1 -and $r10.waitingCards[0].phase -eq 'stopping' -and [int]$r10.waitingCards[0].rev -eq 5)
    optionalQuestionsKept = (@($r11.waitingCards[0].questions).Count -eq 2 -and $r11.waitingCards[0].questions[0].type -eq 'text' -and $r11.waitingCards[0].questions[0].optional -eq $true -and $r11.waitingCards[0].questions[1].optional -eq $true)
    refusedConfirmFlag = (@($r12.waitingCards).Count -eq 1 -and $r12.waitingCards[0].requiresHostShutdown -eq $true)
    cardCarriesSessionId = ($r5.waitingCards[0].sessionId -eq (Get-IslandSessionId $f5))
    adjustRowsCarried = (@($r13.waitingCards).Count -eq 1 -and @($r13.waitingCards[0].rows).Count -eq 6 -and $r13.waitingCards[0].rows[0].op -eq 'add' -and $r13.waitingCards[0].rows[0].section -eq 'goal' -and $r13.waitingCards[0].rows[0].after -eq '增加一条新目标' -and $r13.waitingCards[0].rows[1].op -eq 'edit' -and $r13.waitingCards[0].rows[2].op -eq 'drop')
    sleepRowsCarried = (@($r14.waitingCards).Count -eq 1 -and @($r14.waitingCards[0].rows).Count -eq 2 -and $r14.waitingCards[0].rows[0].label -eq '目标' -and $r14.waitingCards[0].rows[0].value -eq '修四个问题')
    multiCardsKept = (@($r15.waitingCards).Count -eq 2 -and $r15.waitingCards[0].id -eq 'two-a' -and $r15.waitingCards[1].id -eq 'two-b')
    rowsEmptyForSimpleCards = (@($r8.waitingCards[0].rows).Count -eq 0)
  }
  $checks | ConvertTo-Json -Compress
  $bad = @($checks.PSObject.Properties | Where-Object { -not $_.Value })
  if ($bad.Count -eq 0) { exit 0 } else { exit 1 }
} finally {
  foreach ($f in $files) { if (Test-Path $f) { Remove-Item -LiteralPath $f -Force } }
}