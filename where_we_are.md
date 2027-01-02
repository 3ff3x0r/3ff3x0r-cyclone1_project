# Status & Tier 2 Handoff (`v0.17.0` on `main`)

As of 2027-01-02

## Current Release — `v0.17.0` (`3e3c15d`, `seed=2`, hardware confirmed on TRHMSX v1.51)

- **Branch:** `main` (fast-forward merged from `feature/tier2-palettes-copper`).
- **EPCS4 programmed & verified:** `ep1c12-menu-3e3c15d-s2-cpf.pof` (checksum **`0x041F40CD`**, silicon ID `0x12`, official `quartus_cpf -c` covering `Page_0 0x000000–0x046E64` + `stage1_07f000.hex 0x07F000–0x07FFFF`, `23 s` full-chip `PV`, 0 errors, 0 warnings).
- **Fit (`3e3c15d`, `seed=2`):** **`10,822 / 12,060` LEs (90%, `1,238` free)**, **`49 / 52` M4Ks (94%, `3` free)**, `193,792 / 239,616` RAM bits (81%), `1/1` ASMI, `1/2` PLLs.
- **TimeQuest (0 violated, `0.000 ns` TNS, 0 unconstrained clocks):** `clk[0]` **`+0.176 ns` WNS / `0.000 ns` TNS**, `clk[1]` **`+0.991 ns`**, `extclk[0]` **`+4.357 ns`**, hold **`+0.822 ns`**, recovery **`+2.631 ns`**, removal **`+6.877 ns`**, MPW **`+4.002 ns`**.
- **What shipped in `v0.17.0` (Tier 2: 9-bit custom palettes + Copper, `+6` M4Ks):**
  - **9-bit custom palettes (`NextREG 0x40–0x44`, `+4` M4Ks):**
    - `rtl/core/next_tilemap.v`: widened `palette` `512×8 → 512×9` (`GGGRRRBBB`, **`+0` M4Ks**).
    - `rtl/core/core_subsystem.v`: added dual-bank `l2_pal` and `spr_pal` (`512×9` each, **`+2` M4Ks**), seeded to linear RGB332→RGB333 during `!guest_run`, keeping `ulaplus_en <= nr_write_val_r[0]` on `0x43` for backwards compatibility. Moved the layer color mux *after* the M4Ks (`sel_tm_d1`, `sel_spr_d1`, `sel_l2_d1`) for 85.9 MHz timing headroom and trimmed `pal_ctrl` to `[7:2]`.
    - `rtl/video/video_scandoubler.v`, `rtl/video/video_subsystem.v`, `rtl/top/spectrum_top.v`: widened `ula_pal_rgb` to 9 bits and `line_a`/`line_b` `512×9 → 512×10` (`+2` M4Ks).
  - **Copper coprocessor (`rtl/core/next_copper.v`, `NextREG 0x60–0x63`, `+2` M4Ks):**
    - `512×16` instruction RAM, `WAIT`/`MOVE`/`0xFFFF` halt, frame-start reset (`mode == 2'b11`), non-blocking arbitration with CPU NextREG writes.
    - 2-stage registered pipeline (`insn_r`, `insn_halt_r`, `wait_met_r`) cuts all M4K→comparator→PC critical paths (4 fabric cycles/insn).
    - Bumped **`NextREG 0x0E`** sub-version from `8'h10` → `8'h11`.
  - **`MENU.BIN` (`32,327` B, CRC16 `0xeefb`):** exposed `key_menu()` in `ui.h`/`ui.c` (used in `browse_files_at`, `machine_and_rom_menu`, `remap_joy1_menu`), removed `(/APPS)` text from menu labels, and removed `Core recovery guide` from Settings.
  - **Verification:** all 3 suites passed (core, top incl. 512/512 9-bit mixer vectors, 12/12 `MENU.BIN`). Hardware confirmed booting and running demos cleanly on TRHMSX v1.51.
- **Known follow-ups for next build:**
  - `MENU.BIN`: Up/Down auto-repeat works on the main menu only (not yet in file browser); tune initial delay 25% faster (`3800u → 2850u`) and repeat speed 2× faster (`900u → 450u`).
  - `NEXLOAD.BIN`: load `.NEX` 512-byte 9-bit Layer 2 palettes natively via `NextREG 0x43=0x10, 0x40=0x00, 0x44` instead of baking RGB332 into pixels.
  - Next FPGA options (`1,238` LEs & `3` M4Ks free): **14 MHz Turbo**, **ULA 9-bit palette + ULANext**, **`F12` make-edge latch (`#26`)**, **`esp_uart` `rx_overflow` (`#25`)**.

