# Project Roadmap — ZX Spectrum for TRHMSX (EP1C12)

Last updated: 2027-01-01 · Board-tested branch build `f7b4ad7` on `feature/screen-mirror-scanline`. Published core: `v0.10.0` (`c2d95c1` · [v0.10.0 Pre-Release](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.10.0-c2d95c1))

This document is the authoritative engineering roadmap for the TRHMSX Cyclone I ZX Spectrum port. It is structured so contributors or forks can pick up any phase independently while respecting the **EP1C12Q240C8** hardware limits and static timing closure at **85.909 MHz**.

---

## 1. Current Baseline, Bench Status & FPGA Budget

### Milestone Status

| Milestone | Status | Fitted Revision | Summary |
| --- | --- | --- | --- |
| **M0 · Bring-up** | Complete | `c8d6e25` | EP1C12 pinout, x16 SDRAM controller, VGA scandoubler, PS/2, 2× joystick, AY-3-8912. |
| **M1 · Raw-SD TK90X boot** | Complete | `c8d6e25` (`tk90x-m1-board-boot`) | Physical TK90X 60 Hz ROM boot confirmed on TRHMSX (28 Dec 2026). |
| **M2 · FAT16/32 Menu, 9 Profiles, TAP & Beta Disk** | Complete | `d3995e0` (`spectrum-m2-menu-d3995e0`) | Stage-1 FAT16/32 boot ROM + stage-2 `MENU.BIN`, 9 profiles, `.TAP`, read-only Pentagon `.TRD`. |
| **Phase 1–2 · Audio, Volume, `.SNA`/`.Z80` Snapshots, Turbo & `/APPS/`** | Complete | `4416918` / `db15b63` | Always-on tape monitor audio, `PgUp`/`PgDn` 6-level master volume, single-ULA reuse (`-147 LEs`), instant `.SNA`/`.Z80` loading, Turbo Z80, modular `/APPS/*.BIN`, MSX 2-button joystick in menu. |
| **Phase 3 · Shared SPI, In-System EPCS4 Flasher & Save States** | Complete | `8f5ab04` | Replaced hardware SD FSM with `raw_spi_master` (`-616 LEs`, `-1 M4K`, `CMD24` writes), `cyclone_asmiblock` + `/APPS/FLASH.BIN`, `F8` NMI freeze + Bank 5 backup + `/APPS/SAVEMGR.BIN` (8 SDRAM slots + SD `.SNA`), OCM `F12`/`Ctrl+F12` reset. Confirmed on hardware. |
| **Phase 3.5 · `v0.4.0` Hardware Polish Pack** | **Hardware Confirmed** | `98f91d7` (`spectrum-v0.4.0-98f91d7`) | Fast 8-bit hardware EPCS4 SPI (`F8h`) + `.PLD` support, full-speed Turbo menu, live `F11` Turbo toggle + TAP auto-normal, Core/Menu version (`F9h`/`FAh`), fast table CRC + skip RAM CRC on load, direct `F8` resume from menu, Calculator removed, full 6-input custom Joy 1 remapper (`FBh`/`FCh` + 4 presets). Confirmed on TRHMSX (30 Dec 2026). |
| **Phase 4 + 5.1 · `v0.5.0` ESP8266 Wi-Fi UART, ULAplus & Polish Pass** | **Hardware Confirmed** | `fa7da38` (`spectrum-v0.5.0-fa7da38`) | Onboard `J2` ESP8266 Next UART (`133Bh–153Bh`, 1-M4K 512 B RX FIFO) + `/APPS/WIFICFG.BIN`, lean `ULAplus` (`BF3Bh`/`FF3Bh`, 1-M4K 64×8 palette + `512×9` scandoubler), Git commit hash (`FDh`), `About & credits`, Z80-asm accelerated `FLASH.BIN` staging. |
| **Phase 5.2 + 5.3 · `v0.6.0` Z80N, NextREG, TurboSound & SpecDrum/Covox DAC** | **Hardware Confirmed** | `c3e5cf2` (`spectrum-v0.6.0-c3e5cf2`) | 14 Z80N opcodes (shared 4-stage barrel shifter), NextREG `243Bh`/`253Bh`, TurboSound (2×AY), SpecDrum/Covox DAC (`DFh`/`FBh`), `0` extra M4Ks. Confirmed via `NEXTTEST.SNA` + `ULAPLUS.SNA`. |
| **Phase 5.4 · `v0.7.0` DivMMC + esxDOS (`E3h`/`E7h`/`EBh`)** | **Hardware Confirmed** | `cb15290` (`spectrum-v0.7.0-cb15290`) | Only `+83` LEs / `0` extra M4Ks: SDRAM `0x280000` (8 KiB `ESXMMC.ROM`) + `0x2A0000` (128 KiB RAM), M1 automap, shared hardware SPI. esxDOS 0.8.9 confirmed booting & mounting FAT16 on TRHMSX. |
| **Phase 5.5 · `v0.8.0` 7.16 MHz Turbo, 18 Z80N Opcodes & `Ctrl+F8` DivMMC NMI** | **Hardware Confirmed** | `656e1d4` (`spectrum-v0.8.0-656e1d4`) | 2-state `cpu_clock_bridge` (**7.16 MHz 2× Turbo**), 4 extra Z80N opcodes (`TEST n`, `ADD HL/DE/BC,nn` — 18 total), `Ctrl+F8` DivMMC NMI (`NMI.SYS`), and full fabric timing overhaul (2-stage `screen_mirror` M4K mux, registered SDRAM request bus). |
| **Phase 5.6 · `v0.9.0` Layer 2 (`256×192×8bpp`, 1-M4K SDRAM Engine)** | **Hardware Confirmed** | `d514b1c` (`spectrum-v0.9.0-d514b1c`) | Only `+233` LEs / `+1` M4K: `256×16` ping-pong 16-bit SDRAM scanline prefetcher (~31% bandwidth), 96 KiB double-buffered SDRAM (`0x2C0000–0x2D7FFF`), port `123Bh` paging, NextREG `0x12–0x17` (banks, `0xE3` transparency, priority, smooth X/Y scroll). Confirmed on TRHMSX via `LAYER2.SNA`. |
| **Phase 5.7 · `v0.10.0` 1 MiB 8 KiB MMU, `NEXTREG` Opcodes & Z80-DMA** | **Hardware Confirmed** | `c2d95c1` (`spectrum-v0.10.0-c2d95c1`) | `0` extra M4Ks: NextREG `0x50–0x57` 8 KiB MMU (`128 × 8 KiB` = 1 MiB RAM, precomputed SDRAM bases), `ED 91`/`ED 92` `NEXTREG` Z80N opcodes (20 total), and `6Bh`/`0Bh` `zxnDMA` engine. **`+0.278 ns` `clk[0]` WNS / `+1.385 ns` `clk[1]` WNS**. Confirmed on TRHMSX via `DMADEMO.SNA` & `DEMO2.SNA`. |
| **Phase 5.8 · NEXLOAD 1.0** | SD app | Uses `c2d95c1` | BANKTEST v3 passed 19/19 on TRHMSX. SimpleLayer2 and JNEXT Hello ran on the board. Phase D loading, metadata, warm bookmarks and readback passed on `2df1998`. |
| ULA scanline cache | Extended board pass complete | `2df1998` | 27 → 1 M4K for both screens. Owner confirmed the full checklist. |
| Independent sprites | Board pass complete | `f7b4ad7` | Both pattern formats, motion, overlap, both speeds and menu return confirmed. |

