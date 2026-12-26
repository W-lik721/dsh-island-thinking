# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- 隐藏时停刷新：小窗隐藏（仅后台显示 / 未启用）时暂停状态刷新循环，避免无意义的后台轮询开销。
- 打断走插件自控 API：`打断` 按钮改为调用插件自身的控制接口，确保真正中止当前回复而不是仅切换界面状态。
- 展开态可滚动：展开后的旁白与任务面板支持滚动，长内容不再被截断或撑破窗口。
- 原生 Acrylic 毛玻璃背板：背板使用 Windows 原生 Acrylic 材质，透明模式下获得系统级虚化效果。
- 展开/收起 150-200ms 动效：紧凑态与展开态之间加入 150–200ms 缓动过渡，切换更顺滑。
- 多显示器支持：按鼠标所在/主显示器定位小窗，跨屏与混合 DPI 场景下位置与缩放正确。
- 会话切换器：可在小窗内切换当前显示的 DSH 会话，聚焦不同会话的旁白与进度。
- Agent 专属信息：展示当前 Agent 的 token 速率、本轮耗时与上下文占用等指标。
- 浅色主题跟随系统：界面配色随系统浅色/深色主题自动切换。
- 右键菜单与托盘：提供右键上下文菜单与系统托盘入口，快速显隐、暂停/继续、退出。
- 无障碍属性：为交互控件补充 Automation 名称/角色等无障碍属性，提升可访问性。
- CI 分发工程化：新增 GitHub Actions 工作流，自动运行 Node 测试并校验 PowerShell 灵动岛脚本语法与冒烟测试。

## [1.4.0]

### Added

- 生命周期托管的桌面灵动岛：随 DSH 启动/重载/关闭自动拉起、看护重启与退出清理。
- 思考面板 / 输入框 Dock：展示工具调用旁白、每步思考原文与输入框停靠区。
- 共享偏好：主开关、仅后台显示、透明度、思考标签页与时间轴行数等设置由 Web 设置页与桌面小窗共享。
- 鼠标穿透热键：支持点击穿透开关与对应热键，穿透时不阻挡下层窗口操作。
