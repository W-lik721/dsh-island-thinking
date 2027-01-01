import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const ps1 = path.join(here, 'test-waiting-state.ps1');
const pwsh = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe';
const raw = execFileSync(pwsh, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ps1], { encoding: 'utf8', windowsHide: true, timeout: 30000 });
const data = JSON.parse(String(raw).trim());
// 断言项直接取 ps1 输出里的布尔键，新增用例不必再改这个文件。
const checks = Object.fromEntries(Object.entries(data).map(([k, v]) => [k, v === true]));
// 渲染层守卫：等待态没有等待卡时展开区不能整块空白；展开态头部 flash 过期要回落；已知 pid 全死时 stopIsland 要回落 CIM 发现。
const islandSrc = fs.readFileSync(path.join(here, 'island', 'DshIsland.ps1'), 'utf8');
const indexSrc = fs.readFileSync(path.join(here, 'index.js'), 'utf8');
checks.waitingWithoutCardsKeepsPanel = islandSrc.includes('$showWaitPanel -or ($s.idle -and -not $paused -and -not $waitingNow)');
checks.expandSigTracksFlash = /\$expandSig = [^\n]*\$script:flashText/.test(islandSrc);
checks.stopIslandFallsBackWhenPidsDead = indexSrc.includes('if (known.some(isPidAlive)) await stopPids(known);');
// 第二轮 bug 修复守卫：等待卡签名进 expandSig（避免与 ActivePanel 叠层）；stopping 卡不给按钮；全 optional 允许空白提交；可选文字题提示；requiresHostShutdown 不给确认按钮；act 回显宿主文案；用卡片自带的 sessionId。
checks.expandSigTracksWaitCards = /\$expandSig = [^\n]*\$waitSig/.test(islandSrc);
checks.waitSigTracksPhase = islandSrc.includes("'#' + [string]$c.rev + ':' + [string]$c.kind + ':' + [string]$c.phase");
checks.stoppingCardNotAnswerable = islandSrc.includes("if ([string]$card.phase -eq 'stopping')");
checks.optionalOnlyBlankSubmit = islandSrc.includes('@($card.questions | Where-Object { -not $_.optional }).Count -gt 0');
checks.optionalTextHint = islandSrc.includes('文字题请到 DSH 里填写');
checks.refusedConfirmNoButton = islandSrc.includes('if ($card.requiresHostShutdown)');
checks.actShowsHostText = islandSrc.includes('Get-IslandShortText ([string]$r.text)');
checks.cardSessionIdUsed = islandSrc.includes('if ($card.sessionId)');
// 第三轮：task-adjust / sleep-confirm 必须把 rows 渲染出来（否则是盲确认）；多卡要有选择行。
checks.adjustRendersRows = islandSrc.includes("Add-IslandCardRows $card" );
checks.rowsHelperExists = islandSrc.includes('function Add-IslandCardRows($card) {');
checks.rowsOpLabels = islandSrc.includes("add = '增加'") && islandSrc.includes("edit = '修改'") && islandSrc.includes("drop = '删除'") && islandSrc.includes("update = '修改'") && islandSrc.includes("remove = '删除'");
// drop 行只有 key，没有 after：必须回退到 key 当标识，否则整行只剩「删除」。
checks.rowsDropUsesKey = /if \(-not \$body -and \$r\.key\) \{ \$body = \[string\]\$r\.key \}/.test(islandSrc);
checks.waitPanelPickRow = islandSrc.includes("mode = 'pick'") && islandSrc.includes('$script:waitPick');
checks.waitSigTracksPick = /\$sig = 'pick:' \+ \$script:waitPick/.test(islandSrc);
checks.rowsExtractedInSessions = fs.readFileSync(path.join(here, 'island', 'DshIslandSessions.ps1'), 'utf8').includes('rows = $rows');
// 第四轮：主题切换必须同时清 lastWaitSig（等待卡签名不含颜色，不清就沿用旧主题配色）。
checks.themeClearsWaitSig = (() => {
  const body = islandSrc.slice(islandSrc.indexOf('function Apply-IslandTheme'));
  return body.slice(0, body.indexOf('\n}')).includes("$script:lastWaitSig = ''");
})();
// 等待面板的副标题/提示要跟着主题走（原先 XAML 固定色，浅色主题下读不清）。
checks.waitPanelFollowsTheme = islandSrc.includes("$InfoText, $WaitSub, $WaitHint)") && islandSrc.includes("Set-Brush $el 'Foreground' (Get-IslandTextColor 'faint')");
// 浅色/深色 faint 都必须达到 AA：浅色不能再用 #8E8E93（2.92:1）。
checks.faintMeetsContrast = (() => {
  const fn = islandSrc.slice(islandSrc.indexOf('function Get-IslandTextColor'), islandSrc.indexOf('function Get-IslandStateColor'));
  const light = fn.slice(0, fn.indexOf('switch ($role) {', fn.indexOf('switch ($role) {') + 1));
  const dark = fn.slice(fn.indexOf('switch ($role) {', fn.indexOf('switch ($role) {') + 1));
  return light.includes("'faint' { return '#6C6C70' }") && dark.includes("'faint' { return '#8E8E93' }");
})();
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
