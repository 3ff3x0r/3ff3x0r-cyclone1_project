# NEXLOAD 1.0 for TRHMSX

NEXLOAD runs on the SD card with the [v0.10.0 core and menu](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.10.0-c2d95c1). An existing v0.10.0 installation needs only the new app and the files you want to run.

## Install and launch

1. Copy `NEXLOAD.BIN` to `/APPS/`. Supply a combined 32 KiB `128.ROM` or `SPEC128.ROM` in `/ROMS/` or the card root. The app selects Sinclair 128K automatically.
2. Copy the demos to `/SPECTRUM/` or any FAT16/32 directory. Use 8.3 names. Keep `SIMPLEL2.TXT` with `SIMPLEL2.NEX`.
3. Open **Settings and tools → SD apps → NEXLOAD.BIN**. Up and Down move the selection. Left and Right turn pages of 14 entries. Enter opens a directory or file. Esc goes up or exits at the root.
4. Review the file version, minimum Next core, RAM class, bank count, entry bank, PC, SP and screen type. Left or Right switches **Verify SDRAM** on or off. Enter launches the file. Esc returns to the browser.
5. Use **Ctrl+F12** to return to the startup menu. Reopen NEXLOAD to return to the last inspected file. The app remembers its path and verification preference in SDRAM while powered. It resolves names again if the card changes.

Readback defaults to off. Enable it to reread the payload and compare it with staged memory before launch. E01 shows the first mismatched SDRAM address and bytes. E02–E13 identify header or compatibility problems. E14–E17 cover load, readback, ROM or commit failures.

## Test on the board

| File | Expected result |
| --- | --- |
| `BANKTEST.NEX` v3 | Press Enter at the 2 MiB prompt. Look for 19 green Ys and PASS. REG and PORT show the first and last byte through the two paging paths. TAG must match the row ID. |
| `SIMPLEL2.NEX` | Steve Monks's colour gradient with rows of “Hello World” text. |
| `LAYER2.NEX` | ULA loading image, then scrolling colour bars with a transparent window. |
| `DMADEMO.NEX` | Monochrome preview, then hardware DMA and a scrolling RGB332 pattern with a transparent cutout. |

Open the two `.SNA` editions from **Browse SD card** on the startup menu. The board owner confirmed those originals on the corresponding hardware builds. BANKTEST v3, SimpleLayer2 and the JNEXT border example ran on v0.10.0 with the earlier loader. The owner confirmed the final 1.0 UI and new NEX editions on branch build `2df1998` after Linux loader verification.

## Compatibility

- [NEX V1.0–V1.2](https://wiki.specnext.dev/NEX_file_format), 16 KiB banks 0–63 in file order 5, 2, 0, 1, 3, 4, 6, 7, then ascending. Entry bank 0–7, PC in RAM, closed file. The core supports a subset of Next hardware. The requested core version is informational.
- The two RAM classes represent 768 or 1792 KiB of guest RAM on a Next. sjasmplus uses the larger class for bank 48 onward. NEXLOAD offers a trial if all supplied banks fit in the 1 MiB MMU. Programs that later request pages above 127 can still fail. BANKTEST deliberately includes bank 63.
- ULA images occupy bank 5. Layer 2 images use 256×192 pixels and banks 9–11. During boot the ULA shows a monochrome preview. At guest entry the loader selects Layer 2 bank 9 and enables colour output. Indexed palettes are converted to RGB332, dropping the lowest blue bit. A later RAM bank replaces the corresponding image bytes.
- The loader skips trailing data and ignores loading-bar timing, delays and register preservation requests. Programs requiring an open NextZXOS handle, V1.3, other screen modes, tilemaps, hardware sprites or Copper need capabilities beyond this release. Classic F8 snapshots omit extended MMU and Layer 2 state.

## Rebuild and verify

Run from the repository root with SDCC, sjasmplus, GCC, Icarus Verilog, dosfstools, mtools and the superzazu Z80 checkout. The scripts write the demos into the working directory.

```sh
python3 firmware/apps/nexload/build_nexload.py
python3 tests/nextlite/build_banktest.py
python3 tests/nextlite/build_layer2.py
Z80_DIR=/tmp/trh-tools/z80 python3 tests/nextlite/verify_nex.py BANKTEST.NEX LAYER2.NEX DMADEMO.NEX
```

The verifier boots the real stage 1, menu and standalone app twice per file. It checks warm selection, optional readback, PC, SP, paging, Layer 2 port writes and payload bytes using the Verilog MMU function. It stops at guest entry. The [SimpleLayer2 source](../../../tests/nextlite/simplelayer2/) builds separately with Zeus. The release uses its original [upstream binary](https://github.com/stevemonks/ZXSpectrumNextMachineCodeGuides/tree/fad8cae10a0a2dacccb67ba915e6ee0c0eb75477/simple/SimpleLayer2).
