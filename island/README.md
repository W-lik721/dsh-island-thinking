# DSH 灵动岛 (DshIsland)

桌面顶部居中的胶囊，实时显示本会话的旁白、任务进度、今日用量与最近动态。外观参考插件市场 dsh-island 0.6.4（Windows 版）以及 Apple Live Activities 的紧凑/展开规则，但完全不依赖那个插件：它只是本机一个独立 WPF 小程序，只读 projcache。

## 启动 / 退出（v24 插件托管）
- 默认由 `dsh-island-thinking` 插件托管：DSH 启动读取 `%APPDATA%\DshIsland\settings.json`，`enabled=true` 时自动启动本目录的 `DshIsland.ps1`；DSH 退出或插件卸载时停止；watchdog 默认每 3 秒检查，异常退出后自动拉起。
- 启动前会先清理命令行中指向其它旧 `DshIsland.ps1` 的进程，再启动本目录实例；本目录实例由插件按精确路径识别，不会误杀其它同名脚本。
- 仍可双击 `start.vbs` 手动启动（无黑窗；已在运行时重复启动会自动退出，单实例 Mutex `DshIslandSingleton`）；双击 `stop.cmd` 可手动停止。设置页总开关仍可启停。
- 包内自带 `island/deepseek.svg`；默认缓存目录为 `$DSH_HOME/storages/session_projcache/sessions`，可用 `DSH_ISLAND_CACHE` 覆盖。

## 稳定性与性能（v1.3.4）
- 会话列表只显示 `workspace.json` 当前默认工作区登记且未归档的会话；标题优先 `record.rows.title.val`，缺失回退 `titleSnapshot`/会话 ID，仍最多 6 条。
- 多会话活跃判定：`turnWork` 为真即活跃，不再因 30 秒无文件更新误判空闲；`openStep>0` 仍按 30 秒窗口。
- 运行状态探测带 1.2 秒缓存与并发去重，watchdog 防重叠，单次 tick 不再多次派生 PowerShell。
- 思考投影注册有 1.5 秒超时（`DSH_ISLAND_PROJECTION_TIMEOUT_MS` 可调），服务缺失只告警不阻塞；卸载时释放设置卡与插槽订阅。
- 旧外部 `DshIsland.ps1` 每 60 秒清理一次（`DSH_ISLAND_STALE_SWEEP_MS`）；`/settings` 非法 JSON 返回 400，浏览器来源的写请求必须带 `X-Dsh-Island-Client: 1`，防止任意网页跨站修改设置。

## 外观（v15）
- **紧凑行**：左侧 28px 品牌鲸鱼 + 任务环/状态点，中间主文本（空闲=HH:mm；忙碌=当前旁白），副文本（空闲=日期；忙碌=任务 · 已用 m:ss），右侧百分比或用时。
- **空闲态**不再使用「孤立灰点 + ✓ + 空闲」，改为鲸鱼 + 实时时钟 + 日期；任务结束后自动回到时钟，不出现「待机 / 正在处理」。只有无任务时才显示一个恒亮的状态点，避免动画占用 CPU。
- **展开（344 DIP 宽）**：状态头（状态 + 任务 n/m）→ 会话标题 → 下一步 → 计划进度条 → 单行计划清单（完成 ✓ / 当前 ● / 未开始 ○，过长省略）→ 最近动态 → 上下文占用 / 本轮步数 / 模型 → 暂停 / 打断 / 到 DSH。内容层级比 v7 更完整，单条计划不再整段铺开。
- **空闲展开**：大号居中 HH:mm + 日期 + 今日四项指标（轮次 / 工具调用 / 今日 Token / 工作时长）+ 打开 Harness；不再显示「最近任务」，并修正时钟居中（左右内边距对称）。
- **状态配色**：待机青 `#64D2FF`；思考紫 `#BF5AF2`；执行代码靛 `#5E5CE6`；执行工具蓝 `#0A84FF`；暂停黄 `#FFD60A`。鲸鱼白色，暂停时灰白。
- 悬停约 0.7 秒展开，移出收起，单击紧凑行固定；固定后展开头部右侧出现「收起」按钮，点击即可取消固定并收起。展开/收起围绕屏幕水平中心对称增长。
- **位置**：默认停在屏幕顶部水平中央（工作区顶边 +10 DIP）；按住岛身可拖动，松手把 `posX/posY`（DIP）写入 `%APPDATA%\DshIsland\settings.json`，重启回到上次位置；换屏或 DPI 变化自动夹回可视区，右键菜单或托盘「复位位置」恢复顶部居中。缩放默认 1.0，整体比旧版 1.15 略小。
- 背景 `#FF0B0B0F` 不透明，1px 半透明描边，圆角 20；固定顶部中央、缩放默认 1.0（市场设置里的 scale 会被压到不超过 1.0）；优先读取包内 `island/dsh-island.settings.json`，不存在时尝试 `D:/dsh-data/dsh-island/settings.json`，均缺失则用默认值，不依赖插件市场目录。

