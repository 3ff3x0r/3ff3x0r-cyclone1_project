# ZX Spectrum for TRHMSX (Altera Cyclone I EP1C12)

A standalone, timing-closed **ZX Spectrum / TK90X / Pentagon 128** FPGA implementation for the **TRHMSX v1.51** (`EP1C12Q240C8N`, `EPCS4`, 16-bit SDR SDRAM). It boots directly from a FAT16 or FAT32 microSD card into a full-speed Z80 startup menu (`MENU.BIN`) supporting 9 classic machine profiles, **Next-Lite extensions** (**NextREG `0x50–0x57` 8 KiB MMU** with **1 MiB Next RAM** (`128 × 8 KiB` pages), **Z80-DMA** (`6Bh`/`0Bh`, zxnDMA WR0–WR6 block copy/fill/I/O), **20 Z80N hardware opcodes** incl. `NEXTREG r,n` (`ED 91`) & `NEXTREG r,A` (`ED 92`), **Layer 2** `256×192×8bpp` 1-M4K SDRAM scanline engine via `123Bh` + NextREG `0x12–0x17` with 96 KiB double-buffering & hardware X/Y scroll, **DivMMC + esxDOS** `E3h`/`E7h`/`EBh` with 128 KiB SDRAM RAM + 8 KiB EEPROM + **`Ctrl+F8` DivMMC NMI** into `NMI.SYS`, **NextREG** `243Bh`/`253Bh`, **ULAplus** 64-color 18-bit VGA palette `BF3Bh`/`FF3Bh`, **TurboSound** dual AY-3-8912 stereo, and **SpecDrum/Covox** 8-bit DAC `DFh`/`FBh`), **7.16 MHz 2× Turbo** (`F11` live toggle + faster SD menu boot), onboard **ESP8266 Wi-Fi UART** (Spectrum Next `133Bh–153Bh` + `/APPS/WIFICFG.BIN`), instant `.SNA`/`.Z80` snapshots, `F8` NMI save/load states (SDRAM slots + SD `.SNA` via `CMD24`), in-system fast EPCS4 core flashing (`.POF`/`.PLD`/`.RPD`), real-time `.TAP` cassette loading with audible tape monitor + live `PgUp`/`PgDn` volume, read-only Pentagon 128 Beta Disk (`.TRD` / TR-DOS), and full 6-input custom joystick remapping—all fitting in **79% of the EP1C12's logic elements (`2,565` LEs free)** and **40 / 52 M4Ks (`12` M4Ks free)** with zero TimeQuest timing violations across every clock domain (`+0.278 ns` `clk[0]` WNS, `+1.385 ns` `clk[1]` WNS).

> **SD app** · [NEXLOAD 1.0, BANKTEST v3 and Layer 2 demos](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/nexload-v1.0.0) · [Install and use](firmware/apps/nexload/README.md)
>
> **FPGA and menu:** [Phase 5.7 `v0.10.0` · `spectrum-v0.10.0-c2d95c1`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.10.0-c2d95c1) — downloadable `.pof`, OCM-compatible `.pld`, `MENU.BIN`, `FLASH.BIN`, `SAVEMGR.BIN`, `WIFICFG.BIN`, `DMADEMO.SNA`, `LAYER2.SNA`, SHA-256 checksums, and third-party notices.
>
> **Project Plan:** [docs/ROADMAP.md](docs/ROADMAP.md) — phased roadmap, LE/M4K optimization budget, and guide for contributors/forks.

---

## Table of Contents

