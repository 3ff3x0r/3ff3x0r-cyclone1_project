# Pentagon 128 Beta Disk

`beta_disk.v` provides one read-only virtual drive A. A guest can list a
directory and read sectors through a WD1793-compatible subset of the
[Beta Disk ports](https://www.zxpress.ru/en/zxnet/code.zx/ports).
The user supplies the disk image and all three ROMs.

## Mount and entry

* Stage a complete double-sided 80-track [TRD image](https://formats.kaitai.io/tr_dos_image/)
  of exactly 655,360 bytes at byte addresses `0x060000..0x0fffff` in SDRAM.
  This reserves the top 128 KiB of the loader workspace plus the 512 KiB
  media area. Leave the entire region intact until the guest stops.
* Select Pentagon 128 (profile 8) with the normal 128, 48 BASIC and TR-DOS
  ROMs in slots 0, 1 and 2 respectively. Set `cfg_disk_kind=2` only after
  staging succeeds. A disk mount disables TAP playback.
* With 48 BASIC selected, use `RANDOMIZE USR 15616` to enter TR-DOS.
  An instruction fetch at `0x3d00..0x3dff` pages in slot 2 and enables
  the disk ports. A fetch in RAM pages it out again. At the TR-DOS prompt
  try `LIST` and check the filenames against the source image. Test a
  known program with `RUN "name"`. Writes and formatting should report
  write protection. These are suggested hardware checks.

## Register interface

| Low port | Read | Write |
| --- | --- | --- |
| `1F` | Status, acknowledges INTRQ | Command |
| `3F` | Track | Track |
| `5F` | Sector | Sector |
| `7F` | Data, consumes a pending byte | Seek target |
| `FF` | INTRQ in bit 7, DRQ in bit 6 | System control |

System bit 2 low resets the controller. Bits 1 and 0 select the drive,
with only `00` ready. Bit 4 selects the inverted side. Write `1C` for
side 0 or `0C` for side 1. Each side has 16 sectors of 256 bytes,
numbered from 1. Cylinder and side are zero-based.

```text
SDRAM byte = 0x060000 + (((cylinder * 2 + side) * 16 + sector - 1) * 256) + offset
```

The [WD179x command set](https://anklab.ru/Reference/Micro/PDF/wd179x_command.pdf)
is implemented as follows.

* Restore, seek, step, step-in and step-out maintain a head position
  separately from the track register.
* Single and multiple reads support side comparison. Invalid sector IDs
  and track mismatches report record not found. A multiple read increments
  the sector and ends with record not found at sector 17 unless stopped.
* Read Address returns cylinder, side, sector ID, size code 1 and two
  CRC-CCITT bytes. IDs cycle from 1 through 16. TRD contains just the
  payload, so the controller synthesizes the headers. Read Track reports
  record not found. Write Sector and Write Track report write protection.
* Force Interrupt `D0` cancels the transfer and `D8` requests an immediate
  interrupt. Conditional interrupts on index or drive changes are omitted.

Timing is approximate. At 3.5 MHz the index pulse lasts 4 ms per 200 ms.
The controller waits 112 CPU ticks after obtaining each byte, then holds
DRQ until the guest consumes it. It omits lost-data timeouts, mechanical
seek timing and copy protection based on track layout. It has no write
path to SDRAM or SD. A menu transition stops new fetches and drains an
accepted SDRAM read before releasing the media port.

## Regression

Run from the repository root with Icarus Verilog installed.

```sh
iverilog -g2012 -s beta_disk_tb -o /tmp/beta_disk.vvp \
  rtl/media/beta_disk.v rtl/media/tb/beta_disk_tb.v
vvp -N /tmp/beta_disk.vvp
```

The same test runs in `rtl/top/tb/run_checks.sh`. It exercises the
controller with a synthetic memory responder. Real ROM compatibility,
Quartus timing and the physical board require separate validation.
