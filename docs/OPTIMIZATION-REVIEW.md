# 优化审查与落地记录（2026-12-14）

审查与优化范围：`dsh-island-control`（插件 `dsh-island-thinking`）。原则是保持所有可见行为不变；只优化资源消耗、启动/刷新链路与可测试性。

## 2026-12-14 本轮已落地

| 编号 | 项目 | 位置 | 改动 | 原因与证据 |
| --- | --- | --- | --- | --- |
| P1-1 | 已知 PID 不再派生 PowerShell | `index.js` 的 `PID_FILE`（26 行）、`readPidFile`/`writePidFile`/`rememberPids`/`forgetPids`（121–154 行）、`isPidAlive`（156–164 行）、`killPid`（166–175 行）、`pidsAlive`（242–244 行）、`isRunning`（246–270 行） | 已知 PID 用原生 `process.kill(pid, 0)` 检查，EPERM 视为存活；PID 持久化到 `%APPDATA%\DshIsland\island-pids.json`；只有首次发现或每 60 秒 stale sweep 才用 CIM 枚举。watchdog 不再每 3 秒起一个 pwsh 探活。 | 原实现每次探活约 250–360ms，折合约 8–12% 单核，外加约 20 个进程/分钟；`test-hardening` 已覆盖，`pidAliveSelf`/`pidAliveMissing` 均 true。 |
| P1-2 | 快照缓存重算时间态 | `island/DshIslandSessions.ps1` 的 `Update-SnapshotTimeState`（21–32 行）、`island/DshIsland.ps1` 的 `Get-Snapshot` 缓存分支（284–295 行） | 缓存命中时按 `selected.Active` 重算 `idle`/`state`/`color`/`narr`/`hasTask`：`turnWork` 但会话已不活跃时立即回到「空闲」，不再等文件变化。 | 修复长期停留「思考中/已用时间」；`test-snapshot-time-state.mjs` 5 项全 true（含 stale、live、paused、null 安全）。 |
| P2-1 | 会话目录扫描间隔 | `island/DshIslandSessions.ps1` 的 `IslandSessionScanSeconds`（4 行）与 `Get-IslandSessionRegistry`（344–346 行） | 目录扫描从 3 秒放宽到 5 秒；`Get-Snapshot` 每 2 秒仍可刷新界面，但注册表数据最多 5 秒才重扫。 | 当前 22 个文件/12.1MB 一次扫描约 15ms；降低空闲时的重复 IO。 |
| P2-2 | 轻量 JSON 解析 | `island/DshIslandSessions.ps1` 的 `Get-IslandJsonProperty` 等辅助函数与 `Read-IslandSessionRows`（165–244 行）、`Read-IslandSessionSummary`（246–342 行） | 用 `System.Text.Json.JsonDocument` 只读取需要的 `record.rows` 字段，不再 `ReadAllText + ConvertFrom-Json` 整份对象。 | 同一 2,007,458 字节会话文件：整对象 `ConvertFrom-Json` 约 114ms，`JsonDocument.Parse` 约 32ms；`-Smoke` 已验证所有字段解析正常。 |
| P2-3 | 启动不再双重更新 | `island/DshIsland.ps1` 的 `ContentRendered`（1262–1273 行） | 删除 `ContentRendered` 里重复的 `Update-Island`，只保留 `Loaded` 中的首次更新和定时器。 | 首次启动原本连续解析同一份会话 JSON 两次；删除后保持相同首帧，只有一次解析。 |
| P2-4 | 启动不再两层 PowerShell | `index.js` 的 `spawnIslandProcess`（294–324 行）、`startIsland`（326–344 行） | 用 Node 原生 `spawn(PWSH, ['-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ISLAND_SCRIPT])` 直接启动（非 detached，`stdio: 'ignore'`）；子进程由控制服务生命周期负责，退出钩子仍会清理。 | 原实现 Node 起 pwsh，再由它 `Start-Process` 起第二个 pwsh；实测 detached 子进程在本宿主会立即退出，非 detached 直接 spawn 的 4 个生命周期测试（lifecycle/bundled/reentrant/port-conflict）全部通过。 |
| P2-5 | 退出同步清理不再起 pwsh | `index.js` 的 `stopPidsSync`（288–292 行）、`stopIslandSync`（376–381 行） | 退出钩子直接用原生 `killPid(pid, 'SIGTERM')`；没有已知 PID 时才回退到同步 CIM 发现。 | 原实现进程退出时同步 `execFileSync` 再起 pwsh，最长可能拖住 5 秒；现在最快路径不派生进程。 |
| P2-6 | 设置卡共享状态 | `client.js` 的 `islandStateCache`（96 行）、`fetchIslandState`（98–111 行）、`broadcastIslandState`（113–119 行） | 两个宿主插槽继续保留（设置页与插件详情页入口不变），但 `/state` 请求改为模块级 1 秒缓存 + 共享 Promise，保存后广播给另一个已挂载卡片，避免同时打开时重复请求。 | 不合并两个可见插槽，避免破坏插件详情页入口；重复请求与状态不同步问题由共享缓存解决。 |
| P2-7 | 测试补齐与文档 | `test-hardening.mjs`、新增 `test-snapshot-time-state.mjs`、本文件、`docs/evidence-optimization-20261214.md` | `test-hardening` 增加原生 `isPidAlive` 正确/错误 PID 断言；新增快照时间态测试；记录完整命令与结果。 | 保证后续改动不会回退到每 3 秒派生子进程，也不丢掉 stale 场景覆盖。 |

