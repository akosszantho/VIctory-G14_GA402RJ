# Read-only check of the Windows GPU timeout settings that decide whether a
# hung GPU ends the run (device removal) or blue-screens the whole PC.
# From crates\victory-gpu\src\tdr.rs: TdrLevel 0 = no reset (PC freezes),
# 1 = reset causes a blue screen, 3 = normal device removal.
$key = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
$p = Get-ItemProperty $key -ErrorAction SilentlyContinue
if (-not $p) { Write-Host 'GraphicsDrivers key not readable (run as administrator for the full check).'; exit 2 }
$level = $p.PSObject.Properties['TdrLevel']
$delay = $p.PSObject.Properties['TdrDelay']
Write-Host ("TdrLevel = {0}" -f $(if ($level) { $level.Value } else { '<absent> (default 3)' }))
Write-Host ("TdrDelay = {0}" -f $(if ($delay) { $delay.Value } else { '<absent> (default 2 s)' }))
if ($level -and $level.Value -in 0, 1) {
    Write-Host 'DANGER: a GPU hang will freeze the PC or blue-screen it. Delete TdrLevel (or set it to 3) and raise TdrDelay.'
    exit 1
}
Write-Host 'OK: a GPU hang should end the run with a device removal, not a blue screen.'