---

## Previous Release — `v0.16.0` (`ff14a38`, `seed=3`, hardware confirmed on TRHMSX v1.51)

- **Branch:** `main` (fast-forward merged from `feature/tier2a-v016`).
- **EPCS4 programmed & verified:** `ep1c12-menu-ff14a38-s3-cpf.pof` (checksum **`0x041FB8E9`**, silicon ID `0x12`, official `quartus_cpf -c` covering `Page_0 0x000000–0x046E64` + `stage1_07f000.hex 0x07F000–0x07FFFF`, `23 s` full-chip `PV`, 0 errors, 0 warnings).
- **Fit (`ff14a38`, `seed=3`):** **`10,658 / 12,060` LEs (88%, `1,402` free)**, **`43 / 52` M4Ks (83%, `9` free)**, `174,848 / 239,616` RAM bits (73%), `1/1` ASMI, `1/2` PLLs.
- **TimeQuest (0 violated, `0.000 ns` TNS, 0 unconstrained clocks):** `clk[0]` **`+0.029 ns` WNS / `0.000 ns` TNS**, `clk[1]` **`+1.142 ns`**, `extclk[0]` **`+4.357 ns`**, hold **`+0.822 ns`**, recovery **`+3.383 ns`**, removal **`+5.415 ns`**, MPW **`+4.002 ns`**.
- **What shipped in `v0.16.0` (Tier 2a Batch 3, `0` extra M4Ks):**
  - **Z80-DMA (`rtl/core/z80_dma.v`, `rtl/core/core_subsystem.v`):**
    - `#1` Added `dma_io_re` + `XFER_READ_IO_WAIT` and wired live `io_rdata` to `z80_dma.dma_io_rdata` so I/O-source DMA reads actually drive `spectrum_io`.
    - `#3` Muxed `eff_io_addr`, `eff_io_wdata`, and `dma_io_re`/`dma_io_we` into `spectrum_io` (gated `decoded_dma_port_*` with `!dma_bus_grant_r`, fed `eff_io_wdata` to `ay_wdata` and DivMMC SPI) so I/O-destination DMA writes hit all ports.
    - `#2` Fixed `auto_restart` (`WR5` bit 5) to yield the bus between blocks via `restart_pending` + `pace_cnt` (`15'd64`) so the CPU can interleave and issue `WR6 0x83`/`0xC3`.
    - `#4` Latched `WR4` transfer mode (`byte`/`continuous`/`burst`, `port_wdata[6:5]`) and `WR2` `prescaler`.
    - Timing closure: drove `eff_io_addr`/`eff_io_wdata` directly from registered `dma_bus_grant_r` (eliminating `dma_io_cycle~0` and all 10 `dma_io_re`/`dma_io_we` violations from `a121a84`).
  - **NextREG concurrency & version (`rtl/core/core_subsystem.v`):**
    - `#5` Added a 1-deep `nr_skid_en`/`nr_skid_reg`/`nr_skid_val` skid buffer so concurrent `ED 91/92` (`nextreg_z80n_we`) and `0x253B`/DMA writes never drop the second write.
    - Bumped **`NextREG 0x0E`** sub-version from `8'h0f` → `8'h10`.
  - **Tilemap (`rtl/core/next_tilemap.v`):**
    - `#9` Wrapped 10-bit `scroll_x` (`0..1023`) modulo `320` in 40×32 mode instead of disabling the tilemap when `scroll_x >= 320`.
    - *(`#10` `attr[1]` 90° CW rotation deferred — fetching 8 rows/tile would break the `2,996`-cycle scanline budget.)*
  - **Verification (`rtl/top/tb/phase5_mmu_dma_tb.v`):** Added explicit `page 95 (0x5F) → 0x366000`, `page 96 (0x60) → 0x368000`, and `page 127 (0x7F) → 0x3A6000` write/readback checks (all passing).
  - **Hardware confirmed** on TRHMSX v1.51: boots cleanly and `STRESS4.NEX` runs cleanly.
