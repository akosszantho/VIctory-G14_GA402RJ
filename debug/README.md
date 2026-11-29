# Debug handoff / bug ledger

Read this before touching the game, builds, or branches. Append new findings here.
Last update: 2026-11-29 (RX 6700S port and final A/B pass).

## Hard rules

- GTA6 folder `C:\Users\akosszantho\Desktop\GTA6.Xbox.v1.0.2.1-CYBERLEEK` is
  read-only: only start its EXE. Do not edit/delete anything there.
- Exact launch profile:
  `& '.\scripts\play.ps1' -Safe -ThrottleWatchdog -Build release -AutoEnter -Exe 'C:\Users\akosszantho\Desktop\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe' -More $Minimum`
  User wrapper: `scripts\play-gta6.ps1 -Build release [-More @{...}]`; it
  defaults to the release build, always adds `-AutoEnter`, and caller overrides
  win over its 64 profile values. `-ThrottleWatchdog` is mandatory; keep the
  14 GiB job limit.
- RAM order: measure first; then VIctory-owned allocations; then proven pool/arena;
  then lazy VEH; own idle arena decommit last. No blind decommit, no unproven patch.
- Do not set `VICTORY_HELD_LEVELS`, `VICTORY_LAZY_TEXTURES`, or
  `VICTORY_TEXTURE_GUARD` to `0`. Keep HUD, device-loss and RAM switches.
- `VICTORY_LIST_POOL=0` is forbidden except the already-finished one-off diagnostic.
  `VICTORY_TEXTURE_POOL=0` was only a device-loss isolation test and did not help.
- `cool_fox` merge gate: controllable gameplay and character movement were
  confirmed by the user at 2026-11-27 ~18:2x. Do not merge yet anyway: commit
  only stable, built, measured state, and RAM/stability is still unresolved.
- No force push. Push only stable, committed, built state. Local branch
  `g14/local-main` is pushed; `g14/main` diverged; `origin` returns 403.

## Current run state

At 18:12 the user started `scripts\play-gta6.ps1` in a separate session:

- `play-gta6.ps1` PIDs: `24420`, `6248`
- `victory.exe` PID: `23072`
- command: exact GTA6 EXE with `--execute --console series-s`
- first read: title `Americas`, PM 7.27 GiB, WS 0.041 GiB, responding, no fps/draw
  count in the caption. It had not reached gameplay when a read-only sample waited
  300 s and timed out.
- We then attached to PID `23072` and sent Enter via `debug\capture-metrics.ps1`;
  that command was still running in the background when this file was written.
  **Check live processes before acting; do not start a second copy while one runs.**

Useful process check:

```powershell
Get-CimInstance Win32_Process | Where-Object {
  $_.Name -eq 'victory.exe' -or ($_.Name -match '^(powershell|pwsh)\.exe$' -and $_.CommandLine -match 'play(-gta6)?\.ps1')
} | Select-Object Name,ProcessId,CreationDate,CommandLine | Format-List
```

## Bug ledger

### Resolved by user: gameplay / input proof

- `W` reaches the OS and the stand-in pad path: `GetAsyncKeyState(VK_W)` was
  `0x8000` while held and `0x0000` after release. The `W` key maps to fallback
  pad `left_y = 1.0` even without `VICTORY_KBM_GTA=1`.
- At 2026-11-27 ~18:2x the user reported “most már tudok mozogni” while the game
  was in gameplay. **User visual confirmation is accepted**: controllable
  gameplay and character movement are now established for the `cool_fox` gate.
  The programmatic pixel-diff JSONs still say `w_movement_proven=false` because
  loading/cutscene animation dominated those captures; do not use them to deny
  the user-confirmed result.
- Temporary `tracing` proof in `gameinput.rs::poll` was reverted; clean release
  rebuilt (`build_exit=0`, gameinput tests 9/9). No merge was performed yet.

### Open: world-load FPS drop + RAM growth

- After loading begins, the caption often swings between 0–4 fps and
  500–6500 draws/frame; watchdog throttles 0.1–8.9 s frames.
- Private bytes climb from ~7 GiB to ~13–14.8 GiB; free physical RAM/commit
  often falls below 1 GiB. The 14 GiB job limit and throttle watchdog keep the
  process alive but not playable.
- `PROGRESS.md` allocation census: ~590 new small/medium private regions during
  world load (64 KiB–8 MiB and 8–64 MiB buckets). Large XMem ranges did not grow.
- Title-side burst is not the only suspect: ~4 MiB regions match VIctory
  `host.rs::take_chunk` / `shadow.rs::WINDOW` upload chunks; ~15.8 MiB heap
  segments match `copystat.rs::Counting` / process heap.
- Texture-specific suspicion (current task): after loading starts, texture
  staging/upload/pool/sweep behavior may add RAM and stall frames. Need evidence
  from `copystat`, `pool`, `texture`, and `residency` counters before any change.

