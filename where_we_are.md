# Where we are: timing-closed menu, SD FAT16/32, TAP & Beta Disk build

As of 2026-12-30

## Quick status — COMPLETE PHASE 3 TIMING-CLOSED (`8f5ab04`, `feature/phase3-spi-flash-savestate` / `feature/phase3c-savestates`)

1. **Timing-closed Complete Phase 3 EP1C12 `.pof` (`8f5ab04`, Quartus II 11.0 SP1):**
   - **File:** `../xp-quartus-reports/ep1c12-menu-8f5ab04.pof` (524,489 bytes) — also in XP Shared Documents with full reports (`ep1c12-menu-8f5ab04.*`) and matching `MENU.BIN`, `FLASH.BIN`, `SAVEMGR.BIN`
   - **SHA-256:** `abe5480d7c2f8c04044356fef8d84a745ff118c3b9ac755661568181527e735a`
   - **Resources:** **6,599 / 12,060 LEs (55%, −616 LEs vs M2 `d3995e0`)**, **37 / 52 M4Ks (71%, −1 M4K)**, **1 / 1 ASMI Block (`cyclone_asmiblock`)**, 151,552 / 239,616 RAM bits (63%), 1 / 2 PLLs (50%)
   - **TimeQuest:** 0 unconstrained clocks, fabric setup **+0.366 ns WNS / 0.000 ns TNS** (`clk[1]` +2.168 ns, `extclk[0]` +4.357 ns), hold **+0.860 ns**, recovery **+2.546 ns**, removal **+6.928 ns**, minimum pulse width **+4.002 ns**.
   - **Full feature set:** Shared `raw_spi_master` (`F2h`/`F3h`) with `CMD24` SD writes, `epcs_asmi_bridge` (`F1h` gated to `boot_overlay == 1`) + `/APPS/FLASH.BIN`, **`F8` NMI Save/Load States** (`nmi_overlay` + `F4h–F7h` readback + lossless Bank 5 screen backup + `/APPS/SAVEMGR.BIN` with 8 SDRAM slots & persistent SD `.SNA` saves), instant `.SNA`/`.Z80` loading (`snap_overlay`), Turbo Z80, always-on classic tape audio, `PgUp`/`PgDn` 6-level master volume, OCM-style `F12` soft reset / `Ctrl+F12` menu return, and MSX 2-button joystick menu navigation.
2. **Matching SD binaries (all built & verified on `8f5ab04`):**
   - `firmware/menu/MENU.BIN` (`28,982` B, CRC-16 `0xc388`, SHA-256 `3c78f50b60fefee1f99b0ad46c332039f4b60fa3137df5c40b0279ea04c248bd`)
   - `firmware/apps/flash/FLASH.BIN` (`13,678` B, CRC-16 `0x4238`, SHA-256 `ec06c425ef2d830639fdb2bd575d396955c69df19a8e00fadb8c88f409c5d014`)
   - `firmware/apps/savemgr/SAVEMGR.BIN` (`17,116` B, CRC-16 `0x4875`, SHA-256 `6f9621d5f151c7c0a8a21cefcf660d260a2c27de5fcb42c06c74a2714cd1c61d`)
3. **All automated verification suites passing on `8f5ab04`:**
   - `rtl/io/tb`, `rtl/media/tb`, `rtl/storage/tb/run_phase3_checks.sh`, `rtl/core/tb`, `rtl/top/tb` (Verilator lint, Yosys 0 loops/0 latches, `spectrum_top_tb`, `phase1_2_tb`, `phase3_epcs_tb`, `phase3_nmi_tb`, `sd_boot_tk90x_tb`), `tests/beta/run.sh`, `tests/menu/boot/run.py` (FAT16/32 + SDHC/SDSC/SDv1 + `CMD24`), `tests/menu/app/run.py` (11/11 incl. `F8` NMI freeze + SDRAM slot + SD `.SNA` cold-boot reload), and `firmware/apps/flash/test_flash.py` (4/4 E2E).

## How to test on physical TRHMSX

1. Flash `ep1c12-menu-d3995e0.pof` to EPCS4 via the TRHMSX **J8 Active Serial** header using Quartus Programmer (keep your OCM recovery `.pof` safe).
2. Copy `firmware/menu/MENU.BIN` to the root of a FAT16 or FAT32 SD card. Optionally place your Spectrum ROMs in `/ROMS/` (see [firmware/menu/MENU.md](firmware/menu/MENU.md)) and `.TAP` / `.TRD` files anywhere on the card.
3. Power on with VGA, PS/2 keyboard / joysticks, and J11 audio connected:
   - Verify the startup menu loads (`TRHMSX Spectrum`), test `Settings and tools` (Input monitor, VGA color bars, Speaker check), and test `Calculator`.
   - Select TK90X ROM + a `.TAP`, boot to BASIC, run `LOAD ""`, press **F9** to play / **F10** to rewind / **F12** to return to the menu.
   - Optional: test `TR-DOS` with Pentagon 128 ROMs + a 655,360-byte `.TRD` (`RANDOMIZE USR 15616`, `LIST`).
4. **Initial physical TRHMSX validation (2026-12-30):**
   - `ep1c12-menu-d3995e0.pof` + `MENU.BIN` booted on physical hardware and TAP loading works.
   - **Open kinks & next phases:** See [docs/ROADMAP.md](docs/ROADMAP.md) for the updated phased plan (Phase 1: classic tape-loading audio toggle in Settings + hardware validation kinks; Phase 2: `.SNA`/`.Z80` instant load + Turbo Z80; Phase 3: in-system EPCS4 core flasher/updater via `cyclone_asmiblock` + save/load states; Phase 4: onboard ESP8266 Wi-Fi UART for BBSs; Phase 5: cherry-picked Next-Lite pack).
   - Record additional physical test results and fixes in [results/ep1c12-timing.md](results/ep1c12-timing.md).
