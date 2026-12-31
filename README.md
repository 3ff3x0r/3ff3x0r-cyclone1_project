# ZX Spectrum for TRHMSX (Altera Cyclone I EP1C12)

A standalone, timing-closed **ZX Spectrum / TK90X / Pentagon 128** FPGA implementation for the **TRHMSX v1.51** (`EP1C12Q240C8N`, `EPCS4`, 16-bit SDR SDRAM). It boots directly from a FAT16 or FAT32 microSD card into a Z80 startup menu (`MENU.BIN`) supporting 9 classic machine profiles, real-time `.TAP` cassette loading, and read-only Pentagon 128 Beta Disk (`.TRD` / TR-DOS) images—all fitting in **60% of the EP1C12's logic elements** with positive TimeQuest timing slack across every clock domain.

> **Latest Pre-Release:** [Phase 3.5 `v0.4.0` · `spectrum-v0.4.0-98f91d7`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.4.0-98f91d7) — downloadable `.pof`, OCM-compatible `.pld`, `MENU.BIN`, `FLASH.BIN`, `SAVEMGR.BIN`, SHA-256 checksums, and third-party notices.
>
> **Project Plan:** [docs/ROADMAP.md](docs/ROADMAP.md) — phased roadmap, LE/M4K optimization budget, and guide for contributors/forks.

---

## Table of Contents