### Rejected / do not repeat

- Unsafe `residency.rs`/`host.rs` patch: reverted.
- `host/panel.rs` HUD upload gate: rejected. PM 13.22 → 13.60 GiB, draws
  762 → 7282; different game state, no proven win.
- `VICTORY_CARD_BUFFERS_MIN_MB=1`: rejected by A/B. On: 1110 draws/frame,
  PM 14.89 GiB, commit avail 0.51 GiB. Off: 709 draws/frame, PM 14.60 GiB,
  commit avail 1.12 GiB. Changed nothing in source.
- Graphics-minimum overrides and pipeline/worker/lock experiments did not reach
  controllable gameplay; many were false positives (stuck at 1543 shaders /
  7 binds / frame ~160).
- `VICTORY_LIST_POOL=0` diagnostic (run67) did not fix `0x887A0020`; forbidden now.
- `VICTORY_TEXTURE_POOL=0` (run73) did not fix device removal and grew the
  texture-index queue to 5366 waiting slots; not a RAM fix.
- Lazy virtual/VEH write-fault path caused access violations in our own code;
  `VICTORY_LAZY_VIRTUAL` stays off in `-Safe`.

### Driver/device removal

- Current persistent failure after the world binds: `0x887A0005` mesh/root
  refused followed by `0x887A0020` driver internal error, usually empty DRED.
- Ruled out by prior runs: OOM alone (held 36.85 GB commit still failed),
  PSO parallelism/full lock, debug layer/GBV, render scale, host display mode,
  upscaler/output resolution, heap-sync threading, command-list pool,
  texture pool, sweep, index-pick delayed mirror, bind cache, alias copy,
  depth twins, late waits, many individual pipeline skips.
- The older wild `0xffff02...` page fault disappeared after clamp/raw-twin/null
  buffer work; the remaining `0x887A0020` is a different, still-open problem.

## Texture-path findings (read-only investigation, 2026-11-27)

Bottom line: current evidence does **not** support “VIctory texture pool/staging is
the main 14 GiB leak”. The key sample had only 16 MB host title-memory copies,
8 MB staging, 573 MB host textures and 852 MB layer allocations while private
bytes rose from ~8,146 MB to 11.13 GiB / WS 5.13 GiB (`PROGRESS.md:285`).
XMem physical-page requests are **title-requested backing memory**, not renderer
staging (`PROGRESS.md:292`, `xmem.rs:1065-1103`). Texture work can still amplify
the stall after load, but no texture switch has been shown to drive the
500–6500 draws/frame swings.

### Code map / ownership

- Texture pass and per-frame limits: `draw.rs:2344-2472`, `:2482-2503`.
  `VICTORY_TEXTURE_STAGE_MB` at `:2355-2368`, `VICTORY_TEXTURE_STAGE_MS` at
  `:2463-2466`, `VICTORY_TEXTURE_CATCHUP=0` at `:2467-2472`. Because the stage MB
  is explicitly set in `play.ps1:347`, `residency::prefetch_limit` is bypassed
  at `draw.rs:2486-2488`.
- First use / staging claim / deferred prelude: `texture.rs:725-808`; upload
  claim: `:810-878`; `CopyTextureRegion`: `:883-917`; refresh/watch/hash/detile:
  `:1213-1387`.
- Staging allocation and pressure refusal: `texture.rs:1833-1942`
  (pooled piece `:1888-1889`, fallback `host.upload_buffer(total)` and
  `note_staging_deferred()` `:1890-1908`).
- Staging pool: `pool.rs:380-418`, gate `pool.rs:87-90`, 64 MiB blocks/spares
  `:28-39`, pressure reclaim `:41-69`, ripe blocks `:92-106`.
- Host texture copies/budget: `resource.rs:1609-1738`, `:1754-1803` (budget),
  `:1805-1835` (card room), `:1855-1870` (room percent).
- Idle sweep/eviction: `resource.rs:2090-2236`; `VICTORY_TEXTURE_SWEEP=0` at
  `:2117-2120`, `whole` at `:2162-2175`.
- Residency gates: `residency.rs:40-44`, `:75-80`, `:82-87`, `:91-114`,
  `:124-130`, `:162-191`. Current 3/4 GiB enter and 5/6 GiB exit thresholds are
  at `:124-130`; the later 6/8 proposal was unproven and reverted.

### VIctory-owned vs title-owned

- **Title-requested / title-touched:** XMem virtual reservations and physical
  pages (`xmem.rs:89-120`, `:1065-1103`, `:1138-1151`, `:2795-2832`), title
  D3D12 textures/buffers and title writes.