## 全屏隐藏与诊断（v1.5.0）
- 前台全屏应用（铺满显示器且非 DSH/桌面/任务栏）时自动把窗口移到屏幕外并暂停 2 秒刷新循环，改用 1 秒一次的前台探测；退出全屏后恢复位置与刷新。用户手动隐藏（托盘/菜单）或展开钉住时不触发。
- 右键菜单与托盘新增「复制诊断信息」：输出插件版本、PowerShell 版本、DPI、窗口坐标与尺寸、显示器列表、当前设置 JSON、主题/热键/隐藏状态、tick 与刷新间隔、当前会话与缓存目录，写 `%TEMP%\dsh-island-diagnostic.txt` 并尝试复制到剪贴板。

## 托盘、拖动与完成提示（v1.5.0）
- **托盘**：`System.Windows.Forms.NotifyIcon` + 16×16 状态圆点 HICON，颜色随状态（空闲绿 / 运行紫 / 暂停黄）；左键显示/隐藏，右键菜单含显隐、展开/收起、鼠标穿透、切换主题、复位位置、打开 Harness、退出。图标只在颜色变化时重建，旧 HICON 与 Icon 均释放，不随时间累积。
- **拖动**：紧凑行与展开头部都可拖动，4px 阈值后才进入拖动，避免把单击误判为拖动；松手调 `Save-IslandPosition` 原子写 settings（保留其它未知键）。
- **键盘**：窗口获得焦点后 `Esc` 收起展开态；Tab 焦点在按钮上有 `#7FB8FF` 描边。
- **完成脉冲**：任务刚完成时状态点透明度 0.25↔1 脉冲 3 秒，设置项 `completionPulse` 默认开，可在设置页关闭。
- **隐藏态省电**：`backgroundOnly` 隐藏时无条件停主刷新定时器；前台钩子不可用时启动 8 秒 `hiddenPollTimer`，回到前台立即停止并恢复主定时器。

