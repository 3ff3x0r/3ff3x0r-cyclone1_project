# Project Roadmap — ZX Spectrum for TRHMSX (EP1C12)

Last updated: 2026-12-30 · Current baseline: `main` (`d3995e0` fitted bitstream · [M2 Release](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-m2-menu-d3995e0))

This document is the authoritative engineering roadmap for the TRHMSX Cyclone I ZX Spectrum port. It is structured so contributors or forks can pick up any phase independently while respecting the **EP1C12Q240C8** hardware limits and static timing closure at **85.909 MHz**.

---

## 1. Current Baseline, Blockers & FPGA Budget

### Milestone Status

| Milestone | Status | Fitted Revision | Summary |
| --- | --- | --- | --- |
| **M0 · Bring-up** | Complete | `c8d6e25` | EP1C12 pinout, x16 SDRAM controller, VGA scandoubler, PS/2, 2× joystick, AY-3-8912. |
| **M1 · Raw-SD TK90X boot** | Complete | `c8d6e25` (`tk90x-m1-board-boot`) | Physical TK90X 60 Hz ROM boot confirmed on TRHMSX (28 Dec 2026). |
| **M2 · FAT16/32 Menu, 9 Profiles, TAP & Beta Disk** | **Board testing** | `d3995e0` (`spectrum-m2-menu-d3995e0`) | Stage-1 FAT16/32 boot ROM + stage-2 `MENU.BIN`, 9 profiles, `.TAP`, read-only Pentagon `.TRD`. Timing-closed (`+0.186 ns` WNS / `0.000 ns` TNS). Initial menu boot & `.TAP` load confirmed on TRHMSX (30 Dec 2026). |

### Current Blockers & Logged Bench Findings

1. **Physical TRHMSX bench validation (in progress — 30 Dec 2026):**
   - **Confirmed working on M2 (`d3995e0`):** Startup menu, FAT16 SD browsing, `.TAP` loading, *Cubix* (128K + AY sound), TR-DOS (Pentagon 128 + `.TRD`), Settings, and Joystick.
   - **Remaining shallow/untested areas:** Remaining profiles (16K, +2, +2A all-RAM, TK90X 50 Hz), dual 2-button joystick port 2, and long-run SDRAM soak.
2. **Logged kinks & hardware wishlist items from bench testing:**
   - **Kink #1 — Silent tape loading:** Fixed in `6506dbd` on `feature/phase1-2-audio-snap-turbo` (`Tape sound: On/Off` in Settings, default `On`).
   - **Wishlist #1 — Multi-load TAP pause/continue ergonomics:** `F9` already toggles Play/Pause in place, but multi-load games (e.g., *Cubix* loading story/music then stages) only pause 1 s between blocks in `.TAP` streams and can overrun the next block if `F9` isn't hit immediately. Add an optional **TAP auto-pause between blocks** (and/or pause cue) so multi-load classical loading stops cleanly until `F9` is pressed again.
   - **Wishlist #2 — Master audio volume control:** Attached dumb speakers without a physical knob can be very loud at full 6-bit DAC scale. Add OCM-style **master volume control** (persistent setting + live PS/2 hotkeys).

### EP1C12Q240C8 Resource Budget (`d3995e0` Fitter Baseline)

| Resource | Used | Capacity | Free | Primary Consumers |
| --- | ---: | ---: | ---: | --- |
| **Logic Elements** | `7,215` (60%) | `12,060` | **`4,845`** | `core_subsystem` (3,302), `sd_spi_reader`+bridge (679), `video` (518), `audio` (480), `mem` (420), `tap_player` (389), `beta_disk` (376), `input` (353) |
| **M4K RAM Blocks** | `38` (73%) | `52` | **`14`** (~7 KiB) | `screen_mirror` (**27**), `boot.hex` ROM (8), `video_scandoubler` (2), `boot_sd_bridge` (1) |
| **PLLs** | `1` (50%) | `2` | **`1`** | `memory_pll` (`85.909 MHz` fabric, `21.477 MHz` CPU, `85.909 MHz` SDRAM) |
| **External SDRAM** | `~1 MiB` | `4 MiB` verified (`32 MiB` IC) | **`~3 MiB`** | `0x100000–0x3FFFFF` free inside 4 MiB verified window |

---

## 2. Core Design Principle: Software-First on SD to Save LEs

To maximize room on the EP1C12 for high-value Phase 5 **Next-Lite** features, follow three rules across all phases:

