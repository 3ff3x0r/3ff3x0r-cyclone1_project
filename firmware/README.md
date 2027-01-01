# TRHMSX firmware

For current boards, use [FAT boot](menu/BOOT.md), [MENU.BIN and SD apps](menu/MENU.md) and [NEXLOAD](apps/nexload/README.md). The v0.10.0 FPGA image embeds `menu/boot.hex`.

## Historical Milestone 1 raw TK90X boot ROM

Milestone 1 stages one 16 KiB TK90X ROM from SD, clears physical RAM bank 5,
and requests the fixed 48K, 60 Hz profile. The Milestone 1 Quartus project embeds
`boot_raw_tk90x.hex` through `BOOT_ROM_FILE`. The hex file contains the bootloader,
and the SD card supplies the guest ROM.

## Build and simulate

From the repository root, run the Python 3 assembler. It uses the standard
library, checks the size limit, and emits 4,096 hex bytes for `$readmemh`, one
byte per line with `76` (HALT) padding.

```sh
python3 firmware/build_boot_raw_tk90x.py
bash firmware/tb/run_checks.sh
```

Simulation uses GHDL, Verilator and Icarus Verilog. It looks for the pinned T80
source under `vendor/ZX_Spectrum-128K_MIST/T80` in the current or primary Git
checkout. Set `T80_DIR` to use another copy of the pinned source.
[Vendor inventory](../docs/VENDOR_INVENTORY.md)

## Prepare a raw Milestone 1 test card

Use a disposable SD card and a user-supplied, exactly 16,384-byte TK90X ROM
file. Put the file's bytes in order at raw LBA 1 through 32, with 512 bytes per
sector. Leave LBA 0 untouched. Writing these sectors can overwrite partition
metadata or existing data. Unmount the card's volumes and verify the device
path before writing to the whole card device.

```sh
rom=/path/to/tk90x.rom
card=/dev/sdX
test "$(wc -c < "$rom")" -eq 16384 &&
    sudo dd if="$rom" of="$card" bs=512 seek=1 count=32 conv=notrunc,fsync
```

## Diagnostic lamps

The loader clears `DDh` at startup. On failure, it writes an error code to
`DDh` and halts. The board's boot raster displays the code as eight lamps,
most significant bit first.

| Lamp code | Meaning |
| --- | --- |
| `42h` | SD token or transfer timeout. |
| `52h` | SD I/O failure, including a sector CRC error. |
| Other SD status | Raw `D4h` byte. Bits 7–4 carry the SD error, bit 2 is data available, bit 1 is done, and bit 0 is busy. `06h` is the expected successful status. |
| `01h`–`07h` after commit | `DBh` boot error. In order, storage unavailable, ROM invalid, profile unsupported, memory or clocks unavailable, promotion failed, media invalid, and aborted. |
