# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- 岛内直接回答/确认：会话投影 `deepPtcCards` 里处于等待中的提问卡与动作卡（`question` / `task-ask` / `task-confirm` / `task-adjust` / `sleep-confirm` 及带回复按钮的卡）现在会在展开态渲染，可在岛上点选项并提交；动作卡只显示纯回复按钮（带 `run` 或 `{占位}` 的仍引导回 DSH），必答文字题提示去 DSH 填写。控制服务新增 `POST /card-act`，经 `/deep-ptc-card-act` 命令回填。

### Changed

- 陈旧清扫间隔 `STALE_SWEEP_MS` 60s → 600s：每次清扫都要起一个 pwsh 做 CIM 进程枚举（约 0.5s CPU），一天从约 1440 次降到 144 次。
- `stopIsland()` 在 pidfile 有记录时直接按已知 pid 停，不再先起 pwsh 做全量进程发现。
- CI 去掉对失败用例的无条件重试，失败就是失败。
- README / README.en.md / island/README.md 补齐等待态与岛内回答、毛玻璃背景、尺寸与快捷键设置，性能数字更新为实测值。

### Fixed

- 等待态展开面板空白：只有 `waiting` 计数、没有可渲染卡片（userQuestions / inbox / actionCards）时，IdlePanel 与 ActivePanel 同时隐藏，展开态只剩空壳；现在改由「是否有等待卡」决定面板可见性。
- 展开态头部提示残留：`Set-IslandStatus` 的 flash 过期后 `expandSig` 不含 flash 文案，旧文字一直挂在 HeaderRight；现在 flash 文案进 `expandSig`，到点自动回落。
- `stopIsland()` 已知 pid 全死时不回退进程发现，只能等看门狗补杀；现在 `known.some(isPidAlive)` 为假就忘掉旧 pid 并走 `islandPids()`。
- 多卡提示被覆盖：`Update-WaitPanel` 里「还有 N 张卡在等你」会被 text 题 / task-confirm 分支的提示冲掉；现在拼接显示。
- 等待卡自带 `sessionId`：切换会话瞬间点按钮会用当前选中会话发 `/card-act`，导致「这张卡属于另一个对话」；现在按卡片渲染时的会话发送。
- `phase=stopping` 的卡仍渲染可点按钮（宿主会回「卡片操作仍在进行」）；现在只显示「操作正在执行…」。
- 全 optional 题空白提交被岛侧拦下（宿主 `readAnswers` 允许 `{}`）；现在仅在存在必答题时才拦。
- 可选文字题渲染了「提交回答」却无输入框；现在提示「文字题请到 DSH 里填写」。
- `task-confirm` 带 `requiresHostShutdown` 时仍显示「确认开始」（宿主会拒绝）；现在镜像宿主只提示去 DSH 改任务。
- `act` 成功固定显示「已执行」，忽略宿主返回文案（如「已把选择发给模型」）；现在回显宿主文案。
- 等待签名只含 `waiting.kind`：同一会话从「等确认」变成「等回答」以外的卡片变化（如新增一张 action 卡而 kind 不变）时不会重算展开面板，WaitPanel 与 ActivePanel 叠在一起；现在签名含卡片列表与 `phase`。
- `task-adjust` / `sleep-confirm` 的正文就是 `rows`（要改哪几条、改成什么；本轮要做什么），岛上只画了「应用修改 / 拒绝 / 开始」三个按钮，等于盲确认。现在从投影抽出 `rows`（最多 6 条）并按「增加 · goal：…」的形式渲染在按钮之上。
- `op` 映射补上真实投影用的 `edit` / `drop`（原先只有 add/update/remove，界面直接漏出英文 `edit ·` / `drop ·`）；`drop` 行只有 `key`，回退用 key 当标识。
- 多张卡同时等待时只看得到第一张，其余只有一行「还有 N 张卡在等你」；现在先给一条卡片选择行，点哪张就切到哪张。
- 主题切换后等待面板不重绘：`Apply-IslandTheme` 清了紧凑/展开/列表三个签名，唯独没清 `lastWaitSig`，而等待卡签名不含任何颜色输入，于是深色→浅色后副标题、提示、行文字、按钮全部沿用旧主题配色（浅色压浅底）。
- 浅色主题下副标题/提示读不清：`faint` 取 `#8E8E93`，对浅底 `#F2F2F7` 仅 2.92:1；`WaitSub` / `WaitHint` 的 Foreground 又写死在 XAML 里从不重刷。现在浅色 `faint` 抬到 `#6C6C70`（4.69:1），深色 `#636366`（3.28:1）抬到 `#8E8E93`（6.02:1），并把两个控件纳入主题刷色。
- 关掉 DSH 窗口后点岛上「打开 Harness」窗口出来了却点不动、打不了字，只能任务栏关掉重开：DSH 的关闭是 Electron `window.hide()`（收进托盘），而 `Activate-DshWindow` 只做 Win32 `ShowWindow` / `SetForegroundWindow`，Chromium 侧仍认为窗口不可见、不可聚焦，所有键鼠输入被丢弃。现在先 Win32 抢前台破掉前台锁，再清掉 `ELECTRON_RUN_AS_NODE` 拉一次 `dsh://open`（等价官方 `focusPrimaryWindow()` 的 restore → show → focus），两步缺一不可；`Get-DshHwnd` 增加隐藏窗口兜底查找（`hide()` 后主窗 `IsWindowVisible=false`，原来的按标题只认可见窗口，进程重启后就定位不到）。

