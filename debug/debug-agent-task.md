# Debug task — `0x8007000E` "no shared buffer" OOM (victory-gpu)

## Goal
Find the root cause of the host-GPU failure seen at the end of the graphics-minimum run and implement a **small, safe, tested fix** in our own Rust code.

Observed evidence (2026-11-27 14:37:22, `victory-graphicsmin.log`):
```
WARN victory_gpu::host: no shared buffer error=0x8007000E size=8388608
VIctory: host GPU failure: a host command list did not close (0x8007000E)
```
Immediately before: `3-4 fps`, `~3000 draws/frame`, `PM=14.6 GiB`, commit 97.6% (`commit_free=0.71 GiB`), watchdog suspend/resume every ~1.6 s.

Census evidence: the private burst was `~446 new regions of ~4 MiB` and `~145 process-heap segments of ~15.8 MiB`. The 4 MiB size matches `host.rs::take_chunk()` / `SCRATCH_CHUNK` and `shadow.rs::WINDOW`.

## Scope (files you MAY edit)
- `crates/victory-gpu/src/host.rs` (`upload_buffer`, `take_chunk`, `give_chunks`, `SPARE`, `ALIVE`)
- `crates/victory-gpu/src/residency.rs` (pressure/headroom, `allocation_error`)
- `crates/victory-gpu/src/shadow.rs` (`WINDOW`, `window()`)
- tests in those files

## Do NOT touch
- `crates/victory-hle/src/modules/xmem.rs` and `crates/victory-gpu/src/copystat.rs` — they are being edited concurrently by another worker (allocation-site census).
- `scripts/play.ps1`, the run scripts, or any env-var defaults.
- The GTA6 install folder `C:\Users\akosszantho\Desktop\GTA6.Xbox.v1.0.2.1-CYBERLEEK\` — only the EXE may be launched, nothing there may be changed.
- The 14 GiB Job Object cap, the watchdog, the HUD (`VICTORY_PANEL`), or device-loss guards. Do not merge `cool_fox`.

## Concurrency rule
A game run may be active. **Never build or launch the game while `Get-Process victory` returns a process.** Use `cargo check` / `cargo test` only when no game process exists. Do not start any PowerShell run script — the coordinator runs those.

## Scripts / logs available to you
- Launcher with all diagnostics (do NOT run it yourself): `C:\Users\akosszantho\AppData\Local\Temp\opencode\run-allocdiag.ps1`
- Graphics-min log with the OOM: `C:\Users\akosszantho\AppData\Local\Temp\opencode\victory-graphicsmin.log`
- Monitor time series: `...\victory-graphicsmin-monitor.log`, `...\victory-allocdiag-monitor.log`
- Watchdog: `C:\Users\akosszantho\Projects\VIctory-7900XTX\scripts\play-watchdog.log`
- Census: `...\victory-census5.log`

## Questions to answer
1. Which exact call in `host.rs`/`shadow.rs` requests the 8 MiB shared buffer that fails, and is the failure caused by our own 4 MiB chunk churn or by system commit exhaustion?
2. Are the 4 MiB chunks `ALIVE[1]` live, `ALIVE[3]` spare, or repeatedly allocated and freed? Does `SPARE` actually cap them under pressure?
3. Can a bounded arena / earlier `trim_spare_chunks()` under `residency::pressured()` avoid the failure without aliasing or write-watch corruption?
4. What is the smallest change that measurably reduces `made[3]` (shared buffers made) and prevents `0x8007000E`?

## Deliverable
- Root-cause explanation in Hungarian, with file:line references.
- A minimal patch with a regression test (`cargo test` result included).
- Explicit statement of risks: D3D12 device loss, aliasing, write-watch, and what must be measured in the next game run to confirm the fix.
- Do not report success unless the test actually passed; do not guess numbers.
