# AGENTS.md — TRHMSX ZX Spectrum Port (Cyclone I / EP1C12)

Read `where_we_are.md`, `docs/ROADMAP.md`, and `docs/contracts/interfaces.md` before changing subsystems.

## Current branch fit (`b617e28`, `v0.13.0` on `main` — Tier 1 complete & hardware confirmed)
- **Board / FPGA:** TRHMSX v1.51 (`EP1C12Q240C8N`: **12,060 LEs, 52 M4Ks, 1 ASMI, 2 PLLs**, 21.47727 MHz xtal, `MT48LC16M16A2TG` x16 SDRAM — stay inside the verified lower **4 MiB** byte window, `EPCS4` via Active Serial J8).
- **Current Fit (`b617e28`):** **`10,260 / 12,060` LEs (85%, `1,800` free)**, **`51 / 52` M4Ks (98%, `1` free)**, `1/1` ASMI, `1/2` PLLs.
  - **TimeQuest (0 unconstrained clocks):** `clk[0]` (85.909 MHz) **`+0.403 ns` WNS / `0.000 ns` TNS**, `clk[1]` (42.955 MHz) **`+1.392 ns` WNS**, `extclk[0]` `+4.357 ns`, hold `+0.822 ns`.
- **Implemented:** 9 classic machines, FAT16/32 stage-1 `boot.hex` + stage-2 `MENU.BIN` + `/APPS/{FLASH,SAVEMGR,WIFICFG,NEXLOAD}.BIN`, `.SNA`/`.Z80`/`.TAP`/`.TRD`, `F8` NMI save states, `F11` 7.16 MHz 2× Turbo, ESP8266 Next UART (`133Bh–153Bh`), ULAplus (`BF3Bh`/`FF3Bh`), TurboSound (2×AY) + SpecDrum/Covox DAC (`DFh`/`FBh`), **20 Z80N opcodes** (incl. `NEXTREG ED 91/92`), **NextREG `0x50–0x57` 8 KiB MMU (1 MiB RAM)**, **Z80-DMA (`6Bh`/`0Bh`)**, **DivMMC + esxDOS (`E3h`/`E7h`/`EBh` + `Ctrl+F8` NMI)**, **Layer 2 (`256×192×8bpp`)**, **128 independent sprites**, **40×32 Next tilemap**, **raster line IRQs (`0x22/0x23`) + active line readback (`0x1E/0x1F`) + fallback (`0x4A`) + clip windows (`0x18–0x1C`)**, and **gamma ~2.2 LUT (`video_scandoubler.v`) + linear `up_b3`**.
- **NEXLOAD 1.0:** [SD app, BANKTEST v3 and Layer 2 demos](firmware/apps/nexload/README.md).
- **Next steps:** **Tier 2** — Stage-0 `boot_rom` (`+6–7` M4Ks) + fold `ulaplus_pal` into `screen_scanline.v` (`+1` M4K) → **Copper (`0x60–0x63`)** + **9-bit custom palettes (`0x40–0x44`)** → **14 MHz Turbo**.

## Non-Negotiable Rules
1. **Quartus II 11.0 SP1 compatibility:** Pure Verilog-2001 (`-g2001`) + VHDL-93 (`--std=93`). Avoid SV-only constructs (`.*`, SV array resets, multidimensional inferred RAMs). Zero combinational loops, zero latches, zero unconstrained clocks, positive WNS & `0.000 ns` TNS required before release.
2. **Never modify `vendor/`** (read-only pinned donors) or untracked `rep2txt.py`. Never commit copyrighted ROMs or credentials. Keep `docs/THIRD_PARTY_NOTICES.txt` accurate.
3. **Electrical safety:** Keep cartridge slots (`J13`/`J16`) idle/parked; keep `cyclone_asmiblock` strictly gated to `boot_overlay == 1`.
4. **Keep existing features** while LEs remain (`2,745` free); only trim redundancies if LEs actually run short.
5. **Docs:** When updating `README.md`, `docs/ROADMAP.md`, `where_we_are.md`, `results/ep1c12-timing.md`, remove outdated status text but **never** erase historical journey/milestone rows.

## Verified 4 MiB SDRAM Byte Map
- `0x000000–0x01FFFF` (128 KiB): Active guest RAM (MMU pages `0..15`; Bank 5 `0x014000`, Bank 7 `0x01C000`)
- `0x020000–0x02FFFF` (64 KiB): Active guest ROM slots 0–3 (`0x030000–0x03FFFF` staging)
- `0x040000–0x05FFFF` (128 KiB): Loader workspace + persistent `MenuState` (`0x050000`)
- `0x060000–0x0FFFFF` (640 KiB): Mounted `.TRD` (`0x060000+`) or `.TAP` (`0x080000+`, mutually exclusive)
- `0x100000–0x27FFFF` (1.5 MiB): SDRAM quick-save slots (`SAVEMGR.BIN`) & staging
- `0x280000–0x2BFFFF` (256 KiB): DivMMC (`0x280000` 8 KiB `ESXMMC.ROM`, `0x2A0000` 128 KiB RAM)
- `0x2C0000–0x2D7FFF` (96 KiB): Layer 2 double-buffered VRAM (MMU pages `16..27`)
- `0x2D8000–0x2DFFFF` (32 KiB): Gap outside the Next MMU map
- `0x2E0000–0x3A7FFF` (800 KiB): Extended Next 8 KiB MMU RAM (pages `28..127`, total 1 MiB)
- `0x3A8000–0x3FFFFF` (352 KiB): Free inside 4 MiB window