- **VIctory-owned:** host texture mirrors (`resource.rs:1609-1738`), texture
  staging and staging pool (`texture.rs:1833-1942`, `pool.rs:389-418`), placed
  texture blocks (`pool.rs:28-39`, `:92-106`, `:647-727`), window copies of
  title-by-address memory (`shadow.rs:5320-5345`, `:2949-2960`), card/shared
  buffer mirrors (`shadow.rs:210-247`, `:365-442`, `:395-442`, `:5476-5502`),
  scratch/list chunks (`host.rs:2022-2038`), HUD/views/library.
- Counters/log lines: `copystat.rs:808-950`, `:1021-1054`, periodic
  `log_memory()` at `:1551`; texture queue counters `draw.rs:728`, `:783`,
  `:2424-2427`; card accounting gate `draw.rs:2258-2270`.

### Safe next measurements (ranked)

1. Matched A/B of the card-buffer cap only: current `VICTORY_CARD_BUFFERS_MB=64`
   (`play.ps1:346`) vs `0` via `-More`. `MB=0` caps VRAM-side copies
   (`shadow.rs:395-442`); PC-side shared buffers remain. Keep the 14 GiB cap and
   watchdog, same scene/draw threshold, capture PM/WS/free/commit and copystat
   “made upload/shared/card buffers”, “title window copies”, “texture host
   copies”, “staging pool”, “live texture staging”.
2. One attribution run with observability only:
   `-More @{VICTORY_MEMORY_CATEGORIES='1'; VICTORY_CARD_ACCOUNTING='1'}`.
   Read `copystat.rs:1021-1054` and `draw.rs:2258-2270`; do not change code.
3. Check `HEAP_TEXTURES_WAITING` / `HEAP_TEXTURES_QUEUE`
   (`draw.rs:2424-2427`, `host.rs:9451`, `:9549`) and residency pressure fields
   at the same gameplay draw threshold. If draws explode but the queue is small,
   texture staging is not driving draws; if the queue is large, staged bytes/time
   are the throttle point.
4. Only after those measurements consider a narrow patch. Do **not** propose
   blind decommit, `VICTORY_TEXTURE_POOL=0`, `VICTORY_KEEP_FREED=0`,
   `VICTORY_RIPE_BLOCKS=0`, or `VICTORY_POOL_SMALL=1`.

## HUD change (2026-11-27, built and tested)

- User asked for a smaller, translucent resource monitor. `host/panel.rs` now
  uses a 320x176 logical canvas by default (640x352 at 4K), without the frame
  graph and per-core bars but with FPS/ms/draw/GPU/VRAM/RAM/commit/drop.
- Background colours encode alpha `0x59`; text and live bars encode `0xFF`.
  The panel records an `SrcAlpha/InvSrcAlpha` blended triangle over the box,
  so the game shows through. The old opaque `CopyTextureRegion` blit remains
  as `VICTORY_PANEL_BLEND=0`; `VICTORY_PANEL_FULL=1` restores 540x354.
  `VICTORY_PANEL=0` and F3 still hide/toggle it.
- VIctory-owned upload memory falls from ~3.06 MiB to ~0.90 MiB at 1x and
  from ~12.2 MiB to ~3.6 MiB at 2x (four buffers).
- `cargo check --locked -p victory-gpu --lib`: exit 0.
  `cargo test --locked -p victory-gpu --lib host::panel`: 8 passed, 0 failed.
  `cargo build --locked --release -p victory`: exit 0, SHA256
  `257A2E24310C99FBC4D9A5F9CE542C9AFCCB1FB053A5B30AA01FCD043A96BF33`.
- The game was stopped on user request before the build (`victory.exe` PID
  21456 and the associated play/metric PowerShell). No game was started
  again until after the push.
- `crates/victory-gpu/src/queue.rs` has an uncommitted Xbox queue no-op vtable
  entry from another agent; it was not overwritten and it is in this build.

## Measurement scripts

- `scripts\play-gta6.ps1` — user launch wrapper, exact safe profile.
- `debug\capture-metrics.ps1` — focus, optional Enter, one before/after snapshot.
- `debug\capture-window.ps1` — waits for one frame inside a draw/fps window.
- `debug\capture-window-series.ps1` — **new**: collects several samples only in
  the draw/fps window and writes median/mean/min/max JSON. Use identical window
  for A/B. Example:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File 'debug\capture-window-series.ps1' -TargetPid <PID> -DrawMin 500 -DrawMax 2500 -FpsMin 0.5 -Samples 8 -IntervalMs 500 -Variant 'baseline' -OutJson 'debug\metrics-scratch-default.json'
