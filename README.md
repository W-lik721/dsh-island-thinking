# dsh-island-thinking

Windows 桌面置顶灵动岛插件，用于把 DeepSeek Harness（DSH）会话的实时思考旁白、任务进度和今日统计显示在桌面小窗中。

> 平台：Windows 10/11 · DSH 桌面版 · Node.js >= 24 · PowerShell 7+

## 功能

- 桌面置顶胶囊窗口：紧凑态显示当前动作、状态点和任务百分比；悬停展开完整旁白、进度条、任务文本与操作按钮；按住岛身可拖动改位置并记忆，重启回到原处。
- 思考面板与思考 Dock：展示工具调用旁白和每步思考原文；`thinking/thoughts.json` 可补充中文一句话摘要。
- 任务进度：读取 DSH 任务卡投影，按 goal / acceptance 项计算完成比例。
- 今日统计：显示当天会话数、工具调用数和活跃时长。
- 等待态与岛内回答：会话里出现待回答提问、待确认动作卡或待处理收件箱时，胶囊转琥珀色显示「等你回答 / 等你确认 / 有待处理」，展开态直接列出 Deep PTC 等待卡的选项和按钮——单选卡点一下即提交，多选卡勾完点「提交回答」，确认类卡片直接确认/拒绝，不用切回 DSH。需要填文字的卡会提示回 DSH 回答。
- 交互：暂停/继续、打断当前生成、跳转回 DSH 窗口；Esc 收起展开态，Tab 焦点在按钮上有描边反馈。
- 托盘常驻：托盘圆点随状态变色（空闲绿 / 运行紫 / 暂停黄），左键显示/隐藏，右键菜单含显隐、展开/收起、鼠标穿透、主题、复位位置、复制诊断信息、打开 Harness、退出。
- 前台全屏自动隐藏：检测到前台全屏应用（视频/游戏/演示）时自动收起小窗，退出全屏自动恢复，不遮挡内容。
- 完成提示：任务刚完成时状态点绿色脉冲 3 秒，可在设置中关闭。
- 隐藏态省电：仅在后台显示且处于隐藏状态时暂停刷新；前台钩子不可用时改为 8 秒一次低频检查，回到前台立即显示。
- 毛玻璃背景：`backdrop: "acrylic"` 走 DWM 亚克力（非分层窗口 + `DwmExtendFrameIntoClientArea` + 系统背景类型，深浅主题跟随），默认纯色 `solid`；切换会重启岛进程。
- DSH 设置页：在「设置 → 灵动岛」中控制启用、仅后台显示、透明度、毛玻璃背景、鼠标穿透、任务完成脉冲、尺寸（80%–100%）、鼠标穿透快捷键、思考标签页与时间轴行数。

## 目录结构

```text
dsh-island-control/
├─ index.js                     # DSH 插件服务端：lifecycle、watchdog、HTTP state API
├─ client.js                    # DSH Web 客户端：灵动岛设置页与思考面板
├─ cordis.patch.yml             # DSH bundle 注册
├─ island/
│  ├─ DshIsland.ps1             # WPF 桌面小窗
│  ├─ DshIslandSessions.ps1     # 会话投影读取与轻量解析
│  ├─ defaults.json             # 岛侧默认设置（与插件侧共用）
│  ├─ start.vbs / stop.cmd      # 启动与停止
│  └─ deepseek.svg
├─ thinking/
│  ├─ lib/projection.mjs        # 思考事件折叠
│  ├─ thoughts.json             # 空占位；运行时由本地工具写入
│  └─ tools/                    # collect_pending / merge_thoughts
├─ locale/                      # 中英文文案
└─ docs/                        # 设计与优化记录（Markdown）
```

## 环境要求

- Windows 10 或 Windows 11
- DeepSeek Harness 桌面版，`dsh >= 0.2.2-rc.1`
- Node.js 24 或更高版本
- PowerShell 7（默认路径 `C:\Program Files\PowerShell\7\pwsh.exe`）

## 安装

本目录是一个 DSH bundle，`package.json` 中的 `dsh.bundle.patch` 指向 `cordis.patch.yml`。

1. 将本仓库克隆或复制到本地目录。
2. 按当前 DSH 版本的插件安装方式把该目录加入 `desktop` profile（例如使用 DSH 的插件添加命令指向本目录）。
3. 重启或重载 DSH，确认插件 `island-thinking` 已启用。
4. 打开 DSH Web 的「设置 → 灵动岛」调整显示选项。

## 本地开发与测试

```powershell
node --check index.js
node --check client.js
node test-settings-render.mjs
node test-island-tray-drag.mjs
pwsh -NoProfile -File island/DshIsland.ps1 -Smoke
```

运行全部测试：

```powershell
Get-ChildItem test-*.mjs | ForEach-Object { node $_.Name; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE } }
```

## 运行时数据

插件运行时会把设置和进程信息写到 `%APPDATA%\DshIsland\`。
仓库中的 `thinking/thoughts.json` 是空占位文件；本地真实摘要由 `thinking/tools/` 下的工具生成，不应提交到公开仓库。

## 许可证

[MIT](LICENSE)
