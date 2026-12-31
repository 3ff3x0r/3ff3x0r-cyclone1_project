# Phase 3 & 3.5 Implementation Status (Complete & Hardware-Confirmed)

Branch: `feature/phase3-spi-flash-savestate` / `feature/phase3c-savestates`  
Latest Fitted Revision: `98f91d7` (`v0.4.0` · **6,834 LEs (57%)**, **37 M4Ks (71%)**, **1/1 ASMI**, **`+0.141 ns` WNS / `0.000 ns` TNS**, `0` unconstrained clocks)  
Release: [`spectrum-v0.4.0-98f91d7`](https://github.com/3ff3x0r/3ff3x0r-cyclone1_project/releases/tag/spectrum-v0.4.0-98f91d7)

> **Status:** All three Phase 3 integration steps (A: `epcs_asmi_bridge` + `/APPS/FLASH.BIN`, B: `raw_spi_master` + `CMD24` SD writes, C: `F8` NMI freeze + `F4h–F7h` readback + `/APPS/SAVEMGR.BIN`) **plus** Phase 3.5 (`v0.4.0`: fast `F8h` hardware EPCS4 SPI + `.PLD`, full-speed Turbo menu, live `F11` turbo + TAP auto-normal, `F9h`/`FAh` version, direct `F8` resume, and `FBh`/`FCh` full 6-input custom Joy 1 remapper) are **integrated, timing-closed, and confirmed on physical TRHMSX hardware**. See [`docs/ROADMAP.md`](ROADMAP.md) and [`results/ep1c12-timing.md`](../results/ep1c12-timing.md) for current baseline and Phase 4 plans. The historical integration blueprint is retained below for reference.

---

## 1. Completed Deliverables & Measured Yosys Resource Counts

All new RTL modules are strict Verilog-2001 (`--language 1364-2001`), pass `verilator --lint-only -Wall`, pass Yosys structural checks (**0 combinational loops, 0 latches, 0 M4Ks**), and pass Icarus Verilog unit testbenches.

| Phase | Module / Artifact | Yosys `synth -lut 4` Cells | Est. Cyclone I LEs | M4Ks | Verification |
| --- | --- | --- | ---: | ---: | --- |
| **3.1** | [`rtl/storage/raw_spi_master.v`](../rtl/storage/raw_spi_master.v) | **40 LUT4s, 32 FFs** (`72` cells total) | ~45–55 LEs | `0` | [`raw_spi_master_tb.v`](../rtl/storage/tb/raw_spi_master_tb.v) PASS |
| **3.2** | [`rtl/storage/epcs_asmi_bridge.v`](../rtl/storage/epcs_asmi_bridge.v) | **19 LUT4s, 6 FFs** + `1 cyclone_asmiblock` | ~19–22 LEs | `0` | [`epcs_asmi_bridge_tb.v`](../rtl/storage/tb/epcs_asmi_bridge_tb.v) PASS |
| **3.2** | [`firmware/apps/flash/FLASH.BIN`](../firmware/apps/flash/FLASH.BIN) | `12,731 / 36,864` B (RAM `E200–EC61`, CRC16 `258C`) | `0` (on-SD app) | `0` | [`test_flash.py`](../firmware/apps/flash/test_flash.py) 4/4 Z80 E2E PASS |
| **3.3** | NMI + Readback Latches *(blueprint below)* | Est. ~55–70 LUT4s, ~16 FFs | ~55–70 LEs | `0` | Spec & integration plan ready |

**Projected net FPGA delta once Phase 3.1 replaces `sd_spi_reader` (596 LEs) + `boot_sd_bridge` (83 LEs, 1 M4K):**
- **Logic Elements:** `-679` (removed) `+ ~55` (`raw_spi_master` + I/O glue) `+ ~22` (`epcs_asmi_bridge`) `+ ~65` (Phase 3.3 NMI/readback) = **`-537 LEs` net savings!**
- **M4K Blocks:** `-1` (`boot_sd_bridge` sector buffer) `+ 0..1` (optional +512 B `boot.hex` expansion if software SD init exceeds current 4 KiB budget) = **`0` to `-1` M4K net**.

---

## 2. Proposed Boot-Overlay & Save-State I/O Port Map

All new boot-mode ports extend the existing `boot_loader_regs` map (`D6h–DEh`, `E0h–F0h`) and decode strictly on `boot_bus_addr[7:0]` only when `boot_overlay == 1` (except `F4h–F7h`, which are also readable during `nmi_overlay == 1`, and future guest DivMMC ports `E7h`/`EBh`).

| Port | Access | Owner / Gate | Bit Layout & Semantics |
| --- | --- | --- | --- |
| **`F1h`** | R/W | `epcs_asmi_bridge` (`boot_overlay == 1` ONLY) | **Write:** `[0]=ASDO` (`sdoin`), `[1]=DCLK` (`dclkin`), `[2]=nCSO` (`scein`, `0`=sel), `[3]=OE_EN` (`1` -> `oe=0` drive; `0` -> `oe=1` Hi-Z & parks `nCSO=1, DCLK=0, ASDO=1`).<br>**Read:** `{3'b000, asdo_r, oe_en_r, ncso_r, dclk_r, data0_sync}` (2-FF synced `DATA0` on bit 0). |
| **`F2h`** | R/W | `raw_spi_master` (`boot_overlay == 1`) | **Write:** `[0]=cs_n` (`0`=selected, `1`=deselected), `[1]=fast_clk` (`0`=397.7 kHz init, `1`=21.48 MHz transfer). Ignored while `busy` or `quiesce`.<br>**Read:** `{5'b00000, fast_clk_reg, cs_n_reg, busy}`. |
| **`F3h`** | R/W | `raw_spi_master` (`boot_overlay == 1`) | **Write:** Starts full-duplex 8-bit Mode-0 transfer of `wdata`.<br>**Read:** Returns last received `rx_data` byte. |
| **`F4h`** | R | Phase 3.3 readback (`boot_overlay \|\| nmi_overlay`) | `{2'b00, snap_7ffd[5:0]}` — preserved `7FFDh` paging latch from `spectrum_mmu`. |
| **`F5h`** | R | Phase 3.3 readback (`boot_overlay \|\| nmi_overlay`) | `{4'b0000, snap_1ffd[3:0]}` — preserved `1FFDh` +2A/+3 paging latch from `spectrum_mmu`. |
| **`F6h`** | R | Phase 3.3 readback (`boot_overlay \|\| nmi_overlay`) | `{snap_im[1:0], snap_ay_valid, snap_mic, snap_beeper, snap_border[2:0]}`. |
| **`F7h`** | R/W | Phase 3.3 readback (`boot_overlay \|\| nmi_overlay`) | **Write:** `[3:0]=ay_idx` (`0..15`), `[4]=sel_mode` (`1` reads `ay_selected[3:0]`, `0` reads `ay_regs[ay_idx]`).<br>**Read:** Returns non-destructive shadow of selected AY register or `ay_selected`. |
| **`E7h` / `EBh`** | R/W | *Phase 5 DivMMC* (`!boot_overlay && divmmc_en`) | Reuses the exact same `raw_spi_master` instance: `E7h` drives `ctrl_cs_n` (`ctrl_fast_clk=1`); `EBh` writes `tx_data` or reads `rx_data` while triggering `0xFF` shift. |

### Safety Guarantees on `epcs_asmi_bridge` (`F1h`)
- Guest Spectrum code (`boot_overlay == 0`) cannot read or write `F1h` (`boot_bus_ready = 0`, `boot_bus_rdata = 8'hff`).
- Dropping `boot_overlay` combinationally forces `cyclone_asmiblock.oe = 1'b1` (Hi-Z), `scein = 1'b1`, `dclkin = 1'b0`, `sdoin = 1'b1` on the exact same cycle, and clears all internal control flip-flops on the next `clk_sys` edge.
- In `/APPS/FLASH.BIN`, the full 512 KiB image (`.POF` packet `tag=2` `"EPCS4"` + `tag=17` 12-byte offset or raw `.RPD`, auto-detecting Cyclone I `6A D6 FF 7F` LSB-first vs `56 6B FF FE` MSB-first) is normalized to MSB-first wire bytes, staged to SDRAM `0x080000–0x0FFFFF`, and CRC-16 readback verified **before** prompting `'Y'` or erasing any sector.

---

## 3. Phase 3.3 — Save / Load State RTL Readback & NMI Hook Spec

### 3.1 Minimal RTL Additions (~55–70 LEs, 0 M4Ks)

1. **Expose `NMI_n` and `IMode` from `T80pa` (`rtl/core/spectrum_cpu.vhd` + `cpu_clock_bridge.v`):**
   - Replace the tied `NMI_n => '1'` in `spectrum_cpu.vhd` with an input port `nmi_n`, and expose T80's 2-bit interrupt mode `im_mode` (already present in `T80.vhd` `IMode` / `REG`).
   - Add a 1-bit `nmi_key` edge pulse from `input_subsystem.v` (e.g., `F8`, suppressed from the Spectrum keyboard matrix just like `F9–F12`).
2. **`nmi_overlay` Latch in `rtl/core/core_subsystem.v` (mirrors proven Phase 2 `snap_overlay`):**
   - On `nmi_key` pulse while `guest_on && !snap_overlay && !nmi_overlay`: set `nmi_armed <= 1'b1` and assert `nmi_n = 1'b0` until the CPU performs an `M1` opcode fetch at `16'h0066`.
   - On that `M1` fetch at `16'h0066`: clear `nmi_armed`, set `nmi_overlay <= 1'b1`, and redirect `0x0000..0x00FF` reads to SDRAM **`0x04A100..0x04A1FF`** (256-byte NMI capture stub pre-loaded by `MENU.BIN` at boot — 0 M4Ks!).
   - Also freeze `page_7ffd`, `page_1ffd`, `border`, `mic_bit`, `beeper_bit`, `im_mode`, and AY shadow registers into snapshot latches (or hold them across `nmi_overlay -> boot_overlay` transition until the next guest commit/reset).
   - Writing to a dedicated NMI-exit port (e.g. `OUT (0xF6), A` while `nmi_overlay == 1`) signals `boot_orchestrator` to enter `boot_overlay == 1` with **`guest_ram_preserve = 1`** (quiesces CPU/media cleanly without clearing SDRAM `0x000000..0x01FFFF` or destroying the latched `F4h–F7h` snapshot state!).
3. **Non-Destructive Readback Mirrors:**
   - `spectrum_mmu.v`: add `output wire [5:0] dbg_page_7ffd` and `output wire [3:0] dbg_page_1ffd` (0 extra FFs; wires directly from existing `page_7ffd` / `page_1ffd` registers, latched into `snap_7ffd`/`snap_1ffd` on NMI entry before `guest_reset_n` clears MMU).
   - `spectrum_io.v`: already outputs `border[2:0]`, `mic_bit`, `beeper_bit`; latch on NMI entry.
   - `ay_3_8912.v`: add read-only debug port `input [3:0] dbg_reg_addr`, `output [7:0] dbg_reg_data`, `output [3:0] dbg_selected`, `output dbg_selected_valid`. Keep `ay_3_8912` register file live during `boot_overlay` if `nmi_frozen` is high (only clear on cold `rst_n` or explicit guest launch `boot_publish`), OR latch on demand — holding `ay_3_8912` registers while `nmi_frozen=1` costs **0 extra FFs** (just 16:1 mux = ~25 LUTs)!

### 3.2 NMI Capture Stub (`0x04A100`, mapped at `0x0066` when `nmi_overlay == 1`)

1. The Z80 automatically pushes pre-NMI `PC` onto the guest stack (`SP-2`, `SP-1`) and jumps to `0x0066` with `IFF1=0` (`IFF2` holds pre-NMI `IFF1`).
2. Stub at `0x0066` (using SDRAM DMA ports `D6h–D9h` OR a tiny 32-byte scratch window at `0x00E0..0x00FF` mapped to SDRAM `0x04A1E0..0x04A1FF` so **zero guest RAM bytes are clobbered**!):
   - Save `AF`, `LD A, I` (captures `I` and `IFF2` in P/V flag via `PUSH AF` or conditional jump), `LD A, R` (adjusting for stub M1 count), `BC, DE, HL, IX, IY`, `EX AF,AF' / EXX` shadow regs, `SP` (after popping saved `PC` off guest stack without modifying guest RAM!).
   - Read `F4h` (`7FFDh`), `F5h` (`1FFDh`), `F6h` (`IM`/`border`), and `F7h` (`AY R0..R15` + `selected`).
   - Trigger `boot_overlay` entry into `/APPS/SAVEMGR.BIN` (or `MENU.BIN` quick-save overlay).
3. **Instant Restore:** Reuses Phase 2's **already-working** `snap_overlay` restore stub (`0x04A000..0x04A0FF`, drops atomically on reading `0x00FD`)!
4. **SDRAM Quick-Save Slots & SD Persistence:**
   - **SDRAM Slots (`0x100000–0x3FFFFF`):** 16 slots × `192 KiB` (`0x030000` stride): `128 KiB` guest RAM + `256 B` CPU/MMU/AY/border header + CRC-16. Instant (< 50 ms) save/load while powered on.
   - **SD Persistence (`CMD24` via `raw_spi_master`):** `/APPS/SAVEMGR.BIN` writes/reads pre-allocated `.SNA` files (`SAVE01.SNA`–`SAVE08.SNA`) by resolving the existing FAT cluster chain in `fat.c` and issuing `CMD24` single-block writes directly to each sector LBA (no FAT free-cluster allocation needed on Z80).

---

## 4. Exact Integration Steps into `spectrum_top.v` (Post Phase 1+2 Bench Sign-Off)

Follow these ordered steps so Quartus II 11.0 SP1 85.909 MHz timing stays closed after each increment:

### Step A — Wire `epcs_asmi_bridge` (Immediate, Lowest Risk, +~22 LEs)
1. In [`rtl/top/boot_bus_adapter.v`](../rtl/top/boot_bus_adapter.v):
   - Add inputs `epcs_ready` and `epcs_rdata [7:0]`.
   - Decode `wire is_epcs_io = is_io && (boot_bus_addr[7:0] == 8'hf1);` and route `epcs_ready`/`epcs_rdata` in the `is_io` mux.
2. In [`rtl/top/spectrum_top.v`](../rtl/top/spectrum_top.v):
   - Add parameter `parameter [0:0] EPCS_SIM_MODEL = 1'b0`.
   - Instantiate `epcs_asmi_bridge #(.SIM_MODEL(EPCS_SIM_MODEL), .PORT_ADDR(8'hf1))` wired to `clk_sys`, `rst_n`, `boot_overlay`, and `boot_bus_*`.
   - Tie `sim_data0` to `1'b1` when `EPCS_SIM_MODEL == 1'b0` (and leave `sim_*` outputs unconnected or exposed for top-level simulation).
3. In `boards/trhmsx_v151/trhmsx_spectrum.qsf`:
   - Add `rtl/storage/epcs_asmi_bridge.v`.
   - Verify `set_global_assignment -name CYCLONE_RESERVE_NCEO_AFTER_CONFIGURATION "USE AS REGULAR IO"` / Active Serial configuration mode settings allow `cyclone_asmiblock` (Quartus II 11.0 SP1 automatically binds `cyclone_asmiblock` to dedicated `DCLK`/`nCSO`/`ASDO`/`DATA0` pins with zero `.qsf` pin assignments needed).
4. Copy `firmware/apps/flash/FLASH.BIN` to `/APPS/FLASH.BIN` on SD card.
5. **Bench validation:** Run `/APPS/FLASH.BIN` on TRHMSX; confirm Silicon ID reads `0x12`, test read-only staging + cancel, then test full round-trip `.pof` flash with J8 USB Blaster ready as recovery fallback.

### Step B — Swap `sd_spi_reader` + `boot_sd_bridge` for `raw_spi_master` (-537 LEs)
1. Add a thin `boot_spi_io` decode (~15 LEs) for ports `F2h`/`F3h` wrapping `raw_spi_master` (and routing `media_quiesce` -> `quiesce`, `idle` -> `boot_media_idle`).
2. Update `firmware/menu/fat.c` and `firmware/menu/boot.c` with software SD init (`CMD0/CMD8/ACMD41/CMD58/CMD16`), `CMD17` read, and `CMD24` write over `F2h`/`F3h`. (If `boot.hex` exceeds 4,096 B, bump `boot_bus_adapter.v` ROM to 4,608 B using the 1 M4K freed by removing `boot_sd_bridge.v` — net 0 M4Ks!)
3. Remove `sd_spi_reader.v` and `boot_sd_bridge.v` from `spectrum_top.v` and `.qsf`.
4. Verify all automated suites + Quartus 85.909 MHz timing closure.

### Step C — Wire Phase 3.3 NMI & Readback Latches + `/APPS/SAVEMGR.BIN` (+~65 LEs)
1. Wire `nmi_n` and `im_mode` through `spectrum_cpu.vhd` / `cpu_clock_bridge.v` / `core_subsystem.v`.
2. Add `nmi_overlay` (`0x0000–0x00FF` -> `0x04A100–0x04A1FF`) and `F4h–F7h` readback latches across `spectrum_mmu.v`, `spectrum_io.v`, `ay_3_8912.v`, and `boot_bus_adapter.v`.
3. Add `guest_ram_preserve` path in `boot_orchestrator.v` for NMI return to menu.
4. Build and test `/APPS/SAVEMGR.BIN` with SDRAM quick-save slots (`0x100000+`) and `CMD24` `.SNA` persistence.

---

## 5. Reproducing All Phase 3 Verification Locally

```bash
# Phase 3.1 + 3.2 RTL lint, Yosys 0-loop/0-latch checks, and Icarus Verilog TBs
bash rtl/storage/tb/run_phase3_checks.sh

# Build standalone /APPS/FLASH.BIN (requires SDCC in /tmp/trh-tools/usr/bin or PATH)
python3 firmware/apps/flash/build_flash.py

# End-to-end Z80 simulation of MENU.BIN -> /APPS/FLASH.BIN -> behavioral EPCS4 -> MENU.BIN
python3 firmware/apps/flash/test_flash.py
```