1. **Push control, UI, and file parsing into on-SD Z80 apps (`/APPS/*.BIN`)**: Keep FPGA gates strictly for cycle-accurate timing, audio/video datapaths, and minimal hardware bridges. Everything else (snapshot parsing, EPCS4 flashing UI, save-state management, Wi-Fi setup) runs on the Z80 from SD card at **0 LEs**.
2. **Unify duplicate hardware instead of stacking peripherals:** One raw 8-bit SPI byte shifter can serve SD boot, `CMD24` SD writes, and DivMMC—reclaiming `~500 LEs` from the current hardware SD-init FSM.
3. **Don't push timing-critical I/O into fragile software:** Keep the ESP8266 UART + 512 B RX FIFO in hardware (software bit-bang drops bytes at 115,200 baud) and keep `T80_Reg` in LEs (M4Ks are scarcer than LEs on EP1C12).

---

## 3. Phased Development Plan

### Phase 1 — Hardware Validation, Stabilization & Classic Tape Audio Toggle *(Next)*
**Goal:** Close out physical M2 board testing, fix bench kinks, restore classic tape-loading sound, and reclaim easy LEs before adding new subsystems.

- **1.1 Full physical TRHMSX bench sign-off:** Record verified results for all 9 profiles, joysticks, AY PSG, VGA, `.TAP`, and `.TRD` in [`results/ep1c12-timing.md`](../results/ep1c12-timing.md).
- **1.2 Classic tape-loading audio toggle (`~10 LEs`, `0 M4K`):**
  - Add a persistent `Tape sound` (ON/OFF) option in `Settings and tools` (`MenuState` + `boot_options_diag` / `joy2_b_port` free bit).
  - When enabled and `tap_ear_valid` is asserted, mix a comfortable monitor level of `tap_ear_bit` into `audio_l`/`audio_r` in `rtl/audio/audio_subsystem.v` so real-time `LOAD ""` plays the classic tape loading song on J11.
- **1.3 LE cleanup — Reuse single main ULA for `boot_overlay` (`-147 LEs`, `0 M4K`):** *(Implemented & timing-closed in `6506dbd`, reclaiming `-154 LEs` net across Phase 1+2)*
  - Eliminate the duplicate `spectrum_ula:gen_boot_raster.ula` (`147 LEs`) by muxing the main guest `ula` inputs during `boot_overlay`.
- **1.4 Master audio volume control (`~20 LEs`, `0 M4K`) *(Confirmed on hardware in `4416918`, carried into `8f5ab04`)*:**
  - Pipelined output attenuator in `rtl/audio/audio_subsystem.v` (`Mute / 12% / 25% / 50% / 75% / 100%`) controllable both in `Settings and tools` (defaults to `50%` for dumb speakers) and live via `PgUp`/`PgDn` PS/2 hotkeys. Classic tape monitor audio stays always-on (controllable via `PgUp`/`PgDn`), and OCM-style reset shortcuts (`F12` = soft reboot, `Ctrl+F12` = menu) replace `F11`/`F12`.
- **1.5 Bench-dropped TAP extras (`0 LEs`):**
  - `TAP auto-pause` and turbo-scaled `TAP speed` were bench-tested and removed in `8f5ab04` to keep the menu and RTL lean (multi-block loaders error on forced pauses, and ~5.37 MHz turbo-TAP is too modest; manual `F9` Play/Pause remains, and optional ROM `0x0556` `LD-BYTES` flash-load is parked as a future enhancement).
- **Exit criteria:** Bench log complete, tape sound toggle, volume control, and multi-load TAP pause verified on J11, all automated suites + Quartus 85.909 MHz timing pass.

---

### Phase 2 — Modular `/APPS/*.BIN`, Instant `.SNA`/`.Z80` Loading & Turbo Z80
**Goal:** Eliminate multi-minute tape waits while preserving classic tape loading, and establish the on-SD modular app pattern so `MENU.BIN` never runs out of 36 KiB space.
**Estimated net FPGA delta:** `+140 to +255 LEs`, `0 M4Ks`.

- **2.1 Modular on-SD app loader (`/APPS/*.BIN`) (`0 LEs`):**
  - Extend `MENU.BIN` with a small chain-loader (reusing `fat.c` + SDRAM scratch) that loads standalone Z80 utilities (e.g., `/APPS/FLASH.BIN`, `/APPS/SAVEMGR.BIN`, `/APPS/WIFICFG.BIN`) on demand and returns cleanly to `/MENU.BIN`.
