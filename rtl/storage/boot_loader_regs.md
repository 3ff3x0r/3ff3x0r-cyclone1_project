# Boot CPU loader registers

`boot_loader_regs` provides SDRAM byte access, pending machine configuration
and diagnostic lamps to the Z80 loader. It uses the boot bus and the
loader memory client in `clk_sys`. Route its response for `D6h–DEh` and `E0h–F0h` while
`boot_overlay` is high. The SD bridge uses `D0h–D5h`. See the
[boot bus](../../docs/contracts/interfaces.md#6-boot-and-diagnostics),
[memory client](../../docs/contracts/interfaces.md#2-memory) and
[descriptor fields](../../docs/contracts/interfaces.md#1-machine-configuration).

## Loader I/O map

All high address bytes decode identically, including those produced by Z80
immediate I/O, `OTIR` and `INIR`. A request completes on a rising
`clk_sys` edge with `boot_bus_req && boot_bus_ready`. The CPU holds its
request and payload until that edge. Reset, guest ownership, memory
cycles and other I/O ports receive no acknowledgement from this block.

| Low byte | Read | Write |
|---|---|---|
| `D6h` | DMA address bits 7:0 | Set bits 7:0 |
| `D7h` | DMA address bits 15:8 | Set bits 15:8 |
| `D8h` | DMA address bits 21:16, zero-extended | Set bits 21:16 from bits 5:0 |
| `D9h` | Read byte and advance address | Write byte and advance address |
| `DAh` | Status | RAM size `[7:6]`, timing `[5:3]`, paging `[2:0]` |
| `DBh` | `boot_error` | Profile `[7:4]`, ROM valid mask `[3:0]` |
| `DCh` | Diagnostic code | PSG enable `[7]`, disk kind `[6:5]`, input map `[4:3]`, P1 button B map `[2:1]` |
| `DDh` | `00h` | Diagnostic code. Any nonzero value enables the lamps. |
| `DEh` | `00h` | RAM init OK `[2]`, stage OK `[1]`, request commit `[0]` |
| `E0h–E7h` | Keyboard rows 0–7, one bit per key in `[4:0]`, pressed = 1 | Ignored |
| `E8h–E9h` | Joysticks 1 and 2, pressed = 1. Bits 0–5 are up, down, left, right, A, B | Ignored |
| `EAh–ECh` | Pending tape length, least significant byte first | Set length in bytes |
| `EDh` | P2 button B map | Set mapping from bits 1:0 |
| `EEh–EFh` | ROM set ID, least significant byte first | Set ROM set ID |
| `F0h` | SD path idle `[1]`, speaker level `[0]` | Request SD remount `[1]`, set speaker level `[0]` |

`DAh` reads recovery in bit 7, sticky commit completion in bit 6, commit
ready in bit 5, SDRAM ready in bit 4 and clocks ready in bit 3. Bits 2:0
read zero. `D8h[7:6]`, `DCh[0]` and `DEh[7:3]` writes are ignored.
Reset clears the writable fields and sticky completion except for the
ROM set ID, which defaults to `0001h` for the original TK90X loader.
`DFh` remains unmapped.

## Menu and media

The keyboard rows use the [Spectrum matrix order](../../docs/contracts/interfaces.md#4-input-and-audio).
The loader reads physical inputs independently of guest joystick mapping.
To test audio, alternate `01h` and `00h` on `F0h` to drive both DACs at
levels 32 and 0. The hardware clears the speaker bit on leaving the loader.

For a card swap, wait for `F0h` bit 1 and write `02h` there. The reader
forgets its current card addressing mode and initializes the card on the
next sector request. Start a fresh read of sector zero via `D0h–D5h`
before consuming any bytes. Remount requests during a transfer or media
quiesce are ignored.

Stage a tape at `080000h`. Write all three length bytes before each
commit, including a zero high byte for short files. Lengths from 1 through
524,288 publish a mounted descriptor. Zero ejects the tape. An oversized
length publishes an empty descriptor, preventing wrap into other memory.
Firmware must reject oversized files before staging any bytes. The menu
descriptor registers share the commit lock with the machine settings.

## SDRAM handshake and drain

A `D9h` write completes on `ext_ld_mem_req && ext_ld_mem_accept`. A read
issues one request, then holds off the CPU until `ext_ld_mem_rvalid` and
forwards that cycle's byte. Each completed SDRAM access advances the
byte address modulo 4 MiB (`3FFFFFh` wraps to `000000h`). Firmware must
validate each span against its allocated region before streaming bytes.

`D9h` waits while `mem_ready` is low. During `media_quiesce`, any
unaccepted `D9h` access retires without SDRAM activity or incrementing the
address. Reads in this case return `FFh`. An accepted read drains even
during quiesce or loss of memory readiness. If the boot overlay is removed
before the response, the block consumes the SDRAM response without a CPU
reply or address increment. Include `loader_regs_idle` in `media_idle`
and keep routing accepted read responses during the drain. Use SDRAM's
`mem_idle` to cover accepted writes still waiting to commit.

## Commit handshake

Prepare the descriptor and finish staging and RAM initialization before
writing `07h` to `DEh`. Preserve staged data through completion. Bit 0
raises `boot_commit_valid`, which stays high through acceptance until
`boot_commit_done` or loss of the overlay. Writes to the descriptor and
`DEh` complete without effect while the request is pending. Overlay loss
cancels an unaccepted request. An accepted request holds the descriptor
and flags through completion even after overlay loss. With no pending
request, a `DEh` write with bit 0 clear updates only the two flags. The
completion pulse sets `DAh[6]` even if the overlay drops on the same cycle.
The bit stays set until reset or a new commit request. Poll it and read
`DBh` for the result.

## Local checks

```sh
verilator --lint-only -Wall --language 1364-2001 rtl/storage/boot_loader_regs.v
iverilog -g2001 -s boot_loader_regs_tb -o /tmp/boot_loader_regs.vvp \
  rtl/storage/boot_loader_regs.v rtl/storage/tb/boot_loader_regs_tb.v
vvp -N /tmp/boot_loader_regs.vvp
yosys -q -p 'read_verilog rtl/storage/boot_loader_regs.v; hierarchy -check -top boot_loader_regs; proc; opt; check -assert; scc -expect 0; select -assert-none t:$dlatch t:$adlatch t:$dlatchsr t:$_DLATCH*'
```
