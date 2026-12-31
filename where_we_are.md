# Where we are: timing-closed menu, SD FAT16/32, TAP & Beta Disk build

As of 2026-12-30

## Quick status — PHASE 3.5 `v0.4.0` TIMING-CLOSED (`98f91d7`, `feature/phase3-spi-flash-savestate` / `feature/phase3c-savestates`)

1. **Timing-closed Phase 3.5 `v0.4.0` EP1C12 `.pof` & `.pld` (`98f91d7`, Quartus II 11.0 SP1):**
   - **Files:** `../xp-quartus-reports/ep1c12-menu-98f91d7.pof` (524,489 bytes) & `ep1c12-menu-98f91d7.pld` (524,288 bytes, OCM `PLDFLASH.COM`-compatible) — also staged in XP Shared Documents and `../sd-phase3-pack/` (`CORES/SPEC040.POF`, `CORES/SPEC040.PLD`)
   - **SHA-256:** `.pof` `6a1093cb8c6e715866d64931dbf1e8382359291e71cf810d048595cc68cdf6f2` | `.pld` `8ad8f644f23428afc487d38606efb42e58b4f346a9b5f18637b4ba959af3e31b`
   - **Resources:** **6,834 / 12,060 LEs (57%, 5,226 free LEs)**, **37 / 52 M4Ks (71%, 15 free M4Ks)**, **1 / 1 ASMI Block (`cyclone_asmiblock`)**, 151,552 / 239,616 RAM bits (63%), 1 / 2 PLLs (50%)
   - **TimeQuest:** 0 unconstrained clocks, fabric setup **+0.141 ns WNS / 0.000 ns TNS** (`clk[1]` +2.636 ns, `extclk[0]` +4.357 ns), hold **+0.837 ns**, recovery **+2.853 ns**, removal **+6.846 ns**, minimum pulse width **+4.002 ns**.
   - **New in `v0.4.0` (Phase 3.5):** Hardware 8-bit Mode-0 EPCS4 SPI shifter (`F8h`, 5.37 MHz `DCLK` + `OTIR`/`INI`, ~9–11 s full flash) + `.PLD` support in `/APPS/FLASH.BIN`; full-speed 5.37 MHz Turbo menu/apps; auto-normal 3.5 MHz during `.TAP` playback + live `F11` Normal↔Turbo toggle; Core/Menu version registers (`F9h`/`FAh`); fast 256-entry CRC-16 table + skip slow 128 KiB RAM CRC on load; direct `F8` game resume right from `MENU.BIN` (< 30 ms, zero SD reads); Calculator removed; full 6-input custom Joy 1 remapper (`FBh`/`FCh` + 4 presets, any of 40 Spectrum keys).
2. **Matching SD binaries (`v0.4.0`, built & verified on `98f91d7`):**
   - `firmware/menu/MENU.BIN` (`30,864` B, CRC-16 `0x29e9`, SHA-256 `0c1f843794d99c5008ae6a8dad57fa158cfd2a1d8910406e0ce82924181bbf6b`)
   - `firmware/apps/flash/FLASH.BIN` (`13,838` B, CRC-16 `0x3ee0`, SHA-256 `5295af233b448054a40cea9ea9c0d068fa473f774eb60371ada3bc30833f3a2d`)
   - `firmware/apps/savemgr/SAVEMGR.BIN` (`17,250` B, CRC-16 `0x7f63`, SHA-256 `d6f3af9e810b49bcfdfe672c3c0c20f7f4639f0af7ad3e7cf629681d803f9b8d`)
3. **All automated verification suites passing on `98f91d7`:**
   - `rtl/io/tb`, `rtl/media/tb`, `rtl/storage/tb/run_phase3_checks.sh` (incl. fast `F8h` SPI), `rtl/core/tb`, `rtl/top/tb` (Verilator lint, Yosys 0 loops/0 latches, `spectrum_top_tb`, `phase1_2_tb` incl. live `F11` turbo + TAP auto-normal, `phase3_epcs_tb`, `phase3_nmi_tb`, `sd_boot_tk90x_tb`), `tests/menu/boot/run.py` (FAT16/32 + `CMD24`), `tests/menu/app/run.py` (12/12 incl. direct `F8` resume + custom Joy 1 remap), and `firmware/apps/flash/test_flash.py` (5/5 incl. `.PLD`).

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
