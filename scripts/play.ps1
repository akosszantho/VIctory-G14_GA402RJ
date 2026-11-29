# Starts the title with the settings this fork is played with (README.md, "How to run it").
#   scripts\play.ps1 -Exe <path of your own copy's executable>
# -Safe         without the newer, faster ways (the first thing to try when something is wrong)
# -RayTracing   the title's own ray-traced indirect light: lit interiors, about a third slower
# -Fsr4K        PC FidelityFX at 3840x2160 (quality, balanced or performance): FSR 4.1.2 where AMD's SDK offers it for the card, FSR 3.1 otherwise
# -Build        target\diag (the default, the build all measurements are of) or target\release
#               Light DRED is requested by default for diag and requires --features diagnostics.
# -More         other settings: -More @{VICTORY_PANEL='1'}
# -DryRun       print the resolved command and environment, start nothing
# -BindOnly     prepare, map and bind the title, but do not start it
# -NoWatchdog   do not watch for memory exhaustion while the title runs
# -ThrottleWatchdog   on pressure, suspend the title and wait for RAM instead of killing it
# -RamCapGiB    hard commit limit for the title process (default 14; 0: none)
# -AutoEnter    send Enter to the game's own windows so the title leaves its menu without a manual keypress
# Run it from a normal window, not as administrator: the driver then keeps its shader cache elsewhere.
#
# On a machine below the fork's documented memory budget, the launcher switches
# itself to a low-footprint profile (Series S, 720p) and starts a background
# watchdog that stops the title before RAM or the commit limit runs out.
param(
    [Parameter(Mandatory)][string]$Exe,
    [switch]$Safe,
    [switch]$RayTracing,
    [ValidateSet('quality', 'balanced', 'performance')][string]$Fsr4K,
    [ValidateSet('diag', 'release')][string]$Build = 'diag',
    [hashtable]$More = @{},
    [switch]$DryRun,
    [switch]$BindOnly,
    [switch]$NoWatchdog,
    [switch]$ThrottleWatchdog,
    [double]$RamCapGiB = 14,
    [switch]$AutoEnter
)

function Get-DedicatedVramGiB {
    $base = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
    $best = 0.0
    foreach ($key in (Get-ChildItem $base -ErrorAction SilentlyContinue)) {
        $p = Get-ItemProperty $key.PSPath -ErrorAction SilentlyContinue
        if (-not $p -or -not $p.DriverDesc) { continue }
        $bytes = $null
        if ($p.PSObject.Properties.Name -contains 'HardwareInformation.qwMemorySize') {
            $bytes = $p.'HardwareInformation.qwMemorySize'
        } elseif ($p.PSObject.Properties.Name -contains 'HardwareInformation.MemorySize') {
            $bytes = $p.'HardwareInformation.MemorySize'
        }
        if ($bytes -is [byte[]]) { $bytes = [BitConverter]::ToUInt64($bytes, 0) }
        if ($bytes) { $best = [Math]::Max($best, [double]$bytes / 1GB) }
    }
    if ($best -eq 0) {
        foreach ($gpu in (Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)) {
            $best = [Math]::Max($best, [double]$gpu.AdapterRAM / 1GB)
        }
    }
    return $best
}

function Get-FastAdapterHint {
    $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch 'Microsoft Basic|Remote Display' })
    $pick = $gpus | Sort-Object AdapterRAM -Descending | Select-Object -First 1
    if (-not $pick) { return $null }
    # VICTORY_D3D12_ADAPTER is either a DXGI index or a substring of the adapter
    # name. A bare "6700" parses as index 6700 and matches no adapter; the full
    # name cannot be mistaken for an index.
    return $pick.Name.Trim()
}

