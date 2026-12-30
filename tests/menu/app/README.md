# Stage-2 menu end-to-end Z80 test

Runs `firmware/menu/boot.hex` followed by `firmware/menu/MENU.BIN` on a Z80 CPU
harness modeling the boot bus, 4 MiB SDRAM (`D6h–D9h`), `boot_loader_regs`
(`DAh–F0h`), SD SPI bridge (`D0h–D5h`), and `boot_orchestrator` profile checks.

## Coverage

1. Cold boot → stage-1 loads `MENU.BIN` → auto-discovers `/ROMS/TK90X.ROM` →
   navigates `/TAPES/` subfolder → attaches non-sector-aligned `GAME.TAP` →
   stages ROM + TAP, clears active guest RAM, and commits TK90X 48K 60 Hz.
2. F12 recovery return (`DAh[7]=1`) → restores machine/ROM/TAP from SDRAM
   `0x050000` → updates input map, joystick B mappings, and AY PSG in
   `Settings and tools`, exercises Input monitor, VGA test, Speaker check, and
   Core recovery guide, and commits with updated descriptor.
3. Rejects oversized `.TAP` (`> 512 KiB`) and wrong-sized `.TRD` (`!= 640 KiB`)
   without modifying SDRAM media memory.
4. Pentagon 128 + TR-DOS shortcut → stages 32 KiB Pentagon ROM + 16 KiB TR-DOS
   ROM + 655,360-byte `.TRD` to `0x060000–0x0FFFFF`, clears 128 KiB guest RAM,
   and commits with `profile=8`, `disk_kind=2`, `tap_length=0`.
5. Calculator arithmetic/base cycling, SD card remount retry (`F0h=02h`), and
   Spectrum +2A 64 KiB 4-slot ROM staging & commit.

## Running

```bash
Z80_DIR=/tmp/trh-tools/z80 python3 tests/menu/app/run.py
```