## [1.6.0] - 2027-01-01

### Added

- 等待态：会话投影里出现待回答提问（userQuestions）、待确认动作卡（actionCards）或待处理收件箱（inbox）时，岛改为琥珀色 `#FFD60A` 并显示「等你回答 / 等你确认 / 有待处理」，优先级 提问 > 动作卡 > 收件箱。等待期间看门狗保持运行，文件变化仍能唤醒；任务标题/下一步继续显示在展开态。
- 会话行点击改为先固定该会话，再把 DSH 窗口切到前台（宿主目前没有打开指定会话的接口，只做聚焦）。
- 新增 `scale`（0.8–1.0）与 `hotkey`（如 `Ctrl+Alt+I`）两个设置项，均落在岛自己的 `settings.json`，不再读市场插件的配置；defaults.json 同步补上三项（含 `backdrop`），设置卡新增「尺寸」三档与「鼠标穿透快捷键」输入行。
- 毛玻璃背景（`backdrop: "acrylic"`）：非分层窗口走 DWM 亚克力——先 `DwmExtendFrameIntoClientArea(-1)` 把客户区变成玻璃，再设 `DWMWA_USE_IMMERSIVE_DARK_MODE` 跟随深浅主题，然后 `DWMWA_SYSTEMBACKDROP_TYPE=3`（失败回退 AccentPolicy），最后设圆角。设置卡新增「毛玻璃背景」开关，切换会重启岛进程。默认仍为纯色（solid）。

### Changed

- W32 interop 的 C# 类型改为按源码 SHA256 缓存 dll：首次启动编译一次，之后 `Add-Type -Path` 直接加载。省掉 Roslyn 常驻（实测私有内存 148.9MB → ~97MB，工作集 285MB → ~200MB）。

### Fixed

- 深色主题下毛玻璃发灰：窗口不设沉浸式深色标记时 DWM 按浅色画一层奶白底。
## [1.5.10] - 2026-12-30

### Fixed