```

- `debug\prove-w-sequence.ps1`, `debug\analyze-w-sequence.ps1`,
  `debug\ocr-file.ps1`, `debug\hold-key.ps1` — input/picture evidence tools.
  The model cannot reliably read images; use OCR + programmatic diff + user
  visual confirmation.

## Existing small evidence files

- `debug\metrics-before.json`: baseline before panel experiment, 762 draws,
  PM 13.22 GiB, commit avail 0.32 GiB.
- `debug\metrics-after-panel-gate.json`: rejected panel gate, 7282 draws,
  PM 13.60 GiB, commit avail 1.07 GiB.
- `debug\metrics-card-buffers-on-600-1200.json` / `-off-600-1200.json`: A/B above.
- `debug\w-movement-analysis.json`, `debug\w-movement-proof.json`,
  `debug\w-movement-sequence.json`: W proof attempts, all false.
- `debug\metrics-w-stable-enter.json`, `debug\w-stable-gate.json`: recent
  gameplay entry/gate; draw count moved from 526 to 3527 in 33 s, so single-frame
  comparisons are unreliable.

## Next actions for the other agent

1. Check live processes first. If the user's game is running, attach read-only;
   do not kill it or start a second copy unless explicitly asked.
2. Texture-path investigation is already in this file above. Do not redo it:
   the main growth is title-touched memory, while VIctory texture/staging pools
   were small in the key sample. Texture work can amplify the stall, not prove
   the leak.
3. VIctory-owned A/B is **done and both candidates rejected** (identical
   `draws=[500,2500], fps>=0.5` window, 8/8 samples each):
   - `debug\metrics-ab-baseline-series.json` (`CARD_BUFFERS_MB=64`): PM median
     13.90 GiB, WS 0.288, phys avail 2.10, commit avail 0.84, draws 1192, fps 1.
   - `debug\metrics-ab-card0-series.json` (`CARD_BUFFERS_MB=0`): PM 13.97 GiB,
     draws 674. The lower/higher commit availability is scene-dependent, so
     keep 64; no PM win.
   - `debug\metrics-ab-scratch0-series.json` (`SCRATCH_POOL=0`): PM 15.36 GiB
     (+1.46 GiB), draws 717, fps 2. Keep the default scratch pool.
   Enter snapshots: `debug\metrics-ab-*-enter.json`. Game stopped after each
   run; no second instance was left running.
4. Attribution-only run is **done on the current binary**, no source changes:
   `-More @{VICTORY_MEMORY_CATEGORIES='1'; VICTORY_CARD_ACCOUNTING='1'}` with
   the approved wrapper. PID 8612, Enter 13.47 GiB / 3032 draws
   (`debug\metrics-attribution-enter.json`); matched window 6/8 samples:
   PM median 14.32 GiB, WS 0.62, phys avail 1.64, commit avail 2.26,
   draws 1192, fps 1 (`debug\metrics-attribution-series.json`). Game stopped.
   Binary correction: `-Build release` launches `target\release\victory.exe` =
   `0347D3EB...` (19:03:59, cap build), which is what the three A/B runs used;
   the old `257A2E24...` remains at `target\release\deps\victory.exe` (18:45:14).
   No binary swap was made. The other agent's uncommitted `texture.rs` and
   `play.ps1` changes were left intact.
5. **Attribution gap:** no `HEAP_TEXTURES_WAITING` / `HEAP_TEXTURES_QUEUE` or
   `memory by category` line appeared. `copystat::log` is only called inside
   `#[cfg(feature = "diagnostics")]` (`copystat.rs:1051`, `host.rs:9568`), and
   plain release does not enable that feature. `VICTORY_CARD_ACCOUNTING` logs
   only when the card has no room (not the case here). Pressure still reports
   `texture_staging_mib=36`. A fresh `--profile diag -p victory --features
   diagnostics` build is needed for real categories; coordinate before building
   and do not use the stale 15:03 diag exe.
6. **Diag attribution is done** with `gta6_debug`'s fresh diag binary
   (`target\diag\victory.exe`, 20:17:33, SHA `7E71672F...`; release untouched).
   Ran `-Build diag -Safe -ThrottleWatchdog` plus the two `-More` switches;
   PID 1508, Enter 13.31 GiB / 2659 draws
   (`debug\metrics-diag-attribution-enter.json`), matched window 8/8 samples:
   PM median 14.01 GiB, WS 0.414, phys avail 2.14, commit avail 0.66,
   draws 2252, fps 1 (`debug\metrics-diag-attribution-series.json`). Game
   stopped. The diag profile is DRED-light, so do not compare its PM directly
   with release A/B; the category lines are the useful result. 16
   `memory by category` lines appeared. From 20:19:08 to 20:20:17 private
   went 8130 → 14583 MB while title window copies went 186 → 4414 MB
   (window pages copied 2 → 1470, held by lists 0 → 2472, without a length
   0 → 1376). Meanwhile texture pool shrank 1088 → 512 MB and staging pool
   128 → 64 MB; `texture_staging_mib=23`. `VICTORY_WINDOW_BUDGET_MB=512`
   comes from `play.ps1:349` (not logged). No `sweep:` line appeared and
   `memory let go` showed 0 windows until the final sample (2 windows / 12 MB
   at 20:20:17): 744 loose windows hold 3648 MB and 174 snapshot buffers hold
   375 MB, but held-by-list and length-less copies are still referenced, so
   **no sweep/pool/decommit change was made**.
