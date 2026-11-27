# Elevated WPR orchestrator for the VIctory allocation-burst investigation.
#
# WPR system profiles need administrator rights, but the game itself should
# stay unelevated. This script therefore self-elevates only for the WPR
# start/stop, launches the normal game run from run-profilegame.ps1, and stops
# the recorder after the game exits. Approve the UAC prompt when it appears.
param([switch]$NoElevate)

# WPR writes progress lines to stderr. With 'Stop' those become terminating
# errors when redirected through the pipeline, which aborts wpr -stop before
# the ETL is merged. Exit codes are checked explicitly below instead.
$ErrorActionPreference = 'Continue'
$root = 'C:\Users\akosszantho\Projects\VIctory-7900XTX'
$debugDir = Join-Path $root 'debug'
$log = Join-Path $debugDir 'profile-run.log'
$gameScript = Join-Path $debugDir 'run-profilegame.ps1'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$trace = Join-Path $debugDir "victory-va-cpu-$stamp.etl"

function Write-Log {
    param([string]$Message)
    $line = "$(Get-Date -Format 'HH:mm:ss') $Message"
    Add-Content -Path $log -Value $line -Encoding UTF8
    Write-Host $line
}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin -and -not $NoElevate) {
    Write-Log 'Not elevated; requesting elevation (approve the UAC prompt).'
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
    Start-Process -FilePath 'powershell.exe' -ArgumentList $args -Verb RunAs -Wait
    exit $LASTEXITCODE
}
if (-not $isAdmin) {
    Write-Log 'Still not elevated; WPR requires admin. Aborting.'
    exit 2
}

Write-Log "Elevated. user=$([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
Write-Log "trace=$trace"

$running = @(Get-Process victory -ErrorAction SilentlyContinue)
if ($running.Count -gt 0) {
    Write-Log "Aborting: $($running.Count) victory process(es) already running."
    exit 3
}

$wpr = (Get-Command wpr.exe -ErrorAction Stop).Source
$status = (& $wpr -status 2>&1 | Out-String)
Write-Log "WPR status before: $($status.Trim())"
if ($status -notmatch 'not recording') {
    Write-Log 'A recording was already active; cancelling it.'
    & $wpr -cancel 2>&1 | ForEach-Object { Write-Log "WPR CANCEL: $_" }
}

Write-Log 'Starting WPR: VirtualAllocation (verbose, with stacks) + CPU.light.'
& $wpr -start VirtualAllocation -start CPU.light -filemode 2>&1 |
    ForEach-Object { Write-Log "WPR START: $_" }
if ($LASTEXITCODE -ne 0) {
    Write-Log "WPR start failed with exit=$LASTEXITCODE. Aborting."
    exit 4
}
$status = (& $wpr -status 2>&1 | Out-String)
Write-Log "WPR status after start: $($status.Trim())"

try {
    Write-Log 'Launching the 180 s profiled game run (game stays unelevated).'
    & powershell -NoProfile -ExecutionPolicy Bypass -File $gameScript 2>&1 |
        ForEach-Object { Write-Log "GAME: $_" }
    Write-Log "Game script exit=$LASTEXITCODE"
}
finally {
    Write-Log 'Stopping WPR and merging the trace.'
    & $wpr -stop $trace 'Victory VirtualAlloc burst, menu to world load' -skipPdbGen 2>&1 |
        ForEach-Object { Write-Log "WPR STOP: $_" }
    Write-Log "WPR stop exit=$LASTEXITCODE"
    if (Test-Path $trace) {
        Write-Log "Trace written: $((Get-Item $trace).Length) bytes"
    }
    else {
        Write-Log 'Trace file was NOT written.'
    }
    $status = (& $wpr -status 2>&1 | Out-String)
    Write-Log "WPR status after stop: $($status.Trim())"
    $left = @(Get-Process victory -ErrorAction SilentlyContinue)
    Write-Log "victory processes left=$($left.Count)"
}
