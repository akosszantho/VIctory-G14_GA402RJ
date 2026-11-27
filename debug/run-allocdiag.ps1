# Graphics-minimum run: every safe graphics/shadow-copy knob lowered.: log free/standby/commit, enter the menu once, and let the
# world load run while the guards watch commit and *available* physical RAM.
Set-Location 'C:\Users\akosszantho\Projects\VIctory-7900XTX'
$dir = 'C:\Users\akosszantho\AppData\Local\Temp\opencode'
$gameLog = Join-Path $dir 'victory-allocdiag.log'
$monLog = Join-Path $dir 'victory-allocdiag-monitor.log'
$enterLog = Join-Path $dir 'victory-allocdiag-enter.log'
$exe = 'C:\Users\akosszantho\Desktop\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'

$monitor = Start-Job -Name 'graphicsmin-monitor' -ArgumentList @($monLog) -ScriptBlock {
    param($log)
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Sequential)]
public struct MEMORYSTATUSEX3 {
    public uint dwLength;
    public uint dwMemoryLoad;
    public ulong ullTotalPhys;
    public ulong ullAvailPhys;
    public ulong ullTotalPageFile;
    public ulong ullAvailPageFile;
    public ulong ullTotalVirtual;
    public ulong ullAvailVirtual;
    public ulong ullAvailExtendedVirtual;
}
public static class Mem3 {
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX3 status);
}
'@
    "START $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" | Out-File $log -Encoding UTF8
    while ($true) {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($os) {
            $free = [double]$os.FreePhysicalMemory / 1MB
            $commit = [double]$os.FreeVirtualMemory / 1MB
            $st = New-Object MEMORYSTATUSEX3
            $st.dwLength = [uint32][System.Runtime.InteropServices.Marshal]::SizeOf($st)
            [void][Mem3]::GlobalMemoryStatusEx([ref]$st)
            $avail = [double]$st.ullAvailPhys / 1GB
            $p = Get-Process victory -ErrorAction SilentlyContinue | Select-Object -First 1
            $pm = if ($p) { [math]::Round([double]$p.PrivateMemorySize64 / 1GB, 2) } else { 0 }
            $ws = if ($p) { [math]::Round([double]$p.WorkingSet64 / 1GB, 2) } else { 0 }
            $title = if ($p) { $p.MainWindowTitle } else { '-' }
            "{0} free={1} avail={2} commit={3} PM={4} WS={5} {6}" -f `
                (Get-Date -Format 'HH:mm:ss'), [math]::Round($free, 2), [math]::Round($avail, 2),
                [math]::Round($commit, 2), $pm, $ws, $title | Out-File $log -Encoding UTF8 -Append
            # Backstop only: the launcher's watchdog throttles at 1.0 GiB commit
            # or 0.5 GiB available and stops after its 90 s ceiling. This job
            # only kills well below that, so throttling gets a real chance.
            if ($commit -lt 0.1 -or $avail -lt 0.02) {
                "EXTERNAL_SAFETY_STOP free=$([math]::Round($free,2)) avail=$([math]::Round($avail,2)) commit=$([math]::Round($commit,2))" |
                    Out-File $log -Encoding UTF8 -Append
                Get-Process victory -ErrorAction SilentlyContinue | Stop-Process -Force
                break
            }
        }
        Start-Sleep -Milliseconds 400
    }
}

$stopper = Start-Job -Name 'allocdiag-stop' -ScriptBlock {
    Start-Sleep -Seconds 360
    "$(Get-Date -Format 'HH:mm:ss') HARD_STOP 360s" | Out-File 'C:\Users\akosszantho\AppData\Local\Temp\opencode\victory-allocdiag-monitor.log' -Encoding UTF8 -Append
    Get-Process victory -ErrorAction SilentlyContinue | Stop-Process -Force
}

$enter = Start-Job -Name 'graphicsmin-enter' -ArgumentList @($enterLog, $dir) -ScriptBlock {
    param($log, $dir)
    function L($m) { "$(Get-Date -Format 'HH:mm:ss') $m" | Out-File $log -Encoding UTF8 -Append }
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public class K6 {
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
}
"@
    function Shot([string]$name) {
        try {
            $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
            $bmp = New-Object System.Drawing.Bitmap($b.Width, $b.Height)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $g.CopyFromScreen($b.X, $b.Y, 0, 0, $bmp.Size)
            $path = Join-Path $dir $name
            $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
            $g.Dispose(); $bmp.Dispose()
            L "screenshot $path"
        } catch { L "screenshot failed: $_" }
    }
    L 'enter job started'
    $deadline = (Get-Date).AddMinutes(10)
    $readySince = $null
    $pressed = 0
    while ((Get-Date) -lt $deadline -and $pressed -lt 1) {
        $w = Get-Process victory -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match 'Americas' } | Select-Object -First 1
        if (-not $w) { $readySince = $null; Start-Sleep -Milliseconds 500; continue }
        if (-not ($w.MainWindowTitle -match '(?:9|10|11) draws/frame')) {
            $readySince = $null
            Start-Sleep -Milliseconds 500
            continue
        }
        if (-not $readySince) { $readySince = Get-Date; L "candidate: $($w.MainWindowTitle)" }
        if ((Get-Date) -lt $readySince.AddSeconds(2)) { Start-Sleep -Milliseconds 500; continue }
        Shot 'graphicsmin-menu.png'
        [K6]::keybd_event(0x12, 0x38, 0, [UIntPtr]::Zero)
        [K6]::keybd_event(0x12, 0x38, 2, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 100
        $fg = [K6]::GetForegroundWindow()
        $fgPid = [uint32]0
        $fgThread = [K6]::GetWindowThreadProcessId($fg, [ref]$fgPid)
        $myThread = [K6]::GetCurrentThreadId()
        [void][K6]::AttachThreadInput($myThread, $fgThread, $true)
        try {
            $ws = New-Object -ComObject WScript.Shell
            $ok = $ws.AppActivate($w.Id)
            Start-Sleep -Milliseconds 300
        } finally {
            [void][K6]::AttachThreadInput($myThread, $fgThread, $false)
        }
        $curFg = [K6]::GetForegroundWindow()
        if ($curFg -eq $w.MainWindowHandle -or $curFg -eq [IntPtr]::Zero) {
            [K6]::keybd_event(0x0D, 0x1c, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 60
            [K6]::keybd_event(0x0D, 0x1c, 2, [UIntPtr]::Zero)
            $pressed++
            L "ENTER sent $($w.MainWindowTitle)"
        } else {
            L "skip: fg=$curFg not target"
            Start-Sleep -Milliseconds 500
        }
    }
    # Wait for a stable, low-draw gameplay frame instead of the loading burst.
    # While the watchdog has the title suspended its caption stops updating,
    # so a stable caption also means the title is really running again.
    $playDeadline = (Get-Date).AddMinutes(15)
    $stableSince = $null
    $tick = 0
    $p = $null
    while ((Get-Date) -lt $playDeadline) {
        $p = Get-Process victory -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match 'Americas' } | Select-Object -First 1
        $title = if ($p) { $p.MainWindowTitle } else { '' }
        $fps = 0.0; $draws = 999999
        if ($title -match '(\d+(?:\.\d+)?) fps') { $fps = [double]$matches[1] }
        if ($title -match '(\d+) draws/frame') { $draws = [int]$matches[1] }
        if ($p -and $fps -ge 20 -and $draws -le 20) {
            if (-not $stableSince) { $stableSince = Get-Date; L "stable candidate: $title" }
            if ((Get-Date) -ge $stableSince.AddSeconds(8)) { break }
        } else {
            $stableSince = $null
        }
        $tick++
        if ($tick % 120 -eq 0) { L "waiting for stable play: $title"; Shot ("graphicsmin-wait{0:D3}.png" -f $tick) }
        Start-Sleep -Milliseconds 500
    }
    if (-not $p) {
        L 'title gone while waiting for stable play'
    } else {
        L "testing input at: $($p.MainWindowTitle)"
        Shot 'graphicsmin-beforeW.png'
        Start-Sleep -Seconds 2
        Shot 'graphicsmin-idle2s.png'
        $fg = [K6]::GetForegroundWindow()
        $fgPid = [uint32]0
        $fgThread = [K6]::GetWindowThreadProcessId($fg, [ref]$fgPid)
        $myThread = [K6]::GetCurrentThreadId()
        [void][K6]::AttachThreadInput($myThread, $fgThread, $true)
        try {
            $ws = New-Object -ComObject WScript.Shell
            [void]$ws.AppActivate($p.Id)
            Start-Sleep -Milliseconds 200
        } finally {
            [void][K6]::AttachThreadInput($myThread, $fgThread, $false)
        }
        L 'walking: W held for 2 s'
        [K6]::keybd_event(0x57, 0x11, 0, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 2000
        [K6]::keybd_event(0x57, 0x11, 2, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 300
        Shot 'graphicsmin-afterW.png'
        Start-Sleep -Seconds 10
        Shot 'graphicsmin-later.png'
    }
    L "enter job done presses=$pressed"
}

try {
    # Every safe quality/workload knob is at its minimum here. Deliberately
    # kept ON: VICTORY_PANEL (the requested HUD), VICTORY_WAIT_RESIDENT and
    # VICTORY_SHOW_AFTER/SHOW_NEW_LATER (device-loss fixes), VICTORY_SWEEP
    # (without it RAM grows), VICTORY_INDIRECT_WINDOW (safety clamp) and the
    # renderer ports/RAW_VIEWS from the low-memory profile. HELD_LEVELS,
    # LAZY_TEXTURES and TEXTURE_GUARD are NOT set to 0: in this code 0 means
    # whole/eager/no-guard, i.e. MORE work, not less.
    & scripts\play.ps1 -Safe -ThrottleWatchdog -Exe $exe -More @{
        # diagnostics / launch controls (unchanged from throttle3)
        VICTORY_MEMORY_CENSUS = '1'
        VICTORY_ALLOC_SITES = '1'
        VICTORY_HEAP_SITES = '1'
        VICTORY_MEMORY_CATEGORIES = '1'
        VICTORY_MEMORY_MAP = '6'
        VICTORY_KBM_GTA = '1'
        VICTORY_LAZY_PHYSICAL = '1'
        VICTORY_FILE_PHYSICAL = '1'
        VICTORY_PORT_CONSTANTS = '1'
        VICTORY_PORT_CBV = '1'
        VICTORY_PORT_GUARD = '1'
        VICTORY_PORT_JOURNAL = '1'
        VICTORY_D3D12_DEBUG = '0'
        VICTORY_D3D12_GBV = '0'

        # smallest display, no FSR, capped title rate
        VICTORY_OUTPUT = '1280x720'
        VICTORY_RENDER_SCALE = '0.5'
        VICTORY_UPSCALER = '6'
        VICTORY_FSR_4K = '0'
        VICTORY_TITLE_FPS = '30'

        # visual extras, rays, lighting and shadowing at minimum
        VICTORY_WIDE_BACK = '0'
        VICTORY_LAND_ECHO = '0'
        VICTORY_UNDER_WIDE = '0'
        VICTORY_THIN = '0'
        VICTORY_JOIN_PARTS = '1'
        VICTORY_UPLOAD_AHEAD = '0'
        VICTORY_RAYS = '0'
        VICTORY_BVH_BUILDER = '0'
        VICTORY_BVH_FENCES = '0'
        VICTORY_BVH_BOUNDS = '0'
        VICTORY_BVH_QUARANTINE = '0'
        VICTORY_BVH_SIZES_WAIT = '0'
        VICTORY_BVH_TRACE = '0'
        VICTORY_LIGHT_PROBE = '0'
        VICTORY_LIGHT_PROBE_LUX = '0'
        VICTORY_AMBIENT = '0'
        VICTORY_AMBIENT_AIR = '0'
        VICTORY_AMBIENT_SETTLE = '0'
        VICTORY_AMBIENT_SHADE = '0,0'
        VICTORY_LIGHT_REFRESH = '0'

        # texture/LOD memory: lower budgets, smallest mip cap, fewer copies
        VICTORY_TEXTURE_STORE = '0'
        VICTORY_TEXTURE_NO_WAIT = '0'
        VICTORY_TEXTURE_MAX = '256'
        VICTORY_TEXTURE_BUDGET_MB = '128'
        VICTORY_TEXTURE_ROOM_PERCENT = '50'
        VICTORY_CARD_ROOM_FOR_TARGETS_MB = '128'
        VICTORY_MEMORY_CARD_MB = '64'
        VICTORY_CARD_BUFFERS_MB = '32'
        VICTORY_CARD_BUFFERS_MIN_MB = '16'
        VICTORY_WINDOW_BUDGET_MB = '256'
        VICTORY_TEXTURE_STAGE_MB = '16'
        VICTORY_TEXTURE_STAGE_MS = '25'
        VICTORY_BAKE_TEXTURES_MS = '50'
        VICTORY_EARLY_TEXTURES_MS = '0'
        VICTORY_TEXTURE_CATCHUP = '0'
        VICTORY_TEXTURE_KEEP = '0'
        VICTORY_TEXTURE_SWEEP = 'whole'
        VICTORY_TEXTURE_COPY = '0'
        VICTORY_TEXTURE_HOT = '0'
        VICTORY_TEXTURE_FILL = '0'
        VICTORY_TEXTURE_SAME = '0'
        VICTORY_ALIAS_COPY = '0'
        VICTORY_LEVELS_ON_DEMAND = '0'
        VICTORY_LEVELS_MIN_KB = '64'
        VICTORY_FULL_CARD_PASS = '0'

        # submission work; keep the indirect-window safety clamp on
        VICTORY_RELAY = '0'
        VICTORY_RELAY_COPY = '0'
        VICTORY_CARD_STEPS = '0'
        VICTORY_CARD_REHASH_RUNS = '0'
        VICTORY_JOIN_COPIES = '0'
        VICTORY_INDIRECT_BATCH = '0'
        VICTORY_INDIRECT_WINDOW = '1'
        VICTORY_CARD_AWAKE = '0'
    } *>&1 | Out-File -FilePath $gameLog -Encoding UTF8
    "EXIT=$LASTEXITCODE END=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" | Out-File -FilePath $gameLog -Encoding UTF8 -Append
} finally {
    foreach ($job in @($monitor, $enter, $stopper)) {
        if ($job) {
            Stop-Job $job -ErrorAction SilentlyContinue
            Receive-Job $job -ErrorAction SilentlyContinue | Out-Null
            Remove-Job $job -Force -ErrorAction SilentlyContinue
        }
    }
    Get-Process victory -ErrorAction SilentlyContinue | Stop-Process -Force
}