- [Current Status, Blockers & Next Steps](#current-status-blockers--next-steps)
- [Supported Machine Profiles & Menu Features](#supported-machine-profiles--menu-features)
- [Technical Architecture & Implementation Details](#technical-architecture--implementation-details)
- [EP1C12 Resource & Timing Report (`c2d95c1`, `v0.10.0`)](#ep1c12-resource--timing-report-c2d95c1-v0100)
- [Repository Layout](#repository-layout)
- [Quick Start: Flash & Prepare SD Card](#quick-start-flash--prepare-sd-card)
- [Building & Automated Verification](#building--automated-verification)
- [Attributions, Acknowledgments & Licenses](#attributions-acknowledgments--licenses)

---

## Current Status, Blockers & Next Steps

### Where we are (as of 31 December 2026)

| Milestone | Tag / Commit | Automated Sim | Quartus II 11.0 SP1 (EP1C12) | Physical TRHMSX v1.51 |
| --- | --- | --- | --- | --- |
| **M1 · Raw-SD TK90X boot** | [`tk90x-m1-board-boot`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/tk90x-m1-board-boot) (`c8d6e25`) | All pass | 6,204 LEs (51%), 38 M4Ks, `+0.266 ns` WNS | TK90X 60 Hz ROM boot confirmed (28 Dec 2026) |
| **M2 · FAT16/32 Menu, 9 Profiles, TAP & Beta Disk** | [`spectrum-m2-menu-d3995e0`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-m2-menu-d3995e0) (`d3995e0`) | All pass | 7,215 LEs (60%), 38 M4Ks (73%), `+0.186 ns` WNS | Initial menu, TAP, *Cubix*, & TR-DOS confirmed (30 Dec 2026) |
| **Phase 3.5 · `v0.4.0` Snapshots, Save States, Fast EPCS4 Flasher, Turbo & Custom Joy Remap** | [`spectrum-v0.4.0-98f91d7`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.4.0-98f91d7) (`98f91d7`) | All pass (RTL + 12/12 Menu + 5/5 Flash) | **6,834 LEs (57%, `−381` LEs vs M2)**, **37 M4Ks (71%)**, **1/1 ASMI**, **`+0.141 ns` WNS / `0.000 ns` TNS**, 0 unconstrained clocks | **Confirmed on TRHMSX (30 Dec 2026):** fast menu, live `F11` turbo, custom Joy 1 remap, `F8` freeze/resume, SDRAM + SD `.SNA` saves, fast `.POF`/`.PLD` EPCS4 flashing, `PgUp`/`PgDn` volume |
| **Phase 4 + 5.1 · `v0.5.0` ESP8266 Wi-Fi UART, ULAplus & Polish Pass** | [`spectrum-v0.5.0-fa7da38`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.5.0-fa7da38) (`fa7da38`) | All pass (RTL incl. `esp_uart_tb` & `phase4_wifi_ulaplus_tb` + 29/29 Boot + 12/12 Menu + 5/5 Flash) | **7,084 LEs (59%, `+250` LEs vs v0.4.0)**, **39 M4Ks (75%)**, **1/1 ASMI**, **`+0.089 ns` WNS / `0.000 ns` TNS**, 0 unconstrained clocks | Confirmed on TRHMSX (31 Dec 2026) |
| **Phase 5.2 + 5.3 · `v0.6.0` Z80N, NextREG, TurboSound (2×AY) & SpecDrum/Covox DAC** | [`spectrum-v0.6.0-c3e5cf2`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.6.0-c3e5cf2) (`c3e5cf2`) | All pass (RTL incl. `phase5_nextlite_tb` + GHDL donor-equivalence + 29/29 Boot + 12/12 Menu + 5/5 Flash) | **8,181 LEs (68%, `3,879` free LEs)**, **39 M4Ks (75%, `0` extra M4Ks)**, **1/1 ASMI**, **`+0.280 ns` WNS / `0.000 ns` TNS**, 0 unconstrained clocks | **Confirmed on TRHMSX (31 Dec 2026):** `NEXTTEST.SNA` (all 7 tests + 2×AY + DAC) and `ULAPLUS.SNA` passed on silicon |
| **Phase 5.4 · `v0.7.0` DivMMC + esxDOS (`E3h`/`E7h`/`EBh`)** | [`spectrum-v0.7.0-cb15290`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.7.0-cb15290) (`cb15290`) | All pass (RTL incl. `phase5_divmmc_tb` + 12/12 Menu/SaveMgr) | **8,264 LEs (69%, `+83` LEs vs v0.6.0, `3,796` free LEs)**, **39 M4Ks (75%, `0` extra M4Ks)**, **1/1 ASMI**, **`0.000 ns` WNS / `0.000 ns` TNS**, 0 unconstrained clocks | **Confirmed on TRHMSX (31 Dec 2026):** esxDOS 0.8.9 boots & mounts `MSXTR` FAT16 cleanly (`ESXDOS.SYS [OK]`, `NMI.SYS [OK]`, `BETADISK.SYS [OK]`) |
| **Phase 5.5 · `v0.8.0` 7.16 MHz Turbo, 18 Z80N Opcodes, `Ctrl+F8` DivMMC NMI & Major Timing Pipeline Overhaul** | [`spectrum-v0.8.0-656e1d4`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.8.0-656e1d4) (`656e1d4`) | All pass (RTL incl. 7.16 MHz Turbo, 18 Z80N opcodes, `phase5_divmmc_tb`, `core_sdram_tb` 0 late reads/writes + 12/12 Menu/SaveMgr) | **8,437 LEs (70%, `3,623` free LEs)**, **39 M4Ks (75%, `0` extra M4Ks)**, **1/1 ASMI**, **`+0.114 ns` `clk[0]` WNS / `+0.875 ns` `clk[1]` WNS / `0.000 ns` TNS**, 0 unconstrained clocks | **Confirmed on TRHMSX (31 Dec 2026):** 7.16 MHz Turbo, `Ctrl+F8` DivMMC NMI, 18 Z80N opcodes & pipelined fabric working cleanly |
| **Phase 5.6 · `v0.9.0` Layer 2 (`256×192×8bpp`, 1-M4K 16-bit SDRAM Scanline Engine)** | [`spectrum-v0.9.0-d514b1c`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.9.0-d514b1c) (`d514b1c`) | All pass (RTL incl. `phase5_layer2_tb` 0 deadline misses + 12/12 Menu/SaveMgr) | **8,670 LEs (72%, `+233` LEs vs v0.8.0, `3,390` free LEs)**, **40 M4Ks (77%, `+1` M4K, `12` free M4Ks)**, **1/1 ASMI**, **`+0.478 ns` `clk[0]` WNS / `+1.632 ns` `clk[1]` WNS / `0.000 ns` TNS**, 0 unconstrained clocks | **Confirmed on TRHMSX (31 Dec 2026):** `LAYER2.SNA` 256×192×8bpp RGB332 gradient, smooth diagonal hardware scroll & `0xE3` transparent window over ULA confirmed on silicon |
| **Phase 5.7 · `v0.10.0` NextREG `0x50–0x57` 8 KiB MMU (1 MiB), `NEXTREG ED 91/92` & Z80-DMA (`6Bh`/`0Bh`)** | [`spectrum-v0.10.0-c2d95c1`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.10.0-c2d95c1) (`c2d95c1`) | All pass (RTL incl. `phase5_mmu_dma_tb` + `phase5_layer2_tb` + 12/12 Menu/SaveMgr) | **9,495 LEs (79%, `2,565` free LEs)**, **40 M4Ks (77%, `0` extra M4Ks, `12` free M4Ks)**, **1/1 ASMI**, **`+0.278 ns` `clk[0]` WNS / `+1.385 ns` `clk[1]` WNS / `0.000 ns` TNS**, 0 unconstrained clocks | **Confirmed on TRHMSX (31 Dec 2026):** `DMADEMO.SNA` (1 MiB MMU, `NEXTREG` opcodes, Z80-DMA copy/fill into Layer 2) & `DEMO2.SNA` confirmed on silicon |

### Current Status & Immediate Next Steps

All **Phase 1–4** and **Phase 5.1–5.7 (`ULAplus`, `TurboSound`, `SpecDrum/Covox`, `20 Z80N opcodes` incl. `NEXTREG`, `NextREG 0x50–0x57` 1 MiB MMU, `Z80-DMA`, `DivMMC + esxDOS + Ctrl+F8 NMI`, `7.16 MHz 2× Turbo`, and `Layer 2 256×192×8bpp`)** milestones are complete and timing-closed on EP1C12 (`9,495 / 12,060` LEs, **`2,565` free LEs**, **`12` free M4Ks**, **`+0.278 ns` `clk[0]` WNS / `+1.385 ns` `clk[1]` WNS**).

1. **NEXLOAD 1.0** runs as an SD app. The TRHMSX passed all 19 BANKTEST v3 rows and ran SimpleLayer2 and the JNEXT border demo. See the [loader guide](firmware/apps/nexload/README.md) for supported files and final build verification.
2. **Next hardware work** — reduce `screen_mirror` from 27 to 2 M4Ks. The target is 37 free M4Ks for sprites and tilemaps. See [the roadmap](docs/ROADMAP.md).
3. **Toolchain note:** Cyclone I (`EP1C12`) synthesis/P&R/TimeQuest uses Quartus II 11.0 SP1 Web Edition; all RTL linting, Yosys checks, mixed-language simulations, and Z80 firmware builds run natively on modern Linux.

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

### Stage-2 Startup Menu (`MENU.BIN`, `v0.10.0`) & Modular `/APPS/*.BIN` Highlights
- **Home options:** `Start machine`, `Browse SD card` (FAT16/32 folders up to 8 deep, A–Z sort, `ALL`/`SNAP`/`TAP`/`ROM`/`TRD` filter, pagination), `Machine and ROM`, `TR-DOS`, `Save / Load states` (`/APPS/SAVEMGR.BIN`), `Settings and tools` (Input mapping incl. `P1 Custom+P2 IF2` + `Remap Joy 1` with 4 presets, Joy 1/2 Button B, AY PSG, CPU speed, Volume preset, **`DivMMC: Off / On (esxDOS)`**, Eject media, Input monitor, VGA test, Speaker check, Retry SD, `/APPS` launcher incl. `/APPS/NEXLOAD.BIN`, `/APPS/FLASH.BIN` and `/APPS/WIFICFG.BIN`, Core recovery guide, and **`About & credits`** displaying Core `v0.10.0 (<7-char git hash>)` & Menu version), and `Resume game` when frozen.
- **In-guest hotkeys:** `F8` NMI freeze to menu (press `F8` again on Home for instant direct resume), **`Ctrl+F8` DivMMC NMI** (opens esxDOS `NMI.SYS` browser when DivMMC is On), `F9` TAP play/pause (auto-pauses Turbo during tape playback), `F10` TAP rewind, `F11` live Normal (3.5 MHz) ↔ **Turbo (7.16 MHz)** toggle, `PgUp`/`PgDn` 6-level master volume, `F12` soft guest reset, `Ctrl+F12` return to startup menu (persisting setup in SDRAM `0x050000`).

---

## Technical Architecture & Implementation Details

Full frozen hardware contracts are documented in [`docs/contracts/interfaces.md`](docs/contracts/interfaces.md) and [`docs/TRHMSX-Spectrum-Port.md`](docs/TRHMSX-Spectrum-Port.md).

### 1. Clocking & PLL (`boards/trhmsx_v151/trhmsx_spectrum_top.v`, `rtl/video/video_clock_enables.v`)
- Board oscillator: **21.47727 MHz** crystal (`PIN_28`).
- Single Cyclone I `altpll` generates:
  - `clk[0]` = **85.909 MHz** (`clk_sys`): unified fabric, SDRAM controller, arbiter, ULA, audio, SD SPI, media, and VGA scanout clock.
  - `clk[1]` = **42.955 MHz** (`clk_cpu`): drives `T80pa` (enabled via `ce_cpu` at nominal 3.5 / 3.547 MHz or 7.16 MHz Turbo).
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
| `0x050000–0x05FFFF` | 64 KiB | Menu state, NEX browser bookmark, NMI screen backup and temporary bank 5 ([map](docs/contracts/interfaces.md#external-sdram-byte-map)) |
| `0x060000–0x0FFFFF` | 640 KiB | Mounted read-only `.TRD` Beta Disk image (exact 655,360 bytes) |
| `0x080000–0x0FFFFF` | 512 KiB | Mounted `.TAP` image (1–524,288 bytes; mutually exclusive with `.TRD`) |
| `0x100000–0x27FFFF` | 1.5 MiB | SDRAM quick-save state slots (`SAVEMGR.BIN`) & staging |
| `0x280000–0x2BFFFF` | 256 KiB | DivMMC (`0x280000` 8 KiB `ESXMMC.ROM` + `0x2A0000` 128 KiB RAM) |
| `0x2C0000–0x2D7FFF` | 96 KiB | Layer 2 double-buffered VRAM (`256×192×8bpp`, MMU pages `16–27`) |
| `0x2D8000–0x2DFFFF` | 32 KiB | Gap between Layer 2 and extended MMU pages |
| `0x2E0000–0x3A7FFF` | 800 KiB | Extended Next 8 KiB MMU RAM (pages `28–127`, total **1 MiB** with `0..27`) |
| `0x3A8000–0x3FFFFF` | 352 KiB | Free inside 4 MiB verified window |

### 3. CPU, MMU, Z80-DMA, ULA & Boot Orchestration (`rtl/core/`, `rtl/top/`)
- **CPU (`T80.vhd` / `spectrum_cpu.vhd` / `cpu_clock_bridge.v`):** Wraps VHDL-93 `T80pa` (`mist-devel/T80`) extended with **20 Z80N hardware opcodes** (`ED 23` `SWAPNIB`, `ED 24` `MIRROR`, `ED 27` `TEST n`, `ED 28–2C` `BSLA`/`BSRA`/`BSRL`/`BSRF`/`BRLC` via a shared 16-bit barrel shifter, `ED 30` `MUL D,E`, `ED 31–33` `ADD HL/DE/BC,A`, `ED 34–36` `ADD HL/DE/BC,nn`, `ED 91` `NEXTREG r,n`, `ED 92` `NEXTREG r,A`, `ED 93–95` `PIXELDN`/`PIXELAD`/`SETAE`) plus **NextREG (`243Bh`/`253Bh`)** hardware control registers, with a 2-state `7.16 MHz` Turbo clock bridge (`cpu_clock_bridge.v`) and registered SDRAM request handshaking to the `85.909 MHz` fabric.
- **MMU (`spectrum_mmu.v`, `core_subsystem.v`):** Implements fixed 16K/48K, Sinclair 128K/+2 (`7FFDh`), `+2A` (`7FFDh` + `1FFDh` including all four all-RAM maps), Pentagon 128 + Beta Disk TR-DOS ROM auto-entry, DivMMC M1 automap, and **NextREG `0x50–0x57` 8 KiB MMU** (128 × 8 KiB pages = **1 MiB RAM** with precomputed SDRAM bases for zero-adder address translation).
- **Z80-DMA (`z80_dma.v`):** ZX Spectrum Next `zxnDMA` (`6Bh`/`0Bh`) supporting WR0–WR6 block copy, fixed-source fill, inc/dec/fixed addressing, auto-restart, status/counter readback, and DMA-to-SpecDrum DAC (`DFh`/`FBh`) / NextREG (`253Bh`) streaming through the MMU and registered SDRAM pipeline (`0` extra M4Ks).
- **ULA (`spectrum_ula.v`):** Implements 6 machine raster timings, border, flash, floating bus, I/O contention, and physical-bank contention (properly contending banks 4–7 on `+2A` including all-RAM modes).
- **Boot Orchestrator (`boot_orchestrator.v`, `boot_bus_adapter.v`, `boot_loader_regs.v`):** Holds guest reset during `boot_overlay=1`, maps the 4 KiB on-chip stage-1 ROM (`boot.hex`) at `0x0000–0x0FFF`, Bank 5 screen at `0x4000–0x5FFF`, and loader RAM at `0x6000–0xFFFF`. On commit (`port DEh = 0x07`), hardware validates the profile descriptor, promotes staged ROM slots `0x030000 → 0x020000`, atomically latches `cfg_*`, drops `boot_overlay`, and releases the guest Z80 at `0x0000`.

### 4. Two-Stage SD Boot, Raw SPI & FAT16/32 Firmware (`rtl/storage/`, `firmware/menu/`)
- **Shared raw SD SPI (`raw_spi_master.v`, `boot_spi_bridge.v`):** Lean Mode-0 8-bit SPI byte shifter (`F2h`/`F3h`) supporting 400 kHz SD init, 21.48 MHz fast reads (`CMD17`), and sector writes (`CMD24`) in software.
- **EPCS4 ASMI bridge (`epcs_asmi_bridge.v`):** Cyclone I `cyclone_asmiblock` behind ports `F1h` (control) and `F8h` (5.37 MHz hardware 8-bit Mode-0 SPI shifter), strictly gated to `boot_overlay == 1`.
- **Stage-1 ROM (`firmware/menu/boot.c` → `boot.hex`, 4 KiB, 8 M4Ks):** Embedded in the FPGA bitstream. Mounts a bare volume or primary MBR FAT16/32 partition (types `04h`/`06h`/`0Bh`/`0Ch`/`0Eh`, 512 B sectors), backs up Bank 5 screen on `F8` NMI freeze, locates `/MENU.BIN`, follows fragmented cluster chains, verifies trailing little-endian CRC-16/CCITT-FALSE, and jumps to `0x6000`. Displays diagnostic lamp codes `A1–A5` on failure (see [`firmware/menu/BOOT.md`](firmware/menu/BOOT.md)).
- **Stage-2 Menu (`firmware/menu/MENU.BIN`, 32,262 / 36,864 B) & Modular Apps (`/APPS/*.BIN`):** Compiled with SDCC 4.6.0 (`code 0x6000`, `RAM 0xE200`). Includes `/APPS/FLASH.BIN` (EPCS4 `.POF`/`.PLD`/`.RPD` flasher with Z80-asm accelerated staging), `/APPS/SAVEMGR.BIN` (8 SDRAM slots + SD `.SNA`), and `/APPS/WIFICFG.BIN` (ESP-01 AT/Zimodem setup & mini terminal). See [`firmware/menu/MENU.md`](firmware/menu/MENU.md).

### 5. Video (`Layer 2` + `ULAplus`), Audio, Inputs, Wi-Fi UART & Media (`rtl/video/`, `rtl/audio/`, `rtl/io/`, `rtl/media/`)
- **Layer 2 (`layer2_engine.v`):** ZX Spectrum Next **`256×192×8bpp`** (RGB332) bitmap graphics backed by 96 KiB SDRAM (`0x2C0000–0x2D7FFF`, double-buffered via NextREG `0x12`/`0x13`), port `123Bh` write/read/48K paging & visibility, NextREG `0x14` transparency (default `0xE3`), `0x15` ULA/L2 priority, and `0x16`/`0x17` smooth hardware X/Y scroll—using **only 1 M4K** (`256×16` ping-pong line buffer with 16-bit SDRAM word prefetch at ~31% bandwidth).
- **VGA & ULAplus (`video_scandoubler.v`, `spectrum_ula.v`, `core_subsystem.v`):** Dual `512×9` M4K line-buffer scandoubler emitting 31 kHz VGA with 6-bit-per-channel (18-bit) RGB DAC output. Supports **ULAplus (`BF3Bh`/`FF3Bh`)** 64-color palette (`1 M4K`, `GGGRRRBB` expanded to 18-bit RGB) alongside exact classic 15-color Spectrum output and Layer 2 compositing.
- **ESP8266 Wi-Fi UART (`esp_uart.v`):** Hardware 8N1 UART on TRHMSX `J2` (`PIN_237` RX, `PIN_236` TX) with 1-M4K 512-byte RX FIFO and internal `/3` (`28.636 MHz`) prescaler tick, exposed on **ZX Spectrum Next UART ports (`133Bh` / `143Bh` / `153Bh`)** in both guest mode (`NXTel`, `SpecTerm`, `BobsTerm`) and `boot_overlay` (`/APPS/WIFICFG.BIN`).
- **Audio (`audio_subsystem.v`, `ay_3_8912.v`):** **TurboSound** dual AY-3-8912 PSG (`FFFDh` chip-select `FFh`/`FEh`, `BFFDh` data, ABC/ACB stereo via NextREG `0x08` bit 5) + **SpecDrum (`DFh`) / Covox (`FBh`)** 8-bit DAC mixed with ULA beeper and always-on tape monitor onto the TRHMSX dual 6-bit stereo DAC (`J11`), with 6-level master volume (`PgUp`/`PgDn`).
- **Inputs (`ps2_receiver.v`, `spectrum_ps2_keyboard.v`, `input_subsystem.v`):** PS/2 Set 2 decoder with multi-source modifier tracking (prevents stuck `CAPS`/`SYMBOL SHIFT`), plus dual DE-9 2-button joysticks supporting `Dual Sinclair`, `P1 Kempston + P2 Sinclair`, `Keyboard only`, and `P1 Custom+P2 IF2` (6-input custom key remapper).
- **Media (`tap_player.v`, `beta_disk.v`):**
  - `tap_player.v`: Streams staged `.TAP` blocks from SDRAM into authentic real-time EAR pilot, sync, and data pulses (compatible with TK90X and custom ROM loaders).
  - `beta_disk.v`: Read-only WD1793-compatible Beta Disk controller (`1Fh`/`3Fh`/`5Fh`/`7Fh`/`FFh` ports, active only when TR-DOS ROM is paged) serving 80-track double-sided `.TRD` images (`655,360` B) from SDRAM `0x060000–0x0FFFFF` (see [`rtl/media/beta_disk.md`](rtl/media/beta_disk.md)).

---

## EP1C12 Resource & Timing Report (`c2d95c1`, `v0.10.0`)

Fitted in **Quartus II 11.0 SP1 Web Edition** for **EP1C12Q240C8**:

- **Total Logic Elements:** `9,495 / 12,060` (**79%**, `2,565` LEs free — includes 1 MiB 8 KiB MMU, 20 Z80N opcodes incl. `NEXTREG`, Z80-DMA, Layer 2, DivMMC, TurboSound, DAC, ULAplus, ESP8266 UART, and all 9 classic machines!)
- **Total M4K Blocks:** `40 / 52` (**77%**, `12` M4Ks free — `0` extra M4Ks for MMU + Z80-DMA!)
- **ASMI Blocks:** `1 / 1` (**100%**, `cyclone_asmiblock` gated strictly to `boot_overlay == 1`)
- **PLLs:** `1 / 2` (**50%**)
- **TimeQuest Static Timing (`0` unconstrained clocks):**
  - `clk[0]` (`85.909 MHz` fabric): Setup **`+0.278 ns` WNS / `0.000 ns` TNS** (0 violations)
  - `clk[1]` (`42.955 MHz` CPU): Setup **`+1.385 ns` WNS**
  - `extclk[0]` (`85.909 MHz` SDRAM): Setup **`+4.357 ns` WNS**
  - Hold: **`+0.822 ns`** · Recovery: **`+2.815 ns`** · Removal: **`+6.541 ns`** · Min Pulse Width: **`+4.002 ns`**

Full fit history across all revisions is archived in [`results/ep1c12-timing.md`](results/ep1c12-timing.md).

---

## Repository Layout

```text
boards/trhmsx_v151/     Quartus II 11.0 SP1 project (.qpf/.qsf/.sdc), pins.csv, top wrapper, XP packager
docs/                   ROADMAP.md, TRHMSX-Spectrum-Port.md, contracts/interfaces.md, THIRD_PARTY_NOTICES.txt
firmware/apps/          NEXLOAD, FLASH, SAVEMGR and WIFICFG on SD
firmware/menu/          Stage-1 FAT boot ROM (boot.c/boot.hex) & stage-2 startup menu (menu.c/stage.c/ui.c/tools.c/MENU.BIN)
results/                ep1c12-timing.md (full Quartus fit history, hashes, physical board log)
rtl/audio/              AY-3-8912 PSG & stereo audio mixer + testbenches
rtl/core/               T80pa wrapper, clock bridge, MMU, ULA, I/O decode + testbenches
rtl/io/                 PS/2 receiver, Spectrum keyboard matrix, joystick mux, ESP8266 Next UART + testbenches
rtl/media/              Real-time TAP pulse player & read-only Beta Disk WD1793 + testbenches
rtl/memory/             SDR SDRAM x16 controller, two-client arbiter, M4K screen mirror + testbenches
rtl/storage/            Shared raw SD SPI, EPCS4 ASMI bridge, boot loader registers (D6h–FDh) + testbenches
rtl/top/                spectrum_top, boot_orchestrator, boot_bus_adapter + mixed-language integration TBs
tests/                  Full-top Beta Disk TB (tests/beta/) and Z80 stage-1/stage-2 menu suites (tests/menu/)
vendor/                 (gitignored) Local pinned upstream checkouts per docs/VENDOR_INVENTORY.md
```

---

## Quick Start: Flash & Prepare SD Card

1. **Back up OCM first:** Keep your known-good OCM `.pof` / `.pld` (including EPBIOS) safe.
2. **Install the v0.10.0 core if needed.** Use `ep1c12-menu-c2d95c1.pof` via J8 Active Serial or `SPEC100.PLD` with the in-system flasher from the [v0.10.0 release](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.10.0-c2d95c1). Existing v0.10.0 boards can go directly to the SD update.
3. **Prepare a FAT16 or FAT32 SD card:**
   - Copy `MENU.BIN` to the root directory (`/MENU.BIN`).
   - For [NEX files](firmware/apps/nexload/README.md), copy `NEXLOAD.BIN` to `/APPS/`, place the demos in `/SPECTRUM/` and open **Settings and tools → SD apps → NEXLOAD.BIN**.
   - Copy `FLASH.BIN`, `SAVEMGR.BIN`, and `WIFICFG.BIN` into `/APPS/`.
   - Place your Spectrum ROM files in `/ROMS/` (see [`firmware/menu/MENU.md`](firmware/menu/MENU.md)).
   - Place `.SNA`, `.Z80`, `.TAP` (≤ 512 KiB), and `.TRD` (exact 655,360 B) files in any folder (clean 8.3 uppercase names recommended).
   - Optional: pre-allocate `SAVE01.SNA`..`SAVE04.SNA` (`49,179` B for 48K or `131,103` B for 128K) in `/SAVES/` for persistent SD save states, and place `.POF`/`.PLD`/`.RPD` cores in `/CORES/` for in-system core switching.
4. **Boot & Play:** Connect VGA, PS/2 keyboard / joysticks, and J11 audio, then power on. See [`firmware/menu/BOOT.md`](firmware/menu/BOOT.md) if a stage-1 error lamp (`A1–A5`) appears.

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
python3 firmware/apps/nexload/build_nexload.py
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
python3 tests/menu/app/run.py         # 12 end-to-end menu scenarios
```

The [NEXLOAD guide](firmware/apps/nexload/README.md#rebuild-and-verify) covers the additional NEX tests and demo builds.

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