7. Window grid/tails switch-only A/Bs on the unchanged release binary
   (`0347D3EB...`, approved wrapper, 14 GiB, matched `draws=[500,2500],
   fps>=0.5`): `VICTORY_WINDOW_KB=1024` gave PM median **13.94 GiB** (8/8,
   draws 1210, fps 2) vs baseline 13.90 — no win, rejected
   (`debug\metrics-ab-windowkb1024-*.json`). Adding `VICTORY_WINDOW_TAILS=1`
   gave only 1/8 usable samples (scene swung 830–3652 draws, 0–2 fps) and an
   out-of-window snapshot of 14.68 GiB / 830 draws; no device errors, but no
   evidence of a PM reduction — inconclusive and rejected
   (`debug\metrics-ab-windowtails-*.json`). Game stopped after each run; no
   source, binary, `texture.rs` or `play.ps1` changes.
8. Temporal evidence from the 16 diag `what holds it` lines: until 20:19:13
   slot/list/unsized counts are near zero (630→632 lists), then at gameplay
   entry (20:19:41) they all jump together (slot 553/2304 MB, list-held
   551/2296 MB, unsized 239/956 MB, lists 632→659), reaching 599/2488,
   595/2472 and 344/1376 MB by 20:20:17. Slot-held and list-held counts are
   almost identical in every sample: descriptor slots keep the copies alive,
   and lists hold the `Arc<Shadow>` because of them. This is active binding,
   not a list-reset leak; shortening list lifetime would be unsafe. M2
   diagnostics will confirm with top-N/overlap samples. No code change made.
9. M2 diagnostics-only attribution (`VICTORY_WINDOW_ATTRIBUTION=1`, default
   OFF, `shadow.rs`+`copystat.rs` only, release behavior unchanged; checks and
   `shadow window_budget` tests passed). Diag binary actually used:
   `target\diag\victory.exe` 20:38:26, 16695296 bytes, SHA256
   `050215F4CD5718A6613B7D07D1EB21B6A84D9DFD84ACB6FC930E4CF2CA9F46D9`
   (an earlier `B42CB3D2...` report was corrected). Single diag run PID 10928,
   matched window 8/8: PM median **13.89 GiB**, draws 2436, fps 1
   (`debug\metrics-m2-attribution-*.json`); only a benign `0x887A002D`
   debug-layer warning, no device removal/ERROR/panic. Final attribution:
   `total=752 len=3632MiB copied=1504MiB idle_ms=2000`; every `held=true`
   bucket is also `slot=true` (268/1160 MiB + 344/1376 MiB), top samples show
   544–1546 slot refs on single 8 MiB windows; no lasting `held=true
   slot=false` bucket. The 2472 MB previously called "list-held" is active
   descriptor-slot binding, not a list-reset leak; shortening list lifetime
   would be unsafe. 346 unsized/root-view windows (1384 MiB, 34874 asks) are
   active too. Only 26 idle windows / 196 MiB (copied 2 MiB) are sweepable.
10. Switch-only paired A/B of `VICTORY_WINDOW_BUDGET_MB=0` (restores the
   original sweep; only idle, `strong_count==1`, `refs==1` windows) on the
   unchanged release binary, approved wrapper, 14 GiB, matched
   `draws=[500,2500], fps>=0.5`, 8/8 samples each. The user had to start the
   game manually because in-game Enter advance does not work; sampling was
   done only after manual start. Baseline (512 MiB cap): PM median **14.15
   GiB**, draws 1928 (`debug\metrics-ab-budget-baseline-series.json`).
   Budget=0: PM median **14.76 GiB**, draws 2014
   (`debug\metrics-ab-windowbudget0-series.json`). Delta **+0.61 GiB** —
   rejected, no RAM gain. No 0x887A/device removal/ERROR/panic; game stopped.
   Conclusion: no proven RAM reduction from any tested switch; do not touch
   sweep, pools or lifetimes without stronger evidence.
11. Read-only trace of the remaining `held=false slot=false idle=false` bucket
   (111 windows / 884 MiB, copied 1 MiB, fresh `used`): `VICTORY_INPLACE` and
   `VICTORY_PORT_CONSTANTS` are off and `VICTORY_WINDOWS_BAR_MB` defaults to 0
   (`shadow.rs:508-512`), so these are real host shared buffers (actual PM),
   not placed/mapped views. `note()` (`shadow.rs:5678-5693`) refreshes `used`
   on every `loose()` lookup, so frequent lookups keep them `idle=false` while
   their per-page `copied` array stays nearly empty;
   `watch::nothing_new` (`watch.rs:1369-1386`) also returns true when
   `ranged != 0` (a larger range was already copied; `shadow.rs:4169-4172`),
   so a small window can be served without its own pages ever being marked.
   Conclusion: these are frequently looked-up mapping placeholders, not a
   leak. Releasing them despite fresh `used` would make the next lookup
   recreate and actually copy them — matching the measured +0.61 GiB from
   `VICTORY_WINDOW_BUDGET_MB=0`. No correctness-safe, switch-gated lifetime
   change exists for this bucket; lazy buffer sizing would be architectural,
   not a switch. gta6_debug committed M2 himself as `709cf766`; the analysis
   was sent to him for challenge (seq 42). No game run, no source change.