- 「暂停」按钮点了没反应：它一直在 DSH 窗口里按名字找「暂停」按钮再点像素坐标，宿主根本没有这个按钮，所以永远返回「没找到按钮」。现在和宿主面板同一条路：控制服务新增 POST /task-control，用 commands 服务执行 /deep-ptc-task-control 命令（op=pause|resume，via=panel）—— 暂停写一条 hold 记录（真正的「等我」语义，会挡住后续改文件/跑命令的自动推进），恢复带 rev 校验并自动续跑一轮。
- snapshot 增加 rev 字段（取自 deepPtcTask 投影），恢复时带上它；rev 过期时按钮提示「任务状态已变化，请刷新再试」，不再假装成功。
- 旧宿主没有 commands 服务时仍退回原来「找宿主按钮」的老路，行为不倒退。
- `/task-control` 把结果读错了层：`commands.execute()` 返回的是 `{ commandId, result: { kind, text } }`，代码直接读 `out.kind`/`out.text`，于是**任何**结果都算成功、提示文字为空 —— 暂停失败（rev 过期、非 Deep PTC 会话、命令没注册）时按钮照样显示「已暂停」，等于开始说谎。现在按 `result` 解包，错误原样回显；测试桩也换成真实壳子的形状，这类错不会再被桩掩盖。
- 暂停失败时不再抢前台按坐标点 DSH 窗口：新宿主明确拒绝（非 Deep PTC 会话、rev 过期、没有 agent）只把原因提示出来；只有旧宿主（没有 commands 服务）才回退去找宿主按钮。
- 打断/暂停其实一直没生效：宿主里 agent 的 id 是 `session-<uuid>`，快照和接口传的是裸 uuid，`agents.get()` 永远拿不到，于是「打断」自 1.5.5 起一直返回 no-agent、被当成「当前没有在跑的回复」，从未真的 cancel。现在 `findAgent()` 依次试裸 id、`session-` 前缀 id，再扫 `agents.list()` 比对 `it.id`/`it.session.id`，打断与暂停都走它。活探针已从 `hasAgent:false` 变为命中。
- 「退出灵动岛」（右键菜单与托盘菜单）形同虚设：两处都只 `$win.Close()`，不写 `settings.enabled`，而控制服务的 watchdog 每 3 秒看到「启用中但进程不在」就重新拉起一个岛 —— 退出最多 3 秒后原地复活。现在统一走 `Invoke-IslandQuit`：先原子写 `enabled=false`，再 POST `/stop`（控制服务会顺手杀掉进程），只有没有控制端口时才退回关窗。测试断言 `quitDisablesBeforeClose` / `exitMenusUseQuit`。
- 关掉「仅在后台显示」后岛回不来：DSH 在前台时岛会隐藏并**停掉主定时器**，只靠 WinEvent 的前台切换事件唤醒；而关这一项是纯设置变化，没有任何窗口事件，于是岛一直藏着直到进程重启。现在自动隐藏时无条件保留 8 秒兜底轮询（隐藏态下只读设置，不重绘），手动「显示灵动岛」时再停掉它。测试断言 `autoHiddenKeepsFallbackPoll` / `manualUnhideStopsFallbackPoll`。
- 手动隐藏后菜单文案不同步：点「隐藏灵动岛」会停掉主定时器，而菜单文字是在 `Update-Island` 里刷新的，于是右键/托盘菜单一直显示「隐藏灵动岛」，看起来像没生效、得点两次才恢复。现在文案在 `Set-IslandManualHidden` 里就地更新。测试断言 `manualHideUpdatesMenuLabel`。
- `/state` 每 3 秒被设置卡轮询，却调 `isRunning({ force: true })` 强制做一次 CIM 全量进程发现：岛没在跑时，每次轮询都要现起一个 pwsh 扫进程（几百毫秒 CPU），正好抵消了发现 TTL 的意义。现在去掉 force，只靠 pidfile 的活进程判断（实时且便宜），发现 TTL 保持 20 秒。测试断言 `discoveryTtlGuard`：缓存过期后单次 /state 不再产生新 probe。

## [1.5.9] - 2026-12-30

### Changed

- 展开面板去掉「计划进度」整块：标题 + `0/0 · 0%` 百分比、5px 进度条、单行计划清单（✓/●/○）全部删除，`Add-PlanRow` 函数与相关画笔、FindName 一起清掉。任务进度仍在状态头 `任务 n/m` 和紧凑态进度环上，展开面板依次是 状态头 → 会话标题 → 下一步 → 最近动态 → 上下文/本轮步数/模型 → 按钮，少一层重复信息。
- snapshot 里只喂计划清单的 `items` 字段随之删除（`total/done/pct/ratio/current/task` 保留，仍供状态头和进度环使用）。

### Fixed

- 全屏看视频时点托盘「隐藏灵动岛」再点「显示灵动岛」，岛再也回不来：全屏隐藏只把窗口移到屏幕外、并不置 `islandHidden`，解除隐藏时又只认 `islandHidden`，于是两套状态各自为政。现在解除隐藏、以及托盘菜单「展开/收起」都会清掉 `fullscreenHidden` 并无条件 `Show-IslandWindow`（该函数仅在 `hiddenLeft` 非空时复位坐标，空调用无副作用）。测试断言 `unhideRestoresOffscreenWindow` / `trayExpandRestoresOffscreenWindow`。

