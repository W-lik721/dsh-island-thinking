#Requires -Version 7
param([switch]$Smoke, [switch]$UiSmoke, [switch]$ClickThroughSmoke, [switch]$ClickThroughPollSmoke)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes

$DshHome = if ($env:DSH_HOME) { $env:DSH_HOME } else { 'D:/dsh-data' }
$script:DshHome = $DshHome
$CacheDir = if ($env:DSH_ISLAND_CACHE) { $env:DSH_ISLAND_CACHE } else { Join-Path $DshHome 'storages/session_projcache/sessions' }
$WorkspaceFile = if ($env:DSH_ISLAND_WORKSPACE_FILE) { $env:DSH_ISLAND_WORKSPACE_FILE } else { Join-Path $DshHome 'storages/workspace.json' }
$script:IslandWorkspaceFile = $WorkspaceFile
# smoke 模式默认用临时状态目录：它们会真的写 settings.json（ClickThroughSmoke 会把 clickThrough 置 true），
# 落到真实目录就会改掉用户的鼠标穿透开关，也会让紧随其后的 -ClickThroughPollSmoke 从「先关一次」开始而全报 false。
$StateDir = if ($env:DSH_ISLAND_STATE_DIR) { $env:DSH_ISLAND_STATE_DIR }
  elseif ($Smoke -or $UiSmoke -or $ClickThroughSmoke -or $ClickThroughPollSmoke) { Join-Path ([System.IO.Path]::GetTempPath()) ('DshIslandSmoke-' + $PID) }
  else {
    # 不要把 $env:APPDATA 直接喂给 Join-Path：从计划任务/服务/精简启动器起的进程里它是空的，
    # Join-Path 会因 Path 为 null 抛错，$ErrorActionPreference='Stop' 下整个岛启动即死。
    $appData = if ($env:APPDATA) { $env:APPDATA } else { [Environment]::GetFolderPath('ApplicationData') }
    if (-not $appData) { $appData = [System.IO.Path]::GetTempPath() }
    Join-Path $appData 'DshIsland'
  }
if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
$SettingsFile = Join-Path $StateDir 'settings.json'
$script:CacheDir = $CacheDir
$script:IslandSelectionFile = Join-Path $StateDir 'sessions.json'
. (Join-Path $PSScriptRoot 'DshIslandSessions.ps1')

$script:lastSettingsMtime = [long]0
# 默认值与 index.js 共用同一份 island/defaults.json，避免两处漂移。
$IslandDefaults = @{ enabled = $true; backgroundOnly = $true; transparent = $true; clickThrough = $false; completionPulse = $true; scale = 1.0; hotkey = ''; backdrop = 'solid' }
try {
  $defPath = Join-Path $PSScriptRoot 'defaults.json'
  if (Test-Path -LiteralPath $defPath) {
    $def = Get-Content -LiteralPath $defPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($k in @('enabled', 'backgroundOnly', 'transparent', 'clickThrough', 'completionPulse')) { if ($null -ne $def.$k) { $IslandDefaults[$k] = [bool]$def.$k } }
    if ($null -ne $def.scale) { $IslandDefaults.scale = [double]$def.scale }
    if ($def.hotkey -is [string]) { $IslandDefaults.hotkey = [string]$def.hotkey }
    if ($def.backdrop -is [string] -and $def.backdrop -eq 'acrylic') { $IslandDefaults.backdrop = 'acrylic' }
  }
} catch { }
$script:lastGoodSettings = [pscustomobject]@{ enabled = $IslandDefaults.enabled; backgroundOnly = $IslandDefaults.backgroundOnly; transparent = $IslandDefaults.transparent; clickThrough = $IslandDefaults.clickThrough; completionPulse = $IslandDefaults.completionPulse; scale = [double]$IslandDefaults.scale; hotkey = [string]$IslandDefaults.hotkey; backdrop = [string]$IslandDefaults.backdrop; posX = $null; posY = $null; mtime = [long]0 }
function Read-IslandSettings {
  # 拷贝上一份好值做基线；字段表只在初始化 lastGoodSettings 时维护一次，避免两处漂移。
  $res = $script:lastGoodSettings.PSObject.Copy()
  try {
    if (Test-Path -LiteralPath $SettingsFile) {
      $mtime = [long](Get-Item -LiteralPath $SettingsFile).LastWriteTimeUtc.Ticks
      if ($mtime -eq $script:lastSettingsMtime) { return $res }
      $o = Get-Content -LiteralPath $SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
      $res.mtime = $mtime
      $p = $o.PSObject.Properties['enabled']
      if ($p -and ($p.Value -is [bool])) { $res.enabled = [bool]$p.Value }
      $q = $o.PSObject.Properties['backgroundOnly']
      if ($q -and ($q.Value -is [bool])) { $res.backgroundOnly = [bool]$q.Value }
      $r = $o.PSObject.Properties['transparent']
      if ($r -and ($r.Value -is [bool])) { $res.transparent = [bool]$r.Value }
      $c = $o.PSObject.Properties['clickThrough']
      if ($c -and ($c.Value -is [bool])) { $res.clickThrough = [bool]$c.Value }
      $cp = $o.PSObject.Properties['completionPulse']
      if ($cp -and ($cp.Value -is [bool])) { $res.completionPulse = [bool]$cp.Value }
      $px = $o.PSObject.Properties['posX']
      if ($px -and (($px.Value -is [double]) -or ($px.Value -is [int]) -or ($px.Value -is [long]))) { $res.posX = [double]$px.Value }
      $py = $o.PSObject.Properties['posY']
      if ($py -and (($py.Value -is [double]) -or ($py.Value -is [int]) -or ($py.Value -is [long]))) { $res.posY = [double]$py.Value }
      # 尺寸归位到岛自己的设置（0.8–1.0），不再依赖市场插件settings。
      $sc = $o.PSObject.Properties['scale']
      if ($sc -and (($sc.Value -is [double]) -or ($sc.Value -is [int]) -or ($sc.Value -is [long]) -or ($sc.Value -is [decimal]))) { $res.scale = [Math]::Max(0.8, [Math]::Min(1.0, [double]$sc.Value)) }
      # 快捷键：settings.json 的 hotkey 形如 "Ctrl+Alt+I"，空表示用内置候选。
      $hk = $o.PSObject.Properties['hotkey']
      if ($hk -and ($hk.Value -is [string])) { $res.hotkey = ([string]$hk.Value).Trim() }
      # 毛玻璃只能在建窗口时决定（分层窗口拿不到 DWM 合成），改这个需要重启岛。
      $bd = $o.PSObject.Properties['backdrop']
      if ($bd -and ($bd.Value -is [string]) -and $bd.Value -eq 'acrylic') { $res.backdrop = 'acrylic' } else { $res.backdrop = 'solid' }
      $script:lastSettingsMtime = $mtime
      $script:lastGoodSettings = $res
    }
  } catch { return $script:lastGoodSettings }
  return $res
}
if (-not (Test-Path -LiteralPath $SettingsFile)) {
  try { ($IslandDefaults | ConvertTo-Json) | Set-Content -LiteralPath $SettingsFile -Encoding UTF8 } catch { }
}
$script:islandSettings = Read-IslandSettings
$script:islandHidden = $false
$script:previewUntil = [long]0
$script:prevTaskActive = $false
$script:prevTaskDone = 0
$script:prevTaskTotal = 0
$script:prevTaskSessionId = ''
$script:completionUntil = [long]0
$script:hiddenLeft = $null
$script:hiddenTop = $null
$script:winEventHook = [IntPtr]::Zero
$script:winEventProc = $null
$script:expandHideTimer = $null
$script:expandAnimating = $false
$script:expandSettleTimer = $null
$script:themeMode = 'auto'
$script:appliedLight = $null
$script:themeDirty = $true
$script:locked = $false
$script:prefHandler = $null
$script:sessionSwitchHandler = $null
$script:ownPid = $PID
$script:manualHidden = $false
$script:waitCardKey = ''
$script:autoExpandedWait = $false
$script:restoreLeft = $null
$script:restoreTop = $null
$script:pulseActive = $false
$script:restoringPos = $false
function Write-IslandDebug([string]$msg) {
  if ($env:DSH_ISLAND_DEBUG -ne '1') { return }
  try {
    $log = Join-Path $StateDir 'island-debug.log'
    $fi = Get-Item -LiteralPath $log -ErrorAction SilentlyContinue
    if ($fi -and $fi.Length -gt 524288) { Move-Item -LiteralPath $log -Destination ($log + '.1') -Force }
    Add-Content -LiteralPath $log -Value ((Get-Date).ToString('HH:mm:ss.fff') + ' ' + $msg) -Encoding UTF8
  } catch { }
}
if (-not $Smoke -and -not $UiSmoke -and -not $ClickThroughSmoke -and -not $ClickThroughPollSmoke -and -not $script:islandSettings.enabled) { exit }

$mutexName = if ($env:DSH_ISLAND_MUTEX) { $env:DSH_ISLAND_MUTEX } else { 'DshIslandSingleton' }
$mutex = New-Object System.Threading.Mutex($false, $mutexName)
if (-not $Smoke -and -not $UiSmoke -and -not $ClickThroughSmoke -and -not $ClickThroughPollSmoke -and -not $mutex.WaitOne(0)) { exit }

