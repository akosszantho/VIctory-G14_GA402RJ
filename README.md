# VIctory on an RX 7900 XTX

A fork of [VIctory](https://github.com/Marvisak/VIctory), a compatibility layer
that runs an Xbox Series title natively on Windows from files the user supplies.

## The goal

**The Series X version at 4K output (drawn at 1440p) with ray tracing on,
looking the way it does on the Xbox**, on an AMD RX 7900 XTX first.

In this order:

1. **A correct picture.** Textures and models reach full detail and stay there
   (no pop-in or pop-out, no flickering trees), and ray-traced lighting is right:
   not too dark, not too bright, no flicker.
2. **Then the frame rate:** 30 fps or more with ray tracing on, then as high a
   frame rate and as low frame times as the PC allows.
3. **Then smaller PCs:** 32 GB (later 16 GB) of RAM and smaller cards.

The way there is **porting, not emulating**: patching the title's renderer so it
behaves the way a PC renderer does, rather than having the layer watch and copy
the console's shared memory every frame. Shaders are translated ahead of time
into a versioned store that is kept between builds. The Series S profile and
ray tracing off stay available.

**This repository contains no game files, code or assets.** You need your own
copy of the game. It is not affiliated with or endorsed by the game's developer
or publisher.

## Where it stands (2026-11-26)

Tested on one machine only: Windows 11, Intel i9-12900K, 64 GB RAM, Radeon
RX 7900 XTX, renderer patches 1, 2, 5, 6 and 7 on. Runs of 270 s in a city
street: standing still, then walking and turning the camera.

| Version | Standing | Walking | RAM |
|---|---|---|---|
| **Series X, 4K drawn at 1440p, ray tracing on (the goal)** | 99 ms (10 fps) | ~110 ms (9 fps) | 45 GB |
| Series X, 4K drawn at 1440p, ray tracing off | 49 ms (20 fps) | ~62 ms (16 fps) | 45 GB |
| Series X, 1080p output, ray tracing off | 40 ms (25 fps) | ~43 ms (23 fps) | 42 GB |
| Series S, ray tracing off | 43 ms (23 fps) | ~64 ms (16 fps) | 37 GB |

Known problems with ray tracing on, being worked on now: lighting flickers and
swings between too dark and too bright even when nothing moves; dark rooms and
backgrounds; models and textures stay at their lowest detail for a long time
while the title streams (worst in the intro); trees flicker.

Earlier measurements with ray tracing off:

| | |
|---|---|
| City street, Series S profile, renderer patches 1, 2, 5, 6 and 7 on | about 45 ms a frame (about 22 fps, 44.9 ms in run merge-5) |
| Same, patches 1, 2, 5 and 6 | 45.6 ms, p95 47 ms |
| Same, patches 1, 2 and 5 | 47.3 ms (about 21 fps), p95 49 ms |
| Series X profile, patches 1+2 | about 53 ms (about 19 fps) |
| Same scene before the patches | 57-75 ms (13-17 fps) |
| Shaders the title uses that translate | all of them (25,790 of 25,985; the rest are unused geometry shaders) |
| Memory | about 30 GB of private memory, 10.5 GB of VRAM: **64 GB of RAM recommended** for now |

It started at 280 ms a frame in the same scenes three days earlier. What sets
the frame now is the one thread that submits the title's work to the card
(about 40 ms); the card itself needs about 36 ms and now waits about 7 ms a frame with nothing queued.

### Reports from other GPUs

| GPU and build | What the contributor observed |
|---|---|
| Radeon RX 9060 XT (16 GB), `cd8dfc0` with local changes | In the same Series X interior at 1080p, the game averaged 19.8 fps with ray tracing off and 15.6 fps with it on. Indirect lighting showed white patches and dark smears. [Run settings and results](https://github.com/Belobug/VIctory-Belobug-AMD/issues/313) |
| GeForce RTX 3090 (24 GB), `a-publier@cd8dfc0` | The prison rendered. Two warm Series S runs averaged 545 and 532 ms per frame. The contributor reported 10.0 and 10.2 GB of VRAM in those runs. [Run settings and results](https://github.com/Belobug/VIctory-Belobug-AMD/issues/333) |
| Intel Arc B580 (12 GB), revision unreported | Startup and initial menu navigation worked. Further menu interaction slowed to about 0.7 fps before D3D12 device removal. [Crash report](https://github.com/Belobug/VIctory-Belobug-AMD/issues/98) |

The 10.5 GB of VRAM in the RX 7900 XTX table is the usage reported for that run.
Memory use and frame time depend on the scene and settings. The [ray-tracing notes](docs/fork-ray-tracing.md)
describe which lighting paths run and the remaining rendering issues.

### Renderer patches (off by default while they are tested)

| Switch | What it does |
|---|---|
| `VICTORY_PORT_CONSTANTS=1` | The title's 174 MB constants heap is read by the card where the title writes it: no uploads, no fills |
| `VICTORY_PORT_DESCRIPTORS=1` | The title's descriptor-table stores are patched (byte-checked) to report the slots they write, instead of a scan of ~600,000 slots a frame |
| `VICTORY_PORT_CBV=1` | Translated shaders read constant buffers in place as raw bytes (~22,000 fills a frame to none; -4.7 ms) |
| `VICTORY_PORT_GUARD=1` | The write guards' lock is shared by faults and refreshes, with a claim per 64 KiB block; the submission's planning runs beside it (title threads' waits 29 ms to ~2 ms a frame; -2 ms) |
| `VICTORY_PORT_JOURNAL=1` | The heaps' records are asked for at the title's submit, and the journal's notes are split into 64 parts with locks of their own (the submit thread's waits ~5 ms + 1 ms to ~0.3 ms; -1 to -3 ms) |

### Other switches

| Switch | What it does |
|---|---|
| `--console series-s` | The Series S profile: 1080p output, about 5 ms faster, a softer picture |
| `VICTORY_OUTPUT=1920x1080` | The title renders to that output size itself (Series X profile; about 16 ms less card time) |
| `VICTORY_FRAME_INTERVAL_MS=16.667` | Lets the title go above 30 fps (menus and videos reach 60; the game's clock stays right) |
| `VICTORY_AMBIENT_SETTLE` | How fast light settles after walking indoors (on by default, `250,3`; `0` turns it off) |
| `VICTORY_TEXTURE_STORE=1` | Converted textures kept between runs (about 8 ms a frame for now: off) |
| `VICTORY_KBM_GTA=1` | Optional GTA V PC-style keyboard and mouse mapping on the stand-in pad: `F2` or `` ` `` (`~`) toggles mouse-look and auto-hides the cursor while locked (`Esc`/`P`/focus loss unlocks and restores it), LMB/RMB = RT/LT, MMB/`C` = R3, `Shift` = A, `Space` = X, `R` = B, `F` = Y, `Tab` = LB, `Q` = RB, `Ctrl` = L3, `E` = D-pad Right, `V` = View. Tune with `VICTORY_MOUSE_SENS` (default `1.0`) and `VICTORY_MOUSE_INVERT_Y=1` (or pass via `scripts\play.ps1 -More @{VICTORY_KBM_GTA='1'}`) |

What is known to be wrong:

- Trees, signs and far objects flicker in the distance in some places.
- Lighting is too bright or too dark after walking indoors, until the title has
  run for a while; rooms with little direct light are too dark without `-RayTracing`.
- Textures of what just came into view appear late while the title streams.
- The first run of a new build stutters while the driver makes pipelines
  (`victory warm` makes them ahead).
- Recording a frame in the world makes the title's own watchdog end it.

## How to run it

You need Windows 10/11 x64, a CPU with AVX2, a Direct3D 12 GPU with shader
model 6.6 and mesh shaders, Rust (the toolchain is pinned), the MSVC build
tools, and your own dump of the title.

```powershell
git clone https://github.com/avatarmanz/VIctory-7900XTX
cd VIctory-7900XTX
copy victory.example.toml victory.toml      # then set your paths, outside this folder
cargo build --locked --profile diag -p victory --features diagnostics
scripts\play.ps1 -Exe <path of your copy's executable>
```

The launcher requests light device removal diagnostics (DRED) by default with
`-Build diag`. DRED requires `--features diagnostics`. For a release binary
built with that feature, request DRED with
`-Build release -More @{VICTORY_D3D12_DRED='light'}`.

`scripts\play.ps1 -Safe` leaves out the newest, faster ways; try it first when
something is wrong. `-RayTracing` turns the title's ray-traced indirect light on.

For PC FSR 4.1.2, set `[paths].fidelityfx_dir` in `victory.toml` or
`VICTORY_FIDELITYFX_DIR` to the folder containing AMD's signed
`amd_fidelityfx_upscaler_dx12.dll`. Use the DirectX 12 upscaler in
`Kits/FidelityFX/signedbin`. [AMD FSR SDK 2.4.0](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/tree/v2.4.0/Kits/FidelityFX/signedbin)

`scripts\play.ps1 -Exe <path> -Fsr4K quality` selects 2560×1440 input for
the retail 1.0.2.1 Series X 4K SDR profile. `balanced` selects 2258×1270
and `performance` selects 1920×1080. All three output 3840×2160. With
`victory run` directly, set `VICTORY_FSR_4K` to the preset name.
AMD's SDK offers FSR 4.1.2 for some cards only. Where it does not, the
newest FSR 3.1 it offers is used in its place and the log says so; its
picture differs from FSR 4's. Where it offers neither, the run stops
before the title starts and names the versions that were offered.
The log reports the provider at context creation and the actual input and
output sizes at the first successful temporal dispatch. The title profile
and PC FidelityFX bridge were ported from [DexNom/VIctory](https://github.com/DexNom/VIctory/commit/ab34a8b21477c94da2a6cf07249138e8bc84602e).

On a hybrid-graphics PC, the runtime and offline pipeline checks prefer a
high-performance adapter with Shader Model 6.6. The runtime logs its adapter
name, PCI vendor and device IDs, and dedicated VRAM. Set
`VICTORY_D3D12_ADAPTER` to a zero-based DXGI index or part of the adapter's
name to select it explicitly. With the launcher, pass
`-More @{VICTORY_D3D12_ADAPTER='NVIDIA'}`.

Before the first run, ahead of time (both can be stopped and go on later):

```powershell
target\diag\victory.exe shaders <the shader archives>   # every shader translated, minutes
target\diag\victory.exe warm --used                     # pipelines earlier runs drew with, for a new driver or build
```

Commands, debugging switches and upstream's own description:
[docs/README-fxceless.md](docs/README-fxceless.md). Every `VICTORY_...` switch is
described in a comment where it is read.

### Local profile: G14 + RX 7900 XTX

This fork's older stable profile is `g14/local-main`; the RX 6700S port is on
the new `g14/port-6700s-final` branch of
`https://github.com/akosszantho/VIctory-G14_GA402RJ.git`. The `origin` remote
points upstream and returns 403 for this user, so do not push there.

Start the supplied GTA 6 executable from a separate PowerShell session with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File 'C:\Users\akosszantho\Projects\VIctory-7900XTX\scripts\play-gta6.ps1' -Build release
```

`-Build release` is the wrapper default and is explicit here for reproducibility.
It always adds `-AutoEnter`; caller `-More @{...}` values win over the 64
profile overrides. The wrapper calls exactly:

```powershell
& '.\scripts\play.ps1' -Safe -ThrottleWatchdog -Build release -AutoEnter -Exe 'C:\Users\akosszantho\Desktop\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe' -More $Minimum
```

`-ThrottleWatchdog` and the 14 GiB job limit are mandatory on this machine.
Only change environment values through `play.ps1 -More @{NAME='value'}`; the
launcher clears inherited `VICTORY_*` values. The GTA 6 folder is read-only:
only its EXE may be started, never edited or deleted.

The low-memory renderer profile is selected automatically below 24 GiB of RAM
or 10.5 GiB of VRAM. `VICTORY_HELD_LEVELS`, `VICTORY_LAZY_TEXTURES` and
`VICTORY_TEXTURE_GUARD` must never be `0`. The current HUD is a compact,
alpha-blended 320x176 corner box: `F3` toggles it, `VICTORY_PANEL=0` hides it,
`VICTORY_PANEL_FULL=1` restores the old 540x354 layout, and
`VICTORY_PANEL_BLEND=0` restores the opaque copy-only blit if a driver rejects
the blend pipeline.

Character movement was visually confirmed by the user. RAM/commit growth
after the world load and the `0x887A0020` device-removal problem are still
open; see [debug/README.md](debug/README.md) for the bug ledger, forbidden
experiments and same-window A/B measurement scripts. No `cool_fox` merge until
those are resolved.

### RX 6700S / 16 GB low-memory port (2026-11-28, in progress)

A second local profile targets the RX 6700S 8 GB / 15.25 GiB host. This fork
stays the base; Belobug, `skornuta/victory-memory-stack`,
`DesignWithTommy/ClaudeTheftAuto` (CTA, GPL-3.0), `DoubleGhosty/cool_fox` and
`trustno1-coder/VIctory-NVIDIA` are donors of already-proven pieces. Work was
started on local branch `port-6700s-base` (`c134017a`) and committed/pushed as
the **new** `g14/port-6700s-final` branch
(`https://github.com/akosszantho/VIctory-G14_GA402RJ.git`), never to `origin`
(the upstream fork does not accept this user) and never to `g14/main`.

Most ported mechanisms have their own `VICTORY_*` gate, default ON, with `=0`
restoring the old path for A/B. The exceptions are `VICTORY_SECTION_MB` (takes
a value; `2` is the default, `0` restores one section), `VICTORY_RELAY_COPY`
(opt-in `=1`, inert while `VICTORY_RELAY='0'` is mandatory) and
`VICTORY_LIST_IDLE_TRIM_S` (opt-in/off). Revert patches for each phase live in
`C:\Users\akosszantho\AppData\Local\Temp\opencode\phase*.patch`. Mandatory rule:
if a change worsens fps or the picture, revert **that** phase first, then
find the cause and propose an alternative. Keep `-ThrottleWatchdog`, the 14 GiB
job object, the HUD/F3 diagnostics (on by default; `VICTORY_PANEL=0` is only an
opt-in hide switch, not part of the run profile), `VICTORY_TITLE_FPS='30'`,
`VICTORY_LEVELS_ON_DEMAND=1` and the read-only GTA6 folder; no framegen,
rays/BVH, BAR, `VICTORY_WINDOW_KB`, window-budget or pool caps, or
`VICTORY_LAZY_VIRTUAL`.

The low-memory gates are (`=0` restores the old path unless the status column
says otherwise):

| Gate | Default / A/B | Effect |
|---|---|---|
| `VICTORY_ALLOCATOR_TRIM`, `VICTORY_ALLOCATOR_TRIM_S=30` | ON | Replace command allocators older than 30 s so one huge loading frame is not kept for the run |
| `VICTORY_SCRATCH_TRIM`, `VICTORY_BUDGET_PACK`, `VICTORY_COMPARE_PIECES` | ON | Release scratch upload, compact the budget, compare shader writes in pieces |
| `VICTORY_WINDOW_COALESCE` | ON | Reuse the oldest covering loose window instead of making a duplicate |
| `VICTORY_SECTION_MB=2` | value `2` | 2 MiB title-memory sections; `=0` restores the old single-section layout |
| `VICTORY_BUFFER_POOL` | ON | 64 MiB upload/shared CPU-buffer heaps, 4 MiB cutoff, failed-growth backoff |
| `VICTORY_SLOT_EXPIRE`, `VICTORY_SLOT_EXPIRE_MAX=128`, `VICTORY_SLOT_EXPIRE_DYNAMIC` | ON | Null stale descriptor views; bounded sweep, dynamic bits not requeued forever |
| `VICTORY_LANDED_LAG=4` | ON | Landed-list recycle lag 4 instead of 16 (`=0`: 16) |
| `VICTORY_SECTION_GONE_FIX` | ON | Drop section mappings the title has released |
| `VICTORY_OOM_DROP` | ON | On `E_OUTOFMEMORY`, drop idle pool blocks at once (throttled to once per 2 s) |
| `VICTORY_OOM_RETRY` | ON | Retry a CPU buffer that failed with `E_OUTOFMEMORY` up to 3 times after a drop |
| `VICTORY_LIST_IDLE_TRIM_S` | OFF / opt-in | Idle-list trim in seconds; `=30` measured worse (54 OOM vs 4) |
| `VICTORY_RELAY_COPY` | OFF / inert | Code gate needs `=1` **and** a relay mode; `VICTORY_RELAY='0'` is mandatory, so no A/B arm |

`VICTORY_RELAY_COPY` is left in the code but inert because
`VICTORY_RELAY='0'` is mandatory. CTA lean copy was not ported: its `CTA_MEM=1`
needs per-block read/write sets this fork's `LOOSE` window identity cannot
provide safely.

The pagefile on this host was changed from system-managed (`0 0`) to a fixed
`c:\pagefile.sys 24576 24576` MiB and the machine was rebooted. Restore with
`0 0` (system-managed) or `9216 9216` and a reboot. This only raises the commit
limit; it does not fix retained allocations. The 14 GiB job limit is not the
binding constraint and stays unchanged. See
[debug/README.md](debug/README.md#rx-6700s--16-gb-low-memory-port-2026-11-28)
for the phase list, A/B protocol and donor credits.

## What is different here

In short; the reasons and the measurements are in [docs/findings.md](docs/findings.md).

- **List calls are written down, not carried out, on the title's threads**
  (`VICTORY_THIN`): eight threads of ours translate them.
- **Submissions are prepared by a thread of ours and joined**
  (`VICTORY_ASYNC_SUBMIT`, `VICTORY_JOIN_PARTS`), with what can be spread over
  threads spread: refreshes, compares (AVX2), descriptor records, landings.
- **What shaders wrote comes back beside the write guards**, by the dwords that
  changed, on a thread of its own (`VICTORY_RELAY`, `VICTORY_LAND`).
- **Buffer fills that need bytes still on the card are done on the card**
  (`VICTORY_CARD_STEPS`) instead of waiting for it.
- **The title's writes are caught more cheaply**: one view opened at a fault,
  blocks that rest, places in the title's code that look before they write.
- **Textures go up on a copy queue of their own** and a slot shows one only after
  its upload ran, which also ended a device loss that came every 15 minutes or so.
- **Boats float**: textures that shaders write and the title's CPU reads go back
  to title memory (from fxceless and Geckomacabre, on by default here).
- **Frame record and replay** with per-pass times and shader variants compared
  turn by turn ([docs/replay.md](docs/replay.md)).

## Credits

This is a tree of other people's work with more on top. The history is kept, and
commits taken from elsewhere name the commit and its author.

- **[VIctory](https://github.com/Marvisak/VIctory)** by Marvisak and its
  contributors: the loader, the runtime services, the Direct3D 12 back end and
  the shader recompiler.
- **[fxceless/victory-fork](https://github.com/fxceless/victory-fork)**: the fork
  this one started from, and the people whose pull requests it carries.
- **[DexNom/VIctory](https://github.com/DexNom/VIctory)**: ray tracing fixes,
  cube gradients, sparse textures.
- **[Belobug/VIctory-Belobug-AMD](https://github.com/Belobug/VIctory-Belobug-AMD)**:
  the ambient light idea, pipeline workers, and work by romainhedouin.
- **[FQY55kai/ZJOU-VICTORY](https://github.com/FQY55kai/ZJOU-VICTORY)**.
- **[myokex/victory-amd](https://github.com/myokex/victory-amd)**: the guard over
  every view of a page (with Spexivus, joroyt and tightfall), and Joshua Odom's
  reads into title memory.
- **Geckomacabre** and **cxy0072019-sketch**: the texture read-back.
- **[XCL](https://github.com/ivall/xcl)** (GPL-2.0-only) was read for how the same
  title behaves under another layer; no code of it is here.
- This fork's changes were made with [Claude Code](https://claude.com/claude-code).

## License

GPL-3.0-or-later, as VIctory. See [LICENSE](LICENSE); the one file that is not
covered is named in [docs/asset-policy.md](docs/asset-policy.md).
