"""Build standalone on-SD EPCS4 flasher app (FLASH.BIN) with SDCC for Z80.

Produces firmware/apps/flash/FLASH.BIN matching stage.c's run_sd_app() format:
  - Contiguous Z80 binary linked at 0x6000 (code) / 0xE200 (RAM)
  - Trailing 2-byte little-endian CRC16-CCITT (init 0xFFFF, poly 0x1021)
  - Total image size strictly within 3..36,864 bytes (0x9000)
"""
import binascii
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
MENU_DIR = HERE.parents[1] / "menu"
LOAD_BASE = 0x6000
DATA_LOC = 0xE200
MAX_SIZE = 0x9000  # APP_MAX_BYTES expected by stage.c's run_sd_app()


def find_tool(name: str) -> str:
    trh_bin = Path("/tmp/trh-tools/usr/bin") / name
    if trh_bin.is_file():
        return str(trh_bin)
    found = shutil.which(name)
    if found:
        return found
    raise SystemExit(f"Required toolchain binary '{name}' not found (checked /tmp/trh-tools/usr/bin and PATH)")


def parse_ihx(text: str, base: int, limit: int) -> bytes:
    """Convert Intel HEX records into a contiguous binary image in [base, limit)."""
    mem = bytearray()
    written = bytearray()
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
            written.extend(b"\x00" * (end - hi))
            hi = end
        offset = addr - base
        if any(written[offset:offset + length]):
            raise SystemExit(f"Overlapping IHX record at 0x{addr:04x}..0x{end:04x}")
        mem[offset:offset + length] = data
        written[offset:offset + length] = b"\x01" * length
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
    sdcc = find_tool("sdcc")
    sdasz80 = find_tool("sdasz80")
    env = os.environ.copy()
    trh_dir = "/tmp/trh-tools/usr/bin"
    if os.path.isdir(trh_dir):
        env["PATH"] = trh_dir + os.pathsep + env.get("PATH", "")

    flags = ["-mz80", "--opt-code-size", f"-I{MENU_DIR}"]
    sources = [
        MENU_DIR / "fat.c",
        MENU_DIR / "ui.c",
        HERE / "flash.c",
    ]

    with tempfile.TemporaryDirectory() as tmp:
        build = Path(tmp)
        crt0_copy = build / "crt0_app.s"
        crt0_copy.write_text((HERE / "crt0_app.s").read_text())
        subprocess.run([sdasz80, "-o", "crt0_app.s"], cwd=tmp, env=env, check=True)
        rels = ["crt0_app.rel"]

        for src in sources:
            subprocess.run([sdcc, *flags, "-c", str(src)], cwd=tmp, env=env, check=True)
            rels.append(f"{src.stem}.rel")

        subprocess.run(
            [sdcc, "-mz80", "--opt-code-size", "--no-std-crt0",
             "--code-loc", f"0x{LOAD_BASE + 0x20:x}",
             "--data-loc", f"0x{DATA_LOC:x}",
             *rels, "-o", "flash.ihx"],
            cwd=tmp, env=env, check=True
        )

        payload = parse_ihx((build / "flash.ihx").read_text(), LOAD_BASE, DATA_LOC)
        ram_start, ram_end = check_map_ram((build / "flash.map").read_text(), DATA_LOC)
        crc = binascii.crc_hqx(payload, 0xFFFF)
        image = payload + crc.to_bytes(2, "little")
        if len(image) < 3 or len(image) > MAX_SIZE:
            raise SystemExit(f"FLASH.BIN size {len(image)} out of range (3..{MAX_SIZE})")

        out = HERE / "FLASH.BIN"
        out.write_bytes(image)
        print(
            f"Built {out.name}: {len(image)} / {MAX_SIZE} bytes "
            f"(code 0x{LOAD_BASE:04x}..0x{LOAD_BASE + len(payload) - 1:04x}, "
            f"RAM 0x{ram_start:04x}..0x{ram_end:04x}, CRC16 0x{crc:04x})"
        )


if __name__ == "__main__":
    main()
