# Repeatable A/B bench for this launcher.
# Launches play-gta6.ps1 with explicit overrides, waits, captures window shots,
# then summarizes fps and host-memory errors. Does not edit the launcher scripts.
param(
  [Parameter(Mandatory = $true)][string]$Label,
  [ValidateSet('diag', 'release')][string]$Build = 'release',
  [hashtable]$More = @{},
  [int]$WaitSeconds = 90,
  [int]$Shots = 3,
  [int]$IntervalSec = 6
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class BenchRect {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  public struct WindowInfo {
    public IntPtr H; public uint Pid; public string Title; public string Class;
    public int L, T, R, B;
    public int Area { get { return Math.Max(0, R - L) * Math.Max(0, B - T); } }
  }
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  // The title's input window is hidden while the HUD terminal is visible, so
  // enumerate all top-level windows and let the caller filter by game PID.
  public static WindowInfo[] All() {
    var found = new List<WindowInfo>();
    EnumWindows((h, l) => {
      var title = new StringBuilder(512); GetWindowText(h, title, title.Capacity);
      var cls = new StringBuilder(256); GetClassName(h, cls, cls.Capacity);
      uint pid; GetWindowThreadProcessId(h, out pid);
      RECT r; GetWindowRect(h, out r);
      found.Add(new WindowInfo {
        H = h, Pid = pid, Title = title.ToString(), Class = cls.ToString(),
        L = r.L, T = r.T, R = r.R, B = r.B
      });
      return true;
    }, IntPtr.Zero);
    return found.ToArray();
  }
}
'@

$root = Split-Path -Parent $PSScriptRoot
$wrapper = Join-Path $PSScriptRoot 'play-gta6.ps1'
$keep = 'C:\Users\akosszantho\AppData\Local\Temp\opencode'
if (-not (Test-Path -LiteralPath $wrapper)) { throw "wrapper not found: $wrapper" }

# play.ps1 does not build; require a binary newer than every source file,
# otherwise the A/B is measuring a stale tree (seen at 22:53 vs 22:54).
$exe = Join-Path $root "target\$Build\victory.exe"
if (-not (Test-Path -LiteralPath $exe)) { throw "binary not found: $exe (build -Build $Build first)" }
$newest = @(Get-ChildItem -LiteralPath (Join-Path $root 'crates') -Recurse -File -Filter '*.rs' |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1)
$exeItem = Get-Item -LiteralPath $exe
if ($newest.Count -gt 0 -and $newest[0].LastWriteTime -gt $exeItem.LastWriteTime) {
  throw "binary older than source: $exe ($($exeItem.LastWriteTime)) < $($newest[0].FullName) ($($newest[0].LastWriteTime))"
}
"binary=$exe root=$root mtime=$($exeItem.LastWriteTime) sha256=$((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash)"

$running = @(Get-CimInstance Win32_Process -Filter "Name='victory.exe' OR Name='game_scarlett_master.exe'")
if ($running.Count -gt 0) { throw "game already running; refusing to start a second instance" }

foreach ($f in @($wrapper, (Join-Path $PSScriptRoot 'play.ps1'))) {
  $errs = $null
  $null = [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$null, [ref]$errs)
  if ($errs.Count -gt 0) { throw "parse errors in $f : $($errs.Count)" }
}

$entries = @()
foreach ($k in @($More.Keys | Sort-Object)) {
  $v = [string]$More[$k]
  if ($v -match "'") { throw "override value contains a quote: $k" }
  $entries += "  $k = '$v'"
}
$launcher = Join-Path $keep "bench-$Label-launch.ps1"
@(
  '& ' + "'" + $wrapper + "'" + ' -Build ' + $Build + ' -More @{'
  $entries
  '}'
  'exit $LASTEXITCODE'
) | Set-Content -LiteralPath $launcher -Encoding utf8

$out = Join-Path $keep "bench-$Label-wrapper.out"
$err = Join-Path $keep "bench-$Label-launch.err"
$argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $launcher + '"'
$proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -PassThru `
  -RedirectStandardOutput $out -RedirectStandardError $err -WindowStyle Hidden
"launched label=$Label pid=$($proc.Id) overrides=$($More.Count)"

# The title's known host-list fatal ends the process at about 90 s, so take
# the shots while gameplay is still alive, then wait out the full window for
# the logs. The remaining wait is unchanged for the A/B timing comparison.
$shotAt = [Math]::Min($WaitSeconds, 75)
Start-Sleep -Seconds $shotAt

for ($i = 1; $i -le $Shots; $i++) {
  # The title's real window is hidden behind the HUD terminal; find it by the
  # game process IDs and class, then capture its client area directly.
  $gamePids = @(Get-CimInstance Win32_Process -Filter "Name='victory.exe' OR Name='game_scarlett_master.exe'" | ForEach-Object { [int]$_.ProcessId })
  $windows = @([BenchRect]::All() | Where-Object { $gamePids -contains [int]$_.Pid } | Sort-Object Area -Descending)
  $candidates = @($windows | Where-Object { $_.Class -eq 'sgaWindowClass' })
  if ($candidates.Count -eq 0) { $candidates = @($windows | Where-Object { $_.Area -gt 0 }) }
  "gamepids=$($gamePids -join ',') windows=$($windows.Count) candidates=$($candidates.Count) " +
    (($windows | Select-Object -First 6 | ForEach-Object { "pid=$($_.Pid) '$($_.Title)' class=$($_.Class) area=$($_.Area)" }) -join ' | ')
  if ($candidates.Count -eq 0) { "NO_WINDOW_$i"; break }
  $w = $candidates[0]
  $r = New-Object BenchRect+RECT
  [void][BenchRect]::GetWindowRect($w.H, [ref]$r)
  $rw = $r.R - $r.L; $rh = $r.B - $r.T
  if ($rw -le 0 -or $rh -le 0) { "NO_WINDOW_$i"; break }
  $shot = Join-Path $keep "bench-$Label-$i.png"
  $bmp = New-Object System.Drawing.Bitmap($rw, $rh)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $hdc = $g.GetHdc()
  $ok = [BenchRect]::PrintWindow($w.H, $hdc, 2)
  $g.ReleaseHdc($hdc)
  $g.Dispose()
  $bmp.Save($shot, [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
  if (-not $ok) { "PRINT_FAILED_$i title=$($w.Title) class=$($w.Class)"; continue }

  $bmp = [System.Drawing.Bitmap]::FromFile($shot)
  $x0 = 0; $y0 = 0
  $x1 = $bmp.Width; $y1 = $bmp.Height
  $n = 0; $sum = 0.0; $black = 0; $bright = 0
  for ($y = $y0; $y -lt $y1; $y += 4) {
    for ($x = $x0; $x -lt $x1; $x += 4) {
      $c = $bmp.GetPixel($x, $y)
      $l = 0.2126 * $c.R + 0.7152 * $c.G + 0.0722 * $c.B
      $sum += $l; $n++
      if ($l -lt 8) { $black++ }
      if ($l -gt 80) { $bright++ }
    }
  }
  $bmp.Dispose()
  if ($n -gt 0) {
    "shot=$i title=$($w.Title) class=$($w.Class) rect=$($r.L),$($r.T),$($r.R),$($r.B) pixels=$n avg_luma=$([math]::Round($sum / $n, 2)) near_black=$([math]::Round(100 * $black / $n, 1))pct bright=$([math]::Round(100 * $bright / $n, 1))pct"
  }
  if ($i -lt $Shots) { Start-Sleep -Seconds $IntervalSec }
}

$leftToWait = $WaitSeconds - $shotAt - ($Shots - 1) * $IntervalSec
if ($leftToWait -gt 0) { Start-Sleep -Seconds $leftToWait }

# play.ps1 replays the child logs only after the game exits; we stop the
# wrapper at the end of the window, so snapshot both streams BEFORE that.
$childOut = Join-Path $env:TEMP 'victory-child.stdout.log'
$childErr = Join-Path $env:TEMP 'victory-child.stderr.log'
$copied = @()
foreach ($pair in @(
    @($childOut, "bench-$Label-child.stdout.log"),
    @($childErr, "bench-$Label-child.stderr.log")
)) {
  if (Test-Path -LiteralPath $pair[0]) {
    $dest = Join-Path $keep $pair[1]
    Copy-Item -LiteralPath $pair[0] -Destination $dest -Force
    $copied += $dest
  }
}
$wd = Join-Path $root 'scripts\play-watchdog.log'
if (Test-Path -LiteralPath $wd) {
  Copy-Item -LiteralPath $wd -Destination (Join-Path $keep "watchdog-bench-$Label.log") -Force
}

$combined = Join-Path $keep "bench-$Label-run.out"
$parts = @()
if (Test-Path -LiteralPath $out) { $parts += $out }
$parts += $copied
$writer = [System.IO.File]::CreateText($combined)
try {
  foreach ($f in $parts) {
    # Start-Process still holds the wrapper log open; read with ReadWrite sharing.
    $fs = [System.IO.File]::Open($f, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
      $reader = New-Object System.IO.StreamReader($fs)
      try {
        while (($line = $reader.ReadLine()) -ne $null) { $writer.WriteLine($line) }
      } finally { $reader.Dispose() }
    } finally { $fs.Dispose() }
  }
} finally { $writer.Dispose() }

if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 2
foreach ($nm in @('victory', 'game_scarlett_master')) {
  Get-Process -Name $nm -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

$esc = [string][char]27
$lines = @(Get-Content -LiteralPath $combined -ErrorAction SilentlyContinue | ForEach-Object { $_ -replace "$esc\[[0-9;]*m", '' })
"--- fps (last 12) ---"
@($lines | Where-Object { $_ -match 'fps,' }) | Select-Object -Last 12 | ForEach-Object {
  $t = if ($_ -match '^(2026-[0-9T:.+-]+Z)') { $Matches[1].Substring(11, 8) } else { '?' }
  $f = if ($_ -match '([0-9]+\.[0-9]+) fps,') { $Matches[1] } else { '?' }
  $d = if ($_ -match '([0-9]+) draws/frame') { $Matches[1] } else { '?' }
  $u = if ($_ -match 'uploaded so far \((\d+) MB\), (\d+) waiting') { "up=$($Matches[1])MB wait=$($Matches[2])" } else { '' }
  "$t fps=$f draws=$d $u"
}
"--- error counts ---"
foreach ($p in @('no upload buffer', 'no shared buffer', 'host GPU failure', '0x887A', 'device removal', '0x8007000E')) {
  "$p : $(@($lines | Select-String -Pattern $p -SimpleMatch).Count)"
}
"--- autoenter ---"
@($lines | Select-String -Pattern 'AutoEnter' -SimpleMatch) | Select-Object -Last 3 | ForEach-Object { $_.Line }
$fpsCount = @($lines | Where-Object { $_ -match 'fps,' }).Count
$memCount = @($lines | Where-Object { $_ -match 'memory census' }).Count
"log_check fps=$fpsCount memory_census=$memCount"
if ($fpsCount -eq 0 -or $memCount -eq 0) {
  throw "log check failed for ${Label}: fps=$fpsCount memory_census=$memCount (see $combined)"
}
"done label=$Label log=$combined"
