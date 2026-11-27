# Captures comparable before/after RAM and rendering metrics for one title run.
# Focuses the game, optionally presses Enter once to leave the splash, waits for
# real gameplay draw counts, then records the window title, PM, WS and host
# memory headroom into a JSON file.
param(
  [int]$TargetPid = 0,
  [string]$OutJson = 'C:\Users\akosszantho\Projects\VIctory-7900XTX\debug\metrics.json',
  [int]$WaitDraws = 500,
  [int]$TimeoutSec = 330,
  [switch]$PressEnter
)

$ErrorActionPreference = 'Stop'
Add-Type -ReferencedAssemblies @('System.Drawing') -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class CapMetrics {
  public delegate bool CB(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(CB cb, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, System.Text.StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr h, bool altTab);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SetActiveWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [StructLayout(LayoutKind.Sequential)] public struct MEM {
    public uint dwLength, dwMemoryLoad;
    public ulong TotalPhys, AvailPhys, TotalPageFile, AvailPageFile, TotalVirtual, AvailVirtual, AvailExtended;
  }
  [DllImport("kernel32.dll")] public static extern bool GlobalMemoryStatusEx(ref MEM m);
  public const uint KEYUP = 2;
}
'@

if ($TargetPid -le 0) {
  $p = Get-Process victory -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match 'Americas' } | Select-Object -First 1
  if (-not $p) { throw 'No victory window with Americas' }
  $TargetPid = $p.Id
}

$script:hwnd = [IntPtr]::Zero
$cb = [CapMetrics+CB]{ param($h, $l)
  [uint32]$p = 0
  [void][CapMetrics]::GetWindowThreadProcessId($h, [ref]$p)
  if ($p -eq $TargetPid -and [CapMetrics]::IsWindowVisible($h)) {
    $t = New-Object System.Text.StringBuilder 512
    [void][CapMetrics]::GetWindowText($h, $t, 512)
    if ($t.ToString() -match 'VIctory') { $script:hwnd = $h }
  }
  return $true
}

$deadline = (Get-Date).AddSeconds($TimeoutSec)
do {
  [void][CapMetrics]::EnumWindows($cb, [IntPtr]::Zero)
  if ($script:hwnd -eq [IntPtr]::Zero) { Start-Sleep -Milliseconds 1000 }
} until ($script:hwnd -ne [IntPtr]::Zero -or (Get-Date) -gt $deadline)
if ($script:hwnd -eq [IntPtr]::Zero) { throw "No visible VIctory window for PID $TargetPid" }

function Title {
  $t = New-Object System.Text.StringBuilder 512
  [void][CapMetrics]::GetWindowText($script:hwnd, $t, 512)
  return $t.ToString()
}

$focused = $false
for ($try = 1; $try -le 6 -and -not $focused; $try++) {
  [void][CapMetrics]::ShowWindow($script:hwnd, 9)
  [CapMetrics]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
  [void][CapMetrics]::BringWindowToTop($script:hwnd)
  [void][CapMetrics]::SetForegroundWindow($script:hwnd)
  [void][CapMetrics]::SwitchToThisWindow($script:hwnd, $true)
  [CapMetrics]::keybd_event(0x12, 0, [CapMetrics]::KEYUP, [UIntPtr]::Zero)
  if ([CapMetrics]::GetForegroundWindow() -ne $script:hwnd) {
    [uint32]$fgPid = 0
    $fg = [CapMetrics]::GetForegroundWindow()
    $fgThread = [CapMetrics]::GetWindowThreadProcessId($fg, [ref]$fgPid)
    $gameThread = [CapMetrics]::GetWindowThreadProcessId($script:hwnd, [ref]$fgPid)
    [void][CapMetrics]::AttachThreadInput([CapMetrics]::GetCurrentThreadId(), $fgThread, $true)
    [void][CapMetrics]::AttachThreadInput([CapMetrics]::GetCurrentThreadId(), $gameThread, $true)
    [void][CapMetrics]::SetForegroundWindow($script:hwnd)
    [void][CapMetrics]::SetActiveWindow($script:hwnd)
    # A brief topmost flip defeats a terminal that keeps itself above the game.
    [void][CapMetrics]::SetWindowPos($script:hwnd, [IntPtr](-1), 0, 0, 0, 0, 0x43)
    [void][CapMetrics]::SetWindowPos($script:hwnd, [IntPtr](-2), 0, 0, 0, 0, 0x43)
    [void][CapMetrics]::AttachThreadInput([CapMetrics]::GetCurrentThreadId(), $fgThread, $false)
    [void][CapMetrics]::AttachThreadInput([CapMetrics]::GetCurrentThreadId(), $gameThread, $false)
  }
  Start-Sleep -Milliseconds 400
  $focused = [CapMetrics]::GetForegroundWindow() -eq $script:hwnd
}
if (-not $focused) { throw 'Game is not foreground; input would be ignored' }

if ($PressEnter) {
  [CapMetrics]::keybd_event(0x0D, 0x1c, 0, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 90
  [CapMetrics]::keybd_event(0x0D, 0x1c, [CapMetrics]::KEYUP, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 1200
}

$title = Title
do {
  $title = Title
  if ($title -match '(\d+) draws/frame') {
    $draws = [int]$Matches[1]
    if ($draws -ge $WaitDraws) { break }
  }
  $g = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
  if (-not $g) { throw 'Game exited before reaching the requested draw count' }
  Start-Sleep -Seconds 2
} until ((Get-Date) -gt $deadline)

$g = Get-Process -Id $TargetPid -ErrorAction Stop
$m = New-Object CapMetrics+MEM
$m.dwLength = [uint32][Runtime.InteropServices.Marshal]::SizeOf($m)
[void][CapMetrics]::GlobalMemoryStatusEx([ref]$m)
$title = Title
$fps = 0.0; $draws = 0
if ($title -match '([\d,\.]+) fps') { $fps = [double]($Matches[1] -replace ',', '.') }
if ($title -match '(\d+) draws/frame') { $draws = [int]$Matches[1] }

$result = [ordered]@{
  time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
  pid = $TargetPid
  title = $title
  fps = $fps
  draws_per_frame = $draws
  pm_gib = [math]::Round($g.PrivateMemorySize64 / 1GB, 2)
  ws_gib = [math]::Round($g.WorkingSet64 / 1GB, 3)
  phys_avail_gib = [math]::Round($m.AvailPhys / 1GB, 2)
  commit_avail_gib = [math]::Round($m.AvailPageFile / 1GB, 2)
  focused = $focused
  pressed_enter = [bool]$PressEnter
}
$result | ConvertTo-Json | Set-Content -Path $OutJson
$result | Format-List
