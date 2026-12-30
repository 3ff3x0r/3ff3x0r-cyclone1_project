# Stage-1 FAT boot test

Exercises `firmware/menu/boot.hex` against disposable FAT16 and FAT32 card
images (both bare volumes and MBR-partitioned at LBA 128) using a C99 Z80 CPU
harness (`runner.c`).

## Coverage

For each FAT16/32 and bare/MBR layout, `run.py` checks:
- Missing `MENU.BIN` (`A2`)
- Fragmented valid `MENU.BIN` crossing FAT sector boundaries (loads to `0x6000`
  and verifies byte-for-byte payload match + trailing CRC-16/CCITT-FALSE)
- SD read failure followed by Enter-key retry and remount (`F0h = 02h`)
- Cyclic cluster chain rejection (`A3`)
- Oversized `MENU.BIN` (`> 0x9000` bytes) rejection (`A4`)
- Bad trailing CRC rejection (`A5`)
- Unformatted/invalid volume rejection (`A1`)

The runner stops strictly at `PC == 0x6000` so random test payload bytes never
execute as stage-2 code.

## Prerequisites

- `mkfs.fat` (`dosfstools`)
- A C99 compiler (`cc`)
- A local checkout of [`superzazu/z80`](https://github.com/superzazu/z80)

## Running

```bash
git clone --depth=1 https://github.com/superzazu/z80.git /tmp/trh-tools/z80
Z80_DIR=/tmp/trh-tools/z80 python3 tests/menu/boot/run.py
```