## 2026-12-15 第二轮落地

| 编号 | 项目 | 位置 | 改动 | 原因与证据 |
| --- | --- | --- | --- | --- |
| P0-1 | 完成状态绑定会话 | `island/DshIslandSessions.ps1` 的 `Get-IslandCompletionState`（33–50 行）、`island/DshIsland.ps1` 的 `Update-Island`（955 行起） | 完成状态参数增加 `PreviousSessionId`/`CurrentSessionId`；切换会话时清空上一会话的完成窗口与计数；主脚本保存 `prevTaskSessionId`。 | 避免 A 会话完成后切到 B 会话时短暂弹出「✓ 任务完成」。`test-p0-regressions` 的 `mismatchHidden`/`sameShows` 均 true。 |
| P0-2 | 解析失败不复用旧快照 | `island/DshIsland.ps1` 的 `New-IslandEmptySnapshot`（289–299 行）、`Get-Snapshot`（301 行起） | `Read-IslandSessionRows` 返回 null 或抛异常时，构造空快照（状态「读取中」）返回，不再 `return $script:lastSnap`。 | 避免会话文件损坏或半写入时岛永久停留在旧的「思考中/已用时间」。`test-p0-regressions` 的 `badJsonNull`/`placeholderFallback` 均 true。 |
| P1-3 | 暂停/停止按钮 UIA 容错 | `island/DshIsland.ps1` 的 `Find-DshButtonByNames`（509–537 行）、`Test-DshPaused`（539 行）、`Invoke-DshButton`（547 行）、`Stop-DshGeneration`（569 行） | 先按 `AutomationId`/可见 `Name` 精确匹配，再按包含匹配；暂停识别增加「恢复/resume/Continue」，停止识别增加「停止/Stop」。 | 宿主前端可能改按钮文案或自动化属性，原来只认「暂停」「停止生成」会点不到；仍保留坐标 fallback。 |
| P1-4 | 收敛发布包列表 | `package.json` 的 `files`（13–25 行） | 从整目录 `docs`/`island`/`thinking` 改为只列运行时脚本与 `island/deepseek.svg`、`thinking/thoughts.json`、`thinking/lib/projection.mjs`、两个工具脚本；排除 `docs`、`pending.json`、`summaries.json`。 | `pending.json` 混有历史会话文本，不能随包发布；同时保留包内启动与图标用例。`test-bundled-start` 5 项全 true。 |
| P1-5 | 会话摘要轻量解析 | `island/DshIslandSessions.ps1` 的 `Read-IslandSessionSummaryRows`（278–326 行）、`Read-IslandSessionSummary`（328 行起） | 目录扫描只解析 title/titleSnapshot/sessionListMetadata/thinkingLog 的 turnWork+idle/sessionStats.openStep/deepPtcTask.paused，不再构造完整时间轴、任务明细与今日统计。 | 降低每 5 秒扫描 120 个会话时的反序列化开销；`test-p0-regressions` 的 `summaryFields` 为 true。 |
| P2-8 | workspace 索引改轻量 JSON | `island/DshIslandSessions.ps1` 的 `Read-IslandWorkspaceScope`（367–421 行） | 用 `JsonDocument` 读取 `global.archivedSessionIds`、`defaultWorkspaceId`、`tables.workspaces[...].sessionIds`，不再整对象 `ConvertFrom-Json`。 | workspace.json 可能较大；只读索引字段，行为保持不变。 |
| P2-9 | 固定选中会话 | `island/DshIslandSessions.ps1` 的 `Select-IslandSession`（492 行起）、`Get-IslandSessionView`（513 行起） | 活跃会话的 sticky 时间从 15 秒延长到 `ActiveMaxSeconds`（30 分钟）；展开列表前 6 条强制包含当前选中会话。 | 长时间工具调用时不会切走当前会话；用户选中被新会话挤出前 6 条时仍能看到它。 |
| P2-10 | 退出清理兼容陈旧 PID | `index.js` 的 `stopIslandSync`（383 行起） | 已知 PID 全为死 PID 时清掉 PID 文件并再走一次 CIM 扫描，不再因 `known.length` 非零而直接返回。 | 修复 PID 文件残留导致退出时未清理真实岛进程。 |
| P2-11 | 完成提示状态复位与定时器夹取 | `island/DshIsland.ps1` 的 `Reset-IslandRender`（1153 行起）、主 timer（约 1245 行） | 手动刷新/暂停后清空 prev 与 `completionUntil`；`DSH_ISLAND_INTERVAL_MS` 夹取到 500–10000ms。 | 避免旧完成状态被刷新带回；避免环境变量异常导致空转或过慢刷新。 |
| P2-12 | 设置卡首屏复用状态 | `client.js` 的 `SettingsCard`（162 行） | 初始 `data` 使用 `islandStateCache.value`，两个插槽同时挂载时首屏不闪“读取中”。 | 与既有 1 秒缓存/广播配合，减少重复请求与闪烁。 |

