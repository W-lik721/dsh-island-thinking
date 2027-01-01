#Requires -Version 7
# 断言 settings.json 的 scale / hotkey 真被 DshIsland.ps1 读到，并驱动快捷键候选列表。
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$island = Join-Path $root 'island/DshIsland.ps1'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('DshIslandKeys-' + [guid]::NewGuid().ToString('N'))
$stateDir = Join-Path $tmp 'state'
$cacheDir = Join-Path $tmp 'cache'
New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
$settingsPath = Join-Path $stateDir 'settings.json'
$env:DSH_ISLAND_STATE_DIR = $stateDir
$env:DSH_ISLAND_CACHE = $cacheDir
$env:DSH_ISLAND_WORKSPACE_FILE = (Join-Path $tmp 'workspace.json')
function Invoke-IslandSmoke([string]$json) {
  Set-Content -LiteralPath $settingsPath -Value $json -Encoding UTF8
  $out = (& $island -Smoke 2>&1 | Out-String).Trim()
  $line = @($out -split "\r?\n" | Where-Object { $_.Trim().StartsWith("{") })[-1]
  if (-not $line) { throw ("smoke output not json: " + $out) }
  return ($line | ConvertFrom-Json)
}
try {
  $custom = Invoke-IslandSmoke '{"enabled":true,"scale":0.9,"hotkey":"Ctrl+Alt+Shift+F9"}'
  $checks = [ordered]@{
    scaleRead = [bool]([Math]::Abs([double]$custom.settings.scale - 0.9) -lt 0.001)
    customFirst = [bool]($custom.settings.hotkeyPlan[0] -eq "Ctrl+Alt+Shift+F9")
    planHasDefaults = [bool]((@($custom.settings.hotkeyPlan) -contains "Ctrl+Alt+I") -and (@($custom.settings.hotkeyPlan) -contains "Ctrl+Alt+Shift+U"))
    planNoDuplicates = [bool](@($custom.settings.hotkeyPlan).Count -eq 4)
  }
  # 乱写快捷键应被忽略并回落内置候选；尺寸超出范围要夹到 0.8。
  $bad = Invoke-IslandSmoke '{"enabled":true,"scale":0.1,"hotkey":"Ctrl+Banana"}'
  $checks.badHotkeyFallsBack = [bool]($bad.settings.hotkeyPlan[0] -eq "Ctrl+Alt+I")
  $checks.scaleClamped = [bool]([Math]::Abs([double]$bad.settings.scale - 0.8) -lt 0.001)
  ($checks | ConvertTo-Json -Compress)
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
