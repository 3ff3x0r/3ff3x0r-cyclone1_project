# Raw TK90X boot ROM

Milestone 1 stages one 16 KiB TK90X ROM from SD, clears physical RAM bank 5,
and requests the fixed 48K, 60 Hz profile. The FPGA boot bus integration must
load `boot_raw_tk90x.hex` through `BOOT_ROM_FILE` and route the loader registers
and FEh border writes. The generated image contains only the bootloader.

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

## Prepare an SD card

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

The boot border starts blue (`01h`) with the lamps cleared (`DDh = 00h`). On
failure, the loader sets the border red (`02h`), writes the code to `DDh`,
and halts. Each lamp represents one bit of the byte.

| Lamp code | Meaning |
| --- | --- |
| `42h` | SD token or transfer timeout. |
| `52h` | SD I/O failure, including a sector CRC error. |
| Other SD status | Raw `D4h` byte. Bits 7–4 carry the SD error, bit 2 is data available, bit 1 is done, and bit 0 is busy. `06h` is the expected successful status. |
| `01h`–`07h` after commit | `DBh` boot error. In order, storage unavailable, ROM invalid, profile unsupported, memory or clocks unavailable, promotion failed, media invalid, and aborted. |
