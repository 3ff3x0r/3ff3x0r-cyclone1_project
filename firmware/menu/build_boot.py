"""Build the 4 KiB FPGA boot overlay with SDCC for Z80."""
from pathlib import Path
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parent
START = """
    .module startup
    .globl _main
    .area _HEADER (ABS)
    .org 0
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
        (build / "startup.s").write_text(START)
        subprocess.run(["sdasz80", "-o", "startup.s"], cwd=tmp, check=True)
        for name in ("fat", "boot"):
            extra = ["-DBOOT_STAGE1"] if name == "fat" else []
            subprocess.run(["sdcc", *flags, *extra, "-c", str(SOURCE / f"{name}.c")],
                           cwd=tmp, check=True)
        subprocess.run(["sdcc", *flags, "--no-std-crt0", "--code-loc", "0x44",
                        "--data-loc", "0xf000", "startup.rel", "boot.rel",
                        "fat.rel", "-o", "boot.ihx"], cwd=tmp, check=True)
        subprocess.run(["makebin", "-p", "boot.ihx", "boot.bin"], cwd=tmp, check=True)
        image = (build / "boot.bin").read_bytes()
        print(f"Boot loader uses {len(image)} of 4096 bytes")
        if len(image) > 4096:
            raise SystemExit("Boot ROM overflow")
        padded = image.ljust(4096, b"\x76")
        (SOURCE / "boot.hex").write_text("".join(f"{b:02x}\n" for b in padded))


if __name__ == "__main__":
    main()