## 设置面板与五个开关（v15）
- DSH 设置页的插件详情里新增「灵动岛 · 思考」设置卡（bundle `dsh-island-thinking`，设置卡注册在 `plugins.bundle.config` 插槽，key 为 `dsh-island-thinking`）。
- 五个开关：**启用灵动岛**（关闭后立即结束灵动岛进程并记住；开启后重新拉起）、**仅在 DSH 处于后台时显示**（开启时 DSH 窗口可见且未被遮挡即视为前台，自动把窗口移到屏幕外；最小化、被其他窗口覆盖或切到其他应用时再恢复；关闭时始终可见）、**透明模式**（开启时背景半透明；切换后临时显示 5 秒）、**鼠标穿透**（开启后窗口加 `WS_EX_TRANSPARENT`，点击落到下层窗口；按 `Ctrl+Alt+I` 可切回交互，再按一次恢复；冲突时依次回退 `Ctrl+Alt+Shift+I`、`Ctrl+Alt+Shift+U`）、**任务完成时脉冲提示**（默认开）。新安装默认：启用=开，仅在后台显示=开，透明模式=开，鼠标穿透=关，完成脉冲=开。
- 设置持久化在 `%APPDATA%\DshIsland\settings.json`：`{"enabled":true,"backgroundOnly":true,"transparent":true,"clickThrough":false,"completionPulse":true}`，拖动后另有 `posX/posY`；插件控制服务 `http://127.0.0.1:47913` 只监听回环，提供 `/state`、`/settings`、`/start`、`/stop`。
- 穿透热键优先由 `RegisterHotKey` 注册、`HwndSource` 的 `WM_HOTKEY` 处理；优先 `Ctrl+Alt+I`，若返回 1409 则回退 `Ctrl+Alt+Shift+I`，仍冲突再回退 `Ctrl+Alt+Shift+U`；三组都注册失败时每 120ms 轮询最后一组（`GetAsyncKeyState`，同时看按住位与“自上次以来按下过”位），并在调试日志记录实际组合；窗口关闭时注销，全部注册失败不影响启动。
- 2026-12-13 实测：`backgroundOnly=true` 时 DSH 前台灵动岛窗口矩形 `top=-32768`（移出屏幕）；切到「设置」窗口 2.2s 后恢复为 `top=18`；切回 DSH 后再次 `top=-32768`。总开关关闭后实际岛进程计数 0，开启后恢复为 1。
## 暂停 / 继续
点 `⏸ 暂停` 时，脚本用 UI Automation 在 DSH 窗口里查找任务条上的同名按钮并 Invoke（后台调用，不靠猜坐标）。暂停后按钮变为 `▶ 继续`，再点会查找「继续 / 恢复」并 Invoke。

实测（2026-12-13）：点灵动岛的暂停后，任务卡立即进入 hold（宿主提示 paused by the user），在面板点继续后恢复；projcache 里 `deepPtcTask.resumed` 记录了 `via=panel` 的序号，随后 `paused=False`。

## 多会话同时运行（v22，A 方案）
- 灵动岛仍然是**单窗口**，但会扫描 `session_projcache/sessions` 下最近的 `session-*.json`，维护会话注册表：标题、活跃/暂停状态、最后提示时间与文件 mtime；每 5 秒刷新一次注册表目录，当前文件仍由 FileSystemWatcher 快速刷新。
- 注册表按 `workspace.json` 的 `global.defaultWorkspaceId` 取当前默认工作区，只保留其 `sessionIds` 且不在 `global.archivedSessionIds` 的会话；工作区索引从未成功读取时回退为全量列表，读取失败时保留上一次有效范围。
- 选择策略：**固定会话优先**；否则当前会话仍活跃且 15 秒内有更新就保持；当前会话空闲后切到 `lastPromptAt` 最新的活跃会话；没有活跃会话时选最新空闲会话。这样多个会话同时写投影时不会来回跳。
- 紧凑态右侧在多于一个会话时显示 **+N 活跃会话** 徽标；悬停展开后多出一块会话列表，每行带状态点、标题、任务进度和年龄，点击某行即固定该会话；列表底部「跟随最新」恢复自动模式。
- 固定/自动模式持久化在 `%APPDATA%/DshIsland/sessions.json`：`{"v":1,"mode":"auto|pinned","pinnedId":"..."}`；固定会话文件消失时自动回退自动模式。
- 真实缓存下已验证：当前工作区 4 个未归档会话，标题正确显示「优化思考可视化插件与灵动岛」「C盘清理与整理」「学习通高数任务自动完成」「整理工作区」；`test-session-scope.mjs` 覆盖过滤、归档排除与标题回退。

