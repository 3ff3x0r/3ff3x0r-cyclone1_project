# Where we are: timing-closed menu, SD FAT16/32, Wi-Fi UART & ULAplus build

As of 2026-12-31

## Quick status — PHASE 4 + 5.1 `v0.5.0` TIMING-CLOSED & FLASHED (`fa7da38`, `main` / `feature/phase4-wifi-ulaplus`)

1. **Timing-closed Phase 4 + 5.1 `v0.5.0` EP1C12 `.pof` & `.pld` (`fa7da38`, Quartus II 11.0 SP1):**
   - **Files:** `../xp-quartus-reports/ep1c12-menu-fa7da38.pof` (524,489 bytes) & `ep1c12-menu-fa7da38.pld` (524,288 bytes, OCM `PLDFLASH.COM`-compatible) — flashed & verified on EPCS4 via USB-Blaster (`checksum 0x063BE463`), and staged on SD card `F:\` + `../sd-phase4-pack/` (`CORES/SPEC050.POF`, `CORES/SPEC050.PLD`).
   - **SHA-256:** `.pof` `d705f0f22095752b1fa41915ee3fe9c039ac4f0736f63cc149db88bd27bb697f` | `.pld` `2565e5fb04dd28bcf105dda224b3d4e15ed42d1803b9de23a5b92fa8caf44ff6`
   - **Resources:** **7,084 / 12,060 LEs (59%, 4,976 free LEs, only `+250 LEs` vs `v0.4.0`)**, **39 / 52 M4Ks (75%, 13 free M4Ks)**, **1 / 1 ASMI Block (`cyclone_asmiblock`)**, 157,184 / 239,616 RAM bits (66%), 1 / 2 PLLs (50%).
   - **TimeQuest:** 0 unconstrained clocks, fabric setup **+0.089 ns WNS / 0.000 ns TNS** (`clk[1]` +2.684 ns, `extclk[0]` +4.357 ns), hold **+0.860 ns**, recovery **+3.551 ns**, removal **+6.501 ns**, minimum pulse width **+4.002 ns**.
   - **New in `v0.5.0` (Phase 4 + 5.1):**
     - **Onboard ESP8266 Wi-Fi UART (`J2`: `PIN_237` RX / `PIN_236` TX):** Lean 8N1 `esp_uart.v` with 1-M4K 512-byte RX FIFO and `/3` (`28.636 MHz`) prescaler tick on **ZX Spectrum Next UART ports (`133Bh` / `143Bh` / `153Bh`)** in both guest mode (`NXTel`, `SpecTerm`, `BobsTerm`) and `boot_overlay`, plus `/APPS/WIFICFG.BIN` (baud select, AT/Zimodem probes, `AT+CWJAP` Wi-Fi join, live mini terminal).
     - **Lean `ULAplus` (`BF3Bh`/`FF3Bh`):** 64-color palette (`1 M4K`, `GGGRRRBB` expanded to 18-bit VGA RGB) with `512×9` M4K line buffers in `video_scandoubler.v` (`0` extra scandoubler M4Ks), forced off in `boot_overlay` and reset.
     - **Phase 3.5 Bench Polish Bundle:** Embedded 7-char Git commit hash in hardware (`FDh`, auto-injected by `package_menu.py`), dedicated `About & credits` screen in `Settings and tools`, 24-char title / 30-char footer clipping fixes, clean Home `Resume game` label, and Z80-assembly accelerated 512 KiB SDRAM staging/bitrev/CRC-16 in `/APPS/FLASH.BIN`.
2. **Matching SD binaries (`v0.5.0`, built & verified on `fa7da38`):**
   - `firmware/menu/MENU.BIN` (`31,695` B, CRC-16 `0xbb63`, SHA-256 `9f1c4b4108184fc3d36f21175a0807b3cc6774eba7aadc519535443c5c8df078`)
   - `firmware/apps/flash/FLASH.BIN` (`13,906` B, CRC-16 `0x54e4`, SHA-256 `f22a9422dc208ddebf6c23ce5272caf815ff83156931d6c8971d7842d07ae1ee`)
   - `firmware/apps/savemgr/SAVEMGR.BIN` (`17,250` B, CRC-16 `0x2068`, SHA-256 `5285d5c05b30633eda2d82df8d0416d230f287c56ee67c2f16ea9d28445b673f`)
   - `firmware/apps/wificfg/WIFICFG.BIN` (`5,205` B, CRC-16 `0xda21`, SHA-256 `217289cdc5ed51ec8b4bf0d664f0708c418b29ef845d86b48ee73bb24540ec00`)
3. **All automated verification suites passing on `fa7da38`:**
   - `rtl/io/tb` (incl. `esp_uart_tb`), `rtl/video/tb`, `rtl/media/tb`, `rtl/storage/tb/run_phase3_checks.sh`, `rtl/core/tb` (Yosys `1` M4K for ULAplus), `rtl/top/tb` (Verilator lint, Yosys 0 loops/0 latches, `spectrum_top_tb`, `phase1_2_tb`, `phase3_epcs_tb`, `phase3_nmi_tb`, `phase4_wifi_ulaplus_tb`, `sd_boot_tk90x_tb`), `tests/menu/boot/run.py` (29/29), `tests/menu/app/run.py` (12/12), and `firmware/apps/flash/test_flash.py` (5/5).

## How to test on physical TRHMSX (`v0.5.0`)

1. EPCS4 is already flashed & verified with `ep1c12-menu-fa7da38.pof` (and `SPEC050.POF` / `SPEC050.PLD` are in `/CORES/`).
2. SD card `F:\` is updated with `/MENU.BIN`, `/APPS/FLASH.BIN`, `/APPS/SAVEMGR.BIN`, `/APPS/WIFICFG.BIN`, and `/CORES/SPEC050.{POF,PLD}`.
3. **Bench checks for `v0.5.0`:**
   - Verify `Settings and tools` -> `About & credits` shows `Core: v0.5.0 (fa7da38)` and `Menu: v0.5.0`.
   - Test `/APPS/WIFICFG.BIN` (`Probe ESP-01 (AT)` / `Zimodem Info` / `Mini AT/BBS terminal`) and a standalone Spectrum BBS client (`NXTel` / `SpecTerm` / `BobsTerm`).
   - Test a ULAplus game or demo (`BF3Bh`/`FF3Bh` 64-color palette on 18-bit VGA).
   - **Next phase:** See [docs/ROADMAP.md](docs/ROADMAP.md) — **Phase 5.2** (`TurboSound` 2nd AY + `SpecDrum`/Covox 8-bit DAC).