- **2.2 Software-first `.SNA` (48K/128K) & `.Z80` (v1/v2/v3) instant loader (`~20–40 LEs`, saves ~350–450 LEs vs HW loader):**
  - Parse and decompress `.SNA`/`.Z80` files completely in Z80 C (`MENU.BIN` or `/APPS/SNAPLOAD.BIN`), write RAM banks into SDRAM `0x000000–0x01FFFF`, set border/`7FFDh`/AY registers, and execute a ~35-byte boot-overlay register-restore stub whose final `RETN`/`JP` atomically drops `boot_overlay`.
  - Boots games in **< 0.5 seconds**.
- **2.3 Selectable Turbo Z80 (`3.5 / 7 / 14 / 21.48 MHz`) (`~100–200 LEs`, `0 M4K`):**
  - Reuse the existing `clk[1] = 21.477 MHz` (`+2.882 ns` slack) domain, bypass ULA contention in turbo mode, and gate `ce_cpu` via `WAIT_n` whenever an SDRAM read spans multiple turbo T-states (exact SDRAM-backed turbo pattern from `sorgelig/ZX_Spectrum-128K_MIST`).
  - Selectable in `Settings and tools` and/or hotkey.
- **2.4 Turbo-scaled fast TAP loading (`~15 LEs`, saves ~150–230 LEs vs HW `0x0556` trap):**
  - Scale `tap_player`'s tick divider proportionally when turbo-tape mode is active—accelerating **all** `.TAP` files (including custom loaders) up to ~6× while keeping classic 1× real-time loading + tape audio toggle intact.
- **Exit criteria:** Instant `.SNA`/`.Z80` boot verified in simulation and on hardware; 7/14/21.48 MHz turbo passes SDRAM & Z80 tests; Quartus timing closed.

---

### Phase 3 — Shared Raw SPI, On-SD EPCS4 Core Flasher & Save/Load States *(Timing-closed in `8f5ab04`!)*
**Goal:** Reclaim ~500 LEs by unifying SD SPI, unlock PC-free core updates/OCM switching from the menu, and add emulator-style save/load states.
**Measured net FPGA delta (`8f5ab04` vs M2 `d3995e0`):** **`−616 LEs` (`6,599 / 12,060`, 55%) and `−1 M4K` (`37 / 52`, 71%), `+0.366 ns` WNS / `0.000 ns` TNS!**

- **3.1 Shared raw 8-bit SPI byte shifter (`-500 LEs` net, `0 M4K` net):**
  - Replace the `596-LE` hardware SD-init FSM (`sd_spi_reader.v`) and `83-LE / 1-M4K` `boot_sd_bridge.v` with a single **~70 LE** hardware SPI byte shifter (DivMMC-compatible `E7h`/`EBh` style).
  - Move SD init, `CMD17` read, and `CMD24` block write into software (`boot.hex` + `MENU.BIN` / `/APPS/`). *(Because `boot.hex` currently has 280 bytes free, it can expand by 512 bytes using the 1 M4K freed from `boot_sd_bridge`—net 0 M4K change!)*
  - Unlocks both **SD writes (`CMD24`)** and **DivMMC hardware SPI** with zero duplicate logic.
- **3.2 In-system EPCS4 core updater / switcher / recovery (`/APPS/FLASH.BIN`) (`~15–25 LEs`, `0 M4K`):**
  - **Software-first (modeled on OCM `PLDFLASH.COM`):** All UI, `.POF`/`.RPD` header parsing, safety prompts, erase/program loops, and verification live in standalone `/APPS/FLASH.BIN` loaded from `Settings and tools` → **Core updater / recovery**.
  - **Minimal FPGA pin bridge:** Instantiate Cyclone I's native `cyclone_asmiblock` primitive (per `vendor/ocm-pld-dev/esemsx3/src/emsx_top.vhd`) behind a tiny 3-out/1-in bit-banged register **strictly gated to `boot_overlay == 1`** (unreachable from guest Spectrum code).
  - Runs at full/turbo Z80 menu speed: stages full 512 KiB image into SDRAM (`0x080000–0x0FFFFF`), verifies header/CRC and EPCS4 silicon ID (`0x12`) **before** erasing any sector, requires explicit confirmation, flashes all 8 × 64 KiB sectors, and read-back verifies every byte. Enables updating Spectrum cores or switching back to OCM MSX without a PC or USB Blaster (retaining J8 USB Blaster as hard recovery fallback).
