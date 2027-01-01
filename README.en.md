# dsh-island-thinking

A Windows always-on-top desktop "dynamic island" plugin that surfaces a DeepSeek Harness (DSH) session's live thinking narration, task progress and today's statistics in a small desktop window.

> Platform: Windows 10/11 · DSH Desktop · Node.js >= 24 · PowerShell 7+

## Features

- **Lifecycle-managed island**: the plugin starts, watches and cleans up the desktop island alongside the DSH lifecycle (startup, reload, shutdown), including watchdog restart. The island itself is the always-on-top capsule window — compact state shows the current action, status dot and task percentage; hovering expands the full narration, progress bar, task text and action buttons.
- **Thinking panel & dock**: shows tool-call narration and the raw thinking of each step; `thinking/thoughts.json` can hold one-line Chinese summaries. The thinking dock sits alongside the input area.
- **Settings**: control the island from the DSH Web settings page (Settings → Island), shared with the desktop window.
- **States (three states)**: idle, executing code, and executing tools are distinguished by state color and label; task progress is computed from the DSH task-card projection (goal / acceptance items).
- **Today's statistics**: sessions, tool calls and active time for the current day.
- **Waiting state and in-island answers**: when the session has a pending question, a pending action card or inbox work, the capsule turns amber and reads 等你回答 / 等你确认 / 有待处理. The expanded panel lists Deep PTC waiting cards directly — single-choice cards submit on click, multi-select cards submit with the 提交回答 button, confirm cards can be confirmed or rejected without switching back to DSH. Cards that need free text tell you to answer in DSH.
- **Interaction**: pause/resume, interrupt the current generation, jump back to the DSH window; Esc collapses the expanded state and Tab focus is outlined on buttons.
- **Acrylic backdrop**: `backdrop: "acrylic"` switches the window to a non-layered DWM acrylic surface (`DwmExtendFrameIntoClientArea` + system backdrop type, following light/dark theme). Defaults to `solid`; toggling restarts the island process.
- **Drag and position memory**: drag the island to move it; the position is stored in settings and restored on restart, clamped back into the visible area when displays or DPI change, and reset to top-center from the menu.
- **Tray icon**: a status dot in the system tray (idle green / running purple / paused yellow); left click toggles the island, right click opens a menu with show/hide, expand/collapse, click-through, theme, reset position, open Harness and exit.
- **Completion pulse**: the status dot pulses green for 3 seconds when a task completes; can be disabled in settings.
- **Hidden-state economy**: refresh stops while hidden in background-only mode; when the foreground hook is unavailable it falls back to an 8-second low-frequency check and restores instantly when DSH returns to the foreground.

### Performance

- Idle CPU: about 0.05% of one core while hidden.
- Memory: about 222 MB working set / 105 MB private (most of the working set is shared NVIDIA driver pages).

## Requirements

- Windows 10 or Windows 11
- DeepSeek Harness Desktop, `dsh >= 0.2.2-rc.1`
- Node.js 24 or newer
- PowerShell 7 (default path `C:\Program Files\PowerShell\7\pwsh.exe`)

## Install and enable

This directory is a DSH bundle; `dsh.bundle.patch` in `package.json` points to `cordis.patch.yml`.

1. Clone or copy this repository to a local directory.
2. Add the directory to the `desktop` profile using the current DSH plugin-install method (for example, pointing the DSH plugin add command at this directory).
3. Restart or reload DSH and confirm the plugin `island-thinking` is enabled.
4. Open the DSH Web "Settings → Island" page to adjust display options.

The bundle registration lives in [`cordis.patch.yml`](cordis.patch.yml):

```yaml
- insert:
    - id: island-thinking
      name: dsh-island-thinking
```

## Settings

| Key | Default | Meaning |
| --- | --- | --- |
| `enabled` | `true` | Master switch. Enable or disable the desktop island entirely. |
| `backgroundOnly` | `true` | Only show the island when DSH is in the background; hide it while DSH is focused. |
| `transparent` | `true` | Semi-transparent backplate (`#B32A2A33`) instead of the opaque dark one. |
| `clickThrough` | `false` | Mouse click-through: let clicks pass through the island to the windows behind it. |
| `completionPulse` | `true` | Pulse the status dot for 3 seconds when a task completes. |
| `scale` | `1.0` | Island size, clamped to 0.8–1.0. |
| `hotkey` | `""` | Click-through toggle hotkey such as `Ctrl+Alt+I`; empty picks the first free built-in candidate. |
| `backdrop` | `"solid"` | `solid` or `acrylic` (DWM acrylic; changing it restarts the island process). |

## State colors

| State | Color |
| --- | --- |
| Idle | `#30D158` |
| Executing code | `#5E5CE6` |
| Executing tools | `#0A84FF` |

## Local development and tests

```powershell
node --check index.js
node --check client.js
node test-settings-render.mjs
node test-island-tray-drag.mjs
pwsh -NoProfile -File island/DshIsland.ps1 -Smoke
```

Run all tests:

```powershell
Get-ChildItem test-*.mjs | ForEach-Object { node $_.Name; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE } }
```

## Runtime data

At runtime the plugin writes settings and process information to `%APPDATA%\DshIsland\`.
`thinking/thoughts.json` in the repository is an empty placeholder; real local summaries are produced by the tools under `thinking/tools/` and should not be committed to a public repository.

## License

[MIT](LICENSE)
