# TRHMSX Spectrum Startup Menu (`MENU.BIN`)

Stage-2 Z80 menu loaded at `0x6000` by the 4 KiB FPGA startup ROM
([boot.hex](boot.hex)). See [BOOT.md](BOOT.md) for stage-1 FAT16/32 boot rules
and error lamp codes (`A1–A5`).

## SD card layout

Copy `MENU.BIN` to the root of a FAT16 or FAT32 SD card. Optionally place your
own Spectrum ROM files in `/ROMS/` (or the card root) so the menu can
auto-discover them for each machine profile:

| Machine profile | Auto-discovered filenames (`/ROMS/` or `/`) | Size |
| --- | --- | --- |
| TK90X 48K (60 Hz / 50 Hz) | `TK90X.ROM` or `TK90X48.ROM` | 16 KiB |
| TK90X 16K 60 Hz | `TK90X.ROM` or `TK90X16.ROM` | 16 KiB |
| Sinclair 48K / 16K PAL | `48.ROM` (`SPEC48.ROM` / `SPEC16.ROM`) | 16 KiB |
| Sinclair 128K | `128.ROM` or `SPEC128.ROM` | 32 KiB (or 2 × 16 KiB slots) |
| Spectrum +2 grey | `PLUS2.ROM` or `128.ROM` | 32 KiB (or 2 × 16 KiB slots) |
| Spectrum +2A | `PLUS2A.ROM` or `PLUS3.ROM` | 64 KiB (or 4 × 16 KiB slots) |
| Pentagon 128 | `PENTAGON.ROM` (32 KiB or 48 KiB) + `TRDOS.ROM` (16 KiB, slot 2) | 32 + 16 KiB |

You can also browse and assign any `.SNA`, `.Z80`, `.TAP`, `.ROM`, `.TRD`, or
`.BIN` file manually from any folder on the SD card (up to 8 levels deep, 8.3
short names, sorted directories-first A–Z).

## Controls

- **Navigate:** Arrow keys (`Caps+5/6/7/8`) or Joystick 1 / 2 directions.
- **Select / Confirm:** `Enter` or Joystick Fire A (`Right` in single-level menus).
- **Back / Cancel:** `Esc` (`Caps+Space`) or Joystick Fire B.
- **File browser:** `F` cycles filter (`ALL` / `SNAP` / `TAP` / `ROM` / `TRD`); `Left`/`Right` turn pages.
- **In guest machine:**
  - `F9`: TAP play / pause (start `LOAD ""` in BASIC first)
  - `F10`: TAP rewind to start
  - `F11`: Soft guest reset (preserves active ROMs and mounted media; clears one-shot snapshot boot)
  - `F12`: Return to this menu (restores your machine, ROM, media, and settings from SDRAM `0x050000`)

## Menu items

1. **Start machine:** Stages selected ROM slot(s) into `0x030000–0x03FFFF`, stages
   any attached `.TAP` (`0x080000`, 1–524,288 bytes), `.TRD` (`0x060000–0x0FFFFF`,
   exact 655,360 bytes), or instant `.SNA` (48K/128K) / `.Z80` (v1/v2/v3, raw or
   RLE-compressed) snapshot straight into guest SDRAM (`0x000000–0x01FFFF`) plus
   the 256-byte register-restore stub (`0x04A000–0x04A0FF`), persists menu state
   to `0x050000`, and commits atomically via `boot_loader_regs`.
2. **Browse SD card:** Browse FAT16/32 folders to attach a `.SNA`/`.Z80` snapshot
   (auto-selecting 48K/128K profile if needed), `.TAP`, `.TRD`, `.ROM`, or run a
   CRC-checked `.BIN` SD app.
3. **Machine and ROM:** Choose among the 9 supported machine profiles and assign
   combined (`16K`/`32K`/`48K`/`64K`) or per-slot (`16K`) ROM files.
4. **TR-DOS:** Shortcut for Pentagon 128 + read-only Beta Disk `.TRD` (640 KiB).
   In 48 BASIC, run `RANDOMIZE USR 15616` to enter TR-DOS.
5. **Calculator:** 16-bit integer arithmetic (`+`, `-`, `*`/`X`, `/`) with live
   DEC / HEX / BIN display and `H` input-base toggle.
6. **Settings and tools:** Input mapping (`Dual Sinclair`, `P1 Kemp + P2 IF2`,
   `Keyboard only`), Joy 1/2 Button B binding, AY PSG toggle, Eject media, live
   keyboard/joystick Input monitor, VGA color-bar pattern, J11 Speaker check,
   Retry SD card (`F0h = 02h` remount), EPCS4 Core recovery reference, **Tape
   sound** toggle (`On`/`Off` for classic audible loading song on J11), **CPU
   speed** (`Normal 3.5M` / `Turbo`), **TAP speed** (`Classic 1x` / `Fast turbo`),
   and **SD apps (`/APPS`)** modular `.BIN` app launcher.

## Building and testing `MENU.BIN`

Requires SDCC 4.6.0 (`sdcc`, `sdasz80`) on `PATH`:

```bash
python3 firmware/menu/build_menu.py
```

The builder compiles `fat.c`, `ui.c`, `tools.c`, `stage.c`, and `menu.c`, links
code at `0x6000` and RAM at `0xE200`, verifies zero overlap and stack headroom,
appends trailing little-endian CRC-16/CCITT-FALSE, and writes
`firmware/menu/MENU.BIN`.

Run the end-to-end stage-1 + stage-2 Z80 test suite:

```bash
Z80_DIR=/tmp/trh-tools/z80 python3 tests/menu/app/run.py
```