## [1.5.8] - 2026-12-30

### Changed

- 托盘图标换成 DeepSeek 造型：状态色圆角方块 + 白色官方鲸鱼。鲸鱼取自 `island/deepseek.svg` 的 path，用 WPF `Geometry.Parse` 解析后按目标尺寸缩放绘制（源路径任意分辨率都能重绘，不靠位图缩小），任务栏上一眼是「DeepSeek 那只鲸鱼」；方块颜色继续带状态（空闲/思考/工具），不再是抽象圆点。
- 按系统真实 DPI 出物理像素尺寸的图标，4 倍超采样后再高质量缩小。以前写死 16px，被系统拉伸到 28px（本机 175% 缩放）发虚。注意宿主 pwsh 是 DPI 不感知进程，`SystemInformation.SmallIconSize` 和 `GetDpiForMonitor` 都只回 96dpi 下的 16，所以尺寸取自 `HKCU\Control Panel\Desktop\WindowMetrics\AppliedDPI`（96/120/144/168/192 → 16/20/24/28/32px）。
- 手动隐藏灵动岛后托盘图标同造型转灰（`#8E8E93` 底 + `#EDEDF0` 鲸鱼），tooltip 前缀变 `灵动岛（已隐藏）· …`，藏起来之后还知道它只是藏了。

### Fixed

- 托盘 tooltip 直接拼 `'灵动岛 · ' + header`，一旦超过 `NotifyIcon.Text` 的 63 字符上限就抛 `ArgumentException`，让整块更新静默失败（图标和提示都停在旧值）。现在先截断到 62 字符再加省略号。
- 鲸鱼在方块里的占比按尺寸自适应：24px 及以上 0.74，16/20px 提到 0.86，否则小图标缩完只剩一坨白点，认不出是鲸鱼。
- `$script:trayLogoPath` 用 `Join-Path $PSScriptRoot` 包在 try 里：脚本目录取不到时给空串、几何解析失败就退化成纯色方块，不能让 `$ErrorActionPreference = "Stop"` 把整个岛启动打断（和 1.5.6 的 APPDATA 崩溃同类）。

## [1.5.7] - 2026-12-30

### Changed

- 悬停手感：展开从 700ms 提到 450ms（不再像「没反应」），收起加 320ms 宽限——鼠标掠过胶囊边缘、或从面板挪去点右键菜单时，面板不再瞬间塌回去。
- 右键菜单（岛上与托盘）现在能看出状态：`鼠标穿透` 带勾选并跟随实际开关，主题项文案显示当前模式（自动/浅色/深色）；岛右键菜单补上 `隐藏灵动岛`（文案随状态变 `显示灵动岛`），托盘里同项也一并同步。

## [1.5.6] - 2026-12-30

### Fixed

- 选中的会话已经没有活 agent 时（`/abort` 回 `no-agent`），岛上的「打断」仍会退化成「抢前台 + 按坐标点 DSH 停止按钮」，可能停掉另一个正在跑的会话。现在 `no-agent` 与 `not-running` 一样按「当前没有在跑的回复」处理；只有控制服务不可达（旧宿主或取快照失败）才走坐标点击兜底。

- 「打断」「暂停」的反馈文字原来只写在展开面板的右上角，而按钮点完会立刻收起面板，等于用户看不到任何提示。现在同时写进紧凑态第二行（用主文字色提高可读性），1.6 秒后自动恢复日期/任务信息。

- 三个需要真端口的测试原来随机取 49000–50899，撞上 Windows 的 WinNAT/Hyper-V 保留端口段时会以 `listen EACCES` 直接崩测试（插件本身没问题）。新增 `port-pick.mjs`：先在候选端口真绑一次，绑得上才交给 `index.js`，绑不上就换下一个。原来还漏了 `test-hardening.mjs`、`test-exit-cleanup.mjs`、`test-port-self-heal.mjs`、`test-reload-exit-cleanup.mjs` 四个同款随机端口（全量跑时随机挂一个），一并改走 `pickPort()`；此后连跑 3 轮 27/27 稳定。

