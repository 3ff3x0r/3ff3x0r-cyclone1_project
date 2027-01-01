# EP1C12 optimization experiments

**Start with Z80N adder sharing, then DMA address counters.** Measure one change per fit. Preserve guest behavior, both clock rates and the full feature set. [DivMMC overlap](DIVMMC-OVERLAP.md) covers optional configurations if the full build eventually runs short.

## Measured budget

The [2df1998 fit](../results/ep1c12-timing.md#scanline-fit) uses 9,315 of 12,060 LEs and 14 of 52 M4Ks. This leaves **2,745 LEs and 38 M4Ks**. The scanline change reclaimed 26 M4Ks and the whole branch recovered 180 LEs versus the released core. The final design uses one block for both ULA banks.

Source: Quartus Fitter Resource Utilization by Entity, section 21 in the local fit report (see [handoff](../where_we_are.md)). Counts are inclusive. For example, the 3,084-LE CPU contains the register file, multiplier and instruction decoder. The two PSGs are included in the 1,090-LE audio subsystem. Quartus can repack unrelated logic on any refit. Only whole-design deltas establish savings.

| Priority and area | Fitted size | Experiment | Check before keeping |
| --- | ---: | --- | --- |
| 1. [Z80N arithmetic](../rtl/core/T80.vhd) | 100 LEs for MUL alone | Inspect the technology map for the three register-plus-A and three register-plus-immediate expressions. If separate, select operands ahead of one adder. Consider a smaller multiplier only if existing phases suffice. | Flags, EXX banks, carry and instruction timing. Multiplexer delay could outweigh the gain. |
| 2. [Z80-DMA](../rtl/core/z80_dma.v) | 448 LEs | Inspect increment/decrement carry chains and try one up/down counter per port. Measure the readback mux separately. | Both directions, fixed/fill, 16-bit wrap, restart, stalls, terminal count, port reads and Layer 2 throughput. |
| 3. [Loader registers](../rtl/storage/boot_loader_regs.v) and [orchestrator](../rtl/top/boot_orchestrator.v) | 361 + 223 LEs | Trace pending and active configuration, especially the 36-bit joystick map. Share fields only if their lifetimes cannot overlap. | Reject a bad commit without corrupting active settings. Check cold boot, NMI, warm return and all nine profiles. |
| 4. [T80 register file](../rtl/core/T80.vhd) | 311 LEs | Revisit the previous 259-LE decision if graphics still leave spare RAM. Count simultaneous reads, full register export and alternate registers before trying M4K replication. | Synchronous reads may add a cycle. Check snapshots, EXX, Z80N and donor equivalence. |
| 5. [Tape](../rtl/media/tap_player.v) | 386 LEs | Schedule block boundary arithmetic over idle header clocks. Keep pulse counts exact. | Truncated and maximum files, pause, rewind, pulse lengths and turbo fallback. |
| 6. [Scan doubler](../rtl/video/video_scandoubler.v) | 457 LEs, 2 M4Ks | Compare banked geometry and sync metadata with fixed profile values. Preserve clock crossings. | Both video standards, all profiles, reset, borders, diagnostics and palette changes. |
| 7. [Audio](../rtl/audio/ay_3_8912.v) | 428 + 425 LEs for AY | Inspect the six amplitude lookups for duplicated logic. Explore sharing lookup storage while retaining independent phase and envelopes. | Compare stereo samples, tone, noise, envelope, chip select, DAC and volume. Keep both AY engines. |

The 630-LE CPU instruction decoder and 301-LE ALU are larger review projects. Start there only with a specific duplicated function and cycle-level tests. Keep timing registers on SDRAM grants, MMU bases and I/O strobes. The worst path now goes from CPU address bit 15 through Layer 2 mapping and floating-bus selection to request data. UART TX timer paths follow at +0.567 ns.

## M4K inventory

| Allocation | Blocks | Decision |
| --- | ---: | --- |
| Boot ROM | 8 | About 4,088 bytes before trailing HALT padding. A 3,584-byte image and smaller physical ROM could save one block. A two-stage redesign must retain FAT16/32 and recovery. |
| Scan doubler | 2 | Two 512 × 9 banks support capture and display in separate domains. Keep both. |
| ULA and Layer 2 | 1 each | Preserve write forwarding, deadlines, both screen banks and quiesce drain. |
| UART RX | 1 | Keep the 512-byte FIFO. Reducing depth alone still consumes a block. |
| ULAplus | 1 | The 64 × 8 palette could share a future graphics RAM only with a compatible port schedule and read latency. |

## Graphics planning estimates

For a 256 × 192 target with 4-bit indexed pixels, these are initial estimates from the earlier discussion. The table keeps the original estimates for comparison with the independent sprite fit below.

| Proposal | LEs | M4Ks |
| --- | ---: | ---: |
| 32 sprites, 16 per line, 64 patterns of 16 × 16, transparency and flips | 600–950 | 19–20 |
| 32 × 24 map, two bytes per cell, 128 tiles of 8 × 8, X/Y scroll | 350–550 | 11 |
| Shared palette, priorities, mixer and decoding | 150–250 | 1–2 |
| Total | 1,100–1,750 | 31–33 |
| Remaining from this fit | 995–1,645 | 5–7 |

64 patterns at four bits require 8 KiB or 16 M4Ks. Eight bits doubles that to 32 blocks. Compare line-buffered SDRAM patterns if more space is needed. Test worst-case row fetches alongside ULA, Layer 2, refresh, DMA and media. Decide on the visible area and clipping before committing to registers. A 40 × 32 tilemap over 320 × 256 changes that decision. Treat this compact proposal as a board-specific design.

### Independent sprite fit

`63d8ef5` consumes 34 M4Ks for sprites. Quartus packed all descriptors into
one 128 × 34 block and both lines into one 512 × 9 block. Patterns use 32
blocks. The first fit missed setup on a pattern read feeding the line RAM.
The [timing-closed sprite fit](../results/ep1c12-timing.md#independent-sprite-fit) adds 397 LEs and 34 blocks over the scanline build.

### SDRAM tilemap

The [tilemap](ROADMAP.md#40-column-tilemap) streams 33 map entries plus
66 pattern words per 4 bpp row. The second line bank holds completed data
during prefetch. Target three M4Ks for 256 × 16 pattern words, 128 × 8
attributes and 512 × 8 palette entries. The ten-row turbo test with ULA and
Layer 2 measured a maximum of 2,996 fabric cycles, including the eighth-row
attribute refill. This leaves 2,380 clocks on a 5,376-clock line in that
simulation. Recheck refresh, media and 60 Hz timing on the board.

## Measurement procedure

Keep the same FPGA, tool version, seed, constraints and feature list. Run [all three Linux suites](../AGENTS.md) before each build. Fit each variant alone against 2df1998. Record total LEs, M4Ks, setup and hold by clock, TNS, unconstrained clocks, warning changes, simulation results and board observations. Compare to +0.557 ns fabric setup and +0.822 ns hold. Require positive margins, zero TNS, zero unconstrained clocks and zero structural loops or latches. Retain the board-tested baseline for rollback.
