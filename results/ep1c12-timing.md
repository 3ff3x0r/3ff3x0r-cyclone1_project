# TRHMSX v1.51 timing results

Target EP1C12Q240C8. Fits use Quartus II 11.0 SP1 Web Edition and the 85.909 MHz fabric clock.

| Build | Simulated | Quartus fitted | Board tested |
| --- | --- | --- | --- |
| November 29 raw-SD baseline | The local `e265940` source passes the raw-SD boot test. The XP report identifies the internal loader and boot raster. Its exact source revision is unverified. | 6,179 LEs, 38 M4Ks. Fabric setup WNS −3.334 ns, TNS −500.248 ns. Worst hold slack +0.822 ns. | Pending |
| `3df2ac8` registered video stream | VGA pixels, diagnostics, sync and reset pass with both scan clocks. Integrated raw-SD boot and TAP tests pass at both CPU clock alignments. | 6,188 LEs, 38 M4Ks. Fabric setup WNS −2.499 ns, TNS −461.085 ns. Worst hold slack +0.822 ns. The worst setup path now ends in the AY envelope counter. | Pending |
| `3fa71dc` registered AY commands | T80-to-AY and input regressions pass at both CPU clock alignments. Phase and deadline logic is combinationally equivalent to `3df2ac8`. Core SDRAM stress, TAP integration and raw-SD boot pass. | 6,204 LEs, 38 M4Ks. Fabric setup WNS −2.078 ns, TNS −168.207 ns. Worst hold slack +0.822 ns. The worst paths now end in the border, paging and SDRAM request registers. | Pending |
| `5d0db9c` guest I/O and SDRAM dispatch | Raw-SD boot, TAP integration, port I/O and both SDRAM geometries pass. All six timing profiles match the prior CPU bus traces and deadline margins at both clock alignments. Arbiter acceptance, issued payload, response routing and idle status are equivalent to `3fa71dc`. | 6,196 LEs, 38 M4Ks. Fabric setup WNS −1.712 ns, TNS −44.230 ns. Worst hold slack +0.822 ns. Worst setup paths now reach the ASIC bus and CPU phase request registers. | Pending |
| `6af431f` ASIC bus and CPU phase capture | Raw-SD boot, TAP integration, AY and warm reset pass. All six timing profiles match the prior CPU bus traces and deadline margins at both clock alignments. Formal checks match the ASIC bus readback and CPU data selection to `5d0db9c`. | Pending XP build. | Pending |

The archived baseline reports are `trhmsx_spectrum.fit.rpt` and `trhmsx_spectrum.sta.rpt`. The later fits have fitter reports, timing reports and build logs under `ep1c12-video-3df2ac8`, `ep1c12-ay-3fa71dc` and `ep1c12-fabric-5d0db9c`.
