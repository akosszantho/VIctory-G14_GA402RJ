# Launch script for the user's GTA6 EXE with the approved safe profile.
#
# -ThrottleWatchdog is mandatory: without it the watchdog commit pressure
# kills the title immediately. The 14 GiB job limit is set by play.ps1.
#
# The default -More block is the graphics-minimum development baseline:
# smallest output/render scale, 30 fps cap, rays/BVH off, no visual
# extras, a cheap constant ambient stand-in, low texture/card budgets
# and fewer submissions.
# Kept ON on purpose: the HUD, VICTORY_WAIT_RESIDENT and
# VICTORY_SHOW_AFTER/SHOW_NEW_LATER (device-loss fixes), VICTORY_SWEEP,
# VICTORY_INDIRECT_WINDOW, the renderer ports, D3D12_DEBUG/GBV and the
# 14 GiB job object. VICTORY_HELD_LEVELS, VICTORY_LAZY_TEXTURES and
# VICTORY_TEXTURE_GUARD are deliberately NOT set to 0: in this tree 0 means
# whole/eager/no-guard, i.e. MORE work.
param(
  [string]$Exe = 'C:\Users\akosszantho\Desktop\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe',
  [hashtable]$More = @{},
  [ValidateSet('diag', 'release')][string]$Build = 'release'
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

$Minimum = @{
  # diagnostics / launch controls
  VICTORY_MEMORY_CENSUS = '1'
  VICTORY_KBM_GTA = '1'
  VICTORY_LAZY_PHYSICAL = '1'
  VICTORY_FILE_PHYSICAL = '1'
  VICTORY_PORT_CONSTANTS = '1'
  VICTORY_PORT_CBV = '1'
  VICTORY_PORT_GUARD = '1'
  VICTORY_PORT_JOURNAL = '1'

  # smallest display, no FSR, capped title rate
  VICTORY_OUTPUT = '1280x720'
  VICTORY_RENDER_SCALE = '0.5'
  VICTORY_UPSCALER = '6'
  VICTORY_FSR_4K = '0'
  VICTORY_TITLE_FPS = '30'

  # visual extras, rays, lighting and shadowing at minimum. Rays stay off,
  # but a cheap constant ambient stand-in keeps interiors visible (below).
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
  VICTORY_AMBIENT = 'constant:4'
  VICTORY_AMBIENT_AIR = '0'
  VICTORY_AMBIENT_SETTLE = '0'
  VICTORY_AMBIENT_SHADE = '0,0'
  VICTORY_LIGHT_REFRESH = '0'

  # texture/LOD memory: lower budgets, smallest mip cap, fewer copies.
  # NO_WAIT+FILL keeps streaming from stalling the frame; the 512 MiB budget
  # is the value proven in the donor's A/B runs.
  VICTORY_TEXTURE_STORE = '0'
  VICTORY_TEXTURE_NO_WAIT = '1'
  VICTORY_TEXTURE_MAX = '256'
  VICTORY_TEXTURE_BUDGET_MB = '512'
  VICTORY_TEXTURE_ROOM_PERCENT = '50'
  VICTORY_CARD_ROOM_FOR_TARGETS_MB = '128'
  VICTORY_MEMORY_CARD_MB = '64'
  VICTORY_CARD_BUFFERS_MB = '32'
  # VICTORY_WINDOW_BUDGET_MB is intentionally NOT overridden: play.ps1's
  # low-memory profile keeps the measured defensive cap (512 MiB).
  VICTORY_TEXTURE_STAGE_MB = '16'
  VICTORY_TEXTURE_STAGE_MS = '25'
  VICTORY_BAKE_TEXTURES_MS = '50'
  VICTORY_EARLY_TEXTURES_MS = '0'
  VICTORY_TEXTURE_CATCHUP = '0'
  VICTORY_TEXTURE_KEEP = '0'
  VICTORY_TEXTURE_SWEEP = 'whole'
  VICTORY_TEXTURE_COPY = '0'
  VICTORY_TEXTURE_HOT = '0'
  VICTORY_TEXTURE_FILL = '1'
  VICTORY_TEXTURE_SAME = '0'
  VICTORY_ALIAS_COPY = '0'
  # 1 is the level-by-level (less host-copy) mode; the old script's 0 meant
  # whole textures, i.e. more work.
  VICTORY_LEVELS_ON_DEMAND = '1'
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
}

# Explicit caller overrides still win. D3D12_DEBUG/GBV are intentionally not
# in $Minimum: the low-memory profile keeps them on for device-loss evidence.
foreach ($key in $More.Keys) { $Minimum[$key] = $More[$key] }

Write-Host "Starting: $Exe"
Write-Host "Profile: -Safe -ThrottleWatchdog -Build $Build -AutoEnter (graphics-minimum baseline, $($Minimum.Count) overrides)"
& $play -Safe -ThrottleWatchdog -Build $Build -AutoEnter -Exe $Exe -More $Minimum
exit $LASTEXITCODE