$w32 = @'
using System;
using System.IO;
using System.Text;
using System.Runtime.InteropServices;
using System.Windows.Threading;
public class W32 {
 public delegate bool EnumProc(IntPtr h, IntPtr p);
 [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr p);
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Auto)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
 [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
 [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(POINT p);
 [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint flags);
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint processId);
 [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
 [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
 [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, UIntPtr e);
 [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
 [DllImport("user32.dll", SetLastError = true)] public static extern int GetWindowLong(IntPtr h, int n);
 [DllImport("user32.dll", SetLastError = true)] public static extern int SetWindowLong(IntPtr h, int n, int v);
  [DllImport("user32.dll", SetLastError = true)] public static extern bool RegisterHotKey(IntPtr h, int id, int mods, int vk);
  [DllImport("user32.dll", SetLastError = true)] public static extern bool UnregisterHotKey(IntPtr h, int id);
  [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
  [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
   [DllImport("user32.dll", SetLastError = true)] public static extern bool DestroyIcon(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);
 [DllImport("kernel32.dll")] public static extern void Sleep(uint ms);
 public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
 public struct POINT { public int X; public int Y; }
 public const int GWL_EXSTYLE = -20;
 public const int WS_EX_TOOLWINDOW = 0x80;
 public const int WS_EX_APPWINDOW = 0x40000;
 public const int WS_EX_TRANSPARENT = 0x20;
 public const int WM_HOTKEY = 0x0312;
 public const int MOD_ALT = 0x1;
 public const int MOD_CONTROL = 0x2;
 public const int MOD_SHIFT = 0x4;
 public const int MOD_WIN = 0x8;
 public const int MOD_NOREPEAT = 0x4000;
 public static bool MakeToolWindow(IntPtr h) {
  if (h == IntPtr.Zero) { return false; }
  int ex = GetWindowLong(h, GWL_EXSTYLE);
  int newEx = (ex | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW;
  int prev = SetWindowLong(h, GWL_EXSTYLE, newEx);
  if (prev == 0 && Marshal.GetLastWin32Error() != 0) { return false; }
  if (!SetWindowPos(h, IntPtr.Zero, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0004 | 0x0010 | 0x0020)) { return false; }
  return true;
 }
 public static bool SetClickThrough(IntPtr h, bool on) {
  if (h == IntPtr.Zero) { return false; }
  int ex = GetWindowLong(h, GWL_EXSTYLE);
  int newEx = on ? (ex | WS_EX_TRANSPARENT) : (ex & ~WS_EX_TRANSPARENT);
  if (newEx == ex) { return true; }
  int prev = SetWindowLong(h, GWL_EXSTYLE, newEx);
  if (prev == 0 && Marshal.GetLastWin32Error() != 0) { return false; }
  return SetWindowPos(h, IntPtr.Zero, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0004 | 0x0010 | 0x0020);
 }
 public static bool HasClickThrough(IntPtr h) {
  if (h == IntPtr.Zero) { return false; }
  return (GetWindowLong(h, GWL_EXSTYLE) & WS_EX_TRANSPARENT) != 0;
 }
 public static bool IsWindowExposed(IntPtr h) {
  try {
   if (h == IntPtr.Zero || !IsWindow(h) || !IsWindowVisible(h) || IsIconic(h)) { return false; }
   RECT r;
   if (!GetWindowRect(h, out r)) { return false; }
   int w = r.Right - r.Left;
   int ht = r.Bottom - r.Top;
   if (w <= 0 || ht <= 0) { return false; }
   int[] xs = { r.Left + w / 2, r.Left + w / 4, r.Left + (w * 3) / 4 };
   int[] ys = { r.Top + ht / 2, r.Top + ht / 4, r.Top + (ht * 3) / 4 };
   foreach (int x in xs) {
    foreach (int y in ys) {
     POINT p;
     p.X = x;
     p.Y = y;
     IntPtr top = WindowFromPoint(p);
     if (top == IntPtr.Zero) { continue; }
     if (GetAncestor(top, 2) == h) { return true; }
    }
   }
   return false;
  } catch { return false; }
 }
 public static string FindNewestJson(string dir) {
  try {
   string best = null; DateTime bt = DateTime.MinValue;
   foreach (var f in Directory.EnumerateFiles(dir, "*.json")) {
    var name = Path.GetFileName(f);
    if (!name.StartsWith("session-", StringComparison.OrdinalIgnoreCase)) { continue; }
    var t = File.GetLastWriteTimeUtc(f);
    if (t > bt) { bt = t; best = f; }
   }
   if (best == null) {
    foreach (var f in Directory.EnumerateFiles(dir, "*.json")) {
     var t = File.GetLastWriteTimeUtc(f);
     if (t > bt) { bt = t; best = f; }
    }
   }
   return best;
  } catch { return null; }
 }
 public static long GetLastWriteTicks(string path) {
  try { return File.GetLastWriteTimeUtc(path).Ticks; } catch { return 0; }
 }
 public static IntPtr FindByTitle(string part) {
  IntPtr found = IntPtr.Zero;
  EnumWindows(delegate(IntPtr h, IntPtr p) {
   var sb = new StringBuilder(256); GetWindowText(h, sb, 256);
   if (IsWindowVisible(h) && sb.ToString().Contains(part)) { found = h; return false; }
   return true;
  }, IntPtr.Zero);
  return found;
 }
 // 关窗到托盘后 main.js 走 Electron window.hide()：窗口 IsWindowVisible=false，
 // FindByTitle 只认可见窗口会直接漏掉，结果 Activate-DshWindow 什么都拉不起来。
 public static IntPtr FindByTitleIncludingHidden(string part) {
  IntPtr found = IntPtr.Zero;
  EnumWindows(delegate(IntPtr h, IntPtr p) {
   var sb = new StringBuilder(256); GetWindowText(h, sb, 256);
   if (!sb.ToString().Contains(part)) { return true; }
   // 用 Chromium 窗口类名排除同名的非主窗口，避免再引 System.Diagnostics（Add-Type 未引用该程序集）。
   var cn = new StringBuilder(256); GetClassName(h, cn, 256);
   if (cn.ToString() == "Chrome_WidgetWin_1") { found = h; return false; }
   return true;
  }, IntPtr.Zero);
  return found;
 }
  public static void Click(int x, int y) {
   SetCursorPos(x, y);
   Sleep(60);
   mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
   Sleep(40);
   mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
  }
 public delegate void WinEventDelegate(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime);
 [DllImport("user32.dll")] public static extern IntPtr SetWinEventHook(uint eventMin, uint eventMax, IntPtr hmodWinEventProc, WinEventDelegate lpfnWinEventProc, uint idProcess, uint idThread, uint dwFlags);
 [DllImport("user32.dll")] public static extern bool UnhookWinEvent(IntPtr hWinEventHook);
 public const uint EVENT_SYSTEM_FOREGROUND = 0x0003;
 public const uint WINEVENT_OUTOFCONTEXT = 0x0000;
 public const uint WINEVENT_SKIPOWNPROCESS = 0x0002;
 public const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
 public const int DWMWCP_ROUND = 2;
 [StructLayout(LayoutKind.Sequential)] public struct ACCENTPOLICY { public int AccentState; public int AccentFlags; public int GradientColor; public int AnimationId; }
 [StructLayout(LayoutKind.Sequential)] public struct MARGINS { public int Left, Right, Top, Bottom; }
 [StructLayout(LayoutKind.Sequential)] public struct WINCOMPATTRDATA { public int Attribute; public IntPtr Data; public int SizeOfData; }
 [DllImport("user32.dll")] public static extern int SetWindowCompositionAttribute(IntPtr h, ref WINCOMPATTRDATA data);
 [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int value, int size);
 [DllImport("dwmapi.dll")] public static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref MARGINS margins);
 public static bool EnableAcrylic(IntPtr h, uint tintAbgr) {
  if (h == IntPtr.Zero) { return false; }
  ACCENTPOLICY accent = new ACCENTPOLICY();
  accent.AccentState = 4;
  accent.AccentFlags = 2;
  accent.GradientColor = unchecked((int)tintAbgr);
  int size = Marshal.SizeOf(accent);
  IntPtr p = Marshal.AllocHGlobal(size);
  try {
   Marshal.StructureToPtr(accent, p, false);
   WINCOMPATTRDATA data = new WINCOMPATTRDATA();
   data.Attribute = 19;
   data.Data = p;
   data.SizeOfData = size;
   return SetWindowCompositionAttribute(h, ref data) != 0;
  } finally { Marshal.FreeHGlobal(p); }
 }
 // Win11 22H2+ 的系统背景：3 = DWMSBT_TRANSIENTWINDOW（亚克力），2 = Mica。
 // 比 Win10 时代的 SetWindowCompositionAttribute 稳，且不会把系统强调色糊上来。
 // 把整块客户区改成「单层玻璃」：没有它，非分层 WPF 窗口的 D3D 表面是不透明的黑，
 // DWM 背景/亚克力不会合成进来（实测玻璃里只有 #040406），这就是必须的一步。
 public static bool ExtendGlass(IntPtr h) {
  if (h == IntPtr.Zero) { return false; }
  MARGINS m = new MARGINS();
  m.Left = -1; m.Right = -1; m.Top = -1; m.Bottom = -1;
  return DwmExtendFrameIntoClientArea(h, ref m) == 0;
 }
 public static bool SetSystemBackdrop(IntPtr h, int type) {
  if (h == IntPtr.Zero) { return false; }
  int v = type;
  return DwmSetWindowAttribute(h, 38, ref v, 4) == 0;
 }
 // 亚克力的深浅由窗口的「沉浸式深色」标记决定，不设就默认按浅色画一层奶白，
 // 深色主题下会得到一块发灰的板子；所以玻璃窗口必须显式设一次。
 public static void SetDarkMode(IntPtr h, bool on) {
  if (h == IntPtr.Zero) { return; }
  int v = on ? 1 : 0;
  DwmSetWindowAttribute(h, 20, ref v, 4);
 }
 public static void SetRoundCorners(IntPtr h) {
  if (h == IntPtr.Zero) { return; }
  int v = DWMWCP_ROUND;
  DwmSetWindowAttribute(h, DWMWA_WINDOW_CORNER_PREFERENCE, ref v, 4);
 }
 }

public class CacheSignal {
 public static volatile bool Dirty = false;
 public static volatile int Events = 0;
 static FileSystemWatcher _w = null;
 static Dispatcher _d = null;
 static Action _cb = null;
 static DispatcherTimer _debounce = null;
 static string _target = null;
 static bool Match(string name) { return string.IsNullOrEmpty(_target) || string.Equals(name, _target, StringComparison.OrdinalIgnoreCase); }
 static void EnsureTimer() {
  if (_debounce != null || _d == null) { return; }
  _debounce = new DispatcherTimer(DispatcherPriority.Background, _d);
  _debounce.Interval = TimeSpan.FromMilliseconds(250);
  _debounce.Tick += delegate(object s, EventArgs e) { _debounce.Stop(); try { if (_cb != null) { _cb(); } } catch { } };
 }
 static void Schedule() {
  Dirty = true; Events++;
  if (_d == null || _cb == null) { return; }
  EnsureTimer();
  if (_debounce == null) { return; }
  _debounce.Stop(); _debounce.Start();
 }
 static void OnFs(object s, FileSystemEventArgs e) { if (Match(e.Name)) { Schedule(); } }
 static void OnRen(object s, RenamedEventArgs e) { if (Match(e.Name) || Match(e.OldName)) { Schedule(); } }
 static void OnError(object s, ErrorEventArgs e) { try { var w = _w; _w = null; if (w != null) { w.EnableRaisingEvents = false; w.Dispose(); } } catch { } }
 public static void SetTarget(string name) {
  _target = name;
  try { if (_w != null) { _w.Filter = string.IsNullOrEmpty(name) ? "*.json" : name; } } catch { }
 }
 public static bool IsRunning() { return _w != null; }
 public static void Stop() {
  try {
    if (_debounce != null) { _debounce.Stop(); }
    _debounce = null;
    if (_w != null) { _w.EnableRaisingEvents = false; _w.Dispose(); _w = null; }
    _d = null; _cb = null; _target = null; Dirty = false;
  } catch { }
 }
 public static void Start(string dir, string target, Dispatcher d, Action cb) {
  try {
   _d = d; _cb = cb;
   if (_w != null) { SetTarget(target); return; }
   _target = target;
   _w = new FileSystemWatcher(dir, string.IsNullOrEmpty(target) ? "*.json" : target);
   _w.NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.FileName | NotifyFilters.Size;
   _w.Changed += OnFs;
   _w.Created += OnFs;
   _w.Deleted += OnFs;
   _w.Renamed += OnRen;
   _w.Error += OnError;
   _w.EnableRaisingEvents = true;
  } catch { }
 }
}
'@
$wbRef = [System.Windows.Threading.Dispatcher].Assembly.Location
$fsRef = [System.IO.FileSystemWatcher].Assembly.Location
$compRef = [System.ComponentModel.Component].Assembly.Location
# 现场编译 C# 会把 Roslyn 的编译态留在进程里（实测 +43MB 私有内存、+65MB 工作集）。
# 把编译结果按源码哈希缓存成 dll：首次仍编译一次，之后每次启动只 Add-Type -Path，内存回到基线；源码改了哈希变，自动重编。
$w32Dll = Join-Path $StateDir ('DshIslandInterop-' + (([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($w32)) | ForEach-Object { $_.ToString('x2') }) -join '').Substring(0, 12) + '.dll')
if (Test-Path -LiteralPath $w32Dll) { Add-Type -Path $w32Dll }
else {
  # -OutputAssembly 只落文件、不把类型加进当前会话（实测首次启动会 Unable to find type [W32]），所以编完必须再 -Path 一次。
  Add-Type -TypeDefinition $w32 -ReferencedAssemblies @($wbRef, $fsRef, $compRef) -OutputAssembly $w32Dll
  Add-Type -Path $w32Dll
}
try { [void][W32]::SetProcessDpiAwarenessContext([IntPtr](-4)) } catch { }

$script:lastPath = ''
$script:lastTicks = [long]0
$script:lastSnap = $null
$script:tick = 0
$script:flashText = ''
$script:flashUntil = [long]0
$script:lastCompactSig = ''
$script:lastExpandRenderedSig = ''
$script:lastListSig = ''
$script:lastWaitSig = ''
$script:waitSel = @{}
$script:waitPick = ''

function Find-NewestCache {
  return [W32]::FindNewestJson($CacheDir)
}

function Format-TokenCount([double]$n) {
  if ($n -ge 1e9) { return (($n / 1e9).ToString('0.0', [Globalization.CultureInfo]::InvariantCulture) + 'B') }
  if ($n -ge 1e6) { return (($n / 1e6).ToString('0.0', [Globalization.CultureInfo]::InvariantCulture) + 'M') }
  if ($n -ge 1e3) { return (($n / 1e3).ToString('0', [Globalization.CultureInfo]::InvariantCulture) + 'K') }
  return ([string][int]$n)
}
function Format-Wall([double]$ms) {
  if ($ms -le 0) { return '0m' }
  $t = [TimeSpan]::FromMilliseconds($ms)
  if ($t.TotalHours -ge 1) { return ('{0}h{1:00}m' -f [int][math]::Floor($t.TotalHours), $t.Minutes) }
  return ('{0}m' -f [int][math]::Max(1, [math]::Round($t.TotalMinutes)))
}
function Format-Elapsed([double]$ms) {
  if ($ms -le 0) { return '0:00' }
  $t = [TimeSpan]::FromMilliseconds($ms)
  if ($t.TotalHours -ge 1) { return ('{0}:{1:00}:{2:00}' -f [int][math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds) }
  return ('{0}:{1:00}' -f [int]$t.TotalMinutes, $t.Seconds)
}
function Format-ShortModel([string]$m) {
  if (-not $m) { return '未知' }
  $x = $m -replace '^deepseek-', ''
  if ($x.Length -gt 16) { $x = $x.Substring(0, 16) }
  return $x
}

function Update-SnapshotSessionFields($snap, $selected, $path) {
  if (-not $snap) { return }
  if ($selected) { $snap.sessionId = [string]$selected.Id }
  else { $snap.sessionId = Get-IslandSessionId $path }
  $sv = Get-IslandSessionView $snap.sessionId
  $snap.sessionCount = [int]$sv.Count
  $snap.activeCount = [int]$sv.ActiveCount
  $snap.sessionPinned = ($script:IslandSelectionMode -eq 'pinned')
  $snap.sessionList = @($sv.Items)
}

function New-IslandEmptySnapshot([string]$sessionId) {
  return [pscustomobject]@{
    color = '#64D2FF'; state = '读取中'; narr = '读取中'; pct = ''; task = ''; ratio = 0.0
    paused = $false; idle = $true; hasTask = $false; total = 0; done = 0; current = ''; turnWork = $false; rev = [long]0
    sessionTitle = ''; contextPct = 0; contextText = ''; stepNow = 0; modelShort = ''
    sessionId = $sessionId; sessionCount = 0; activeCount = 0; sessionPinned = $false; sessionList = @()
    turnStartedAt = 0
    today = [pscustomobject]@{ turns = 0; toolCalls = 0; tokens = 0; wallMs = 0 }
    recentLines = @()
    waiting = $null
    waitingCards = @()
  }
}

function Get-Snapshot {
  $script:tick++
  try { if ([CacheSignal]::Dirty) { [CacheSignal]::Dirty = $false } } catch { }
  $selected = Select-IslandSession
  $path = if ($selected) { [string]$selected.Path } else { Find-NewestCache }
  if (-not $path) { return $null }
  $ticks = [long]([W32]::GetLastWriteTicks($path))
  if ($script:lastPath -eq $path -and $script:lastTicks -eq $ticks -and $script:lastSnap) {
    Update-SnapshotTimeState $script:lastSnap $selected
    Update-SnapshotSessionFields $script:lastSnap $selected $path
    return $script:lastSnap
  }
  try { $rows = Read-IslandSessionRows $path } catch { $rows = $null }
  if ($null -eq $rows) {
    # 解析失败时返回一个空快照，而不是复用上一轮旧数据；否则岛会一直显示过期的「思考中」。
    $sid = if ($selected) { [string]$selected.Id } else { Get-IslandSessionId $path }
    $empty = New-IslandEmptySnapshot $sid
    Update-SnapshotSessionFields $empty $selected $path
    return $empty
  }
  $script:lastPath = $path
  $script:lastTicks = $ticks
  $snap = [pscustomobject]@{
    color = '#64D2FF'; state = '空闲'; narr = '空闲'; pct = ''; task = ''; ratio = 0.0
    paused = $false; idle = $true; hasTask = $false; total = 0; done = 0; current = ''; turnWork = $false; rev = [long]0
    sessionTitle = ''; contextPct = 0; contextText = ''; stepNow = 0; modelShort = ''
    sessionId = ''; sessionCount = 0; activeCount = 0; sessionPinned = $false; sessionList = @()
    turnStartedAt = 0
    today = [pscustomobject]@{ turns = 0; toolCalls = 0; tokens = 0; wallMs = 0 }
    recentLines = @()
    waiting = $null
    waitingCards = @()
  }
  if ($rows.thinkingLog) {
    $tl = $rows.thinkingLog.val
    if ($tl) {
      $cursor = [int]$tl.turnCursor
      $turnWork = [bool]$tl.turnWork
      $snap.turnWork = $turnWork
      # thinkingLog.idle 在部分辅助投影/刚结束时会滞后；没有正在跑的工作也视为空闲，
      # 这样任务结束后紧凑态能立刻回到时钟，而不是停在「待机 + 正在处理」。
      $snap.idle = ([bool]$tl.idle) -or (-not $turnWork)
      if ($null -ne $tl.turnStartedAt) { $snap.turnStartedAt = [double]$tl.turnStartedAt }
      $cur = @($tl.lines | Where-Object { $_ -and (-not $_.internal) -and ([int]$_.turn -eq $cursor) })
      $text = ''
      if ($cur.Count -gt 0) { $text = [string]$cur[$cur.Count - 1].text }
      if ($snap.idle) { $snap.state = '空闲'; $snap.color = '#64D2FF'; $snap.narr = '空闲' }
      elseif ($text -match '跑代码|执行代码') { $snap.state = '执行代码中'; $snap.color = '#5E5CE6'; $snap.narr = $text }
      elseif ($text -match '调用工具|执行工具') { $snap.state = '执行工具中'; $snap.color = '#0A84FF'; $snap.narr = $text }
      elseif ($text) { $snap.state = '思考中'; $snap.color = '#BF5AF2'; $snap.narr = $text }
      elseif ($turnWork) { $snap.state = '思考中'; $snap.color = '#BF5AF2'; $snap.narr = '正在思考' }
      else { $snap.state = '空闲'; $snap.color = '#64D2FF'; $snap.narr = '空闲' }
      $all = @($tl.lines | Where-Object { $_ -and (-not $_.internal) -and $_.text })
      $recent = @($all | Select-Object -Last 3)
      [array]::Reverse($recent)
      $snap.recentLines = @($recent | ForEach-Object { [pscustomobject]@{ text = [string]$_.text } })
    }
  }
  if ($rows.deepPtcTask) {
    $dt = $rows.deepPtcTask.val
    if ($dt) {
      $snap.paused = [bool]$dt.paused
      if ($null -ne $dt.rev) { $snap.rev = [long]$dt.rev }
      $vers = @($dt.versions)
      $ver = $null
      if ($vers.Count -gt 0) { $ver = $vers[$vers.Count - 1] }
      # 对齐宿主语义（dsh-deep-ptc-mode/lib/tasks/task-state.mjs）：closed.seq >= 最新版本 seq 即任务已关闭，
      # 客户端 inForce 为 false、不渲染计划；draft 待确认时状态是 pending，计划取 draft 且不叠加 progress。
      $closedOut = $false
      if ($null -ne $dt.closed) {
        if ($null -eq $ver) { $closedOut = $true }
        elseif ([int]$dt.closed.seq -ge [int]$ver.seq) { $closedOut = $true }
      }
      $items = @()
      $fromDraft = $false
      if (-not $closedOut) {
        if ($null -ne $dt.draft) { $items = @($dt.draft.items); $fromDraft = $true }
        elseif ($null -ne $ver) { $items = @($ver.items) }
      }
      $items = @($items | Where-Object { $_ -and ($_.section -eq 'goal' -or $_.section -eq 'acceptance') })
      if ($items.Count -gt 0) {
        $pn = @()
        if ((-not $fromDraft) -and $dt.progress) { $pn = @($dt.progress.PSObject.Properties.Name) }
        $list = @()
        $done = 0
        $current = ''
        foreach ($it in $items) {
          $isDone = ($pn -contains $it.id)
          if ($isDone) { $done++ }
          elseif (-not $current) { $current = [string]$it.text }
          $list += [pscustomobject]@{ id = [string]$it.id; text = [string]$it.text; done = $isDone }
        }
        if (-not $current -and $list.Count -gt 0) { $current = [string]$list[$list.Count - 1].text }
        $snap.total = $items.Count
        $snap.done = $done
        $snap.current = $current
        $p = [int][math]::Round($done * 100 / $snap.total)
        $snap.pct = ('' + $p + '%')
        $snap.ratio = $p / 100.0
        $snap.task = ('任务 ' + $done + '/' + $snap.total)
      }
    }
  }
  $snap.waiting = Get-IslandWaitingState $rows.waiting
  $snap.waitingCards = @($rows.waitingCards)
  Set-IslandWaitingState $snap
  $snap.hasTask = ($snap.total -gt 0) -and ((-not $snap.idle) -or $snap.paused)
  if ($rows.sessionStats) {
    $st = $rows.sessionStats.val
    if ($st) {
      if ($st.openStep -and $st.openStep.step) { $snap.stepNow = [int]$st.openStep.step }
      elseif ($st.steps) { $snap.stepNow = [int]$st.steps }
    }
  }
  if ($rows.contextPressure) {
    $cp = $rows.contextPressure.val
    if ($cp -and $cp.contextWindow -gt 0) {
      $used = $cp.pressureTokens
      if ($null -eq $used -or [double]$used -le 0) { $used = $cp.surfaceTokens }
      $snap.contextPct = [int][math]::Round(100 * [double]$used / [double]$cp.contextWindow)
      $snap.contextText = ((Format-TokenCount ([double]$used)) + ' / ' + (Format-TokenCount ([double]$cp.contextWindow)))
    }
  }
  if ($rows.modelSelection) {
    $ms = $rows.modelSelection.val
    if ($ms -and $ms.lastUsed) { $snap.modelShort = Format-ShortModel ([string]$ms.lastUsed.model) }
  }
  if ($rows.title -and $rows.title.val) { $snap.sessionTitle = [string]$rows.title.val }
  if (-not $snap.sessionTitle -and $rows.titleSnapshot) {
    $ts = $rows.titleSnapshot.val
    if ($ts -and $ts.title) { $snap.sessionTitle = [string]$ts.title }
  }
  if (-not $snap.sessionTitle -and $selected) { $snap.sessionTitle = [string]$selected.Title }
  if ($rows.contextActivity) {
    $ca = $rows.contextActivity.val
    if ($ca -and $ca.days) {
      $key = (Get-Date).ToString('yyyy-MM-dd')
      $prop = $ca.days.PSObject.Properties[$key]
      if ($prop -and $prop.Value) {
        $d = $prop.Value
        $snap.today = [pscustomobject]@{
          turns = [int]$d.turns; toolCalls = [int]$d.toolCalls
          tokens = [double]$d.tokens; wallMs = [double]$d.wallMs
        }
      }
    }
  }
  Update-SnapshotSessionFields $snap $selected $path
  $script:lastSnap = $snap
  return $snap
}

$script:dshHwnd = [IntPtr]::Zero
$script:dshHwndTitle = ''
function Get-DshHwnd {
  $title = if ($env:DSH_ISLAND_DSH_TITLE) { $env:DSH_ISLAND_DSH_TITLE } else { 'DeepSeek Harness' }
  if ($script:dshHwnd -ne [IntPtr]::Zero -and $script:dshHwndTitle -eq $title -and [W32]::IsWindow($script:dshHwnd)) { return $script:dshHwnd }
  # 先找可见窗口；关窗到托盘后主窗被 Electron hide()，必须再连隐藏窗口一起找，
  # 否则缓存失效（进程重启）后就永远定位不到 DSH。
  $h = [W32]::FindByTitle($title)
  if ($h -eq [IntPtr]::Zero) { $h = [W32]::FindByTitleIncludingHidden($title) }
  if ($h -ne [IntPtr]::Zero) { $script:dshHwnd = $h; $script:dshHwndTitle = $title }
  else { $script:dshHwnd = [IntPtr]::Zero }
  return $h
}

function Test-DshInForeground([IntPtr]$h = [IntPtr]::Zero) {
  try {
    if ($h -eq [IntPtr]::Zero) { $h = Get-DshHwnd }
    if ($h -eq [IntPtr]::Zero) { return $false }
    $fg = [W32]::GetForegroundWindow()
    if ($fg -eq [IntPtr]::Zero) { return $false }
    if ($fg -eq $h) { return $true }
    $pFg = [uint32]0; $pDsh = [uint32]0
    [void][W32]::GetWindowThreadProcessId($fg, [ref]$pFg)
    [void][W32]::GetWindowThreadProcessId($h, [ref]$pDsh)
    if ($pFg -gt 0 -and $pFg -eq $pDsh) { return $true }
    $exposed = [W32]::IsWindowExposed($h)
    if ($env:DSH_ISLAND_DEBUG -eq '1') {
      try {
        $rr = New-Object 'W32+RECT'
        [void][W32]::GetWindowRect($h, [ref]$rr)
        Write-IslandDebug ('probe fg=' + $fg + '(pid' + $pFg + ') dsh=' + $h + '(pid' + $pDsh + ') exposed=' + $exposed + ' rect=' + $rr.Left + ',' + $rr.Top + ',' + $rr.Right + ',' + $rr.Bottom)
      } catch { Write-IslandDebug ('probe error=' + $_.Exception.Message) }
    }
    return $exposed
  } catch { return $false }
}

$script:dshExePath = ''
function Get-DshExePath {
  # 走 dsh://open 需要 DSH 的 exe 绝对路径；按进程取主模块，避免读注册表。
  if ($script:dshExePath -and (Test-Path -LiteralPath $script:dshExePath)) { return $script:dshExePath }
  try {
    $p = Get-Process -Name 'DeepSeek Harness' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($p -and $p.Path) { $script:dshExePath = [string]$p.Path }
  } catch { }
  return $script:dshExePath
}

function Activate-DshWindow {
  $h = Get-DshHwnd
  if ($h -eq [IntPtr]::Zero) {
    try {
      $p = Get-Process -Name 'DeepSeek Harness' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
      if ($p) { $h = [IntPtr]$p.MainWindowHandle }
    } catch { }
  }
  if ($h -eq [IntPtr]::Zero) { return $false }
  try {
    if ([W32]::IsIconic($h)) { [void][W32]::ShowWindow($h, 9) }
    else { [void][W32]::ShowWindow($h, 5) }
  } catch { }
  # 关窗到托盘是 Electron 的 window.hide()：只做 Win32 ShowWindow 的话，OS 层窗口恢复了，
  # 但 Chromium 内部仍认为窗口不可见，所有键鼠输入都会被丢弃，就是用户说的点不动。
  # 正解是先抢 Win32 前台破掉前台锁，再让 Electron 自己 show 和 focus，两步缺一不可。
  try {
    [W32]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
    try { [void][W32]::SetForegroundWindow($h) } finally { [W32]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero) }
    [void][W32]::BringWindowToTop($h)
    [void][W32]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, 0, 0, 0x0001 -bor 0x0002 -bor 0x0040)
  } catch { }
  try {
    $exe = Get-DshExePath
    if ($exe) {
      $psi = New-Object System.Diagnostics.ProcessStartInfo
      $psi.FileName = $exe
      $psi.Arguments = 'dsh://open'
      $psi.UseShellExecute = $false
      # 宿主环境常带 ELECTRON_RUN_AS_NODE=1，不清掉 DSH.exe 会当 node 去跑 dsh://open 并报错。
      [void]$psi.EnvironmentVariables.Remove('ELECTRON_RUN_AS_NODE')
      try { $psi.Environment.Remove('ELECTRON_RUN_AS_NODE') } catch { }
      [void][System.Diagnostics.Process]::Start($psi)
    }
  } catch { Write-IslandDebug ('activate dsh open failed: ' + $_.Exception.Message) }
  if ([W32]::GetForegroundWindow() -ne $h) {
    try {
      $procId = [uint32]0
      [void][W32]::GetWindowThreadProcessId($h, [ref]$procId)
      if ($procId -gt 0) { $sh = New-Object -ComObject WScript.Shell; [void]$sh.AppActivate([int]$procId) }
    } catch { }
  }
  return ([W32]::GetForegroundWindow() -eq $h)
}

function Find-DshButton([IntPtr]$h, [string]$name) {
  try {
    $w = [System.Windows.Automation.AutomationElement]::FromHandle($h)
    $c1 = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
    $c2 = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $name)
    $and = New-Object System.Windows.Automation.AndCondition($c1, $c2)
    return $w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $and)
  } catch { return $null }
}

function Find-DshButtonByNames([IntPtr]$h, [string[]]$names) {
  try {
    $w = [System.Windows.Automation.AutomationElement]::FromHandle($h)
    $c1 = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
    $buttons = $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, $c1)
    foreach ($b in $buttons) {
      try {
        if ($b.Current.IsOffscreen) { continue }
        $aid = [string]$b.Current.AutomationId
        if ($aid) {
          foreach ($n in $names) {
            if ($aid -eq $n -or $aid.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $b }
          }
        }
      } catch { }
    }
    foreach ($b in $buttons) {
      try {
        if ($b.Current.IsOffscreen) { continue }
        $n2 = [string]$b.Current.Name
        if (-not $n2) { continue }
        foreach ($n in $names) {
          if ($n2.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $b }
        }
      } catch { }
    }
  } catch { }
  return $null
}

function Test-DshStopPoint([IntPtr]$h, [int]$x, [int]$y) {
  try {
    $wr = New-Object 'W32+RECT'
    [void][W32]::GetWindowRect($h, [ref]$wr)
    if ($wr.Right -le $wr.Left -or $wr.Bottom -le $wr.Top) { return $false }
    if ($x -lt $wr.Left -or $x -gt $wr.Right -or $y -lt $wr.Top -or $y -gt $wr.Bottom) { return $false }
    $relX = ($x - $wr.Left) / [double]($wr.Right - $wr.Left)
    $relY = ($y - $wr.Top) / [double]($wr.Bottom - $wr.Top)
    # 只接受窗口右下角的小按钮区域，布局漂移时不盲点左侧/工具栏。
    if ($relX -lt 0.65 -or $relY -lt 0.65) { return $false }
    $el = [System.Windows.Automation.AutomationElement]::FromPoint([System.Windows.Point]::new($x, $y))
    if ($null -eq $el) { return $false }
    $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
    for ($i = 0; $i -lt 4 -and $null -ne $el; $i += 1) {
      if ($el.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button) { break }
      $el = $walker.GetParent($el)
    }
    if ($null -eq $el -or $el.Current.ControlType -ne [System.Windows.Automation.ControlType]::Button) { return $false }
    $name = [string]$el.Current.Name
    $aid = [string]$el.Current.AutomationId
    foreach ($n in @('停止生成', '停止', 'Stop', 'Stop generating')) {
      if ($aid -and $aid.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
      if ($name -and $name.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    }
    # Chromium 的图标按钮常常没有可读名字；没有名字时只接受上述右下角的小按钮。
    return [string]::IsNullOrWhiteSpace($name)
  } catch { return $false }
}

function Invoke-DshButton([string[]]$names) {
  $h = Get-DshHwnd
  if ($h -eq [IntPtr]::Zero) { throw '没找到 DSH 窗口' }
  foreach ($n in $names) {
    $b = Find-DshButton $h $n
    if (-not $b) { $b = Find-DshButtonByNames $h @($n) }
    if ($b) {
      try {
        $ip = $null
        if ($b.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$ip)) { $ip.Invoke(); return $n }
      } catch { }
      $r = $b.Current.BoundingRectangle
      if ($r.Width -gt 0 -and $r.Height -gt 0) {
        [void][W32]::SetForegroundWindow($h)
        [W32]::Click([int]($r.Left + $r.Width / 2), [int]($r.Top + $r.Height / 2))
        return $n
      }
    }
  }
  return $null
}

function Stop-DshGeneration {
  $hit = Invoke-DshButton @('停止生成', '停止', 'Stop', 'Stop generating')
  if ($hit) { return ('已点 ' + $hit) }
  $h = Get-DshHwnd
  if ($h -eq [IntPtr]::Zero) { throw '没找到 DSH 窗口' }
  $r = New-Object 'W32+RECT'
  [void][W32]::GetWindowRect($h, [ref]$r)
  $w = $r.Right - $r.Left; $hh = $r.Bottom - $r.Top
  if ($w -le 0 -or $hh -le 0) { throw '窗口尺寸异常' }
  $scale = 1.6
  try { $dpi = [W32]::GetDpiForWindow($h); if ($dpi -gt 0) { $scale = $dpi / 96.0 } } catch { }
  $cx = [int]((($r.Left + $r.Right) / 2) + 447 * $scale)
  $cy = [int]($r.Bottom - 76 * $scale)
  if ($cx -lt $r.Left -or $cx -gt $r.Right -or $cy -lt $r.Top -or $cy -gt $r.Bottom) {
    $cx = [int]($r.Left + $w * 0.846); $cy = [int]($r.Top + $hh * 0.908)
  }
  if (-not (Test-DshStopPoint $h $cx $cy)) { return '未找到可验证的停止按钮（未点击）' }
  [void][W32]::SetForegroundWindow($h)
  [W32]::Click($cx, $cy)
  return ('已点停止 -> ' + $cx + ',' + $cy)
}

function Invoke-IslandAbort {
  try {
    $port = [int]$env:DSH_ISLAND_CONTROL_PORT
    if ($port -gt 0 -and $port -le 65535) {
      $s = Get-Snapshot
      $sid = if ($s) { [string]$s.sessionId } else { '' }
      $body = @{ sessionId = $sid } | ConvertTo-Json -Compress
      $resp = Invoke-RestMethod -Uri ("http://127.0.0.1:$port/abort") -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 5
      if ($resp -and $resp.ok) { return 'ok' }
      # 没有在跑的轮次（含「选中的是一个已经没有活 agent 的旧会话」）：都不算失败，
      # 更不能退化成抢前台点 DSH 停止按钮 —— 那会停掉另一个正在跑的会话。
      if ($resp -and ($resp.reason -eq 'not-running' -or $resp.reason -eq 'no-agent')) { return 'idle' }
    }
  } catch { Write-IslandDebug ('abort api: ' + $_.Exception.Message) }
  return 'fallback'
}

# 暂停/恢复：宿主面板走的是 /deep-ptc-task-control 命令，这里转发给控制服务。
# 返回 'ok' / 'stale'（rev 变了）/ 'fail'。
function Invoke-IslandTaskControl([string]$op, [long]$rev) {
  try {
    $port = [int]$env:DSH_ISLAND_CONTROL_PORT
    if ($port -le 0 -or $port -gt 65535) { return 'fail' }
    $s = Get-Snapshot
    $sid = if ($s) { [string]$s.sessionId } else { '' }
    $payload = @{ sessionId = $sid; op = $op }
    if ($op -eq 'resume') { $payload.rev = $rev }
    $body = $payload | ConvertTo-Json -Compress
    $resp = Invoke-RestMethod -Uri ("http://127.0.0.1:$port/task-control") -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 8
    if ($resp -and $resp.ok) { return 'ok' }
    $txt = if ($resp) { [string]$resp.text } else { '' }
    $reason = if ($resp) { [string]$resp.reason } else { '' }
    if ($txt) { $script:pauseErrorText = $txt }
    if ($reason -match 'no-command|no-commands-service|no-agents-service') { return 'legacy' }
    if ($reason -eq 'rejected' -and $txt -match 'rev|stale|任务状态已变化') { return 'stale' }
    # 新宿主明确拒绝（非 Deep PTC 会话、rev 过期、没有 agent）：这不是「老宿主」，绝不能退化成
    # 抢前台点 DSH 按钮 —— 那会在用户看着另一个会话时按坐标点到不该点的地方。
    if ($reason) { return 'denied' }
    return 'fail'
  } catch { Write-IslandDebug ('task-control api: ' + $_.Exception.Message); return 'fail' }
}

function Set-IslandStatus([string]$text, [int]$holdMs = 1600) {
  $script:flashText = $text
  $script:flashUntil = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + [long]$holdMs
  try { $TaskText.Text = $text } catch { }
}

$xaml = @'
<Window xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation'
 xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml'
 WindowStyle='None' AllowsTransparency='True' Background='Transparent'
 Topmost='True' ShowInTaskbar='False' ShowActivated='False' SizeToContent='WidthAndHeight'
 ResizeMode='NoResize' Title='DshIsland' FontFamily='Microsoft YaHei UI'>
 <Window.Resources>
  <Style x:Key='PillBtn' TargetType='Button'>
   <Setter Property='Foreground' Value='#FFFFFF'/>
   <Setter Property='FontSize' Value='11.5'/>
   <Setter Property='Cursor' Value='Hand'/>
   <Setter Property='Padding' Value='10,4'/>
   <Setter Property='Template'>
    <Setter.Value>
     <ControlTemplate TargetType='Button'>
      <Border x:Name='bd' CornerRadius='14' Background='{TemplateBinding Background}' Padding='{TemplateBinding Padding}'>
       <ContentPresenter HorizontalAlignment='Center' VerticalAlignment='Center'/>
      </Border>
      <ControlTemplate.Triggers>
       <Trigger Property='IsMouseOver' Value='True'>
        <Setter TargetName='bd' Property='Opacity' Value='0.8'/>
       </Trigger>
       <Trigger Property='IsKeyboardFocused' Value='True'>
        <Setter TargetName='bd' Property='BorderThickness' Value='1'/>
        <Setter TargetName='bd' Property='BorderBrush' Value='#7FB8FF'/>
       </Trigger>
      </ControlTemplate.Triggers>
     </ControlTemplate>
    </Setter.Value>
   </Setter>
  </Style>
 </Window.Resources>
 <Grid>
  <Grid.LayoutTransform>
   <ScaleTransform x:Name='ScaleTf' ScaleX='1' ScaleY='1'/>
  </Grid.LayoutTransform>
   <Border x:Name='Root' AutomationProperties.Name='DSH 灵动岛' CornerRadius='20' Background='#B32A2A33' BorderBrush='#3AFFFFFF' BorderThickness='1' Padding='10,8,10,8'>
   <StackPanel Orientation='Vertical'>
    <Grid x:Name='CompactRow' AutomationProperties.Name='灵动岛状态'>
     <Grid.ColumnDefinitions>
      <ColumnDefinition Width='Auto'/>
      <ColumnDefinition Width='*'/>
      <ColumnDefinition Width='Auto'/>
     </Grid.ColumnDefinitions>
     <Grid Width='28' Height='28' Margin='0,0,9,0' VerticalAlignment='Center'>
      <Path x:Name='Whale' Width='21' Height='21' Stretch='Uniform' HorizontalAlignment='Center' VerticalAlignment='Center' Fill='#F5F5F7'/>
      <Ellipse x:Name='RingTrack' Width='28' Height='28' Stroke='#2AFFFFFF' StrokeThickness='1.6' Visibility='Collapsed'/>
      <Ellipse x:Name='RingFg' Width='28' Height='28' Stroke='#0A84FF' StrokeThickness='1.6' StrokeDashArray='0,999' Visibility='Collapsed'/>
      <Ellipse x:Name='AccentDot' Width='6' Height='6' Fill='#64D2FF' HorizontalAlignment='Right' VerticalAlignment='Bottom' Margin='0,0,1,1'/>
     </Grid>
     <StackPanel Grid.Column='1' VerticalAlignment='Center'>
      <TextBlock x:Name='PrimaryText' Text='--:--' FontSize='13' FontWeight='SemiBold' Foreground='#F5F5F7' TextTrimming='CharacterEllipsis' MaxWidth='190'/>
      <TextBlock x:Name='SecondaryText' Text='12月13日 星期六' FontSize='9.5' Foreground='#8E8E93' Margin='0,1,0,0' TextTrimming='CharacterEllipsis' MaxWidth='190'/>
     </StackPanel>
     <StackPanel Grid.Column='2' Orientation='Horizontal' VerticalAlignment='Center' Margin='12,0,0,0'>
      <Border x:Name='SessionBadge' Visibility='Collapsed' Background='#1FFFFFFF' CornerRadius='7' Padding='5,1' Margin='0,0,6,0' VerticalAlignment='Center'>
       <TextBlock x:Name='SessionBadgeText' Text='+1' FontSize='9.5' Foreground='#AEAEB2'/>
      </Border>
      <TextBlock x:Name='RightText' FontSize='12.5' FontWeight='SemiBold' Foreground='#64D2FF' VerticalAlignment='Center'/>
     </StackPanel>
    </Grid>
     <ScrollViewer x:Name='Expand' KeyboardNavigation.TabNavigation='Cycle' Visibility='Collapsed' Margin='0,12,0,0' Width='344' MaxHeight='540' VerticalScrollBarVisibility='Auto' HorizontalScrollBarVisibility='Disabled'>
      <StackPanel>
      <Grid>
      <Grid.ColumnDefinitions>
       <ColumnDefinition Width='*'/>
       <ColumnDefinition Width='Auto'/>
      </Grid.ColumnDefinitions>
      <StackPanel x:Name='HeaderDrag' Orientation='Horizontal' VerticalAlignment='Center'>
       <Ellipse x:Name='HeaderDot' Width='7' Height='7' Fill='#64D2FF' Margin='0,0,7,0'/>
        <TextBlock x:Name='HeaderTitle' Text='空闲' FontSize='11' FontWeight='SemiBold' Foreground='#F5F5F7'/>
      </StackPanel>
      <StackPanel Grid.Column='1' Orientation='Horizontal' VerticalAlignment='Center'>
       <TextBlock x:Name='HeaderRight' Text='DeepSeek Island' FontSize='10' Foreground='#636366' VerticalAlignment='Center'/>
       <Button x:Name='BtnCollapse' TabIndex='4' AutomationProperties.Name='收起' Style='{StaticResource PillBtn}' Content='收起' Background='#1FFFFFFF' Foreground='#AEAEB2' Padding='7,2' FontSize='9.5' Margin='7,0,0,0' Visibility='Collapsed'/>
      </StackPanel>
     </Grid>
      <StackPanel x:Name='SessionListWrap' Visibility='Collapsed' Margin='0,9,0,0'>
       <Grid>
        <Grid.ColumnDefinitions>
         <ColumnDefinition Width='*'/>
         <ColumnDefinition Width='Auto'/>
        </Grid.ColumnDefinitions>
        <TextBlock Text='会话' FontSize='10' Foreground='#636366' VerticalAlignment='Center'/>
        <Button x:Name='BtnFollow' TabIndex='5' AutomationProperties.Name='跟随最新会话' Grid.Column='1' Style='{StaticResource PillBtn}' Content='跟随最新' Background='#1FFFFFFF' Foreground='#AEAEB2' Padding='7,2' FontSize='9.5'/>
       </Grid>
       <StackPanel x:Name='SessionList' Margin='0,4,0,0'/>
      </StackPanel>
      <StackPanel x:Name='WaitPanel' Visibility='Collapsed' Margin='0,12,0,0'>
       <TextBlock x:Name='WaitTitle' Text='' FontSize='12.5' FontWeight='SemiBold' Foreground='#FFD60A' TextWrapping='Wrap' MaxHeight='36'/>
       <TextBlock x:Name='WaitSub' Text='' FontSize='10.5' Foreground='#8E8E93' TextWrapping='Wrap' Margin='0,2,0,0' MaxHeight='32'/>
       <StackPanel x:Name='WaitBody' Margin='0,8,0,0'/>
       <TextBlock x:Name='WaitHint' Text='' FontSize='9.5' Foreground='#636366' Margin='0,2,0,0' TextWrapping='Wrap'/>
      </StackPanel>
      <StackPanel x:Name='IdlePanel' Visibility='Collapsed'>
       <StackPanel Margin='0,16,0,0' HorizontalAlignment='Center'>
        <TextBlock x:Name='IdleClock' Text='--:--' FontSize='40' FontWeight='SemiBold' Foreground='#F5F5F7' HorizontalAlignment='Center'/>
        <TextBlock x:Name='IdleDate' Text='12月13日 星期六' FontSize='11' Foreground='#8E8E93' Margin='0,2,0,0' HorizontalAlignment='Center'/>
       </StackPanel>
       <Border Height='1' Background='#18FFFFFF' Margin='0,16,0,0'/>
       <TextBlock Text='今日概览' FontSize='10' Foreground='#636366' Margin='0,12,0,0'/>
       <Grid Margin='0,7,0,0'>
        <Grid.ColumnDefinitions>
         <ColumnDefinition Width='*'/>
         <ColumnDefinition Width='*'/>
        <ColumnDefinition Width='*'/>
        <ColumnDefinition Width='*'/>
       </Grid.ColumnDefinitions>
       <StackPanel Grid.Column='0'>
        <TextBlock x:Name='IdleTurns' Text='0' FontSize='15' FontWeight='SemiBold' Foreground='#F5F5F7'/>
        <TextBlock Text='今日轮次' FontSize='9' Foreground='#636366' Margin='0,1,0,0'/>
       </StackPanel>
       <StackPanel Grid.Column='1'>
        <TextBlock x:Name='IdleTools' Text='0' FontSize='15' FontWeight='SemiBold' Foreground='#F5F5F7'/>
        <TextBlock Text='工具调用' FontSize='9' Foreground='#636366' Margin='0,1,0,0'/>
       </StackPanel>
       <StackPanel Grid.Column='2'>
        <TextBlock x:Name='IdleTokens' Text='0' FontSize='15' FontWeight='SemiBold' Foreground='#F5F5F7'/>
        <TextBlock Text='今日 Token' FontSize='9' Foreground='#636366' Margin='0,1,0,0'/>
       </StackPanel>
       <StackPanel Grid.Column='3'>
        <TextBlock x:Name='IdleTime' Text='0m' FontSize='15' FontWeight='SemiBold' Foreground='#F5F5F7'/>
         <TextBlock Text='工作时长' FontSize='9' Foreground='#636366' Margin='0,1,0,0'/>
        </StackPanel>
       </Grid>
       <StackPanel Orientation='Horizontal' Margin='0,14,0,0'>
        <Button x:Name='BtnFocusIdle' TabIndex='6' AutomationProperties.Name='打开 Harness' Style='{StaticResource PillBtn}' Content='↗ 打开 Harness' Background='#3340A0FF' Foreground='#7FB8FF'/>
      </StackPanel>
     </StackPanel>
     <StackPanel x:Name='ActivePanel' Visibility='Collapsed'>
      <TextBlock x:Name='SessionTitle' Text='当前会话' FontSize='15' FontWeight='SemiBold' Foreground='#F5F5F7' TextWrapping='Wrap' MaxHeight='42'/>
      <TextBlock x:Name='CurrentStep' Text='' FontSize='11.5' Foreground='#AEAEB2' TextWrapping='Wrap' Margin='0,4,0,0' MaxHeight='36'/>
      <TextBlock Text='最近动态' FontSize='10' Foreground='#636366' Margin='0,12,0,3'/>
      <StackPanel x:Name='RecentLines'/>
      <Grid Margin='0,13,0,0'>
       <Grid.ColumnDefinitions>
        <ColumnDefinition Width='*'/>
        <ColumnDefinition Width='*'/>
        <ColumnDefinition Width='*'/>
       </Grid.ColumnDefinitions>
       <StackPanel Grid.Column='0'>
        <TextBlock x:Name='ContextText' Text='--' FontSize='13' FontWeight='SemiBold' Foreground='#F5F5F7'/>
        <TextBlock x:Name='ContextLabel' Text='上下文' FontSize='9' Foreground='#636366' Margin='0,1,0,0' TextTrimming='CharacterEllipsis'/>
       </StackPanel>
       <StackPanel Grid.Column='1'>
        <TextBlock x:Name='StepText' Text='0' FontSize='13' FontWeight='SemiBold' Foreground='#F5F5F7'/>
        <TextBlock Text='本轮步数' FontSize='9' Foreground='#636366' Margin='0,1,0,0'/>
       </StackPanel>
       <StackPanel Grid.Column='2'>
        <TextBlock x:Name='ModelText' Text='--' FontSize='13' FontWeight='SemiBold' Foreground='#F5F5F7' TextTrimming='CharacterEllipsis'/>
        <TextBlock Text='模型' FontSize='9' Foreground='#636366' Margin='0,1,0,0'/>
       </StackPanel>
      </Grid>
      <TextBlock x:Name='InfoText' Text='' FontSize='9' Foreground='#636366' Margin='0,7,0,0' TextTrimming='CharacterEllipsis'/>
      <StackPanel Orientation='Horizontal' Margin='0,14,0,0'>
       <Button x:Name='BtnPause' TabIndex='1' AutomationProperties.Name='暂停或继续' Style='{StaticResource PillBtn}' Content='⏸ 暂停' Background='#33FFD60A' Foreground='#FFD60A' Margin='0,0,8,0'/>
       <Button x:Name='BtnStop' TabIndex='2' AutomationProperties.Name='打断当前任务' Style='{StaticResource PillBtn}' Content='■ 打断' Background='#33FF6B6B' Foreground='#FF8080' Margin='0,0,8,0'/>
        <Button x:Name='BtnFocus' TabIndex='3' AutomationProperties.Name='切到 DSH' Style='{StaticResource PillBtn}' Content='↗ 到 DSH' Background='#3340A0FF' Foreground='#7FB8FF'/>
       </StackPanel>
      </StackPanel>
     </StackPanel>
     </ScrollViewer>
    </StackPanel>
   </Border>
 </Grid>
</Window>
'@
# 毛玻璃：分层窗口（AllowsTransparency=True）不参与 DWM 合成，拿不到模糊/亚克力，
# 必须换成普通窗口 + CompositionTarget 透明 + DWM 亚克力；只能在建窗口前决定。
$script:islandGlass = ([string]$script:islandSettings.backdrop -eq 'acrylic')
if ($script:islandGlass) {
  $xaml = $xaml.Replace("AllowsTransparency='True'", "AllowsTransparency='False'")
  # 非分层窗口不允许 Background=Transparent（WPF 会直接抛异常），换成 null 由 CompositionTarget 负责透明。
  $xaml = $xaml.Replace("Background='Transparent'", "Background='{x:Null}'")
}

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$win = [Windows.Markup.XamlReader]::Load($reader)
if ($env:DSH_ISLAND_WINDOW_TITLE) { $win.Title = $env:DSH_ISLAND_WINDOW_TITLE }
$Root = $win.FindName('Root')
$CompactRow = $win.FindName('CompactRow')
$HeaderDrag = $win.FindName('HeaderDrag')
$ScaleTf = $win.FindName('ScaleTf')
$Whale = $win.FindName('Whale')
$RingTrack = $win.FindName('RingTrack')
$RingFg = $win.FindName('RingFg')
$AccentDot = $win.FindName('AccentDot')
$PrimaryText = $win.FindName('PrimaryText')
$SecondaryText = $win.FindName('SecondaryText')
$RightText = $win.FindName('RightText')
$Expand = $win.FindName('Expand')
$HeaderDot = $win.FindName('HeaderDot')
$HeaderTitle = $win.FindName('HeaderTitle')
$HeaderRight = $win.FindName('HeaderRight')
$BtnCollapse = $win.FindName('BtnCollapse')
$IdlePanel = $win.FindName('IdlePanel')
$ActivePanel = $win.FindName('ActivePanel')
$WaitPanel = $win.FindName('WaitPanel')
$WaitTitle = $win.FindName('WaitTitle')
$WaitSub = $win.FindName('WaitSub')
$WaitBody = $win.FindName('WaitBody')
$WaitHint = $win.FindName('WaitHint')
$IdleClock = $win.FindName('IdleClock')
$IdleDate = $win.FindName('IdleDate')
$IdleTurns = $win.FindName('IdleTurns')
$IdleTools = $win.FindName('IdleTools')
$IdleTokens = $win.FindName('IdleTokens')
$IdleTime = $win.FindName('IdleTime')
$SessionTitle = $win.FindName('SessionTitle')
$CurrentStep = $win.FindName('CurrentStep')
$RecentLines = $win.FindName('RecentLines')
$ContextText = $win.FindName('ContextText')
$ContextLabel = $win.FindName('ContextLabel')
$StepText = $win.FindName('StepText')
$ModelText = $win.FindName('ModelText')
$BtnPause = $win.FindName('BtnPause')
$BtnStop = $win.FindName('BtnStop')
$BtnFocus = $win.FindName('BtnFocus')
$BtnFocusIdle = $win.FindName('BtnFocusIdle')
$SessionBadge = $win.FindName('SessionBadge')
$SessionBadgeText = $win.FindName('SessionBadgeText')
$SessionListWrap = $win.FindName('SessionListWrap')
$SessionList = $win.FindName('SessionList')
$BtnFollow = $win.FindName('BtnFollow')
$InfoText = $win.FindName('InfoText')
$TaskText = $HeaderRight
$ScaleTf.ScaleX = [double]$script:islandSettings.scale; $ScaleTf.ScaleY = [double]$script:islandSettings.scale

$script:whaleData = ''
try {
  $asset = $null
  foreach ($candidate in @((Join-Path $PSScriptRoot 'deepseek.svg'), (Join-Path (Split-Path -Parent $PSScriptRoot) 'deepseek.svg'), 'D:/dsh-data/dsh-island/deepseek.svg')) {
    if ($candidate -and (Test-Path -LiteralPath $candidate)) { $asset = $candidate; break }
  }
  if ($null -eq $asset) { throw 'deepseek.svg not found' }
  [xml]$svg = Get-Content -LiteralPath $asset -Raw -Encoding UTF8
  $script:whaleData = [string]$svg.svg.path.d
} catch { }
if ($script:whaleData) {
  try {
    $geo = [Windows.Media.Geometry]::Parse($script:whaleData)
    $Whale.Data = $geo
  } catch { }
}

$script:brushConv = [Windows.Media.BrushConverter]::new()
$script:brushCache = @{}
function Get-Brush([string]$hex) {
  $b = $script:brushCache[$hex]
  if ($null -eq $b) { try { $b = $script:brushConv.ConvertFromString($hex); $script:brushCache[$hex] = $b } catch { $b = $null } }
  return $b
}
function Set-Brush($el, $prop, $hex) { try { $el.$prop = Get-Brush $hex } catch { } }

$script:appliedTransparent = $null
function Apply-IslandSkin([bool]$transparent) {
  if ($null -ne $script:appliedTransparent -and $script:appliedTransparent -eq $transparent) { return }
  $script:appliedTransparent = $transparent
  if ($script:islandGlass) {
    # 亚克力模式：根底色只做一层很淡的叠加，质感和模糊来自 DWM，压太实就看不见玻璃。
    if ($script:appliedLight) { Set-Brush $Root 'Background' '#4DF7F7FA' } else { Set-Brush $Root 'Background' '#4D0E0E14' }
    return
  }
  # 皮肤只负责根底色，必须跟当前主题一致，否则浅色下切换透明会把根刷回深色。
  if ($script:appliedLight) {
    if ($transparent) { Set-Brush $Root 'Background' '#F2F2F2E0' } else { Set-Brush $Root 'Background' '#FFF2F2F7' }
  } elseif ($transparent) { Set-Brush $Root 'Background' '#B32A2A33' } else { Set-Brush $Root 'Background' '#FF0B0B0F' }
}
Apply-IslandSkin ([bool]$script:islandSettings.transparent)

$script:tray = $null
$script:trayMenu = $null
$script:trayIconHandle = [IntPtr]::Zero
$script:trayColor = ''
$script:traySize = 0
$script:trayHidden = $false
$script:trayHeader = ''
$script:trayTip = ''
function Get-IslandTrayIconSize {
  # 托盘图标必须按「物理像素」出图：任务栏按系统 DPI 取图标（本机 175% → 28px），给 16px 会被放大发虚。
  # 宿主 pwsh 是 DPI 不感知进程，SmallIconSize 和 GetDpiForMonitor 都只回 96dpi 下的 16，
  # 所以直接读注册表里的系统 DPI（AppliedDPI：96=100%、120=125%、144=150%、168=175%、192=200%）。
  $dpi = 96
  try {
    $applied = Get-ItemProperty -Path 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name AppliedDPI -ErrorAction Stop
    if ($applied.AppliedDPI) { $dpi = [int]$applied.AppliedDPI }
  } catch { }
  if ($dpi -lt 96) { $dpi = 96 }
  $size = [int][Math]::Round(16 * ($dpi / 96.0))
  if ($size -lt 16) { $size = 16 }
  if ($size -gt 64) { $size = 64 }
  return $size
}
# 取不到脚本目录时给空串：几何解析失败只是没有鲸鱼，不能让 $ErrorActionPreference='Stop' 把启动打断。
$script:trayLogoPath = try { Join-Path $PSScriptRoot 'deepseek.svg' } catch { '' }
$script:trayLogoGeo = $null
function Get-IslandTrayLogoGeometry {
  # 造型用官方 DeepSeek 鲸鱼（本目录 deepseek.svg 里那条 path），解析成 WPF Geometry 后缓存复用。
  if ($null -ne $script:trayLogoGeo) { return $script:trayLogoGeo }
  try {
    $svg = Get-Content -Raw -LiteralPath $script:trayLogoPath -ErrorAction Stop
    $m = [regex]::Match($svg, '\sd="([^"]{20,})"')
    if (-not $m.Success) { return $null }
    $geo = [Windows.Media.Geometry]::Parse($m.Groups[1].Value)
    if ($geo.IsFrozen) { $geo = $geo.Clone() }
    $script:trayLogoGeo = $geo
  } catch { Write-IslandDebug ('trayLogo: ' + $_.Exception.Message) }
  return $script:trayLogoGeo
}
function New-IslandTrayIcon([string]$hex, [int]$size, [bool]$hidden) {
  # 造型 = 状态色圆角方块 + 白色 DeepSeek 鲸鱼：一眼是「DeepSeek 那只鲸鱼」，颜色仍然带状态。
  # 4 倍超采样渲染后按 HighQualityBicubic 缩到目标物理像素，175% 缩放下边缘不发毛。
  $ss = 4
  $w = [single]($size * $ss)
  $col = if ($hidden) { '#8E8E93' } else { $hex }
  $logoHex = if ($hidden) { '#EDEDF0' } else { '#FFFFFF' }
  $geo = Get-IslandTrayLogoGeometry
  $dv = New-Object Windows.Media.DrawingVisual
  $dc = $dv.RenderOpen()
  try {
    $bg = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($col))
    $rg = New-Object Windows.Media.RectangleGeometry ([Windows.Rect]::new(0, 0, $w, $w)), ($w * 0.22), ($w * 0.22)
    $dc.DrawGeometry($bg, $null, $rg)
    if ($null -ne $geo) {
      $b = $geo.Bounds
      # 小尺寸下鲸鱼占比放大一点：16px 按 0.74 缩完只剩一坨白点，认不出。
      $frac = if ($size -ge 24) { 0.74 } else { 0.86 }
      $scale = ($w * $frac) / $b.Width
      $t = $geo.Clone()
      $tg = New-Object Windows.Media.TransformGroup
      $tg.Children.Add((New-Object Windows.Media.ScaleTransform $scale, $scale))
      $tg.Children.Add((New-Object Windows.Media.TranslateTransform (($w - $b.Width * $scale) / 2 - $b.X * $scale), (($w - $b.Height * $scale) / 2 - $b.Y * $scale)))
      $t.Transform = $tg
      $lb = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($logoHex))
      $dc.DrawGeometry($lb, $null, $t)
    }
  } finally { $dc.Close() }
  $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ($size * $ss), ($size * $ss), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
  $rtb.Render($dv)
  $ms = New-Object System.IO.MemoryStream
  $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
  $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
  $enc.Save($ms)
  $ms.Position = 0
  $big = New-Object System.Drawing.Bitmap $ms
  $ms.Dispose()
  $bmp = New-Object System.Drawing.Bitmap $size, $size
  $g2 = [System.Drawing.Graphics]::FromImage($bmp)
  try {
    $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g2.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g2.Clear([System.Drawing.Color]::Transparent)
    $g2.DrawImage($big, (New-Object System.Drawing.Rectangle 0, 0, $size, $size))
  } finally { $g2.Dispose(); $big.Dispose() }
  $h = $bmp.GetHicon()
  $icon = [System.Drawing.Icon]::FromHandle($h)
  $bmp.Dispose()
  return @{ Icon = $icon; Handle = $h }
}
function Update-IslandTray([string]$color, [string]$tip, [bool]$hidden) {
  if (-not $script:tray) { return }
  try {
    if ($tip) { $script:trayHeader = $tip }
    $size = Get-IslandTrayIconSize
    if ($color -and ($color -ne $script:trayColor -or $size -ne $script:traySize -or $hidden -ne $script:trayHidden)) {
      $script:trayColor = $color
      $script:traySize = $size
      $script:trayHidden = $hidden
      $newIcon = New-IslandTrayIcon $color $size $hidden
      $oldIcon = $script:tray.Icon
      $oldHandle = $script:trayIconHandle
      $script:tray.Icon = $newIcon.Icon
      $script:trayIconHandle = $newIcon.Handle
      if ($oldIcon) { try { $oldIcon.Dispose() } catch { } }
      if ($oldHandle -ne [IntPtr]::Zero) { try { [void][W32]::DestroyIcon($oldHandle) } catch { } }
    }
    # NotifyIcon.Text 上限 63 字符，超了会抛 ArgumentException 让整块静默失败 → 先截断。
    $nextTip = '灵动岛' + $(if ($hidden) { '（已隐藏）' } else { '' }) + $(if ($script:trayHeader) { ' · ' + $script:trayHeader } else { '' })
    if ($nextTip.Length -gt 63) { $nextTip = $nextTip.Substring(0, 62) + [char]0x2026 }
    if ($nextTip -ne $script:trayTip) { $script:trayTip = $nextTip; $script:tray.Text = $nextTip }
  } catch { }
}

