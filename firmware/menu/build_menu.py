"""Build the stage-2 SD menu payload (MENU.BIN) with SDCC for Z80."""
import binascii
from pathlib import Path
import re
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parent
LOAD_BASE = 0x6000
DATA_LOC = 0xE200
MAX_SIZE = 0x9000  # 36,864 bytes including trailing 2-byte CRC16-CCITT-FALSE

START = """
    .module menu_start
    .globl _main
    .globl l__INITIALIZER
    .globl s__INITIALIZED
    .globl s__INITIALIZER
    .globl l__DATA
    .globl s__DATA

    .area _HEADER (ABS)
    .org 0x6000
    di
    ld sp,#0xffff
    call gsinit
    jp _main

    .area _HOME
    .area _CODE
    .area _INITIALIZER
    .area _GSINIT
gsinit::
    ld bc,#l__DATA
    ld a,b
    or c
    jr z,zero_done
    ld hl,#s__DATA
    ld (hl),#0
    dec bc
    ld a,b
    or c
    jr z,zero_done
    ld d,h
    ld e,l
    inc de
    ldir
zero_done:
    ld bc,#l__INITIALIZER
    ld a,b
    or c
    jr z,init_done
    ld de,#s__INITIALIZED
    ld hl,#s__INITIALIZER
    ldir
init_done:
    .area _GSFINAL
    ret

    .area _DATA
    .area _INITIALIZED
    .area _BSEG
    .area _BSS
    .area _HEAP
"""


def parse_ihx(text: str, base: int, limit: int) -> bytes:
    """Convert Intel HEX records into a contiguous binary image in [base, limit)."""
    mem = bytearray()
    hi = base
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        if not line.startswith(":"):
            raise SystemExit(f"Invalid IHX record: {line}")
        raw = bytes.fromhex(line[1:])
        if (sum(raw) & 0xFF) != 0:
            raise SystemExit(f"IHX checksum mismatch: {line}")
        length = raw[0]
        addr = (raw[1] << 8) | raw[2]
        rtype = raw[3]
        data = raw[4:4 + length]
        if rtype == 1:
            break
        if rtype != 0:
            raise SystemExit(f"Unsupported IHX record type {rtype}")
        if addr < base or addr + length > limit:
            raise SystemExit(
                f"IHX record 0x{addr:04x}..0x{addr + length:04x} outside "
                f"0x{base:04x}..0x{limit:04x}"
            )
        end = addr + length
        if end > hi:
            mem.extend(b"\x00" * (end - hi))
            hi = end
        offset = addr - base
        mem[offset:offset + length] = data
    return bytes(mem)


def check_map_ram(map_text: str, data_loc: int) -> tuple[int, int]:
    """Verify RAM sections stay below stack headroom at 0xFC00."""
    ram_end = data_loc
    for line in map_text.splitlines():
        m = re.match(r"^(_DATA|_INITIALIZED|_BSS|_HEAP)\s+([0-9A-Fa-f]{4,8})\s+([0-9A-Fa-f]{4,8})\b", line)
        if m:
            start = int(m.group(2), 16)
            size = int(m.group(3), 16)
            if size and start + size > ram_end:
                ram_end = start + size
    if ram_end > 0xFC00:
        raise SystemExit(
            f"RAM usage ends at 0x{ram_end:04x}, leaving too little stack below 0xFFFF"
        )
    return data_loc, ram_end


def main():
    flags = ["-mz80", "--opt-code-size"]
    modules = ("fat", "ui", "tools", "snap", "stage", "menu")
    with tempfile.TemporaryDirectory() as tmp:
        build = Path(tmp)
        (build / "menu_start.s").write_text(START)
        subprocess.run(["sdasz80", "-o", "menu_start.s"], cwd=tmp, check=True)
        rels = ["menu_start.rel"]
        for name in modules:
            subprocess.run(
                ["sdcc", *flags, "-c", str(SOURCE / f"{name}.c")],
                cwd=tmp, check=True
            )
            rels.append(f"{name}.rel")
        subprocess.run(
            ["sdcc", *flags, "--no-std-crt0",
             "--code-loc", f"0x{LOAD_BASE + 0x10:x}",
             "--data-loc", f"0x{DATA_LOC:x}",
             *rels, "-o", "menu.ihx"],
            cwd=tmp, check=True
        )
        payload = parse_ihx((build / "menu.ihx").read_text(), LOAD_BASE, DATA_LOC)
        ram_start, ram_end = check_map_ram((build / "menu.map").read_text(), DATA_LOC)
        crc = binascii.crc_hqx(payload, 0xFFFF)
        image = payload + crc.to_bytes(2, "little")
        if len(image) < 3 or len(image) > MAX_SIZE:
            raise SystemExit(f"MENU.BIN size {len(image)} out of range (3..{MAX_SIZE})")
        out = SOURCE / "MENU.BIN"
        out.write_bytes(image)
        print(
            f"Built {out.name}: {len(image)} / {MAX_SIZE} bytes "
            f"(code 0x{LOAD_BASE:04x}..0x{LOAD_BASE + len(payload) - 1:04x}, "
            f"RAM 0x{ram_start:04x}..0x{ram_end:04x}, CRC16 0x{crc:04x})"
        )


if __name__ == "__main__":
    main()