# The title only leaves its menu when a real Enter key arrives. Send it to the
# game's own windows automatically so a run does not wait for a manual keypress.
function Get-GameWindowHandles {
    param([int[]]$ProcessIds)
    if (-not ('VictoryAutoEnter' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class VictoryAutoEnter {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, System.Text.StringBuilder name, int max);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int cmd);
    [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint mapType);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    public static IntPtr[] FindGameWindows(int[] pids) {
        // The title's real input window (sgaWindowClass) can be hidden while the
        // HUD console is the only visible window. Include hidden top-level
        // windows too: Send-GameEnter shows them before injecting VK_RETURN.
        var found = new List<IntPtr>();
        EnumWindows((h, l) => {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (Array.IndexOf(pids, (int)pid) < 0) return true;
            var cls = new System.Text.StringBuilder(128);
            GetClassName(h, cls, cls.Capacity);
            string c = cls.ToString();
            if (c == "IME" || c == "MSCTFIME UI") return true;
            found.Add(h);
            return true;
        }, IntPtr.Zero);
        return found.ToArray();
    }
}
'@
    }
    $handles = @([VictoryAutoEnter]::FindGameWindows($ProcessIds))
    foreach ($procId in $ProcessIds) {
        $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
        if ($p -and $p.MainWindowHandle -ne [IntPtr]::Zero -and $handles -notcontains $p.MainWindowHandle) {
            $handles += $p.MainWindowHandle
        }
    }
    return $handles
}