## 按钮点击与收起（v13）
- 旧版在三个按钮上挂了 `PreviewMouseLeftButtonDown` 并设置 `Handled=true`，真实鼠标按下会被吞掉，`Button.Click` 不触发；已全部移除。
- 暂停/继续、打断、到 DSH 执行后统一调用 `Collapse-Island`：清除 pinned、停止 hover 计时器、收起展开面板并重新居中，避免点完按钮后展开态收不回去。
- 注意：UI Automation 的 `InvokePattern.Invoke()` 会直接触发 Click，绕过真实鼠标路径，因此不能单独作为按钮可用性的证据；必须用 `test-real-clicks.ps1` 的真实鼠标坐标点击复测。

## 打开 Harness 聚焦（v14）
- 待机「↗ 打开 Harness」原实现只调用 `SetForegroundWindow`：DSH 最小化时不会恢复，窗口被遮挡时也可能因前台锁定失败。
- 现已与活跃「↗ 到 DSH」统一走 `Activate-DshWindow`：查找窗口 → `IsIconic` 时 `ShowWindow(SW_RESTORE)`、否则 `SW_SHOW` → Alt 键解锁前台 → `SetForegroundWindow` → `BringWindowToTop` / `SetWindowPos` → 仍失败则按窗口进程 ID 用 `WScript.Shell.AppActivate` 兜底。
- 新增 `test-idle-focus.ps1`：用真实鼠标点击待机「打开 Harness」，分别验证普通可见与最小化场景；2026-12-13 实测 `focusReached=true`、`foregroundIsFake=true`、`collapsed=true`，最小化 `iconicBefore=true → iconicAfter=false`。

## 打断
点 `■ 打断` 先查找「停止生成」按钮并 Invoke；找不到时回退到旧方案：激活 DSH 后点击右下角蓝圆里的白色方块。
- 坐标回退 = 窗口中心X + 447×缩放、窗口底部 − 76×缩放（缩放取 GetDpiForWindow/96，本机 168DPI=1.75，落点约 2062,1355）；越界时用 0.846/0.908 比例。
- 合成 Esc 在本 build 里停不了生成（实测三种方式都失败），所以只走真实点击。

## 数据来源
只读 `D:\dsh-data\storages\session_projcache\sessions` 下最近修改的会话投影：
- `thinkingLog`：旁白、idle、turnWork、turnStartedAt、lines。
- `deepPtcTask`：任务版本、计划 items、progress、paused、已完成 tasks。
- `sessionStats` / `contextPressure` / `modelSelection` / `titleSnapshot` / `contextActivity`：步数、上下文占用、模型、标题、今日统计。
不连宿主 RPC，不写任何会话数据。

## 性能（v12）
- 主刷新间隔 2000ms 兜底；`FileSystemWatcher` 监听会话投影文件，事件到达后直接 `Dispatcher.BeginInvoke(Update-Island)`，同刻旁白延迟实测约 78–85ms。待机时停止监听，避免空转。
- 快照按文件 mtime 缓存；会话注册表每 5 秒扫描一次目录，`Select-IslandSession`/`Find-NewestCache` 每 tick 使用注册表缓存；暂停探测每 8 个 tick 做一次 UI Automation，待机时完全跳过；市场设置每 8 个 tick 读一次。
- UI 更新按内容签名分层：内容不变时只更新时钟/日期文本；计划清单与最近动态只在 `listSig` 变化时重建；画刷统一缓存，不再每次创建 `BrushConverter`。
- 去掉每个 tick 的强制重新居中，只在窗口尺寸变化和状态切换后居中；窗口关闭时停止 timer 与文件监听。
- 实测（16 逻辑核，6s 预热 + 10s 采样）：空闲 0.205% 全核（单核 3.281%），约 226MB、917 handles；忙碌 0.312% 全核（单核 5.0%），约 230MB、922 handles。旧版本原脚本（3s 预热 + 8s 采样）约空闲 0.84%、忙碌 2.03%；WPF 无 timer 基础约 5.47% 单核。
- 调试开关：`DSH_ISLAND_INTERVAL_MS` 可覆盖刷新间隔，`DSH_ISLAND_NO_TIMER=1` 可关闭 timer，`DSH_ISLAND_NO_WATCH=1` 可关闭文件监听。

