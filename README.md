# ZX Spectrum for TRHMSX

A standalone ZX Spectrum FPGA port for the TRHMSX v1.51 and its Altera Cyclone I EP1C12. The first hardware milestone boots a 16 KiB TK90X ROM from raw SD sectors as a 48K machine with a 60 Hz video profile.

## Current milestone

The board owner confirmed a successful TK90X ROM boot on 28 December 2026. The exact fitted source is tagged `tk90x-m1-board-boot` (`c8d6e25`). Download the verified EPCS4 programming file, its checksum, and the redistribution notices from the [milestone release](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/tk90x-m1-board-boot).

| Evidence | Result |
| --- | --- |
| Simulation | Raw-SD boot, tape playback, and SDRAM tests pass. CPU traces match across six timing profiles and both clock alignments. |
| Quartus II 11.0 SP1 Web Edition | EP1C12Q240C8 fit uses 6,204 of 12,060 logic elements and 38 of 52 M4Ks. At 85.909 MHz, worst setup slack is +0.266 ns and worst hold slack is +0.860 ns. |
| Physical TRHMSX | TK90X ROM boot confirmed. Measured VGA timing, keyboard, joystick, and audio checks are pending. |

The [timing and board log](results/ep1c12-timing.md) records the build history, programming image hash, and remaining checks.

## Program and boot

1. Keep a complete OCM recovery image, including EPBIOS. Load the milestone `.pof` into the EPCS4 through the TRHMSX **J8 Active Serial** header using Quartus Programmer.
2. Write your 16,384-byte TK90X ROM to raw SD sectors **1–32**. The [SD preparation guide](firmware/README.md#prepare-an-sd-card) gives the layout and write command.
3. Power-cycle the board with the SD card inserted and VGA connected. The expected result is the TK90X startup screen and BASIC prompt. The [diagnostic lamp codes](firmware/README.md#diagnostic-lamps) help identify loader failures.

## Rebuild and verify

Check out `tk90x-m1-board-boot` to reproduce the published image. Place the pinned T80 checkout at `vendor/ZX_Spectrum-128K_MIST/T80` as described in the [vendor inventory](docs/VENDOR_INVENTORY.md). In **Quartus II 11.0 SP1 Web Edition**, open `boards/trhmsx_v151/trhmsx_spectrum.qpf` or run the following from the repository root with `quartus_sh` on `PATH`.

```bat
cd boards\trhmsx_v151
quartus_sh --flow compile trhmsx_spectrum
```

The Assembler produces `trhmsx_spectrum.pof`. The project embeds the bootloader from `firmware/boot_raw_tk90x.hex`. On Linux, `bash rtl/top/tb/run_checks.sh` runs the mixed-language integration checks and the ROM-free SD boot simulation with GHDL, Verilator, Icarus Verilog, and Yosys.

## Continue development

Start new work from `main`. The next release milestone is FAT16/32 selection of a ROM and TAP on SD, then loading the tape through the guest ROM and returning to the selector. The raw-sector boot build is the hardware baseline for that work.

- [Engineering plan and platform limits](docs/TRHMSX-Spectrum-Port.md)
- [Subsystem interfaces](docs/contracts/interfaces.md)
- [FAT loader and SD fixtures](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/issues/7)
