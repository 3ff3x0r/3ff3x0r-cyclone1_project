# Where we are: Phase 5.5 — 7.16 MHz Turbo, 18 Z80N Opcodes & `Ctrl+F8` DivMMC NMI (`v0.8.0`)

As of 2026-12-31

## Quick status — PHASE 5.5 `v0.8.0` TIMING-CLOSED & SD-SYNCED (`8888778`, `main` / `feature/phase5-turbo-z80n2`)

1. **Timing-closed Phase 5.5 `v0.8.0` EP1C12 `.pof` & `.pld` (`8888778`, Quartus II 11.0 SP1):**
   - **Files:** `../xp-quartus-reports/ep1c12-menu-8888778.pof` (524,489 bytes, checksum `0x062EDBB9`) & `ep1c12-menu-8888778.pld` (524,288 bytes, OCM `PLDFLASH.COM`-compatible via `scripts/pof2pld.py`) — synced to SD card `F:\` (`MENU.BIN`, `CORES/SPEC080.POF`, `CORES/SPEC080.PLD`).
   - **SHA-256:** `.pof` `64d5f1a669ba2b3e15eb70d795baf7ff1f46c6adfda4fb0a3890758c5fcc145e` | `.pld` `3dfa72290128a9bf7df89889ac92b98b0cce418c6d2fc362564326b70f44df7c`
   - **Resources:** **8,418 / 12,060 LEs (70%, `3,642` free LEs)**, **39 / 52 M4Ks (75%, `0` extra M4Ks, `13` free M4Ks)**, **1 / 1 ASMI Block**, 157,184 / 239,616 RAM bits (66%), 1 / 2 PLLs (50%).
   - **TimeQuest:** 0 unconstrained clocks, fabric setup **`+0.178 ns` WNS / `0.000 ns` TNS** (`clk[1]` **`+1.051 ns`**, `extclk[0]` **`+4.357 ns`**), hold **`+0.822 ns`**, recovery **`+2.888 ns`**, removal **`+6.531 ns`**, minimum pulse width **`+4.002 ns`**.
   - **New in `v0.8.0` (Phase 5.5):**
     - **7.16 MHz 2× Turbo (`rtl/core/cpu_clock_bridge.v`):** Eliminated the redundant `PUBLISH` stage (2-state `IDLE`/`EXECUTE`), raising Turbo from `5.37 MHz` (62 T-states/1000 cyc) to **`7.16 MHz` (83 T-states/1000 cyc)** and cutting SD menu boot time by ~24% (`161 ms` vs `211 ms` in `sd_boot_tk90x_tb`).
     - **4 Extra Multi-Byte Z80N Opcodes (`rtl/core/T80.vhd`, 18 Z80N opcodes total):** `ED 27` (`TEST n`), `ED 34` (`ADD HL, nn`), `ED 35` (`ADD DE, nn`), `ED 36` (`ADD BC, nn`).
     - **`Ctrl+F8` DivMMC NMI Button:** Plain `F8` remains Menu NMI Save-State (`SAVEMGR.BIN`); `Ctrl+F8` fires a direct guest NMI (`0x0066`) without arming `nmi_overlay`, triggering DivMMC `0x0066` delayed automap straight into esxDOS `NMI.SYS`!
     - **Major Structural Timing Overhaul (ready for Layer 2):** Pre-registered `boot_loader_regs` decode (`is_reg_port_r`), registered `core_subsystem` SDRAM request bus (`cpu_mem_req_r`/`addr_r`/`we_r`/`wdata_r` with 0-cycle read latency via `start_confirmed_read`), pre-registered `spectrum_io` read selects, 2-stage 4-group pipelined `screen_mirror` M4K read mux, pipelined `audio_subsystem` inputs, and registered `bus_contended_r` / `hold_idle_cond_r` / `guest_reset_n_r`.
2. **Matching SD binaries (`v0.8.0`, synced to `F:\`):**
   - `MENU.BIN` (`32,260` B, CRC-16 `0xa752`, SHA-256 `31174b8921ce3741dfa7b17ac572f821490d6b4b1d94c8b4df727b1e4b757cd2`)
   - `APPS/SAVEMGR.BIN` (`17,265` B, SHA-256 `c5a615bd66efcb9b6a85280394b03287e9b5b716c37657b6861d2162433c2e64`)
   - `APPS/FLASH.BIN` (`13,906` B) & `APPS/WIFICFG.BIN` (`6,623` B)
   - `CORES/SPEC080.POF` & `CORES/SPEC080.PLD`
3. **All automated verification suites passing on `8888778`:**
   - `rtl/storage/tb/run_phase3_checks.sh`, `rtl/core/tb/run_checks.sh` (GHDL donor-equivalence, Verilator, Yosys 0 loops/0 latches, `core_sdram_tb` `max_service=19`, `min_margin=16`, `late_reads=0`, `late_writes=0`), `rtl/top/tb/run_checks.sh` (incl. `phase1_2_tb` 7.16 MHz Turbo, `phase5_nextlite_tb` 18 Z80N opcodes, `phase5_divmmc_tb`, `sd_boot_tk90x_tb`), and `tests/menu/app/run.py` (12/12).

## How to test on physical TRHMSX (`v0.8.0`)

1. Power on TRHMSX and flash `ep1c12-menu-8888778.pof` over USB-Blaster (or flash `CORES/SPEC080.PLD` directly from `/APPS/FLASH.BIN`!).
2. Verify `Settings and tools` -> `About & credits` shows **`Core: v0.8.0 (8888778)`** and **`Menu: v0.8.0`**.
3. With **`DivMMC: On (esxDOS)`**, boot into BASIC and press **`Ctrl+F8`** to open the esxDOS `NMI.SYS` file browser; press plain **`F8`** for the TRHMSX Save-State menu.
4. Toggle **`F11`** for **7.16 MHz 2× Turbo** (and notice the ~24% snappier SD menu & snapshot loading!).
5. **Next up on the ladder:** **Layer 2 (`256×192×8bpp`, SDRAM-backed)** → optional `screen_mirror` 27→2 M4K refactor → hardware sprites & tilemaps (`3,642` free LEs & `13` free M4Ks remaining!).