### EP1C12Q240C8 Resource Budget (`f7b4ad7` branch fit)

| Resource | Used | Capacity | Free | Notes |
| --- | ---: | ---: | ---: | --- |
| **Logic Elements** | `9,712` (81%) | `12,060` | **`2,348`** | Includes all 9 classic machines + ULAplus + ESP8266 UART + TurboSound + DAC + 20 Z80N opcodes + NextREG 1 MiB MMU + Z80-DMA + DivMMC/esxDOS + 7.16 MHz Turbo + Layer 2! |
| **M4K RAM Blocks** | `48` (92%) | `52` | **`4`** | Sprites 34, boot ROM 8, scan doubler 2, ULA cache 1, Layer 2 1, UART 1, ULAplus 1 |
| **ASMI Blocks** | `1` (100%) | `1` | `0` | Dedicated `cyclone_asmiblock` (strictly gated to `boot_overlay == 1`) |
| **PLLs** | `1` (50%) | `2` | **`1`** | `memory_pll` (`85.909 MHz` fabric, `42.955 MHz` CPU, `85.909 MHz` SDRAM) |
| **External SDRAM** | `~3.65 MiB` | `4 MiB` verified (`32 MiB` IC) | **`~352 KiB`** | `0x2E0000–0x3A7FFF` = 800 KiB extended Next MMU RAM (`0x3A8000–0x3FFFFF` free) |
| **TimeQuest WNS** | **`+0.361 ns`** | `0.000 ns` TNS | `0` unconstrained | `clk[1]` **`+1.189 ns`**, `extclk[0]` `+4.357 ns`, hold `+0.822 ns` |

