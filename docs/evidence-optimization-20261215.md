# 优化落地证据（2026-12-15）

对象：`D:/Users/13115/Documents/deepseek-harness/default-workspace/dsh-island-control`（插件 `dsh-island-thinking` v1.4.0）。

## 基线

- 改动前文件行数：`index.js` 632、`client.js` 831、`island/DshIsland.ps1` 1310、`island/DshIslandSessions.ps1` 459。
- 改动前 `test-*.mjs` 13 个；本次新增 `test-p0-regressions.mjs` 后为 14 个。
- 审查结论见 `docs/OPTIMIZATION-REVIEW.md` 的 2026-12-15 第二轮表格。

## 本轮改动

### P0-1 完成状态绑定会话
- `island/DshIslandSessions.ps1:33-50` `Get-IslandCompletionState` 增加 `PreviousSessionId` / `CurrentSessionId`，会话切换时清空上一会话的完成窗口。
- `island/DshIsland.ps1:50-54` 新增 `$script:prevTaskSessionId`；`Update-Island` 调用时传入会话 ID，成功后写回。
- 回归测试：`test-p0-regressions.mjs` 的 `mismatchHidden` / `sameShows`。

### P0-2 解析失败不复用旧快照
- `island/DshIsland.ps1:289-299` 新增 `New-IslandEmptySnapshot`；`Get-Snapshot` 在 `Read-IslandSessionRows` 返回 null 时返回空状态「读取中」。
- 回归测试：`test-p0-regressions.mjs` 的 `badJsonNull` / `placeholderFallback`。

### P1-3 UIA 按钮匹配稳健化
- `island/DshIsland.ps1:509-537` 新增 `Find-DshButtonByNames`（AutomationId/Name 精确 + 包含匹配）。
- `Test-DshPaused` 支持「继续/恢复/resume/Resume/Continue」；`Invoke-DshButton` 和 `Stop-DshGeneration` 增加常见英文/中文别名；坐标 fallback 保留。

### P1-4 发布包收敛
- `package.json:13-25` 只发布运行脚本、`island/deepseek.svg`、`thinking/thoughts.json`、`thinking/lib/projection.mjs` 和两个工具脚本；排除 `docs`、`thinking/tools/pending.json`、`summaries.json`。
- 实际 `pnpm pack` 检查：14 个条目，无 `docs/*`、无 `thinking/tools/pending.json`；`thinking/thoughts.json` 在包内；`test-bundled-start.mjs` 5 项全 true。

### P1-5 会话摘要轻量解析
- `island/DshIslandSessions.ps1:268-316` 新增 `Read-IslandSessionSummaryRows`，只解析摘要字段；`Read-IslandSessionSummary` 改用它。
- `test-p0-regressions.mjs` 的 `summaryFields` 验证 title/titleSnapshot/turnWork/paused/openStep 均可读。

### P2 杂项
- `Read-IslandWorkspaceScope`（`DshIslandSessions.ps1:367-421`）改 `JsonDocument`。
- `Select-IslandSession` 活跃 sticky 延长到 `ActiveMaxSeconds`；`Get-IslandSessionView` 强制包含当前选中项。
- `index.js:383` `stopIslandSync` 兼容陈旧 PID。
- `DshIsland.ps1:1153` `Reset-IslandRender` 清空完成状态；主 timer 夹取 500–10000ms。
- `client.js:162` SettingsCard 首屏复用状态缓存。

## 第三轮（同日继续优化）

- `island/DshIslandSessions.ps1:193-276` `Read-IslandSessionRows` 与 `:278-326` `Read-IslandSessionSummaryRows`：改为 `[IO.File]::OpenRead` + `JsonDocument.Parse(Stream)`，finally 同时释放 document 与 stream，避免把整份会话 JSON 先读成字符串。
- `island/DshIslandSessions.ps1:130-156` `ConvertTo-IslandTaskVersions`：只保留最后一个任务版本，样本 40 个版本只构造最后 1 个版本的 7 个条目。
- `island/DshIslandSessions.ps1:172-191` `ConvertTo-IslandContextDays` 增加 `OnlyKey`；`Read-IslandSessionRows:256-257` 只传今天的日期，只构造今天 1 个统计日。
- 新增 `test-island-json-light.ps1` / `test-island-json-light.mjs`：断言 onlyLatestVersion/onlyToday/badJsonNull 全 true。
- 当前样本 1,073,038 字节，`Read-IslandSessionRows` 连续 5 次约 94.9/14.5/13.8/26.7/16.9ms（首次含 JIT/磁盘），VERSIONS=1、TODAY_DAY_COUNT=1。

## 验证命令与结果

- PowerShell Parser：`island/DshIsland.ps1`、`island/DshIslandSessions.ps1` 均 `PARSER_OK`。
- `node --check`：`index.js`、`client.js`、`test-settings-render.mjs`、`test-p0-regressions.mjs`、`test-island-json-light.mjs` 均 `NODE_OK`。
- `DshIsland.ps1 -Smoke`：`SMOKE_EXIT=0`；字段解析正常（示例 state=执行代码中, contextPct=35, sessionList=6）。
- `DshIsland.ps1 -UiSmoke`：`UI_EXIT=0`，输出 `UI_SMOKE_OK`。
- 全部 `test-*.mjs`：`TOTAL=15 BAD=`（15 个全部 EXIT=0，含新增 `test-island-json-light.mjs`）。
- 发布包：`pnpm pack` 输出 14 个条目，`island/deepseek.svg` 与 `thinking/thoughts.json` 存在，`thinking/tools/pending.json` 与 `docs` 不存在。
- profile 同步：`D:/dsh-data/profiles/desktop/node_modules/dsh-island-thinking` 为 workspace 符号链接（`SymbolicLink`，指向 `..\..\..\..\Users\13115\Documents\deepseek-harness\default-workspace\dsh-island-control`）。
- 插件重载（前一轮）：`include:island-thinking` 先 `enabled:false` 再 `enabled:true`，两次均 `application=applied`；随后 `GET /state` 返回 `running=True enabled=True transparent=False port=47913 watchdogMs=3000`。
- 第三轮重载：`include:island-thinking` 关闭再开启均 `application=applied`；新岛进程 PID 4624 于 14:52:24 启动，`island-pids.json=[4624]`，`GET /state` 仍为 `running=true`，`script` 指向工作区新脚本。
