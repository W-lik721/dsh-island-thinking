# dsh-island-thinking 优化验证证据（2026-12-14）

## 环境
- 工作区：`D:/Users/13115/Documents/deepseek-harness/default-workspace/dsh-island-control`
- Node：`D:/dsh-data/dsh-runtimes/dsh-primary-runtime/dependencies/node/bin/node.exe`
- PowerShell：`C:/Program Files/PowerShell/7/pwsh.exe`
- profile 安装：`D:/dsh-data/profiles/desktop/node_modules/dsh-island-thinking` 为符号链接，指向工作区。

## 静态检查
```text
PARSER island\DshIsland.ps1 ERRORS=0
PARSER island\DshIslandSessions.ps1 ERRORS=0
node --check index.js EXIT=0
node --check client.js EXIT=0
```

## Smoke
命令：`pwsh -NoProfile -ExecutionPolicy Bypass -File island/DshIsland.ps1 -Smoke`
结果：`EXIT=0`。快照包含 `thinkingLog`、`deepPtcTask`、`sessionStats`、`contextPressure`、`modelSelection`、`title`、`contextActivity`；示例：`state="思考中"`、`task="任务 0/6"`、`contextPct=14`、`sessionList` 5 条、`turnWork=true`。

## 测试（12/12 全部通过）
| 测试 | 关键结果 |
| --- | --- |
| test-bundled-start | defaultScriptIsBundled/bundledProcessStarted/bundledSvg/packageListsSvg/cleanupStops 全 true |
| test-exit-cleanup | childReportedRunning=true, exitCleanupStopped=true |
| test-hardening | pidAliveSelf=true, pidAliveMissing=true, cacheDedup=true (1->1), cacheExpires=true (1->2), invalidJson400/emptyBody200/originBlocked403/originAllowed200/projection 全 true |
| test-island-lifecycle | initialStarted/watchdogRestarted/stopDisabled/stopNoRestart/startReenabled/cleanupStops/portClosed 全 true |
| test-island-reentrant | firstApplyStarted/secondApplyStarted/portStillServed/cleanupStops/portClosed 全 true |
| test-merged-smoke | 13 项 pass |
| test-port-conflict | blockedPortRejected/noIslandWhileBlocked/recoversAfterPortRelease/cleanupStops/portClosed 全 true |
| test-resource-defaults | 16 项全 true |
| test-session-scope | onlyCurrentWorkspace/archivedExcluded/liveTitle/snapshotFallback/viewAtMostSix 全 true |
| test-settings-render | 11 项 checks 全 true（含 transparent switch、slot disposers） |
| test-snapshot-time-state | staleBecomesIdle/staleTaskHidden/liveStaysThinking/pausedKeepsTask/nullSafe 全 true |
| test-thinking-config | 11 项 checks 全 true |

## 插件重载与实机状态
将 `include:island-thinking` 关闭再开启后，`plugin_manager` 返回 `fiberPhase: active`；新进程 PID 23324 于 22:24:13 启动，`%APPDATA%\DshIsland\island-pids.json` 同一时刻写入 `[23324]`，证明新的原生 PID 记录路径已生效。
`GET http://127.0.0.1:47913/state` 返回：`settings.enabled=true`, `backgroundOnly=true`, `transparent=false`, `running=true`, `port=47913`, `watchdogMs=3000`。
补最后一次重载：同一开关切换后新进程 PID 14168 于 22:31:31 启动，`island-pids.json` 写入 `[14168]`，`/state` 仍为 `running=true`；说明持久化 PID 的一次性 CIM 校验没有阻断正式实例启动。
`DshIsland.ps1 -UiSmoke` 返回 `UI_SMOKE_OK`，`EXIT=0`。

## 同步校验
workspace 与 profile 符号链接目标一致；以下文件 SHA256 两侧一致：`index.js`、`client.js`、`island/DshIsland.ps1`、`island/DshIslandSessions.ps1`、`package.json`。

## 未改说明
- 设置卡的两个宿主插槽仍保留（设置页与插件详情页是两个现有入口）；重复 `/state` 请求由 `client.js` 的模块级 1 秒缓存与广播合并解决，未做插槽合并以免改变现有入口。
- 启动方式最终采用“非 detached 直接 spawn”；实验证明 `detached: true` 下 pwsh 子进程在本宿主会立即退出（退出码 0），因此不能使用 detached；非 detached 的 4 个生命周期测试全部通过。