- [Current Status, Blockers & Next Steps](#current-status-blockers--next-steps)
- [Supported Machine Profiles & Menu Features](#supported-machine-profiles--menu-features)
- [Technical Architecture & Implementation Details](#technical-architecture--implementation-details)
- [EP1C12 Resource & Timing Report (`d3995e0`)](#ep1c12-resource--timing-report-d3995e0)
- [Repository Layout](#repository-layout)
- [Quick Start: Flash & Prepare SD Card](#quick-start-flash--prepare-sd-card)
- [Building & Automated Verification](#building--automated-verification)
- [Attributions, Acknowledgments & Licenses](#attributions-acknowledgments--licenses)

---

## Current Status, Blockers & Next Steps

### Where we are (as of 30 December 2026)

| Milestone | Tag / Commit | Automated Sim | Quartus II 11.0 SP1 (EP1C12) | Physical TRHMSX v1.51 |
| --- | --- | --- | --- | --- |
| **M1 · Raw-SD TK90X boot** | [`tk90x-m1-board-boot`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/tk90x-m1-board-boot) (`c8d6e25`) | All pass | 6,204 LEs (51%), 38 M4Ks, `+0.266 ns` WNS | TK90X 60 Hz ROM boot confirmed (28 Dec 2026) |
| **M2 · FAT16/32 Menu, 9 Profiles, TAP & Beta Disk** | [`spectrum-m2-menu-d3995e0`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-m2-menu-d3995e0) (`d3995e0`) | All pass | **7,215 LEs (60%)**, **38 M4Ks (73%)**, **`+0.186 ns` WNS / `0.000 ns` TNS**, 0 unconstrained clocks | Initial `MENU.BIN` boot & `.TAP` load confirmed (30 Dec 2026); full bench checklist in progress |

### Current Blockers & Open Hardware Kinks

We are **not** blocked on FPGA synthesis, timing closure, or simulation—all automated suites pass and timing is closed. Remaining sign-off items are gated on **physical TRHMSX hardware testing**:

1. **Full multi-profile bench verification (blocking M2 final sign-off):** Physical validation is still in progress across all 9 machine profiles (16K, 48K, 128K, +2 grey, +2A all-RAM, TK90X 50/60 Hz, Pentagon 128 + TR-DOS `.TRD`), measured VGA 50/60 Hz LCD/CRT compatibility, dual 2-button joysticks, AY-3-8912 audio, and lower-4-MiB SDRAM soak.
2. **Known kink — Silent tape loading during `.TAP` playback:** In [`rtl/audio/audio_subsystem.v`](rtl/audio/audio_subsystem.v), `tap_ear_bit` (when `tap_ear_valid` is asserted) is wired only to port `FEh` (`ear_bit`) and is not yet mixed into `audio_l`/`audio_r`, so classic real-time `LOAD ""` produces no audible tape sound on J11.
3. **Quartus II 11.0 SP1 build host dependency:** Cyclone I (`EP1C12`) requires legacy Altera Quartus II 11.0 SP1 Web Edition (Windows/32-bit Linux legacy toolchain) for synthesis, P&R, TimeQuest, and `.pof` generation. All RTL linting, Yosys checks, mixed-language simulations, and Z80 firmware builds run natively on modern Linux.

### Immediate Next Steps

1. **Finish Phase 1 bench testing** using a FAT16/32 SD card populated with `MENU.BIN`, `/ROMS/`, diagnostic `.TAP`/`.ROM` tests, games, and `.TRD` images, logging results in [`results/ep1c12-timing.md`](results/ep1c12-timing.md).
2. **Ship Phase 1 stabilization build:** Add a **Classic tape-loading audio toggle** in `Settings and tools` (mixing `tap_ear_valid && tap_ear_bit` into J11 audio when enabled), fix any bench kinks found, and reclaim `~147 LEs` by sharing the main ULA during `boot_overlay`.
3. **Proceed to Phase 2–5** in [`docs/ROADMAP.md`](docs/ROADMAP.md): modular `/APPS/*.BIN` menu plugins, instant `.SNA`/`.Z80` snapshot loading, Turbo Z80 (`7/14/21.48 MHz`), shared raw SPI shifter (`-500 LEs`), on-SD in-system EPCS4 core flasher (`/APPS/FLASH.BIN`, no PC/USB Blaster needed), save/load states, onboard ESP8266 Wi-Fi BBS UART, and cherry-picked Next-Lite features.

---

## Supported Machine Profiles & Menu Features

Machine hardware configuration and ROM selection are cleanly decoupled inside `MENU.BIN`:

| Machine Profile | RAM | Timing / Raster | Paging | Default Auto-Discovered ROM (`/ROMS/` or `/`) | AY PSG Default |
| --- | --- | --- | --- | --- | --- |
| **TK90X 48K 60 Hz** | 48 KiB | TK90X 60 Hz | Fixed 48K | `TK90X.ROM` (`TK90X48.ROM`) — 16 KiB | Off (toggleable) |
| **TK90X 48K 50 Hz** | 48 KiB | TK90X 50 Hz | Fixed 48K | `TK90X.ROM` (`TK90X48.ROM`) — 16 KiB | Off (toggleable) |
| **TK90X 16K 60 Hz** | 16 KiB | TK90X 60 Hz | Fixed 16K | `TK90X.ROM` (`TK90X16.ROM`) — 16 KiB | Off (toggleable) |
| **Sinclair 48K PAL** | 48 KiB | 48K PAL (224×312) | Fixed 48K | `48.ROM` (`SPEC48.ROM`) — 16 KiB | Off (toggleable) |
| **Sinclair 16K PAL** | 16 KiB | 48K PAL (224×312) | Fixed 16K | `48.ROM` (`SPEC16.ROM`) — 16 KiB | Off (toggleable) |
| **Sinclair 128K** | 128 KiB | 128K PAL (228×311) | `7FFDh` (2 ROMs) | `128.ROM` (`SPEC128.ROM`) — 32 KiB | On |
| **Spectrum +2 grey** | 128 KiB | 128K PAL (228×311) | `7FFDh` (2 ROMs) | `PLUS2.ROM` (`128.ROM`) — 32 KiB | On |
| **Spectrum +2A** | 128 KiB | +2A/+3 PAL | `7FFDh` + `1FFDh` all-RAM (4 ROMs) | `PLUS2A.ROM` (`PLUS3.ROM`) — 64 KiB | On |
| **Pentagon 128** | 128 KiB | Pentagon (224×320, uncontended) | `7FFDh` + Beta TR-DOS ROM (slot 2) | `PENTAGON.ROM` (`128.ROM`) 32 KiB + `TRDOS.ROM` 16 KiB | On |

### Stage-2 Startup Menu (`MENU.BIN`) Highlights
- **Home options:** `Start machine`, `Browse SD card` (FAT16/32 folders up to 8 deep, A–Z sort, `ALL`/`TAP`/`ROM`/`TRD` filter, pagination), `Machine and ROM` (combined or manual per-slot 16 KiB ROM assignment), `TR-DOS` (Pentagon 128 + 640 KiB `.TRD` shortcut), `Calculator` (16-bit DEC/HEX/BIN), and `Settings and tools` (input mapping, Joy 1/2 Button B binding, AY PSG toggle, eject media, live Input monitor, VGA color-bar pattern, J11 Speaker check, SD card remount/retry, and EPCS4 Core recovery guide).
- **In-guest hotkeys:** `F9` TAP play/pause, `F10` TAP rewind, `F11` soft guest reset (preserves active ROMs & media), `F12` return to startup menu (persists and restores machine, ROMs, media, and joystick settings via CRC-checked SDRAM state at `0x050000`).

---

## Technical Architecture & Implementation Details

Full frozen hardware contracts are documented in [`docs/contracts/interfaces.md`](docs/contracts/interfaces.md) and [`docs/TRHMSX-Spectrum-Port.md`](docs/TRHMSX-Spectrum-Port.md).

### 1. Clocking & PLL (`boards/trhmsx_v151/trhmsx_spectrum_top.v`, `rtl/video/video_clock_enables.v`)
- Board oscillator: **21.47727 MHz** crystal (`PIN_28`).
- Single Cyclone I `altpll` generates:
  - `clk[0]` = **85.909 MHz** (`clk_sys`): unified fabric, SDRAM controller, arbiter, ULA, audio, SD SPI, media, and VGA scanout clock.
  - `clk[1]` = **21.477 MHz** (`clk_cpu`): drives `T80pa` (currently enabled via `ce_cpu` at nominal 3.5 / 3.547 MHz; provides `+2.882 ns` slack for future Phase 2 turbo speeds).
  - `extclk[0]` = **85.909 MHz** (phase-shifted): forwarded SDRAM clock pad (`sdram_clk`, `PIN_38`).
- `video_clock_enables.v` derives model-specific registered `ce_ula`, `ce_cpu`, and `ce_psg` pulses via phase accumulators while preserving exact CPU/ULA phase ordering.

### 2. Memory Subsystem & Private SDRAM Byte Map (`rtl/memory/`)
- **SDR SDRAM (`sdram_x16.v`):** 16-bit interface to MT48LC16M16A2TG (`U5`) with byte-lane `DQM`, automatic refresh scheduling (`7.8125 µs` interval), and deterministic worst-case guest service (19 fabric cycles max including refresh overlap).
- **Two-client arbiter (`mem_arbiter.v`):** Arbitrates between `cpu_mem_*` (priority) and `ld_mem_*` (boot DMA, ROM promotion, TAP playback, Beta Disk sector reads).
- **Screen mirror (`screen_mirror.v`):** 27 × M4K blocks mirroring physical Bank 5 and Bank 7 video RAM (`0x0000–0x1AFF`, 6,912 bytes each) snooped on all SDRAM writes, giving the ULA zero-contention reads.
- **Private 22-bit SDRAM byte map (within the verified lower 4 MiB):**

| SDRAM Byte Range | Size | Purpose |
| --- | --- | --- |
| `0x000000–0x01FFFF` | 128 KiB | Active guest RAM (8 × 16 KiB banks; Bank 5 at `0x014000`, Bank 7 at `0x01C000`) |
| `0x020000–0x02FFFF` | 64 KiB | Active guest ROM slots 0–3 (promoted atomically during commit) |
| `0x030000–0x03FFFF` | 64 KiB | Boot-menu ROM staging buffer (copied to `0x020000` on commit) |
| `0x040000–0x04FFFF` | 64 KiB | Reserved loader workspace |
| `0x050000–0x05FFFF` | 64 KiB | Persistent `MenuState` across `F12` recovery (magic `"TRHM"` + CRC-16) |
| `0x060000–0x0FFFFF` | 640 KiB | Mounted read-only `.TRD` Beta Disk image (exact 655,360 bytes) |
| `0x080000–0x0FFFFF` | 512 KiB | Mounted `.TAP` image (1–524,288 bytes; mutually exclusive with `.TRD`) |
| `0x100000–0x3FFFFF` | 3 MiB | Free inside 4 MiB window (reserved for Phase 3 SDRAM save-state slots / DivMMC) |

### 3. CPU, MMU, ULA & Boot Orchestration (`rtl/core/`, `rtl/top/`)
- **CPU (`spectrum_cpu.v` / `cpu_clock_bridge.v`):** Wraps VHDL-93 `T80pa` (`mist-devel/T80`) with predecoded bus strobes and clock-domain handshaking to the `85.909 MHz` fabric.
- **MMU (`spectrum_mmu.v`):** Implements fixed 16K/48K, Sinclair 128K/+2 (`7FFDh`), `+2A` (`7FFDh` + `1FFDh` including all four all-RAM maps), and Pentagon 128 + Beta Disk TR-DOS ROM auto-entry (`0x3Dxx` opcode fetch while ROM 1 active) / exit (`addr >= 0x4000`). Exports registered `beta_io_active` to keep I/O timing clean.
- **ULA (`spectrum_ula.v`):** Implements 6 machine raster timings, border, flash, floating bus, I/O contention, and physical-bank contention (properly contending banks 4–7 on `+2A` including all-RAM modes).
- **Boot Orchestrator (`boot_orchestrator.v`, `boot_bus_adapter.v`, `boot_loader_regs.v`):** Holds guest reset during `boot_overlay=1`, maps the 4 KiB on-chip stage-1 ROM (`boot.hex`) at `0x0000–0x0FFF`, Bank 5 screen at `0x4000–0x5FFF`, and loader RAM at `0x6000–0xFFFF`. On commit (`port DEh = 0x07`), hardware validates the profile descriptor, promotes staged ROM slots `0x030000 → 0x020000`, atomically latches `cfg_*`, drops `boot_overlay`, and releases the guest Z80 at `0x0000`.

### 4. Two-Stage SD Boot & FAT16/32 Firmware (`rtl/storage/`, `firmware/menu/`)
- **SD SPI hardware (`sd_spi_reader.v`, `boot_sd_bridge.v`):** Handles slow 400 kHz SD initialization, SDSC/SDHC detection, fast block reads into a 1-M4K 512-byte sector buffer, and explicit software-triggered remount (`port F0h bit 1`).
- **Stage-1 ROM (`firmware/menu/boot.c` → `boot.hex`, 3,816 / 4,096 B, 8 M4Ks):** Embedded in the FPGA bitstream. Mounts a bare volume or primary MBR FAT16/32 partition (types `04h`/`06h`/`0Bh`/`0Ch`/`0Eh`, 512 B sectors), locates `/MENU.BIN`, follows fragmented cluster chains, verifies trailing little-endian CRC-16/CCITT-FALSE, and jumps to `0x6000`. Displays diagnostic lamp codes `A1–A5` on failure (see [`firmware/menu/BOOT.md`](firmware/menu/BOOT.md)).
- **Stage-2 Menu (`firmware/menu/MENU.BIN`, 19,637 / 36,864 B):** Compiled with SDCC 4.6.0 (`code 0x6000`, `RAM 0xE200`). Shares the read-only FAT16/32 driver (`fat.c`), uses Z80 `OTIR` burst streaming to SDRAM DMA port `D9h`, and handles all profile staging, UI, and tools (see [`firmware/menu/MENU.md`](firmware/menu/MENU.md)).

### 5. Video, Audio, Inputs & Media (`rtl/video/`, `rtl/audio/`, `rtl/io/`, `rtl/media/`)
- **VGA (`video_scandoubler.v`):** Dual-line-buffer (2 M4Ks) scandoubler emitting 31 kHz VGA with 6-bit-per-channel RGB DAC output and separate HSYNC/VSYNC.
- **Audio (`audio_subsystem.v`, `ay_3_8912.v`):** AY-3-8912 PSG (ports `FFFDh`/`BFFDh`, ABC stereo A+B left / C+B right) mixed with ULA beeper onto the TRHMSX dual 6-bit stereo DAC (`J11`), plus boot-overlay speaker test tone.
- **Inputs (`ps2_receiver.v`, `spectrum_ps2_keyboard.v`, `input_subsystem.v`):** PS/2 Set 2 decoder with multi-source modifier tracking (prevents stuck `CAPS`/`SYMBOL SHIFT`), plus dual DE-9 2-button joysticks supporting `Dual Sinclair`, `P1 Kempston + P2 Sinclair`, `Keyboard only`, and configurable Button B bindings.
- **Media (`tap_player.v`, `beta_disk.v`):**
  - `tap_player.v`: Streams staged `.TAP` blocks from SDRAM into authentic real-time EAR pilot, sync, and data pulses (compatible with TK90X and custom ROM loaders).
  - `beta_disk.v`: Read-only WD1793-compatible Beta Disk controller (`1Fh`/`3Fh`/`5Fh`/`7Fh`/`FFh` ports, active only when TR-DOS ROM is paged) serving 80-track double-sided `.TRD` images (`655,360` B) from SDRAM `0x060000–0x0FFFFF` (see [`rtl/media/beta_disk.md`](rtl/media/beta_disk.md)).

---

## EP1C12 Resource & Timing Report (`d3995e0`)

Fitted in **Quartus II 11.0 SP1 Web Edition** for **EP1C12Q240C8**:

- **Total Logic Elements:** `7,215 / 12,060` (**60%**, `4,845` LEs free)
- **Total M4K Blocks:** `38 / 52` (**73%**, `14` M4Ks / `83,968` bits free)
- **PLLs:** `1 / 2` (**50%**)
- **TimeQuest Static Timing (`0` unconstrained clocks):**
  - `clk[0]` (`85.909 MHz` fabric): Setup **`+0.186 ns` WNS / `0.000 ns` TNS**
  - `clk[1]` (`21.477 MHz` CPU): Setup **`+2.882 ns` WNS**
  - `extclk[0]` (`85.909 MHz` SDRAM): Setup **`+4.357 ns` WNS**
  - Hold: **`+0.861 ns`** · Recovery: **`+2.535 ns`** · Removal: **`+6.611 ns`** · Min Pulse Width: **`+4.002 ns`**

| Subsystem | Logic Elements | M4K Blocks | Notes |
| --- | ---: | ---: | --- |
| `core_subsystem` (incl. `T80pa` = 2,448, `ula` = 323) | 3,302 | 0 | CPU, bridge, MMU, ULA, port I/O |
| `sd_spi_reader` + `boot_sd_bridge` | 679 | 1 | Hardware SD init/read FSM + 512 B sector buffer |
| `video_subsystem` (`video_scandoubler` + enables) | 518 | 2 | Dual line-buffer VGA scandoubler |
| `audio_subsystem` (`ay_3_8912` = 461) | 480 | 0 | AY-3-8912 PSG + stereo DAC mixer |
| `mem_subsystem` (`screen_mirror` = 225, `sdram_x16` = 153) | 420 | 27 | SDRAM controller, arbiter, Bank 5/7 screen mirror |
| `tap_player` | 389 | 0 | Real-time `.TAP` pulse generator |
| `beta_disk` | 376 | 0 | Read-only WD1793 TR-DOS Beta Disk controller |
| `input_subsystem` (`ps2` + `keyboard`) | 353 | 0 | PS/2 Set 2 matrix + dual 2-button joysticks |
| `boot_loader_regs` + `boot_orchestrator` + `boot_bus_adapter` | 426 | 8 | Boot overlay, DMA, atomic commit, 4 KiB `boot.hex` |
| `gen_boot_raster.ula` + top glue | 272 | 0 | Boot menu ULA (scheduled for Phase 1 ULA reuse) |

---

## Repository Layout

```text
boards/trhmsx_v151/     Quartus II 11.0 SP1 project (.qpf/.qsf/.sdc), pins.csv, top wrapper, XP packager
docs/                   ROADMAP.md, TRHMSX-Spectrum-Port.md, contracts/interfaces.md, THIRD_PARTY_NOTICES.txt
firmware/menu/          Stage-1 FAT boot ROM (boot.c/boot.hex) & stage-2 startup menu (menu.c/stage.c/ui.c/tools.c/MENU.BIN)
results/                ep1c12-timing.md (full Quartus fit history, hashes, physical board log)
rtl/audio/              AY-3-8912 PSG & stereo audio mixer + testbenches
rtl/core/               T80pa wrapper, clock bridge, MMU, ULA, I/O decode + testbenches
rtl/io/                 PS/2 receiver, Spectrum keyboard matrix, joystick mux + testbenches
rtl/media/              Real-time TAP pulse player & read-only Beta Disk WD1793 + testbenches
rtl/memory/             SDR SDRAM x16 controller, two-client arbiter, M4K screen mirror + testbenches
rtl/storage/            SD SPI reader, sector bridge, boot loader registers (D0h–F0h) + testbenches
rtl/top/                spectrum_top, boot_orchestrator, boot_bus_adapter + mixed-language integration TBs
tests/                  Full-top Beta Disk TB (tests/beta/) and Z80 stage-1/stage-2 menu suites (tests/menu/)
vendor/                 (gitignored) Local pinned upstream checkouts per docs/VENDOR_INVENTORY.md
```

---

## Quick Start: Flash & Prepare SD Card

1. **Back up OCM first:** Keep your known-good OCM `.pof` (including EPBIOS) and programmer settings safe.
2. **Flash EPCS4:** Download `ep1c12-menu-d3995e0.pof` from the [M2 release](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-m2-menu-d3995e0) and program the EPCS4 via the TRHMSX **J8 Active Serial** header using Quartus Programmer.
3. **Prepare a FAT16 or FAT32 SD card:**
   - Copy `MENU.BIN` to the root directory (`/MENU.BIN`).
   - Place your Spectrum ROM files in `/ROMS/` (matching the table above; see [`firmware/menu/MENU.md`](firmware/menu/MENU.md) for all auto-discovered names).
   - Place `.TAP` (≤ 512 KiB) and `.TRD` (exact 655,360 B) files in any folder (clean 8.3 uppercase names recommended).
4. **Boot & Test:** Connect VGA, PS/2 keyboard / joysticks, and J11 audio, then power on. See [`firmware/menu/BOOT.md`](firmware/menu/BOOT.md) if a stage-1 error lamp (`A1–A5`) appears.

---

## Building & Automated Verification

### Rebuilding the FPGA Bitstream (Quartus II 11.0 SP1 Web Edition)
1. Populate `vendor/ZX_Spectrum-128K_MIST/T80` at the pinned commit listed in [`docs/VENDOR_INVENTORY.md`](docs/VENDOR_INVENTORY.md).
2. Open `boards/trhmsx_v151/trhmsx_spectrum.qpf` or run:
   ```bat
   cd boards\trhmsx_v151
   quartus_sh --flow compile trhmsx_spectrum
   ```
   (Use `python3 boards/trhmsx_v151/package_menu.py <out_dir>` to package a self-contained Windows XP / Quartus build archive.)

### Rebuilding Z80 Firmware (Linux, SDCC 4.6.0)
```bash
python3 firmware/menu/build_boot.py   # Rebuilds embedded 4 KiB firmware/menu/boot.hex (requires Quartus rebuild)
python3 firmware/menu/build_menu.py   # Rebuilds SD-hosted firmware/menu/MENU.BIN (drop-in on SD card)
```

### Running Full Automated Verification (Linux: GHDL, Verilator, Icarus Verilog, Yosys, GCC)
```bash
bash rtl/io/tb/run_checks.sh
bash rtl/core/tb/run_checks.sh
bash rtl/media/tb/run_checks.sh
bash rtl/top/tb/run_checks.sh         # Mixed-language spectrum_top_tb + Verilator sd_boot_tk90x_tb
bash firmware/tb/run_checks.sh
bash tests/beta/run.sh                # Full-top T80 Pentagon Beta Disk
python3 tests/menu/boot/run.py        # 25 stage-1 FAT16/32 boot & error cases
python3 tests/menu/app/run.py         # 5 end-to-end stage-1 -> stage-2 menu scenarios
```

Interested in forking or contributing? Read [`docs/ROADMAP.md`](docs/ROADMAP.md) for the phased architecture, LE/M4K optimization rules, and contributor checklist.

---

## Attributions, Acknowledgments & Licenses

This project stands on the shoulders of the retro-FPGA and ZX Spectrum open-source communities. We are deeply grateful to the authors and maintainers of every upstream project whose code, hardware documentation, or architectural work made this TRHMSX port possible:

- **Daniel Wallner (`jesus@opencores.org`) & Sorgelig (Alexey Melnikov) / MiST Developers** — [`mist-devel/T80`](https://github.com/mist-devel/T80/tree/0e89c1826cf750630ff6bddd26b833882eb9823b): Thanks for the rock-solid VHDL-93 **T80 / `T80pa`** Z80 CPU core used directly in this build (BSD-style license; see [`docs/THIRD_PARTY_NOTICES.txt`](docs/THIRD_PARTY_NOTICES.txt)).
- **Sorgelig (Alexey Melnikov) & Till Harbaum** — [`sorgelig/ZX_Spectrum-128K_MIST`](https://github.com/sorgelig/ZX_Spectrum-128K_MIST/tree/9713924d41865f3d5712f9daf8fbd9b0489f8697): Thanks for the primary ZX Spectrum 128K / +3 / Pentagon MiST core donor and architectural foundation.
- **MikeJ (Mike Johnson) & Sorgelig** — `ym2149.sv` in [`sorgelig/ZX_Spectrum-128K_MIST`](https://github.com/sorgelig/ZX_Spectrum-128K_MIST/tree/9713924d41865f3d5712f9daf8fbd9b0489f8697): Thanks for the clean **YM2149 / AY-3-8912** PSG core adapted for our `rtl/audio/ay_3_8912.v` (BSD-style license; see [`docs/THIRD_PARTY_NOTICES.txt`](docs/THIRD_PARTY_NOTICES.txt)).
- **Cristiano Gonçalves (`cristianoag`)** — [`cristianoag/trhmsx`](https://github.com/cristianoag/trhmsx/tree/f330fe7be308d1dbc701e790ec99c644e76e12fc): Thanks for designing the **TRHMSX** open-hardware board and publishing the v1.51 schematic, BOM, and production netlist (CC BY-NC-SA 4.0) that enabled every pin assignment and electrical constraint.
- **KdL (`gnogni`), Kazuhiro Tsujikawa (ESE Artists' Factory), and the OCM-PLD Community** — [`gnogni/ocm-pld-dev`](https://github.com/gnogni/ocm-pld-dev/tree/9392554e0a586fe47dfdcc03a1dba5c548396745/esemsx3): Thanks for `esemsx3`, the authoritative Cyclone I EP1C12 SDRAM/pad/Quartus II 11.0 SP1 reference and EPCS4 `cyclone_asmiblock` design pattern.
- **UnAmigaReloaded Team** ([`UnAmigaReloaded-fpga/zx`](https://github.com/UnAmigaReloaded-fpga/zx/tree/1e2741c4ecd323ab3c6fdde87edc0ddda4a0384c)) & **MiSTer FPGA Team** ([`MiSTer-devel/ZX-Spectrum_MISTer`](https://github.com/MiSTer-devel/ZX-Spectrum_MISTer)): Thanks for open reference designs on standalone SD peripherals, paging, and snapshot loading.
- **ZX Spectrum, TBBlue / Next & TK90X Communities:** Special thanks to **Fabio Belavenuto** and **Victor Trucco** (TBBlue / ZX Spectrum Next core & TK90X ULA timing dissection), **Rodolfo Guerra** (TK90X ROM catalog & documentation), the **Sinclair Wiki / World of Spectrum** maintainers (128K/+2/+2A contention & paging specifications), and the developers of **SDCC, GHDL, Verilator, Icarus Verilog, and Yosys**.

### Licensing & Redistribution Note
- Full pinned upstream revisions and per-component license details are tracked in [`docs/VENDOR_INVENTORY.md`](docs/VENDOR_INVENTORY.md).
- When redistributing compiled `.pof` bitstreams, include [`docs/THIRD_PARTY_NOTICES.txt`](docs/THIRD_PARTY_NOTICES.txt).
- **No copyrighted Spectrum/TK90X/Amstrad ROMs are stored in this repository**; users supply their own ROMs on the SD card.