- 手动跑 `-ClickThroughSmoke` 会把 `clickThrough: true` 写进真实的 `%APPDATA%\DshIsland\settings.json`（等于悄悄替用户打开鼠标穿透），并让紧接着的 `-ClickThroughPollSmoke` 从「先关一次」开始，三个断言全报 false。现在 smoke 模式默认用临时状态目录，`-ClickThroughPollSmoke` 也先把内存态归零再断言；`test-click-through.mjs` 增加「同一状态目录先跑样式 smoke 再跑 poll smoke」的顺序无关性用例。

- 全屏自动隐藏原来只要前台有全屏窗口就藏，不管那块屏是不是岛所在的屏——副屏放全屏视频/游戏时，主屏的岛也被藏掉。现在先比 `Screen.FromHandle(岛窗口).DeviceName` 与前台窗口所在屏，不同屏就不隐藏（`Test-IslandFullscreenForeground`），`test-island-actions.mjs` 加 `fullscreenPerIslandScreen` 断言。

- 会话注册表的 5 秒扫-描节流带了 `-and $script:IslandSessions.Count -gt 0`，列表被工作区筛选成空时（例如切到另一个工作区）每个 tick 都会重扫目录并对最多 120 个投影取 FileInfo。现在节流只看时间，新增 `test-sessions-throttle.mjs` 断言「空列表下第二次调用不重扫」。

- 状态目录原来直接 `Join-Path $env:APPDATA 'DshIsland'`：从计划任务、服务或精简启动器起的进程里 `APPDATA` 为空，`Join-Path` 会因 `Path` 为 null 抛错，而脚本开了 `$ErrorActionPreference='Stop'`，结果是岛一启动就死、看门狗反复拉起。现在为空时退回 `[Environment]::GetFolderPath('ApplicationData')`，再不行才用临时目录；诊断文件也改用 `GetTempPath()`。`test-island-actions.mjs` 增加两条源码断言。

## [1.5.5] - 2026-12-30

### Fixed

- 岛上的「打断」在 DSH 0.4.x 上永远不生效：`ctx.sessions` 已没有 `retain()`，`abortSession` 恒返回 `no-sessions-service`，`$BtnStop` 只能退化成「抢前台 + 按坐标盲点 DSH 停止按钮」。改为优先走 `ctx.agents`：`agents.get(sessionId)` 存在且 `status === 'running'` 时调 `cancel({ kind: 'user' }, { keepInbox: true })`（只停当前轮、保留待处理 inbox）；没有 agents 服务的旧宿主仍保留原 `retain` 路径。空 `sessionId` 现在报 `no-session-id`，空转会话报 `not-running`，岛显示「当前没有在跑的回复」而不是盲点停止按钮。
- 设置里写错一个键的类型不再把同请求的其它键重置成 `defaults.json` 的值：`normalizeSettings(raw, base)` 改用当前保存值兜底（`writeSettings` 传 `prev`，`readSettings` 仍落 `DEFAULTS`）。实测 POST `{"transparent":"yes","completionPulse":0}` 之前会把手动保存的 `transparent:false` 顶回 `true`，现在原样保留；`test-settings-normalize.mjs` 的断言随之改为「保住当前值 + 兄弟键不动 + 文件缺键仍落默认」。

### Added

- `test-abort.mjs`：覆盖空 id、可取消、空转不取消、无 agent、无服务五个分支，并断言 `cancel` 收到 `{ kind: 'user' }` 与 `{ keepInbox: true }`。

## [1.5.4] - 2026-12-29

### Changed

- 设置归一化收成单一入口：`index.js` 的 `readSettings` / `writeSettings` 原本各抄一遍五字段 `typeof ... === 'boolean'` 映射，现统一为 `normalizeSettings(raw)`；`test-settings-normalize.mjs` 的源码切片锚点随之前移到该函数，断言未改。
- 删掉投影中三个零消费字段：`thinking/lib/projection.mjs` 的 `view.turns`（client.js 自己按 segment 重算）、`latestThought`、`thoughtAt`（全仓库无读取），以及只服务 `turns` 的 `byTurn` 累加循环。
- `island/DshIsland.ps1` 的 `Read-IslandSettings` 基线拷贝改用 `PSObject.Copy()`，8 字段表只在初始化 `lastGoodSettings` 时维护一处，避免两处漂移。
- 删掉 `client.js` 两个零引用测试钩子（`globalThis.__DSH_THINKING_VIEW_TEST__` / `__DSH_ISLAND_MERGED_TEST__`）：返回值恒为 `{ apply, inject }` / `{ inject: ['slots'], apply: applyCombined }`，不再拼 `__test`。
- `index.js` 删掉只有一个调用点的 `psLiteral` 工厂，`buildPidScript` 内联单引号转义。
- `index.js` 三个从来没人设置的环境变量（`DSH_ISLAND_STOP_WAIT_MS` / `DSH_ISLAND_MAX_BODY_BYTES` / `DSH_ISLAND_DISCOVERY_TTL_MS`）改为常量；`island/README.md` 明确写成「可调」的 `PROJECTION_TIMEOUT_MS`、`STALE_SWEEP_MS` 保持不变。

