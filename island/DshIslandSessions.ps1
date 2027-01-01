# DshIslandSessions.ps1 - multi-session registry and sticky selection for DshIsland
# Uses $script:CacheDir and $script:IslandSelectionFile from DshIsland.ps1.

$script:IslandSessionScanSeconds = 5
$script:IslandSessionStickySeconds = 15
$script:IslandSessionMaxFiles = 120
$script:IslandSessionActiveMaxSeconds = 1800
$script:IslandSessionCache = @{}
$script:IslandSessions = @()
$script:IslandSessionScanAt = [DateTime]::MinValue
$script:IslandSelectionMode = 'auto'
$script:IslandPinnedSessionId = $null
$script:IslandViewCacheKey = ''
$script:IslandViewCache = $null
if (-not $script:IslandSelectionFile) { $script:IslandSelectionFile = Join-Path $StateDir 'sessions.json' }
if (-not $script:IslandWorkspaceFile) {
  $home = if ($script:DshHome) { $script:DshHome } elseif ($env:DSH_HOME) { $env:DSH_HOME } else { 'D:/dsh-data' }
  $script:IslandWorkspaceFile = Join-Path $home 'storages/workspace.json'
}
$script:IslandWorkspaceCache = $null
$script:IslandWorkspaceCacheTicks = [long]0

function Update-SnapshotTimeState($snap, $selected) {
  if ($null -eq $snap) { return }
  $active = if ($null -ne $selected) { [bool]$selected.Active } else { $true }
  if ($snap.turnWork -and -not $active) {
    $snap.idle = $true
    $snap.state = '空闲'
    $snap.color = '#64D2FF'
    $snap.narr = '空闲'
  }
  $snap.hasTask = (($snap.total -gt 0) -and ((-not $snap.idle) -or $snap.paused))
  Set-IslandWaitingState $snap
}

function Get-IslandCompletionState {
  param(
    [bool]$PreviousActive, [int]$PreviousDone, [int]$PreviousTotal,
    [bool]$CurrentActive, [int]$CurrentDone, [int]$CurrentTotal,
    [bool]$Paused, [long]$NowMs, [long]$Until,
    [string]$PreviousSessionId = '', [string]$CurrentSessionId = ''
  )
  # 完成提示属于某个会话。切换会话后上一会话的完成状态不能泄漏到当前会话。
  if ($PreviousSessionId -and $CurrentSessionId -and $PreviousSessionId -ne $CurrentSessionId) {
    $PreviousActive = $false
    $PreviousDone = 0
    $PreviousTotal = 0
    $Until = 0
  }
  $completedByPrevious = ($PreviousActive -and (-not $CurrentActive) -and ($PreviousTotal -gt 0) -and ($PreviousDone -ge $PreviousTotal))
  $completedNow = ($PreviousActive -and (-not $Paused) -and ($CurrentTotal -gt 0) -and ($CurrentDone -ge $CurrentTotal) -and ((($PreviousDone -lt $PreviousTotal)) -or (-not $CurrentActive)))
  $newUntil = $Until
  if (-not $Paused -and ($completedByPrevious -or $completedNow)) { $newUntil = $NowMs + 5000 }
  $show = (($newUntil -gt $NowMs) -and (-not $Paused) -and (-not $CurrentActive))
  return [pscustomobject]@{ CompletionUntil = $newUntil; Show = $show }
}

function Get-IslandSessionId([string]$path) {
  $n = [IO.Path]::GetFileNameWithoutExtension($path)
  if ($n.StartsWith('session-', [StringComparison]::OrdinalIgnoreCase)) { $n = $n.Substring(8) }
  return $n
}

function Test-IslandSessionActive([bool]$turnWork, [int]$openStep, [DateTime]$mtimeUtc) {
  # turnWork 是明确的“本轮仍在跑”信号，但也要防止崩溃或残留投影造成永久活跃。
  # 长工具调用期间投影可能几十秒不写文件，因此给 turnWork 一个较宽的最大活跃时间。
  $age = ([DateTime]::UtcNow - $mtimeUtc).TotalSeconds
  if ($turnWork) { return ($age -le $script:IslandSessionActiveMaxSeconds) }
  if ($openStep -le 0) { return $false }
  return ($age -le 30)
}

function Get-IslandJsonProperty($element, [string]$name) {
  if ($null -eq $element) { return $null }
  try { return $element.GetProperty($name) } catch { return $null }
}

function Get-IslandJsonString($element) {
  if ($null -eq $element) { return '' }
  try {
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::String) { return [string]$element.GetString() }
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::Number) { return [string]$element.GetRawText() }
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::True) { return 'True' }
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::False) { return 'False' }
  } catch { }
  return ''
}

function Get-IslandJsonInt($element) {
  if ($null -eq $element) { return 0 }
  try {
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::Number) { return [int]$element.GetInt64() }
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::String) { return [int]$element.GetString() }
  } catch { }
  return 0
}

function Get-IslandJsonDouble($element) {
  if ($null -eq $element) { return 0.0 }
  try {
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::Number) { return [double]$element.GetDouble() }
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::String) { return [double]$element.GetString() }
  } catch { }
  return 0.0
}

function Get-IslandJsonBool($element) {
  if ($null -eq $element) { return $false }
  try {
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::True) { return $true }
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::False) { return $false }
  } catch { }
  return $false
}

