# Remembered start command — DO NOT RUN YET

Run from the repository root: `C:\Users\akosszantho\Projects\VIctory-7900XTX`

```powershell
scripts\play.ps1 -Safe -Exe "C:\Users\akosszantho\Desktop\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe"
```

- `-Safe` is the documented first thing to try when something is wrong (it leaves out `VICTORY_THIN`, `VICTORY_JOIN_PARTS=8`, `VICTORY_UPLOAD_AHEAD`).
- `scripts\play.ps1` now detects this low-memory machine automatically and switches to Series S / 1280x720, drops the heavy switches (`THIN`, `JOIN_PARTS`, `UPLOAD_AHEAD`, `WIDE_BACK`, `CARD_AWAKE`, `LAND_ECHO`, `BVH_BUILDER`, `RELAY`, `RELAY_COPY`, `CARD_STEPS`), selects the adapter by its full name (`AMD Radeon RX 6700S`), and starts a memory watchdog (`scripts\play-watchdog.log`). A bare `6700` was parsed as DXGI index 6700 and produced `matched no hardware adapter`, which caused a white screen; the full name fixes it.
- Small-PC budgets from the source: `VICTORY_RESIDENCY=1`, `VICTORY_RESIDENCY_LIMITED=1`, `VICTORY_TEXTURE_BUDGET_MB=384`, `VICTORY_TEXTURE_ROOM_PERCENT=75`, `VICTORY_CARD_ROOM_FOR_TARGETS_MB=384`, `VICTORY_MEMORY_CARD_MB=192`, `VICTORY_CARD_BUFFERS_MB=96`, `VICTORY_TEXTURE_STAGE_MB=32`, `VICTORY_TEXTURE_STAGE_MS=50`, `VICTORY_TEXTURE_CATCHUP=0`, `VICTORY_TEXTURE_KEEP=0`, `VICTORY_TEXTURE_SWEEP=whole`, `VICTORY_TEXTURE_NO_WAIT=0`, `VICTORY_TITLE_PRIORITIES=1`, `VICTORY_AMBIENT=0`, `VICTORY_INDIRECT_BATCH=0`, `VICTORY_UPSCALER=6`. `VICTORY_WAIT_RESIDENT`, `VICTORY_INDIRECT_WINDOW` and `VICTORY_SHOW_AFTER` stay on. Debug mode is on (`VICTORY_D3D12_DEBUG=1`, `VICTORY_D3D12_GBV=1`, `VICTORY_D3D12_DRED=light`) so the D3D12 layer names the command behind the RDNA2 page fault. The watchdog now trips at free RAM below 0.75 GiB or commit above 96.5%; the earlier 1.5 GiB / 92% trip stopped a run that was still drawing.
- Verified 2026-11-26: `-DryRun` resolves the command; `-BindOnly` mapped/bound the title as `Xbox Series S` with **0 missing imports** twice. `scripts\check-tdr.ps1` confirms TDR is at Windows defaults (`TdrLevel` absent = 3), so a GPU hang should end the run rather than blue-screen. The title was **not executed** in either test.
- Last unguarded run hard-crashed the PC on 2026-11-26: bugcheck `0x000000d1` (`DRIVER_IRQL_NOT_LESS_OR_EQUAL`) in `amdkmdag.sys`.
- This machine is an ROG Zephyrus G14 GA402RJ: Ryzen 7 6800HS, **16 GB RAM**, Radeon **RX 6700S (8 GB VRAM)**. (Windows WMI misreports the card as ~4 GB; the laptop variant has 8 GB.)
- The project documents ~30–45 GB RAM and ~10.5 GB VRAM on its test PC. This laptop is far below that, which is why the launcher caps textures/staging/card mirrors and watches memory. A watchdog stop in `play-watchdog.log` is a deliberate safety stop, not a title crash or a blue-screen; the 2026-11-26 blue-screens were separate AMD `amdkmdag.sys` TDRs before these caps.
