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
};
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