function ConvertTo-IslandThinkingLines($element) {
  $list = [System.Collections.Generic.List[object]]::new()
  if ($null -eq $element) { return @() }
  try {
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
      foreach ($line in $element.EnumerateArray()) {
        $list.Add([pscustomobject]@{
          text = (Get-IslandJsonString (Get-IslandJsonProperty $line 'text'))
          internal = (Get-IslandJsonBool (Get-IslandJsonProperty $line 'internal'))
          turn = (Get-IslandJsonInt (Get-IslandJsonProperty $line 'turn'))
        })
      }
    }
  } catch { }
  return $list.ToArray()
}

function ConvertTo-IslandTaskItems($element) {
  $items = @()
  if ($null -eq $element) { return @() }
  try {
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
      foreach ($item in $element.EnumerateArray()) {
        $items += [pscustomobject]@{
          id = (Get-IslandJsonString (Get-IslandJsonProperty $item 'id'))
          section = (Get-IslandJsonString (Get-IslandJsonProperty $item 'section'))
          text = (Get-IslandJsonString (Get-IslandJsonProperty $item 'text'))
          inferred = (Get-IslandJsonBool (Get-IslandJsonProperty $item 'inferred'))
        }
      }
    }
  } catch { }
  return $items
}

function ConvertTo-IslandTaskVersions($element) {
  # 灵动岛只渲染最后一版任务；历史版本不参与显示，构造全部版本会浪费对象分配。
  # seq 必须保留：宿主用 closed.seq >= 最新版本 seq 判定任务已关闭（task-state.mjs currentVersion）。
  $versions = @()
  if ($null -eq $element) { return @() }
  try {
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
      $last = $null
      $hasLast = $false
      foreach ($version in $element.EnumerateArray()) { $last = $version; $hasLast = $true }
      if ($hasLast) {
        $versions = @([pscustomobject]@{
          v = (Get-IslandJsonInt (Get-IslandJsonProperty $last 'v'))
          seq = (Get-IslandJsonInt (Get-IslandJsonProperty $last 'seq'))
          items = (ConvertTo-IslandTaskItems (Get-IslandJsonProperty $last 'items'))
        })
      }
    }
  } catch { }
  return $versions
}

function ConvertTo-IslandTaskClosed($element) {
  # 关闭记录形状 {status,title,summary,v,at,seq}；status=done/dropped 时计划不该再渲染。
  if ($null -eq $element -or $element.ValueKind -eq [System.Text.Json.JsonValueKind]::Null) { return $null }
  try {
    if ($element.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) { return $null }
    return [pscustomobject]@{
      status = (Get-IslandJsonString (Get-IslandJsonProperty $element 'status'))
      v = (Get-IslandJsonInt (Get-IslandJsonProperty $element 'v'))
      seq = (Get-IslandJsonInt (Get-IslandJsonProperty $element 'seq'))
    }
  } catch { return $null }
}

function ConvertTo-IslandJsonFlags($element) {
  $flags = [pscustomobject]@{}
  if ($null -eq $element) { return $flags }
  try {
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
      foreach ($prop in $element.EnumerateObject()) {
        $flags | Add-Member -NotePropertyName $prop.Name -NotePropertyValue (Get-IslandJsonString $prop.Value) -Force
      }
    }
  } catch { }
  return $flags
}

function ConvertTo-IslandContextDays($element, [string]$OnlyKey = '') {
  # Get-Snapshot 只读取今天的统计；给 OnlyKey 时跳过多余日期的对象构造。
  $days = [pscustomobject]@{}
  if ($null -eq $element) { return $days }
  try {
    if ($element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
      foreach ($prop in $element.EnumerateObject()) {
        if ($OnlyKey -and $prop.Name -ne $OnlyKey) { continue }
        $day = $prop.Value
        $days | Add-Member -NotePropertyName $prop.Name -NotePropertyValue ([pscustomobject]@{
          turns = (Get-IslandJsonInt (Get-IslandJsonProperty $day 'turns'))
          toolCalls = (Get-IslandJsonInt (Get-IslandJsonProperty $day 'toolCalls'))
          tokens = (Get-IslandJsonDouble (Get-IslandJsonProperty $day 'tokens'))
          wallMs = (Get-IslandJsonDouble (Get-IslandJsonProperty $day 'wallMs'))
        }) -Force
      }
    }
  } catch { }
  return $days
}

