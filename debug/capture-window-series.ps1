# Collects several RAM/render samples only while the window title reports a
# draw count and fps inside the requested window. A/B runs use identical
# windows so a loading/cutscene frame cannot decide the comparison.
param(
  [int]$TargetPid = 0,
  [int]$DrawMin = 500,
  [int]$DrawMax = 2500,
  [double]$FpsMin = 0.5,
  [int]$Samples = 8,
  [int]$IntervalMs = 500,
  [int]$TimeoutSec = 300,
  [string]$Variant = 'baseline',
  [string]$OutJson = 'C:\Users\akosszantho\Projects\VIctory-7900XTX\debug\metrics-window-series.json'
)

$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class WinSeriesMetrics {
  [StructLayout(LayoutKind.Sequential)] public struct MEM {
    public uint dwLength, dwMemoryLoad;
    public ulong TotalPhys, AvailPhys, TotalPageFile, AvailPageFile, TotalVirtual, AvailVirtual, AvailExtended;
  }
  [DllImport("kernel32.dll")] public static extern bool GlobalMemoryStatusEx(ref MEM m);
}
'@

function Get-Sample {
  $p = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
  if (-not $p) { return $null }
  $title = $p.MainWindowTitle -replace "`e\[[0-9;]*m", ''
  $fps = 0.0; $draws = -1
  if ($title -match '([\d,\.]+) fps') { $fps = [double]($Matches[1] -replace ',', '.') }
  if ($title -match '(\d+) draws/frame') { $draws = [int]$Matches[1] }
  if ($draws -lt $DrawMin -or $draws -gt $DrawMax -or $fps -lt $FpsMin) { return $null }
  $m = New-Object WinSeriesMetrics+MEM
  $m.dwLength = [uint32][Runtime.InteropServices.Marshal]::SizeOf($m)
  [void][WinSeriesMetrics]::GlobalMemoryStatusEx([ref]$m)
  return [pscustomobject][ordered]@{
    time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    variant = $Variant
    pid = $TargetPid
    title = $title
    fps = $fps
    draws_per_frame = $draws
    pm_gib = [math]::Round($p.PrivateMemorySize64 / 1GB, 2)
    ws_gib = [math]::Round($p.WorkingSet64 / 1GB, 3)
    phys_avail_gib = [math]::Round($m.AvailPhys / 1GB, 2)
    commit_avail_gib = [math]::Round($m.AvailPageFile / 1GB, 2)
  }
}

function Median($values) {
  $sorted = @($values | Sort-Object)
  $n = $sorted.Count
  if ($n -eq 0) { return [double]::NaN }
  if ($n % 2 -eq 1) { return [double]$sorted[[int]($n / 2)] }
  return ([double]$sorted[$n / 2 - 1] + [double]$sorted[$n / 2]) / 2.0
}

function Mean($values) {
  $arr = @($values)
  if ($arr.Count -eq 0) { return [double]::NaN }
  $sum = 0.0
  foreach ($v in $arr) { $sum += [double]$v }
  return $sum / $arr.Count
}

$deadline = (Get-Date).AddSeconds($TimeoutSec)
$first = $null
do {
  $first = Get-Sample
  if ($first) { break }
  Start-Sleep -Milliseconds 200
} until ((Get-Date) -gt $deadline)
if (-not $first) { throw "No frame with draws in [$DrawMin,$DrawMax] and fps >= $FpsMin before timeout" }

$sampleList = @($first)
$skipped = 0
for ($i = 1; $i -lt $Samples; $i++) {
  Start-Sleep -Milliseconds $IntervalMs
  $s = Get-Sample
  if ($s) { $sampleList += $s } else { $skipped++ }
}
if ($sampleList.Count -lt 3) { throw "Only $($sampleList.Count) usable samples; need at least 3" }

$pm = @($sampleList | ForEach-Object { [double]$_.pm_gib })
$ws = @($sampleList | ForEach-Object { [double]$_.ws_gib })
$phys = @($sampleList | ForEach-Object { [double]$_.phys_avail_gib })
$commit = @($sampleList | ForEach-Object { [double]$_.commit_avail_gib })
$drawValues = @($sampleList | ForEach-Object { [double]$_.draws_per_frame })
$fpsValues = @($sampleList | ForEach-Object { [double]$_.fps })

$result = [ordered]@{
  time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
  variant = $Variant
  pid = $TargetPid
  window = "draws=[$DrawMin,$DrawMax], fps>=$FpsMin"
  requested_samples = $Samples
  usable_samples = $sampleList.Count
  skipped_samples = $skipped
  pm_median_gib = [math]::Round((Median $pm), 2)
  pm_mean_gib = [math]::Round((Mean $pm), 2)
  pm_min_gib = [math]::Round(($pm | Measure-Object -Minimum).Minimum, 2)
  pm_max_gib = [math]::Round(($pm | Measure-Object -Maximum).Maximum, 2)
  ws_median_gib = [math]::Round((Median $ws), 3)
  phys_avail_median_gib = [math]::Round((Median $phys), 2)
  commit_avail_median_gib = [math]::Round((Median $commit), 2)
  draws_median = [math]::Round((Median $drawValues), 0)
  fps_median = [math]::Round((Median $fpsValues), 2)
  samples = $sampleList
}
$result | ConvertTo-Json -Depth 5 | Set-Content -Path $OutJson
$result | Select-Object -Property * -ExcludeProperty samples | Format-List
