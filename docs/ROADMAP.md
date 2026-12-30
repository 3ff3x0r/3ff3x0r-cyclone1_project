# Project Roadmap — ZX Spectrum for TRHMSX (EP1C12)

Last updated: 2026-12-30

## Current status & FPGA budget

| Milestone | Status | Fitted revision | Notes |
| --- | --- | --- | --- |
| **M0 · Bring-up** | Done | `c8d6e25` | EP1C12 pinout, x16 SDRAM controller, VGA scandoubler, PS/2, 2× joystick, AY-3-8912. |
| **M1 · Raw-SD TK90X boot** | Done | `c8d6e25` (`tk90x-m1-board-boot`) | Physical TK90X 60 Hz ROM boot confirmed on TRHMSX (28 Dec 2026). |
| **M2 · FAT16/32 Menu, 9 Profiles, TAP & Beta Disk** | **Board testing** | `d3995e0` (`spectrum-m2-menu-d3995e0`) | Stage-1 FAT16/32 boot ROM + stage-2 `MENU.BIN`, 9 profiles, `.TAP`, read-only Pentagon `.TRD`, timing-closed at `+0.186 ns` WNS / `0.000 ns` TNS. Initial boot & TAP loading confirmed on TRHMSX (30 Dec 2026). |

**Remaining EP1C12Q240C8 headroom (as of `d3995e0`):**
- **Logic Elements:** `7,215 / 12,060` used (60%) → **`4,845` LEs free**
- **M4K RAM blocks:** `38 / 52` used (73%) → **`14` M4Ks (~7 KiB) free**
- **PLLs:** `1 / 2` used → **`1` PLL free**
- **External SDRAM:** ~1 MiB used inside our 4 MiB verified window → **~3 MiB free** (physical U5 is 32 MiB)

---

## Phased Feature Roadmap

### Phase 1 — Hardware Validation & Classic Tape Audio Toggle *(Next)*
- Complete physical TRHMSX validation across all 9 profiles (16K, 48K, 128K, +2, +2A, TK90X 50/60 Hz, Pentagon 128 + TR-DOS), both joysticks, AY PSG, VGA modes, and diagnostic ROM/TAP suites.
- Fix any hardware kinks discovered during bench testing.
- **Tape loading audio toggle ("classic tape song"):**
  - Add a setting in `Settings and tools` (persisted across `F12` in SDRAM state) to enable/disable audible tape monitoring during real-time `.TAP` playback.
  - Mix a comfortable monitor level of `tap_ear_valid && tap_ear_bit` into `audio_l`/`audio_r` in `rtl/audio/audio_subsystem.v` when enabled, so classic real-time `LOAD ""` plays the familiar tape song on J11.

### Phase 2 — Instant Direct-to-Memory Loading & Turbo Z80
- **Direct-to-memory `.SNA` (48K/128K) & `.Z80` (v1/v2/v3) snapshot loader** (`Diff 3/10`, `Feas 10/10`, ~50–150 LEs):
  - Parse snapshots in `MENU.BIN`, unpack RAM banks directly to SDRAM (`0x000000–0x01FFFF`), configure border/`7FFDh`/AY state, and restore CPU registers via a compact boot-overlay restore stub or `T80` register injection for < 0.5 s game boot.
  - Optional **fast / turbo TAP loading** (auto-turbo during `tap_playing` and/or standard ROM `0x0556` `LD-BYTES` trap, with classic real-time EAR loading always selectable).
- **Selectable Turbo Z80 mode (`3.5 / 7 / 14 / 21.48 MHz`)** (`Diff 4/10`, `Feas 9/10`, ~100–200 LEs, 0 M4Ks):
  - Reuse the existing `21.477 MHz` `clk[1]` clock (`+2.882 ns` slack), bypass ULA contention in turbo mode, and stall `ce_cpu` cleanly via `WAIT_n` on SDRAM read misses.
  - Configurable from `Settings and tools` and/or hotkey.

### Phase 3 — In-System EPCS4 Core Flasher & Save/Load States
- **In-system EPCS4 core updater / switcher / recovery (no PC or USB Blaster needed)** (`Diff 4/10`, `Feas 9.5/10`, **~15–25 LEs**, 0 M4Ks in FPGA — app lives on SD card):
  - **Software-first architecture (like OCM `PLDFLASH.COM`):** All flasher logic (UI, `.POF`/`.RPD` header parsing, safety prompts, sector erase/program, and read-back verification) lives in a **standalone Z80 app on the SD card** (e.g., `/FLASH.BIN`) loaded into RAM on demand from `Settings and tools` → **Core updater / recovery**, keeping `MENU.BIN` small and saving FPGA LEs for Phase 5 Next-Lite features.
  - **Minimal FPGA pin bridge (~15–25 LEs, 0 M4Ks):** Because Cyclone I physically disconnects the EPCS4 pins after boot unless `cyclone_asmiblock` is instantiated (just as in `vendor/ocm-pld-dev/esemsx3/src/emsx_top.vhd`), the FPGA only exposes a tiny **3-bit/1-bit bit-banged I/O register** (`DCLK`, `nCSO`, `ASDO`, `DATA0`) wired directly to the silicon `cyclone_asmiblock` primitive and **strictly gated to `boot_overlay == 1`** (inaccessible from guest Spectrum code).
  - Runs at full Z80 menu speed (and turbo speed once Phase 2 is in):
    1. Browse and select a `.POF` (Quartus EPCS4 file) or raw 512 KiB `.RPD` file on the SD card.
    2. Stage the full 512 KiB payload into SDRAM (`0x080000–0x0FFFFF`) and verify file length, checksum/header, and EPCS4 silicon ID (`0x12`) **before** erasing flash.
    3. Require explicit user confirmation, erase/program the 8 × 64 KiB EPCS4 sectors via bit-banged SPI, and read-back verify every byte against SDRAM.
    4. Enables updating the Spectrum core, testing alternate `.pof` builds, or switching back to OCM MSX directly from the SD card (retaining J8 Active Serial + USB Blaster as hard recovery fallback).