function Send-GameEnter {
    param([int[]]$ProcessIds, [int]$TargetPid)
    $handles = @(Get-GameWindowHandles -ProcessIds $ProcessIds)
    $scan = [byte][VictoryAutoEnter]::MapVirtualKey(0x0D, 0)
    foreach ($h in $handles) {
        [void][VictoryAutoEnter]::ShowWindow($h, 5)
        [void][VictoryAutoEnter]::SetForegroundWindow($h)
        Start-Sleep -Milliseconds 80
        [VictoryAutoEnter]::keybd_event(0x0D, $scan, 0, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 60
        [VictoryAutoEnter]::keybd_event(0x0D, $scan, 2, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 120
    }
    if ($handles.Count -eq 0) {
        # Last resort: let WScript find and activate the process' window.
        try {
            $shell = New-Object -ComObject WScript.Shell
            if ($shell.AppActivate($TargetPid)) {
                Start-Sleep -Milliseconds 150
                $shell.SendKeys('{ENTER}')
            }
        } catch { }
    }
    return $handles.Count
}

function Test-GameplayStarted {
    param([string]$LogPath, [int[]]$ProcessIds)
    if (-not (Test-Path -LiteralPath $LogPath)) { return $false }
    $last = $null
    foreach ($line in (Select-String -LiteralPath $LogPath -Pattern ' fps,' -SimpleMatch -ErrorAction SilentlyContinue)) {
        $last = $line.Line
    }
    if ($last) {
        if ($last -match '([0-9]+(?:\.[0-9]+)?) fps,') {
            if ([double]$Matches[1] -lt 20) { return $true }
        }
        if ($last -match '([0-9]+) draws/frame') {
            if ([int]$Matches[1] -gt 50) { return $true }
        }
    }
    # The window title carries live fps/draw counts too, so it notices the
    # change a few seconds before the redirected log is flushed.
    foreach ($procId in $ProcessIds) {
        $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
        $title = if ($p) { $p.MainWindowTitle } else { '' }
        if ($title -match '([0-9]+(?:\.[0-9]+)?) fps') {
            if ([double]$Matches[1] -lt 20) { return $true }
        }
        if ($title -match '([0-9]+) draws/frame') {
            if ([int]$Matches[1] -gt 50) { return $true }
        }
    }
    return $false
}

function Start-MemoryWatchdog {
    param([int]$ParentPid, [string[]]$ProcessNames, [string]$LogPath, [switch]$Throttle)
    $names = ($ProcessNames -join ',')
    return Start-Job -Name 'victory-memory-watchdog' -ArgumentList @($ParentPid, $names, $LogPath, [bool]$Throttle) -ScriptBlock {
        param($parent, $namesCsv, $log, $throttle)
        $names = $namesCsv -split ','
        function Log([string]$text) {
            Add-Content -Path $log -Value ("{0} {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $text) -ErrorAction SilentlyContinue
        }
        if (-not ('VictoryTrim' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Sequential)]
public struct MEMORYSTATUSEX {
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
public static class VictoryTrim {
    [DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr h);
    [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(int access, bool inherit, int pid);
    [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX status);
    [DllImport("ntdll.dll")] public static extern uint NtSuspendProcess(IntPtr h);
    [DllImport("ntdll.dll")] public static extern uint NtResumeProcess(IntPtr h);
}
'@
        }
        function Get-Mem {
            $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
            if (-not $os) { return $null }
            $status = New-Object MEMORYSTATUSEX
            $status.dwLength = [uint32][System.Runtime.InteropServices.Marshal]::SizeOf($status)
            $availGiB = 0.0
            if ([VictoryTrim]::GlobalMemoryStatusEx([ref]$status)) {
                $availGiB = [double]$status.ullAvailPhys / 1GB
            }
            $limit = [double]$os.TotalVirtualMemorySize
            $used = $limit - [double]$os.FreeVirtualMemory
            @{
                free = [double]$os.FreePhysicalMemory / 1MB
                avail = $availGiB
                commitFree = [double]$os.FreeVirtualMemory / 1MB
                pct = if ($limit -gt 0) { $used / $limit } else { 0 }
            }
        }
        function Get-TitleVictims {
            $victims = @()
            foreach ($proc in (Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
                if ($names -notcontains $proc.Name) { continue }
                $cur = $proc
                for ($i = 0; $i -lt 8 -and $cur; $i++) {
                    if ([int]$cur.ProcessId -eq $parent) { $victims += $proc; break }
                    $cur = Get-CimInstance Win32_Process -Filter "ProcessId=$($cur.ParentProcessId)" -ErrorAction SilentlyContinue
                }
            }
            return $victims
        }
        function Stop-Title {
            param([string]$Prefix)
            foreach ($victim in (Get-TitleVictims)) {
                Log "$($Prefix) $($victim.Name) ($($victim.ProcessId))"
                Stop-Process -Id $victim.ProcessId -Force -ErrorAction SilentlyContinue
            }
        }
        $trimTicks = 0
        $suspended = @{}
        $throttleSince = $null
        $throttleRounds = 0
        Log "watchdog started (parent=$parent, watching=$($names -join '|'), throttle=$([bool]$Throttle))"
        while (Get-Process -Id $parent -ErrorAction SilentlyContinue) {
            $m = Get-Mem
            if ($m) {
                $freeGiB = $m.free
                $commitFreeGiB = $m.commitFree
                $availGiB = $m.avail
                $pct = $m.pct
                # A throttled title is frozen: wait for physical RAM to come
                # back, then let it continue. Commit stays with the suspended
                # process (measured: 0.96 GiB free even after 90 s), so asking
                # for commit recovery here would never let the load finish.
                # A hard 120 s ceiling keeps this from becoming a permanent
                # near-OOM state; the external guard still catches commit 0.
                if ($Throttle -and $suspended.Count -gt 0) {
                    $held = ((Get-Date) - $throttleSince).TotalSeconds
                    if ($availGiB -gt 1.5 -or $held -ge 120) {
                        foreach ($victimPid in @($suspended.Keys)) {
                            [void][VictoryTrim]::NtResumeProcess($suspended[$victimPid])
                            [void][VictoryTrim]::CloseHandle($suspended[$victimPid])
                        }
                        $suspended = @{}
                        Log "resumed title after ${held}s throttle (free=$([math]::Round($freeGiB, 2)) avail=$([math]::Round($availGiB, 2)) commit_free=$([math]::Round($commitFreeGiB, 2)))"
                        # A real recovery earns a fresh set of throttle rounds.
                        if ($availGiB -gt 1.5) { $throttleRounds = 0 }
                        if ($held -ge 120 -and $availGiB -le 1.5) {
                            Log 'throttle deadline reached with memory still tight - stopping title'
                            Stop-Title 'stopping after throttle'
                            break
                        }
                    } else {
                        Start-Sleep -Milliseconds 1500
                        continue
                    }
                }
                # The world-load allocation burst can consume several GiB in
                # seconds. Stop when either physical RAM (free plus standby,
                # measured: standby is empty under this load) or commit runs
                # out; the 14 GiB Job Object remains the per-title hard cap.
                if ($commitFreeGiB -lt 1.0 -or $availGiB -lt 0.5) {
                    $state = "free=$([math]::Round($freeGiB, 2)) GiB, avail=$([math]::Round($availGiB, 2)) GiB, commit_free=$([math]::Round($commitFreeGiB, 2)) GiB, commit=$([math]::Round($pct * 100, 1))%"
                    if ($Throttle -and $throttleRounds -lt 24) {
                        $throttleRounds++
                        Log "pressure: $state - throttling title (round $throttleRounds)"
                        foreach ($victim in (Get-TitleVictims)) {
                            $h = [VictoryTrim]::OpenProcess(0x1F0FFF, $false, $victim.ProcessId)
                            if ($h -eq [IntPtr]::Zero) { continue }
                            [void][VictoryTrim]::EmptyWorkingSet($h)
                            if ([VictoryTrim]::NtSuspendProcess($h) -eq 0) {
                                $suspended[[int]$victim.ProcessId] = $h
                                Log "suspended $($victim.Name) ($($victim.ProcessId))"
                            } else {
                                [void][VictoryTrim]::CloseHandle($h)
                            }
                        }
                        $throttleSince = Get-Date
                        if ($suspended.Count -eq 0) { Log 'no title process could be suspended - stopping'; Stop-Title 'stopping'; break }
                        Start-Sleep -Milliseconds 1500
                        continue
                    }
                    Log "pressure: $state - stopping title"
                    Stop-Title 'stopping'
                    break
                }
            }
            # Normally give physical RAM back every ~15 s. The XMem file-backed
            # page sections can grow the title's resident set by GiB in seconds
            # while commit headroom remains; under 6 GiB free, trim every
            # watchdog sample (1.5 s) so Windows can page cold mapped data out.
            # This does not change commit or the 14 GiB per-title hard cap.
            if ($freeGiB -lt 6) { $trimTicks = 9 }
            $trimTicks++
            if ($trimTicks -ge 10) {
                $trimTicks = 0
                foreach ($proc in (Get-Process -Name 'victory' -ErrorAction SilentlyContinue)) {
                    $h = [VictoryTrim]::OpenProcess(0x1101, $false, $proc.Id)
                    if ($h -ne [IntPtr]::Zero) {
                        [void][VictoryTrim]::EmptyWorkingSet($h)
                        [void][VictoryTrim]::CloseHandle($h)
                        if ($freeGiB -lt 6) {
                            Log "low physical RAM: trimmed victory working set (free=$([math]::Round($freeGiB, 2)) GiB)"
                        }
                    }
                }
            }
            Start-Sleep -Milliseconds 1500
        }
        Log 'watchdog stopped'
    }
}

function Set-ProcessMemoryLimit {
    param([int]$ProcessId, [long]$LimitBytes)
    $source = @'
using System;
using System.Runtime.InteropServices;
public static class VictoryJob {
    [StructLayout(LayoutKind.Sequential)] public struct Basic {
        public long PerProcessUserTimeLimit, PerJobUserTimeLimit;
        public uint LimitFlags;
        public IntPtr MinimumWorkingSetSize, MaximumWorkingSetSize;
        public uint ActiveProcessLimit;
        public IntPtr Affinity;
        public uint PriorityClass, SchedulingClass;
    }
    [StructLayout(LayoutKind.Sequential)] public struct Io {
        public ulong ReadOperationCount, WriteOperationCount, OtherOperationCount;
        public ulong ReadTransferCount, WriteTransferCount, OtherTransferCount;
    }
    [StructLayout(LayoutKind.Sequential)] public struct Extended {
        public Basic BasicLimitInformation;
        public Io IoInfo;
        public UIntPtr ProcessMemoryLimit, JobMemoryLimit;
        public UIntPtr PeakProcessMemoryUsed, PeakJobMemoryUsed;
    }
    [DllImport("kernel32.dll", SetLastError = true)] public static extern IntPtr CreateJobObject(IntPtr attributes, string name);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool SetInformationJobObject(IntPtr job, int infoClass, ref Extended info, uint size);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern IntPtr OpenProcess(int access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool CloseHandle(IntPtr handle);
}
'@
    if (-not ('VictoryJob' -as [type])) { Add-Type -TypeDefinition $source }
    $job = [VictoryJob]::CreateJobObject([IntPtr]::Zero, $null)
    if ($job -eq [IntPtr]::Zero) {
        Write-Host "Cannot create the RAM job, error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())."
        return
    }
    $info = New-Object VictoryJob+Extended
    # JOB_OBJECT_LIMIT_PROCESS_MEMORY | JOB_OBJECT_LIMIT_JOB_MEMORY.
    $info.BasicLimitInformation.LimitFlags = 0x100 -bor 0x200
    $info.ProcessMemoryLimit = [UIntPtr]::new([uint64]$LimitBytes)
    $info.JobMemoryLimit = [UIntPtr]::new([uint64]$LimitBytes)
    $size = [uint32][Runtime.InteropServices.Marshal]::SizeOf([type][VictoryJob+Extended])
    if (-not [VictoryJob]::SetInformationJobObject($job, 9, [ref]$info, $size)) {
        Write-Host "Cannot set the $([math]::Round($LimitBytes / 1GB, 1)) GiB limit, error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())."
        return
    }
    # PROCESS_SET_QUOTA is required to assign a process to a job.
    # PROCESS_TERMINATE | PROCESS_SET_QUOTA | PROCESS_QUERY_LIMITED_INFORMATION.
    $process = [VictoryJob]::OpenProcess(0x1101, $false, $ProcessId)
    if ($process -eq [IntPtr]::Zero) {
        Write-Host "Cannot open the title process $ProcessId, error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())."
        return
    }
    if (-not [VictoryJob]::AssignProcessToJobObject($job, $process)) {
        Write-Host "Cannot cap the title's RAM at $([math]::Round($LimitBytes / 1GB, 1)) GiB, error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())."
    } else {
        Write-Host "Title RAM capped at $([math]::Round($LimitBytes / 1GB, 1)) GiB (Windows job object)."
    }
    [void][VictoryJob]::CloseHandle($process)
    # The job handle stays with this script: it lives until the title exits.
}

$settings = @{
    VICTORY_TEXTURE_NO_WAIT = '1'; VICTORY_RELAY = '2'; VICTORY_WIDE_BACK = '1'; VICTORY_CARD_REHASH_RUNS = '1'
    VICTORY_JOIN_COPIES = '1'; VICTORY_INDIRECT_WINDOW = '1'; VICTORY_RELAY_COPY = '1'; VICTORY_CARD_STEPS = '2'
    VICTORY_INDIRECT_BATCH = '2'; VICTORY_MAP_THREADS = '1'; VICTORY_TITLE_PRIORITIES = '0'; VICTORY_CARD_AWAKE = '1'
    VICTORY_SHOW_AFTER = '1'; VICTORY_AMBIENT = '0.8'
    # The top-left FPS/VRAM/RAM panel starts with the program by default;
    # set VICTORY_PANEL=0 in -More to leave it out. F3 toggles it in-game.
}
if ($Build -eq 'diag') { $settings.VICTORY_D3D12_DRED = 'light' }
if ($Safe) {
    $settings.VICTORY_UNDER_WIDE = '0'; $settings.VICTORY_LAND_ECHO = '0'
} else {
    $settings.VICTORY_THIN = '1'; $settings.VICTORY_JOIN_PARTS = '8'; $settings.VICTORY_UPLOAD_AHEAD = '1'
}
if ($RayTracing) { $settings.VICTORY_BVH_BUILDER = '1' }
if ($Fsr4K) { $settings.VICTORY_FSR_4K = $Fsr4K.ToLowerInvariant() }

# Below the documented budget, drop the heaviest footprint and use the smaller console model.
$os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
$ramGiB = if ($os) { [double]$os.TotalVisibleMemorySize / 1MB } else { 0 }
$vramGiB = Get-DedicatedVramGiB
$runArgs = @()
if ($ramGiB -lt 24 -or $vramGiB -lt 10.5) {
    Write-Host "Low-memory profile: $([math]::Round($ramGiB, 1)) GiB RAM, $([math]::Round($vramGiB, 1)) GiB dedicated VRAM detected."
    Write-Host 'Using Series S / 1280x720, no ray tracing, no thin/join/upload-ahead, memory watchdog on.'
    # Only additive fast paths are removed here. WIDE_BACK and LAND_ECHO must
    # be set to 0, not removed: their code defaults are ON, so removing them
    # turned both visual extras back on even in the -Safe profile.
    foreach ($heavy in @('VICTORY_THIN', 'VICTORY_JOIN_PARTS', 'VICTORY_UPLOAD_AHEAD',
                         'VICTORY_CARD_AWAKE', 'VICTORY_BVH_BUILDER')) {
        $settings.Remove($heavy)
    }
    $settings.VICTORY_WIDE_BACK = '0'
    $settings.VICTORY_LAND_ECHO = '0'
    $settings.VICTORY_UNDER_WIDE = '0'
    $settings.VICTORY_OUTPUT = '1280x720'
    $settings.VICTORY_TEXTURE_STORE = '0'
    $settings.VICTORY_AMBIENT_SETTLE = '0'
    # Small-PC budgets from crates/victory-gpu/src/{residency,resource,host,shadow,draw}.rs.
    $settings.VICTORY_RESIDENCY = '1'             # cap speculative texture work under RAM pressure
    $settings.VICTORY_RESIDENCY_LIMITED = '1'     # use the <=32 GiB host budgets even if detection misses
    # Deferred private reservations are off until the write fault at an
    # already-committed page is understood (census6-9).
    $settings.VICTORY_LAZY_PHYSICAL = '1'
    $settings.VICTORY_FILE_PHYSICAL = '1'
    $settings.VICTORY_TEXTURE_BUDGET_MB = '256'   # hard cap on host copies of index-picked textures (RAM)
    $settings.VICTORY_TEXTURE_ROOM_PERCENT = '75' # fallback when no hard cap is used
    $settings.VICTORY_CARD_ROOM_FOR_TARGETS_MB = '256'
    $settings.VICTORY_MEMORY_CARD_MB = '128'      # by-address card copies: 128 MiB, not 4 GiB
    $settings.VICTORY_CARD_BUFFERS_MB = '64'      # title buffer mirrors on the card
    $settings.VICTORY_TEXTURE_STAGE_MB = '32'     # upload backlog per frame
    $settings.VICTORY_TEXTURE_STAGING_MB = '384'  # cap kept staging buffers for texture dedup (system RAM/commit)
    $settings.VICTORY_WINDOW_BUDGET_MB = '512'    # defensive cap if window copies run away (run8)
    $settings.VICTORY_TEXTURE_STAGE_MS = '50'     # default 250 ms of texture work per frame
    # A decoration bake otherwise gets its own 1500 ms and 2 GiB budget per
    # frame, which ignores the 50 ms / 384 MB caps above. One bake uploaded
    # 790 textures (~1.6 GB) in two seconds and emptied physical RAM at 30 fps.
    # Keep the bake pass, but give it a small share of a frame.
    $settings.VICTORY_BAKE_TEXTURES_MS = '150'
    $settings.VICTORY_TEXTURE_CATCHUP = '0'       # no 3x backlog spike
    $settings.VICTORY_TEXTURE_KEEP = '0'          # drop idle textures after ~5 s, not 10 min
    $settings.VICTORY_TEXTURE_SWEEP = 'whole'     # free all eligible idle textures each pass
    $settings.VICTORY_TEXTURE_NO_WAIT = '0'       # wait for pages rather than read missing ones
    $settings.VICTORY_TITLE_PRIORITIES = '1'      # do not starve the title's streaming pager
    $settings.VICTORY_CARD_STEPS = '0'
    $settings.VICTORY_RELAY = '0'
    $settings.VICTORY_RELAY_COPY = '0'
    $settings.VICTORY_AMBIENT = '0'               # no stand-in lighting compute
    $settings.VICTORY_INDIRECT_BATCH = '0'        # keep VICTORY_INDIRECT_WINDOW=1 (the safety clamp)
    $settings.VICTORY_UPSCALER = '6'              # title upscaler, not FidelityFX (FFX crashed on Series S)
    # Debug mode while chasing the RDNA2 device removal: the D3D12 debug layer
    # and GPU-based validation name the exact command instead of only the page
    # fault address. DRED is already on ('light') above.
    $settings.VICTORY_D3D12_DEBUG = '1'
    $settings.VICTORY_D3D12_GBV = '1'
    # RDNA2 device removal (0x887A0006): raw twins and the page-scan of the
    # title's descriptor heap both let a wild index reach an unmapped VA.
    # Turn off the raw-twin path and track slots from the title's own stores.
    # Re-enabled: the local raw-twin path is the equivalent of upstream
    # d71c3889's null raw view for a slot that holds a texture (a computed
    # heap index landing on a TEXTURE2D descriptor otherwise becomes a wild VA).
    $settings.VICTORY_RAW_VIEWS = '1'
    $settings.VICTORY_PORT_DESCRIPTORS = '1'
    # Keep VICTORY_WAIT_RESIDENT=1 (default): it fixed the 2026-11-25 device losses.
    $adapterHint = Get-FastAdapterHint
    if ($adapterHint) { $settings.VICTORY_D3D12_ADAPTER = $adapterHint }
    $runArgs = @('--console', 'series-s')
    if ($RayTracing) { Write-Host '-RayTracing ignored in the low-memory profile.' }
}
foreach ($k in $More.Keys) { $settings[$k] = $More[$k] }

$victory = Join-Path $PSScriptRoot "..\target\$Build\victory.exe"
if (-not (Test-Path $victory)) { Write-Host "No $victory. Build it first (README.md)."; exit 1 }
if (-not (Test-Path $Exe)) { Write-Host "No $Exe."; exit 1 }
# (Other settings left over in this window go; where your files are stays.)
$paths = 'VICTORY_CONFIG', 'VICTORY_GAME_DIR', 'VICTORY_CACHE_DIR', 'VICTORY_DATA_DIR', 'VICTORY_FIDELITYFX_DIR'
$inherited = @(Get-ChildItem Env:VICTORY_* | Where-Object { $_.Name -notin $paths })
foreach ($entry in $inherited) { Remove-Item "Env:$($entry.Name)" }
foreach ($k in $settings.Keys) { Set-Item "Env:$k" $settings[$k] }
$discarded = $inherited | Where-Object {
    $_.Name -notin $More.Keys -and -not $_.Value.Equals([Environment]::GetEnvironmentVariable($_.Name))
} | Sort-Object Name
if ($discarded) {
    Write-Host "Discarded inherited values for $($discarded.Name -join ', '). Use -More to pass them explicitly."
}
$Exe = (Resolve-Path $Exe).Path
Push-Location (Join-Path $PSScriptRoot '..')   # victory.toml is looked for here
$watchdog = $null
try {
    $executeArgs = @()
    if (-not $BindOnly) { $executeArgs += '--execute' }
    $line = "& `"$victory`" run `"$Exe`" $($executeArgs -join ' ') $($runArgs -join ' ')"
    Write-Host "Command: $line"
    if ($DryRun) {
        $settings.GetEnumerator() | Sort-Object Name | ForEach-Object { Write-Host "  $($_.Key)=$($_.Value)" }
        return
    }
    if ($executeArgs.Count -gt 0 -and $runArgs.Count -gt 0 -and -not $NoWatchdog) {
        $watchdog = Start-MemoryWatchdog -ParentPid $PID `
            -ProcessNames @('victory.exe', [IO.Path]::GetFileName($Exe)) `
            -LogPath (Join-Path $PSScriptRoot 'play-watchdog.log') -Throttle:$ThrottleWatchdog
    }
    if ($executeArgs.Count -gt 0 -and $RamCapGiB -gt 0) {
        # Start it ourselves so we know the PID before it can allocate 8+ GiB.
        $argumentString = 'run "{0}" {1} {2}' -f $Exe, ($executeArgs -join ' '), ($runArgs -join ' ')
        $childOut = Join-Path $env:TEMP 'victory-child.stdout.log'
        $childErr = Join-Path $env:TEMP 'victory-child.stderr.log'
        foreach ($f in @($childOut, $childErr)) { Remove-Item $f -Force -ErrorAction SilentlyContinue }
        $game = Start-Process -FilePath $victory -ArgumentList $argumentString -PassThru `
            -RedirectStandardOutput $childOut -RedirectStandardError $childErr
        Start-Sleep -Milliseconds 250
        if (-not $game.HasExited) {
            Set-ProcessMemoryLimit -ProcessId $game.Id -LimitBytes ([long]($RamCapGiB * 1GB))
        }
        $autoSent = 0
        $autoDone = $false
        $nextEnter = (Get-Date).AddSeconds(10)
        $gameTitle = [IO.Path]::GetFileNameWithoutExtension($Exe)
        while (-not $game.HasExited) {
            Start-Sleep -Milliseconds 500
            $windowPids = @($game.Id)
            foreach ($p in (Get-Process -Name $gameTitle -ErrorAction SilentlyContinue)) {
                if ($windowPids -notcontains $p.Id) { $windowPids += $p.Id }
            }
            if ($AutoEnter -and -not $autoDone -and $autoSent -gt 0 -and
                (Test-GameplayStarted -LogPath $childErr -ProcessIds $windowPids)) {
                Write-Host "$(Get-Date -Format HH:mm:ss) AutoEnter: gameplay detected after $autoSent Enter(s); done"
                $autoDone = $true
            }
            if ($AutoEnter -and -not $autoDone -and $autoSent -lt 12 -and (Get-Date) -ge $nextEnter) {
                $windows = Send-GameEnter -ProcessIds $windowPids -TargetPid $game.Id
                $autoSent++
                Write-Host "$(Get-Date -Format HH:mm:ss) AutoEnter: Enter #$autoSent sent to $windows game window(s)"
                $nextEnter = (Get-Date).AddSeconds(3)
            }
            $game.Refresh()
        }
        # The child does not inherit this script's pipeline redirection, so
        # replay its output here; the caller's *>&1 then captures everything.
        foreach ($f in @($childOut, $childErr)) {
            if (Test-Path $f) {
                Get-Content $f -Encoding UTF8 -ErrorAction SilentlyContinue | Write-Output
                Remove-Item $f -Force -ErrorAction SilentlyContinue
            }
        }
        if ($game.HasExited) { $global:LASTEXITCODE = $game.ExitCode }
    } else {
        & $victory run $Exe @executeArgs @runArgs
    }
} finally {
    if ($watchdog) {
        Stop-Job $watchdog -ErrorAction SilentlyContinue
        Receive-Job $watchdog -ErrorAction SilentlyContinue | Out-Null
        Remove-Job $watchdog -Force -ErrorAction SilentlyContinue
    }
    Pop-Location
}
