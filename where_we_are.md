# Where we are: Phase 5.2 + 5.3 Next-Lite (`v0.6.0`) timing-closed & flashed

As of 2026-12-31

## Quick status — PHASE 5.2 + 5.3 `v0.6.0` TIMING-CLOSED & FLASHED (`c3e5cf2`, `main` / `feature/phase5-nextlite-z80n-audio`)

1. **Timing-closed Phase 5.2 + 5.3 `v0.6.0` EP1C12 `.pof` & `.pld` (`c3e5cf2`, Quartus II 11.0 SP1):**
   - **Files:** `../xp-quartus-reports/ep1c12-menu-c3e5cf2.pof` (524,489 bytes) & `ep1c12-menu-c3e5cf2.pld` (524,288 bytes, OCM `PLDFLASH.COM`-compatible) — flashed & verified on EPCS4 via USB-Blaster, and staged on SD card `F:\` + `../sd-phase5-pack/` (`CORES/SPEC060.POF`, `CORES/SPEC060.PLD`).
   - **SHA-256:** `.pof` `5bd40a27ca1b04966023802c1a1f1f9bb8db6763e954584ebc71a0c78e6175b2` | `.pld` `0786a5d224290b726499070539c6f2f14693bd996c9149ff7780b1a8248574d6`
   - **Resources:** **8,181 / 12,060 LEs (68%, `3,879` free LEs)**, **39 / 52 M4Ks (75%, `0` extra M4Ks vs `v0.5.0`, `13` free M4Ks)**, **1 / 1 ASMI Block (`cyclone_asmiblock`)**, 157,184 / 239,616 RAM bits (66%), 1 / 2 PLLs (50%).
   - **TimeQuest:** 0 unconstrained clocks, fabric setup **+0.280 ns WNS / 0.000 ns TNS** (`clk[1]` +2.276 ns, `extclk[0]` +4.357 ns), hold **+0.838 ns**, recovery **+3.193 ns**, removal **+6.425 ns**, minimum pulse width **+4.002 ns**.
   - **New in `v0.6.0` (Phase 5.2 + 5.3):**
     - **Z80N Extended Opcodes (`rtl/core/T80.vhd`):** 14 single-M-cycle `ED`-prefix instructions (`SWAPNIB`, `MIRROR`, `BSLA`/`BSRA`/`BSRL`/`BSRF`/`BRLC` using a single shared 4-stage 16-bit barrel shifter saving 153 LEs, `MUL D,E`, `ADD HL/DE/BC,A`, `PIXELDN`, `PIXELAD`, `SETAE`) with bit-for-bit classic Z80 equivalence verified in GHDL.
     - **NextREG (`243Bh`/`253Bh`):** Machine ID (`0x00=0x0A`), Core Ver (`0x01=0x30`), Machine Type (`0x03`), Peripherals 1/2/3 (`0x05`/`0x06`/`0x08`: TurboSound, DAC, AY ACB stereo), CPU Speed turbo override (`0x07`), Sub-ver (`0x0E=0x06`), and ULAplus mirror (`0x43`).
     - **TurboSound (2× `ay_3_8912`) + SpecDrum (`DFh`) / Covox (`FBh`) 8-bit DAC:** Independent dual-AY chip selection (`FFFDh` `FFh`/`FEh`), ABC/ACB stereo mixing, and zero-DC-offset 8-bit DAC (`0` extra M4Ks).
     - **Timing headroom reclaimed:** Local pipelining/registering in `spectrum_ula`, `audio_subsystem`, `spectrum_io`, and `core_subsystem` raised `clk[0]` setup margin from `+0.089 ns` (`v0.5.0`) to **`+0.280 ns`** (`v0.6.0`) despite adding Z80N + NextREG + 2nd AY + DAC.
2. **Matching SD binaries & bench test `.SNA`s (`v0.6.0`, synced to `F:\`):**
   - `MENU.BIN` (`31,695` B, CRC-16 `0x2515`, SHA-256 `4cb8f889d65fb52617e217a083c8a2ac7d82b53cbd79c6c126d5eac7789f2560`)
   - `APPS/FLASH.BIN` (`13,906` B, SHA-256 `f22a9422dc208ddebf6c23ce5272caf815ff83156931d6c8971d7842d07ae1ee`)
   - `APPS/SAVEMGR.BIN` (`17,250` B, SHA-256 `5285d5c05b30633eda2d82df8d0416d230f287c56ee67c2f16ea9d28445b673f`)
   - `APPS/WIFICFG.BIN` (`6,623` B, incl. MSX-UNAPI 859k probe, SHA-256 `bfd52318b518b995586fb6fc5f1d7e0e6742d4d98d0aaa5efd6bab286ed08b01`)
   - `SPECTRUM/ULAPLUS.SNA` (`49,179` B, 64-color ULAplus test, SHA-256 `f8f89a7ec57ece92685c62b8ff68bf520fd2b4a764945e3f09e39414f3fed1f7`)
   - `SPECTRUM/NEXTTEST.SNA` (`49,179` B, Z80N 14-opcode + NextREG + TurboSound + SpecDrum DAC + ULAplus test, SHA-256 `0e28ea092baf99b71d75e3fc2556d323963b1736f2d23754a72a77bca1e0ac19`)
3. **All automated verification suites passing on `c3e5cf2`:**
   - `rtl/io/tb` (incl. `audio_subsystem_tb`, `esp_uart_tb`), `rtl/core/tb` (GHDL donor-equivalence, Verilator, Yosys 0 loops/0 latches, `core_subsystem_tb`, `spectrum_ula_tb`, `core_sdram_tb`), `rtl/top/tb` (Verilator lint, Yosys 0 loops/0 latches, `spectrum_top_tb`, `phase1_2_tb`, `phase3_epcs_tb`, `phase3_nmi_tb`, `phase4_wifi_ulaplus_tb`, `phase5_nextlite_tb`, `sd_boot_tk90x_tb`), and `tests/menu/app/run.py` (12/12).

## How to test on physical TRHMSX (`v0.6.0`)

1. Verify `Settings and tools` -> `About & credits` shows **`Core: v0.6.0 (c3e5cf2)`** and **`Menu: v0.6.0`**.
2. Browse `/SPECTRUM/` and launch **`NEXTTEST.SNA`**: all 7 hardware test rows (`Z80N` 14 opcodes, `NextREG`, `TurboSound 2xAY`) should light up bright green, the bottom 32-color `ULAplus` rainbow bar should render smoothly, and pressing `SPACE` plays a dual-AY stereo chord + SpecDrum 8-bit DAC sweep.
3. Launch **`ULAPLUS.SNA`** to inspect all 64 ULAplus colors (`SPACE` toggles ULAplus ON/OFF live).
4. **Next phase:** See [docs/ROADMAP.md](docs/ROADMAP.md) — **Phase 5.4** (optional `DivMMC` + `esxDOS`, with `3,879` free LEs and `13` free M4Ks available).
