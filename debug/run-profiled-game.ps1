# Waits for the elevated WPR recorder's marker, then runs the game from the
# normal (unelevated) shell. The game script itself has a 180 s hard stop.
$ErrorActionPreference = 'Continue'
$debugDir = 'C:\Users\akosszantho\Projects\VIctory-7900XTX\debug'
$marker = Join-Path $debugDir 'wpr-started.ok'
$log = Join-Path $debugDir 'run-profiled-game.log'
$gameScript = Join-Path $debugDir 'run-profilegame.ps1'

function Write-Log {
    param([string]$Message)
    $line = "$(Get-Date -Format 'HH:mm:ss') $Message"
    Add-Content -Path $log -Value $line -Encoding UTF8
    Write-Host $line
}

$deadline = (Get-Date).AddSeconds(90)
while (-not (Test-Path $marker) -and (Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 500
}
if (-not (Test-Path $marker)) {
    Write-Log 'WPR marker did not appear within 90 s. Aborting.'
    exit 2
}
Write-Log 'WPR is live; launching the unelevated game run.'
& powershell -NoProfile -ExecutionPolicy Bypass -File $gameScript
Write-Log "game script exit=$LASTEXITCODE"
