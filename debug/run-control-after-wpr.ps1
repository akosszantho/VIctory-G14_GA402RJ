# Control run: wait until the elevated WPR recorder has stopped (marker gone),
# then launch the same profiled game run with no recorder attached. If this
# starts normally, the hang is caused by WPR VirtualAllocation stack capture;
# if it hangs too, the in-process instrumentation is the culprit.
$ErrorActionPreference = 'Continue'
$debugDir = 'C:\Users\akosszantho\Projects\VIctory-7900XTX\debug'
$marker = Join-Path $debugDir 'wpr-started.ok'
$log = Join-Path $debugDir 'run-control.log'
$gameScript = Join-Path $debugDir 'run-profilegame.ps1'

function Write-Log {
    param([string]$Message)
    $line = "$(Get-Date -Format 'HH:mm:ss') $Message"
    Add-Content -Path $log -Value $line -Encoding UTF8
    Write-Host $line
}

$deadline = (Get-Date).AddSeconds(300)
while ((Test-Path $marker) -and (Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 2
}
Write-Log "marker gone=$( -not (Test-Path $marker) ); launching control game run (no WPR)."
& powershell -NoProfile -ExecutionPolicy Bypass -File $gameScript
Write-Log "game script exit=$LASTEXITCODE"