$script:appliedClickThrough = $null
function Apply-IslandClickThrough([bool]$on) {
  try {
    $h = [System.Windows.Interop.WindowInteropHelper]::new($win).Handle
    if ($h -eq [IntPtr]::Zero) { return $false }
    if (($null -ne $script:appliedClickThrough) -and ([bool]$script:appliedClickThrough -eq $on) -and ([W32]::HasClickThrough($h) -eq $on)) { return $true }
    $ok = [W32]::SetClickThrough($h, $on)
    if ($ok) { $script:appliedClickThrough = $on }
    else { Write-IslandDebug ('clickThrough: style set returned false on=' + $on) }
    return $ok
  } catch {
    Write-IslandDebug ('clickThrough: ' + $_.Exception.Message)
    return $false
  }
}

function Save-IslandSettingsPatch([hashtable]$patch) {
  $tmp = $null
  try {
    $obj = @{}
    if (Test-Path -LiteralPath $SettingsFile) {
      $o = Get-Content -LiteralPath $SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($p in $o.PSObject.Properties) { $obj[$p.Name] = $p.Value }
    }
    foreach ($k in $patch.Keys) { $obj[$k] = $patch[$k] }
    $tmp = $SettingsFile + '.tmp-' + $PID
    ($obj | ConvertTo-Json) | Set-Content -LiteralPath $tmp -Encoding UTF8
    Move-Item -LiteralPath $tmp -Destination $SettingsFile -Force
    $tmp = $null
    $stamp = [long](Get-Item -LiteralPath $SettingsFile).LastWriteTimeUtc.Ticks
    $script:lastSettingsMtime = $stamp
    foreach ($k in $patch.Keys) { $script:lastGoodSettings.$k = $patch[$k] }
    $script:lastGoodSettings.mtime = $stamp
    return $true
  } catch {
    Write-IslandDebug ('settings save: ' + $_.Exception.Message)
    if ($tmp) { try { Remove-Item -LiteralPath $tmp -Force } catch { } }
    return $false
  }
}
function Save-IslandClickThroughFile([bool]$on) { return Save-IslandSettingsPatch @{ clickThrough = $on } }
function Save-IslandPosition([double]$x, [double]$y) {
  return Save-IslandSettingsPatch @{ posX = [math]::Round($x, 1); posY = [math]::Round($y, 1) }
}