## 2026-12-15 第三轮落地（继续优化）

| 编号 | 项目 | 位置 | 改动 | 原因与证据 |
| --- | --- | --- | --- | --- |
| P1-6 | 会话 JSON 改文件流解析 | `island/DshIslandSessions.ps1` 的 `Read-IslandSessionRows`（193–276 行）、`Read-IslandSessionSummaryRows`（278–326 行） | 两个解析入口都从 `[IO.File]::ReadAllText` + `JsonDocument.Parse(string)` 改为 `[IO.File]::OpenRead` 后直接把 `FileStream` 交给 `JsonDocument.Parse(Stream)`，并在 `finally` 中同时释放 document 与 stream。 | 避免先把约 1–2MB JSON 读成字符串再解析；减少一次大对象分配与复制。样本 2,007,458 字节文件：ReadAllText+Parse 96.5ms vs Stream Parse 64ms，约 -33%。 |
| P1-7 | 任务版本只构造最后一版 | `island/DshIslandSessions.ps1` 的 `ConvertTo-IslandTaskVersions`（130–156 行） | 遍历 `deepPtcTask.val.versions` 时只保留最后一个版本，只为该版本构造 `items`，返回单元素数组。 | UI 只渲染最后一版任务；样本 `VERSIONS=40`、`LAST_ITEMS=7`，原实现每轮解析都构造 40 个版本对象。 |
| P1-8 | 今日统计按需解析 | `island/DshIslandSessions.ps1` 的 `ConvertTo-IslandContextDays`（172–191 行）、`Read-IslandSessionRows`（256–257 行） | `ConvertTo-IslandContextDays` 增加可选 `OnlyKey`；`Read-IslandSessionRows` 传 `(Get-Date).ToString('yyyy-MM-dd')`，只构造今天的 `contextActivity.days` 条目。 | 紧凑/展开态只显示今天统计；避免为历史日期创建无用对象。 |
| P2-13 | 轻量解析回归测试 | 新增 `test-island-json-light.ps1`、`test-island-json-light.mjs` | 构造 40 个任务版本和两个日期，断言只返回最后 1 个版本（v=40、2 个条目）、只保留今天 1 个日期、坏 JSON 返回 null。 | 防止后续改动退回“全量构造版本/日期”或把坏 JSON 当有效快照。 |

## 更早已落地（2026-12-13）

| 项目 | 位置 | 改动 | 原因 |
| --- | --- | --- | --- |
| 时间轴行数计数 | `dsh-thinking-view/lib/client.js` 的 `timelineOf`（约 255–265 行，已随合并归档） | 把每行 `filter` 改为 `shown` 常量计数。 | 原 O(n²) 改为 O(n)。 |
| 设置卡初始默认值 | `dsh-island-control/client.js` 早期位置 | 兜底从 `backgroundOnly: false` 改为 `true`。 | 与服务端 `DEFAULTS` 一致，避免打开设置时短暂显示错误状态。 |
| 配置表单写入接口 | `dsh-thinking-view/lib/client.js` 的 `setPref`、`dsh-island-control/client.js` 的 `setThink`（已归档） | 从 `set(整对象)` 改为 `set(field, value)`。 | 宿主公开签名是逐字段写入，整对象会被拒绝并回滚。 |

## 验证记录

- `node --check index.js`、`node --check client.js`：通过。
- PowerShell Parser：`island/DshIsland.ps1`、`island/DshIslandSessions.ps1` 均为 `ERRORS=0`。
- `DshIsland.ps1 -Smoke`：`EXIT=0`，快照字段（thinkingLog/deepPtcTask/sessionStats/contextPressure/modelSelection/title/contextActivity）全部可解析；`-UiSmoke` 返回 `UI_SMOKE_OK`。
- 重载 `include:island-thinking` 后 `fiberPhase=active`，新进程启动并写入 `island-pids.json`；`GET /state` 返回 `running=true`、`port=47913`。
- 全部 `test-*.mjs`：2026-12-15 当前 15 个测试全部 `EXIT=0`（含 `test-p0-regressions.mjs`、`test-snapshot-time-state.mjs` 与新增 `test-island-json-light.mjs`）；各测试 `all: true`。
- profile 安装副本：`D:/dsh-data/profiles/desktop/node_modules/dsh-island-thinking` 为符号链接，指向 workspace；`index.js`、`client.js`、`island/DshIsland.ps1`、`island/DshIslandSessions.ps1`、`package.json` 的 SHA256 与 workspace 一致。
