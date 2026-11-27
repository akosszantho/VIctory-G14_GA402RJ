# Proves that a real W keypress moves the controllable character. It captures
# two control frames with no key, then a frame after holding W, and compares a
# central crop that excludes the top-left HUD. Run while Americas is on screen.
param([int]$TargetPid = 24008, [string]$OutDir = 'C:\Users\akosszantho\Projects\VIctory-7900XTX\debug', [switch]$PressEnter)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies @('System.Drawing') -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class WProof {
  public delegate bool CB(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(CB cb, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, System.Text.StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr h, bool altTab);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SetActiveWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint attachTo, uint attachFrom, bool attach);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  public struct RECT { public int Left, Top, Right, Bottom; }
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

$script:gameHwnd = [IntPtr]::Zero
$cb = [WProof+CB]{ param($h, $l)
  [uint32]$p = 0
  [void][WProof]::GetWindowThreadProcessId($h, [ref]$p)
  if ($p -eq $TargetPid -and [WProof]::IsWindowVisible($h)) {
    $t = New-Object System.Text.StringBuilder 512
    [void][WProof]::GetWindowText($h, $t, 512)
    if ($t.ToString() -match 'VIctory') { $script:gameHwnd = $h }
  }
  return $true
}
[void][WProof]::EnumWindows($cb, [IntPtr]::Zero)
if ($script:gameHwnd -eq [IntPtr]::Zero) { throw "No visible VIctory window for PID $TargetPid" }

$r = New-Object WProof+RECT
[void][WProof]::GetWindowRect($script:gameHwnd, [ref]$r)
$w = $r.Right - $r.Left; $h = $r.Bottom - $r.Top
"window hwnd=$($script:gameHwnd) rect=$($r.Left),$($r.Top) ${w}x${h}"
# Windows refuses a plain SetForegroundWindow from a background process. Alt
# opens the focus-change window; AttachThreadInput and a brief topmost flip are
# the fallbacks for desktop-attaching shells.
$focusOk = $false
for ($try = 1; $try -le 6 -and -not $focusOk; $try++) {
  [void][WProof]::ShowWindow($script:gameHwnd, 9)   # SW_RESTORE
  [WProof]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)  # VK_MENU down
  [void][WProof]::BringWindowToTop($script:gameHwnd)
  [void][WProof]::SetForegroundWindow($script:gameHwnd)
  [void][WProof]::SwitchToThisWindow($script:gameHwnd, $true)
  [WProof]::keybd_event(0x12, 0, [WProof]::KEYUP, [UIntPtr]::Zero)
  if ([WProof]::GetForegroundWindow() -ne $script:gameHwnd) {
    [uint32]$fgPid = 0
    $fg = [WProof]::GetForegroundWindow()
    $myThread = [WProof]::GetCurrentThreadId()
    $fgThread = [WProof]::GetWindowThreadProcessId($fg, [ref]$fgPid)
    $gameThread = [WProof]::GetWindowThreadProcessId($script:gameHwnd, [ref]$fgPid)
    [void][WProof]::AttachThreadInput($myThread, $fgThread, $true)
    [void][WProof]::AttachThreadInput($myThread, $gameThread, $true)
    [void][WProof]::SetForegroundWindow($script:gameHwnd)
    [void][WProof]::SetActiveWindow($script:gameHwnd)
    [void][WProof]::SetWindowPos($script:gameHwnd, [IntPtr](-1), 0, 0, 0, 0, 0x43)
    [void][WProof]::SetWindowPos($script:gameHwnd, [IntPtr](-2), 0, 0, 0, 0, 0x43)
    [void][WProof]::AttachThreadInput($myThread, $fgThread, $false)
    [void][WProof]::AttachThreadInput($myThread, $gameThread, $false)
  }
  Start-Sleep -Milliseconds 400
  $focusOk = ([WProof]::GetForegroundWindow() -eq $script:gameHwnd)
}
"foreground_is_game=$focusOk"
if (-not $focusOk) { throw 'The game is not the foreground window; W would be ignored.' }

function Shot([string]$name) {
  $bmp = New-Object System.Drawing.Bitmap($w, $h)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($r.Left, $r.Top, 0, 0, $bmp.Size)
  $path = Join-Path $OutDir $name
  $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose(); $bmp.Dispose()
  return $path
}

