# Where we are: timing-closed menu, SD FAT16/32, TAP & Beta Disk build

As of 2026-12-30

## Quick status — BOARD TESTING IN PROGRESS (MERGED TO `main`)

Checkout: **/home/leon/Projects/cyclone1_project**, branch **main** (synced with **origin/main** and **origin/feature/spectrum-menu**).

1. **Timing-closed Cyclone I EP1C12 `.pof` built on Quartus II 11.0 SP1 (`d3995e0`):**
   - **File:** `../xp-quartus-reports/ep1c12-menu-d3995e0.pof` (524,489 bytes) — also in XP Shared Documents and bundled with reports in `ep1c12-menu-d3995e0.*`
   - **SHA-256:** `98f722673edf2f021c5e26480242f23b377fc8b67d3cda727988ee6a5656b306`
   - **Resources:** 7,215 / 12,060 LEs (60%), 38 / 52 M4Ks (73%), 155,648 / 239,616 RAM bits (65%), 1 / 2 PLLs (50%)
   - **TimeQuest:** 0 unconstrained clocks, fabric setup **+0.186 ns WNS / 0.000 ns TNS** (`clk[1]` +2.882 ns, `extclk[0]` +4.357 ns), hold **+0.861 ns**, recovery **+2.535 ns**, removal **+6.611 ns**, minimum pulse width **+4.002 ns**.
2. **Stage-2 FAT16/32 startup menu (`firmware/menu/MENU.BIN`):**
   - **Size:** 19,637 / 36,864 bytes (code `0x6000..0xacb2`, RAM `0xe200..0xea41`, trailing CRC16 `0x9fa3`)
   - **SHA-256:** `8b963227c03206f4d05f783e209348104a2cd7ba17d572947bea801d51f0c1d0`
   - Implements all 6 home-screen features: `Start machine`, `Browse SD card` (folders, A–Z sort, `.TAP`/`.ROM`/`.TRD` filters), `Machine and ROM` (9 profiles, combined or per-slot ROM staging, `/ROMS/` auto-discovery), `TR-DOS` (Pentagon 128 + read-only 640 KiB `.TRD`), `Calculator` (DEC/HEX/BIN), and `Settings and tools` (input map, Joy 1/2 Button B, AY PSG, eject media, Input monitor, VGA test pattern, J11 Speaker check, SD retry, Core recovery guide), plus F12 state persistence in SDRAM `0x050000`.
3. **Automated verification (all passing on `d3995e0`):**
   - `rtl/io/tb/run_checks.sh`, `rtl/core/tb/run_checks.sh`, `rtl/media/tb/run_checks.sh`, `rtl/top/tb/run_checks.sh` (Verilator lint, Yosys 0 loops / 0 latches, unit TBs, mixed-language `spectrum_top_tb`, Verilator `sd_boot_tk90x_tb`), `firmware/tb/run_checks.sh`
   - `tests/beta/run.sh` (full-top T80 Pentagon Beta Disk)
   - `tests/menu/boot/run.py` (25 stage-1 FAT16/32 bare/MBR/fragmentation/retry/error cases)
   - `tests/menu/app/run.py` (5 end-to-end stage-1 → stage-2 menu scenarios covering TK90X `.TAP`, F12 restore + tools, oversized media rejection, Pentagon `.TRD`, Calculator, SD retry, and +2A 64 KiB ROM)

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