---

## 2. Core Design Principle: Software-First on SD to Save LEs

To maximize room on the EP1C12 for high-value Phase 5 **Next-Lite** features, follow three rules across all phases:

1. **Push control, UI, and file parsing into on-SD Z80 apps (`/APPS/*.BIN`)**: Keep FPGA gates strictly for cycle-accurate timing, audio/video datapaths, and minimal hardware bridges. Everything else (snapshot parsing, EPCS4 flashing UI, save-state management, Wi-Fi setup) runs on the Z80 from SD card at **0 LEs**.
2. **Share peripherals.** SD boot, block writes and DivMMC already share the raw SPI byte shifter introduced in Phase 3.
3. **Don't push timing-critical I/O into fragile software:** Keep the ESP8266 UART + 512 B RX FIFO in hardware (software bit-bang drops bytes at 115,200 baud) and keep `T80_Reg` in LEs (M4Ks are scarcer than LEs on EP1C12).

---

## 3. Phased Development Plan

Completed phases retain their original estimates and design proposals. The milestone table and measured fit above describe the shipped hardware.

### Phase 1 — Hardware Validation, Stabilization & Classic Tape Audio *(Complete)*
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

### Phase 2 — Modular `/APPS/*.BIN`, Instant `.SNA`/`.Z80` Loading & Turbo Z80 *(Complete)*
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

### Phase 3 & 3.5 — Shared Raw SPI, Fast EPCS4 Flasher (`.POF`/`.PLD`/`.RPD`), Save States & Custom Joy Remap *(Complete & Hardware-Confirmed in `98f91d7`)*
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
  - **Step 3.3b (SD `.SNA` persistence):** Persist/load save slots via `CMD24` into pre-allocated `.SNA` files on SD (`SAVE01.SNA`–`SAVE04.SNA`), avoiding complex FAT cluster-allocation code on the Z80.
- **Exit criteria:** Bit-banged `cyclone_asmiblock` verified on disposable EPCS4 sector test + full round-trip `.pof` flash & OCM switchback; SDRAM and SD save/load states verified across 48K and 128K games; Quartus timing closed.

---

### Phase 4 — Onboard ESP8266 Wi-Fi for ZX Spectrum BBSs + Phase 3.5 Polish Pass *(Complete & Timing-Closed in `fa7da38`)*
**Goal:** Enable the TRHMSX's onboard `J2` ESP-01 header (`PIN_236` / `PIN_237`) so users can connect to ZX Spectrum BBSs, Telnet, and Videotex services (working standalone without requiring DivMMC/esxDOS), while folding in the logged Phase 3.5 UI/version/flash-staging polish items.
**Estimated FPGA delta:** `+230–265 LEs`, `+1 M4K` (leaving **~4,960+ LEs** and **14 M4Ks** free!).