function Title {
  $t = New-Object System.Text.StringBuilder 512
  [void][WProof]::GetWindowText($script:gameHwnd, $t, 512)
  return $t.ToString()
}

# The title screen needs Enter before the character is controllable. Earlier
# runs only pressed W while still on the splash/menu, so they proved nothing.
$enterReport = @()
if ($PressEnter) {
  $menuShot = Shot 'game-menu-before-enter.png'
  for ($i = 1; $i -le 3; $i++) {
    if ([WProof]::GetForegroundWindow() -ne $script:gameHwnd) {
      [void][WProof]::SetForegroundWindow($script:gameHwnd)
    }
    [WProof]::keybd_event(0x0D, 0x1c, 0, [UIntPtr]::Zero)  # VK_RETURN down
    Start-Sleep -Milliseconds 90
    [WProof]::keybd_event(0x0D, 0x1c, [WProof]::KEYUP, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 1100
    $enterReport += "enter$i=$((Title) -replace "`e\[[0-9;]*m",'')"
  }
  $afterEnter = Shot 'game-after-enter.png'
  "menu_shot=$menuShot"
  $enterReport
  "after_enter_shot=$afterEnter"
}

$titleBefore = Title
# Under memory pressure one frame can take seconds. Waiting fixed 0.9-1.4 s
# compares the same frame three times, which proves nothing.
$frameMs = 500.0
if ($titleBefore -match '([\d,\.]+) ms/frame') { $frameMs = [double]($Matches[1] -replace ',', '.') }
$settleMs = [int][math]::Min(30000, [math]::Max(900, [math]::Ceiling($frameMs * 1.5)))
$holdMs = [int][math]::Min(30000, [math]::Max(1400, [math]::Ceiling($frameMs * 2)))
"frame_ms=$frameMs settle_ms=$settleMs hold_ms=$holdMs"
$p1 = Shot 'game-before-1.png'
Start-Sleep -Milliseconds $settleMs
$p2 = Shot 'game-before-2.png'
$titleBeforeW = Title

# Real physical W press: the game reads GetAsyncKeyState(VK_W) while focused.
[WProof]::keybd_event(0x57, 0, 0, [UIntPtr]::Zero)
Start-Sleep -Milliseconds $holdMs
[WProof]::keybd_event(0x57, 0, [WProof]::KEYUP, [UIntPtr]::Zero)
Start-Sleep -Milliseconds $settleMs
$p3 = Shot 'game-after-w.png'
$titleAfter = Title

# Central crop: skips the top-left HUD panel (FPS/VRAM/RAM).
$crop = @(400, 160, 800, 480, 4)
$noise = [WProof]::Compare($p1, $p2, $crop[0], $crop[1], $crop[2], $crop[3], $crop[4])
$signal = [WProof]::Compare($p2, $p3, $crop[0], $crop[1], $crop[2], $crop[3], $crop[4])
$noisePct = [math]::Round(100.0 * $noise[0] / $noise[1], 2)
$signalPct = [math]::Round(100.0 * $signal[0] / $signal[1], 2)
$noiseMean = [math]::Round($noise[2] / $noise[1], 2)
$signalMean = [math]::Round($signal[2] / $signal[1], 2)

$result = [ordered]@{
  time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
  window = $titleBefore
  enter_report = $enterReport
  title_before_w = $titleBeforeW
  title_after_w = $titleAfter
  crop = "x=$($crop[0]) y=$($crop[1]) w=$($crop[2]) h=$($crop[3]) step=$($crop[4])"
  frame_ms = $frameMs
  settle_ms = $settleMs
  hold_ms = $holdMs
  samples = $noise[1]
  control_changed_pct = $noisePct
  control_mean_rgb_delta = $noiseMean
  after_w_changed_pct = $signalPct
  after_w_mean_rgb_delta = $signalMean
  w_movement_proven = ($signalPct -gt ($noisePct + 3) -and $signalMean -gt ($noiseMean + 4))
  images = @('game-before-1.png', 'game-before-2.png', 'game-after-w.png')
}
$json = Join-Path $OutDir 'w-movement-proof.json'
$result | ConvertTo-Json -Depth 4 | Out-File $json -Encoding UTF8
$result | Format-List
"json=$json"
