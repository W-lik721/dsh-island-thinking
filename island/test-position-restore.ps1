#requires -Version 7
param(
  [double]$PosX = 320,
  [double]$PosY = 180,
  [int]$Tolerance = 2,
  [switch]$Keep
)

# 隔离实例验证：settings 里存 posX/posY 时，灵动岛启动后窗口应恢复到该 DIP 位置。
# 用独立 state dir 与 mutex，不碰真实实例和真实设置。
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$scriptPath = Join-Path $PSScriptRoot 'DshIsland.ps1'
$pwsh = 'C:\Program Files\PowerShell\7\pwsh.exe'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('island-pos-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$settingsPath = Join-Path $tmp 'settings.json'
@{
  enabled = $true; backgroundOnly = $false; transparent = $false; clickThrough = $false
  completionPulse = $false; posX = $PosX; posY = $PosY; probeKey = 'keep-me'
} | ConvertTo-Json | Set-Content -LiteralPath $settingsPath -Encoding UTF8

$env:DSH_ISLAND_STATE_DIR = $tmp
$env:DSH_ISLAND_MUTEX = 'IslandPosTest-' + $PID + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6)
$env:DSH_ISLAND_NO_TIMER = '1'
$proc = $null
$result = [ordered]@{ ok = $false; expected = "$PosX,$PosY"; actual = ''; keptUnknownKey = $false; unitCheck = $false; error = '' }
try {
  $proc = Start-Process -FilePath $pwsh -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath) -PassThru

  $src = @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public class IslandPosProbe {
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
}
'@
  Add-Type -TypeDefinition $src

  $getRect = {
    $hits = [System.Collections.ArrayList]::new()
    $cb = [IslandPosProbe+EnumProc]{
      param($h, $l)
      $p = 0
      [void][IslandPosProbe]::GetWindowThreadProcessId($h, [ref]$p)
      if ($p -eq $proc.Id) {
        $sb = [System.Text.StringBuilder]::new(128)
        [void][IslandPosProbe]::GetWindowText($h, $sb, 128)
        if ($sb.ToString() -eq 'DshIsland' -and [IslandPosProbe]::IsWindowVisible($h)) {
          $r = New-Object IslandPosProbe+RECT
          [void][IslandPosProbe]::GetWindowRect($h, [ref]$r)
          [void]$hits.Add($r)
        }
      }
      return $true
    }
    [void][IslandPosProbe]::EnumWindows($cb, [IntPtr]::Zero)
    if ($hits.Count -gt 0) { return $hits[0] }
    return $null
  }
  # 窗口出现后 ContentRendered 才恢复位置，先等窗口，再等坐标稳定到目标值。
  $deadline = (Get-Date).AddSeconds(10)
  $rect = $null
  while ((Get-Date) -lt $deadline) {
    $rect = & $getRect
    if ($rect) { break }
    Start-Sleep -Milliseconds 200
  }
  if (-not $rect) { throw 'no window found for isolated island' }
  $deadline = (Get-Date).AddSeconds(15)
  while ((Get-Date) -lt $deadline) {
    if (([math]::Abs($rect.Left - $PosX) -le $Tolerance) -and ([math]::Abs($rect.Top - $PosY) -le $Tolerance)) { break }
    Start-Sleep -Milliseconds 150
    $next = & $getRect
    if ($next) { $rect = $next }
  }
  Start-Sleep -Milliseconds 400
  $settled = & $getRect
  if ($settled) { $rect = $settled }

  $result.actual = "$($rect.Left),$($rect.Top)"
  $dx = [math]::Abs($rect.Left - $PosX)
  $dy = [math]::Abs($rect.Top - $PosY)
  $result.ok = ($dx -le $Tolerance) -and ($dy -le $Tolerance)

  # 单位一致性：恢复路径用 SystemParameters.VirtualScreen*（DIP）与窗口 Left/Top（DIP）比较，不用 GetSystemMetrics 像素。
  $text = Get-Content -LiteralPath $scriptPath -Raw
  $result.unitCheck = $text.Contains('SystemParameters]::VirtualScreenLeft') -and -not $text.Contains('GetSystemMetrics(SM_CXVIRTUALSCREEN')
  # 未知键保留：拖动保存后 probeKey 仍在（Save-IslandSettingsPatch 展开旧 JSON）。
  $result.keptUnknownKey = (Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json).probeKey -eq 'keep-me'
  if (-not $result.unitCheck) { throw 'restore path no longer uses DIP SystemParameters for virtual screen bounds' }
  if (-not $result.keptUnknownKey) { throw 'Save-IslandSettingsPatch dropped unknown settings key' }
} catch {
  $result.error = $_.Exception.Message
} finally {
  if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
  Start-Sleep -Milliseconds 400
  if (-not $Keep) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
  else { Write-Output ('state dir kept: ' + $tmp) }
}
$result | ConvertTo-Json -Compress
if ($result.ok -and $result.unitCheck -and $result.keptUnknownKey) { exit 0 } else { exit 1 }
