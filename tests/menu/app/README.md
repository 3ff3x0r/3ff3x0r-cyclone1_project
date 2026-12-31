# Stage-2 menu end-to-end Z80 test

Runs `firmware/menu/boot.hex` followed by `firmware/menu/MENU.BIN` (and modular
`/APPS/*.BIN` apps including `SAVEMGR.BIN`) on a Z80 CPU harness modeling the
boot bus, 4 MiB SDRAM (`D6h–D9h`), `boot_loader_regs` (`DAh–F0h`, `F4h–F7h`,
`F9h–FCh`), raw SD SPI (`F2h–F3h` incl. `CMD24` writes), `snap_overlay` stub
execution, and `boot_orchestrator` profile checks.

## Coverage (12 Cases)

1. Cold boot → stage-1 loads `MENU.BIN` → auto-discovers `/ROMS/TK90X.ROM` →
   navigates `/TAPES/` subfolder → attaches non-sector-aligned `GAME.TAP` →
   stages ROM + TAP + NMI stub, clears active guest RAM, and commits TK90X 48K 60 Hz.
2. `Ctrl+F12` recovery return (`DAh[7]=1`) → restores state from SDRAM `0x050000`
   → toggles Kempston, AY PSG, Turbo, Volume, Input monitor, VGA test, Speaker
   check, and Core recovery guide.
3. Rejects oversized `.TAP` (`> 512 KiB`) and wrong-sized `.TRD` (`!= 640 KiB`)
   without modifying SDRAM media memory.
4. Pentagon 128 + TR-DOS shortcut → stages 32 KiB Pentagon ROM + 16 KiB TR-DOS
   ROM + 655,360-byte `.TRD` to `0x060000–0x0FFFFF`.
5. Custom Joy 1 remap preset (`Sinclair 67890` via `FBh`/`FCh`, `input_map=3`),
   SD card remount retry (`F0h=02h`), and Spectrum +2A 64 KiB 4-slot ROM staging.
6. Instant 48K `.SNA` snapshot load + full Z80 register restore stub verification.
7. Instant 128K v3 compressed `.Z80` snapshot load + AY + `7FFDh` stub verification.
8. Modular on-SD app (`/APPS/DEMO.BIN`) CRC-16 verification & trampoline launch.
9. `F8` NMI freeze → `boot.hex` Bank 5 screen backup → `/APPS/SAVEMGR.BIN`
   SDRAM slot save + SD `SAVE01.SNA` (`CMD24`) write + resume.
10. Load SDRAM Quick-Save Slot 1 after clobbering all 128 KiB guest RAM.
11. Cold-boot load of SD `SAVE01.SNA` written via `CMD24`.
12. Instant Direct `F8` Resume right from `MENU.BIN` (zero `SAVEMGR.BIN` SD load).

## Running

```bash
Z80_DIR=/tmp/trh-tools/z80 python3 tests/menu/app/run.py
```