## Local Linux Toolchain & Mandatory Checks
- **Z80 tools:** `sdcc 4.6.0` in `/tmp/trh-tools/usr/bin`, `superzazu/z80` in `/tmp/trh-tools/z80`.
- **Build `MENU.BIN`:** `PATH="/tmp/trh-tools/usr/bin:$PATH" python3 firmware/menu/build_menu.py`
- **RTL & firmware checks (run before every Quartus build):**
  ```bash
  ./rtl/core/tb/run_checks.sh      # GHDL donor-equivalence, Verilator, Yosys, ULA, core_sdram_tb
  ./rtl/top/tb/run_checks.sh       # Full-top lint, Yosys (0 loops/latches), all Phase 1–5 TBs, sd_boot_tk90x_tb
  Z80_DIR=/tmp/trh-tools/z80 PATH="/tmp/trh-tools/usr/bin:$PATH" python3 tests/menu/app/run.py
  ```
- **TB gotcha:** `sdram_x16_model` needs `.ROW_BITS(11)` and `reg [20:0] waddr = addr[21:1]` for addresses `>= 0x200000`.

## Windows XP Build, Flash & SD Pipeline (`192.168.1.5`)
- **Package on Linux:** `python3 boards/trhmsx_v151/package_menu.py /tmp/pkg-<rev>` → creates `/tmp/pkg-<rev>/ep1c12-menu-<rev>.zip`. Unzip to `/tmp/ep1c12-menu-<rev>` and upload via SMB NT1:
  ```bash
  smbclient //192.168.1.5/SharedDocs -N --timeout=20 \
    '--option=client min protocol=NT1' '--option=client max protocol=NT1' \
    -c "prompt OFF; recurse ON; mput ep1c12-menu-<rev>"
  ```
- **SSH to XP (`remote@192.168.1.5`, legacy crypto; ask user or use local `/tmp/xp_askpass.sh`):**
  ```bash
  DISPLAY=:0 SSH_ASKPASS=/tmp/xp_askpass.sh SSH_ASKPASS_REQUIRE=force ssh \
    -o StrictHostKeyChecking=no -o KexAlgorithms=+diffie-hellman-group14-sha1 -o HostKeyAlgorithms=+ssh-rsa \
    remote@192.168.1.5 '<cmd>'
  ```
- **Compile (~10–11 min):** `cd /d "C:\Documents and Settings\All Users\Documents\ep1c12-menu-<rev>" && echo. | build-xp.cmd`
  - Give the user a simple 1-line remark on LEs/WNS after each compile.
  - Pull `.pof` + `trhmsx_spectrum.{fit.summary,sta.rpt,fit.rpt}` via `smbclient` into `../xp-quartus-reports/<rev>/`.
- **POF → PLD:** `python3 scripts/pof2pld.py <in.pof> <out.pld>` (OCM `PLDFLASH.COM` compatible).
- **Flash EPCS4 (~15 s, when user confirms USB-Blaster is plugged in):**
  `C:\altera\11.0sp1\quartus\bin\quartus_pgm.exe -c USB-Blaster -m AS -o "PV;C:\Documents and Settings\All Users\Documents\ep1c12-menu-<rev>.pof"`
- **SD card on XP (`F:\`):** `F:\MENU.BIN`, `F:\APPS\{FLASH,SAVEMGR,WIFICFG,NEXLOAD}.BIN`, `F:\CORES\SPECxxx.{POF,PLD}`, `F:\SPECTRUM\*.SNA`.

## EP1C12 Timing Hygiene & Silicon Gotchas
- **85.909 MHz `clk[0]`:** Register control/grant/write strobes at subsystem boundaries (`dma_bus_grant_r`, `nr_write_en_r`, `dma_port_we_r`, `boot_loader_regs`, `spectrum_io` selects). Precompute address translation tables on write (e.g., `mmu_base0..7`) rather than adding comparators/adders on the memory path. Never gate high-fanout `rst_n` into synchronous datapaths.
- **`sdram_x16.v`:** Keep `sdram_dqm <= 2'b00` during BOTH `ACCESS` and `if (read_pending)` on reads so physical Micron SDRAM unmasks both lanes for 16-bit `rdata16` (Layer 2).
- **ULA scanline cache:** Prefetch both screens, forward committed writes, drain outstanding reads on quiesce and keep the ULA latency-independent. Keep the old mirror as a test oracle. See `docs/contracts/interfaces.md`.