function Get-IslandCardWaiting($rowsEl, [string]$sessionId = '') {
  # Deep PTC 卡片账本里真正在等用户的卡：规则对齐宿主 interaction/card-lifecycle.mjs 的 waiting()。
  # 只看每个 id 的最新 rev；phase 为 open/stopping 且没有 result、且这张卡本来就会等（非 card 或带按钮）才算。
  $list = [System.Collections.Generic.List[object]]::new()
  try {
    $valEl = Get-IslandJsonProperty (Get-IslandJsonProperty $rowsEl 'deepPtcCards') 'val'
    if ($null -eq $valEl) { return @() }
    $versEl = Get-IslandJsonProperty $valEl 'versions'
    if ($null -eq $versEl -or $versEl.ValueKind -ne [System.Text.Json.JsonValueKind]::Array) { return @() }
    $side = Get-IslandJsonBool (Get-IslandJsonProperty $valEl 'side')
    $delegated = Get-IslandJsonBool (Get-IslandJsonProperty $valEl 'delegated')
    $own = Get-IslandJsonInt (Get-IslandJsonProperty $valEl 'own')
    $latest = @{}
    foreach ($v in $versEl.EnumerateArray()) {
      $id = Get-IslandJsonString (Get-IslandJsonProperty $v 'id')
      if (-not $id) { continue }
      $rev = Get-IslandJsonInt (Get-IslandJsonProperty $v 'rev')
      if (-not $latest.ContainsKey($id) -or $rev -gt $latest[$id].rev) {
        $latest[$id] = [pscustomobject]@{ rev = $rev; el = $v }
      }
    }
    $mainOnly = @('task-ask', 'task-confirm', 'task-adjust', 'sleep-confirm')
    foreach ($entry in $latest.Values) {
      $el = $entry.el
      $kind = Get-IslandJsonString (Get-IslandJsonProperty $el 'kind')
      if (-not $kind) { $kind = 'card' }
      $posted = Get-IslandJsonInt (Get-IslandJsonProperty $el 'posted')
      if (($side -or $delegated) -and -not ($posted -ge $own)) { continue }
      if ($side -and ($mainOnly -contains $kind)) { continue }
      $phase = Get-IslandJsonString (Get-IslandJsonProperty $el 'phase')
      $hasResult = $null -ne (Get-IslandJsonProperty $el 'result')
      $actionsEl = Get-IslandJsonProperty $el 'actions'
      $actionCount = if ($actionsEl -and $actionsEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) { $actionsEl.GetArrayLength() } else { 0 }
      $waits = ($kind -ne 'card') -or ($actionCount -gt 0)
      $isWaiting = ($phase -eq 'stopping') -or (($phase -eq 'open') -and (-not $hasResult) -and $waits)
      if (-not $isWaiting) { continue }

      $questions = @()
      $qEl = Get-IslandJsonProperty $el 'questions'
      if ($qEl -and $qEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
        foreach ($q in $qEl.EnumerateArray()) {
          $opts = @()
          $oEl = Get-IslandJsonProperty $q 'options'
          if ($oEl -and $oEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
            foreach ($o in $oEl.EnumerateArray()) {
              $opts += [pscustomobject]@{
                value = (Get-IslandJsonString (Get-IslandJsonProperty $o 'value'))
                label = (Get-IslandJsonString (Get-IslandJsonProperty $o 'label'))
              }
            }
          }
          $questions += [pscustomobject]@{
            id = (Get-IslandJsonString (Get-IslandJsonProperty $q 'id'))
            prompt = (Get-IslandJsonString (Get-IslandJsonProperty $q 'prompt'))
            type = (Get-IslandJsonString (Get-IslandJsonProperty $q 'type'))
            optional = (Get-IslandJsonBool (Get-IslandJsonProperty $q 'optional'))
            options = $opts
          }
        }
      }

      # 只有「纯回复」按钮能在岛上点：带 run 命令的会执行宿主机命令，带 {占位} 的要先填值，都不在岛上提供。
      $actions = @()
      if ($actionCount -gt 0) {
        foreach ($a in $actionsEl.EnumerateArray()) {
          if ($null -ne (Get-IslandJsonProperty $a 'run')) { continue }
          $replyEl = Get-IslandJsonProperty $a 'reply'
          $reply = if ($replyEl -and $replyEl.ValueKind -eq [System.Text.Json.JsonValueKind]::String) { [string]$replyEl.GetString() } else { '' }
          if ($reply -match '\{[A-Za-z0-9_]+\}') { continue }
          $actions += [pscustomobject]@{
            id = (Get-IslandJsonString (Get-IslandJsonProperty $a 'id'))
            label = (Get-IslandJsonString (Get-IslandJsonProperty $a 'label'))
          }
        }
      }

      # task-adjust / sleep-confirm 的正文就在 rows 里：岛上不显示就等于盲确认。
      $rows = @()
      $rowsEl = Get-IslandJsonProperty $el 'rows'
      if ($rowsEl -and $rowsEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
        foreach ($r in $rowsEl.EnumerateArray()) {
          if ($rows.Count -ge 6) { break }
          $rows += [pscustomobject]@{
            op = (Get-IslandJsonString (Get-IslandJsonProperty $r 'op'))
            section = (Get-IslandJsonString (Get-IslandJsonProperty $r 'section'))
            label = (Get-IslandJsonString (Get-IslandJsonProperty $r 'label'))
            after = (Get-IslandJsonString (Get-IslandJsonProperty $r 'after'))
            value = (Get-IslandJsonString (Get-IslandJsonProperty $r 'value'))
          }
        }
      }

      $list.Add([pscustomobject]@{
        id = (Get-IslandJsonString (Get-IslandJsonProperty $el 'id'))
        rev = [long]$entry.rev
        sessionId = $sessionId
        kind = $kind
        title = (Get-IslandJsonString (Get-IslandJsonProperty $el 'title'))
        subtitle = (Get-IslandJsonString (Get-IslandJsonProperty $el 'subtitle'))
        phase = $phase
        requiresHostShutdown = (Get-IslandJsonBool (Get-IslandJsonProperty $el 'requiresHostShutdown'))
        questions = $questions
        actions = $actions
        rows = $rows
      })
    }
    return @($list | Sort-Object -Property rev)
  } catch { return @() }
}
function Read-IslandSessionRows([string]$path) {
  # 只数「等你处理」的条目数，不构造明细：岛上只需要知道有没有、有几个。
  function Get-IslandWaitingCounts($rowsEl, $waitCards) {
    $questions = 0
    $inbox = 0
    $cards = 0
    try {
      $activeEl = Get-IslandJsonProperty (Get-IslandJsonProperty (Get-IslandJsonProperty (Get-IslandJsonProperty $rowsEl 'userQuestions') 'val') 'questions') 'active'
      if ($null -ne $activeEl -and $activeEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) { $questions = $activeEl.GetArrayLength() }
    } catch { }
    try {
      $vEl = Get-IslandJsonProperty (Get-IslandJsonProperty $rowsEl 'inbox') 'val'
      if ($null -ne $vEl) {
        foreach ($k in @('next-turn', 'next-step')) {
          $qEl = Get-IslandJsonProperty (Get-IslandJsonProperty $vEl 'queues') $k
          if ($null -ne $qEl -and $qEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) { $inbox += $qEl.GetArrayLength() }
        }
        $pEl = Get-IslandJsonProperty (Get-IslandJsonProperty $vEl 'claim') 'pending'
        if ($null -ne $pEl -and $pEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) { $inbox += $pEl.GetArrayLength() }
      }
    } catch { }
    try {
      $psEl = Get-IslandJsonProperty (Get-IslandJsonProperty (Get-IslandJsonProperty $rowsEl 'actionCards') 'val') 'pendingStatus'
      if ($null -ne $psEl -and $psEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) { $cards = @($psEl.EnumerateObject()).Count }
    } catch { }
    foreach ($wc in @($waitCards)) {
      if ($wc.kind -eq 'question' -or $wc.kind -eq 'task-ask') { $questions++ } else { $cards++ }
    }
    return [pscustomobject]@{ questions = $questions; inbox = $inbox; cards = $cards }
  }

  $doc = $null
  $stream = $null
  try {
    # 直接解析文件流，避免先把 2MB JSON 读成字符串再解析，减少一次大对象分配。
    $stream = [IO.File]::OpenRead($path)
    $doc = [System.Text.Json.JsonDocument]::Parse($stream)
    $rowsEl = Get-IslandJsonProperty (Get-IslandJsonProperty $doc.RootElement 'record') 'rows'
    if ($null -eq $rowsEl) { return $null }

    $tlEl = Get-IslandJsonProperty $rowsEl 'thinkingLog'
    $tlValEl = Get-IslandJsonProperty $tlEl 'val'
    $tl = $null
    if ($null -ne $tlValEl) {
      $tl = [pscustomobject]@{
        turnCursor = (Get-IslandJsonInt (Get-IslandJsonProperty $tlValEl 'turnCursor'))
        turnWork = (Get-IslandJsonBool (Get-IslandJsonProperty $tlValEl 'turnWork'))
        idle = (Get-IslandJsonBool (Get-IslandJsonProperty $tlValEl 'idle'))
        turnStartedAt = (Get-IslandJsonDouble (Get-IslandJsonProperty $tlValEl 'turnStartedAt'))
        lines = (ConvertTo-IslandThinkingLines (Get-IslandJsonProperty $tlValEl 'lines'))
      }
    }

    $dtEl = Get-IslandJsonProperty $rowsEl 'deepPtcTask'
    $dtValEl = Get-IslandJsonProperty $dtEl 'val'
    $dt = $null
    if ($null -ne $dtValEl) {
      $draftEl = Get-IslandJsonProperty $dtValEl 'draft'
      $draft = $null
      if ($null -ne $draftEl -and $draftEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
        $draft = [pscustomobject]@{ items = (ConvertTo-IslandTaskItems (Get-IslandJsonProperty $draftEl 'items')) }
      }
      $dt = [pscustomobject]@{
        versions = (ConvertTo-IslandTaskVersions (Get-IslandJsonProperty $dtValEl 'versions'))
        paused = (Get-IslandJsonBool (Get-IslandJsonProperty $dtValEl 'paused'))
        progress = (ConvertTo-IslandJsonFlags (Get-IslandJsonProperty $dtValEl 'progress'))
        closed = (ConvertTo-IslandTaskClosed (Get-IslandJsonProperty $dtValEl 'closed'))
        draft = $draft
      }
    }

    $taskEl = Get-IslandJsonProperty $rowsEl 'sessionStats'
    $taskValEl = Get-IslandJsonProperty $taskEl 'val'
    $task = $null
    if ($null -ne $taskValEl) {
      $openEl = Get-IslandJsonProperty $taskValEl 'openStep'
      $task = [pscustomobject]@{
        steps = (Get-IslandJsonInt (Get-IslandJsonProperty $taskValEl 'steps'))
        openStep = if ($null -ne $openEl) { [pscustomobject]@{ step = (Get-IslandJsonInt (Get-IslandJsonProperty $openEl 'step')) } } else { $null }
      }
    }

    $cpEl = Get-IslandJsonProperty $rowsEl 'contextPressure'
    $cpValEl = Get-IslandJsonProperty $cpEl 'val'
    $cp = $null
    if ($null -ne $cpValEl) {
      $cp = [pscustomobject]@{
        surfaceTokens = (Get-IslandJsonDouble (Get-IslandJsonProperty $cpValEl 'surfaceTokens'))
        pressureTokens = (Get-IslandJsonDouble (Get-IslandJsonProperty $cpValEl 'pressureTokens'))
        contextWindow = (Get-IslandJsonDouble (Get-IslandJsonProperty $cpValEl 'contextWindow'))
      }
    }

    $msEl = Get-IslandJsonProperty $rowsEl 'modelSelection'
    $msValEl = Get-IslandJsonProperty $msEl 'val'
    $lastUsedEl = Get-IslandJsonProperty $msValEl 'lastUsed'
    $ms = if ($null -ne $lastUsedEl) { [pscustomobject]@{ lastUsed = [pscustomobject]@{ model = (Get-IslandJsonString (Get-IslandJsonProperty $lastUsedEl 'model')) } } } else { $null }

    $caEl = Get-IslandJsonProperty $rowsEl 'contextActivity'
    $caValEl = Get-IslandJsonProperty $caEl 'val'
    $todayKey = (Get-Date).ToString('yyyy-MM-dd')
    $ca = if ($null -ne $caValEl) { [pscustomobject]@{ days = (ConvertTo-IslandContextDays (Get-IslandJsonProperty $caValEl 'days') $todayKey) } } else { $null }
    $waitCards = @(Get-IslandCardWaiting $rowsEl (Get-IslandSessionId $path))

    return [pscustomobject]@{
      thinkingLog = [pscustomobject]@{ val = $tl }
      deepPtcTask = [pscustomobject]@{ val = $dt }
      sessionStats = [pscustomobject]@{ val = $task }
      contextPressure = [pscustomobject]@{ val = $cp }
      modelSelection = [pscustomobject]@{ val = $ms }
      title = [pscustomobject]@{ val = (Get-IslandJsonString (Get-IslandJsonProperty (Get-IslandJsonProperty $rowsEl 'title') 'val')) }
      titleSnapshot = [pscustomobject]@{ val = [pscustomobject]@{ title = (Get-IslandJsonString (Get-IslandJsonProperty (Get-IslandJsonProperty (Get-IslandJsonProperty $rowsEl 'titleSnapshot') 'val') 'title')) } }
      sessionListMetadata = [pscustomobject]@{ val = [pscustomobject]@{ lastPromptAt = (Get-IslandJsonDouble (Get-IslandJsonProperty (Get-IslandJsonProperty (Get-IslandJsonProperty $rowsEl 'sessionListMetadata') 'val') 'lastPromptAt')) } }
      contextActivity = [pscustomobject]@{ val = $ca }
      waiting = (Get-IslandWaitingCounts $rowsEl $waitCards)
      waitingCards = $waitCards
    }
  } catch {
    return $null
  } finally {
    if ($null -ne $doc) { $doc.Dispose() }
    if ($null -ne $stream) { $stream.Dispose() }
  }
}