function Save-IslandClickThroughViaControl([bool]$on) {
  try {
    $port = [int]$env:DSH_ISLAND_CONTROL_PORT
    if ($port -le 0 -or $port -gt 65535) { return $false }
    $body = @{ clickThrough = $on } | ConvertTo-Json -Compress
    $resp = Invoke-RestMethod -Uri ("http://127.0.0.1:$port/settings?fast=1") -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 1
    if ($null -eq $resp -or $null -eq $resp.settings -or -not ($resp.settings.clickThrough -is [bool]) -or ([bool]$resp.settings.clickThrough -ne $on)) {
      Write-IslandDebug 'clickThrough api: unexpected response'
      return $false
    }
    $stamp = [long](Get-Item -LiteralPath $SettingsFile).LastWriteTimeUtc.Ticks
    $script:lastSettingsMtime = $stamp
    $script:lastGoodSettings.clickThrough = $on
    $script:lastGoodSettings.mtime = $stamp
    return $true
  } catch {
    Write-IslandDebug ('clickThrough api: ' + $_.Exception.Message)
    return $false
  }
}

function Save-IslandClickThrough([bool]$on) {
  if ($env:DSH_ISLAND_CONTROL_PORT) { return Save-IslandClickThroughViaControl $on }
  return Save-IslandClickThroughFile $on
}

function Toggle-IslandClickThrough {
  $prev = [bool]$script:islandSettings.clickThrough
  $on = -not $prev
  $script:islandSettings.clickThrough = $on
  $applied = [bool](Apply-IslandClickThrough $on)
  $saved = [bool](Save-IslandClickThrough $on)
  $state = if ($on) { '开' } else { '关' }
  $hint = if ($script:activeHotkey) { ' · ' + $script:activeHotkey } else { '' }
  if (-not $applied -or -not $saved) {
    if (-not $saved) {
      $script:islandSettings.clickThrough = $prev
      [void](Apply-IslandClickThrough $prev)
    }
    $reason = if (-not $applied -and -not $saved) { '未生效/未保存' } elseif (-not $applied) { '未生效' } else { '未保存' }
    Write-IslandDebug ('clickThrough toggle failed: ' + $reason)
    Set-IslandStatus ('鼠标穿透 ' + $state + ' 失败（' + $reason + '）' + $hint)
    return
  }
  Set-IslandStatus ('鼠标穿透 ' + $state + $hint)
}

$script:hotkeyId = 0x4D49
$script:hotkeyRegistered = $false
$script:hotkeyHwnd = [IntPtr]::Zero
$script:hwndSource = $null
$script:hotkeyHook = $null
$script:activeHotkey = ''
$script:hotkeySpec = ''
$script:hotkeyNextTry = [long]0
$script:hotkeyPollDown = $false
$script:hotkeyPollCandidate = $null
$script:testKeyState = $null
# settings.json 的 hotkey 形如 "Ctrl+Alt+I"/"Ctrl+Shift+F9"/"F8"；解析失败返回 $null，回落内置候选。
function ConvertTo-IslandHotkey([string]$text) {
  if (-not $text) { return $null }
  $tokens = @($text.Split('+') | ForEach-Object { $_.Trim().ToUpperInvariant() } | Where-Object { $_ })
  if ($tokens.Count -lt 1) { return $null }
  $mods = 0
  $names = New-Object System.Collections.Generic.List[string]
  for ($i = 0; $i -lt $tokens.Count - 1; $i++) {
    switch ($tokens[$i]) {
      'CTRL' { $mods = $mods -bor [W32]::MOD_CONTROL; $names.Add('Ctrl') }
      'CONTROL' { $mods = $mods -bor [W32]::MOD_CONTROL; $names.Add('Ctrl') }
      'ALT' { $mods = $mods -bor [W32]::MOD_ALT; $names.Add('Alt') }
      'SHIFT' { $mods = $mods -bor [W32]::MOD_SHIFT; $names.Add('Shift') }
      'WIN' { $mods = $mods -bor [W32]::MOD_WIN; $names.Add('Win') }
      default { return $null }
    }
  }
  if ($mods -eq 0) { return $null }   # 裸键太容易误触，不接受
  $key = $tokens[$tokens.Count - 1]
  $special = @{ 'SPACE' = 0x20; 'TAB' = 0x09; 'ENTER' = 0x0D; 'ESC' = 0x1B; 'INSERT' = 0x2D; 'DELETE' = 0x2E; 'HOME' = 0x24; 'END' = 0x23; 'PGUP' = 0x21; 'PGDN' = 0x22; 'UP' = 0x26; 'DOWN' = 0x28; 'LEFT' = 0x25; 'RIGHT' = 0x27 }
  if ($special.ContainsKey($key)) { $vk = [int]$special[$key] }
  elseif ($key -match '^F([1-9]|1[0-9]|2[0-4])$') { $vk = 0x70 + ([int]$Matches[1] - 1) }
  elseif ($key -match '^[A-Z]$') { $vk = [int][char]$key }
  elseif ($key -match '^[0-9]$') { $vk = 0x30 + [int]$key }
  else { return $null }
  return [pscustomobject]@{ name = ((@($names) + $key) -join '+'); mods = ($mods -bor [W32]::MOD_NOREPEAT); vk = $vk }
}
function Get-IslandHotkeyCandidates {
  $list = New-Object System.Collections.Generic.List[object]
  $custom = ConvertTo-IslandHotkey ([string]$script:islandSettings.hotkey)
  if ($custom) { $list.Add($custom) }
  foreach ($c in @(
    [pscustomobject]@{ name = 'Ctrl+Alt+I'; mods = ([W32]::MOD_CONTROL -bor [W32]::MOD_ALT -bor [W32]::MOD_NOREPEAT); vk = 0x49 },
    [pscustomobject]@{ name = 'Ctrl+Alt+Shift+I'; mods = ([W32]::MOD_CONTROL -bor [W32]::MOD_ALT -bor [W32]::MOD_SHIFT -bor [W32]::MOD_NOREPEAT); vk = 0x49 },
    [pscustomobject]@{ name = 'Ctrl+Alt+Shift+U'; mods = ([W32]::MOD_CONTROL -bor [W32]::MOD_ALT -bor [W32]::MOD_SHIFT -bor [W32]::MOD_NOREPEAT); vk = 0x55 }
  )) {
    if (-not ($list | Where-Object { $_.vk -eq $c.vk -and ([int]$_.mods -band 0xF) -eq ([int]$c.mods -band 0xF) })) { $list.Add($c) }
  }
  return $list
}
function Stop-IslandHotkeyPoll {
  try { if ($script:hotkeyTimer) { $script:hotkeyTimer.Stop() } } catch { }
}
function Register-IslandHotkey([IntPtr]$h) {
  if ($script:hotkeyRegistered -or $h -eq [IntPtr]::Zero -or ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() -lt $script:hotkeyNextTry)) { return }
  try {
    $candidates = @(Get-IslandHotkeyCandidates)
    # 轮询回退只认一个组合：优先用配置/首选候选，冲突时也能按键生效。
    $script:hotkeyPollCandidate = $candidates[0]
    $script:hotkeySpec = [string]$script:islandSettings.hotkey
    $registered = $false
    $lastErr = 0
    foreach ($candidate in $candidates) {
      if ([W32]::RegisterHotKey($h, $script:hotkeyId, $candidate.mods, $candidate.vk)) {
        $script:activeHotkey = $candidate.name
        $script:hotkeyRegistered = $true
        $registered = $true
        break
      }
      $lastErr = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
    }
    if (-not $registered) {
      Write-IslandDebug ('hotkey: register failed lastErr=' + $lastErr)
      try { Set-IslandStatus '热键未注册（组合被占用）' } catch { }
      # 设置里改过快捷键后重试仍失败时，注册路径已经把轮询定时器停掉了；必须重新起轮询，否则没任何热键可用。
      try { $hotkeyTimer.Start() } catch { }
      $script:hotkeyNextTry = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 5000
      return
    }
    Write-IslandDebug ('hotkey: registered ' + $script:activeHotkey)
    try { Set-IslandStatus ('热键 ' + $script:activeHotkey) } catch { }
    $script:hotkeyNextTry = 0
    Stop-IslandHotkeyPoll
    $script:hotkeyHwnd = $h
    $script:hwndSource = [System.Windows.Interop.HwndSource]::FromHwnd($h)
    $script:hotkeyHook = [System.Windows.Interop.HwndSourceHook]{
      param($hwnd, $msg, $wParam, $lParam, [ref]$handled)
      if ($msg -eq 0x0312 -and [int]$wParam -eq $script:hotkeyId) {
        $handled.Value = $true
        try { Toggle-IslandClickThrough } catch { Write-IslandDebug ('hotkey toggle: ' + $_.Exception.Message) }
      }
    }
    if ($script:hwndSource) { $script:hwndSource.AddHook($script:hotkeyHook) }
    else {
      Write-IslandDebug 'hotkey: HwndSource missing'
      try { [void][W32]::UnregisterHotKey($h, $script:hotkeyId) } catch { }
      $script:hotkeyRegistered = $false
      $script:hotkeyHwnd = [IntPtr]::Zero
      $script:activeHotkey = ''
      $script:hotkeyNextTry = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 5000
      return
    }
  } catch {
    Write-IslandDebug ('hotkey: ' + $_.Exception.Message)
    try { if ($script:hotkeyRegistered) { [void][W32]::UnregisterHotKey($h, $script:hotkeyId) } } catch { }
    $script:hotkeyRegistered = $false
    $script:hotkeyHwnd = [IntPtr]::Zero
    $script:hwndSource = $null
    $script:hotkeyHook = $null
    $script:activeHotkey = ''
    $script:hotkeyNextTry = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 5000
  }
}

function Get-IslandKeyState([int]$vk) {
  if ($null -ne $script:testKeyState) {
    $value = $script:testKeyState[$vk]
    if ($null -ne $value) { return [int]$value }
    return 0
  }
  return [W32]::GetAsyncKeyState($vk)
}

function Test-IslandHotkeyPoll {
  if ($script:hotkeyRegistered) { $script:hotkeyPollDown = $false; return }
  $candidate = $script:hotkeyPollCandidate
  if ($null -eq $candidate) { return }
  # 按候选自己的修饰键判断，配置别的组合后轮询回退同样有效。
  $modsWant = [int]$candidate.mods
  $modsOk = $true
  foreach ($m in @(@{ bit = [int][W32]::MOD_CONTROL; vk = 0x11 }, @{ bit = [int][W32]::MOD_ALT; vk = 0x12 }, @{ bit = [int][W32]::MOD_SHIFT; vk = 0x10 }, @{ bit = [int][W32]::MOD_WIN; vk = 0x5B })) {
    $held = ((Get-IslandKeyState ([int]$m.vk)) -band 0x8001) -ne 0
    if ($held -ne (($modsWant -band [int]$m.bit) -ne 0)) { $modsOk = $false; break }
  }
  $key = ((Get-IslandKeyState ([int]$candidate.vk)) -band 0x8001) -ne 0
  $down = $modsOk -and $key
  if ($down -and -not $script:hotkeyPollDown) {
    Write-IslandDebug 'hotkey: poll toggle'
    try { Toggle-IslandClickThrough } catch { Write-IslandDebug ('hotkey poll toggle: ' + $_.Exception.Message) }
  }
  $script:hotkeyPollDown = $down
}

function Unregister-IslandHotkey {
  try { if ($script:hwndSource -and $script:hotkeyHook) { $script:hwndSource.RemoveHook($script:hotkeyHook) } } catch { }
  try { if ($script:hotkeyRegistered -and $script:hotkeyHwnd -ne [IntPtr]::Zero) { [void][W32]::UnregisterHotKey($script:hotkeyHwnd, $script:hotkeyId) } } catch { }
  $script:hotkeyRegistered = $false
  $script:hotkeyHwnd = [IntPtr]::Zero
  $script:hwndSource = $null
  $script:hotkeyHook = $null
  $script:activeHotkey = ''
  $script:hotkeyNextTry = 0
}

function Add-RecentLineRow($panel, $line) {
  $sp = New-Object System.Windows.Controls.StackPanel
  $sp.Orientation = 'Horizontal'
  $sp.Margin = '0,3,0,0'
  $dot = New-Object System.Windows.Shapes.Ellipse
  $dot.Width = 4; $dot.Height = 4; $dot.Fill = (Get-Brush '#0A84FF')
  $dot.Margin = '0,5,7,0'; $dot.VerticalAlignment = 'Top'
  [void]$sp.Children.Add($dot)
  $tb = New-Object System.Windows.Controls.TextBlock
  $tb.Text = [string]$line.text
  $tb.FontSize = 10.8
  $tb.Foreground = (Get-Brush (Get-IslandTextColor 'muted'))
  $tb.TextTrimming = 'CharacterEllipsis'
  $tb.MaxWidth = 300
  [void]$sp.Children.Add($tb)
  [void]$panel.Children.Add($sp)
}

