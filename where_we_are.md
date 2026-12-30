# Where we are: timing-closed menu, SD FAT16/32, TAP & Beta Disk build

As of 2026-12-30

## Quick status — PHASE 1 + PHASE 2 TIMING-CLOSED ON `feature/phase1-2-audio-snap-turbo` (`main` stays on M2 `d3995e0`)

Checkout: **/home/leon/Projects/cyclone1_project**, branch **feature/phase1-2-audio-snap-turbo** (Phase 1+2 ready to flash; `main` remains on M2 `d3995e0` while physical board testing finishes).

1. **Timing-closed Phase 1 + Phase 2 + Volume/Auto-Pause EP1C12 `.pof` (`4416918`, Quartus II 11.0 SP1):**
   - **File:** `../xp-quartus-reports/ep1c12-menu-4416918.pof` (524,489 bytes) — also in XP Shared Documents with full reports (`ep1c12-menu-4416918.*`) and matching `MENU.BIN`
   - **SHA-256:** `d8d358fef1e97dbeaf915500e3f314ce78e9634e95cb7ceec6bf49394f3229ae`
   - **Resources:** **7,141 / 12,060 LEs (59%, −74 LEs vs M2 `d3995e0`)**, 38 / 52 M4Ks (73%), 155,648 / 239,616 RAM bits (65%), 1 / 2 PLLs (50%)
   - **TimeQuest:** 0 unconstrained clocks, fabric setup **+0.300 ns WNS / 0.000 ns TNS** (`clk[1]` +1.931 ns, `extclk[0]` +4.357 ns), hold **+0.861 ns**, recovery **+3.514 ns**, removal **+6.536 ns**, minimum pulse width **+4.002 ns**.
   - **Hardware features added since M2:** Classic tape-loading audio mix (`Tape sound: On/Off`, default `On`), OCM-style **master speaker volume** (`PgUp`/`PgDn` live across `Mute/12%/25%/50%/75%/100%` + Settings preset defaulting to `50%`), **multi-load TAP auto-pause** (`TAP pause: Manual F9 / Auto data`, skips 19-byte `0x00` headers and pauses after data/stage blocks), single-ULA reuse, `snap_overlay` instant-load hook (`0x0000..0x00FF` → SDRAM `0x04A000..0x04A0FF`, clears on `0x00FD` and `F11`), selectable **Turbo Z80** (`~5.37 MHz` uncontended) + T-state-locked **Fast TAP**.
2. **Stage-2 FAT16/32 startup menu (`firmware/menu/MENU.BIN`):**
   - **Size:** 27,847 / 36,864 bytes (code `0x6000..0xccc4`, RAM `0xe200..0xea4d`, trailing CRC16 `0xd013`)
   - **SHA-256:** `71689db755adab4b1256eb7d8b85b03ce76b12ba74ff47fd09c4c8365c6ddadf`
   - Adds instant **`.SNA`** (48K & 128K `131,103`/`147,487` B) and **`.Z80`** (v1/v2/v3, raw + `ED ED` RLE) snapshot loading with auto-profile selection & AY/paging restore, `SNAP` browser filter, `Tape sound` / `CPU speed` / `TAP speed` / `TAP pause` / `Volume` settings, and modular `/APPS/*.BIN` on-SD Z80 app launcher (0 LEs).
3. **Parallel Phase 3 foundation (`feature/phase3-spi-flash-savestate`, commit `b99c110`):**
   - Implemented and verified in simulation: `rtl/storage/raw_spi_master.v` (40 LUT4s + 32 FFs), `rtl/storage/epcs_asmi_bridge.v` (19 LUT4s + 6 FFs + `cyclone_asmiblock`, gated strictly to `boot_overlay == 1`), standalone `/APPS/FLASH.BIN` (12,731 B, verified end-to-end against real `ep1c12-menu-6506dbd.pof` in Z80+EPCS4 simulation), and `docs/phase3-status.md` save-state blueprint. Ready to wire into `spectrum_top.v` once Phase 1+2 bench testing wraps up.
4. **Automated verification (all passing on `6506dbd`):**
   - `rtl/io/tb/run_checks.sh`, `rtl/core/tb/run_checks.sh`, `rtl/media/tb/run_checks.sh`, `rtl/top/tb/run_checks.sh` (Verilator lint, Yosys 0 loops / 0 latches, unit TBs, mixed-language `spectrum_top_tb`, `phase1_2_tb`, Verilator `sd_boot_tk90x_tb`), `rtl/storage/tb/boot_loader_regs_tb.v`
   - `tests/beta/run.sh` (full-top T80 Pentagon Beta Disk)
   - `tests/menu/boot/run.py` (25 stage-1 FAT16/32 bare/MBR/fragmentation/retry/error cases)
   - `tests/menu/app/run.py` (8 end-to-end stage-1 → stage-2 scenarios covering TK90X `.TAP`, F12 restore + Phase 1/2 settings, oversized media rejection, Pentagon `.TRD`, Calculator/+2A, 48K `.SNA` stub execution, 128K v3 RLE `.Z80` + AY + `7FFDh` stub execution, and `/APPS/DEMO.BIN` trampoline launch)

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
