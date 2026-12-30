# SD boot for the TRHMSX Spectrum menu

Copy the matching `MENU.BIN` to the root of a FAT16 or FAT32 card. Power up
with the menu FPGA build. The startup screen says **READING MENU.BIN**.
If a message appears, correct the card and press **Enter** or **Fire A on
joystick 1**. Each retry requests SD reinitialization before reading sector 0.

| Lamp code | Message | What to check |
| --- | --- | --- |
| A1 | CHECK FAT SD CARD | Insert a readable card with a supported filesystem. |
| A2 | MENU.BIN MISSING | Copy the file to the root of the first supported primary partition. |
| A3 | FILE READ ERROR | Check for unreadable sectors or an invalid cluster chain. |
| A4 | BAD MENU.BIN SIZE | Copy a complete menu file, 3 to 36,864 bytes including the checksum. |
| A5 | MENU.BIN CRC ERROR | Replace the damaged menu file with the original binary. |

## How it works

The FPGA embeds `boot.hex` in its 4 KiB startup ROM. The Z80 waits for
clock and memory readiness, then uses the SD bridge to read one 512-byte
sector at a time. The startup loader and menu share the same read-only
[filesystem code](fat.c). It supports a bare volume or the first
FAT16/32 primary MBR partition of type 04h, 06h, 0Bh, 0Ch or 0Eh.
Use 512-byte logical sectors. FAT12, exFAT, GPT and extended partitions
are unsupported. Long filenames appear through their 8.3 short aliases.
Directory traversal skips volume labels, deleted entries, dot entries
and long-name records. Directory scans stop after 65,536 slots.
The implementation follows the [Microsoft FAT specification](https://www.scs.stanford.edu/~zyedidia/docs/_other/fat.pdf#page=14).

Each file read follows its cluster chain, including fragmented files.
The reader rejects out-of-volume links, early termination, and chains
that continue after the cluster containing the final byte. A read of
the last sector still returns 512 bytes. Consumers copy only the valid
bytes specified by the directory entry.

The loader places the file at Z80 addresses `6000h–EFFFh`. Its last two
bytes contain the little-endian CRC-16/CCITT-FALSE of the preceding
bytes, equivalent to Python's `binascii.crc_hqx(payload, 0xffff)`.
After checking the copy in RAM, the loader jumps to `6000h` with
interrupts disabled. The menu can reuse startup scratch RAM at
`F000h–FFFFh`, including the two CRC lookup pages at `F400h–F5FFh`.
A file replacement changes the code executed at startup, so use a
trusted menu binary.

## Rebuilding the embedded ROM

Run `python3 firmware/menu/build_boot.py` from the project root with
SDCC 4.6.0, sdasz80 and makebin on PATH. The script checks the size,
pads to 4,096 bytes and writes `firmware/menu/boot.hex`. Changing this
file requires a new Quartus build. Changes to the second stage alone
can be installed by rebuilding and replacing `MENU.BIN` on the card
(see [MENU.md](MENU.md)).
