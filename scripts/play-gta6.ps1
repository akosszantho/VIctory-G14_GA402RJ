# Launch script for the user's GTA6 EXE with the approved safe profile.
#
# -ThrottleWatchdog is mandatory: without it the watchdog commit pressure
# kills the title immediately. The 14 GiB job limit is set by play.ps1.
param(
  [string]$Exe = 'C:\Users\akosszantho\Desktop\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe',
  [hashtable]$More = @{}
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$play = Join-Path $root 'scripts\play.ps1'

if (-not (Test-Path -LiteralPath $play)) {
  throw "play.ps1 not found: $play"
}
if (-not (Test-Path -LiteralPath $Exe)) {
  throw "Game EXE not found: $Exe"
}

Write-Host "Starting: $Exe"
Write-Host "Profile: -Safe -ThrottleWatchdog -Build release"
& $play -Safe -ThrottleWatchdog -Build release -Exe $Exe -More $More
exit $LASTEXITCODE
