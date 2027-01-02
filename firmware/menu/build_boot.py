"""Build Stage-0 (512 B, 1 M4K) and Stage-1 (4 KiB, EPCS4 tail @ 0x07F000)."""
from pathlib import Path
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parent

STAGE0 = """
    .module stage0
    .area _HEADER (ABS)
    .org 0
    di
wait_ready:
    in a,(#0xda)
    and #0x18
    cp #0x18
    jr nz,wait_ready
    ld sp,#0xffff
    ; Proven EPCS4 wake/select sequence (matches flash.c):
    ; IDLE (0x0D) -> SEL (0x09) -> RDID (0xAB) -> IDLE (0x0D).
    ld a,#0x0d
    out (#0xf1),a
    ld b,#0x40
dly1:
    djnz dly1
    ld a,#0x09
    out (#0xf1),a
    ld a,#0xab
    out (#0xf8),a
    xor a
    out (#0xf8),a
    out (#0xf8),a
    out (#0xf8),a
    ld a,#0xff
    call epcs_xfer
    ld a,#0x0d
    out (#0xf1),a
    ld b,#0x40
dly2:
    djnz dly2
    ; Select EPCS4 and issue READ (0x03) + 24-bit address 0x07F000 (MSB first).
    ld a,#0x09
    out (#0xf1),a
    ld a,#0x03
    call epcs_xfer
    ld a,#0x07
    call epcs_xfer
    ld a,#0xf0
    call epcs_xfer
    xor a
    call epcs_xfer
    ; Stream 4096 bytes into SDRAM window 0x1000..0x1FFF (0x04B000..0x04BFFF).
    ld hl,#0x1000
    ld de,#0x1000
rd_loop:
    ld a,#0xff
    call epcs_xfer
    ld (hl),a
    inc hl
    dec de
    ld a,d
    or e
    jr nz,rd_loop
    ; Cleanly deselect and park ASMI driver.
    ld a,#0x0d
    out (#0xf1),a
    ld a,#0x04
    out (#0xf1),a
    ; Sanity check first byte of Stage-1 (expect 0xF3 = DI).
    ld a,(0x1000)
    cp #0xf3
    jr nz,bad_s1
    jp 0x1000
bad_s1:
    ; Solid RED attributes on Bank 5 if Stage-1 is missing/corrupt.
    ld hl,#0x5800
    ld de,#0x5801
    ld bc,#0x02ff
    ld (hl),#0x12
    ldir
    halt
epcs_xfer:
    out (#0xf8),a
    in a,(#0xf8)
    ret
"""

START = """
    .module startup
    .globl _main
    .area _HEADER (ABS)
    .org 0x1000
    di
wait_ready:
    in a,(#0xda)
    and #0x18
    cp #0x18
    jr nz,wait_ready
    ld sp,#0xffff
    ; On F8 NMI freeze (F6h bit 5) with pending flag at SDRAM 04A1F0h == 1,
    ; back up Bank 5 screen (4000h..5FFFh) to SDRAM 058000h before clearing.
    in a,(#0xf6)
    and #0x20
    jr z,boot_go
    ld a,#0xf0
    out (#0xd6),a
    ld a,#0xa1
    out (#0xd7),a
    ld a,#0x04
    out (#0xd8),a
    in a,(#0xd9)
    dec a
    jr nz,boot_go
    ld a,#0xf0
    out (#0xd6),a
    xor a
    out (#0xd9),a
    out (#0xd6),a
    ld a,#0x80
    out (#0xd7),a
    ld a,#0x05
    out (#0xd8),a
    ld hl,#0x4000
    ld d,#0x20
    ld bc,#0x00d9
nmi_bk:
    otir
    dec d
    jr nz,nmi_bk
boot_go:
    jp _main
"""


def main():
    flags = ["-mz80", "--opt-code-size", "--max-allocs-per-node", "100000"]
    with tempfile.TemporaryDirectory() as tmp:
        build = Path(tmp)

        # Build Stage-0 (512 bytes, 1 M4K)
        (build / "stage0.s").write_text(STAGE0)
        subprocess.run(["sdasz80", "-o", "stage0.s"], cwd=tmp, check=True)
        subprocess.run(["sdldz80", "-n", "-i", "stage0.ihx", "stage0.rel"], cwd=tmp, check=True)
        subprocess.run(["makebin", "-p", "stage0.ihx", "stage0.bin"], cwd=tmp, check=True)
        s0 = (build / "stage0.bin").read_bytes()
        print(f"Stage-0 stub uses {len(s0)} of 512 bytes")
        if len(s0) > 512:
            raise SystemExit("Stage-0 ROM overflow")
        s0_padded = s0.ljust(512, b"\x76")
        (SOURCE / "stage0.hex").write_text("".join(f"{b:02x}\n" for b in s0_padded))

        # Build Stage-1 (4096 bytes, linked at 0x1000 for SDRAM 0x04B000)
        (build / "startup.s").write_text(START)
        subprocess.run(["sdasz80", "-o", "startup.s"], cwd=tmp, check=True)
        for name in ("fat", "boot"):
            extra = ["-DBOOT_STAGE1"] if name == "fat" else []
            subprocess.run(["sdcc", *flags, *extra, "-c", str(SOURCE / f"{name}.c")],
                           cwd=tmp, check=True)
        subprocess.run(["sdcc", *flags, "--no-std-crt0", "--code-loc", "0x1044",
                        "--data-loc", "0xf000", "startup.rel", "boot.rel",
                        "fat.rel", "-o", "boot.ihx"], cwd=tmp, check=True)
        subprocess.run(["makebin", "-s", "0x2000", "-p", "boot.ihx", "boot_full.bin"],
                       cwd=tmp, check=True)
        full = (build / "boot_full.bin").read_bytes()
        image = full[0x1000:0x2000]
        trimmed = image.rstrip(b"\x00\x76")
        print(f"Stage-1 loader uses {len(trimmed)} of 4096 bytes")
        if len(full) > 0x2000:
            raise SystemExit("Stage-1 ROM overflow")
        padded = image.ljust(4096, b"\x76")
        # Make sure makebin's -p filled unused tail with 0x00 or 0x76; keep exact 4096 bytes
        (SOURCE / "boot_stage1.bin").write_bytes(padded)
        (SOURCE / "boot.hex").write_text("".join(f"{b:02x}\n" for b in padded))


if __name__ == "__main__":
    main()
