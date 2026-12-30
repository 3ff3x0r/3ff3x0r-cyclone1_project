# Where we are: unmerged menu, SD and Beta Disk work

As of 2026-12-29

## Scope and quick status

This handoff covers the checkout at **/home/leon/Projects/cyclone1_project**, branch **feature/spectrum-menu**, compared with **main**. It includes the three commits on that branch and the untracked files in this checkout. It does not combine the separate integration, ticket C–F, or timing worktrees.

The branch is pushed to **origin/feature/spectrum-menu** and is exactly synchronized with that remote. It is three commits ahead of **main** at **952ab0a**; main has no commits that are absent from this branch. No tracked files are modified in the worktree. The menu/UI/test files, this report, and one apparently unrelated **rep2txt.py** are untracked; see [Local-only work](#local-only-work).

**The stage-one FAT bootloader and a read-only Beta Disk RTL implementation exist. The end-user menu, ROM chooser, and FAT-to-TAP loading path do not exist yet.** The current package has no **MENU.BIN**; its packaging script will tell the user to build one separately. This branch is not yet a shippable menu/TAP release.

I inspected the branch and ran **git diff --check** against both the branch delta and the worktree; both checks were clean. I did not run simulation, firmware tests, Quartus, or a board test while preparing this report. Do not treat the test sources listed below as passing evidence.

## Branch and commits

| Commit | State | Work |
|---|---|---|
| **940ebb6** — “Expose keyboard, joysticks, tape mount, SD retry and audio test to the boot menu” | On feature branch, not in main | Adds boot-overlay I/O ports for physical keyboard and joystick reads, tape-length descriptor, ROM-set fields, speaker test and SD remount. Extends storage/register tests and docs. This provides hardware-facing controls for future firmware; it does not implement a menu. |
| **0ce2d81** — “Boot a CRC-checked MENU.BIN from FAT16 and FAT32 with SD retry” | On feature branch, not in main | Adds 4 KiB startup ROM source and generated image, a read-only FAT16/32 reader, fixed-name MENU.BIN loading, CRC check, error display and retry. It is a stage-one loader, not the menu itself. |
| **40ce921** — “Integrate read-only Pentagon Beta Disk, select FAT startup ROM and package XP builds” | Branch tip, not in main | Adds the read-only Beta Disk RTL and integration, a synthetic unit test, and a Windows XP Quartus packaging script. The commit title does not mean a FAT ROM selector is implemented: the firmware still only searches for MENU.BIN. |

Useful starting points:

- [Engineering plan and limits](docs/TRHMSX-Spectrum-Port.md)
- [Shared boot and media interfaces](docs/contracts/interfaces.md)
- [Boot ROM and FAT instructions](firmware/menu/BOOT.md)
- [Loader register map](rtl/storage/boot_loader_regs.md)
- [Beta Disk notes](rtl/media/beta_disk.md)
- [Project timing and board baseline](results/ep1c12-timing.md)

## What is implemented

### 1. Stage-one boot ROM and FAT reader

Committed files:

- [firmware/menu/boot.c](firmware/menu/boot.c) — waits for memory/clocks, shows startup/error text, finds the root entry named MENU.BIN, loads it at Z80 address **0x6000**, verifies trailing CRC-16/CCITT-FALSE, and jumps there.
- [firmware/menu/fat.c](firmware/menu/fat.c) and [fat.h](firmware/menu/fat.h) — read-only filesystem cursor and file-sector access.
- [firmware/menu/build_boot.py](firmware/menu/build_boot.py) — builds only fat.c and boot.c with SDCC, then emits the 4 KiB startup image.
- [firmware/menu/boot.hex](firmware/menu/boot.hex) — committed 4 KiB Quartus ROM input generated from the stage-one source.
- [firmware/menu/BOOT.md](firmware/menu/BOOT.md) — boot behavior and card limitations.

The FAT reader accepts a bare FAT16/32 volume or the first supported FAT16/32 primary MBR partition (types 04, 06, 0B, 0C, 0E). It assumes 512-byte logical sectors, follows fragmented chains, exposes 8.3 short names, and bounds directory scans. FAT12, exFAT, GPT, extended partitions and long-name display are unsupported. The boot ROM has diagnostic codes for invalid volume, missing file, read/chain error, invalid size and CRC mismatch.

The startup ROM loads only the exact root filename MENU.BIN. It does not search for ROM or TAP files and does not execute a menu that is currently in this checkout. The loaded payload must be 3–36,864 bytes including its final two CRC bytes.

### 2. Boot-overlay loader registers

Committed RTL and documentation:

- [rtl/storage/boot_loader_regs.v](rtl/storage/boot_loader_regs.v)
- [rtl/storage/boot_loader_regs.md](rtl/storage/boot_loader_regs.md)
- [rtl/top/boot_bus_adapter.v](rtl/top/boot_bus_adapter.v)
- [rtl/top/spectrum_top.v](rtl/top/spectrum_top.v)
- [boards/trhmsx_v151/trhmsx_spectrum_top.v](boards/trhmsx_v151/trhmsx_spectrum_top.v)

The board wrapper selects **USE_INTERNAL_LOADER_REGS=1**, so the future menu can use the integrated loader-facing I/O block while the boot overlay is active. Relevant ports:

| Ports | Implemented purpose |
|---|---|
| D6h–D9h | 22-bit byte address plus byte-at-a-time SDRAM read/write. Firmware must check bounds before every transfer. |
| DAh–DEh | Readiness/status, machine profile and options, diagnostic, RAM/stage flags and commit request. |
| E0h–E7h | Physical keyboard matrix rows. |
| E8h–E9h | Physical joystick 1 and 2. |
| EAh–ECh | Three-byte pending TAP length. A valid nonzero length publishes a mount at 0x080000; maximum is 512 KiB. |
| EDh–EFh | Joystick-2 button-B mapping and ROM-set ID. |
| F0h | SD remount request and speaker test output. |

These registers are plumbing, not a firmware implementation. The current stage-one boot source does not use them to stage a ROM/TAP or commit a machine configuration. In particular, a future TAP path must validate the file size before writing, copy its bytes into the media-cache range, set all three length bytes, and publish the descriptor with the correct commit sequence.

### 3. TAP playback

The project already has [rtl/media/tap_player.v](rtl/media/tap_player.v), which is integrated into spectrum_top and has a testbench. This branch adds the loader-register interface needed to publish the staged byte length. Playback still depends on firmware providing a mounted range in SDRAM. There is no menu file browser, TAP copy/staging routine, or board-confirmed physical LOAD "" path in this branch. The TAP player is not a FAT reader and does not select files itself.

The existing player is for standard TAP pulse playback. It should not be described as TZX support. Simulation of pulses or the playback engine alone is not proof that a physical SD-hosted TAP can be selected and loaded on the board.

### 4. Pentagon Beta Disk / TRD

Committed additions:

- [rtl/media/beta_disk.v](rtl/media/beta_disk.v) — WD1793-compatible subset and read-only sector service.
- [rtl/media/beta_disk.md](rtl/media/beta_disk.md) — port contract, memory layout and limitations.
- [rtl/media/tb/beta_disk_tb.v](rtl/media/tb/beta_disk_tb.v) — module-level synthetic responder test.
- [rtl/top/spectrum_top.v](rtl/top/spectrum_top.v) and the Quartus QSF — top-level integration.

The controller expects a complete 655,360-byte double-sided, 80-track TRD image staged at **0x060000–0x0FFFFF**. Firmware must stage the three ROMs and disk image, select Pentagon 128, and set disk kind 2 before guest entry. Writes and formatting are deliberately write-protected. The docs call out approximate timing, omitted lost-data timeout/mechanical behavior, and lack of real ROM compatibility evidence.

The RTL and unit test do not provide FAT .TRD discovery or staging. A separate untracked full-top synthetic test exists under **tests/beta/**; it has not been run here. There is no Quartus fit or physical Beta Disk check for this branch.

### 5. Windows XP package tooling

[boards/trhmsx_v151/package_menu.py](boards/trhmsx_v151/package_menu.py) packages committed Quartus sources and a build script for the Windows XP / Quartus II 11.0 SP1 build machine. It checks the pinned T80 donor revision, hashes packaged sources, and includes SD/MENU.BIN only when firmware/menu/MENU.BIN exists and passes its size/CRC checks.

There is no firmware/menu/MENU.BIN here, so the current package would omit the SD payload and say “Build MENU.BIN separately for the SD card.” The script itself is committed, but no generated package, .pof, fresh Quartus reports, or board validation for 40ce921 are present in this checkout. A script that can package a source revision is not evidence that the project fits or boots.

## Local-only work

These files are untracked and therefore are not part of 40ce921 or origin/feature/spectrum-menu:

| Path | Current contents / state |
|---|---|
| [firmware/menu/ui.c](firmware/menu/ui.c) | Shared drawing, text, input, key-selection and notice helpers. No application main() or menu loop. |
| [firmware/menu/ui.h](firmware/menu/ui.h) | UI types, colors, I/O declarations and function prototypes. It declares tools(), but no implementation of tools() was found. |
| [firmware/menu/tools.c](firmware/menu/tools.c) | Calculator, input monitor, VGA color-bar, sound and recovery screens. These are helpers, not a connected menu. |
| [tests/menu/boot/run.py](tests/menu/boot/run.py), [runner.c](tests/menu/boot/runner.c) | Stage-one boot simulation against generated FAT16/32 images, with bare/MBR cases, fragmentation, retry, missing file, bad size and CRC cases. The runner stops at 0x6000; it does not execute or test stage two. It needs mkfs.fat, a C compiler, and Z80_DIR pointing to a superzazu/z80 checkout. The script points users to tests/menu/boot/README.md, which is absent. |
| [tests/beta/run.sh](tests/beta/run.sh), [beta_top_tb.v](tests/beta/beta_top_tb.v) | Full-top synthetic Pentagon/Beta Disk test with T80 translation and SDRAM model. Useful integration coverage, but currently untracked and no run result is recorded. |
| rep2txt.py | Untracked top-level utility; appears unrelated to the menu and FPGA feature. Keep out of the feature commit unless its owner confirms it belongs. |

The untracked UI/tool code is not built by build_boot.py, and the package script's Quartus source list comes from committed files. A separately generated MENU.BIN can be included from the filesystem if it exists and passes validation, but none is present now. Do not assume the untracked UI/tool code is already in the firmware image.

## Verification and release state

- The only evidence carried forward from main is the raw-SD TK90X milestone documented in [results/ep1c12-timing.md](results/ep1c12-timing.md): 6,204/12,060 LEs, 38/52 M4Ks, +0.266 ns setup slack and +0.860 ns hold slack for the earlier c8d6e25 build. That is a baseline, not a fit of this branch.
- rtl/top/tb/run_checks.sh has been extended for the new Beta Disk RTL and checks the full top in both external and internal loader lint configurations, but no run result for this checkout is recorded here.
- The extra stage-one FAT test and full-top Beta test are untracked. Their source presence is not a pass result.
- No end-to-end test currently executes a real stage-two menu, browses/selects a ROM or TAP, stages a TAP, publishes a mount, and loads it through a guest ROM.
- No feature-branch Quartus fit, programming image, SD card package, or physical menu/TAP/Beta Disk test is recorded.

## Recommended continuation order

1. **Finish the stage-two menu.** Add the actual menu entry point/loop and connect the existing UI helpers. Decide whether tools() is implemented or remove/rename the unused declaration. Add selection, directory navigation, error handling, and back/reset behavior.
2. **Create the payload build.** Add a build script that compiles the stage-two sources, appends the expected CRC, checks the 0x6000–0xEFFF load limit, and produces firmware/menu/MENU.BIN. Do not bundle it until its hash and card behavior are verified.
3. **Implement ROM selection/staging.** Use the FAT API, a documented manifest/profile mapping, exact size and CRC validation, the loader SDRAM ports, and the existing commit handshake. Keep file spans inside their assigned memory regions.
4. **Implement TAP selection and staging.** Bound TAP files to the 512 KiB media cache at 0x080000, copy only valid bytes, set the three-byte length descriptor and publish it. Check guest LOAD ""/F9 and F10/rewind behavior.
5. **Decide the Beta Disk UI path.** If it is in this release, add .TRD selection and exact-size validation, stage the required ROMs and image, set the Pentagon/disk configuration, and exercise LIST/read-only errors with known software. Otherwise keep the RTL as a separate milestone and avoid presenting it as a usable menu feature.
6. **Make the work reproducible.** Add the untracked tests intentionally, fix the missing test README reference, record dependencies and commands, and run the boot, storage, top-level, mixed-language and Beta tests. Record results instead of inferring passes from test source.
7. **Fit and validate the release candidate.** Commit the intended menu sources first, package that exact revision, build on Quartus II 11.0 SP1, archive utilization/timing/assembler outputs and .pof, then test startup and physical controls on the board. The existing +0.266 ns setup margin is narrow, so the new Beta/menu integration needs a fresh fit before release claims.
8. **Clean up the branch carefully.** Review each untracked file, leave rep2txt.py out unless confirmed relevant, then check the final diff and status. Merge only after the end-to-end paths and build evidence are available.

## Bottom line for the next engineer

Continue from feature/spectrum-menu at 40ce921. The stage-one FAT loader, register plumbing, and Beta Disk RTL are useful foundations. The next user-visible deliverable is still the second-stage menu binary and its ROM/TAP selection-and-staging flow; that missing layer is why this branch is not a shippable TAP/menu release yet.