function Add-SessionRow($panel, $sess) {
  $btn = New-Object System.Windows.Controls.Button
  try { $btn.Style = $win.FindResource('PillBtn') } catch { }
  $btn.Padding = '7,5'
  $btn.Margin = '0,2,0,0'
  $btn.HorizontalAlignment = 'Stretch'
  $btn.HorizontalContentAlignment = 'Stretch'
  $btn.VerticalContentAlignment = 'Center'
  $lightMode = [bool]$script:appliedLight
  $btn.Background = (Get-Brush $(if ($sess.selected) { '#3340A0FF' } elseif ($lightMode) { if ($sess.active) { '#18000000' } else { '#0A000000' } } elseif ($sess.active) { '#18FFFFFF' } else { '#0DFFFFFF' }))
  $btn.Tag = [string]$sess.id
  $btn.ToolTip = '点击固定此会话，并把 DSH 窗口切到前台'
  $g = New-Object System.Windows.Controls.Grid
  foreach ($w in @('Auto', '*', 'Auto')) {
    $c = New-Object System.Windows.Controls.ColumnDefinition
    if ($w -eq '*') { $c.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star) }
    else { $c.Width = [System.Windows.GridLength]::Auto }
    [void]$g.ColumnDefinitions.Add($c)
  }
  $dot = New-Object System.Windows.Shapes.Ellipse
  $dot.Width = 6; $dot.Height = 6
  $dot.Fill = (Get-Brush (Get-IslandStateColor $(if ($sess.paused) { '#FFD60A' } elseif ($sess.active) { '#30D158' } elseif ($lightMode) { '#AEAEB2' } else { '#636366' })))
  $dot.Margin = '0,0,7,0'; $dot.VerticalAlignment = 'Center'
  [void]$g.Children.Add($dot)
  $t = New-Object System.Windows.Controls.TextBlock
  $t.Text = [string]$sess.title
  $t.FontSize = 10.8
  $t.Foreground = (Get-Brush $(if ($sess.selected) { '#F5F5F7' } elseif ($lightMode) { '#1C1C1E' } else { '#D1D1D6' }))
  $t.TextTrimming = 'CharacterEllipsis'
  $t.VerticalAlignment = 'Center'
  [System.Windows.Controls.Grid]::SetColumn($t, 1)
  [void]$g.Children.Add($t)
  $st = New-Object System.Windows.Controls.TextBlock
  $st.Text = $(if ($sess.selected) { '已固定' } elseif ($sess.paused) { '已暂停' } elseif ($sess.active) { '运行中' } else { '空闲' })
  $st.FontSize = 9.2
  $st.Foreground = (Get-Brush (Get-IslandStateColor $(if ($sess.selected) { '#7FB8FF' } elseif ($sess.active) { '#30D158' } elseif ($lightMode) { '#8E8E93' } else { '#636366' })))
  $st.Margin = '7,0,0,0'; $st.VerticalAlignment = 'Center'
  [System.Windows.Controls.Grid]::SetColumn($st, 2)
  [void]$g.Children.Add($st)
  $g.Width = 310
  $btn.Content = $g
  $btn.Add_Click({
    param($sender, $e)
    try {
      Set-IslandSelectionMode 'pinned' ([string]$sender.Tag)
      Reset-IslandRender
      try { Update-Island } catch { }
      # 宿主没有「打开指定会话」的入口（导航归视图层），这里能做的就是把它带到前台。
      try { [void](Activate-DshWindow) } catch { }
    } catch { }
  })
  [void]$panel.Children.Add($btn)
}

function Get-IslandWaitSignature($s) {
  $sig = 'pick:' + $script:waitPick + ';'
  foreach ($c in @($s.waitingCards)) { $sig += ([string]$c.id + '#' + [string]$c.rev + ':' + [string]$c.kind + ':' + [string]$c.phase + ';') }
  return $sig
}

function Get-IslandShortText([string]$t) {
  if (-not $t) { return '' }
  $i = $t.IndexOf(' / ')
  if ($i -ge 0) { $t = $t.Substring($i + 3) }
  if ($t.Length -gt 28) { $t = $t.Substring(0, 28) + '…' }
  return $t
}
function Add-IslandCardRows($card) {
  # task-adjust / sleep-confirm 的正文就是 rows：不渲染出来，按钮就成了盲确认。
  $rows = @($card.rows)
  if ($rows.Count -eq 0) { return }
  # 真实投影里 task-adjust 用的是 add / edit / drop（见宿主 task-bodies.mjs）；update / remove 是旧数据兼容。
  $opText = @{ add = '增加'; edit = '修改'; update = '修改'; drop = '删除'; remove = '删除'; move = '移动' }
  foreach ($r in $rows) {
    $head = [string]$r.label
    if ($r.op) {
      $opLabel = [string]$opText[[string]$r.op]
      if (-not $opLabel) { $opLabel = [string]$r.op }
      $head = $opLabel + $(if ($r.section) { ' · ' + [string]$r.section } else { '' })
    }
    $body = $(if ($r.value) { [string]$r.value } else { [string]$r.after })
    # drop 行只有 key，没有正文；拿 key 当标识，否则整行只剩「删除」两个字。
    if (-not $body -and $r.key) { $body = [string]$r.key }
    if ($head) { $head = $head + $(if ($body) { '：' } else { '' }) }
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $head + $body
    $tb.FontSize = 10
    $tb.Foreground = (Get-Brush (Get-IslandTextColor 'secondary'))
    $tb.TextWrapping = 'Wrap'
    $tb.Margin = '0,0,0,3'
    [void]$WaitBody.Children.Add($tb)
  }
}

function Invoke-IslandCardAction($card, [string]$action, $answers, [string]$key) {
  $port = [int]$env:DSH_ISLAND_CONTROL_PORT
  if ($port -le 0 -or $port -gt 65535) { return @{ ok = $false; text = '控制服务未连接' } }
  $s = Get-Snapshot
  $sid = if ($card.sessionId) { [string]$card.sessionId } elseif ($s) { [string]$s.sessionId } else { '' }
  $payload = @{ sessionId = $sid; id = [string]$card.id; rev = [long]$card.rev; action = $action }
  if ($null -ne $answers) { $payload.answers = $answers }
  if ($key) { $payload.key = $key }
  try {
    $body = $payload | ConvertTo-Json -Compress -Depth 6
    $resp = Invoke-RestMethod -Uri ("http://127.0.0.1:$port/card-act") -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 10
    return @{ ok = [bool]($resp -and $resp.ok); text = $(if ($resp -and $resp.text) { [string]$resp.text } else { '' }) }
  } catch { return @{ ok = $false; text = $_.Exception.Message } }
}

function Send-IslandCardAnswer($card, $answers, [string]$okText) {
  $r = Invoke-IslandCardAction $card 'answer' $answers ''
  if ($r.ok) {
    Set-IslandStatus $okText
    # 这张卡的选中态已经用掉，清掉避免下次同名题误用。
    $prefix = [string]$card.id + '|' + [string]$card.rev + '|'
    foreach ($k in @($script:waitSel.Keys)) { if (([string]$k).StartsWith($prefix)) { $script:waitSel.Remove($k) } }
    $script:lastWaitSig = ''
    Schedule-IslandRefresh 600
  } else { Set-IslandStatus (Get-IslandShortText ([string]$r.text)) }
}

function Send-IslandCardAct($card, [string]$key) {
  $r = Invoke-IslandCardAction $card 'act' $null $key
  if ($r.ok) { Set-IslandStatus $(if ($r.text) { Get-IslandShortText ([string]$r.text) } else { '已执行' }); $script:lastWaitSig = ''; Schedule-IslandRefresh 600 }
  else { Set-IslandStatus (Get-IslandShortText ([string]$r.text)) }
}

function Submit-IslandWaitAnswer($card) {
  $answers = @{}
  foreach ($q in @($card.questions)) {
    $key = ([string]$card.id + '|' + [string]$card.rev + '|' + [string]$q.id)
    $raw = $script:waitSel[$key]
    if ([string]$q.type -eq 'multi') {
      $arr = @($raw | Where-Object { $_ })
      if ($arr.Count -eq 0) { if ($q.optional) { continue }; Set-IslandStatus '请先选完所有问题'; return }
      $answers[[string]$q.id] = [string[]]$arr
    } else {
      if (-not $raw) { if ($q.optional) { continue }; Set-IslandStatus '请先选完所有问题'; return }
      $answers[[string]$q.id] = [string]$raw
    }
  }
  if ($answers.Count -eq 0 -and @($card.questions | Where-Object { -not $_.optional }).Count -gt 0) { Set-IslandStatus '请先选完所有问题'; return }
  Send-IslandCardAnswer $card $answers '已提交回答'
}

function Invoke-IslandWaitClick($tag) {
  if (-not $tag) { return }
  if ([string]$tag.mode -eq 'pick') { $script:waitPick = [string]$tag.value; $script:lastWaitSig = ''; try { Update-Island } catch { }; return }
  if (-not $tag.card) { return }
  $card = $tag.card
  switch ([string]$tag.mode) {
    'option' {
      $key = ([string]$card.id + '|' + [string]$card.rev + '|' + [string]$tag.qid)
      if ([string]$tag.qtype -eq 'multi') {
        $cur = @()
        $raw = $script:waitSel[$key]
        if ($null -ne $raw) { $cur = @($raw | Where-Object { $_ }) }
        if ($cur -contains [string]$tag.value) { $script:waitSel[$key] = @($cur | Where-Object { $_ -ne [string]$tag.value }) }
        else { $script:waitSel[$key] = @($cur + [string]$tag.value) }
      } elseif ([bool]$tag.auto) {
        $script:waitSel[$key] = [string]$tag.value
        Submit-IslandWaitAnswer $card
        return
      } else {
        $script:waitSel[$key] = [string]$tag.value
      }
      $script:lastWaitSig = ''
      try { Update-Island } catch { }
    }
    'submit' { Submit-IslandWaitAnswer $card }
    'decision' { Send-IslandCardAnswer $card @{ decision = [string]$tag.value } '已确认' }
    'act' { Send-IslandCardAct $card ([string]$tag.key) }
  }
}

function New-IslandWaitButton([string]$label, [string]$kind, [object]$tag) {
  $btn = New-Object System.Windows.Controls.Button
  try { $btn.Style = $win.FindResource('PillBtn') } catch { }
  $btn.Content = $label
  $btn.FontSize = 10.5
  $btn.Padding = '9,4'
  $btn.Margin = '0,0,6,6'
  $ac = Get-IslandActionColors $kind
  $btn.Foreground = (Get-Brush $ac[0])
  $btn.Background = (Get-Brush $ac[1])
  $btn.Tag = $tag
  $btn.Add_Click({
    param($sender, $e)
    try { Invoke-IslandWaitClick $sender.Tag } catch { try { Set-IslandStatus ('操作失败: ' + $_.Exception.Message) } catch { } }
  })
  return $btn
}

function Update-WaitPanel($s) {
  $cards = @($s.waitingCards)
  $WaitBody.Children.Clear()
  $WaitHint.Text = ''
  if ($cards.Count -eq 0) { $WaitPanel.Visibility = 'Collapsed'; return }
  $WaitPanel.Visibility = 'Visible'
  # 只保留当前卡片上的选中态：卡片换版或被处理后，旧选项不能残留。
  $keep = @{}
  foreach ($c in $cards) { $keep[([string]$c.id + '|' + [string]$c.rev)] = $true }
  foreach ($k in @($script:waitSel.Keys)) {
    $p = ([string]$k).Split('|')
    if ($p.Count -ge 2 -and -not $keep.ContainsKey($p[0] + '|' + $p[1])) { $script:waitSel.Remove($k) }
  }
  # 多张卡时先给一条选择行：否则用户只能看到第一张。
  $card = $cards[0]
  if ($cards.Count -gt 1) {
    $pickKey = $null
    foreach ($c in $cards) { if (([string]$c.id + '|' + [string]$c.rev) -eq [string]$script:waitPick) { $pickKey = $script:waitPick; $card = $c } }
    if ($null -eq $pickKey) { $script:waitPick = [string]$card.id + '|' + [string]$card.rev }
    $pickRow = New-Object System.Windows.Controls.WrapPanel
    $pickRow.Margin = '0,0,0,6'
    foreach ($c in $cards) {
      $pickVal = [string]$c.id + '|' + [string]$c.rev
      $pickKind = $(if ($pickVal -eq [string]$script:waitPick) { 'focus' } else { 'wait' })
      $pickLabel = Get-IslandShortText ([string]$c.title)
      if (-not $pickLabel) { $pickLabel = [string]$c.kind }
      [void]$pickRow.Children.Add((New-IslandWaitButton $pickLabel $pickKind @{ mode = 'pick'; value = $pickVal }))
    }
    [void]$WaitBody.Children.Add($pickRow)
  }
  $WaitTitle.Text = $(if ($card.title) { [string]$card.title } else { '等你处理' })
  Set-Brush $WaitTitle 'Foreground' (Get-IslandStateColor '#FFD60A')
  $WaitSub.Text = [string]$card.subtitle
  $WaitSub.Visibility = $(if ($card.subtitle) { 'Visible' } else { 'Collapsed' })
  $moreHint = $(if ($cards.Count -gt 1) { '还有 ' + ($cards.Count - 1) + ' 张卡在等你' } else { '' })
  $WaitHint.Text = $moreHint
  if ([string]$card.phase -eq 'stopping') { $WaitHint.Text = $(if ($moreHint) { $moreHint + ' · ' } else { '' }) + '操作正在执行…'; return }
  if ($card.kind -eq 'question' -or $card.kind -eq 'task-ask') {
    $qs = @($card.questions)
    $hasText = $false
    foreach ($q in $qs) {
      if ($q.type -ne 'text') { continue }
      $hasText = $true
      if (-not $q.optional) { $WaitHint.Text = $(if ($moreHint) { $moreHint + ' · ' } else { '' }) + '这张卡要填文字，请到 DSH 里回答'; return }
    }
    $single = ($qs.Count -eq 1 -and $qs[0].type -eq 'single')
    foreach ($q in $qs) {
      if ($q.prompt) {
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = [string]$q.prompt
        $tb.FontSize = 10.5
        $tb.Foreground = (Get-Brush (Get-IslandTextColor 'secondary'))
        $tb.TextWrapping = 'Wrap'
        $tb.Margin = '0,0,0,4'
        [void]$WaitBody.Children.Add($tb)
      }
      if ($q.type -eq 'text') { continue }
      $wrap = New-Object System.Windows.Controls.WrapPanel
      $key = ([string]$card.id + '|' + [string]$card.rev + '|' + [string]$q.id)
      $sel = $script:waitSel[$key]
      foreach ($o in @($q.options)) {
        $isSel = if ([string]$q.type -eq 'multi') { @($sel) -contains [string]$o.value } else { [string]$sel -eq [string]$o.value }
        $b = New-IslandWaitButton ([string]$o.label) $(if ($isSel) { 'focus' } else { 'wait' }) @{ card = $card; mode = 'option'; qid = [string]$q.id; qtype = [string]$q.type; value = [string]$o.value; auto = $single }
        [void]$wrap.Children.Add($b)
      }
      [void]$WaitBody.Children.Add($wrap)
    }
    if (-not $single) { [void]$WaitBody.Children.Add((New-IslandWaitButton '提交回答' 'focus' @{ card = $card; mode = 'submit' })) }
    if ($hasText) { $WaitHint.Text = $(if ($moreHint) { $moreHint + ' · ' } else { '' }) + '文字题请到 DSH 里填写' }
    return
  }
  if ($card.kind -eq 'task-confirm') {
    if ($card.requiresHostShutdown) { $WaitHint.Text = $(if ($moreHint) { $moreHint + ' · ' } else { '' }) + '要改任务内容，请到 DSH 里操作'; return }
    [void]$WaitBody.Children.Add((New-IslandWaitButton '确认开始' 'focus' @{ card = $card; mode = 'decision'; value = 'confirm' }))
    $WaitHint.Text = $(if ($moreHint) { $moreHint + ' · ' } else { '' }) + '要改任务内容请到 DSH 里调整'
    return
  }
  if ($card.kind -eq 'task-adjust') {
    Add-IslandCardRows $card
    [void]$WaitBody.Children.Add((New-IslandWaitButton '应用修改' 'focus' @{ card = $card; mode = 'decision'; value = 'apply' }))
    [void]$WaitBody.Children.Add((New-IslandWaitButton '拒绝' 'stop' @{ card = $card; mode = 'decision'; value = 'reject' }))
    return
  }
  if ($card.kind -eq 'sleep-confirm') {
    Add-IslandCardRows $card
    [void]$WaitBody.Children.Add((New-IslandWaitButton '开始' 'focus' @{ card = $card; mode = 'decision'; value = 'start' }))
    return
  }
  $acts = @($card.actions)
  if ($acts.Count -eq 0) { $WaitHint.Text = '这张卡的按钮要填值或执行命令，请到 DSH 里操作'; return }
  foreach ($a in $acts) {
    $label = if ($a.label) { [string]$a.label } else { [string]$a.id }
    [void]$WaitBody.Children.Add((New-IslandWaitButton $label 'wait' @{ card = $card; mode = 'act'; key = [string]$a.id }))
  }
}

function Set-ExpandVisibility([bool]$on) {
  try {
    $P = [System.Windows.UIElement]::OpacityProperty
    if ($on) {
      $script:expandAnimating = $true
      try { if ($script:expandHideTimer) { $script:expandHideTimer.Stop() } } catch { }
      if ($Expand.Visibility -ne 'Visible') { $Expand.Opacity = 0; $Expand.Visibility = 'Visible' }
      $a = New-Object System.Windows.Media.Animation.DoubleAnimation
      $a.To = 1.0; $a.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(160))
      $Expand.BeginAnimation($P, $a)
      if (-not $script:expandSettleTimer) {
        $script:expandSettleTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:expandSettleTimer.Interval = [TimeSpan]::FromMilliseconds(200)
        $script:expandSettleTimer.Add_Tick({ try { $script:expandSettleTimer.Stop() } catch { }; $script:expandAnimating = $false; try { Center-Horizontal } catch { } })
      }
      $script:expandSettleTimer.Stop(); $script:expandSettleTimer.Start()
    } else {
      if ($Expand.Visibility -ne 'Visible') { $script:expandAnimating = $false; return }
      $a = New-Object System.Windows.Media.Animation.DoubleAnimation
      $a.To = 0.0; $a.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(130))
      $Expand.BeginAnimation($P, $a)
      if (-not $script:expandHideTimer) {
        $script:expandHideTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:expandHideTimer.Interval = [TimeSpan]::FromMilliseconds(145)
        $script:expandHideTimer.Add_Tick({
          try { $script:expandHideTimer.Stop() } catch { }
          $script:expandAnimating = $false
          try { if ($Expand.Visibility -eq 'Visible' -and [double]$Expand.Opacity -lt 0.5) { $Expand.Visibility = 'Collapsed'; $Expand.Opacity = 0; Center-Soon } } catch { }
        })
      }
      $script:expandHideTimer.Stop(); $script:expandHideTimer.Start()
    }
  } catch { try { $Expand.Visibility = $(if ($on) { 'Visible' } else { 'Collapsed' }) } catch { } }
}

function Update-BackgroundVisibility([bool]$previewNow) {
  if ($script:fullscreenHidden) { return }
  $cfg = $script:islandSettings
  if ($script:manualHidden) {
    if (-not $script:islandHidden) {
      $script:islandHidden = $true
      Hide-IslandWindow
      try { [CacheSignal]::Stop() } catch { }
      try { $timer.Stop() } catch { }
      try { if ($script:hiddenPollTimer) { $script:hiddenPollTimer.Stop() } } catch { }
    }
    return
  }
  if ($cfg.backgroundOnly) {
    $hDsh = Get-DshHwnd
    $fgNow = Test-DshInForeground $hDsh
    if ($fgNow -and -not $previewNow) {
      if (-not $script:islandHidden) {
        $script:islandHidden = $true
        Hide-IslandWindow
        try { [CacheSignal]::Stop() } catch { }
        try { $timer.Stop() } catch { }
        # 主定时器停掉了。WinEvent 只覆盖「前台窗口切换」，而用户在设置里关掉
        # 「仅在后台显示」这类纯配置变化不会产生任何窗口事件 —— 没有这条兜底轮询，
        # 岛会一直藏着直到进程重启。8 秒一次，隐藏态下 Update-Island 只做设置读取。
        try { if ($script:hiddenPollTimer) { $script:hiddenPollTimer.Start() } } catch { }
      }
    } elseif ($script:islandHidden) {
      $script:islandHidden = $false; Show-IslandWindow
      try { if ($script:hiddenPollTimer) { $script:hiddenPollTimer.Stop() } } catch { }
      try { if ($env:DSH_ISLAND_NO_TIMER -ne '1') { $timer.Start() } } catch { }
    }
  } elseif ($script:islandHidden) {
    $script:islandHidden = $false; Show-IslandWindow
  }
}
function Set-IslandManualHidden([bool]$on) {
  $script:manualHidden = $on
  # 手动隐藏会把主定时器一起停掉，Update-Island 里那段菜单同步就再也不会跑；
  # 文案必须在这里改，否则右键菜单一直显示「隐藏灵动岛」，像是点不动。
  $hideText = $(if ($on) { '显示灵动岛' } else { '隐藏灵动岛' })
  try { if ($script:miHide) { $script:miHide.Header = $hideText } } catch { }
  try { if ($script:trayShow) { $script:trayShow.Text = $hideText } } catch { }
  if ($on) { Update-BackgroundVisibility $false; try { Update-IslandTray $script:trayColor '' $true } catch { }; return }
  $script:previewUntil = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 5000
  # 全屏隐藏与手动隐藏是两套状态：全屏期间点过「隐藏」时 islandHidden 仍是 false，
  # 窗口却已被 Hide-IslandWindow 移到屏幕外；只按 islandHidden 判断就会「显示」不回来。
  # 因此这里清掉全屏标志并一律 Show（Show-IslandWindow 内部只在 hiddenLeft 非空时复位位置）。
  $script:fullscreenHidden = $false
  $script:islandHidden = $false
  Show-IslandWindow
  try { if ($script:hiddenPollTimer) { $script:hiddenPollTimer.Stop() } } catch { }
  try { if ($env:DSH_ISLAND_NO_TIMER -ne '1') { $timer.Start() } } catch { }
  try { Update-IslandTray $script:trayColor '' $false } catch { }
  try { Update-Island } catch { }
}