- **Next targets (Tier 2):**
  1. **9-bit custom palettes (`NextREG 0x40–0x44`, top priority):** Tilemap `512×8 → 512×9` (`+0` M4Ks), ULA/L2/Sprite dual-bank `512×9` palettes (`+3` M4Ks), `video_scandoubler` `line_a`/`line_b` `512×9 → 512×10` (`+2` M4Ks) → **`48/52` M4Ks (`4` free)**.
  2. **Copper (`0x60–0x63`)** + **14 MHz Turbo**.

---

## Previous Release — `v0.15.0` (`c2bd212`, `seed=2`, hardware confirmed on TRHMSX v1.51)

- **Branch:** `main` (fast-forward merged from `feature/tier2a-v015`).
- **EPCS4 programmed & verified:** `ep1c12-menu-c2bd212-s2-cpf.pof` (checksum **`0x041A26EF`**, silicon ID `0x12`, official `quartus_cpf -c` covering `Page_0 0x000000–0x046E64` + `stage1_07f000.hex 0x07F000–0x07FFFF`, `24 s` full-chip `PV`, 0 errors, 0 warnings).
- **Fit (`c2bd212`, `seed=2`):** **`10,544 / 12,060` LEs (87%, `1,516` free)**, **`43 / 52` M4Ks (83%, `9` free)**, `174,848 / 239,616` RAM bits (73%), `1/1` ASMI, `1/2` PLLs.
- **TimeQuest (0 violated, `0.000 ns` TNS):** `clk[0]` **`+0.279 ns` WNS / `0.000 ns` TNS**, `clk[1]` **`+1.464 ns`**, `extclk[0]` **`+4.357 ns`**, hold **`+0.822 ns`**, recovery **`+2.942 ns`**, removal **`+6.064 ns`**, MPW **`+4.002 ns`**.
- **What shipped in `v0.15.0` (Tier 2a Batches 1 + 2, `0` extra M4Ks):**
  - **Compositor & NextREG:** wired **`NextREG 0x18–0x1C` clip windows** (pre-registered clip-enable flags off the M4K→`rgb_d1` path), **`NextREG 0x4A` fallback color** (renders when all layers are transparent/clipped and changed from default `0xE3`), fixed **`NextREG 0x43` readback** (no longer aliases `ulaplus_en` into bit `0`), bumped **`NextREG 0x0E`** sub-version to `8'h0f`, latched **`NextREG 0x1E`** MSB on `0x1F` read, and added **M1+IORQ interrupt-acknowledge clearing** for `line_int_active_r`.
  - **Memory, Video & Sprites:** added **registered `yield_to_loader` fairness** in `mem_arbiter.v` (bounded CPU/DMA streak, cuts 9-level timing path) and prioritized real-time video (`scan_req > l2_rd_req > tile_req`) above bulk `tap`/`disk` transfers; fixed **`next_sprites.v`** drain drop (`ready <= prepared`) and added a **1-cycle `FETCH` retry** for concurrent `0x0057` M4K writes (keeps `attributes` as pure M4K with zero bypass mux delay); latched **`layer2_engine.v`** `l2_active_bank` + `l2_scroll_y` atomically on line start; replaced `hs_edge_a == 10'd0` sentinel with explicit valid flags in `video_scandoubler.v`; changed `last_x`/`last_y` to `>=` in `spectrum_ula.v`; added `ready_* -> scan_*` `set_max_delay` bound in `trhmsx_spectrum_cpu.sdc`.
  - **MMU, DMA & Audio:** gated classic `7FFDh` override clear with `paged` (`128K/+2A/Pentagon` only); cleared direction/I/O/mode/`auto_restart` on Z80-DMA `WR6 0xC3` reset; scaled **audio mixer headroom** (`ay_sum[9:5]`, beeper `+16`, tape `+16`, DAC `dac_sample[7:4]`); restricted **TurboSound** chip select to `cfg_turbosound_en` + `FEh`/`FFh`; clamped **AY envelope `E == 0`** period to `16` ticks.
  - **Firmware:** fixed **`MENU.BIN`** (`32,449` B) file browser filter wrap (`% 5` → `% 6` so `FILTER_BIN` is reachable); hardened **`FLASH.BIN`** (`14,153` B) to re-verify `BP2..BP0 == 0` after `epcs_clear_protect()`, call `epcs_park()` on verify mismatch before `key()`, and retry failed sector erases once.
  - **Hardware confirmed** on TRHMSX v1.51 including `STRESS4.NEX`.