function Read-IslandSessionSummaryRows([string]$path) {
  # 目录扫描只需要标题、活跃标记、暂停和当前步骤；不构造时间轴行、任务明细和今日统计。
  $doc = $null
  $stream = $null
  try {
    $stream = [IO.File]::OpenRead($path)
    $doc = [System.Text.Json.JsonDocument]::Parse($stream)
    $rowsEl = Get-IslandJsonProperty (Get-IslandJsonProperty $doc.RootElement 'record') 'rows'
    if ($null -eq $rowsEl) { return $null }

    $tlEl = Get-IslandJsonProperty $rowsEl 'thinkingLog'
    $tlValEl = Get-IslandJsonProperty $tlEl 'val'
    $turnWork = $false
    $idle = $true
    if ($null -ne $tlValEl) {
      $turnWork = Get-IslandJsonBool (Get-IslandJsonProperty $tlValEl 'turnWork')
      $idle = Get-IslandJsonBool (Get-IslandJsonProperty $tlValEl 'idle')
    }

    $dtEl = Get-IslandJsonProperty $rowsEl 'deepPtcTask'
    $dtValEl = Get-IslandJsonProperty $dtEl 'val'
    $paused = $false
    if ($null -ne $dtValEl) { $paused = Get-IslandJsonBool (Get-IslandJsonProperty $dtValEl 'paused') }

    $taskEl = Get-IslandJsonProperty $rowsEl 'sessionStats'
    $taskValEl = Get-IslandJsonProperty $taskEl 'val'
    $openStep = 0
    if ($null -ne $taskValEl) {
      $openEl = Get-IslandJsonProperty $taskValEl 'openStep'
      if ($null -ne $openEl) { $openStep = Get-IslandJsonInt (Get-IslandJsonProperty $openEl 'step') }
    }

    $title = Get-IslandJsonString (Get-IslandJsonProperty (Get-IslandJsonProperty $rowsEl 'title') 'val')
    $titleSnapshot = Get-IslandJsonString (Get-IslandJsonProperty (Get-IslandJsonProperty (Get-IslandJsonProperty $rowsEl 'titleSnapshot') 'val') 'title')
    $lastPromptAt = Get-IslandJsonDouble (Get-IslandJsonProperty (Get-IslandJsonProperty (Get-IslandJsonProperty $rowsEl 'sessionListMetadata') 'val') 'lastPromptAt')

    return [pscustomobject]@{
      thinkingLog = [pscustomobject]@{ val = [pscustomobject]@{ turnWork = $turnWork; idle = $idle } }
      deepPtcTask = [pscustomobject]@{ val = [pscustomobject]@{ paused = $paused } }
      sessionStats = [pscustomobject]@{ val = [pscustomobject]@{ openStep = [pscustomobject]@{ step = $openStep } } }
      title = [pscustomobject]@{ val = $title }
      titleSnapshot = [pscustomobject]@{ val = [pscustomobject]@{ title = $titleSnapshot } }
      sessionListMetadata = [pscustomobject]@{ val = [pscustomobject]@{ lastPromptAt = $lastPromptAt } }
    }
  } catch {
    return $null
  } finally {
    if ($null -ne $doc) { $doc.Dispose() }
    if ($null -ne $stream) { $stream.Dispose() }
  }
}