function Update-Island {
  if ($script:locked) { return }
  # 主题必须在算状态色之前刷新：否则切换那一帧会先用旧配色画一遍（浅→深时状态色仍是浅色映射值）。
  if ($script:themeDirty) { $script:themeDirty = $false; try { Apply-IslandTheme } catch { } }
  $cfg = Read-IslandSettings
  Apply-IslandSkin ([bool]$cfg.transparent)
  [void](Apply-IslandClickThrough ([bool]$cfg.clickThrough))
  # 菜单的勾选与文案跟随当前状态：否则点了「鼠标穿透」「切换主题」之后看不出当前值。
  try {
    $pen = [bool]$cfg.clickThrough
    if ($script:miPen -and ([bool]$script:miPen.IsChecked -ne $pen)) { $script:miPen.IsChecked = $pen }
    if ($script:trayPen -and ([bool]$script:trayPen.Checked -ne $pen)) { $script:trayPen.Checked = $pen }
    $themeText = '主题：' + $(switch ($script:themeMode) { 'auto' { '自动' } 'light' { '浅色' } default { '深色' } })
    if ($script:miTheme -and ([string]$script:miTheme.Header -ne $themeText)) { $script:miTheme.Header = $themeText }
    if ($script:trayTheme -and ([string]$script:trayTheme.Text -ne $themeText)) { $script:trayTheme.Text = $themeText }
    $hideText = $(if ($script:manualHidden) { '显示灵动岛' } else { '隐藏灵动岛' })
    if ($script:miHide -and ([string]$script:miHide.Header -ne $hideText)) { $script:miHide.Header = $hideText }
    if ($script:trayShow -and ([string]$script:trayShow.Text -ne $hideText)) { $script:trayShow.Text = $hideText }
  } catch { }
  if ($script:hotkeySpec -ne [string]$cfg.hotkey) {
    # 设置里的快捷键变了：先注销旧注册，紧跟的 retry 分支会按新组合重试（失败则回退内置候选）。
    try { Unregister-IslandHotkey } catch { }
    $script:hotkeySpec = [string]$cfg.hotkey
  }
  if (-not $script:hotkeyRegistered -and ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() -ge $script:hotkeyNextTry)) {
    try {
      $hHot = [System.Windows.Interop.WindowInteropHelper]::new($win).Handle
      if ($hHot -ne [IntPtr]::Zero) { Register-IslandHotkey $hHot }
    } catch { Write-IslandDebug ('hotkey retry: ' + $_.Exception.Message) }
  }
  if ($cfg.mtime -ne $script:islandSettings.mtime) {
    if ($cfg.transparent -ne $script:islandSettings.transparent) { $script:previewUntil = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 5000 }
    $script:islandSettings = $cfg
  }
  $previewNow = ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() -lt $script:previewUntil)
  if (-not $cfg.enabled) {
    try { $timer.Stop(); [CacheSignal]::Stop(); $win.Close() } catch { }
    return
  }
  Update-BackgroundVisibility $previewNow
  if ($script:islandHidden) { return }
  $fsNow = Test-IslandFullscreenForeground
  if ($fsNow -and -not $script:manualHidden -and -not $script:pinned) {
    if (-not $script:fullscreenHidden) {
      $script:fullscreenHidden = $true
      Hide-IslandWindow
      try { [CacheSignal]::Stop() } catch { }
      try { $timer.Stop() } catch { }
      try { if ($script:fullscreenPollTimer) { $script:fullscreenPollTimer.Start() } } catch { }
    }
    return
  }
  if (-not $fsNow -and $script:fullscreenHidden) { Restore-IslandFromFullscreen }
  $s = Get-Snapshot
  if (-not $s) { $PrimaryText.Text = '(读不到会话)'; return }
  # 尺寸归位到岛自己的设置（settings.json 的 scale）；改完立即生效，不必等第 8 个 tick。
  $wantScale = [double]$cfg.scale
  if ([Math]::Abs($ScaleTf.ScaleX - $wantScale) -gt 0.001) { $ScaleTf.ScaleX = $wantScale; $ScaleTf.ScaleY = $wantScale; Center-Soon }
  if ($env:DSH_ISLAND_NO_WATCH -ne '1') {
    try {
      if ($s.idle -and -not $s.paused -and -not $s.waiting.kind) { [CacheSignal]::Stop() }
      elseif ($script:lastPath) {
        $target = [System.IO.Path]::GetFileName($script:lastPath)
        if (-not [CacheSignal]::IsRunning()) { [CacheSignal]::Start($CacheDir, $target, $win.Dispatcher, [Action]{ Update-Island }) }
        else { [CacheSignal]::SetTarget($target) }
      }
    } catch { }
  }
  $now = Get-Date
  $clock = $now.ToString('HH:mm')
  $date = $now.ToString('M月d日 dddd', [Globalization.CultureInfo]::GetCultureInfo('zh-CN'))
  $paused = [bool]$s.paused
  $hasTask = [bool]$s.hasTask
  $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $contextPct = [double]$s.contextPct
  $contextColor = ''
  if ($contextPct -ge 85) { $contextColor = '#FF453A' }
  elseif ($contextPct -ge 70) { $contextColor = '#FFD60A' }
  $currentSessionId = [string]$s.sessionId
  $completion = Get-IslandCompletionState -PreviousActive $script:prevTaskActive -PreviousDone $script:prevTaskDone -PreviousTotal $script:prevTaskTotal -CurrentActive $hasTask -CurrentDone ([int]$s.done) -CurrentTotal ([int]$s.total) -Paused $paused -NowMs $nowMs -Until $script:completionUntil -PreviousSessionId ([string]$script:prevTaskSessionId) -CurrentSessionId $currentSessionId
  $script:completionUntil = [long]$completion.CompletionUntil
  $showCompletion = [bool]$completion.Show
  $script:prevTaskActive = $hasTask
  $script:prevTaskDone = [int]$s.done
  $script:prevTaskTotal = [int]$s.total
  $script:prevTaskSessionId = $currentSessionId
  $elapsed = ''
  if ($s.turnStartedAt -gt 0) {
    $elapsed = Format-Elapsed ([double]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()) - [double]$s.turnStartedAt)
  }
  $uiColor = $s.color
  if ($showCompletion) {
    $uiColor = '#30D158'; $header = '已完成'
    $primary = '✓ 任务完成'
    $secondary = $(if ($s.task) { $s.task } else { '目标已全部完成' })
    $right = '完成'
  } elseif ($paused) {
    $uiColor = '#FFD60A'; $header = '已暂停'
    $primary = '已暂停'
    $secondary = $(if ($s.task) { $s.task + ' · 已用 ' + $elapsed } else { '任务已暂停' })
    $right = '暂停'
  } elseif ($s.waiting.kind) {
    # 投影里已有信号表明它在等你：紧凑态直接显示诉求，别让时钟盖过去。
    $uiColor = '#FFD60A'; $header = $s.waiting.text
    $primary = $s.waiting.text
    $secondary = $(if ($s.sessionTitle) { $s.sessionTitle } else { '需要你处理' })
    $right = $(if ([int]$s.waiting.count -gt 1) { [string][int]$s.waiting.count } else { '' })
  } elseif ($s.idle) {
    $uiColor = '#64D2FF'; $header = '空闲'
    $primary = $clock
    $secondary = $date
    $right = ''
  } else {
    $header = $s.state
    $primary = $(if ($s.narr) { $s.narr } else { $s.state })
    $secondary = $(if ($hasTask) { $s.task + ' · 已用 ' + $elapsed } else { '正在处理' })
    $right = $(if ($hasTask -and $s.pct) { $s.pct } else { $elapsed })
  }
  if ($script:islandSettings.completionPulse -ne $false) {
    if ($showCompletion -and -not $script:pulseActive) {
      $script:pulseActive = $true
      try {
        $pulse = New-Object System.Windows.Media.Animation.DoubleAnimation
        $pulse.From = 0.25; $pulse.To = 1.0
        $pulse.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(400))
        $pulse.AutoReverse = $true
        $pulse.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::new([TimeSpan]::FromSeconds(3))
        $AccentDot.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $pulse)
      } catch { }
    } elseif (-not $showCompletion -and $script:pulseActive) {
      $script:pulseActive = $false
      try { $AccentDot.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null); $AccentDot.Opacity = 0.92 } catch { }
    }
  }
  # 托盘图标始终用原始亮色（任务栏多为深色底）；岛内文字与圆点用按主题映射后的颜色。
  $uiColorRaw = $uiColor
  $uiColor = Get-IslandStateColor $uiColor
  if ($contextColor) { $contextColor = Get-IslandStateColor $contextColor }
  Update-IslandTray $uiColorRaw $header ([bool]$script:manualHidden)
  $linesSig = ''
  foreach ($l in @($s.recentLines)) { $linesSig += ([string]$l.text + ';') }
  $sessionsSig = ''
  foreach ($ss in @($s.sessionList)) { $sessionsSig += ($ss.id + ':' + [int]$ss.active + ':' + [int]$ss.paused + ':' + [int]$ss.selected + ':' + $ss.title + ';') }
  $sessionsSig += ('|' + $s.sessionCount + '|' + $s.activeCount + '|' + [int]$s.sessionPinned)
  $listSig = ($linesSig + '|' + $s.current + '|' + $hasTask + '|' + $sessionsSig)
  $badge = ''
  if ([int]$s.activeCount -gt 1) { $badge = '+' + ([int]$s.activeCount - 1) }
  $compactSig = ($primary + '|' + $uiColor + '|' + $header + '|' + $paused + '|' + $hasTask + '|' + $s.ratio + '|' + $s.task + '|' + $badge + '|' + $contextColor + '|' + [int]$showCompletion)
  # 状态提示（打断/暂停反馈）也要参与紧凑态签名：按钮点完岛会立刻收起，
  # 提示只有画在紧凑态的第二行才看得见。
  $compactSig += ('|' + $(if ($nowMs -lt $script:flashUntil) { [string]$script:flashText } else { '' }))
  $compactSig += ('|' + $s.waiting.kind + '|' + [int]$s.waiting.count)
  $waitSig = Get-IslandWaitSignature $s
  $expandSig = ($s.task + '|' + $s.total + '|' + $s.done + '|' + $s.current + '|' + $s.today.turns + '|' + $s.today.toolCalls + '|' + $s.today.tokens + '|' + $s.today.wallMs + '|' + $s.contextPct + '|' + $s.contextText + '|' + $s.stepNow + '|' + $s.modelShort + '|' + $s.sessionTitle + '|' + $clock + '|' + $date + '|' + $paused + '|' + $hasTask + '|' + $sessionsSig + '|' + $s.waiting.kind + '|' + $waitSig + '|' + $(if ($nowMs -lt $script:flashUntil) { [string]$script:flashText } else { '' }))
  $compactChanged = ($compactSig -ne $script:lastCompactSig)
  $script:lastCompactSig = $compactSig
  # 新的等待卡出现时自动展开并固定；卡被回答/消失后只收回自己展开的那一次。
  $waitCardKey = (@($s.waitingCards) | ForEach-Object { [string]$_.id + '#' + [string]$_.rev }) -join ';'
  if ($waitCardKey -ne $script:waitCardKey) {
    $script:waitCardKey = $waitCardKey
    if ($waitCardKey -and -not $script:pinned -and -not $script:manualHidden -and -not $script:islandHidden) {
      $script:pinned = $true
      $script:autoExpandedWait = $true
      try { $BtnCollapse.Visibility = 'Visible' } catch { }
      try { $hover.Stop() } catch { }
      Set-ExpandVisibility $true
      $CompactRow.Visibility = 'Collapsed'
      $script:lastExpandRenderedSig = ''
      $script:lastWaitSig = ''
      try { Center-Soon } catch { }
    } elseif (-not $waitCardKey -and $script:autoExpandedWait) {
      $script:autoExpandedWait = $false
      Collapse-Island
    }
  }
  $expandVisible = ($Expand.Visibility -eq 'Visible') -or $script:pinned
  $expandNeeds = $expandVisible -and ($expandSig -ne $script:lastExpandRenderedSig)
  $rebuildLists = $expandVisible -and ($listSig -ne $script:lastListSig)
  $waitNeeds = $expandVisible -and ($waitSig -ne $script:lastWaitSig)
  $flashActive = ($nowMs -lt $script:flashUntil) -and [bool]$script:flashText
  $secondaryShown = $(if ($flashActive) { [string]$script:flashText } else { $secondary })
  if (-not $compactChanged -and -not $expandNeeds -and -not $rebuildLists -and -not $waitNeeds) {
    if ($PrimaryText.Text -ne $primary) { $PrimaryText.Text = $primary }
    if ($SecondaryText.Text -ne $secondaryShown) { $SecondaryText.Text = $secondaryShown }
    if ($RightText.Text -ne $right) { $RightText.Text = $right }
    return
  }
  if ($compactChanged) {
    $PrimaryText.Text = $primary
    $SecondaryText.Text = $secondaryShown
    $RightText.Text = $right
    $HeaderTitle.Text = $header
    Set-Brush $PrimaryText 'Foreground' (Get-IslandTextColor 'primary')
    if ($flashActive) { Set-Brush $SecondaryText 'Foreground' (Get-IslandTextColor 'primary') }
    else { Set-Brush $SecondaryText 'Foreground' (Get-IslandTextColor 'secondary') }
    Set-Brush $RightText 'Foreground' $uiColor
    Set-Brush $HeaderDot 'Fill' $uiColor
    Set-Brush $HeaderTitle 'Foreground' $uiColor
    $ringColor = $(if ($contextColor) { $contextColor } else { $uiColor })
    Set-Brush $AccentDot 'Fill' $ringColor
    Set-Brush $RingFg 'Stroke' $ringColor
    Set-Brush $Whale 'Fill' $(if ($paused) { (Get-IslandTextColor 'secondary') } else { (Get-IslandTextColor 'primary') })
    if ($badge) { $SessionBadgeText.Text = $badge; $SessionBadge.ToolTip = ('共 ' + $s.activeCount + ' 个活跃会话'); $SessionBadge.Visibility = 'Visible' }
    else { $SessionBadge.Visibility = 'Collapsed' }
    $RingTrack.Visibility = $(if ($hasTask) { 'Visible' } else { 'Collapsed' })
    $RingFg.Visibility = $(if ($hasTask) { 'Visible' } else { 'Collapsed' })
    if ($contextColor) { $AccentDot.Visibility = 'Visible' }
    else { $AccentDot.Visibility = $(if ($hasTask) { 'Collapsed' } else { 'Visible' }) }
    $ringLen = 51.8
    $a = [math]::Max(0.0, [math]::Min(1.0, [double]$s.ratio)) * $ringLen
    $av = $a.ToString('0.###', [Globalization.CultureInfo]::InvariantCulture)
    try { $RingFg.StrokeDashArray = [Windows.Media.DoubleCollection]::Parse($av + ',' + $ringLen) } catch { }
  }
  if ($expandNeeds -or $rebuildLists) {
    $HeaderRight.Text = $(if ($script:flashText -and $nowMs -lt $script:flashUntil) { $script:flashText } elseif ($s.waiting.kind) { $s.waiting.text } elseif ($s.idle) { 'DeepSeek Island' } else { $s.task })
    $HeaderRight.Foreground = (Get-Brush (Get-IslandTextColor 'faint'))
    $SessionListWrap.Visibility = $(if (@($s.sessionList).Count -gt 1 -or $s.sessionPinned) { 'Visible' } else { 'Collapsed' })
    $BtnFollow.Visibility = $(if ($s.sessionPinned) { 'Visible' } else { 'Collapsed' })
    $waitingNow = [bool]$s.waiting.kind
    # 有等待卡时用 WaitPanel 顶掉 ActivePanel；没有卡（userQuestions/inbox/actionCards）才沿用 ActivePanel 的等待态渲染。
    $showWaitPanel = $waitingNow -and (@($s.waitingCards).Count -gt 0)
    $IdlePanel.Visibility = $(if ($s.idle -and -not $paused -and -not $waitingNow) { 'Visible' } else { 'Collapsed' })
    $ActivePanel.Visibility = $(if ($showWaitPanel -or ($s.idle -and -not $paused -and -not $waitingNow)) { 'Collapsed' } else { 'Visible' })
    $IdleClock.Text = $clock
    $IdleDate.Text = $date
    $IdleTurns.Text = [string]$s.today.turns
    $IdleTools.Text = [string]$s.today.toolCalls
    $IdleTokens.Text = Format-TokenCount ([double]$s.today.tokens)
    $IdleTime.Text = Format-Wall ([double]$s.today.wallMs)
    $SessionTitle.Text = $(if ($s.sessionTitle) { $s.sessionTitle } else { '当前会话' })
    $CurrentStep.Text = $(if ($s.current) { '下一步 · ' + $s.current } else { $s.narr })
    if ($rebuildLists) {
      $RecentLines.Children.Clear()
      foreach ($l in @($s.recentLines)) { Add-RecentLineRow $RecentLines $l }
      $SessionList.Children.Clear()
      foreach ($ss in @($s.sessionList)) { Add-SessionRow $SessionList $ss }
      $script:lastListSig = $listSig
    }
    $ContextText.Text = ('' + $s.contextPct + '%')
    $ContextLabel.Text = $(if ($s.contextText) { '上下文 ' + $s.contextText } else { '上下文' })
    if ($contextColor) { Set-Brush $ContextText 'Foreground' $contextColor; Set-Brush $ContextLabel 'Foreground' $contextColor }
    else { Set-Brush $ContextText 'Foreground' (Get-IslandTextColor 'primary'); Set-Brush $ContextLabel 'Foreground' (Get-IslandTextColor 'faint') }
    $StepText.Text = [string]$s.stepNow
    $ModelText.Text = $(if ($s.modelShort) { $s.modelShort } else { '--' })
    $rate = ''
    if ($s.today.wallMs -gt 0) { $rpm = [double]$s.today.tokens / ([double]$s.today.wallMs / 60000.0); $rate = (Format-TokenCount $rpm) + '/分' }
    $InfoText.Text = ('本轮 ' + $(if ($elapsed) { $elapsed } else { '0:00' }) + ' · ' + $(if ($rate) { $rate } else { '—' }) + ' · 剩余 ' + (100 - [int]$s.contextPct) + '%')
    $BtnPause.Visibility = $(if (-not $s.idle -or $paused) { 'Visible' } else { 'Collapsed' })
    $BtnStop.Visibility = $(if (-not $s.idle -or $paused) { 'Visible' } else { 'Collapsed' })
    if ($paused) { $BtnPause.Content = '▶ 继续'; $ac = Get-IslandActionColors 'resume'; Set-Brush $BtnPause 'Foreground' $ac[0]; Set-Brush $BtnPause 'Background' $ac[1] }
    else { $BtnPause.Content = '⏸ 暂停'; $ac = Get-IslandActionColors 'pause'; Set-Brush $BtnPause 'Foreground' $ac[0]; Set-Brush $BtnPause 'Background' $ac[1] }
    $script:lastExpandRenderedSig = $expandSig
  }
  if ($waitNeeds) {
    Update-WaitPanel $s
    $script:lastWaitSig = $waitSig
  }
}

$script:pinned = $false
function Collapse-Island {
  $script:pinned = $false
  $script:autoExpandedWait = $false
  try { $hover.Stop() } catch { }
  try { $BtnCollapse.Visibility = 'Collapsed' } catch { }
  Set-ExpandVisibility $false
  $CompactRow.Visibility = 'Visible'
  Center-Soon
}
$script:anchorCx = $null
$script:refreshTimer = $null
function Reset-IslandRender {
  $script:lastCompactSig = ''
  $script:lastExpandRenderedSig = ''
  $script:lastListSig = ''
  $script:lastWaitSig = ''
  # 暂停/手动刷新后不应把上一轮的完成状态带回来。
  $script:prevTaskActive = $false
  $script:prevTaskDone = 0
  $script:prevTaskTotal = 0
  $script:prevTaskSessionId = ''
  $script:completionUntil = [long]0
  $script:appliedLight = $null
  $script:themeDirty = $true
}
function Schedule-IslandRefresh([int]$ms) {
  try {
    if ($null -eq $script:refreshTimer) {
      $script:refreshTimer = New-Object System.Windows.Threading.DispatcherTimer
      $script:refreshTimer.Add_Tick({
        param($sender, $e)
        $sender.Stop()
        Reset-IslandRender
        try { Update-Island } catch { }
      })
    }
    $script:refreshTimer.Interval = [TimeSpan]::FromMilliseconds($ms)
    $script:refreshTimer.Stop()
    $script:refreshTimer.Start()
  } catch { }
}

$script:dragStart = $null
$script:dragMoved = $false
function Attach-IslandDrag($el) {
  if ($null -eq $el) { return }
  $el.Add_MouseLeftButtonDown({ param($s, $e) $script:dragStart = [System.Windows.Input.Mouse]::GetPosition($win); $script:dragMoved = $false })
  $el.Add_MouseMove({ param($s, $e)
    if (($e.LeftButton -ne [System.Windows.Input.MouseButtonState]::Pressed) -or ($null -eq $script:dragStart)) { return }
    $p = [System.Windows.Input.Mouse]::GetPosition($win)
    if ($script:dragMoved -or (([math]::Abs($p.X - $script:dragStart.X) -le 4) -and ([math]::Abs($p.Y - $script:dragStart.Y) -le 4))) { return }
    try { $hover.Stop() } catch { }
    $script:dragMoved = $true
    try { $win.DragMove() } catch { }
    try {
      $script:anchorCx = $win.Left + (Get-WinWidthDip) / 2
      Clamp-IslandToScreen
      [void](Save-IslandPosition $win.Left $win.Top)
    } catch { }
  })
  $el.Add_MouseLeftButtonUp({ param($s, $e) $script:dragStart = $null })
}
Attach-IslandDrag $CompactRow
Attach-IslandDrag $HeaderDrag
# 单击只切换展开/固定；移动超过 4px 才算拖动，拖动后不触发单击。
$CompactRow.Add_MouseLeftButtonUp({
  param($s, $e)
  if ($script:dragMoved) { $script:dragMoved = $false; $e.Handled = $true; return }
  try {
    $script:pinned = -not $script:pinned
    $BtnCollapse.Visibility = $(if ($script:pinned) { 'Visible' } else { 'Collapsed' })
    if ($script:pinned) {
      $hover.Stop()
      Set-ExpandVisibility $true; $CompactRow.Visibility = 'Collapsed'
      $script:lastExpandRenderedSig = ''
      try { Update-Island } catch { }
      try { [void]$win.Focus(); [void]$BtnCollapse.Focus() } catch { }
    } else {
      Set-ExpandVisibility $false; $CompactRow.Visibility = 'Visible'
    }
    Center-Soon
    $e.Handled = $true
  } catch { }
})
$hover = New-Object System.Windows.Threading.DispatcherTimer
$hover.Interval = [TimeSpan]::FromMilliseconds(450)
$hover.Add_Tick({ $hover.Stop(); Set-ExpandVisibility $true; $CompactRow.Visibility = 'Collapsed'; $script:lastExpandRenderedSig = ''; Center-Soon; try { Update-Island } catch { } })
# 收起留 320ms 宽限：鼠标掠过边缘（或去点右键菜单）时不会瞬间把面板收掉。
$hoverOut = New-Object System.Windows.Threading.DispatcherTimer
$hoverOut.Interval = [TimeSpan]::FromMilliseconds(320)
$hoverOut.Add_Tick({ $hoverOut.Stop(); if (-not $script:pinned) { Set-ExpandVisibility $false; $CompactRow.Visibility = 'Visible'; Center-Soon } })
$Root.Add_MouseEnter({ $hoverOut.Stop(); if (-not $script:pinned) { $hover.Start() } })
$Root.Add_MouseLeave({ $hover.Stop(); if (-not $script:pinned) { $hoverOut.Stop(); $hoverOut.Start() } })

