# Re-analyses the saved phase screenshots from prove-w-sequence.ps1.
# The first samples are excluded: they straddle the key-down/key-up boundary or
# a loading transition, so they are not steady-state control frames.
param(
  [string]$OutDir = 'C:\Users\akosszantho\Projects\VIctory-7900XTX\debug',
  [int]$ExcludeFirst = 2
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies @('System.Drawing') -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class WAnalyze {
  public static long[] Compare(string pa, string pb, int left, int top, int w, int h, int step) {
    using (var a = new System.Drawing.Bitmap(pa))
    using (var b = new System.Drawing.Bitmap(pb)) {
      long changed = 0, sum = 0, n = 0;
      for (int y = top; y < top + h; y += step)
        for (int x = left; x < left + w; x += step) {
          var ca = a.GetPixel(x, y); var cb = b.GetPixel(x, y);
          int d = Math.Abs(ca.R - cb.R) + Math.Abs(ca.G - cb.G) + Math.Abs(ca.B - cb.B);
          if (d > 24) changed++;
          sum += d; n++;
        }
      return new long[] { changed, n, sum };
    }
  }
}
'@

$crop = @(400, 160, 800, 480, 4)
function Stats([string]$prefix) {
  $files = @(Get-ChildItem (Join-Path $OutDir "wseq-$prefix-*.png") |
    Where-Object { $_.Name -notmatch '-center\.png$' } |
    Sort-Object Name | ForEach-Object { $_.FullName })
  if ($files.Count -lt $ExcludeFirst + 3) { throw "Too few $prefix frames: $($files.Count)" }
  $steady = $files[$ExcludeFirst..($files.Count - 1)]
  $pct = @(); $rgb = @()
  for ($i = 1; $i -lt $steady.Count; $i++) {
    $d = [WAnalyze]::Compare($steady[$i - 1], $steady[$i], $crop[0], $crop[1], $crop[2], $crop[3], $crop[4])
    $pct += 100.0 * $d[0] / $d[1]
    $rgb += $d[2] / $d[1]
  }
  $end = [WAnalyze]::Compare($steady[0], $steady[-1], $crop[0], $crop[1], $crop[2], $crop[3], $crop[4])
  return [ordered]@{
    frames = $steady.Count
    pct_mean = [math]::Round(($pct | Measure-Object -Average).Average, 2)
    rgb_mean = [math]::Round(($rgb | Measure-Object -Average).Average, 2)
    endpoint_pct = [math]::Round(100.0 * $end[0] / $end[1], 2)
    endpoint_rgb = [math]::Round($end[2] / $end[1], 2)
  }
}

$b = Stats 'idle-before'
$w = Stats 'w-held'
$a = Stats 'idle-after'
$controlPct = [math]::Max($b.pct_mean, $a.pct_mean)
$controlRgb = [math]::Max($b.rgb_mean, $a.rgb_mean)
# Fixed decision rule chosen from the three-phase method, not tuned per run:
# W must exceed both idle controls by at least 50% in mean RGB change and by
# at least 15% in the fraction of changed pixels, with an absolute margin.
$proven = ($w.rgb_mean -gt $controlRgb * 1.5 + 3) -and
          ($w.pct_mean -gt $controlPct * 1.15 + 1)

$result = [ordered]@{
  time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
  excluded_first_frames_per_phase = $ExcludeFirst
  crop = "x=$($crop[0]) y=$($crop[1]) w=$($crop[2]) h=$($crop[3]) step=$($crop[4])"
  idle_before = $b
  w_held = $w
  idle_after = $a
  control_rgb_mean = $controlRgb
  control_pct_mean = $controlPct
  w_movement_proven = [bool]$proven
}
$json = Join-Path $OutDir 'w-movement-analysis.json'
$result | ConvertTo-Json -Depth 5 | Set-Content -Path $json
$result | Format-List
"json=$json"