- **4.1 Hardware UART + 512-byte RX FIFO (`~220–250 LEs`, `1 M4K`):**
  - Wire `esp_txd` (`PIN_237`, ESP→FPGA) and `esp_rxd` (`PIN_236`, FPGA→ESP) to a clean configurable-baud UART (default 115,200 baud) with a 1-M4K 512 B RX FIFO (essential because `J2` has 2-wire TX/RX without hardware RTS/CTS).
  - Expose on standard **Spectrum Next (`133Bh` / `143Bh` / `153Bh`)** and/or **ZX-Uno UART** I/O ports so standalone `.TAP`/`.SNA` BBS terminals (`NXTel`, `SpecTerm`, `BobsTerm`, etc.) work out of the box without requiring `DivMMC`/`esxDOS`.
- **4.2 On-SD Wi-Fi & BBS helper (`0 LEs`):**
  - Optional `/APPS/WIFICFG.BIN` (AT command / SSID setup & live terminal sanity check right from the menu) plus standalone `.SNA`/`.TAP` BBS terminal support for ESP-01 running Espressif AT or Zimodem firmware.
- **4.3 Phase 3.5 Bench Polish Bundle (`~12 LEs`, `0 M4K`):**
  - Expose the 7-char Git commit hash alongside semantic version in hardware readback registers (`F9h`+`FAh` / commit bytes).
  - Move Core/Menu version info into a dedicated **`About & credits`** screen under `Settings and tools`, thanking all upstream projects and developers including **Fabio Belavenuto** (TBBlue / ZX Spectrum Next) and **Victor Trucco**.
  - Fix 24-char `title()` and 30-char `footer()`/`line()` right-edge clipping (`Esc bac`, `Staging & Verifying Imag`, etc.) and remove `(F8)` suffix from the Home `Resume game` row.
  - Speed up `/APPS/FLASH.BIN` 512 KiB SDRAM staging + CRC-16/bit-reversal using a tight Z80 assembly inner loop.
- **Exit criteria:** Zero dropped bytes at 115,200 baud during continuous ANSI BBS scrolling; live Telnet BBS session confirmed on hardware; all 5 Phase 3.5 polish items verified; Quartus timing closed.

---

### Phase 5 — Cherry-Picked "Next-Lite" Pack *(Budget-Gated, ULAplus Prioritized First!)*
**Goal:** Add the highest-impact modern ZX Spectrum Next / enhanced-Spectrum capabilities that fit cleanly in our remaining EP1C12 budget (~4,960+ LEs and ~14 M4Ks available after Phase 4!). Add one feature at a time and verify Quartus timing after each merge.

1. **`5.1 ULAplus` (`BF3Bh`/`FF3Bh`, 64-color palette from 512 colors) — *Complete & Timing-Closed in `fa7da38`!*** (`1 M4K` palette + `512×9` scandoubler with `0` extra M4Ks; combined with Phase 4 UART + Git hash for only `+250 LEs` total!).
   - High visual payoff on our 6-bit-per-channel VGA DAC (18-bit RGB), tiny LE footprint, zero paging complexity, and no overlap with existing menu features.