## 居中实现要点
- 启动时调用 `SetProcessDpiAwarenessContext(PER_MONITOR_AWARE_V2)`，避免 175% 缩放下的坐标换算误差。
- 窗口宽度用 `GetWindowRect` + `GetDpiForWindow` 实算成 DIP；不用 `Window.ActualWidth`（会被 `LayoutTransform Scale=1.15` 放大，导致整体偏左约 96px）。
- 展开/收起后通过 `Dispatcher.BeginInvoke(Render, Center-Horizontal)` 等布局完成再居中，保证展开前后中心 X 恒定。

## 自检
`pwsh -STA -NoProfile -File DshIsland.ps1 -Smoke` 只打印一份快照 JSON（state/narr/total/items/context/step/model/today/recentTasks/recentLines），不弹窗，用来确认读数正常。
`pwsh -STA -NoProfile -File DshIsland.ps1 -UiSmoke` 只加载 XAML 并生成一条测试会话行，打印 `UI_SMOKE_OK` 后退出，用来确认展开态会话列表不会因动态控件出错。

## 交互回归测试
- `test-interactions.ps1`：启动标题为 `DeepSeek Harness - Island Test` 的假 DSH 窗口（暂停/继续、停止生成）和一个独立灵动岛实例（独立 mutex、状态目录与窗口标题），用 UI Automation 依次触发 `⏸ 暂停` → `▶ 继续` → `■ 打断`，核对日志中的 `pause-click` / `resume-click` / `stop-click`；2026-12-13 实测三项均 true、`islandAlive=true`。
- `test-real-clicks.ps1`：2026-12-13 新增的真实鼠标回归。用系统鼠标坐标点击四个操作按钮（暂停/继续、打断、到 DSH），并检查每次点击后窗口是否收起、悬停展开后移出是否收起；最新实测四项 `logSeen=true`、`collapsed=true`，`hoverCollapse=true`。
- 两个脚本都使用独立测试实例，不会碰当前真实 DSH 会话；测试结束正式实例保持单实例，Smoke EXIT=0。

## 三态预览与验收（v15）
- 预览截图：`preview-idle-compact.png` / `preview-idle-expanded.png`、`preview-busy-compact.png` / `preview-busy-expanded.png`、`preview-paused-compact.png` / `preview-paused-expanded.png`；实际窗口截图 `actual-busy-compact.png` / `actual-busy-expanded.png`。
- 预览使用脚本内置的只读缓存覆盖（`DSH_ISLAND_CACHE` 指向临时目录），只影响预览进程，不改真实会话。
- UIA 断言（三态展开）：空闲显示 `空闲` / `DeepSeek Island` / 18:48 / `12月13日 星期日` / `今日概览` / `19` / `913` / `73.5M` / `3h51m` / `↗ 打开 Harness`，且无「最近任务」；忙碌显示状态头、`任务 3/6`、标题、下一步、计划进度、6 条计划、最近动态、上下文 13%、38 步、模型与暂停/打断/到 DSH；暂停显示 `已暂停`、`▶ 继续` / `■ 打断` / `↗ 到 DSH`。
- 宽度与居中（物理像素）：空闲紧凑 289 / 展开 737；忙碌紧凑 539 / 展开 737；暂停紧凑 377 / 展开 737；展开前后中心 X 偏差全部 0px，待机时钟中心偏差 0px。

## 已知限制
- 还没有做竖排停靠（左右边缘竖条）形态。
- 进度环是任务完成度，不是模型上下文占用；上下文百分比以文字显示。
- 依赖 DSH 任务条按钮文本为「暂停 / 继续 / 停止生成」；宿主改文案时需要同步。
- 紧凑宽度随旁白长度变化，中心位置保持不动。
- 状态点为恒亮，不做呼吸动画，以优先保证空闲 CPU。

## 开机自启（可选）
把 `start.vbs` 的快捷方式放进 `shell:startup`。