- **Next targets:**
  1. **Batch 3 (`v0.16.0`, `0` M4Ks):** Z80-DMA I/O-source reads (`dma_io_re` + `spectrum_io` mux), `auto_restart` CPU yield, I/O-destination writes, `WR4` transfer modes (`byte`/`continuous`/`burst`), concurrent `nextreg_z80n_we` arbitration, tilemap `scroll_x` modulo-320 wrap + `attr[1]` 90° CW rotate, and `page 95..127` MMU/DMA test.
  2. **Tier 2 features (`9` free M4Ks):** **Copper (`0x60–0x63`)** + **9-bit custom palettes (`0x40–0x44`)** → **14 MHz Turbo**.

---

## Previous Release — `v0.14.0` (`a0ccb5f` / `34981da`, hardware confirmed on TRHMSX v1.51)

- **Branch:** `main` (fast-forward merged from `feature/tier2-m4k-reclaim`).
- **EPCS4 programmed & verified:** `ep1c12-menu-a0ccb5f-cpf.pof` (checksum **`0x041CFED5`**, silicon ID `0x12`, official `quartus_cpf -c` covering `Page_0 0x000000–0x046E64` + `stage1_07f000.hex 0x07F000–0x07FFFF`, `23 s` full-chip `PV`, 0 errors, 0 warnings).
- **Fit (`a0ccb5f`):** **`10,313 / 12,060` LEs (86%, `1,747` free)**, **`43 / 52` M4Ks (83%, `9` free — `+8` reclaimed!)**, `174,848 / 239,616` RAM bits (73%), `1/1` ASMI, `1/2` PLLs.
- **TimeQuest (0 unconstrained clocks):** `clk[0]` **`+0.126 ns` WNS / `0.000 ns` TNS**, `clk[1]` **`+1.407 ns`**, `extclk[0]` **`+4.357 ns`**, hold **`+0.822 ns`**, recovery **`+3.371 ns`**, removal **`+6.496 ns`**, MPW **`+4.002 ns`**.
- **What shipped in `v0.14.0` (Tier 2 M4K Reclaim + `MENU.BIN` QoL):**
  - Folded `ulaplus_pal` (64 B) from `core_subsystem.v` into `screen_scanline.v`'s upper 256 B (`512×8` M4K, **`+1` M4K free**).
  - Shrunk `boot_rom` from 4 KiB (`8` M4Ks) to a `126 B` Stage-0 stub (`BOOT_ROM_SIZE = 512`, **`1` M4K**, **`+7` M4Ks free**). Stage-0 streams 4 KiB Stage-1 (`boot_stage1.bin`) from EPCS4 `0x07F000` into SDRAM `0x04B000` (`0x1000–0x1FFF`) using `flash.c`'s proven `ASMI_IDLE`/`RDID`/`epcs_xfer` sequence, with `scripts/make_stage1_cof.py` for official `quartus_cpf -c` POF packaging.
  - **`MENU.BIN` (`32,449` B, CRC16 `0x3f9c`):** moved `SD apps (/APPS)` to the main menu (item 5) and added Up/Down key auto-repeat in `ui.c`.
  - Hardware confirmed booting cleanly into `MENU.BIN` on TRHMSX v1.51.
- **Next targets (Tier 2):**
  1. **Tier 2a polish (`0` M4Ks):** wire `NextREG 0x18–0x1C` clip windows + `0x4A` fallback color inside `core_subsystem.v`, fix `0x43` readback, bump `0x0E` sub-version, tune SpecDrum/Covox DAC DC offset & 6-bit mixer headroom, and add a `page 95..127` MMU/DMA check.
  2. **Copper (`0x60–0x63`)** + **9-bit custom palettes (`0x40–0x44`)** using the **9 free M4Ks**.
  3. **14 MHz Turbo** and optional Z80N opcodes (`JP (C)`, `LDIRSCALE`, `LDPIRX`).

---

## Previous Release — `v0.13.0` (`b617e28`, hardware confirmed on TRHMSX v1.51)