2. **`5.2 TurboSound` (2nd `ay_3_8912`) + `SpecDrum`/Covox 8-bit DAC — *Complete & Timing-Closed in `c3e5cf2` (`v0.6.0`)!*** (`0` extra M4Ks; ABC/ACB stereo via NextREG `0x08` bit 5, `FFFDh` `FFh`/`FEh` chip select, `DFh`/`FBh` zero-DC-offset DAC).
3. **`5.3 Z80N` extended opcodes + `NextREG` (`243Bh`/`253Bh`) — *Complete & Timing-Closed in `c3e5cf2` (`v0.6.0`)!*** (14 single-M-cycle `ED`-prefix opcodes in `T80.vhd` using a single shared 4-stage 16-bit barrel shifter saving 153 LEs, `0` extra M4Ks; combined Phase 5.2 + 5.3 fits in **`8,181 / 12,060` LEs (68%, `3,879` LEs free)**, `39 / 52` M4Ks, **`+0.280 ns` WNS / `0.000 ns` TNS**).
4. **`5.4 DivMMC` + `esxDOS` — *Complete & Hardware-Confirmed in `cb15290` (`v0.7.0`)!*** (Only **`+83` LEs** and **`0` M4Ks** by reusing `raw_spi_master` + SDRAM `0x280000` EEPROM / `0x2A0000` 128 KiB RAM; esxDOS 0.8.9 confirmed booting & mounting FAT16 on TRHMSX).
5. **`5.5 7.16 MHz 2× Turbo, 18 Z80N Opcodes & Ctrl+F8 DivMMC NMI` — *Complete & Hardware-Confirmed in `656e1d4` (`v0.8.0`)!*** (2-state `cpu_clock_bridge`, `TEST n`, `ADD HL/DE/BC,nn`, `Ctrl+F8` into esxDOS `NMI.SYS`, and full fabric timing pipeline overhaul).
6. **`5.6 Layer 2 (256×192×8bpp)` — *Complete & Hardware-Confirmed in `d514b1c` (`v0.9.0`)!*** (Only **`+233` LEs** and **`+1` M4K** via 16-bit SDRAM scanline prefetch into a `256×16` ping-pong M4K; 96 KiB double-buffered SDRAM `0x2C0000–0x2D7FFF`, port `123Bh`, NextREG `0x12–0x17`, **`+0.478 ns` `clk[0]` WNS / `+1.632 ns` `clk[1]` WNS**).
7. **`5.7 NextREG 0x50–0x57 8 KiB MMU (1 MiB), NEXTREG ED 91/92 Opcodes & Z80-DMA (6Bh/0Bh)` — *Complete & Timing-Closed in `c2d95c1` (`v0.10.0`)!*** (`0` extra M4Ks; `128 × 8 KiB` pages = 1 MiB RAM with precomputed SDRAM bases, 20 Z80N opcodes total, full `zxnDMA` WR0–WR6 block copy/fill/DAC/NextREG streaming; **`9,495 / 12,060` LEs (79%, `2,565` free)**, **`+0.278 ns` `clk[0]` WNS / `+1.385 ns` `clk[1]` WNS**).
8. **Phase 5.8 · [NEXLOAD 1.0](../firmware/apps/nexload/README.md)** (SD app, 0 added LEs or M4Ks).
   - Launch `/APPS/NEXLOAD.BIN` from the SD apps menu to browse NEX V1.0–V1.2 files. Phase D adds loading screens, file details and verification. The owner confirmed Phase D on the scanline build.
9. **ULA scanline cache · board-tested on the feature branch**
   - The fit exceeded the two-block target by using one M4K. The owner confirmed the [extended board checklist](../where_we_are.md). Keep all current capabilities in the default build.