- **Save / Load Memory State** (`Diff 5/10` SDRAM / `7/10` SD, `Feas 9/10` / `8/10`, ~200–350 LEs):
  - **Step 3a (SDRAM quick-save slots):** Trigger an NMI into the boot overlay to freeze CPU registers, `7FFDh`/`1FFDh`, border, AY registers, and 128 KiB RAM into reserved SDRAM save slots (`0x100000+`, supporting 16+ instant slots while powered on).
  - **Step 3b (SD card `.SNA` persistence):** Add `CMD24` single-block write to `rtl/storage/sd_spi_reader.v` and write/load `.SNA` state into pre-allocated SD slot files (`SAVE01.SNA`–`SAVE08.SNA`) via the existing FAT cluster walker.

### Phase 4 — Onboard ESP8266 Wi-Fi for ZX Spectrum BBSs
- **ESP8266 UART on TRHMSX `J2` (`PIN_236` / `PIN_237`)** (`Diff 4/10`, `Feas 9.5/10`, ~250 LEs, 1 M4K):
  - Connect a standard UART with a **512-byte RX FIFO (1 M4K)** (compensating for the 2-wire TX/RX header without hardware RTS/CTS) to `esp_txd` (`PIN_237`) and `esp_rxd` (`PIN_236`).
  - Expose on standard **Spectrum Next (`133Bh`/`143Bh`/`153Bh`)** and/or **ZX-Uno UART** I/O ports so existing Spectrum BBS terminals and Wi-Fi managers (`espat-zx`, `NetManZX`, `NXTel`) work out of the box with a standard AT or Zimodem ESP-01 module.

### Phase 5 — Cherry-Picked "Next-Lite" Extensions *(budget-gated)*
Add high-value modern enhancements one by one while keeping EP1C12 LEs, M4Ks, and `85.909 MHz` timing closure clean:
- **ULAplus** (64-color palette from 512 colors, `BF3Bh`/`FF3Bh`) — ~200 LEs, 1 M4K.
- **TurboSound (2nd AY-3-8912) + SpecDrum / Covox 8-bit DAC** — ~650 LEs, 0 M4Ks.
- **DivMMC + esxDOS** (reusing SPI SD + 128 KiB SDRAM) — ~500 LEs, 0–1 M4K (unlocks in-guest `.SNA`/`.TAP` loading and esxDOS dot-commands including Wi-Fi utilities).
- **Z80N extended opcodes + NextREG (`243Bh`/`253Bh`)** — ~650–800 LEs, 1 M4K.
- **Optional separate `.pof` candidates (if single-bitstream M4K/timing budget tightens):** Spectrum `+3` uPD765 FDC (`.DSK`), Layer 2 256×192×8bpp bitmap mode.

---

## Explicitly Out of Scope / Dropped

- **Cartridge slot (`J13`/`J16`) external keyboard / bus expansion:** Dropped per owner decision; cartridge slots remain safely parked/idle.
- **Full ZX Spectrum Next core** (128 hardware sprites, tilemap, Copper, full NextZXOS): Exceeds EP1C12 LE and M4K limits.

---

## Reference Open-Source Repositories

| Area | Repositories |
| --- | --- |
| Snapshot load/save & Turbo TAP/CPU | [`MiSTer-devel/ZX-Spectrum_MISTer`](https://github.com/MiSTer-devel/ZX-Spectrum_MISTer), [`sorgelig/ZX_Spectrum-128K_MIST`](https://github.com/sorgelig/ZX_Spectrum-128K_MIST), [`A46006/ZX-Fusion`](https://github.com/A46006/ZX-Fusion) |
| EPCS4 `cyclone_asmiblock` flashing | [`gnogni/ocm-pld-dev`](https://github.com/gnogni/ocm-pld-dev) (`esemsx3/src/emsx_top.vhd`, `PLDFLASH`) |
| ESP8266 UART & Spectrum BBS tools | [`zxdos/zxuno`](https://github.com/zxdos/zxuno), [`jakubcabal/uart-for-fpga`](https://github.com/jakubcabal/uart-for-fpga), [`IgnacioMonge/espat-zx`](https://github.com/IgnacioMonge/espat-zx), [`IgnacioMonge/NetManZX`](https://github.com/IgnacioMonge/NetManZX) |
| DivMMC & Next-Lite extensions | [`mprato/DivMMC`](https://github.com/mprato/DivMMC), [`UnAmigaReloaded-fpga/zx`](https://github.com/UnAmigaReloaded-fpga/zx), [`MiSTer-devel/ZXNext_MISTer`](https://github.com/MiSTer-devel/ZXNext_MISTer) |