$BtnPause.Add_Click({
  try {
    $s = Get-Snapshot
    $isPaused = [bool]($s -and $s.paused)
    $op = if ($isPaused) { 'resume' } else { 'pause' }
    $rev = if ($s -and $null -ne $s.rev) { [long]$s.rev } else { -1 }
    $script:pauseErrorText = ''
    $r = Invoke-IslandTaskControl $op $rev
    if ($r -eq 'ok') {
      Set-IslandStatus $(if ($isPaused) { '已恢复' } else { '已暂停' })
    } elseif ($r -eq 'stale') {
      Set-IslandStatus '任务状态已变化，请刷新再试'
    } elseif ($r -eq 'denied') {
      Set-IslandStatus $(if ($script:pauseErrorText) { $script:pauseErrorText } else { '宿主拒绝了这次暂停' })
    } elseif ($r -eq 'legacy') {
      # 只有旧宿主（没有 commands 服务）才退回「找宿主按钮」的老路。
      $names = if ($isPaused) { @('继续', '恢复', 'resume') } else { @('暂停') }
      $hit = try { Invoke-DshButton $names } catch { $null }
      if ($hit) { Set-IslandStatus ('已点 ' + $hit) }
      else { Set-IslandStatus $(if ($script:pauseErrorText) { $script:pauseErrorText } else { '暂停失败: 宿主没有任务控制接口' }) }
    } else {
      Set-IslandStatus $(if ($script:pauseErrorText) { $script:pauseErrorText } else { '暂停失败: 控制服务没响应' })
    }
    Schedule-IslandRefresh 700
  } catch { Set-IslandStatus ('暂停失败: ' + $_.Exception.Message) }
  try { Collapse-Island } catch { }
})

$BtnStop.Add_Click({
  try {
    $abort = Invoke-IslandAbort
    if ($abort -eq 'ok') { Set-IslandStatus '已打断（自控）' }
    elseif ($abort -eq 'idle') { Set-IslandStatus '当前没有在跑的回复' }
    else { Set-IslandStatus (Stop-DshGeneration) }
    Schedule-IslandRefresh 700
  } catch { Set-IslandStatus ('打断失败: ' + $_.Exception.Message) }
  try { Collapse-Island } catch { }
})

$BtnFocus.Add_Click({
  try { [void](Activate-DshWindow) } catch { }
  try { Collapse-Island } catch { }
})
$BtnFocusIdle.Add_Click({
  try { [void](Activate-DshWindow) } catch { }
  try { Collapse-Island } catch { }
})
$BtnCollapse.Add_Click({
  try { Collapse-Island } catch { }
})
$BtnFollow.Add_Click({
  try {
    Set-IslandSelectionMode 'auto' ''
    Reset-IslandRender
    try { Update-Island } catch { }
  } catch { }
})
$SessionBadge.Add_MouseLeftButtonUp({
  param($sender, $e)
  try {
    if (-not $script:pinned) {
      $script:pinned = $true
      $BtnCollapse.Visibility = 'Visible'
      Set-ExpandVisibility $true; $CompactRow.Visibility = 'Collapsed'
      $SessionListWrap.Visibility = 'Visible'
      $script:lastExpandRenderedSig = ''
      try { Update-Island } catch { }
      Center-Soon
    }
    $e.Handled = $true
  } catch { }
})

function Invoke-IslandQuit {
  # 「退出」必须先停用再关窗：控制服务 watchdog 每几秒看一次 settings.enabled，
  # 只关窗会被当成崩溃重新拉起来，退出形同虚设。
  $disabled = $false
  try { $disabled = [bool](Save-IslandSettingsPatch @{ enabled = $false }) } catch { }
  try { $script:islandSettings.enabled = $false } catch { }
  try {
    $port = [int]$env:DSH_ISLAND_CONTROL_PORT
    if ($port -gt 0 -and $port -le 65535) {
      # /stop 会顺手杀掉本进程，所以放最后，成功就不再依赖关窗。
      Invoke-RestMethod -Uri ("http://127.0.0.1:$port/stop") -Method Post -ContentType 'application/json' -Body '{}' -TimeoutSec 2 | Out-Null
      return
    }
  } catch { Write-IslandDebug ('quit: ' + $_.Exception.Message) }
  if (-not $disabled) { Write-IslandDebug 'quit: settings were not persisted' }
  try { $win.Close() } catch { }
}

$script:islandMenu = New-Object System.Windows.Controls.ContextMenu
function Add-IslandMenuItem([string]$text) { $mi = New-Object System.Windows.Controls.MenuItem; $mi.Header = $text; [void]$script:islandMenu.Items.Add($mi); return $mi }
$miExpand = Add-IslandMenuItem '展开/收起'
$miExpand.Add_Click({ try { if ($script:pinned) { Collapse-Island } else { $script:pinned = $true; $BtnCollapse.Visibility = 'Visible'; Set-ExpandVisibility $true; $CompactRow.Visibility = 'Collapsed'; $script:lastExpandRenderedSig = ''; try { Update-Island } catch { }; Center-Soon } } catch { } })
$miPen = Add-IslandMenuItem '鼠标穿透'
$miPen.IsCheckable = $true
$miPen.Add_Click({ try { Toggle-IslandClickThrough } catch { } })
$miHide = Add-IslandMenuItem '隐藏灵动岛'
$miHide.Add_Click({ try { Set-IslandManualHidden (-not $script:manualHidden) } catch { } })
$miTheme = Add-IslandMenuItem '主题：自动'
$miTheme.Add_Click({ try {
  $script:themeMode = switch ($script:themeMode) { 'auto' { 'light' } 'light' { 'dark' } default { 'auto' } }
  $script:appliedLight = $null
  Apply-IslandTheme
  $miTheme.Header = '主题：' + $(switch ($script:themeMode) { 'auto' { '自动' } 'light' { '浅色' } default { '深色' } })
} catch { } })
$miReset = Add-IslandMenuItem '复位位置'
$miReset.Add_Click({ try { Reset-IslandPosition } catch { } })
$miDiag = Add-IslandMenuItem '复制诊断信息'
$miDiag.Add_Click({ try { Copy-IslandDiagnostics } catch { } })
$miOpen = Add-IslandMenuItem '打开 Harness'
$miOpen.Add_Click({ try { [void](Activate-DshWindow) } catch { } })
$miExit = Add-IslandMenuItem '退出灵动岛'
$miExit.Add_Click({ try { Invoke-IslandQuit } catch { } })
$Root.ContextMenu = $script:islandMenu
if (-not $Smoke -and -not $UiSmoke -and -not $ClickThroughSmoke -and -not $ClickThroughPollSmoke) {
  try {
    $script:trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
    $miTrayShow = $script:trayMenu.Items.Add('显示/隐藏灵动岛')
    $script:trayShow = $miTrayShow
    $miTrayShow.Add_Click({ try { Set-IslandManualHidden (-not $script:manualHidden) } catch { } })
    $miTrayExpand = $script:trayMenu.Items.Add('展开/收起')
    $miTrayExpand.Add_Click({ try {
      if ($script:pinned) { Collapse-Island } else {
        $script:manualHidden = $false
        $script:previewUntil = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 5000
        # 与 Set-IslandManualHidden 同理：全屏隐藏时窗口在屏幕外但 islandHidden 仍为 false。
        $script:fullscreenHidden = $false
        $script:islandHidden = $false
        Show-IslandWindow
        $script:pinned = $true; $BtnCollapse.Visibility = 'Visible'
        Set-ExpandVisibility $true; $CompactRow.Visibility = 'Collapsed'
        $script:lastExpandRenderedSig = ''
        try { Update-Island } catch { }
      }
    } catch { } })
    $miTrayPen = $script:trayMenu.Items.Add('鼠标穿透')
    $miTrayPen.CheckOnClick = $false
    $script:trayPen = $miTrayPen
    $miTrayPen.Add_Click({ try { Toggle-IslandClickThrough } catch { } })
    $miTrayTheme = $script:trayMenu.Items.Add('切换主题')
    $script:trayTheme = $miTrayTheme
    $miTrayTheme.Add_Click({ try {
      $script:themeMode = switch ($script:themeMode) { 'auto' { 'light' } 'light' { 'dark' } default { 'auto' } }
      $script:appliedLight = $null
      Apply-IslandTheme
    } catch { } })
    $miTrayReset = $script:trayMenu.Items.Add('复位位置')
    $miTrayReset.Add_Click({ try { Reset-IslandPosition } catch { } })
    $miTrayDiag = $script:trayMenu.Items.Add('复制诊断信息')
    $miTrayDiag.Add_Click({ try { Copy-IslandDiagnostics } catch { } })
    $miTrayOpen = $script:trayMenu.Items.Add('打开 Harness')
    $miTrayOpen.Add_Click({ try { [void](Activate-DshWindow) } catch { } })
    $miTrayExit = $script:trayMenu.Items.Add('退出灵动岛')
    $miTrayExit.Add_Click({ try { Invoke-IslandQuit } catch { } })
    $script:tray = New-Object System.Windows.Forms.NotifyIcon
    $script:tray.ContextMenuStrip = $script:trayMenu
    $script:tray.Text = '灵动岛'
    $traySize0 = Get-IslandTrayIconSize
    $t0 = New-IslandTrayIcon '#64D2FF' $traySize0 $false
    $script:tray.Icon = $t0.Icon
    $script:trayIconHandle = $t0.Handle
    $script:trayColor = '#64D2FF'
    $script:traySize = $traySize0
    $script:tray.Visible = $true
    $script:tray.Add_MouseClick({ param($s, $e) try { if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Set-IslandManualHidden (-not $script:manualHidden) } } catch { } })
  } catch { Write-IslandDebug ('tray: ' + $_.Exception.Message) }
}
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timerMs = 2000
if ($env:DSH_ISLAND_INTERVAL_MS) { try { $timerMs = [int]$env:DSH_ISLAND_INTERVAL_MS } catch { } }
$timerMs = [Math]::Max(500, [Math]::Min(10000, $timerMs))
$timer.Interval = [TimeSpan]::FromMilliseconds($timerMs)
$timer.Add_Tick({ try { Update-Island } catch { Write-IslandDebug ('timer update: ' + $_.Exception.Message) } })
$script:hiddenPollTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:hiddenPollTimer.Interval = [TimeSpan]::FromMilliseconds(8000)
$script:hiddenPollTimer.Add_Tick({ try { Update-Island } catch { } })
$script:fullscreenPollTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:fullscreenPollTimer.Interval = [TimeSpan]::FromMilliseconds(1000)
$script:fullscreenPollTimer.Add_Tick({ try { if (-not (Test-IslandFullscreenForeground)) { Restore-IslandFromFullscreen } } catch { } })
$hotkeyTimer = New-Object System.Windows.Threading.DispatcherTimer
$hotkeyTimer.Interval = [TimeSpan]::FromMilliseconds(120)
$hotkeyTimer.Add_Tick({ try { Test-IslandHotkeyPoll } catch { Write-IslandDebug ('hotkey poll timer: ' + $_.Exception.Message) } })
$win.Add_Closed({ try {
  $timer.Stop(); $hotkeyTimer.Stop()
  try { if ($script:hiddenPollTimer) { $script:hiddenPollTimer.Stop() } } catch { }
  try { if ($script:fullscreenPollTimer) { $script:fullscreenPollTimer.Stop() } } catch { }
  if ($null -ne $script:refreshTimer) { $script:refreshTimer.Stop() }
  try { if ($script:prefHandler) { [Microsoft.Win32.SystemEvents]::remove_UserPreferenceChanged($script:prefHandler) } } catch { }
  try { if ($script:sessionSwitchHandler) { [Microsoft.Win32.SystemEvents]::remove_SessionSwitch($script:sessionSwitchHandler) } } catch { }
  try { if ($script:displayHandler) { [Microsoft.Win32.SystemEvents]::remove_DisplaySettingsChanged($script:displayHandler) } } catch { }
  $script:prefHandler = $null
  $script:sessionSwitchHandler = $null
  $script:displayHandler = $null
  [CacheSignal]::Stop(); Unregister-IslandHotkey
  if ($script:winEventHook -ne [IntPtr]::Zero) { [void][W32]::UnhookWinEvent($script:winEventHook); $script:winEventHook = [IntPtr]::Zero }
  if ($script:tray) { try { $script:tray.Visible = $false; $script:tray.Dispose() } catch { }; $script:tray = $null }
  if ($script:trayIconHandle -ne [IntPtr]::Zero) { try { [void][W32]::DestroyIcon($script:trayIconHandle) } catch { }; $script:trayIconHandle = [IntPtr]::Zero }
} catch { } })

$AccentDot.Opacity = 0.92

function Get-WinWidthDip {
  if ($null -eq $script:winWidthKey) { $script:winWidthKey = ''; $script:winWidthValue = 0.0; $script:winDpiH = [IntPtr]::Zero; $script:winDpiVal = 96.0 }
  try {
    $h = [System.Windows.Interop.WindowInteropHelper]::new($win).Handle
    if ($h -ne [IntPtr]::Zero) {
      if ($h -ne $script:winDpiH) {
        $d = 96.0
        try { $dd = [W32]::GetDpiForWindow($h); if ($dd -gt 0) { $d = [double]$dd } } catch { }
        $script:winDpiH = $h; $script:winDpiVal = $d
      } else { $d = $script:winDpiVal }
      $key = ([string]$win.ActualWidth) + '|' + ([string]$ScaleTf.ScaleX) + '|' + $d
      if ($key -eq $script:winWidthKey -and $script:winWidthValue -gt 0) { return $script:winWidthValue }
      $r = New-Object 'W32+RECT'
      [void][W32]::GetWindowRect($h, [ref]$r)
      $wpx = $r.Right - $r.Left
      if ($wpx -gt 0) {
        $val = $wpx / ($d / 96.0)
        $script:winWidthKey = $key; $script:winWidthValue = $val
        return $val
      }
    }
  } catch { }
  return $win.ActualWidth
}

function Center-Horizontal {
  if ($null -eq $script:anchorCx) { return }
  $win.Left = [double]$script:anchorCx - (Get-WinWidthDip) / 2
}

function Center-Soon {
  try { $win.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Render, [Action]{ Center-Horizontal }) | Out-Null } catch { }
}
function Clamp-IslandToScreen {
  try {
    $w = Get-WinWidthDip; if ($w -le 0) { $w = $win.ActualWidth }
    $hh = $win.ActualHeight; if ($hh -le 0) { $hh = 100 }
    $vl = [System.Windows.SystemParameters]::VirtualScreenLeft
    $vt = [System.Windows.SystemParameters]::VirtualScreenTop
    $vw = [System.Windows.SystemParameters]::VirtualScreenWidth
    $vh = [System.Windows.SystemParameters]::VirtualScreenHeight
    $win.Left = [math]::Max($vl - $w + 40, [math]::Min([double]$win.Left, $vl + $vw - 40))
    $win.Top = [math]::Max($vt - $hh + 40, [math]::Min([double]$win.Top, $vt + $vh - 40))
  } catch { }
}
function Test-IslandOnAnyScreen {
  # 用像素矩形和屏幕像素边界比较（窗口 Left/Top 是 DIP，不能直接比）。
  try {
    $h = [System.Windows.Interop.WindowInteropHelper]::new($win).Handle
    if ($h -eq [IntPtr]::Zero) { return $true }
    $r = New-Object 'W32+RECT'
    [void][W32]::GetWindowRect($h, [ref]$r)
    foreach ($s in [System.Windows.Forms.Screen]::AllScreens) {
      $b = $s.Bounds
      if (($r.Left -lt ($b.Right - 40)) -and ($r.Right -gt ($b.Left + 40)) -and ($r.Top -lt $b.Bottom) -and ($r.Bottom -gt $b.Top)) { return $true }
    }
  } catch { }
  return $false
}
function Hide-IslandWindow {
  try {
    if ($null -eq $script:hiddenLeft) { $script:hiddenLeft = $win.Left; $script:hiddenTop = $win.Top }
    $win.Left = -20000
    $win.Top = -20000
  } catch { Write-IslandDebug ('hidePosError=' + $_.Exception.Message) }
}
function Show-IslandWindow {
  try {
    if ($null -ne $script:hiddenLeft) { $win.Left = [double]$script:hiddenLeft; $win.Top = [double]$script:hiddenTop; $script:hiddenLeft = $null; $script:hiddenTop = $null }
    Clamp-IslandToScreen
    if (-not $win.IsVisible) { $win.Show() }
    Center-Soon
  } catch { Write-IslandDebug ('showPosError=' + $_.Exception.Message) }
}
function Get-IslandVersion {
  try {
    $pkg = Join-Path (Split-Path $PSScriptRoot -Parent) 'package.json'
    if (Test-Path -LiteralPath $pkg) {
      $j = Get-Content -LiteralPath $pkg -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($j.version) { return [string]$j.version }
    }
  } catch { }
  return 'unknown'
}
function Copy-IslandDiagnostics {
  try {
    $h = [System.Windows.Interop.WindowInteropHelper]::new($win).Handle
    $dpi = 0
    if ($h -ne [IntPtr]::Zero) { try { $dpi = [W32]::GetDpiForWindow($h) } catch { } }
    $screenText = ''
    try { $screenText = (@([System.Windows.Forms.Screen]::AllScreens) | ForEach-Object { $_.DeviceName + '=' + $_.Bounds.Width + 'x' + $_.Bounds.Height + '@' + $_.Bounds.X + ',' + $_.Bounds.Y }) -join '; ' } catch { }
    $settingsText = ''
    try { $settingsText = (ConvertTo-Json $script:islandSettings -Compress -Depth 4) } catch { }
    $lines = @(
      'DSH 灵动岛诊断 ' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'),
      '版本: ' + (Get-IslandVersion),
      'PowerShell: ' + $PSVersionTable.PSVersion.ToString(),
      'DPI: ' + $dpi + ' (scale ' + [math]::Round($dpi / 96.0, 2) + ')',
      '窗口: ' + [math]::Round($win.Left) + ',' + [math]::Round($win.Top) + ' ' + [math]::Round($win.ActualWidth) + 'x' + [math]::Round($win.ActualHeight),
      '显示器: ' + $screenText,
      '设置: ' + $settingsText,
      '主题: ' + $script:themeMode + ' / appliedLight=' + $script:appliedLight,
      '热键: ' + $(if ($script:hotkeyRegistered) { $script:activeHotkey } else { '未注册' }),
      '状态: hidden=' + $script:islandHidden + ' manual=' + $script:manualHidden + ' fullscreen=' + $script:fullscreenHidden + ' pinned=' + $script:pinned,
      '刷新: tick=' + $script:tick + ' interval=' + $timer.Interval.TotalMilliseconds + 'ms',
      '会话: id=' + $script:prevTaskSessionId + ' path=' + $script:lastPath,
      '缓存目录: ' + $CacheDir
    )
    $text = ($lines -join [Environment]::NewLine)
    $file = Join-Path ([System.IO.Path]::GetTempPath()) 'dsh-island-diagnostic.txt'
    Set-Content -LiteralPath $file -Value $text -Encoding UTF8
    $copied = $false
    try { [System.Windows.Forms.Clipboard]::SetText($text); $copied = $true } catch { }
    try { Set-IslandStatus $(if ($copied) { '诊断信息已复制' } else { '诊断已写入临时文件' }) 2200 } catch { }
    Write-IslandDebug ('diagnostic -> ' + $file)
  } catch { Write-IslandDebug ('diagnostic: ' + $_.Exception.Message) }
}
$script:fullscreenHidden = $false
function Test-IslandFullscreenForeground {
  # 保留 2s 轮询作为兜底：F11/网页全屏不改变前台窗口，纯事件化会漏判；事件（前台切换）只做即时响应。
  try {
    if ($Smoke -or $UiSmoke -or $ClickThroughSmoke -or $ClickThroughPollSmoke) { return $false }
    $fg = [W32]::GetForegroundWindow()
    if ($fg -eq [IntPtr]::Zero) { return $false }
    $fgPid = [uint32]0
    [void][W32]::GetWindowThreadProcessId($fg, [ref]$fgPid)
    if ($fgPid -ne 0 -and $fgPid -eq $script:ownPid) { return $false }
    $hDsh = Get-DshHwnd
    if ($hDsh -ne [IntPtr]::Zero -and ([W32]::GetAncestor($fg, 2) -eq $hDsh)) { return $false }
    $cls = ''
    try { $sb = New-Object System.Text.StringBuilder 64; [void][W32]::GetClassName($fg, $sb, 64); $cls = $sb.ToString() } catch { }
    if ($cls -in @('Progman', 'WorkerW', 'Shell_TrayWnd', 'Shell_SecondaryTrayWnd')) { return $false }
    $r = [W32+RECT]::new()
    if (-not [W32]::GetWindowRect($fg, [ref]$r)) { return $false }
    if (($r.Right - $r.Left) -le 0 -or ($r.Bottom - $r.Top) -le 0) { return $false }
    $scr = [System.Windows.Forms.Screen]::FromHandle($fg)
    if (-not $scr) { return $false }
    $b = $scr.Bounds
    # 只看岛自己所在的那块屏：副屏放全屏视频/游戏时，不该把主屏上的岛一起藏掉。
    try {
      $hIsland = [System.Windows.Interop.WindowInteropHelper]::new($win).Handle
      if ($hIsland -ne [IntPtr]::Zero) {
        $islandScr = [System.Windows.Forms.Screen]::FromHandle($hIsland)
        if ($islandScr -and ($islandScr.DeviceName -ne $scr.DeviceName)) { return $false }
      }
    } catch { }
    $tol = 2
    return (($r.Left -le ($b.Left + $tol)) -and ($r.Top -le ($b.Top + $tol)) -and ($r.Right -ge ($b.Right - $tol)) -and ($r.Bottom -ge ($b.Bottom - $tol)))
  } catch { return $false }
}
function Restore-IslandFromFullscreen {
  $script:fullscreenHidden = $false
  try { if ($script:fullscreenPollTimer) { $script:fullscreenPollTimer.Stop() } } catch { }
  if ($script:manualHidden -or $script:islandHidden) { return }
  Show-IslandWindow
  try { if ($env:DSH_ISLAND_NO_TIMER -ne '1') { $timer.Start() } } catch { }
  try { Update-Island } catch { }
}

function Set-DefaultPosition {
  $win.UpdateLayout()
  $wa = [System.Windows.SystemParameters]::WorkArea
  $usePx = $false
  try {
    $screens = [System.Windows.Forms.Screen]::AllScreens
    if ($screens.Count -gt 1) {
      $hDsh = Get-DshHwnd
      if ($hDsh -ne [IntPtr]::Zero) {
        $scr = [System.Windows.Forms.Screen]::FromHandle($hDsh)
        if ($scr) { $wa = $scr.WorkingArea; $usePx = $true }
      }
    }
  } catch { }
  $dip = 1.0
  if ($usePx) { try { $h = [System.Windows.Interop.WindowInteropHelper]::new($win).Handle; if ($h -ne [IntPtr]::Zero) { $d = [W32]::GetDpiForWindow($h); if ($d -gt 0) { $dip = $d / 96.0 } } } catch { } }
  $left = [double]$wa.Left; $top = [double]$wa.Top; $width = [double]$wa.Width
  if ($usePx) { $left = $left / $dip; $top = $top / $dip; $width = $width / $dip }
  $script:anchorCx = $left + $width / 2
  $win.Top = $top + 10
  Center-Horizontal
}
function Reset-IslandPosition {
  [void](Save-IslandSettingsPatch @{ posX = $null; posY = $null })
  $script:anchorCx = $null
  Set-DefaultPosition
  Clamp-IslandToScreen
  Center-Soon
}