10. **[Independent sprites](#independent-sprites)** · [Timing closed](../results/ep1c12-timing.md#independent-sprite-fit) on `f7b4ad7`. The owner confirmed the sprite demo at both speeds and a clean menu return.
11. **[40-column tilemap](#40-column-tilemap)** · SDRAM rows on the feature branch.
12. **Optional separate `.pof` builds (if single-bitstream LE/M4K/timing limits are reached):**
    - **Spectrum `+3` (`uPD765` FDC + `.DSK`)** or specialized builds can ship as alternate `.pof`/`.pld` files—made effortless to swap on the board thanks to Phase 3.5's fast `/APPS/FLASH.BIN`!

### Independent sprites

The first implementation uses the [Next sprite port protocol](https://wiki.specnext.dev/Sprites).
Select a slot with `$303B`, stream patterns via `$xx5B` and four- or five-byte
descriptors via `$xx57`. CPU and DMA use the same ports. The 16 KiB store
holds 64 byte-indexed or 128 packed 4-bit patterns. All 128 slots can
overlap a row at 1×. The engine draws the next line in up to 2,563 fabric
cycles, including clear and pipeline drain. The two line banks share one M4K.

Use NextReg `$15` bit 0 for visibility, bit 6 for reversed order and bits
4–2 for [six layer orders](https://wiki.specnext.dev/Sprite_and_Layers_System_Register).
NextReg `$4B` selects the transparent index (default `$E3`). Coordinates
(32,32) align with the top left ULA pixel. The viewport clips to 256×192.
Mirrors, clockwise rotation, palette offsets and RGB332 are supported.
Relative groups, magnification, custom palettes, border drawing, collision
status, blending and individual NextReg attribute writes remain future work.
The ULA uses the existing black key for lower layers.

Build [sprites.asm](../tests/nextlite/sprites.asm) with `sjasmplus` in a
scratch directory. Launch `SPRITES.SNA` on the sprite fit. Look for two
yellow arrows moving in opposite directions across striped paper. The
stationary diamond should cover the upper arrow during overlap. Check both
normal and turbo speeds, then return to the menu and check for stale pixels.

### 40-column tilemap

This first [Next tilemap](https://wiki.specnext.dev/Tilemap) implementation
uses the 256×192 picture inside a 320×256 map. Tile (4,4) appears at the
top left with zero scroll. The ULA handles the border. Use these NextRegs
to configure the display.

| Register | Behaviour |
| --- | --- |
| `$6B` | Bit 7 enables the tilemap, bit 5 selects one byte per cell, bit 4 selects the second palette, bit 3 selects text, bit 1 extends IDs to nine bits and bit 0 forces tiles above the ULA. Bit 6 hides the unsupported 80-column mode. |
| `$6C` | Attribute for compact one-byte cells. Otherwise each cell holds the ID followed by the attribute. |
| `$6E`, `$6F` | Map and patterns. Bit 7 selects bank 7 (8 KiB wrap) or bank 5 (16 KiB wrap). Bits 5–0 select a 256-byte page. Defaults are $6C00 and $4C00. |
| `$2F`, `$30`, `$31` | X high and low bytes (0–319) and Y (0–255). Positive offsets move the sampled origin right and down. |
| `$4C` | Key the four-bit pen before applying the palette offset. The default is 15. Text keys on the eight-bit colour in `$14`. |
| `$43`, `$40`, `$41`, `$44` | Select tile palette `$30` or `$70`, set index and stream RGB332. Two-byte writes consume both bytes and retain the DAC's upper eight bits. Bit 7 of `$43` inhibits auto-increment. |

A 4 bpp tile uses 32 bytes, high nibble first. Attribute bits 7–4 select
the palette group and bits 3 and 2 mirror X and Y. Bit 0 selects ULA
priority or tile ID bit 8 in extended mode. Text uses eight bytes per glyph,
MSB first, and attribute bits 7–1 select a colour pair. The existing ULA
black key and six layer orders apply to the combined plane. The current
subset omits rotation, border extension, custom clip windows, blending and
palette data readback.

Assemble [tilemap.asm](../tests/nextlite/tilemap.asm) in a scratch directory
with `sjasmplus`. Launch `TILEMAP.SNA` from the snapshot browser. Check
coloured tiles moving left over fixed blue and cyan stripes, a stationary
white cross above them and seamless wrap every 320 frames. Test both CPU
speeds, warm return and the sprite and Layer 2 snapshots.

---

## 4. Scope and prior tradeoffs

| Item | Decision & Technical Reason |
| --- | --- |
| **Cartridge slot (`J13`/`J16`) external keyboard / bus expansion** | **Dropped** per project owner decision; cartridge slots remain safely parked/idle. |
| **Full ZX Spectrum Next core** (128 sprites, tilemap, Copper, full NextZXOS) | **Out of scope** — exceeds EP1C12 (`12,060` LEs, `52` M4Ks) silicon capacity. |
| **Software bit-banged ESP8266 UART** | **Rejected** — 3.5 MHz Z80 drops characters at 115,200 baud during BBS scrolling; hardware UART + 1-M4K FIFO is worth the ~220 LEs. |
| **Time-multiplexed single AY for TurboSound** | **Rejected** — degrades Cyclone I timing closure for marginal LE savings vs a clean 2nd `ay_3_8912` (`461 LEs`). |
| **T80 register file in M4K** | Deferred when RAM was scarce (259 LEs then). Reassess port costs against the [sprite budget](OPTIMIZATION.md) before prototyping. |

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
