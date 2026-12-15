# 透明模式切换实测记录（2026-12-14）

## 结论
- 透明模式在设置页开关可写入 `%APPDATA%\DshIsland\settings.json`，并由岛进程即时应用。
- 透明态背景改为 `#B32A2A33`，不透明态为 `#FF0B0B0F`；在深色 DSH 顶栏上实测中心像素由 `11,11,15` 变为 `44,44,51`。
- 「仅在 DSH 处于后台时显示」开启时，切换透明模式会让胶囊临时显示 5 秒，随后自动收回隐藏，便于用户当场确认。
- 用户刷新设置页实测（卡片答案 `preview=yes`, `look=good`）：切换后胶囊临时出现 5 秒，能看出透明/不透明变化，外观符合半透明深色玻璃。

## 实测证据
| 场景 | 窗口矩形 | 中心像素 RGB | 截图 |
| --- | --- | --- | --- |
| 手动实例·不透明 | 1035,18,1526,102 | 11,11,15 | `evidence/check-manual-opaque.png` |
| 手动实例·透明 | 1035,18,1526,102 | 44,44,51 | `evidence/check-manual-transparent.png` |
| 生产实例·后台隐藏 | -32768,-32768,-32516,-32684 | 隐藏 | `evidence/check-prod-hidden.png` |
| 生产实例·切换后预览 | 1035,18,1526,102 | 11,11,15 | `evidence/check-prod-preview-opaque.png` |
| 预览 5 秒后自动收回 | -32768,-32768,-32277,-32684 | 隐藏 | `evidence/check-prod-preview-after.png` |

## 自动化检查
- `Get-ChildItem test-*.mjs` 全量 11 个测试：`BAD=0`，每个测试 exit 0 且 `all: true`（`test-settings-render` / `test-hardening` / `test-island-lifecycle` / `test-merged-smoke` / `test-bundled-start` 等）。
- 两份 `DshIsland.ps1` 的 PowerShell Parser errors=0。
- 控制服务 `/state` 最终为 `{enabled:true, backgroundOnly:true, transparent:true}`，`running:true`。

## 实现要点
- `dsh-island-control/island/DshIsland.ps1`：`Apply-IslandSkin([bool]$transparent)` 透明 `#B32A2A33`、不透明 `#FF0B0B0F`；`Update-Island` 检测 settings mtime 变化，当 transparent 变化时设置 `$script:previewUntil = now + 5000`，后台显示分支使用 `if ($fgNow -and -not $previewNow)`。
- `dsh-island-control/client.js`：设置页新增「透明模式」SwitchRow，`onChange` POST `{transparent:value}`；提示文案说明切换时会临时显示 5 秒。
- `dsh-island-control/index.js`：DEFAULTS 与读写保留 `transparent` 布尔值。
