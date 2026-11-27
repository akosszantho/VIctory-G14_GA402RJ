param(
  [int]$TargetPid,
  [int]$Vk = 0x57,
  [int]$HoldMs = 10000
)
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public class HoldKey {
  public delegate bool CB(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(CB cb, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr h, bool altTab);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  public const uint KEYUP = 2;
}
'@
$h = [IntPtr]::Zero
$cb = [HoldKey+CB]{ param($hwnd, $l)
  [uint32]$p = 0
  [void][HoldKey]::GetWindowThreadProcessId($hwnd, [ref]$p)
  if ($p -eq $TargetPid -and [HoldKey]::IsWindowVisible($hwnd)) {
    $t = New-Object System.Text.StringBuilder 512
    [void][HoldKey]::GetWindowText($hwnd, $t, 512)
    if ($t.ToString() -match 'VIctory') { $script:found = $hwnd }
  }
  return $true
}
$script:found = [IntPtr]::Zero
[void][HoldKey]::EnumWindows($cb, [IntPtr]::Zero)
if ($script:found -eq [IntPtr]::Zero) { throw "No VIctory window for $TargetPid" }
for ($try = 1; $try -le 6; $try++) {
  [void][HoldKey]::ShowWindow($script:found, 9)
  [HoldKey]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
  [void][HoldKey]::BringWindowToTop($script:found)
  [void][HoldKey]::SetForegroundWindow($script:found)
  [void][HoldKey]::SwitchToThisWindow($script:found, $true)
  [HoldKey]::keybd_event(0x12, 0, [HoldKey]::KEYUP, [UIntPtr]::Zero)
  if ([HoldKey]::GetForegroundWindow() -ne $script:found) {
    [uint32]$fgPid = 0
    $fg = [HoldKey]::GetForegroundWindow()
    $my = [HoldKey]::GetCurrentThreadId()
    $fgThread = [HoldKey]::GetWindowThreadProcessId($fg, [ref]$fgPid)
    $gameThread = [HoldKey]::GetWindowThreadProcessId($script:found, [ref]$fgPid)
    [void][HoldKey]::AttachThreadInput($my, $fgThread, $true)
    [void][HoldKey]::AttachThreadInput($my, $gameThread, $true)
    [void][HoldKey]::SetForegroundWindow($script:found)
    [void][HoldKey]::SetWindowPos($script:found, [IntPtr](-1), 0, 0, 0, 0, 0x43)
    [void][HoldKey]::SetWindowPos($script:found, [IntPtr](-2), 0, 0, 0, 0, 0x43)
    [void][HoldKey]::AttachThreadInput($my, $fgThread, $false)
    [void][HoldKey]::AttachThreadInput($my, $gameThread, $false)
  }
  Start-Sleep -Milliseconds 300
  if ([HoldKey]::GetForegroundWindow() -eq $script:found) { break }
}
$focused = [HoldKey]::GetForegroundWindow() -eq $script:found
"focused=$focused vk=0x$('{0:X2}' -f $Vk) hold_ms=$HoldMs"
if (-not $focused) { throw 'Game is not foreground' }
[HoldKey]::keybd_event([byte]$Vk, 0, 0, [UIntPtr]::Zero)
Start-Sleep -Milliseconds 120
"keystate_down=0x$('{0:X4}' -f ([HoldKey]::GetAsyncKeyState($Vk) -band 0xFFFF))"
Start-Sleep -Milliseconds $HoldMs
[HoldKey]::keybd_event([byte]$Vk, 0, [HoldKey]::KEYUP, [UIntPtr]::Zero)
Start-Sleep -Milliseconds 200
"keystate_up=0x$('{0:X4}' -f ([HoldKey]::GetAsyncKeyState($Vk) -band 0xFFFF))"