## [1.5.3] - 2026-12-29

### Fixed

- 已关闭的任务卡仍被当成进行中的计划渲染：岛侧只读 `deepPtcTask.versions[-1].items`，不看 `closed` 与 `draft`，卡片关闭后（如本会话已完成的 10 项计划）紧凑态长期挂着 0% 进度环，展开面板显示过期的「计划进度 0/10 · 0%」和「下一步」。现对齐宿主 `dsh-deep-ptc-mode/lib/tasks/task-state.mjs` 语义：`closed.seq >= 最新版本 seq` 视为已关闭、不产计划；`draft` 待确认时取 draft 条目且不叠加 progress（条目 id 跨版本复用会串味）；关闭后又开新卡则正常显示。
- 无计划时展开面板的进度文案显示「0/0 ·」，改为「—」。
- 屏幕配置变更后窗口可能留在屏幕外：新增 `SystemEvents.DisplaySettingsChanged` 订阅（用像素矩形与各屏 `Screen.Bounds` 比对），窗口与所有屏无交集时回到默认位置，改分辨率/缩放或拆掉副屏后不必再靠热键找回。

## [1.5.2] - 2026-12-29

### Fixed

- 会话列表浅色对比度：展开态会话行的状态圆点与状态文字（运行中/已暂停/已固定）仍直接用深色主题的亮色值，浅灰底上绿点约 1.9:1；现统一走状态色映射，浅色下取同色相深色版。
- 展开态进度条未跟随主题：`BarFg` 背景色写死 `#0A84FF`，浅色下与紧凑态状态色（`#0069D9`）不一致；现两套主题分别取值。

## [1.5.1] - 2026-12-29

### Fixed

- 浅色主题文字可读性：紧凑态主/次标题、展开态上下文、计划行、旁白行与会话行不再被渲染期写死的深色值覆盖；主题切换后强制重绘一次。
- 深色残留浅色底：切换主题时 `BarBg`／`RingTrack`／`SessionBadge`／`BorderBrush` 未成对复位，浅→深后这三处几乎不可见；现两套主题都按各自取值完整复位。
- 浅色下状态色与动作按钮对比度：空闲/执行/工具等状态色与暂停、打断、聚焦、收起按钮在浅灰底上仅约 1.5:1；新增状态色浅色映射与「深字浅底」按钮配色，托盘图标仍用原始亮色避免深色任务栏看不清。
- 主题刷新时机：主题应用原本排在状态色计算之后，切换那一帧会用旧配色绘制（浅→深时状态色仍是浅色映射值）；现提前到 `Update-Island` 开头，且浅色下切换透明不再把根底色刷回深色。
- 锁屏/解锁未生效：事件原因被捕获进投递到 UI 线程的委托，处理器返回后局部作用域销毁，分支判断恒为空，定时器实际从未停止；改为先落到脚本作用域再读，锁屏停刷新、解锁恢复。
- 会话视图缓存首次必漏：缓存键在调用注册表（会刷新扫描时间）之前计算，扫描后首次调用键即过期；改为先取注册表再算键。

### Changed

- 主题事件驱动：监听 `UserPreferenceChanged` 置脏，仅在系统主题变化时重读注册表，不再每 2 秒轮询注册表。
- 锁屏停止刷新：监听 `SessionSwitch`，锁屏/会话断开时停掉 2 秒刷新、托盘轮询与缓存信号，解锁后自动恢复。
- 会话视图缓存：同一扫描窗口内复用排序结果，省掉每 tick 的两次 `Sort-Object` 与对象重建。
- 展开态 Tab 顺序：暂停 → 打断 → 到 DSH → 收起 → 跟随最新 → 打开 Harness（TabIndex 1–6），面板内 Tab 循环。