12. Update `PROGRESS.md` and this file with command output and JSON paths.
   Commit/push only stable, built, tested state; clean PNG/log clutter after push.
13. User decision (2026-11-28): stay in the stable state — no further code
    changes, no new game runs, no architectural change (lazy buffer sizing).
    Release binary `0347D3EB...` unchanged, no game process, only the other
    session's `texture.rs`/`play.ps1` edits in the tree. No RAM reduction was
    proven, so no behavior-changing code is committed.
14. Server offload: the Hungary machine (Server 2016, integrated GPU only,
   1000 Mbps + Tailscale, poor local net) cannot run the game or loan RAM over
   the network. Only build/log/git-mirror/artifact offload is practical, and
   only after local RAM/stability is solved.

## RX 6700S / 16 GB low-memory port (2026-11-28, in progress)

Base and branch: this fork, started on `port-6700s-base` from `c134017a` and
committed/pushed as the new `g14/port-6700s-final` branch. Belobug is a donor,
not the base. Host: RX 6700S 8 GB, 15.25 GiB RAM. Original failure:
`commit_total_mib=27380 / 27924`, 1066 `no shared buffer`, 908
`no upload buffer`, 1976 `0x8007000E`, fatal `a host command list did not close`,
about 0.3-0.5 fps. Live peak: private 15.9-16.2 GiB, windows 4732 MB over
3652 MB of title memory, descriptor-slot-held 3772 MB, list/pass-held 3760 MB,
280 host lists never reset. Aim: a clean 240 s run at the lowest preset; 30 fps
at medium is not feasible on this host.

### Preserved invariants

`-ThrottleWatchdog`, the 14 GiB job object, single instance, read-only GTA6
folder, HUD/F3 diagnostics **on** (`VICTORY_PANEL=0` is only an opt-in hide
switch and is not set in this profile), `VICTORY_D3D12_DEBUG`/GBV diagnostics,
no `VICTORY_FPS`, `VICTORY_TITLE_FPS='30'`, `VICTORY_LEVELS_ON_DEMAND=1`. Never
enable framegen, rays/BVH, `VICTORY_WINDOW_KB=1024`, window-budget overrides,
BAR, pool caps, `VICTORY_CARD_BUFFERS_MIN_MB` or `VICTORY_LAZY_VIRTUAL`. The
user-owned `texture.rs` staging-budget eviction and `play.ps1`
`VICTORY_TEXTURE_STAGING_MB='384'` are preserved byte-for-byte. Do not clean
logs and do not touch `scripts\play-watchdog.log`.

### Donor pieces and phases

Most mechanisms have their own env gate, default ON, with `=0` restoring the
old path. Exceptions: `VICTORY_SECTION_MB` takes a value (`2` default, `0` old
single-section layout), `VICTORY_RELAY_COPY` is opt-in (`=1`) and inert while
`VICTORY_RELAY='0'` is mandatory, and `VICTORY_LIST_IDLE_TRIM_S` is opt-in/off.
Only gates actually implemented below are claimed; donor ideas without a gate
in this tree are not run as A/B arms. Each phase has its own patch in
`C:\Users\akosszantho\AppData\Local\Temp\opencode\phase*.patch`; reverse-apply
**that phase first** if A/B is worse, then investigate and propose an
alternative. Full pre-edit diff: `backup-7900xtx-uncommitted.patch`,
`backup-before-memstack.patch`.

Descriptor-slot layers are stacked: reverse them in this order —
`phase-slotdyn-descriptor.patch`, `phase-slotstat-descriptor.patch`,
`phase-slotbudget-descriptor.patch`, then `phase-slote-descriptor-host.patch`.
Checking `phase-slote-descriptor-host.patch` alone on the final tree fails
because the later slot gates sit on top of it; after reversing the three later
patches in a scratch copy, all slot patches reverse with exit 0. `host.rs` and
`shadow.rs` also contain the independent `VICTORY_LANDED_LAG` / other hunks, so
their post-snapshot hashes are not expected to match the original `*.after`
snapshots byte-for-byte even though the slot hunks are intact.

1. Launcher port from Belobug (`780fdae`, `5a8010e`): `-AutoEnter`, `-Build`,
   `scripts\bench.ps1`, profile `VICTORY_AMBIENT='constant:4'`,
   `VICTORY_TEXTURE_BUDGET_MB='512'`, `VICTORY_TEXTURE_NO_WAIT='1'`,
   `VICTORY_TEXTURE_FILL='1'`. 64 overrides total, unchanged count.
