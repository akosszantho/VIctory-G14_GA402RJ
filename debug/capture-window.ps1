# Captures RAM/render metrics only while the window title reports a draw count
# inside the requested window. This makes A/B runs comparable even when the
# title's draw count swings by thousands between frames.
param(
  [int]$TargetPid = 0,
  [int]$DrawMin = 600,
  [int]$DrawMax = 1200,
  [double]$FpsMin = 0,
  [int]$TimeoutSec = 330,
  [string]$OutJson = 'C:\Users\akosszantho\Projects\VIctory-7900XTX\debug\metrics-window.json'
)

$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class WinMetrics {
  [StructLayout(LayoutKind.Sequential)] public struct MEM {
    public uint dwLength, dwMemoryLoad;
    public ulong TotalPhys, AvailPhys, TotalPageFile, AvailPageFile, TotalVirtual, AvailVirtual, AvailExtended;
  }
  [DllImport("kernel32.dll")] public static extern bool GlobalMemoryStatusEx(ref MEM m);
}
'@

$deadline = (Get-Date).AddSeconds($TimeoutSec)
$hit = $null
do {
  $p = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
  if (-not $p) { throw "Game $TargetPid exited before the draw window" }
  $title = $p.MainWindowTitle -replace "`e\[[0-9;]*m", ''
  $fps = 0.0; $draws = -1
  if ($title -match '([\d,\.]+) fps') { $fps = [double]($Matches[1] -replace ',', '.') }
  if ($title -match '(\d+) draws/frame') { $draws = [int]$Matches[1] }
  if ($draws -ge $DrawMin -and $draws -le $DrawMax -and $fps -ge $FpsMin) {
    $m = New-Object WinMetrics+MEM
    $m.dwLength = [uint32][Runtime.InteropServices.Marshal]::SizeOf($m)
    [void][WinMetrics]::GlobalMemoryStatusEx([ref]$m)
    $hit = [ordered]@{
      time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
      pid = $TargetPid
      title = $title
      fps = $fps
      draws_per_frame = $draws
      pm_gib = [math]::Round($p.PrivateMemorySize64 / 1GB, 2)
      ws_gib = [math]::Round($p.WorkingSet64 / 1GB, 3)
      phys_avail_gib = [math]::Round($m.AvailPhys / 1GB, 2)
      commit_avail_gib = [math]::Round($m.AvailPageFile / 1GB, 2)
    }
    break
  }
  Start-Sleep -Milliseconds 200
} until ((Get-Date) -gt $deadline)

if (-not $hit) { throw "No frame with draws in [$DrawMin,$DrawMax] before the timeout" }
$hit | ConvertTo-Json | Set-Content -Path $OutJson
$hit | Format-List
