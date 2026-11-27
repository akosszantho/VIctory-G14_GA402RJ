# Elevated WPR recorder that runs independently of the game. The game must be
# launched unelevated by run-profiled-game.ps1; this process only owns WPR.
# It writes wpr-started.ok once recording is live, then stops after $Seconds.
param([int]$Seconds = 200)

$ErrorActionPreference = 'Continue'
$debugDir = 'C:\Users\akosszantho\Projects\VIctory-7900XTX\debug'
$log = Join-Path $debugDir 'wpr-background.log'
$marker = Join-Path $debugDir 'wpr-started.ok'

function Write-Log {
    param([string]$Message)
    $line = "$(Get-Date -Format 'HH:mm:ss') $Message"
    Add-Content -Path $log -Value $line -Encoding UTF8
    Write-Host $line
}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Log 'Requesting elevation (approve the UAC prompt).'
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Seconds', "$Seconds")
    Start-Process -FilePath 'powershell.exe' -ArgumentList $args -Verb RunAs -Wait
    exit $LASTEXITCODE
}

Write-Log "Elevated. user=$([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
Remove-Item $marker -Force -ErrorAction SilentlyContinue
$wpr = (Get-Command wpr.exe -ErrorAction Stop).Source
$status = (& $wpr -status 2>&1 | Out-String)
if ($status -match 'recording is in progress') {
    Write-Log 'Cancelling a leftover WPR session.'
    & $wpr -cancel 2>&1 | ForEach-Object { Write-Log "CANCEL: $_" }
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$trace = Join-Path $debugDir "victory-va-cpu-$stamp.etl"
Write-Log "Starting WPR, trace=$trace"
& $wpr -start VirtualAllocation -start CPU.light -filemode 2>&1 |
    ForEach-Object { Write-Log "START: $_" }
if ($LASTEXITCODE -ne 0) { Write-Log "WPR start failed exit=$LASTEXITCODE"; exit 4 }
$status = (& $wpr -status 2>&1 | Out-String)
if ($status -notmatch 'recording is in progress') {
    Write-Log "WPR did not start: $($status.Trim())"
    exit 5
}
Write-Log 'WPR recording is live.'
'ok' | Out-File $marker -Encoding UTF8

try {
    Write-Log "Recording for $Seconds s."
    Start-Sleep -Seconds $Seconds
}
finally {
    Write-Log 'Stopping WPR and merging the trace.'
    & $wpr -stop $trace 'Victory VirtualAlloc burst, menu to world load' -skipPdbGen 2>&1 |
        ForEach-Object { Write-Log "STOP: $_" }
    Write-Log "WPR stop exit=$LASTEXITCODE"
    if (Test-Path $trace) { Write-Log "Trace bytes=$((Get-Item $trace).Length)" }
    else { Write-Log 'Trace file MISSING.' }
    Remove-Item $marker -Force -ErrorAction SilentlyContinue
    $status = (& $wpr -status 2>&1 | Out-String)
    Write-Log "WPR status after stop: $($status.Trim())"
}