- **3.3 Software-first Save / Load Memory States (`/APPS/SAVEMGR.BIN`) (`~50–70 LEs`, saves ~250 LEs vs HW dumper):**
  - Add a compact **NMI-to-overlay hook** (Multiface 128 / DivMMC NMI pattern) plus readback mirrors for write-only latches (`7FFDh`, `1FFDh`, border color).
  - **Step 3.3a (SDRAM quick-save slots):** Freeze/restore full 128 KiB RAM + CPU/paging/AY/border state into reserved SDRAM slots (`0x100000+`, 16+ instant slots while powered on).
  - **Step 3.3b (SD `.SNA` persistence):** Persist/load save slots via `CMD24` into pre-allocated `.SNA` files on SD (`SAVE01.SNA`–`SAVE08.SNA`), avoiding complex FAT cluster-allocation code on the Z80.
- **Exit criteria:** Bit-banged `cyclone_asmiblock` verified on disposable EPCS4 sector test + full round-trip `.pof` flash & OCM switchback; SDRAM and SD save/load states verified across 48K and 128K games; Quartus timing closed.

---

### Phase 4 — Onboard ESP8266 Wi-Fi for ZX Spectrum BBSs
**Goal:** Enable the TRHMSX's onboard `J2` ESP-01 header (`PIN_236` / `PIN_237`) so users can connect to ZX Spectrum BBSs, Telnet, and Videotex services.
**Estimated FPGA delta:** `+220–250 LEs`, `+1 M4K`.

- **4.1 Hardware UART + 512-byte RX FIFO (`~220–250 LEs`, `1 M4K`):**
  - Wire `esp_txd` (`PIN_237`, ESP→FPGA) and `esp_rxd` (`PIN_236`, FPGA→ESP) to a clean configurable-baud UART (default 115,200 baud) with a 1-M4K 512 B RX FIFO (essential because `J2` has 2-wire TX/RX without hardware RTS/CTS).
  - Expose on standard **Spectrum Next (`133Bh` / `143Bh` / `153Bh`)** and/or **ZX-Uno UART** I/O ports.
- **4.2 On-SD Wi-Fi & BBS software (`0 LEs`):**
  - Optional `/APPS/WIFICFG.BIN` helper plus compatibility with existing Spectrum Wi-Fi/BBS software (`espat-zx`, `NetManZX`, `NXTel`) using an ESP-01 flashed with standard Espressif AT or Zimodem firmware.
- **Exit criteria:** Zero dropped bytes at 115,200 baud during continuous ANSI BBS scrolling; live Telnet BBS session confirmed on hardware.

---

### Phase 5 — Cherry-Picked "Next-Lite" Pack *(Budget-Gated)*
**Goal:** Add the highest-impact modern ZX Spectrum Next / enhanced-Spectrum capabilities that fit cleanly in our remaining EP1C12 budget (~4,500+ LEs and ~13 M4Ks available after Phases 1–4!). Add one feature at a time and verify Quartus timing after each merge.

1. **`ULAplus` (`BF3Bh`/`FF3Bh`, 64-color palette from 512 colors):** `~200 LEs`, `1 M4K`.
2. **`DivMMC` + `esxDOS`:** `~450 LEs`, `0–1 M4K` — reuses Phase 3's shared raw SPI shifter + 128 KiB of SDRAM (`0x200000+`), unlocking in-guest `.SNA`/`.TAP` browsing and esxDOS dot-commands (including `NetManZX` & Wi-Fi tools).
3. **`Z80N` extended opcodes + `NextREG` (`243Bh`/`253Bh`):** `~650–800 LEs`, `1 M4K` (derived from `MiSTer-devel/ZXNext_MISTer` `t80na` + register bank exposing turbo speed, UART, and active features).
4. **`TurboSound` (2nd `ay_3_8912`) + `SpecDrum`/Covox 8-bit DAC:** `~610 LEs` (`461 LEs` for 2nd AY + `~150 LEs` DAC), `0 M4K`. *(Instantiate a clean 2nd AY rather than fragile time-multiplexing.)*
5. **M4K Reserve ("Ace in the Hole" — optional if M4Ks tighten or for Layer 2):**
   - Replace the 27-M4K `screen_mirror` with a **2-M4K SDRAM scanline prefetch buffer**, reclaiming **25 M4Ks** (jumping to ~35+ free M4Ks)—making **Layer 2** (`256×192×8bpp`) or additional BRAM features feasible on EP1C12.
6. **Optional separate `.pof` builds (if single-bitstream LE/M4K/timing limits are reached):**
   - **Spectrum `+3` (`uPD765` FDC + `.DSK`)** or heavy **Layer 2** builds can ship as alternate `.pof` files—made effortless to swap on the board thanks to Phase 3's `/APPS/FLASH.BIN`!

