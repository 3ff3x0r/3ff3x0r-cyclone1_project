# Where we are: menu, SD FAT16/32, Beta Disk, and EP1C12 timing

As of 2026-12-30

## Scope and quick status

Checkout: **/home/leon/Projects/cyclone1_project**, branch **feature/spectrum-menu** (ahead of **main** at **952ab0a**).

- **Stage-1 FAT16/32 boot ROM (`boot.hex`)** is built and verified across 25 FAT16/32 bare/MBR/fragmentation/retry/error cases (`tests/menu/boot/run.py`).
- **Stage-2 startup menu (`firmware/menu/MENU.BIN`)** is now **implemented, built (19,637 / 36,864 bytes), and verified end-to-end** (`tests/menu/app/run.py`) across:
  - Cold boot → FAT subfolder navigation → non-sector-aligned `.TAP` staging (`0x080000`) & TK90X 60 Hz launch
  - F12 recovery return → state restore from SDRAM `0x050000` → `Settings and tools` (Kempston/IF2, Joy 1/2 B, AY PSG, Input monitor, VGA pattern, Speaker check, Core recovery guide)
  - Rejection of oversized `.TAP` (`> 512 KiB`) and bad-size `.TRD` (`!= 640 KiB`) with zero media SDRAM writes
  - Pentagon 128 + TR-DOS shortcut → 32 KiB Pentagon ROM + 16 KiB TR-DOS ROM + 655,360-byte `.TRD` staging (`0x060000–0x0FFFFF`) & launch (`disk_kind=2`, `tap_length=0`)
  - Calculator, SD card remount retry (`F0h=02h`), and Spectrum +2A 64 KiB 4-slot ROM staging
- **Quartus II 11.0 SP1 EP1C12 fit (`ep1c12-menu-40ce921`):**
  - **Resources fit cleanly:** 7,206 / 12,060 LEs (60%), 38 / 52 M4Ks (73%), 1 / 2 PLLs (50%), 0 unconstrained clocks, hold `+0.822 ns`.
  - **Setup timing failed at `-1.509 ns` WNS (`-193.730 ns` TNS)** due to three combinational paths:
    1. Combinational PS/2 `tap_play_toggle` / `tap_rewind` into `tap_player` (`-1.509 ns` / `-1.299 ns`).
    2. `select_loader` depending on `tap_mem_req` / `disk_rd_req` even when `USE_INTERNAL_LOADER_REGS=1` (`-1.509 ns` and `-1.148 ns` via `boot_publish`).
    3. `cycle_done` needlessly gated onto `ay_op` and `disk_we` in `spectrum_io.v` (`-1.083 ns`).
  - **Timing fix applied on Linux** in `rtl/io/spectrum_ps2_keyboard.v`, `rtl/top/spectrum_top.v`, and `rtl/core/spectrum_io.v`, verified across all RTL/subsystem/integration/Beta Disk simulations, packaged (including `SD/MENU.BIN`), and uploaded to XP `SharedDocs` for the next Quartus II 11.0 SP1 run.

## Key files

- [firmware/menu/MENU.md](firmware/menu/MENU.md) — Stage-2 menu user guide, SD `/ROMS/` conventions, controls, build & test commands
- [firmware/menu/BOOT.md](firmware/menu/BOOT.md) — Stage-1 boot ROM (`boot.hex`) and diagnostic lamp codes (`A1–A5`)
- [firmware/menu/build_menu.py](firmware/menu/build_menu.py) — Builds CRC-checked `firmware/menu/MENU.BIN` with SDCC
- [firmware/menu/menu.c](firmware/menu/menu.c), [stage.c](firmware/menu/stage.c), [stage.h](firmware/menu/stage.h), [ui.c](firmware/menu/ui.c), [ui.h](firmware/menu/ui.h), [tools.c](firmware/menu/tools.c) — Stage-2 menu implementation
- [tests/menu/boot/run.py](tests/menu/boot/run.py) & [tests/menu/app/run.py](tests/menu/app/run.py) — Automated stage-1 and stage-2 Z80 test suites
- [tests/beta/run.sh](tests/beta/run.sh) — Full-top T80 Pentagon Beta Disk integration test
- [results/ep1c12-timing.md](results/ep1c12-timing.md) — Recorded Quartus EP1C12 fit & timing history

## Next steps

1. Run `build-xp.cmd` on the newly uploaded timing-fix ZIP in XP `SharedDocs` and verify positive setup slack + assembled `.pof`.
2. Flash the timing-closed `.pof` to EPCS4 (J8 Active Serial), copy `SD/MENU.BIN` (plus user ROMs and `.TAP`/`.TRD` files) to a FAT16/32 SD card, and run physical board bring-up tests (menu navigation, TK90X `.TAP` `LOAD ""` + F9/F10/F12, Pentagon TR-DOS `LIST`, and tools).
3. Record board-tested results in `results/` and merge `feature/spectrum-menu` into `main` once validated.
