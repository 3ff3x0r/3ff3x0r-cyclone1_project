# DivMMC and esxDOS overlap review

**Keep the full core as the default.** On this branch the first optional fit to try, if space gets tight, is a build without native Beta Disk. Measure a tape-free build separately. The native controller and pulse player together account for 759 LEs in the [board-tested fit](../results/ep1c12-timing.md#scanline-fit), down from 761 in v0.10.0. Both use zero M4Ks. Any saving depends on how Quartus repacks the rest of the core.

A guest that opens the same file can still depend on a particular ROM, timing, port, or input waveform. The [MMU](../rtl/core/spectrum_mmu.v) suppresses native Beta mapping and I/O when DivMMC is enabled. Both implementations still occupy the FPGA. A runtime toggle changes which device answers. Reclaiming LEs requires a separate synthesis configuration.

## Compatibility and cost

The esxDOS column lists workflows to compare against the installed kernel, commands and NMI.SYS browser. The earlier FAT16 boot test covers only startup. Test each workload on the board before claiming equivalence.

| Capability | Overlap to test | What the native path provides | 2df1998 fitted cost and decision |
| --- | --- | --- | --- |
| TRD and Beta Disk | Virtual TR-DOS mounts, including TRD and SCL where supported | Original Pentagon TR-DOS, direct WD1793 access, controller timing, read-only disk policy | 373 LEs. First optional experiment. Test real disk loaders, polling, seeks, both sides and write protection. |
| TAP | File-based TAP load and save | EAR pulse sampling, F9 pause, F10 rewind, audio monitor, automatic turbo slowdown, playback with DivMMC off | 386 LEs. Second experiment. Check multi-block tapes and direct pulse readers. |
| SNA and Z80 | Browser snapshot support varies by NMI.SYS | Cold launch, automatic machine selection, tested format variants and shared NEXLOAD restore logic | Removing menu parsers saves zero LEs. Keep restore hardware. |
| F8 and SAVEMGR | Ctrl+F8 opens the DivMMC browser | Eight SDRAM slots, direct resume, SD export and operation without DivMMC | Removing the app saves zero LEs. Freeze logic spans the core. Test both hotkeys independently. |
| FAT browser, ROMs and profiles | Guest file browsing after esxDOS boots | Stages guest ROMs and ESXMMC.ROM itself, selects nine profiles, works without esxDOS | Loader registers 361 and orchestrator 223 LEs, shared. Keep the boot path. |
| Physical SD | Boot and DivMMC talk to one card | Shared raw SPI engine with explicit ownership | 60 LEs already shared. Preserve ownership transitions. |
| NEXLOAD | Directory navigation | Next RAM placement, launch state, loading images and warm bookmarks | SD software costs zero extra LEs. Retain the verified launch path. |
| FLASH | Reading a file from SD | In-system EPCS4 updates and recovery | 60 LEs in the ASMI bridge. Keep the boot-only gate. |
| Wi-Fi tools | Guest terminal programs | ESP8266 setup and hardware serial access during guest use | UART uses 210 LEs and one M4K. Keep RX buffering. |

## Comparison plan

| Configuration | Arithmetic estimate of free LEs | Free M4Ks |
| --- | ---: | ---: |
| Full build, measured | 2,745 | 38 |
| Beta Disk omitted | 3,118 | 38 |
| Tape omitted | 3,131 | 38 |
| Both omitted | 3,504 | 38 |

For each optional build, use a separate revision and archive. Check the fitter to confirm the intended hardware disappears. Keep the same clocks and seed. Record kernel and browser versions, profile, file, expected behavior, result and any fallback to native hardware. Test cold boot and return to the menu with DivMMC both enabled and disabled. Include loaders with direct hardware access. Confirm SD ownership and parked pins in every build. Compare the whole fit and timing against the full build before proposing a trade.

The [optimization report](OPTIMIZATION.md) lists experiments that keep these capabilities. The [roadmap](ROADMAP.md) keeps separate images as a fallback if the full design runs short.
