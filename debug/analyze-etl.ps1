# Convert a WPR ETL into XML + summary and show the shape of the allocation
# events. The XML may be large; this only samples matching blocks, it does not
# load the whole document. Run after profile-run.ps1 has stopped WPR.
param([string]$Trace)

$ErrorActionPreference = 'Stop'
$debugDir = 'C:\Users\akosszantho\Projects\VIctory-7900XTX\debug'
if (-not $Trace) {
    $Trace = (Get-ChildItem $debugDir -Filter '*.etl' | Sort-Object LastWriteTime -Descending |
        Select-Object -First 1 -ExpandProperty FullName)
}
if (-not $Trace -or -not (Test-Path $Trace)) { throw 'No ETL trace found.' }

$xml = Join-Path $debugDir 'victory-va-events.xml'
$summary = Join-Path $debugDir 'victory-va-summary.txt'
$tracerpt = (Get-Command tracerpt.exe -ErrorAction Stop).Source

"trace=$Trace bytes=$((Get-Item $Trace).Length)"
"converting to $xml"
& $tracerpt $Trace -o $xml -of XML -summary $summary -y
"tracerpt exit=$LASTEXITCODE xml bytes=$((Get-Item $xml -ErrorAction SilentlyContinue).Length)"

'--- summary ---'
if (Test-Path $summary) { Get-Content $summary -TotalCount 60 }
else { 'summary missing' }

'--- sample VirtualAlloc event blocks (first 6) ---'
$hits = 0
foreach ($line in Get-Content $xml -ErrorAction SilentlyContinue) {
    if ($line -notmatch 'VirtualAlloc') { continue }
    $hits++
    if ($hits -le 6) {
        "HIT $hits : $($line.Trim())"
    }
}
"VirtualAlloc line hits=$hits"

'--- sample Stack blocks (first 4) ---'
$hits = 0
foreach ($line in Get-Content $xml -ErrorAction SilentlyContinue) {
    if ($line -notmatch '<Stack|Stack>') { continue }
    $hits++
    if ($hits -le 4) {
        "STACK HIT $hits : $($line.Trim())"
    }
}
"Stack line hits=$hits"
