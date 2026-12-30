# TRHMSX v1.51 timing results

Target EP1C12Q240C8. Fits use Quartus II 11.0 SP1 Web Edition and the 85.909 MHz fabric clock.

| Build | Simulated | Quartus fitted | Board tested |
| --- | --- | --- | --- |
| November 29 raw-SD baseline | The local `e265940` source passes the raw-SD boot test. The XP report identifies the internal loader and boot raster. Its exact source revision is unverified. | 6,179 LEs, 38 M4Ks. Fabric setup WNS −3.334 ns, TNS −500.248 ns. Worst hold slack +0.822 ns. | Pending |
| `3df2ac8` registered video stream | VGA pixels, diagnostics, sync and reset pass with both scan clocks. Integrated raw-SD boot and TAP tests pass at both CPU clock alignments. | 6,188 LEs, 38 M4Ks. Fabric setup WNS −2.499 ns, TNS −461.085 ns. Worst hold slack +0.822 ns. The worst setup path now ends in the AY envelope counter. | Pending |
| `3fa71dc` registered AY commands | T80-to-AY and input regressions pass at both CPU clock alignments. Phase and deadline logic is combinationally equivalent to `3df2ac8`. Core SDRAM stress, TAP integration and raw-SD boot pass. | 6,204 LEs, 38 M4Ks. Fabric setup WNS −2.078 ns, TNS −168.207 ns. Worst hold slack +0.822 ns. The worst paths now end in the border, paging and SDRAM request registers. | Pending |
| `5d0db9c` guest I/O and SDRAM dispatch | Raw-SD boot, TAP integration, port I/O and both SDRAM geometries pass. All six timing profiles match the prior CPU bus traces and deadline margins at both clock alignments. Arbiter acceptance, issued payload, response routing and idle status are equivalent to `3fa71dc`. | 6,196 LEs, 38 M4Ks. Fabric setup WNS −1.712 ns, TNS −44.230 ns. Worst hold slack +0.822 ns. Worst setup paths now reach the ASIC bus and CPU phase request registers. | Pending |
| `6af431f` ASIC bus and CPU phase capture | Raw-SD boot, TAP integration, AY and warm reset pass. All six timing profiles match the prior CPU bus traces and deadline margins at both clock alignments. Formal checks match the ASIC bus readback and CPU data selection to `5d0db9c`. | 6,197 LEs, 38 M4Ks. Fabric setup WNS −1.209 ns, TNS −60.775 ns. Worst hold slack +0.822 ns. Worst setup paths now reach CPU phase control, SDRAM dispatch and screen forwarding. | Pending |
| `6e538de` predecoded T80 bus and screen capture | Raw-SD boot, TAP integration, video waveform and both SDRAM geometry tests pass. CPU traces and deadline margins match at both clock alignments for all six profiles. Bus busy, boot access and late read qualifications match for every raw strobe combination. | 6,197 LEs, 38 M4Ks. Fabric setup WNS −1.582 ns, TNS −86.487 ns. Worst hold slack +0.822 ns. All 100 listed failing paths end in the SDRAM request registers. The worst path runs from the CPU address through Beta ROM selection into the SDRAM capture enable. | Pending |
| `c8d6e25` SDRAM payload capture and ROM validity | Raw-SD boot, TAP, reset during SDRAM read and both memory geometries pass. CPU traces and deadline margins match across all six profiles and both alignments. Inductive equivalence passed for SDRAM commands, driven data, handshakes, read responses and committed writes. | 6,204 LEs, 38 M4Ks, one PLL. Fabric setup WNS +0.266 ns and TNS 0.000 ns. Worst hold slack +0.860 ns. Reported recovery, removal and minimum pulse width checks pass. | TK90X ROM boot confirmed by the board owner on 28 December 2026. |
| `40ce921` menu ports, FAT stage-1 ROM and Beta Disk | Full-system lint/Yosys/unit/integration, raw-SD boot, stage-1 FAT Z80 boot suite (`tests/menu/boot`), and full-top Pentagon Beta Disk (`tests/beta`) pass. | 7,206 LEs (60%), 38 M4Ks (73%), one PLL. Fabric setup WNS −1.509 ns, TNS −193.730 ns (`clk[1]` +2.266 ns, `extclk[0]` +4.355 ns, hold +0.822 ns, 0 unconstrained clocks). Worst paths run from combinational PS/2 `tap_rewind` and `cfg_timing_id` through `tap_player` into `select_loader`/`boot_loader_regs`/`core|read_data`, plus `cycle_done` on `ay_op` and `disk_we`. | Pending (blocked on timing closure) |

The archived baseline reports are `trhmsx_spectrum.fit.rpt` and `trhmsx_spectrum.sta.rpt`. The later fits have fitter reports, timing reports and build logs under `ep1c12-video-3df2ac8`, `ep1c12-ay-3fa71dc`, `ep1c12-fabric-5d0db9c`, `ep1c12-cpu-bus-6af431f`, `ep1c12-decode-6e538de` and `ep1c12-sdram-c8d6e25`. The last two have full setup path and unconstrained port reports.

## Timing-closed raw-SD build

Quartus assembled `ep1c12-sdram-c8d6e25.pof` for the EPCS4. Its SHA-256 is `03df9013bf535afb8258e2cc7f675673921bdbdc569579392776565d2ef6f32c`. The assembler report, pinout and flow report are archived with the same prefix.

TimeQuest reports zero unconstrained clocks. The unconstrained port report lists reset, joystick and PS/2 inputs, SD SPI, VGA, audio and the forwarded SDRAM clock pad. It lists no SDRAM data, address, bank, mask or command pads. Physical interface checks remain part of board bring-up.

## Physical boot on 28 December 2026

The board owner confirmed that the TK90X ROM booted with the `c8d6e25` EPCS4 image. The SD card contained a user-supplied 16 KiB TK90X ROM in raw sectors 1–32. The ROM was read back byte for byte before the test and has SHA-256 `f3892b4140901f8289b962f5e097cf330c6997260052baac351026639012beeb`.

The configured video profile is TK90X 60 Hz. Bench checks are pending for measured VGA refresh, keyboard, both joysticks, audio, and full lower-4-MiB SDRAM coverage. FAT selection and loading an SD-hosted TAP remain follow-on milestones.
