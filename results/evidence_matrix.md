# Verification Evidence Matrix (`3ff3x0r/3ff3x0r-cyclone1_project`)

> **Policy (Lock T6):** `Simulated`, `Pre-Synth Proxy (Yosys)`, `Digital-Twin Emulated`, `Quartus Fitted`, and `Board Tested` are strictly independent columns. Cloud simulation runs never populate `Quartus Fitted` or `Board Tested`.

## Latest Cloud Verification Snapshot (`2026-12-01` · `auto-ciclone` @ `13a91c81`)

- **Environment:** Colab Pro CPU (`Verilator 5.020`, `GHDL 4.1.0`, `Yosys 0.33`, `g++ 13.3.0`, pinned `vendor/ZX_Spectrum-128K_MIST/T80` @ `9713924` / `0e89c18`).

| Subsystem / Suite | Simulated | Pre-Synth Proxy (Yosys) | Digital-Twin Emulated | Quartus Fitted | Board Tested | Notes |
|---|---|---|---|---|---|---|
| **Ticket A · `boards/trhmsx_v151/sim_bringup_tb.v`** | **PASS** (`5.57s`) | N/A | Pending (`S0.5`) | Pending (Windows XP drop) | Pending (TRHMSX bench) | VGA bars, sync/frame timing, reset, idle pads verified. |
| **Ticket B · `rtl/memory/tb/mem_subsystem_tb.v`** | **PASS** (`11.13s`) | Pending | Pending (`S0.5`) | Pending (Windows XP drop) | Pending (TRHMSX bench) | `15,095` writes, `2,825` reads, `254` refreshes verified. |
| **Ticket C · `rtl/core/tb/run_checks.sh`** | **PARTIAL** (`1.81s`) | **FAIL** (GHDL 4.1.0 -> Yosys 0.33 parser) | Pending (`S0.5`) | Pending (Windows XP drop) | Pending (TRHMSX bench) | Native T80 trace, `32,768`-case block-I/O parity, and Verilog-2001 lint PASSED; Yosys 0.33 failed parsing GHDL 4.1.0 `--out=verilog` (`unexpected TOK_ID`). |
| **Ticket D · `rtl/video/tb/video_subsystem_tb.v`** | **TIMEOUT (>25s)** | Pending | Pending (`S0.5`) | Pending (Windows XP drop) | Pending (TRHMSX bench) | Slow under interpreted `vvp`; target for Verilator Digital Twin (`S0.5`). |
| **Ticket E · `rtl/storage/tb/sd_spi_reader_tb.v` & `boot_sd_bridge_tb.v`** | **PASS** (`0.75s` / `<1s`) | Pending | Pending (`S0.5`) | Pending (Windows XP drop) | Pending (TRHMSX bench) | SDHC/SDSC/CRC/timeout/remount & 512-byte bridge handoff passed. Note: Verilator 5.020 flags `BLKSEQ` at `sd_spi_reader.v:126,128`. |
| **Ticket F · `rtl/io/tb/run_checks.sh` & `audio_subsystem_tb.v`** | **PASS** (`17.16s` / `0.54s`) | **PASS** (zero loops/latches/RAM) | Pending (`S0.5`) | Pending (Windows XP drop) | Pending (TRHMSX bench) | PS/2, dual joysticks, AY-3-8912 tones/noise/envelopes/DAC/MIC/EAR verified. |
| **Ticket G · `rtl/media/tb/run_checks.sh`** | **TIMEOUT (>25s)** | Pending | Pending (`S0.5`) | Pending (Windows XP drop) | Pending (TRHMSX bench) | `tap_player.vvp` exceeded `2m34s` in interpreted `vvp`; target for Verilator Digital Twin (`S0.5`). |
| **Top · `rtl/top/tb/run_checks.sh`** | **FAIL (lint)** (`1.50s`) | Pending | Pending (`S0.5`) | Pending (Windows XP drop) | Pending (TRHMSX bench) | Blocked by 2 Verilator 5.020 `BLKSEQ` warnings in `rtl/storage/sd_spi_reader.v:126,128`. |
