# Where we are — NEXLOAD 1.0 on the v0.10.0 core

As of 2027-01-01

## Phase 5.8 — NEXLOAD 1.0

- [Loader guide and verification](firmware/apps/nexload/README.md) · [SD release](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/nexload-v1.0.0)
- The owner confirmed BANKTEST v3 (19/19), SimpleLayer2 and the JNEXT border demo on TRHMSX. Earlier page 30/31 failures came from missing the 32 KiB gap before page 28. The verifier now runs the RTL translation function independently.
- Phase D adds ULA and Layer 2 loading images, metadata, directory and file recall across warm returns, optional readback and named errors. The Linux runner passed cold and warm launches. The final UI and the NEX editions of LAYER2 and DMADEMO await board confirmation.
- The next hardware work is the 27→2 M4K `screen_mirror` target. The projected 25-block saving needs a new fit.

## Quick status — PHASE 5.7 `v0.10.0` HARDWARE-CONFIRMED ON TRHMSX (`c2d95c1`, `main`)

1. **Timing-closed Phase 5.7 `v0.10.0` EP1C12 `.pof` & `.pld` (`c2d95c1`, Quartus II 11.0 SP1):**
   - **Files:** `../xp-quartus-reports/c2d95c1/ep1c12-menu-c2d95c1.pof` (524,489 bytes, EPCS4 checksum `0x0629BF5E`) & `SPEC100.PLD` (524,288 bytes, OCM `PLDFLASH.COM`-compatible via `scripts/pof2pld.py`) — flashed & verified on EPCS4 via USB-Blaster, hardware-confirmed on TRHMSX via `DMADEMO.SNA` & `DEMO2.SNA`!
   - **SHA-256:** `.pof` `e36ac45c0d29f754a6c9e78c25380fc5781a7e5533df856dc90e5d6d5e4e76ca` | `.pld` `6c3bc2cd239b752e64a94ec90c60048dce5a4ae2ac7d54a9c1d06590698b7c78`
   - **Resources:** **9,495 / 12,060 LEs (79%, `2,565` free LEs)**, **40 / 52 M4Ks (77%, `0` extra M4Ks vs `v0.9.0`, `12` free M4Ks)**, **1 / 1 ASMI Block**, 161,280 / 239,616 RAM bits (67%), 1 / 2 PLLs (50%).
   - **TimeQuest:** 0 unconstrained clocks, fabric setup **`+0.278 ns` WNS / `0.000 ns` TNS** (`clk[1]` **`+1.385 ns`**, `extclk[0]` **`+4.357 ns`**), hold **`+0.822 ns`**, recovery **`+2.815 ns`**, removal **`+6.541 ns`**, minimum pulse width **`+4.002 ns`**.
   - **New in `v0.10.0` (Phase 5.7 — NextREG 8 KiB MMU + `NEXTREG` Opcodes + Z80-DMA):**
     - **Z80N `NEXTREG r,n` (`ED 91`) & `NEXTREG r,A` (`ED 92`)** in `rtl/core/T80.vhd` / `T80pa.vhd` / `spectrum_cpu.vhd` / `cpu_clock_bridge.v` (20 Z80N hardware opcodes total).
     - **NextREG `0x50–0x57` 8 KiB MMU (`0` extra M4Ks):** 128 × 8 KiB pages = **1 MiB Next RAM** inside our 4 MiB SDRAM window (`0..15` classic 128K, `16..27` Layer 2 double buffer, `28..127` 800 KiB extended RAM at `0x2E0000–0x3A7FFF`), with precomputed 9-bit SDRAM bases on write for zero-adder address translation and full classic 48K/128K/+2A/Pentagon/DivMMC compatibility.
     - **Z80-DMA (`6Bh`/`0Bh`, `rtl/core/z80_dma.v`, `0` extra M4Ks):** Full `zxnDMA` WR0–WR6 parser (block copy, fixed-source fill, inc/dec/fixed addressing, auto-restart, status/counter readback, and DMA → SpecDrum DAC `DFh`/`FBh` / NextREG `253Bh`), cleanly sharing `core_subsystem`'s MMU and registered SDRAM request pipeline.
2. **Matching SD binaries (`v0.10.0`, staged for `F:\`):**
   - `MENU.BIN` (`32,262` B, CRC-16 `0x71cf`, SHA-256 `6bccd5c2cc34f171f131a94a252bd037ee3c8323a1fc12076f476f2e45fde956`)
   - `CORES/SPEC100.POF` & `CORES/SPEC100.PLD`
   - `SPECTRUM/DMADEMO.SNA` (exercises `ED 91`/`ED 92` `NEXTREG`, extended 1 MiB MMU pages `30–35`, Z80-DMA block copy into Layer 2 pages `16–21`, Z80-DMA fixed-source transparent cutout, and smooth X/Y scroll)
   - `SPECTRUM/DEMO2.SNA` (user demo)
3. **All automated verification suites passing on `c2d95c1`:**
   - `rtl/core/tb/run_checks.sh` (GHDL donor-equivalence, Verilator, Yosys 0 loops/0 latches, `core_sdram_tb` `late_reads=0`, `late_writes=0`), `rtl/top/tb/run_checks.sh` (incl. new **`phase5_mmu_dma_tb`**, `phase5_layer2_tb`, `phase5_divmmc_tb`, `phase5_nextlite_tb`, `sd_boot_tk90x_tb`), and `tests/menu/app/run.py` (12/12).

## How to test on physical TRHMSX (`v0.10.0`)

1. Verify `Settings and tools` -> `About & credits` shows **`Core: v0.10.0 (c2d95c1)`** and **`Menu: v0.10.0`**.
2. Browse to **`/SPECTRUM/DMADEMO.SNA`** and launch it: builds a 48 KiB RGB332 pattern in extended 1 MiB MMU RAM (pages 30–35), blasts it to Layer 2 (pages 16–21) via Z80-DMA, cuts a 96×64 transparent window via fixed-source Z80-DMA fill, and scrolls smoothly over a classic ULA checkerboard.
3. Launch **`/SPECTRUM/DEMO2.SNA`** to test your custom demo.
4. Open **Settings and tools → SD apps → NEXLOAD.BIN**. Launch `BANKTEST.NEX` and confirm all 19 rows. Try `LAYER2.NEX`, `DMADEMO.NEX` and `SIMPLEL2.NEX` with verification enabled and disabled.