- **Branch:** `main` (fast-forward merged from `feature/tier1-finish`).
- **EPCS4 programmed & verified:** `ep1c12-menu-b617e28.pof` (checksum `0x0627EADE`, silicon ID `0x12`, 0 errors, 0 warnings).
- **Fit:** **`10,260 / 12,060` LEs (85%, `1,800` free)**, **`51 / 52` M4Ks (98%, `1` free)**, `1/1` ASMI, `1/2` PLLs.
- **TimeQuest (0 unconstrained clocks):** `clk[0]` **`+0.403 ns` WNS / `0.000 ns` TNS**, `clk[1]` **`+1.392 ns`**, `extclk[0]` **`+4.357 ns`**, hold **`+0.822 ns`**, recovery **`+3.968 ns`**, removal **`+6.072 ns`**, MPW **`+4.002 ns`**.
- **What shipped in `v0.11.0–v0.13.0`:**
  - `db0d27d` (`v0.11.0`): Scanline ULA cache, 128 independent Next sprites, 40×32 Next tilemap, pre-registered ULA frame bounds (`spectrum_ula.v`), `sd_miso` `FAST_INPUT_REGISTER ON` with SD outputs kept in fabric FFs (clean SD boot & `TILEMAP.SNA` hardware pass).
  - `9c035bc` (`v0.12.0`): `NextREG 0x1E/0x1F` active video line readback, `0x22/0x23` raster line IRQ + ULA frame INT disable, `0x4A` fallback color (`+0.384 ns` WNS, `+47` LEs, `0` extra M4Ks).
  - `170cd2a` + `b617e28` (`v0.13.0`): `NextREG 0x18–0x1C` rotating clip windows, linear `up_b3` blue expansion, and ~2.2 gamma LUT (`[0, 1, 5, 11, 20, 32, 47, 63]`) in `video_scandoubler.v`. Hardware confirmed on `OVRDULT.NEX` (strong, well-defined colors — washed-out/pastel output eliminated!).
- **Tomorrow's next target — Tier 2:**
  1. Shrink `boot_rom` to a Stage-0 stub (`1–2` M4Ks, Stage-1 in EPCS4 tail) → **`+6–7` M4Ks free**.
  2. Fold `ulaplus_pal` (64 B) into `screen_scanline.v`'s upper 256 B → **`+1` M4K free** (`8–9` free M4Ks total, zero feature loss).
  3. Add **Copper (`0x60–0x63`)** and **9-bit custom palettes (`0x40–0x44`)**, then revisit **14 MHz Turbo** and optional Z80N opcodes (`JP (C)`, `LDIRSCALE`, `LDPIRX`).
- **Menu QoL notes (`MENU.BIN`, next build):**
  - Move **Apps** (`/APPS/*.BIN`) up to the **main menu** instead of burying it under Settings.
  - Add **key auto-repeat** when holding Up or Down (currently moves only one line per press).

---

## Historical log · Tilemap timing and LE handoff

As of 2027-01-01

## Resume on `feature/screen-mirror-scanline`

**Stay on this branch.** The board is running the verified sprite build `f7b4ad7`. Keep `2df1998` for rollback. Later documentation commits are expected. Main stayed at `c8f7cf1`. Keep v0.10.0 available for comparison. No merge, tag or release until Leon is satisfied.

### Latest handoff · 2027-01-01

**Resume with the XP build of `5f4759f`**. It was running at handoff. Look in XP SharedDocs for `ep1c12-menu-5f4759f.build.log` and the reports before restarting. The build directory is `C:\Documents and Settings\All Users\Documents\ep1c12-menu-5f4759f\boards\trhmsx_v151`. All three suites passed before this fit. Local logs are in `/tmp/mix3-{core,top,menu}.log` and `../xp-quartus-reports/5f4759f/`. Fetch fit, STA and paths. Require positive setup and hold, zero TNS and zero unconstrained clocks. Ask for new USB-Blaster confirmation before flashing. The physical board still runs `f7b4ad7`.

| RTL | LEs | Setup | Outcome |
| --- | ---: | ---: | --- |
| `489097e` | 10,208 | −0.433 ns | Original tilemap. Failed. |
| `5d31cac` | 10,060 | +0.325 ns | Timing closed. Hold +0.822 ns, zero TNS, 0 unconstrained clocks. **Fallback for the board.** |
| `fe80a13` | 9,978 | −0.527 ns | DMA optimization. Failed CPU address bits 15/14 to SDRAM ACTIVATE. |
| `5f4759f` | pending | pending | Registered boot address on same request edge. |

All tilemap fits so far use 51/52 M4Ks. The video change isolates ULA priority from RGB, and six Z80N additions share one adder. The 512 mixer tests passed. DMA passed 128 masks and 16 address combinations. Yosys proved all 241 points against `5d31cac`. Keep the timing-positive image with the best area. All reports are local in `../xp-quartus-reports/<rev>/`. The `5d31cac` archive includes verified POF, PLD and `TILEMAP.SNA`. Test the scrolling checker and stationary cross at both CPU speeds. The board has yet to test tilemaps.

