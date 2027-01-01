import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const code = readFileSync(path.join(here, 'island', 'DshIsland.ps1'), 'utf8');
const stopStart = code.indexOf('function Stop-DshGeneration');
const stopEnd = code.indexOf('\nfunction ', stopStart + 10);
const stopBlock = stopStart >= 0 && stopEnd > stopStart ? code.slice(stopStart, stopEnd) : '';
const stopGuard = stopBlock.indexOf('Test-DshStopPoint');
const stopClick = stopBlock.indexOf('[W32]::Click');
const unhideStart = code.indexOf('function Set-IslandManualHidden');
const unhideEnd = code.indexOf('\nfunction ', unhideStart + 10);
const unhideBlock = unhideStart >= 0 && unhideEnd > unhideStart ? code.slice(unhideStart, unhideEnd) : '';
const pauseStart = code.indexOf('$BtnPause.Add_Click');
const pauseEnd = code.indexOf('$BtnStop.Add_Click');
const pauseBlock = pauseStart >= 0 && pauseEnd > pauseStart ? code.slice(pauseStart, pauseEnd) : '';
const expandStart = code.indexOf("Add-IslandMenuItem") >= 0 ? code.indexOf("$miTrayExpand.Add_Click") : -1;
const expandBlock = expandStart >= 0 ? code.slice(expandStart, code.indexOf('} catch { } })', expandStart)) : '';
const checks = {
  stopPointCheckExists: code.includes('function Test-DshStopPoint'),
  oldPauseProbeGone: !code.includes('Test-DshPaused') && !code.includes('pausedProbe'),
  genericContinueMatchGone: !code.includes("Find-DshButtonByNames $h @('继续', '恢复', 'resume', 'Resume', 'Continue')"),
  stopValidatedBeforeClick: stopGuard >= 0 && stopClick > stopGuard,
  stopRefusesUnverified: stopBlock.includes('未找到可验证的停止按钮'),
  statusFlashExists: code.includes('function Set-IslandStatus') && code.includes('Set-IslandStatus (Stop-DshGeneration)'),
  headerUsesFlash: code.includes('$script:flashText') && code.includes('$script:flashUntil'),
  // 按钮点完岛会立刻收起，提示必须同时落进紧凑态第二行，否则用户看不到任何反馈。
  compactShowsFlash: code.includes('$secondaryShown') && code.includes('$SecondaryText.Text = $secondaryShown'),
  // 新宿主明确拒绝（非 Deep PTC 会话/rev 过期）时不能退化去点 DSH 按钮抢前台；只有 legacy 才回退。
  pauseDeniedBeforePixelFallback: pauseBlock.indexOf("'denied'") >= 0
    && pauseBlock.indexOf('Invoke-DshButton') > pauseBlock.indexOf("'denied'")
    && pauseBlock.indexOf("'legacy'") >= 0,
  // 选中的是没有活 agent 的旧会话时不能退化去点 DSH 停止按钮（会误停别的会话）。
  abortTreatsNoAgentAsIdle: code.includes("($resp.reason -eq 'not-running' -or $resp.reason -eq 'no-agent')"),
  // 计划任务/服务里起的进程没有 APPDATA，直接用 $env:APPDATA 拼路径会让整个岛启动即崩。
  stateDirWithoutAppData: !code.includes("Join-Path $env:APPDATA 'DshIsland'")
    && code.includes("[Environment]::GetFolderPath('ApplicationData')"),
  diagnosticUsesTempPath: code.includes("Join-Path ([System.IO.Path]::GetTempPath()) 'dsh-island-diagnostic.txt'"),
  // 全屏隐藏必须按岛自身所在屏判断，否则副屏全屏会把岛一起藏掉。
  fullscreenPerIslandScreen: code.includes('$islandScr.DeviceName -ne $scr.DeviceName'),
  // 悬停收起要有宽限，否则鼠标掠过边缘面板就抖没了。
  hoverLeaveGrace: code.includes('$hoverOut') && code.includes('FromMilliseconds(320)'),
  // 右键菜单要能看出鼠标穿透的当前状态。
  clickThroughMenuChecked: code.includes('$miPen.IsCheckable = $true'),
  menuHideToggle: code.includes("Add-IslandMenuItem '隐藏灵动岛'"),
  // 托盘图标按系统小图标尺寸出图、4 倍超采样再缩，150%/200% 缩放下才不会糊成一团。
  // 断言只看关键标识，不写含反斜杠的注册表路径——否则字符串转义会把两边一起吞掉，测试假绿。
  trayIconDpiSized: code.includes('AppliedDPI') && code.includes('WindowMetrics')
    && code.includes('[System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic'),
  // 造型是官方 DeepSeek 鲸鱼：鲸鱼走 island/deepseek.svg 的 path，解析成 WPF Geometry 后缓存。
  trayIconWhaleLogo: code.includes("'deepseek.svg'") && code.includes('[Windows.Media.Geometry]::Parse')
    && code.includes('$script:trayLogoGeo'),
  // 16px 下 0.74 的鲸鱼缩完只剩一坨白点，小尺寸要放大占比。
  trayIconWhaleScale: code.includes('$frac = if ($size -ge 24) { 0.74 } else { 0.86 }'),
  // 手动隐藏后托盘要变灰并在 tooltip 写明，否则关掉之后没人知道岛只是藏起来了。
  trayHiddenState: code.includes("'#8E8E93'") && code.includes("'#EDEDF0'") && code.includes("'（已隐藏）'"),
  // NotifyIcon.Text 上限 63 字符，超长抛 ArgumentException 会让整块更新静默失败。
  trayTooltipClamped: code.includes('$nextTip.Length -gt 63'),
  // 全屏期间点过「隐藏」时 islandHidden 仍是 false，窗口却已被移到屏幕外；
  // 解除隐藏必须无条件 Show 并清掉全屏标志，否则岛再也回不来。
  unhideRestoresOffscreenWindow: unhideBlock.includes('$script:fullscreenHidden = $false')
    && unhideBlock.includes('$script:islandHidden = $false')
    && unhideBlock.includes('Show-IslandWindow')
    && !unhideBlock.includes('if ($script:islandHidden) { $script:islandHidden = $false; Show-IslandWindow }'),
  // 计划进度模块（标题/百分比/进度条/计划清单）已整体移除，别偷偷回来。
  trayExpandRestoresOffscreenWindow: expandBlock.includes('$script:islandHidden = $false')
    && expandBlock.includes('Show-IslandWindow')
    && !expandBlock.includes('if ($script:islandHidden) { $script:islandHidden = $false; Show-IslandWindow }'),
  // 暂停按钮必须走 /task-control（宿主 commands 服务的 /deep-ptc-task-control），
  // 不能在 DSH 窗口里找「暂停」按钮点坐标 —— 宿主没有那个按钮，点了永远无效。
  // 首选必须是接口；只有接口失败才退回旧宿主的老路（点坐标）。
  pauseUsesTaskControlApi: pauseBlock.indexOf('Invoke-IslandTaskControl $op $rev') > -1
    && pauseBlock.indexOf('Invoke-DshButton $names') > pauseBlock.indexOf('Invoke-IslandTaskControl $op $rev'),
  taskControlEndpoint: code.includes('function Invoke-IslandTaskControl')
    && code.includes('/task-control'),
  planProgressRemoved: !code.includes('ProgressText') && !code.includes('PlanList') && !code.includes('Add-PlanRow'),
  // 「退出灵动岛」只关窗会被控制服务 watchdog 当成崩溃在 3 秒内重新拉起来：
  // 必须先写 settings.enabled=false（或 /stop），再关窗。
  quitDisablesBeforeClose: (() => {
    const s = code.indexOf('function Invoke-IslandQuit');
    const e = code.indexOf('\nfunction ', s + 10);
    const block = s >= 0 && e > s ? code.slice(s, e) : '';
    const off = block.indexOf('enabled = $false');
    return off >= 0 && block.indexOf('/stop') > off && block.indexOf('$win.Close()') > off;
  })(),
  exitMenusUseQuit: code.includes('$miExit.Add_Click({ try { Invoke-IslandQuit } catch { } })')
    && code.includes('$miTrayExit.Add_Click({ try { Invoke-IslandQuit } catch { } })'),
  // 自动隐藏（DSH 在前台）会停掉主定时器，只靠 WinEvent 覆盖前台切换；
  // 「仅在后台显示」这类纯设置变化没有窗口事件，必须留一条兜底轮询，否则岛回不来。
  autoHiddenKeepsFallbackPoll: (() => {
    const s = code.indexOf('function Update-BackgroundVisibility');
    const e = code.indexOf('\nfunction ', s + 10);
    const block = s >= 0 && e > s ? code.slice(s, e) : '';
    return block.includes('hiddenPollTimer.Start()') && !block.includes('winEventHook -eq [IntPtr]::Zero');
  })(),
  manualUnhideStopsFallbackPoll: (() => {
    const s = code.indexOf('function Set-IslandManualHidden');
    const e = code.indexOf('\nfunction ', s + 10);
    const block = s >= 0 && e > s ? code.slice(s, e) : '';
    return block.indexOf('hiddenPollTimer.Stop()') >= 0;
  })(),
  // 手动隐藏会停掉主定时器，菜单文案只能在这里就地更新，否则永远显示「隐藏灵动岛」。
  manualHideUpdatesMenuLabel: (() => {
    const s = code.indexOf('function Set-IslandManualHidden');
    const e = code.indexOf('\nfunction ', s + 10);
    const block = s >= 0 && e > s ? code.slice(s, e) : '';
    return block.includes('$script:miHide.Header = $hideText') && block.includes('$script:trayShow.Text = $hideText');
  })(),
  // 关窗到托盘是 Electron 的 window.hide()，纯 Win32 ShowWindow 只恢复 OS 层窗口、Chromium 侧仍不可见，
  // 所有键盘鼠标输入会被丢弃（用户报的「点不动」）。必须再让 Electron 自己 show+focus。
  activateRevivesHiddenWindow: (() => {
    const s = code.indexOf('function Activate-DshWindow');
    const e = code.indexOf('\nfunction ', s + 10);
    const block = s >= 0 && e > s ? code.slice(s, e) : '';
    return block.includes('Get-DshExePath') && block.includes('dsh://open')
      && block.includes('ProcessStartInfo') && block.includes('Process]::Start');
  })(),
  // 宿主环境里常带 ELECTRON_RUN_AS_NODE=1，不清掉 DSH.exe 会把 dsh://open 当成 node 脚本解析并报错。
  activateStripsElectronRunAsNode: (() => {
    const s = code.indexOf('function Activate-DshWindow');
    const e = code.indexOf('\nfunction ', s + 10);
    const block = s >= 0 && e > s ? code.slice(s, e) : '';
    return block.includes("Remove('ELECTRON_RUN_AS_NODE')");
  })(),
  // 前台锁必须先破：Win32 抢前台要发生在拉起 dsh://open 之前，否则 Electron 的 focus() 拿不到系统前台。
  activateForegroundBeforeRevive: (() => {
    const s = code.indexOf('function Activate-DshWindow');
    const e = code.indexOf('\nfunction ', s + 10);
    const block = s >= 0 && e > s ? code.slice(s, e) : '';
    const fg = block.indexOf('SetForegroundWindow');
    const revive = block.indexOf('Process]::Start');
    return fg >= 0 && revive > fg;
  })(),
  // hide() 之后主窗 IsWindowVisible=false，原先的 FindByTitle 只认可见窗口，进程重启后就再也找不到 DSH。
  findHiddenDshWindow: (() => {
    const s = code.indexOf('function Get-DshHwnd');
    const e = code.indexOf('\nfunction ', s + 10);
    const block = s >= 0 && e > s ? code.slice(s, e) : '';
    return code.includes('FindByTitleIncludingHidden') && block.includes('FindByTitleIncludingHidden');
  })(),
};
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
