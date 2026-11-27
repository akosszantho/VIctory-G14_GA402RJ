# Phase-based proof of real W input in the controllable game.
#
# A single before/after pair is not enough under a throttled 0.1-4 FPS game:
# the title's own animation changes many pixels between any two frames. This
# script samples three equal-length phases (idle, W held, idle again) and
# compares the per-frame change rate of the W phase with both idle controls.
param(
  [int]$TargetPid = 0,
  [string]$OutDir = 'C:\Users\akosszantho\Projects\VIctory-7900XTX\debug'
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies @('System.Drawing') -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public class WSeq {
  public delegate bool CB(IntPtr h, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool EnumWindows(CB cb, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr h, bool altTab);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SetActiveWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint attachTo, uint attachFrom, bool attach);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  public const uint KEYUP = 2;
  public static long[] Compare(string pa, string pb, int left, int top, int w, int h, int step) {
    using (var a = new System.Drawing.Bitmap(pa))
    using (var b = new System.Drawing.Bitmap(pb)) {
      long changed = 0, sum = 0, n = 0;
      for (int y = top; y < top + h; y += step)
        for (int x = left; x < left + w; x += step) {
          var ca = a.GetPixel(x, y); var cb = b.GetPixel(x, y);
          int d = Math.Abs(ca.R - cb.R) + Math.Abs(ca.G - cb.G) + Math.Abs(ca.B - cb.B);
          if (d > 24) changed++;
          sum += d; n++;
        }
      return new long[] { changed, n, sum };
    }
  }
}
'@

if ($TargetPid -le 0) { throw 'Pass the live victory.exe PID with -TargetPid' }
$script:gameHwnd = [IntPtr]::Zero
$cb = [WSeq+CB]{ param($h, $l)
  [uint32]$p = 0
  [void][WSeq]::GetWindowThreadProcessId($h, [ref]$p)
  if ($p -eq $TargetPid -and [WSeq]::IsWindowVisible($h)) {
    $t = New-Object System.Text.StringBuilder 512
    [void][WSeq]::GetWindowText($h, $t, 512)
    if ($t.ToString() -match 'VIctory') { $script:gameHwnd = $h }
  }
  return $true
}
[void][WSeq]::EnumWindows($cb, [IntPtr]::Zero)
if ($script:gameHwnd -eq [IntPtr]::Zero) { throw "No visible VIctory window for PID $TargetPid" }

function Focus-Game {
  for ($try = 1; $try -le 6; $try++) {
    [void][WSeq]::ShowWindow($script:gameHwnd, 9)
    [WSeq]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
    [void][WSeq]::BringWindowToTop($script:gameHwnd)
    [void][WSeq]::SetForegroundWindow($script:gameHwnd)
    [void][WSeq]::SwitchToThisWindow($script:gameHwnd, $true)
    [WSeq]::keybd_event(0x12, 0, [WSeq]::KEYUP, [UIntPtr]::Zero)
    if ([WSeq]::GetForegroundWindow() -ne $script:gameHwnd) {
      [uint32]$fgPid = 0
      $fg = [WSeq]::GetForegroundWindow()
      $myThread = [WSeq]::GetCurrentThreadId()
      $fgThread = [WSeq]::GetWindowThreadProcessId($fg, [ref]$fgPid)
      $gameThread = [WSeq]::GetWindowThreadProcessId($script:gameHwnd, [ref]$fgPid)
      [void][WSeq]::AttachThreadInput($myThread, $fgThread, $true)
      [void][WSeq]::AttachThreadInput($myThread, $gameThread, $true)
      [void][WSeq]::SetForegroundWindow($script:gameHwnd)
      [void][WSeq]::SetActiveWindow($script:gameHwnd)
      [void][WSeq]::SetWindowPos($script:gameHwnd, [IntPtr](-1), 0, 0, 0, 0, 0x43)
      [void][WSeq]::SetWindowPos($script:gameHwnd, [IntPtr](-2), 0, 0, 0, 0, 0x43)
      [void][WSeq]::AttachThreadInput($myThread, $fgThread, $false)
      [void][WSeq]::AttachThreadInput($myThread, $gameThread, $false)
    }
    Start-Sleep -Milliseconds 350
    if ([WSeq]::GetForegroundWindow() -eq $script:gameHwnd) { return $true }
  }
  return $false
}

function Title {
  $t = New-Object System.Text.StringBuilder 512
  [void][WSeq]::GetWindowText($script:gameHwnd, $t, 512)
  $t.ToString() -replace "`e\[[0-9;]*m", ''
}

$focusOk = Focus-Game
"foreground_is_game=$focusOk"
if (-not $focusOk) { throw 'The game is not foreground; the stand-in pad ignores keys.' }

$r = New-Object WSeq+RECT
[void][WSeq]::GetWindowRect($script:gameHwnd, [ref]$r)
$w = $r.Right - $r.Left; $h = $r.Bottom - $r.Top
$titleBefore = Title
"window=$titleBefore rect=$($r.Left),$($r.Top) ${w}x${h}"

# Equal-length phases, long enough for several rendered frames even at 0.1 FPS.
$frameMs = 500.0
if ($titleBefore -match '([\d,\.]+) ms/frame') { $frameMs = [double]($Matches[1] -replace ',', '.') }
$intervalMs = [int][math]::Min(1500, [math]::Max(400, [math]::Ceiling($frameMs / 2)))
$targetMs = [int][math]::Min(30000, [math]::Max(4000, [math]::Ceiling($frameMs * 4)))
$count = [int][math]::Min(20, [math]::Max(5, [math]::Ceiling($targetMs / $intervalMs)))
"frame_ms=$frameMs interval_ms=$intervalMs samples=$count phase_ms=$($count * $intervalMs)"

function Shot([string]$name) {
  $bmp = New-Object System.Drawing.Bitmap($w, $h)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($r.Left, $r.Top, 0, 0, $bmp.Size)
  $path = Join-Path $OutDir $name
  $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose(); $bmp.Dispose()
  return $path
}

function Phase([string]$prefix) {
  $files = @()
  for ($i = 0; $i -lt $count; $i++) {
    if ([WSeq]::GetForegroundWindow() -ne $script:gameHwnd) {
      [void](Focus-Game)
      if ([WSeq]::GetForegroundWindow() -ne $script:gameHwnd) { throw "Focus lost during phase $prefix" }
    }
    $files += Shot ("wseq-$prefix-{0:d2}.png" -f $i)
    Start-Sleep -Milliseconds $intervalMs
  }
  return $files
}

# A capture at the boundary of a phase can still show the previous frame.
# Drop the first sample of every phase when computing change rates.
function PhaseDiff([string[]]$files, [int[]]$crop) {
  $pct = @(); $means = @()
  for ($i = 1; $i -lt $files.Count; $i++) {
    $d = [WSeq]::Compare($files[$i - 1], $files[$i], $crop[0], $crop[1], $crop[2], $crop[3], $crop[4])
    $pct += 100.0 * $d[0] / $d[1]
    $means += $d[2] / $d[1]
  }
  $first = [WSeq]::Compare($files[0], $files[-1], $crop[0], $crop[1], $crop[2], $crop[3], $crop[4])
  return @{
    pct_mean = [math]::Round(($pct | Measure-Object -Average).Average, 2)
    rgb_mean = [math]::Round(($means | Measure-Object -Average).Average, 2)
    endpoint_pct = [math]::Round(100.0 * $first[0] / $first[1], 2)
    endpoint_rgb = [math]::Round($first[2] / $first[1], 2)
  }
}

$crop = @(400, 160, 800, 480, 4)
$baseFiles = Phase 'idle-before'
$baseTitle = Title

[void][WSeq]::ShowWindow($script:gameHwnd, 9)
[WSeq]::keybd_event(0x57, 0, 0, [UIntPtr]::Zero)  # VK_W down, real key event
Start-Sleep -Milliseconds 120
$keystate = [WSeq]::GetAsyncKeyState(0x57)
"get_async_key_state_w=0x$('{0:X4}' -f ($keystate -band 0xFFFF))"
if ($keystate -ge 0) { throw 'Windows did not report W as held; key event failed.' }
$wFiles = Phase 'w-held'
$wTitle = Title
[WSeq]::keybd_event(0x57, 0, [WSeq]::KEYUP, [UIntPtr]::Zero)
Start-Sleep -Milliseconds 300
$releasedState = [WSeq]::GetAsyncKeyState(0x57)

$releaseFiles = Phase 'idle-after'
$afterTitle = Title

$b = PhaseDiff $baseFiles $crop
$m = PhaseDiff $wFiles $crop
$a = PhaseDiff $releaseFiles $crop

# Conservative: the W phase must change appreciably more than BOTH idle
# controls, in the mean per-frame rate and in the endpoint comparison.
$controlPct = [math]::Max($b.pct_mean, $a.pct_mean)
$controlRgb = [math]::Max($b.rgb_mean, $a.rgb_mean)
$controlEnd = [math]::Max($b.endpoint_pct, $a.endpoint_pct)
$proven = ($m.pct_mean -gt $controlPct * 1.35 + 2) -and
          ($m.rgb_mean -gt $controlRgb * 1.35 + 2) -and
          ($m.endpoint_pct -gt $controlEnd * 1.2 + 3)

$result = [ordered]@{
  time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
  window = $titleBefore
  foreground_is_game = ($([WSeq]::GetForegroundWindow() -eq $script:gameHwnd))
  frame_ms = $frameMs
  interval_ms = $intervalMs
  samples_per_phase = $count
  phase_ms = $count * $intervalMs
  get_async_key_state_w = "0x$('{0:X4}' -f ($keystate -band 0xFFFF))"
  get_async_key_state_after_release = "0x$('{0:X4}' -f ($releasedState -band 0xFFFF))"
  crop = "x=$($crop[0]) y=$($crop[1]) w=$($crop[2]) h=$($crop[3]) step=$($crop[4])"
  title_before_w = $baseTitle
  title_during_w = $wTitle
  title_after_w = $afterTitle
  idle_before = $b
  w_held = $m
  idle_after = $a
  w_movement_proven = [bool]$proven
  images = @($baseFiles[0], $wFiles[-1], $releaseFiles[-1])
}
$json = Join-Path $OutDir 'w-movement-sequence.json'
$result | ConvertTo-Json -Depth 5 | Set-Content -Path $json
$result | Format-List
"json=$json"