GitHub was updated through `8cf76cf` on this branch. Tilemap work is local. Update the timing history and optimization notes after reviewing the final fit. Keep unrelated local files untouched.

1. Start Linux and XP when needed. Run `git status -sb`, `git branch -vv` and `git log -5 --oneline`. Preserve local Codex preferences, the conversion helper and emulator index. Check that the temporary compiler and Z80 checkout still exist after reboot. If the temporary tools are gone, restore them with `tar -xzf ../xp-quartus-reports/2df1998/linux-tools.tar.gz -C /tmp` into an empty toolchain location. See [toolchain](AGENTS.md) and [menu test setup](tests/menu/app/README.md).
2. **Programmed and verified** — Quartus programmed EPCS4 with `f7b4ad7` via USB-Blaster and verified it on 2027-01-01 (ID `0x12`, checksum `0x062D0B11`, zero errors and warnings). The POF on XP matched the Linux archive byte for byte. See `../xp-quartus-reports/f7b4ad7/program.log`. The SD card now contains `F:\SPECTRUM\SPRITES.SNA` (49,179 bytes, verified by binary comparison).
3. **Extended board pass complete.** The owner reported all tests passed on `2df1998`, including the bank 5/7 and raster checks at both speeds, 50/60 Hz, DMA and media, F8, warm return, DivMMC, UART, cold reset and NEXLOAD Phase D.
4. **Sprite board pass complete.** The owner confirmed [SPRITES.SNA](docs/ROADMAP.md#independent-sprites) on `f7b4ad7`. Both arrows moved correctly at normal and turbo speeds, the diamond covered the upper arrow during overlap and warm return left a clean menu. The local archive is `../xp-quartus-reports/f7b4ad7/`. Next step is tilemaps with 2,348 LEs and four M4Ks free. Keep all sprite patterns available.
5. For any refit, run all three checks in AGENTS.md, then package the exact committed revision into a fresh XP directory. Use the local SSH wrapper documented in the personal AGENTS.md. Check all clocks, TNS, hold and unconstrained clocks before programming. Ask for a fresh USB-Blaster confirmation. Use normal chat for questions.

Local archive: `../xp-quartus-reports/2df1998/` contains the source ZIP, POF, fit, paths, TimeQuest, programmer and Linux logs. POF SHA-256: `fbdf657f9671bcecec48b041cbcf855edf5b3bea120c79d0bd8d1ef0124d3ed8`. Exclude `f4c3ef1`, `89fcdea`, `63d8ef5`, `7efb285` and `230f10c` from programming because they failed timing. The board-tested fit uses 9,315 LEs and 14 M4Ks. The limiting path now runs through Layer 2 mapping and floating bus selection to CPU request data.

## Phase 5.8 — NEXLOAD 1.0

- [Loader guide and verification](firmware/apps/nexload/README.md) · [SD release](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/nexload-v1.0.0)
- The owner confirmed BANKTEST v3 (19/19), SimpleLayer2 and the JNEXT border demo on TRHMSX. Earlier page 30/31 failures came from missing the 32 KiB gap before page 28. The verifier now runs the RTL translation function independently.
- Phase D adds ULA and Layer 2 loading images, metadata, directory and file recall across warm returns, optional readback and named errors. The Linux runner passed cold and warm launches. The owner confirmed the full Phase D checklist on `2df1998`.


## Historical baseline · Phase 5.7 hardware confirmation and test instructions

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

## Historical release checklist for physical TRHMSX (`v0.10.0`)

1. Verify `Settings and tools` -> `About & credits` shows **`Core: v0.10.0 (c2d95c1)`** and **`Menu: v0.10.0`**.
2. Browse to **`/SPECTRUM/DMADEMO.SNA`** and launch it: builds a 48 KiB RGB332 pattern in extended 1 MiB MMU RAM (pages 30–35), blasts it to Layer 2 (pages 16–21) via Z80-DMA, cuts a 96×64 transparent window via fixed-source Z80-DMA fill, and scrolls smoothly over a classic ULA checkerboard.
3. Launch **`/SPECTRUM/DEMO2.SNA`** to test your custom demo.
4. Open **Settings and tools → SD apps → NEXLOAD.BIN**. Launch `BANKTEST.NEX` and confirm all 19 rows. Try `LAYER2.NEX`, `DMADEMO.NEX` and `SIMPLEL2.NEX` with verification enabled and disabled.
