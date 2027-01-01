import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const source = path.dirname(fileURLToPath(import.meta.url));
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-resources-'));
const appdata = path.join(root, 'appdata');
const stateDir = path.join(root, 'state');
fs.mkdirSync(appdata, { recursive: true });
fs.mkdirSync(stateDir, { recursive: true });
const script = path.join(source, 'island', 'DshIsland.ps1');
const text = fs.readFileSync(script, 'utf8');
const sessions = fs.readFileSync(path.join(source, 'island', 'DshIslandSessions.ps1'), 'utf8');
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
const env = {
  ...process.env,
  APPDATA: appdata,
  DSH_ISLAND_STATE_DIR: stateDir,
  DSH_ISLAND_NO_TIMER: '1',
  DSH_ISLAND_MUTEX: 'DshIslandTest-' + process.pid + '-' + Date.now(),
};
const checks = {};
try {
  checks.hasBundledIconPath = text.includes("Join-Path $PSScriptRoot 'deepseek.svg'");
  // 尺寸/快捷键已归位到岛自己的 settings.json：市场插件耦合必须彻底消失，否则这条断言失败。
  checks.marketCouplingRemoved = !text.includes('$LegacyMarketSettings') && !text.includes('Read-MarketSettings');
  checks.scaleFromOwnSettings = text.includes("\$res.scale = [Math]::Max(0.8, [Math]::Min(1.0,")
    && text.includes("\$sc = \$o.PSObject.Properties['scale']")
    && text.includes('$wantScale = [double]$cfg.scale');
  checks.hotkeyFromOwnSettings = text.includes('function ConvertTo-IslandHotkey([string]$text)')
    && text.includes('function Get-IslandHotkeyCandidates')
    && text.includes('$candidates = @(Get-IslandHotkeyCandidates)');
  checks.hasSessionExpiryRule = sessions.includes('function Test-IslandSessionActive([bool]$turnWork, [int]$openStep, [DateTime]$mtimeUtc)')
    && sessions.includes('$active = Test-IslandSessionActive $turnWork $openStep $mt')
    && sessions.includes('$cached.Active = (Test-IslandSessionActive $cached.TurnWork $cached.OpenStep $cached.MtimeUtc)');
  checks.hasExposureProbe = text.includes('WindowFromPoint(POINT p)') && text.includes('GetAncestor(IntPtr h, uint flags)') && text.includes('IsWindowExposed');
  checks.hasWorkspaceScope = sessions.includes('function Read-IslandWorkspaceScope')
    && sessions.includes('$scope = Read-IslandWorkspaceScope')
    && sessions.includes('$scope.SessionIds.ContainsKey($sid)')
    && sessions.includes('$scope.Archived.ContainsKey($sid)');
  checks.titlePrefersLiveValue = sessions.includes('if ($rows.title -and $rows.title.val) { $title = [string]$rows.title.val }')
    && sessions.includes('if (-not $title -and $rows.titleSnapshot');
  checks.dragAndPosition = !text.includes('$script:cfgPos = ')
    && text.includes('$CompactRow.Add_MouseLeftButtonUp') && text.includes('$win.DragMove()')
    && text.includes('Save-IslandPosition') && text.includes('Reset-IslandPosition')
    && text.includes('Set-DefaultPosition');
  checks.foregroundUsesExposure = text.includes('$exposed = [W32]::IsWindowExposed($h)') && text.includes('return $exposed');
  checks.collapseControl = text.includes("x:Name='BtnCollapse'") && text.includes('$BtnCollapse.Add_Click') && text.includes('function Collapse-Island');
  checks.sessionTurnWorkGrace = sessions.includes('$script:IslandSessionActiveMaxSeconds = 1800') && sessions.includes('return ($age -le $script:IslandSessionActiveMaxSeconds)');
  checks.toolWindowAllowsZeroExStyle = text.includes('int newEx = (ex | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW')
    && !/if\s*\(\s*ex\s*==\s*0\s*\)\s*\{\s*return false/.test(text);
  checks.makeToolWindowReturnsTrue = text.includes('public static bool MakeToolWindow(IntPtr h)') && text.includes('return true;');
  checks.iconFileExists = fs.existsSync(path.join(source, 'island', 'deepseek.svg'));
  const out = execFileSync(pwsh, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, '-Smoke'], { env, encoding: 'utf8', windowsHide: true, timeout: 20000 });
  checks.smokeOk = String(out).trim().length > 0;
  checks.all = Object.values(checks).every(Boolean);
} catch (error) {
  checks.error = String(error?.stack || error);
  checks.all = false;
} finally {
  try { fs.rmSync(root, { recursive: true, force: true }); } catch {}
}
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