2. Memory-stack trims (`skornuta/victory-memory-stack` `ac2c1ee2`, `5ba4f42e`,
   `901d18d1`, `75d1f4f`): `VICTORY_ALLOCATOR_TRIM`,
   `VICTORY_ALLOCATOR_TRIM_S` (30 s), `VICTORY_SCRATCH_TRIM` (10 s),
   `VICTORY_BUDGET_PACK`, `VICTORY_COMPARE_PIECES`.
3. Window coalescing: `VICTORY_WINDOW_COALESCE`, reuse the oldest covering
   loose window instead of making a new one; targets the measured 680-1080 MB
   duplicate coverage. Exact key wins, so mirror and refresh agree.
4. Sections: `VICTORY_SECTION_MB=2` (CTA E3), 2 MiB title-memory sections; the
   lean-copy half was skipped as unsafe for this tree. CTA is GPL-3.0,
   https://github.com/DesignWithTommy/ClaudeTheftAuto .
5. CPU buffer pool (`trustno1-coder/VIctory-NVIDIA` `95509b9a`, `fb798971`,
   `0b8b6a19`): `VICTORY_BUFFER_POOL`, 64 MiB upload/shared heaps, 4 MiB
   cutoff, failed-growth backoff, cached GPU address; `shared_buffer()` now
   uses `residency::allocation_error()` like `upload_buffer()`.
6. Stale slot expiry: `VICTORY_SLOT_EXPIRE`, null view before `keep(index,
   None)`, bounded sweep, skip live-held slots. Higher visual risk.
7. Landed-list recycling lag 16->4 (global retire lag unchanged). Earlier M2
   attribution showed most slot/list holds are active binding, so this is a
   guarded experiment, not an established fix. Higher device-loss risk.
8. `VICTORY_RELAY_COPY`: profile value RESTORED to `0` (byte-for-byte
   equal to `pre-relay-play-gta6.ps1`, SHA256 36343FE7...). CONFIRMED inert in
   this profile: `shadow.rs:938` makes `relay()` false for `VICTORY_RELAY=0`,
   `host.rs:3807` then skips `relay_worker`, and the copy queue is made only
   in `host.rs:5071` from that worker. The code gate (`host.rs:2952`) stays,
   but an A/B needs `VICTORY_RELAY=1/2` explicitly, which is not approved;
   enabling it changes two switches and is not a one-switch arm.
9. Pareto admission (`DoubleGhosty/cool_fox`): only the missing part of
   host-commit admission / speculative staging / idle trim; the fork already
   has backoff and `STAGING_KEPT=8`.
10. Descriptor release + idle list trim (`cool_fox` `c9f654e`, `d15a711`).
11. CTA lean copy: SKIPPED AND DOCUMENTED. CTA has no `VICTORY_CTA_MEM`; its `CTA_MEM=1` relies on a cloned translator emitting block read/write sets and per-block tiers (CTA PLAN.md:59-69,80-83,106,146-147,213,335). This fork's `LOOSE` window identity (`shadow.rs:5665-5677`) requires `find`/`mirror`/`refresh` to agree on one `Arc<Shadow>`; removing the RAM twin without those read/write sets changes shader-visible bytes. A partial gate would be misleading, so no code and no A/B arm.
12. `VICTORY_OOM_DROP` (`residency.rs`, `pool.rs`): on `E_OUTOFMEMORY`, drop idle pool blocks immediately, throttled to once per 2 s, instead of only backing off 500 ms.
13. `VICTORY_OOM_RETRY` (`host.rs`): `upload_buffer_own` / `shared_buffer_own` make the buffer again at most 3 times when the card returns `E_OUTOFMEMORY`, calling `allocation_error()` (and thus `VICTORY_OOM_DROP`) before each attempt. `=0` restores one attempt. `VICTORY_CMD_RETRY` was tried on command list `Reset`/`Close`, did not remove the fatal and masked OOM as `E_FAIL`, so it was reverted with `phase-cmdretry-host.patch`.
14. Residency low-RAM default: REJECTED / NOT PORTED. The DEBUG audit found that the Belobug donor's `residency.rs` defaults `VICTORY_RESIDENCY` off unless a launcher sets it. In this fork `play.ps1:444-445` already sets both `VICTORY_RESIDENCY='1'` and `VICTORY_RESIDENCY_LIMITED='1'` in the low-memory profile, so changing the code default is inert in every approved A/B arm and cannot be measured as a one-switch change. Direct `victory.exe run` safety was considered, but it is outside the approved change set; keep the existing gate and leave the donor tree restored.

### Measured 240 s arms (final binary `64044E97...`, 2026-11-29)

