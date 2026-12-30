# ZX Spectrum for TRHMSX

A standalone ZX Spectrum FPGA port for the TRHMSX v1.51 and its Altera Cyclone I EP1C12Q240C8. It boots a FAT16/32 startup menu (`MENU.BIN`) from SD card supporting 9 Spectrum/TK90X/Pentagon machine profiles, `.TAP` cassette playback, and read-only Pentagon 128 Beta Disk (`.TRD` / TR-DOS).

## Current milestone (M2 · FAT16/32 Startup Menu, TAP & Beta Disk)

The timing-closed EP1C12 menu build (`d3995e0`) booted `MENU.BIN` and loaded `.TAP` software on physical TRHMSX hardware on 30 December 2026 (full multi-profile bench verification and polish in progress). Download the verified EPCS4 programming file, `MENU.BIN`, checksums, and notices from the [M2 release](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-m2-menu-d3995e0) (the earlier raw-SD baseline remains archived at [`tk90x-m1-board-boot`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/tk90x-m1-board-boot)).

| Evidence | Result |
| --- | --- |
| Automated simulation | Subsystem lint/Yosys/unit/integration, raw-SD boot, full-top Beta Disk, 25-case stage-1 FAT16/32 boot, and 5 end-to-end stage-1 → stage-2 menu Z80 suites all pass. |
| Quartus II 11.0 SP1 Web Edition | EP1C12Q240C8 fit uses **7,215 / 12,060 LEs (60%)**, **38 / 52 M4Ks (73%)**, **1 / 2 PLLs**. At 85.909 MHz: fabric setup **+0.186 ns WNS / 0.000 ns TNS**, hold **+0.861 ns**, **0** unconstrained clocks. |
| Physical TRHMSX | Initial menu boot and `.TAP` loading confirmed (30 Dec 2026). Full profile/audio/joystick/TR-DOS checklist and Phase 1 polish in progress. |

The [timing and board log](results/ep1c12-timing.md) records the complete build history, SHA-256 hashes, and bench observations.

## Program and boot

1. Keep a complete OCM recovery image, including EPBIOS. Flash `ep1c12-menu-d3995e0.pof` into the EPCS4 through the TRHMSX **J8 Active Serial** header using Quartus Programmer.
2. Copy [`firmware/menu/MENU.BIN`](firmware/menu/MENU.BIN) to the root of a FAT16 or FAT32 SD card. Place your Spectrum ROMs in `/ROMS/` (see [`firmware/menu/MENU.md`](firmware/menu/MENU.md)) and `.TAP` / `.TRD` files anywhere on the card.
3. Power on the board with VGA, PS/2 keyboard / joysticks, and J11 audio connected. Use `F9` (play/pause TAP), `F10` (rewind TAP), `F11` (soft guest reset), and `F12` (return to startup menu). See [`firmware/menu/BOOT.md`](firmware/menu/BOOT.md) for stage-1 diagnostic lamp codes (`A1–A5`).

## Rebuild and verify

Place the pinned T80 checkout at `vendor/ZX_Spectrum-128K_MIST/T80` as described in the [vendor inventory](docs/VENDOR_INVENTORY.md). In **Quartus II 11.0 SP1 Web Edition**, open `boards/trhmsx_v151/trhmsx_spectrum.qpf` or run:

```bat
cd boards\trhmsx_v151
quartus_sh --flow compile trhmsx_spectrum
```

The Assembler produces `trhmsx_spectrum.pof` embedding the stage-1 FAT16/32 loader from `firmware/menu/boot.hex`. To rebuild `MENU.BIN` (requires SDCC 4.6.0), run `python3 firmware/menu/build_menu.py`. On Linux, `bash rtl/top/tb/run_checks.sh`, `bash tests/beta/run.sh`, `python3 tests/menu/boot/run.py`, and `python3 tests/menu/app/run.py` run the full RTL and Z80 firmware verification suites.

## Roadmap & documentation

- **[Project Roadmap & Wishlist](docs/ROADMAP.md)** — phased plan covering classic tape-loading audio toggle, `.SNA`/`.Z80` instant load, Turbo Z80, in-system EPCS4 core updater/recovery (no PC/USB Blaster), save/load states, onboard ESP8266 Wi-Fi BBS support, and cherry-picked Next-Lite features.
- [Current handoff status](where_we_are.md)
- [Original engineering handoff & platform limits](docs/TRHMSX-Spectrum-Port.md)
- [Subsystem interfaces](docs/contracts/interfaces.md)
- [Stage-1 FAT boot guide](firmware/menu/BOOT.md) & [Stage-2 menu guide](firmware/menu/MENU.md)
