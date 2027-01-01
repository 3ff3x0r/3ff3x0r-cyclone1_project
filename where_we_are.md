# Where we are: Phase 5.6 — Layer 2 `256×192×8bpp` (`v0.9.0`) timing-closed & flashed

As of 2026-12-31

## Quick status — PHASE 5.6 `v0.9.0` TIMING-CLOSED, FLASHED & SD-SYNCED (`05344cd`, `main` / `feature/phase5-layer2`)

1. **Timing-closed Phase 5.6 `v0.9.0` EP1C12 `.pof` & `.pld` (`05344cd`, Quartus II 11.0 SP1):**
   - **Files:** `../xp-quartus-reports/ep1c12-menu-05344cd.pof` (524,489 bytes, checksum `0x06304252`) & `ep1c12-menu-05344cd.pld` (524,288 bytes, OCM `PLDFLASH.COM`-compatible via `scripts/pof2pld.py`) — flashed & verified on EPCS4 via USB-Blaster, and synced to SD card `F:\` (`MENU.BIN`, `CORES/SPEC090.POF`, `CORES/SPEC090.PLD`, `SPECTRUM/LAYER2.SNA`).
   - **SHA-256:** `.pof` `64417e86a863f00de3d81c8c1702fb30d1a8addc76c528e87b913af60ec2d197` | `.pld` `a5297eb2c6f54b9ba20433c2360f41fe615edbb101bc29088d2b19c83be5508c`
   - **Resources:** **8,671 / 12,060 LEs (72%, only `+234` LEs vs `v0.8.0`, `3,389` free LEs)**, **40 / 52 M4Ks (77%, `+1` M4K, `12` free M4Ks)**, **1 / 1 ASMI Block**, 161,280 / 239,616 RAM bits (67%), 1 / 2 PLLs (50%).
   - **TimeQuest:** 0 unconstrained clocks, fabric setup **`+0.071 ns` WNS / `0.000 ns` TNS** (`clk[1]` **`+0.711 ns`**, `extclk[0]` **`+4.346 ns`**), hold **`+0.822 ns`**, recovery **`+2.831 ns`**, removal **`+6.553 ns`**, minimum pulse width **`+4.002 ns`**.
   - **New in `v0.9.0` (Phase 5.6 — Layer 2 `256×192×8bpp`):**
     - **1-M4K Ping-Pong Scanline Prefetcher (`rtl/video/layer2_engine.v`):** Uses a single `256×16` M4K and 16-bit SDRAM word reads (`rdata16` in `sdram_x16.v`) to prefetch 256 pixels per scanline at ~31% SDRAM bandwidth, leaving full headroom for 7.16 MHz Turbo and refresh.
     - **96 KiB Double-Buffered SDRAM (`0x2C0000–0x2D7FFF`):** Two complete 48 KiB Layer 2 buffers (Active bank NextREG `0x12` default 8, Shadow bank NextREG `0x13` default 11).
     - **Port `123Bh` & NextREG `0x12–0x17`:** Write-only / read+write / all-48K paging, visibility toggle, shadow select, global transparency (`0x14`, default `0xE3`), ULA/Layer 2 priority (`0x15`), and smooth hardware X/Y scroll (`0x16`/`0x17`).
     - **Zero-Extra-M4K Compositing:** Composites Layer 2 `RRRGGGBB` (mapped to `GGGRRRBB`) pixel-accurately over/under classic ULA & ULAplus directly into the existing 18-bit VGA scandoubler.
2. **Matching SD binaries (`v0.9.0`, synced to `F:\`):**
   - `MENU.BIN` (`32,260` B, CRC-16 `0x229f`, SHA-256 `7358b89126e0663440283c3d33d9269489489641e66a487fe4679dbf4d464592`)
   - `CORES/SPEC090.POF` & `CORES/SPEC090.PLD`
   - `SPECTRUM/LAYER2.SNA` (`49,179` B — 256×192×8bpp RGB332 rainbow + center `0xE3` transparent window over ULA stripes + smooth hardware X/Y scroll)
3. **All automated verification suites passing on `05344cd`:**
   - `rtl/core/tb/run_checks.sh` (GHDL donor-equivalence, Verilator, Yosys 0 loops/0 latches, `core_sdram_tb` `late_reads=0`, `late_writes=0`), `rtl/top/tb/run_checks.sh` (incl. new **`phase5_layer2_tb`** `0` deadline misses, `phase5_divmmc_tb`, `phase5_nextlite_tb`, `sd_boot_tk90x_tb`), and `tests/menu/app/run.py` (12/12).

## How to test on physical TRHMSX (`v0.9.0`)

1. Verify `Settings and tools` -> `About & credits` shows **`Core: v0.9.0 (05344cd)`** and **`Menu: v0.9.0`**.
2. Browse to **`/SPECTRUM/LAYER2.SNA`** and launch it: you should see a vivid **256×192×8bpp RGB332 rainbow** smoothly scrolling horizontally & vertically with a **transparent center window** showing classic Spectrum ULA stripes behind it!
3. Toggle **`F11`** (7.16 MHz Turbo) while `LAYER2.SNA` is running to confirm zero tearing or SDRAM glitches under Turbo + Layer 2 load.
4. **Next up on the ladder:** Optional `screen_mirror` 27→2 M4K scanline refactor (`+25` free M4Ks → 37 free!) → **Hardware Sprites** → **Tilemaps** (`3,389` free LEs remaining!).