| Arm | `0x8007000E` | `no shared` | `list did not close` | Verdict |
|---|---|---|---|---|
| `final-base1` (all on) | 4 | 0 | 4 | reference |
| `final-base2` (all on) | 4 | 0 | 2 | reference |
| `final-retryoff1` | 0 | 0 | 0 | stopped by the 120 s watchdog throttle deadline, not clean gameplay |
| `final-retryoff2` | 33 | 29 | 2 | retry off is clearly worse |
| `final-listtrim30` | 54 | 48 | 0 | `VICTORY_LIST_IDLE_TRIM_S='30'` rejected; gate stays opt-in/off |
| `final-slotmax0` | 12 | 0 | 12 | unbounded sweep rejected |
| `final-slotmax256` | 3 | 0 | 2 | no clear win over 128 |
| `final-slotmax512` | 4 | 0 | 4 | no win; default 128 kept |

Earlier paired arms on binary `76AE5E27...`: `VICTORY_OOM_RETRY` ON 2/6 OOM and
0 upload/shared errors, OFF 27/474 OOM and 24/471 shared errors, with no fps
regression. Together with the final pairs the retry is kept on by default.
Residual OOMs are a startup burst; the same binary can produce 2 or hundreds of
failures, so judge by repeated arms and churn indicators, not one count.
A pre-existing `a host command list did not close` / prelude `did not record`
fatal still ends most arms at about 90 s, so the full 240 s pass criterion is
**not met**. Memory pressure and the 120 s watchdog throttle deadline are
dominant confounders; no more game code was changed for that fatal.

`scripts\bench.ps1` takes its three `PrintWindow` screenshots at about 75 s,
while gameplay is alive, then waits out the rest of the 240 s window. It filters
windows by the game PID and class `sgaWindowClass`, so `avg_luma` comes from the
title's window, not the HUD terminal. The harness refuses a stale binary and
leaves no second game instance.

### DEBUG audit disposition (2026-11-29)

The final read-only GPU-core audit required no new canonical code change:

- CONFIRMED stale `Views::sections` is the already-gated
  `VICTORY_SECTION_GONE_FIX` (`inplace.rs:65-72`, `:333-344`); `=0` restores the
  old path. No duplicate fix was applied here.
- CONFIRMED 2 MiB sections vs renderer port 1 `arrange` is a known tradeoff,
  documented in `crates/victory-hle/src/modules/xmem/section_mb.rs:28-33`.
  Changing `VICTORY_SECTION_MB` in the user-owned wrapper would undo the
  A/B-chosen `2` and edit a forbidden file, so no config change was made.
- RELAY_COPY tearing is inactive under `VICTORY_RELAY='0'`; slot expiry,
  compare-in-pieces, pool retention and LATE_WAIT were reported No-bug/inactive.
  No action.
- SPECULATIVE dstorage scattered-page temp buffer, packed mapped-budget barrier
  and 2 MiB page bookkeeping were not minimal or were pre-existing deltas. No
  action.

The separate residency-default finding is recorded above as phase 14: rejected,
not ported. All donor-tree edits stay uncommitted in Belobug; the canonical
release binary is unchanged.

### Host settings / push

Pagefile was changed from system-managed (`c:\pagefile.sys 0 0`) to fixed
`c:\pagefile.sys 24576 24576` and the host rebooted. It only raises the commit
limit; it does not fix retention. Restore with `0 0` (or `9216 9216`) plus a
reboot. The 14 GiB job cap is not binding (private already exceeded it) and is
unchanged. Graphics Tools was not installed: logs already name the allocation
errors, so it is only needed if `Close()` stays unexplained after A/B.

Push target was `g14` -> `akosszantho/VIctory-G14_GA402RJ`, **new branch**,
after the 240 s A/B results were recorded: `port-6700s-final` (first commit
`3f20a276`, followed by docs/harness guard commits). No push to `origin`
(upstream rejects this user), no push to `g14/main`, no force push. GTA6 folder
stays read-only; `scripts\play-watchdog.log` stays untracked.

### A/B protocol

Same save/spot/camera, single instance, 15.25 GiB cap, warm caches, full 240 s
per arm, preserve all logs. `scripts\bench.ps1` records the exe path, SHA256,
mtime and repo root per arm and refuses an exe older than any `*.rs`; it copies
`victory-child.stdout.log` / `.stderr.log` before stopping the wrapper and
rejects a combined log with no `fps,` or `memory census` lines. Only arms from
this harness after the port count as current A/B; older Belobug-era logs are
donor evidence, not measurements of this tree. Build each arm; diag build for
memory lines, release build as the OOM gate. Pass criterion: no `no upload buffer`,
`no shared buffer`, `no read-back buffer`, `a host state prelude did not
record`, `a host command list did not close`, device removal or GBV fault;
record private MB/commit headroom, `host copies of title memory`,
`windows outside buffers`, `shown by descriptor slots`, `held by lists or the
pass`, `host lists never reset`, fps median/p95 and screenshot visibility.
Judge by live bytes, not cumulative `made so far` counters.