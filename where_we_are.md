# Where we are: Phase 5.4 DivMMC + esxDOS (`v0.7.0`) timing-closed & flashed

As of 2026-12-31

## Quick status — PHASE 5.4 `v0.7.0` TIMING-CLOSED & FLASHED (`cb15290`, `main` / `feature/phase5-divmmc`)

1. **Timing-closed Phase 5.4 `v0.7.0` EP1C12 `.pof` & `.pld` (`cb15290`, Quartus II 11.0 SP1):**
   - **Files:** `../xp-quartus-reports/ep1c12-menu-cb15290.pof` (524,489 bytes) & `ep1c12-menu-cb15290.pld` (524,288 bytes, OCM `PLDFLASH.COM`-compatible) — flashed & verified on EPCS4 via USB-Blaster, and staged on SD card `F:\` + `../sd-phase54-pack/` (`CORES/SPEC070.POF`, `CORES/SPEC070.PLD`).
   - **SHA-256:** `.pof` `2b1f02400cc04d7689f11390cf6e31cd25974ed76daa7827c8dfa33098025fdb` | `.pld` `8e8b47c21a8c463244612b24e4d2e1290926c53654e35b65400dc9a962ee3387`
   - **Resources:** **8,264 / 12,060 LEs (69%, only `+83` LEs vs `v0.6.0`, `3,796` free LEs)**, **39 / 52 M4Ks (75%, `0` extra M4Ks, `13` free M4Ks)**, **1 / 1 ASMI Block**, 157,184 / 239,616 RAM bits (66%), 1 / 2 PLLs (50%).
   - **TimeQuest:** 0 unconstrained clocks, fabric setup **0.000 ns WNS / 0.000 ns TNS** (`clk[1]` +1.313 ns, `extclk[0]` +4.357 ns), hold **+0.860 ns**, recovery **+3.123 ns**, removal **+6.367 ns**, minimum pulse width **+4.002 ns**.
   - **New in `v0.7.0` (Phase 5.4 — DivMMC + esxDOS):**
     - **DivMMC MMU (`rtl/core/spectrum_mmu.v`):** Port `E3h` (`CONMEM`, sticky `MAPRAM`, `bank[3:0]`), standard instant (`0x3D00–0x3DFF`) and delayed (`0x0000`, `0x0008`, `0x0038`, `0x0066`, `0x04C6`, `0x0562`, exit `0x1FF8–0x1FFF`) M1 auto-paging, backed by SDRAM `0x280000` (8 KiB `ESXMMC.ROM`) and `0x2A0000–0x2BFFFF` (128 KiB DivMMC RAM, `0` extra M4Ks!).
     - **Shared Guest SPI (`E7h` / `EBh`):** Reuses `raw_spi_master.v` at 21.48 MHz with standard 1-byte DivMMC read-ahead (`IN A,(EBh)` returns previous byte and shifts `0xFF`), zero duplicate SPI hardware.
     - **Menu & SaveMgr (`v0.7.0`):** `DivMMC: Off / On (esxDOS)` toggle in `Settings and tools`, auto-stages `/ROMS/ESXMMC.ROM` into SDRAM `0x280000`, and exposes NextREG `0x0A` bit 4.
2. **Matching SD binaries & bench suite (`v0.7.0`, synced to `F:\`):**
   - `MENU.BIN` (`32,260` B, CRC-16 `0x60be`, SHA-256 `d70c01459bdd6f5d86ccdab8a881691d31a3deab7c28144a21c8bd79208d7e24`)
   - `APPS/SAVEMGR.BIN` (`17,265` B, CRC-16 `0xa232`, SHA-256 `c5a615bd66efcb9b6a85280394b03287e9b5b716c37657b6861d2162433c2e64`)
   - `APPS/FLASH.BIN` (`13,906` B) & `APPS/WIFICFG.BIN` (`6,623` B)
   - Full **esxDOS 0.8.9** (`/ROMS/ESXMMC.ROM`, `/SYS/*`, `/BIN/*`), `/SPECTRUM/DEMO.SNA`, `/SPECTRUM/NEXTTEST.SNA`, `/SPECTRUM/ULAPLUS.SNA`, and `/SPECTRUM/BENCH/{KEYJOY.Z80, ZEXDOC.TAP, ZEXALL.TAP, Z80DOC.TAP, Z80FULL.TAP}`.
3. **All automated verification suites passing on `cb15290`:**
   - `rtl/io/tb`, `rtl/media/tb`, `rtl/core/tb` (GHDL donor-equivalence, Verilator, Yosys 0 loops/0 latches), `rtl/top/tb` (incl. new **`phase5_divmmc_tb`**, `phase5_nextlite_tb`, `phase4_wifi_ulaplus_tb`, `sd_boot_tk90x_tb`), and `tests/menu/app/run.py` (12/12).

## How to test on physical TRHMSX (`v0.7.0`)

1. Verify `Settings and tools` -> `About & credits` shows **`Core: v0.7.0 (cb15290)`** and **`Menu: v0.7.0`**.
2. In `Settings and tools`, toggle **`DivMMC: On (esxDOS)`**, select Sinclair 48K or 128K, and **`Start machine`**: esxDOS 0.8.9 should detect the SD card at boot (`esxDOS 0.8.9`), and `.ls` / `.cd` / `.snapload` / `.tapein` / `.tsplay` dot-commands should work right from BASIC!
3. Run `/SPECTRUM/DEMO.SNA` and the open-source torture tests in `/SPECTRUM/BENCH/` (`KEYJOY.Z80`, `ZEXDOC.TAP`, `Z80DOC.TAP`, `Z80FULL.TAP`).
4. **Next up on the ladder:** True **7/14 MHz Turbo** -> **Extra Z80N opcodes** -> **Layer 2 (`256×192×8bpp`)** (`3,796` free LEs & `13` free M4Ks remaining!).