function Get-IslandSessionSummaryCached($cached) {
  if ($null -eq $cached) { return $null }
  $cached.Active = (Test-IslandSessionActive $cached.TurnWork $cached.OpenStep $cached.MtimeUtc)
  return $cached
}

function Read-IslandSessionSummary([string]$path) {
  try {
    $fi = [IO.FileInfo]::new($path)
    $mt = $fi.LastWriteTimeUtc
    $mtTicks = $mt.Ticks
  } catch { return $null }
  $cached = $script:IslandSessionCache[$path]
  if ($null -ne $cached -and $cached.MtimeTicks -eq $mtTicks) {
    # 文件没变时仍要按当前时间重算 Active，否则缓存会把 openStep 的活动状态永久冻结。
    return (Get-IslandSessionSummaryCached $cached)
  }
  try {
    $rows = Read-IslandSessionSummaryRows $path
    if ($null -eq $rows) { return (Get-IslandSessionSummaryCached $cached) }
  } catch { return (Get-IslandSessionSummaryCached $cached) }
  $id = Get-IslandSessionId $path
  $title = ''
  $lastPromptAt = 0.0
  $turnWork = $false
  $idle = $true
  $openStep = 0
  $paused = $false
  try {
    if ($rows.title -and $rows.title.val) { $title = [string]$rows.title.val }
    if (-not $title -and $rows.titleSnapshot -and $rows.titleSnapshot.val -and $rows.titleSnapshot.val.title) { $title = [string]$rows.titleSnapshot.val.title }
    if ($rows.sessionListMetadata -and $rows.sessionListMetadata.val -and $null -ne $rows.sessionListMetadata.val.lastPromptAt) { $lastPromptAt = [double]$rows.sessionListMetadata.val.lastPromptAt }
    if ($rows.thinkingLog -and $rows.thinkingLog.val) {
      $tl = $rows.thinkingLog.val
      $turnWork = [bool]$tl.turnWork
      $idle = [bool]$tl.idle
    }
    if ($rows.sessionStats -and $rows.sessionStats.val -and $rows.sessionStats.val.openStep -and $null -ne $rows.sessionStats.val.openStep.step) {
      $openStep = [int]$rows.sessionStats.val.openStep.step
    }
    if ($rows.deepPtcTask -and $rows.deepPtcTask.val) { $paused = [bool]$rows.deepPtcTask.val.paused }
  } catch { }
  if (-not $title) { $title = '会话 ' + $id.Substring(0, [Math]::Min(8, $id.Length)) }
  $active = Test-IslandSessionActive $turnWork $openStep $mt
  $sortAt = [Math]::Max($lastPromptAt, ([DateTimeOffset]$mt).ToUnixTimeMilliseconds())
  $entry = [pscustomobject]@{
    Path = $path; Id = $id; Title = $title; LastPromptAt = $lastPromptAt;
    MtimeUtc = $mt; MtimeTicks = $mtTicks; SortAt = $sortAt;
    Active = $active; Paused = $paused; TurnWork = $turnWork; Idle = $idle; OpenStep = $openStep
  }
  $script:IslandSessionCache[$path] = $entry
  return $entry
}