function Get-IslandTextColor([string]$role) {
  if ($script:appliedLight) {
    switch ($role) {
      'secondary' { return '#6C6C70' }
      # 浅底上 #8E8E93 只有 2.92:1，小字号读不清；faint 与 secondary 同级保证 AA。
      'faint' { return '#6C6C70' }
      'muted' { return '#48484A' }
      'accent' { return '#007AFF' }
      default { return '#1C1C1E' }
    }
  }
  switch ($role) {
    'secondary' { return '#8E8E93' }
    # 深底上 #636366 只有 3.28:1，同样抬到 secondary 档。
    'faint' { return '#8E8E93' }
    'muted' { return '#AEAEB2' }
    'accent' { return '#7FB8FF' }
    default { return '#F5F5F7' }
  }
}
function Get-IslandStateColor([string]$hex) {
  # 状态色在深色下是浅亮色（青/绿/黄），浅色底上对比度只有 1.5:1 左右，必须换成同色相深色版。
  if (-not $script:appliedLight -or -not $hex) { return $hex }
  switch ($hex.ToUpperInvariant()) {
    '#64D2FF' { return '#0A7EA4' }
    '#30D158' { return '#1B7F3A' }
    '#FFD60A' { return '#8A6A00' }
    '#FF9F0A' { return '#A65C00' }
    '#5E5CE6' { return '#4B49C8' }
    '#0A84FF' { return '#0069D9' }
    '#7FB8FF' { return '#0A63C9' }
    '#FF6B6B' { return '#C42B2B' }
    '#FF453A' { return '#C4271F' }
    '#BF5AF2' { return '#8A2BC0' }
    default { return $hex }
  }
}
function Get-IslandActionColors([string]$kind) {
  # [前景, 底色]；浅色下改成深字浅底，保证按钮文字可读。
  if ($script:appliedLight) {
    switch ($kind) {
      'pause' { return @('#8A6A00', '#26FFC400') }
      'resume' { return @('#1B7F3A', '#2630D158') }
      'stop' { return @('#C4271F', '#1FFF3B30') }
      'focus' { return @('#0071E3', '#1F007AFF') }
      'wait' { return @('#1C1C1E', '#14000000') }
      default { return @('#3C3C43', '#14000000') }
    }
  }
  switch ($kind) {
    'pause' { return @('#FFD60A', '#33FFD60A') }
    'resume' { return @('#30D158', '#3330D158') }
    'stop' { return @('#FF8080', '#33FF6B6B') }
    'focus' { return @('#7FB8FF', '#3340A0FF') }
    'wait' { return @('#F5F5F7', '#1FFFFFFF') }
    default { return @('#AEAEB2', '#1FFFFFFF') }
  }
}
function Get-SystemLightTheme {
  try { return (([int](Get-ItemPropertyValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop)) -ne 0) } catch { return $false }
}
function Apply-IslandTheme {
  try {
    $light = ($script:themeMode -eq 'light') -or ($script:themeMode -eq 'auto' -and (Get-SystemLightTheme))
    if ($light -eq $script:appliedLight) { return }
    $script:appliedLight = $light
    # 根底色统一交给皮肤（皮肤已按主题取色），深浅两套都要复位，避免浅色留深、深色留浅。
    $script:appliedTransparent = $null
    Apply-IslandSkin ([bool]$script:islandSettings.transparent)
    if ($light) {
      Set-Brush $Root 'BorderBrush' '#26000000'
      Set-Brush $RingTrack 'Stroke' '#24000000'
      if ($SessionBadge) { Set-Brush $SessionBadge 'Background' '#14000000' }
    } else {
      Set-Brush $Root 'BorderBrush' '#3AFFFFFF'
      Set-Brush $RingTrack 'Stroke' '#2AFFFFFF'
      if ($SessionBadge) { Set-Brush $SessionBadge 'Background' '#1FFFFFFF' }
    }
    foreach ($el in @($PrimaryText, $IdleClock, $IdleTurns, $IdleTools, $IdleTokens, $IdleTime, $SessionTitle, $ContextText, $StepText, $ModelText)) { Set-Brush $el 'Foreground' (Get-IslandTextColor 'primary') }
    foreach ($el in @($SecondaryText, $IdleDate)) { Set-Brush $el 'Foreground' (Get-IslandTextColor 'secondary') }
    foreach ($el in @($ContextLabel, $HeaderRight, $InfoText, $WaitSub, $WaitHint)) { Set-Brush $el 'Foreground' (Get-IslandTextColor 'faint') }
    foreach ($el in @($CurrentStep, $SessionBadgeText)) { Set-Brush $el 'Foreground' (Get-IslandTextColor 'muted') }
    # 动作按钮：深色下是浅亮字，浅色下必须换深字浅底，否则黄/红/蓝字压在浅灰上基本看不见。
    $c = Get-IslandActionColors 'stop'
    Set-Brush $BtnStop 'Foreground' $c[0]; Set-Brush $BtnStop 'Background' $c[1]
    $c = Get-IslandActionColors 'focus'
    Set-Brush $BtnFocus 'Foreground' $c[0]; Set-Brush $BtnFocus 'Background' $c[1]
    Set-Brush $BtnFocusIdle 'Foreground' $c[0]; Set-Brush $BtnFocusIdle 'Background' $c[1]
    $c = Get-IslandActionColors 'pill'
    Set-Brush $BtnCollapse 'Foreground' $c[0]; Set-Brush $BtnCollapse 'Background' $c[1]
    Set-Brush $BtnFollow 'Foreground' $c[0]; Set-Brush $BtnFollow 'Background' $c[1]
    $c = Get-IslandActionColors $(if ([string]$BtnPause.Content -like '*继续*') { 'resume' } else { 'pause' })
    Set-Brush $BtnPause 'Foreground' $c[0]; Set-Brush $BtnPause 'Background' $c[1]
    # 主题切换后强制下一 tick 重绘全部分组（含展开态列表行与等待面板）。
    # lastWaitSig 必须一起清：等待卡签名不含颜色，不清就沿用旧主题的配色。
    $script:lastCompactSig = ''
    $script:lastExpandRenderedSig = ''
    $script:lastListSig = ''
    $script:lastWaitSig = ''
  } catch { }
}
$win.Add_SizeChanged({
  if ($script:expandAnimating -or $script:restoringPos) { return }
  Center-Soon
})
$win.Add_DpiChanged({
  param($s, $e)
  try {
    Reset-IslandRender
    if ($null -ne $script:anchorCx) { Clamp-IslandToScreen; Center-Horizontal } else { Set-DefaultPosition }
    try { Update-Island } catch { }
  } catch { }
})
$win.Add_PreviewKeyDown({
  param($s, $e)
  try { if ($e.Key -eq [System.Windows.Input.Key]::Escape) { Collapse-Island; $e.Handled = $true } } catch { }
})

$script:positioned = $false
$win.Add_Loaded({
  try {
    $h = [System.Windows.Interop.WindowInteropHelper]::new($win).Handle
    if ($h -ne [IntPtr]::Zero) {
      if (-not [W32]::MakeToolWindow($h)) { Write-IslandDebug 'toolwindow: style set returned false' }
      [void](Apply-IslandClickThrough ([bool]$script:islandSettings.clickThrough))
      Register-IslandHotkey $h
      if ($script:winEventHook -eq [IntPtr]::Zero) {
        try {
          $script:winEventProc = [W32+WinEventDelegate]{
            param($hHook, $evt, $hWnd, $idObj, $idChild, $thread, $time)
            try {
              if ($evt -ne 3) { return }
              $win.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [Action]{
                try {
                  $cfg2 = $script:islandSettings
                  if (-not $cfg2.enabled -or -not $cfg2.backgroundOnly) { return }
                  $pv = ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() -lt $script:previewUntil)
                  Update-BackgroundVisibility $pv
                  if (-not $script:islandHidden) { try { Update-Island } catch { } }
                } catch { }
              }) | Out-Null
            } catch { }
          }
          $script:winEventHook = [W32]::SetWinEventHook(3, 3, [IntPtr]::Zero, $script:winEventProc, 0, 0, ([W32]::WINEVENT_OUTOFCONTEXT -bor [W32]::WINEVENT_SKIPOWNPROCESS))
          Write-IslandDebug ('winevent hook=' + $script:winEventHook)
        } catch { Write-IslandDebug ('winevent hook fail: ' + $_.Exception.Message) }
      }
      if ($null -eq $script:prefHandler) {
        try {
          $script:prefHandler = [Microsoft.Win32.UserPreferenceChangedEventHandler]{
            param($s, $e)
            $script:themeDirty = $true
            try { $win.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [Action]{ try { Update-Island } catch { } }) | Out-Null } catch { }
          }
          [Microsoft.Win32.SystemEvents]::add_UserPreferenceChanged($script:prefHandler)
          Write-IslandDebug 'systemevents userpref=on'
        } catch { Write-IslandDebug ('userpref hook fail: ' + $_.Exception.Message) }
      }
      if ($null -eq $script:sessionSwitchHandler) {
        try {
          $script:sessionSwitchHandler = [Microsoft.Win32.SessionSwitchEventHandler]{
            param($s, $e)
            # 事件处理器返回后局部作用域就没了，投递到 UI 线程的委托读不到局部变量，必须先落到脚本作用域。
            $script:pendingSessionReason = [string]$e.Reason
            try {
              $win.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [Action]{
                $reason = [string]$script:pendingSessionReason
                try {
                  if ($reason -eq 'SessionLock' -or $reason -eq 'ConsoleDisconnect' -or $reason -eq 'RemoteDisconnect') {
                    $script:locked = $true
                    try { $timer.Stop() } catch { }
                    try { $hotkeyTimer.Stop() } catch { }
                    try { if ($script:hiddenPollTimer) { $script:hiddenPollTimer.Stop() } } catch { }
                    try { if ($script:fullscreenPollTimer) { $script:fullscreenPollTimer.Stop() } } catch { }
                    try { [CacheSignal]::Stop() } catch { }
                    Write-IslandDebug 'session: locked, timers stopped'
                  } elseif ($reason -eq 'SessionUnlock' -or $reason -eq 'ConsoleConnect' -or $reason -eq 'RemoteConnect') {
                    $script:locked = $false
                    try { Update-Island } catch { }
                    if ($script:islandHidden) { try { if ($script:hiddenPollTimer) { $script:hiddenPollTimer.Start() } } catch { } }
                    else { try { $timer.Start() } catch { } }
                    if (-not $script:hotkeyRegistered) { try { $hotkeyTimer.Start() } catch { } }
                    Write-IslandDebug 'session: unlocked, timers resumed'
                  }
                } catch { }
              }) | Out-Null
            } catch { }
          }
          [Microsoft.Win32.SystemEvents]::add_SessionSwitch($script:sessionSwitchHandler)
          Write-IslandDebug 'systemevents session=on'
        } catch { Write-IslandDebug ('session hook fail: ' + $_.Exception.Message) }
      }
      if ($null -eq $script:displayHandler) {
        try {
          # 改分辨率/缩放、拔掉副屏后窗口可能落在任何屏幕之外；无交集就回默认位置，否则用户只能靠热键找回。
          $script:displayHandler = [System.EventHandler]{
            param($s, $e)
            try {
              $win.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [Action]{
                try {
                  if ($script:islandHidden) { return }
                  if (-not (Test-IslandOnAnyScreen)) { Set-DefaultPosition }
                  else { Clamp-IslandToScreen }
                } catch { }
              }) | Out-Null
            } catch { }
          }
          [Microsoft.Win32.SystemEvents]::add_DisplaySettingsChanged($script:displayHandler)
          Write-IslandDebug 'systemevents display=on'
        } catch { Write-IslandDebug ('display hook fail: ' + $_.Exception.Message) }
      }
    }
  } catch { Write-IslandDebug ('toolwindow: ' + $_.Exception.Message) }
  # 默认屏幕顶部水平居中；上次拖动过则记下来，等 ContentRendered 用真实宽度恢复。
  Set-DefaultPosition
  Clamp-IslandToScreen
  $script:restoreLeft = $null
  $savedX = $script:islandSettings.posX
  $savedY = $script:islandSettings.posY
  if (($null -ne $savedX) -and ($null -ne $savedY)) { $script:restoreLeft = [double]$savedX; $script:restoreTop = [double]$savedY }
  if ($env:DSH_ISLAND_NO_TIMER -ne '1') {
    try { Update-Island } catch { }
    $timer.Start()
    if (-not $script:hotkeyRegistered) { $hotkeyTimer.Start() }
  }
})
$win.Add_ContentRendered({
  if (-not $script:positioned) {
    $script:positioned = $true
    $restored = $false
    if ($null -ne $script:restoreLeft) {
      $vl = [System.Windows.SystemParameters]::VirtualScreenLeft; $vt = [System.Windows.SystemParameters]::VirtualScreenTop
      $vw = [System.Windows.SystemParameters]::VirtualScreenWidth; $vh = [System.Windows.SystemParameters]::VirtualScreenHeight
      $x = [double]$script:restoreLeft; $y = [double]$script:restoreTop
      if (($x -gt ($vl - 200)) -and ($x -lt ($vl + $vw - 40)) -and ($y -gt ($vt - 60)) -and ($y -lt ($vt + $vh - 40))) {
        $script:restoringPos = $true
        $script:anchorCx = $x + (Get-WinWidthDip) / 2
        $win.Left = $x; $win.Top = $y
        $restored = $true
        $settle = New-Object System.Windows.Threading.DispatcherTimer
        $settle.Interval = [TimeSpan]::FromMilliseconds(400)
        $settle.Add_Tick({ try { $settle.Stop(); $script:restoringPos = $false } catch { } })
        $settle.Start()
      }
      $script:restoreLeft = $null
    }
    if (-not $restored) { if ($null -eq $script:anchorCx) { Set-DefaultPosition } else { Center-Horizontal } }
    Clamp-IslandToScreen
  }
  try {
    $hHot = [System.Windows.Interop.WindowInteropHelper]::new($win).Handle
    if ($hHot -ne [IntPtr]::Zero) { Register-IslandHotkey $hHot }
  } catch { Write-IslandDebug ('hotkey contentRendered: ' + $_.Exception.Message) }
  try {
    if ($script:islandHidden -and $script:prevForeground -ne [IntPtr]::Zero) {
      $hSelf = [System.Windows.Interop.WindowInteropHelper]::new($win).Handle
      if ($hSelf -ne [IntPtr]::Zero -and [W32]::GetForegroundWindow() -eq $hSelf) { [void][W32]::SetForegroundWindow($script:prevForeground) }
    }
  } catch { }
})

if ($ClickThroughSmoke) {
  try {
    $h = [System.Windows.Interop.WindowInteropHelper]::new($win).EnsureHandle()
    $okOn = [W32]::SetClickThrough($h, $true)
    $exOn = [W32]::GetWindowLong($h, -20)
    $hasOn = (($exOn -band 0x20) -ne 0)
    $okOff = [W32]::SetClickThrough($h, $false)
    $exOff = [W32]::GetWindowLong($h, -20)
    $hasOff = (($exOff -band 0x20) -ne 0)
    $before = [bool]$script:islandSettings.clickThrough
    $hotkeyOk = $false
    $hookToggled = $false
    $hookStyle = $false
    $hotkeyError = ''
    try {
      Register-IslandHotkey $h
      $hotkeyOk = [bool]$script:hotkeyRegistered
      if ($hotkeyOk -and $script:hotkeyHook) {
        $handled = $false
        $script:hotkeyHook.Invoke($h, 0x0312, [IntPtr]$script:hotkeyId, [IntPtr]::Zero, [ref]$handled)
        $hookToggled = ([bool]$script:islandSettings.clickThrough -ne $before)
        $hookStyle = [W32]::HasClickThrough($h)
      }
    } catch { $hotkeyError = $_.Exception.Message }
    $hotkeyName = [string]$script:activeHotkey
    try { Unregister-IslandHotkey } catch { }
    $result = [pscustomobject]@{ on = [bool]($okOn -and $hasOn); off = [bool]($okOff -and -not $hasOff); hotkey = $hotkeyOk; hotkeyName = $hotkeyName; hook = $hookToggled; hookStyle = $hookStyle; error = $hotkeyError; exOn = $exOn; exOff = $exOff }
    'CLICK_THROUGH_SMOKE ' + ($result | ConvertTo-Json -Compress)
    if ($result.on -and $result.off -and $result.hotkey -and $result.hotkeyName -and $result.hook -and $result.hookStyle) { exit 0 } else { exit 1 }
  } catch { 'CLICK_THROUGH_SMOKE_ERROR ' + $_.Exception.Message; exit 1 }
}

if ($ClickThroughPollSmoke) {
  try {
    $h = [System.Windows.Interop.WindowInteropHelper]::new($win).EnsureHandle()
    $script:hotkeyRegistered = $false
    $script:hotkeyPollCandidate = [pscustomobject]@{ name = 'Ctrl+Alt+Shift+U'; mods = ([W32]::MOD_CONTROL -bor [W32]::MOD_ALT -bor [W32]::MOD_SHIFT -bor [W32]::MOD_NOREPEAT); vk = 0x55 }
    $script:hotkeyPollDown = $false
    # 断言的是「按一次开、再按一次关」的行为，与文件里上次留下的值无关：
    # 先把内存态归零，否则状态目录里 clickThrough 已是 true 时，第一次按键变成「关」，三个断言全假。
    $script:islandSettings.clickThrough = $false
    [void](Apply-IslandClickThrough $false)
    $before = [W32]::HasClickThrough($h)
    $script:testKeyState = @{ 0x11 = 0x8001; 0x12 = 0x8001; 0x10 = 0x8001; 0x55 = 0x8001 }
    Test-IslandHotkeyPoll
    $afterOn = [W32]::HasClickThrough($h)
    $script:testKeyState = @{}
    Test-IslandHotkeyPoll
    $script:testKeyState = @{ 0x11 = 0x8001; 0x12 = 0x8001; 0x10 = 0x8001; 0x55 = 0x8001 }
    Test-IslandHotkeyPoll
    $afterOff = [W32]::HasClickThrough($h)
    $script:testKeyState = @{}
    Test-IslandHotkeyPoll
    $script:testKeyState = @{ 0x11 = 0x8001; 0x12 = 0x8001; 0x10 = 0x8001; 0x55 = 0x0001 }
    Test-IslandHotkeyPoll
    $quickOn = [W32]::HasClickThrough($h)
    $script:testKeyState = @{}
    Test-IslandHotkeyPoll
    $script:testKeyState = @{ 0x11 = 0x8001; 0x12 = 0x8001; 0x10 = 0x8001; 0x55 = 0x0001 }
    Test-IslandHotkeyPoll
    $quickOff = [W32]::HasClickThrough($h)
    $script:testKeyState = $null
    $result = [pscustomobject]@{ on = [bool](-not $before -and $afterOn); off = [bool]($afterOn -and -not $afterOff); quick = [bool]($quickOn -and -not $quickOff); vk = [int]$script:hotkeyPollCandidate.vk }
    'CLICK_THROUGH_POLL_SMOKE ' + ($result | ConvertTo-Json -Compress)
    if ($result.on -and $result.off) { exit 0 } else { exit 1 }
  } catch { 'CLICK_THROUGH_POLL_SMOKE_ERROR ' + $_.Exception.Message; exit 1 }
}

if ($UiSmoke) {
  try {
    $fake = [pscustomobject]@{ id = 'ui-smoke'; title = 'UI 测试会话'; active = $true; paused = $false; selected = $true }
    Add-SessionRow $SessionList $fake
    if ($SessionList.Children.Count -eq 1 -and $null -ne $SessionBadge -and $null -ne $BtnFollow) { 'UI_SMOKE_OK'; exit 0 }
    'UI_SMOKE_FAIL'; exit 1
  } catch { 'UI_SMOKE_ERROR ' + $_.Exception.Message; exit 1 }
}
if ($Smoke) {
  $snap2 = Get-Snapshot
  if ($null -eq $snap2) { $snap2 = [pscustomobject]@{} }
  # 附带设置解析结果，供 test-settings-keys.mjs 断言「尺寸/快捷键是否真被读到」。
  $snap2 | Add-Member -NotePropertyName settings -NotePropertyValue ([pscustomobject]@{ scale = [double]$script:islandSettings.scale; hotkey = [string]$script:islandSettings.hotkey; hotkeyPlan = @((Get-IslandHotkeyCandidates) | ForEach-Object { $_.name }) }) -Force
  $snap2 | ConvertTo-Json -Compress; exit
}
if ($script:islandGlass) {
  try {
    $hGlass = [System.Windows.Interop.WindowInteropHelper]::new($win).EnsureHandle()
    $srcGlass = [System.Windows.Interop.HwndSource]::FromHwnd($hGlass)
    # WPF 客户区默认不透明，必须设成全透明，DWM 的模糊才透得上来。
    if ($srcGlass) { $srcGlass.CompositionTarget.BackgroundColor = [System.Windows.Media.Colors]::Transparent }
    # 0xAABBGGRR 的十进制：0xB4202020 = 3022004256（0xB4 = 70% 不透明深色底，观感接近原先的 #B32A2A33）。
    # 先把客户区变成玻璃，再挂 Win11 系统背景（亚克力）；不行再退回旧的 AccentPolicy。
    [void][W32]::ExtendGlass($hGlass)
    $glassLight = ($script:themeMode -eq 'light') -or ($script:themeMode -eq 'auto' -and (Get-SystemLightTheme))
    [W32]::SetDarkMode($hGlass, (-not $glassLight))
    $okGlass = [W32]::SetSystemBackdrop($hGlass, 3)
    if (-not $okGlass) { $okGlass = [W32]::EnableAcrylic($hGlass, [uint32]3022004256) }
    [W32]::SetRoundCorners($hGlass)
    Write-IslandDebug ('glass: acrylic=' + $okGlass)
  } catch { Write-IslandDebug ('glass: ' + $_.Exception.Message) }
}
$script:prevForeground = [W32]::GetForegroundWindow()
Write-IslandDebug ('showdialog enter pid=' + $PID)
try { [void]$win.ShowDialog() } catch { Write-IslandDebug ('showdialogError=' + $_.Exception.ToString()) } finally { Write-IslandDebug ('showdialog exit pid=' + $PID); try { $mutex.ReleaseMutex() } catch { } }