---

## 4. Explicitly Out of Scope / Decisions Not to Take

| Item | Decision & Technical Reason |
| --- | --- |
| **Cartridge slot (`J13`/`J16`) external keyboard / bus expansion** | **Dropped** per project owner decision; cartridge slots remain safely parked/idle. |
| **Full ZX Spectrum Next core** (128 sprites, tilemap, Copper, full NextZXOS) | **Out of scope** — exceeds EP1C12 (`12,060` LEs, `52` M4Ks) silicon capacity. |
| **Software bit-banged ESP8266 UART** | **Rejected** — 3.5 MHz Z80 drops characters at 115,200 baud during BBS scrolling; hardware UART + 1-M4K FIFO is worth the ~220 LEs. |
| **Time-multiplexed single AY for TurboSound** | **Rejected** — degrades Cyclone I timing closure for marginal LE savings vs a clean 2nd `ay_3_8912` (`461 LEs`). |
| **Moving `T80_Reg` (`259 LEs`) into M4K** | **Rejected** — M4Ks are scarcer than LEs on EP1C12. |

---

## 5. Guide for Forks & Contributors

If you fork this repository to tackle any phase above:

1. **Respect the frozen subsystem contracts:** Read [`docs/contracts/interfaces.md`](contracts/interfaces.md) before changing cross-module ports. Keep board-specific pinout and PLL logic inside `boards/trhmsx_v151/` and portable RTL inside `rtl/`.
2. **Run every automated check before touching Quartus:**
   - `bash rtl/io/tb/run_checks.sh`, `bash rtl/core/tb/run_checks.sh`, `bash rtl/media/tb/run_checks.sh`, `bash rtl/top/tb/run_checks.sh`, `bash firmware/tb/run_checks.sh`, `bash tests/beta/run.sh`, `python3 tests/menu/boot/run.py`, `python3 tests/menu/app/run.py`.
3. **Cyclone I timing hygiene (`85.909 MHz`):**
   - Never gate high-fanout async `rst_n` into synchronous datapaths.
   - Register control/select outputs (`boot_overlay`, `beta_io_active`, `boot_bus_req/io/we`, `ce_*`) at subsystem boundaries so combinational depth stays short.
   - Require **0 unconstrained clocks**, **positive WNS**, and **0.000 ns TNS** in Quartus II 11.0 SP1 TimeQuest before tagging a release, and archive results in [`results/ep1c12-timing.md`](../results/ep1c12-timing.md).
4. **Keep ROMs out of Git & preserve attributions:** Never commit copyrighted ROM images. When adapting upstream HDL, record the exact source repo/commit/license in [`docs/VENDOR_INVENTORY.md`](VENDOR_INVENTORY.md) and update [`docs/THIRD_PARTY_NOTICES.txt`](THIRD_PARTY_NOTICES.txt) if synthesized into the bitstream.

---

## 6. Reference Open-Source Repositories

| Phase / Feature | Reference Repositories |
| --- | --- |
| Snapshot load/save & Turbo CPU/TAP | [`MiSTer-devel/ZX-Spectrum_MISTer`](https://github.com/MiSTer-devel/ZX-Spectrum_MISTer), [`sorgelig/ZX_Spectrum-128K_MIST`](https://github.com/sorgelig/ZX_Spectrum-128K_MIST), [`A46006/ZX-Fusion`](https://github.com/A46006/ZX-Fusion) |
| EPCS4 `cyclone_asmiblock` & `PLDFLASH` pattern | [`gnogni/ocm-pld-dev`](https://github.com/gnogni/ocm-pld-dev) (`esemsx3/src/emsx_top.vhd`) |
| ESP8266 UART & Spectrum BBS clients | [`zxdos/zxuno`](https://github.com/zxdos/zxuno), [`jakubcabal/uart-for-fpga`](https://github.com/jakubcabal/uart-for-fpga), [`IgnacioMonge/espat-zx`](https://github.com/IgnacioMonge/espat-zx), [`IgnacioMonge/NetManZX`](https://github.com/IgnacioMonge/NetManZX) |
| DivMMC, ULAplus & Next-Lite extensions | [`mprato/DivMMC`](https://github.com/mprato/DivMMC), [`UnAmigaReloaded-fpga/zx`](https://github.com/UnAmigaReloaded-fpga/zx), [`MiSTer-devel/ZXNext_MISTer`](https://github.com/MiSTer-devel/ZXNext_MISTer) |
