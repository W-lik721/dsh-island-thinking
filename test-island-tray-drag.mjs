import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// 静态回归：托盘、拖动与位置记忆、键盘可达、完成脉冲、隐藏态省电
const source = path.dirname(fileURLToPath(import.meta.url));
const ps = fs.readFileSync(path.join(source, 'island', 'DshIsland.ps1'), 'utf8');
const defaults = JSON.parse(fs.readFileSync(path.join(source, 'island', 'defaults.json'), 'utf8'));
const index = fs.readFileSync(path.join(source, 'index.js'), 'utf8');
const client = fs.readFileSync(path.join(source, 'client.js'), 'utf8');
const checks = {};

// 托盘
checks.trayNotifyIcon = ps.includes('New-Object System.Windows.Forms.NotifyIcon');
checks.trayIconFactory = ps.includes('function New-IslandTrayIcon') && ps.includes('function Update-IslandTray');
checks.trayReleasesOldIcon = ps.includes('$oldIcon.Dispose()') && ps.includes('[W32]::DestroyIcon($oldHandle)');
checks.trayMenuItems = ps.includes("Add-IslandMenuItem '复位位置'") && ps.includes("$script:trayMenu.Items.Add('复位位置')")
  && ps.includes("'打开 Harness'");
checks.traySmokeGuard = ps.includes('if (-not $Smoke -and -not $UiSmoke -and -not $ClickThroughSmoke -and -not $ClickThroughPollSmoke) {');

// 拖动与位置记忆
checks.dragHelpers = ps.includes('function Attach-IslandDrag($el)') && ps.includes('$win.DragMove()')
  && ps.includes('Attach-IslandDrag $CompactRow') && ps.includes('Attach-IslandDrag $HeaderDrag');
checks.positionStore = ps.includes('function Save-IslandPosition') && ps.includes('function Reset-IslandPosition')
  && ps.includes('Save-IslandSettingsPatch @{ posX = $null; posY = $null }');
checks.positionRestoreGuard = ps.includes('if ($script:expandAnimating -or $script:restoringPos) { return }')
  && ps.includes('$script:restoringPos = $true');
checks.settingsPatchKeepsUnknown = ps.includes('function Save-IslandSettingsPatch([hashtable]$patch)');

// 键盘
checks.keyboardEsc = ps.includes("[System.Windows.Input.Key]::Escape") && ps.includes('Collapse-Island; $e.Handled = $true');
checks.keyboardFocusOutline = ps.includes("Property='IsKeyboardFocused'");

// 完成脉冲（三处贯通）
checks.pulseDefault = defaults.completionPulse === true;
checks.pulseIndex = /completionPulse:\s*r\.completionPulse !== false/.test(index);
checks.pulseClient = client.includes('completionPulse') && client.includes('任务完成时脉冲提示');
checks.pulseRender = ps.includes('if ($script:islandSettings.completionPulse -ne $false) {');

// 隐藏态省电
checks.hiddenPoll = ps.includes('$script:hiddenPollTimer.Interval = [TimeSpan]::FromMilliseconds(8000)')
  && ps.includes('try { if ($script:hiddenPollTimer) { $script:hiddenPollTimer.Start() } } catch { }')
  // 兜底轮询不能再挂在「没有 WinEvent hook」这个条件上：后台隐藏时主定时器已停，
  // 而关掉「仅在后台显示」不产生窗口事件，只有常开的轮询能把岛叫回来。
  && !ps.includes('winEventHook -eq [IntPtr]::Zero) { try { if ($script:hiddenPollTimer)');
checks.hiddenStopsTimer = /if \(\$script:islandHidden\) \{ try \{ \$timer\.Stop\(\) \}/.test(ps) || ps.includes('$timer.Stop() }');

checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