### Note

- 全屏判定保留 2 秒轮询作为 F11/网页全屏兜底（这类全屏不改变前台窗口），前台切换事件只做即时响应；同时缓存本进程 PID，减少每 tick 的进程查询。


## [1.5.0] - 2026-12-27

### Added

- 隐藏时停刷新：小窗隐藏（仅后台显示 / 未启用）时暂停状态刷新循环，避免无意义的后台轮询开销。
- 打断走插件自控 API：`打断` 按钮改为调用插件自身的控制接口，确保真正中止当前回复而不是仅切换界面状态。
- 展开态可滚动：展开后的旁白与任务面板支持滚动，长内容不再被截断或撑破窗口。
- 展开/收起 150-200ms 动效：紧凑态与展开态之间加入 150–200ms 缓动过渡，切换更顺滑。
- 多显示器支持：按鼠标所在/主显示器定位小窗，跨屏与混合 DPI 场景下位置与缩放正确。
- 会话切换器：可在小窗内切换当前显示的 DSH 会话，聚焦不同会话的旁白与进度。
- Agent 专属信息：展示当前 Agent 的 token 速率、本轮耗时与上下文占用等指标。
- 浅色主题跟随系统：界面配色随系统浅色/深色主题自动切换。
- 右键菜单与托盘：提供右键上下文菜单与系统托盘入口，快速显隐、暂停/继续、退出。
- 托盘状态图标：托盘圆点随状态变色（空闲/运行/暂停），左键切换显隐，右键菜单可展开、穿透、切主题、复位位置、打开 Harness、退出。
- 窗口拖动与位置记忆：按住岛身可拖动，松手把 posX/posY 写入 settings，重启回到上次位置；换屏或分辨率变化自动夹回可视区，右键可复位为顶部居中。
- 键盘可达性：窗口获得焦点后 Esc 收起展开态，Tab 焦点在按钮上有描边反馈。
- 任务完成脉冲：任务刚完成时状态点绿色脉冲 3 秒，可在设置中关闭（默认开启）。
- 隐藏态低频轮询：后台隐藏且前台钩子不可用时改为 8 秒一次低频检查，前台恢复立即显示。
- 无障碍属性：为交互控件补充 Automation 名称/角色等无障碍属性，提升可访问性。
- CI 分发工程化：新增 GitHub Actions 工作流，自动运行 Node 测试并校验 PowerShell 灵动岛脚本语法与冒烟测试。
- 前台全屏自动隐藏：检测到前台铺满显示器的应用（视频/游戏/演示，排除 DSH、桌面与任务栏）时自动收起小窗，退出全屏 1 秒内自动恢复，不再遮挡内容。
- 诊断信息导出：右键菜单与托盘新增「复制诊断信息」，一键把版本、DPI、窗口位置、显示器、设置与运行状态写入 `%TEMP%\dsh-island-diagnostic.txt` 并复制到剪贴板。

### Fixed

- 主题跟随无效：此前 `Apply-IslandTheme` 只在内容变化的分支里执行，系统切换浅/深色后要等内容变化才刷新；现每次刷新都检查（按 appliedLight 去抖），切换 2 秒内生效。
- 热键定时器空转：控件热键注册成功后仍以 120ms 轮询，空闲每秒 8 次无意义唤醒；现注册成功后立即停止，注册失败时保留轮询作为回退。
- 托盘提示重写：托盘 tooltip 此前每个刷新周期都重写，现仅在文案变化时写入。

## [1.4.0]

### Added

- 生命周期托管的桌面灵动岛：随 DSH 启动/重载/关闭自动拉起、看护重启与退出清理。
- 思考面板 / 输入框 Dock：展示工具调用旁白、每步思考原文与输入框停靠区。
- 共享偏好：主开关、仅后台显示、透明度、思考标签页与时间轴行数等设置由 Web 设置页与桌面小窗共享。
- 鼠标穿透热键：支持点击穿透开关与对应热键，穿透时不阻挡下层窗口操作。