function Read-IslandWorkspaceScope {
  # workspace.json 是 DSH 自己维护的工作区索引。只把当前默认工作区登记且未归档的
  # 会话纳入灵动岛，避免把其它工作区或已归档会话的投影缓存也显示出来。
  $result = [pscustomobject]@{
    Loaded = $false
    HasWorkspace = $false
    File = $script:IslandWorkspaceFile
    Path = $null
    SessionIds = @{}
    Archived = @{}
  }
  try {
    if (-not $script:IslandWorkspaceFile -or -not (Test-Path -LiteralPath $script:IslandWorkspaceFile)) {
      if ($null -ne $script:IslandWorkspaceCache) { return $script:IslandWorkspaceCache }
      return $result
    }
    $fi = [IO.FileInfo]::new($script:IslandWorkspaceFile)
    $ticks = $fi.LastWriteTimeUtc.Ticks
    if ($null -ne $script:IslandWorkspaceCache -and $script:IslandWorkspaceCacheTicks -eq $ticks) { return $script:IslandWorkspaceCache }
    $raw = [IO.File]::ReadAllText($script:IslandWorkspaceFile, [Text.Encoding]::UTF8)
    $doc = $null
    try {
      $doc = [System.Text.Json.JsonDocument]::Parse($raw)
      $root = $doc.RootElement
      $g = Get-IslandJsonProperty $root 'global'
      $archivedEl = Get-IslandJsonProperty $g 'archivedSessionIds'
      if ($null -ne $archivedEl -and $archivedEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
        foreach ($aidEl in $archivedEl.EnumerateArray()) {
          $sid = Get-IslandJsonString $aidEl
          if ($sid.StartsWith('session-', [StringComparison]::OrdinalIgnoreCase)) { $sid = $sid.Substring(8) }
          if ($sid) { $result.Archived[$sid] = $true }
        }
      }
      $gid = Get-IslandJsonString (Get-IslandJsonProperty $g 'defaultWorkspaceId')
      $workspaces = Get-IslandJsonProperty (Get-IslandJsonProperty $root 'tables') 'workspaces'
      $wsEl = $null
      if ($gid) { $wsEl = Get-IslandJsonProperty $workspaces $gid }
      if ($null -ne $wsEl -and $wsEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
        $result.HasWorkspace = $true
        $result.Path = Get-IslandJsonString (Get-IslandJsonProperty $wsEl 'path')
        $idsEl = Get-IslandJsonProperty $wsEl 'sessionIds'
        if ($null -ne $idsEl -and $idsEl.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
          foreach ($sidEl in $idsEl.EnumerateArray()) {
            $sid = Get-IslandJsonString $sidEl
            if ($sid.StartsWith('session-', [StringComparison]::OrdinalIgnoreCase)) { $sid = $sid.Substring(8) }
            if ($sid -and -not $result.Archived.ContainsKey($sid)) { $result.SessionIds[$sid] = $true }
          }
        }
        $result.Loaded = $true
      }
    } finally {
      if ($null -ne $doc) { $doc.Dispose() }
    }
    $script:IslandWorkspaceCache = $result
    $script:IslandWorkspaceCacheTicks = $ticks
  } catch {
    if ($null -ne $script:IslandWorkspaceCache) { return $script:IslandWorkspaceCache }
  }
  return $result
}

