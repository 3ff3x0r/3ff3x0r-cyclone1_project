# Verification Evidence Matrix (`3ff3x0r/3ff3x0r-cyclone1_project`)

> **Policy (Lock T6):** `Simulated`, `Pre-Synth Proxy (Yosys)`, `Digital-Twin Emulated`, `Quartus Fitted`, and `Board Tested` are strictly independent columns. Cloud simulation and Digital Twin runs never populate `Quartus Fitted` or `Board Tested`.

## Latest Cloud Verification Snapshot (`2026-12-01` · `auto-ciclone` @ `d117693f`)

- **Environment:** Colab Pro CPU (2 vCPU Intel Xeon 2.20 GHz, `Verilator 5.020`, `GHDL 4.1.0`, `Yosys 0.33`, `g++ 13.3.0`, pinned `vendor/ZX_Spectrum-128K_MIST/T80` @ `9713924` / `0e89c18`).

| Subsystem / Suite | Simulated | Pre-Synth Proxy (Yosys) | Digital-Twin Emulated | Quartus Fitted | Board Tested | Notes |
|---|---|---|---|---|---|---|
| **Full System · `sim/digital_twin/tb_trhmsx_twin.cpp` (`spectrum_top` + `T80`)** | N/A | N/A | **PASS** (`1M cycles` in `1.87s`, `0.536 MHz` eff. `clk_sys`; `1,495` refreshes, `0` violations, `vga_hash=a3f23bc5c6bbb1c3`, `15` checkpoints; `3/3` injected SDRAM/skew/DQ canaries caught) | Pending (Windows XP drop) | Pending (TRHMSX bench) | Cold build: GHDL `0.46s`, Verilator C++20 `40.68s`. Full 50 Hz PAL frame in `~3.2s` vs `>2m34s` in `vvp`. |
| **Ticket A · `boards/trhmsx_v151/sim_bringup_tb.v`** | **PASS** (`5.57s`) | N/A | Covered via `spectrum_top` VGA/sync twin | Pending (Windows XP drop) | Pending (TRHMSX bench) | VGA bars, sync/frame timing, reset, idle pads verified. |
| **Ticket B · `rtl/memory/tb/mem_subsystem_tb.v`** | **PASS** (`11.13s`) | Pending | **PASS** (`sdram_skew -500ps`: `0` timing/refresh/alias violations) | Pending (Windows XP drop) | Pending (TRHMSX bench) | `15,095` writes, `2,825` reads, `254` refreshes verified in unit TB. |
| **Ticket C · `rtl/core/tb/run_checks.sh`** | **PARTIAL** (`1.81s`) | **FAIL** (`#5`: GHDL 4.1.0 -> Yosys 0.33) | **PASS** (sanitized `T80` netlist compiled & stepped 1M cycles) | Pending (Windows XP drop) | Pending (TRHMSX bench) | Root cause of `#5` confirmed: GHDL 4.1.0 emits `u0_\reg ` + `do` + duplicate `alu_q`; sanitized cleanly in `sim/digital_twin/run_twin.py`. |
| **Ticket D · `rtl/video/tb/video_subsystem_tb.v`** | **TIMEOUT (>25s)** | Pending | **PASS** (`362` HS edges, `1` VS edge, deterministic FNV-1a raster hash) | Pending (Windows XP drop) | Pending (TRHMSX bench) | Fast under compiled Verilator C++20 twin. |
| **Ticket E · `rtl/storage/tb/{sd_spi_reader,boot_sd_bridge}_tb.v`** | **PASS** (`0.75s` / `<1s`) | Pending | Covered via `spectrum_top` | Pending (Windows XP drop) | Pending (TRHMSX bench) | Open bug `#4`: Verilator 5.020 `BLKSEQ` at `sd_spi_reader.v:126,128`. |
| **Ticket F · `rtl/io/tb/run_checks.sh` & `audio_subsystem_tb.v`** | **PASS** (`17.16s` / `0.54s`) | **PASS** (zero loops/latches/RAM) | **PASS** (`hostile_io` PS/2 glitch + dual DE-9 corner: `0` violations) | Pending (Windows XP drop) | Pending (TRHMSX bench) | PS/2, dual joysticks, AY-3-8912 tones/noise/envelopes/DAC/MIC/EAR verified. |
| **Ticket G · `rtl/media/tb/run_checks.sh`** | **TIMEOUT (>25s)** | Pending | Integrated in `spectrum_top` twin | Pending (Windows XP drop) | Pending (TRHMSX bench) | `tap_player.vvp` exceeded `2m34s` in interpreted `vvp`. |
| **Top · `rtl/top/tb/run_checks.sh`** | **FAIL (lint `#4`)** (`1.50s`) | Pending | **PASS** (`mem_ready=1`, `clocks_ready=1`, `cpu_mem_deadline_miss=0`) | Pending (Windows XP drop) | Pending (TRHMSX bench) | Unit script blocked only by `#4` (`sd_spi_reader.v:126,128`). |