function Get-IslandSessionRegistry([switch]$Force) {
  $now = Get-Date
  # 节流只看时间，不看上一个结果是否为空：列表被工作区筛选成空（例如切到别的工作区）时
  # 带上 `.Count -gt 0` 会让每个 tick 都重扫目录 + 对最多 120 个投影取 FileInfo。
  if (-not $Force -and (($now - $script:IslandSessionScanAt).TotalSeconds -lt $script:IslandSessionScanSeconds)) { return @($script:IslandSessions) }
  $list = New-Object System.Collections.ArrayList
  try {
    $infos = New-Object System.Collections.ArrayList
    foreach ($f in [IO.Directory]::EnumerateFiles($script:CacheDir, 'session-*.json')) {
      try { [void]$infos.Add([IO.FileInfo]::new($f)) } catch { }
    }
    $ordered = @($infos | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First $script:IslandSessionMaxFiles)
    if ($script:IslandPinnedSessionId) {
      $pinned = @($infos | Where-Object { (Get-IslandSessionId $_.FullName) -eq $script:IslandPinnedSessionId } | Select-Object -First 1)
      if ($pinned.Count -gt 0 -and -not ($ordered | Where-Object { $_.FullName -eq $pinned[0].FullName })) { $ordered += $pinned[0] }
    }
    $scope = Read-IslandWorkspaceScope
    foreach ($fi in $ordered) {
      if ($scope.HasWorkspace) {
        $sid = Get-IslandSessionId $fi.FullName
        if (-not $scope.SessionIds.ContainsKey($sid) -or $scope.Archived.ContainsKey($sid)) { continue }
      }
      $entry = Read-IslandSessionSummary $fi.FullName
      if ($null -ne $entry) { [void]$list.Add($entry) }
    }
  } catch { }
  $script:IslandSessions = @($list.ToArray())
  $script:IslandSessionScanAt = $now
  $alive = @{}
  foreach ($e in $script:IslandSessions) { $alive[$e.Path] = $true }
  $keys = @($script:IslandSessionCache.Keys)
  foreach ($k in $keys) { if (-not $alive.ContainsKey($k)) { [void]$script:IslandSessionCache.Remove($k) } }
  return @($script:IslandSessions)
}

function Read-IslandSelectionState {
  $script:IslandSelectionMode = 'auto'
  $script:IslandPinnedSessionId = $null
  try {
    if (Test-Path -LiteralPath $script:IslandSelectionFile) {
      $j = Get-Content -LiteralPath $script:IslandSelectionFile -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($j.mode -eq 'pinned' -and $j.pinnedId) {
        $script:IslandSelectionMode = 'pinned'
        $script:IslandPinnedSessionId = [string]$j.pinnedId
      }
    }
  } catch { }
  return [pscustomobject]@{ Mode = $script:IslandSelectionMode; PinnedId = $script:IslandPinnedSessionId }
}

function Save-IslandSelectionState {
  try {
    $o = @{ v = 1; mode = $script:IslandSelectionMode; pinnedId = $script:IslandPinnedSessionId } | ConvertTo-Json
    $tmp = $script:IslandSelectionFile + '.tmp'
    Set-Content -LiteralPath $tmp -Value $o -Encoding UTF8
    Move-Item -LiteralPath $tmp -Destination $script:IslandSelectionFile -Force
  } catch { }
}

function Set-IslandSelectionMode([string]$Mode, [string]$PinnedId) {
  if ($Mode -eq 'pinned') {
    if (-not $PinnedId) { return }
    $script:IslandSelectionMode = 'pinned'
    $script:IslandPinnedSessionId = $PinnedId
  } else {
    $script:IslandSelectionMode = 'auto'
    $script:IslandPinnedSessionId = $null
  }
  Save-IslandSelectionState
}

function Select-IslandSession {
  $list = @(Get-IslandSessionRegistry)
  if ($list.Count -eq 0) { return $null }
  if ($script:IslandSelectionMode -eq 'pinned' -and $script:IslandPinnedSessionId) {
    $p = @($list | Where-Object { $_.Id -eq $script:IslandPinnedSessionId } | Select-Object -First 1)
    if ($p.Count -gt 0) { return $p[0] }
    Set-IslandSelectionMode 'auto' ''
  }
  $cur = $null
  if ($script:lastPath) { $cur = @($list | Where-Object { $_.Path -eq $script:lastPath } | Select-Object -First 1) }
  $now = [DateTime]::UtcNow
  $stickySeconds = $script:IslandSessionStickySeconds
  if ($cur.Count -gt 0 -and $cur[0].TurnWork) { $stickySeconds = $script:IslandSessionActiveMaxSeconds }
  if ($cur.Count -gt 0 -and ($cur[0].Active -and (($now - $cur[0].MtimeUtc).TotalSeconds -le $stickySeconds))) { return $cur[0] }
  $active = @($list | Where-Object { $_.Active } | Sort-Object SortAt -Descending)
  if ($active.Count -gt 0) { return $active[0] }
  $latest = @($list | Sort-Object SortAt -Descending)
  if ($latest.Count -gt 0) { return $latest[0] }
  return $null
}

function Get-IslandSessionView([string]$SelectedId) {
  # 同一扫描窗口内视图不变，按 scanAt+选择态 缓存，省掉每 tick 的两次排序。
  $list = @(Get-IslandSessionRegistry)
  # 先取注册表再算键：取注册表会刷新 IslandSessionScanAt，键若先算，刷新后首次调用必然漏缓存。
  $cacheKey = ([string]$script:IslandSessionScanAt.Ticks) + '|' + [string]$script:IslandSelectionMode + '|' + [string]$script:IslandPinnedSessionId + '|' + [string]$SelectedId
  if ($script:IslandViewCache -and $script:IslandViewCacheKey -eq $cacheKey) { return $script:IslandViewCache }
  $activeCount = @($list | Where-Object { $_.Active }).Count
  $ordered = @($list | Sort-Object @{ Expression = 'Active'; Descending = $true }, @{ Expression = 'SortAt'; Descending = $true })
  $top = @($ordered | Select-Object -First 6)
  if ($SelectedId) {
    $sel = @($ordered | Where-Object { $_.Id -eq $SelectedId } | Select-Object -First 1)
    if ($sel.Count -gt 0 -and -not ($top | Where-Object { $_.Id -eq $SelectedId })) { $top += $sel[0] }
  }
  $items = @($top | ForEach-Object {
    [pscustomobject]@{
      id = $_.Id; title = $_.Title; active = $_.Active; paused = $_.Paused;
      selected = ($_.Id -eq $SelectedId)
    }
  })
  $view = [pscustomobject]@{ Count = $list.Count; ActiveCount = $activeCount; Items = $items }
  $script:IslandViewCacheKey = $cacheKey
  $script:IslandViewCache = $view
  return $view
}

function Set-IslandWaitingState($snap) {
  # 等待用户时不要退回内置时钟：主行直接说明在等什么，琥珀色与暂停态区分开。
  # 快照新建与缓存命中两条路径共用这一处判定。
  if (-not $snap -or -not $snap.waiting.kind -or -not $snap.idle -or $snap.paused) { return }
  $snap.state = [string]$snap.waiting.text
  $snap.color = '#FFD60A'
  $snap.narr = [string]$snap.waiting.text
}

function Get-IslandWaitingState($counts) {
  # counts 来自 Read-IslandSessionRows 的 waiting 字段（提问卡/收件箱/动作卡条目数）。
  # 只做优先级判定：提问题 > 待确认 > 待处理。
  # 不提 approvalState：它只有策略(policy/approval)，没有「有待审批」语义。
  $questions = 0; $inbox = 0; $cards = 0
  if ($counts) {
    $questions = [int]$counts.questions
    $inbox = [int]$counts.inbox
    $cards = [int]$counts.cards
  }
  if ($questions -gt 0) { return [pscustomobject]@{ kind = 'answer'; text = '等你回答'; count = $questions } }
  if ($cards -gt 0) { return [pscustomobject]@{ kind = 'confirm'; text = '等你确认'; count = $cards } }
  if ($inbox -gt 0) { return [pscustomobject]@{ kind = 'inbox'; text = '有待处理'; count = $inbox } }
  return [pscustomobject]@{ kind = ''; text = ''; count = 0 }
}

Read-IslandSelectionState | Out-Null
