"""Exercise stage 1 against disposable FAT cards with a generated binary."""
import binascii
import os
from pathlib import Path
import random
import struct
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROM = HERE.parents[2] / "firmware/menu/boot.hex"
SECTOR = 512


def write_at(stream, offset, data):
    stream.seek(offset)
    stream.write(data)


def create_card(image, bits, base):
    """Format an ordinary volume with one FAT, then optionally prepend an MBR."""
    volume = image.with_suffix(".fat")
    with volume.open("wb") as out:
        out.truncate(64 * 1024 * 1024)
    subprocess.run(["mkfs.fat", "-F", str(bits), "-f", "1", "-h", str(base), volume],
                   check=True)
    with volume.open("rb") as source, image.open("wb") as out:
        bpb = source.read(SECTOR)
        if base:
            entry = struct.pack("<B3xII", 6 if bits == 16 else 12, base,
                                volume.stat().st_size // SECTOR)
            write_at(out, 450, entry)
            write_at(out, 510, b"\x55\xaa")
        # Copy only the formatted data. The remaining clusters are zero-filled.
        reserved = int.from_bytes(bpb[14:16], "little")
        fat_size = int.from_bytes(bpb[22:24] if bits == 16 else bpb[36:40], "little")
        fat = (base + reserved) * SECTOR
        root = fat + fat_size * SECTOR
        assert bits == 16 or int.from_bytes(bpb[44:48], "little") == 2
        root_bytes = int.from_bytes(bpb[17:19], "little") * 32
        data = root + root_bytes
        source.seek(0)
        write_at(out, base * SECTOR, source.read(data - base * SECTOR))
        out.truncate(volume.stat().st_size + base * SECTOR)
    return fat, root, data, bpb[13] * SECTOR


def install_menu(image, layout, bits, payload, cycle=False):
    """Force a fragmented chain crossing FAT sector boundaries on both formats."""
    fat, root, data, cluster_size = layout
    width = bits // 8
    clusters = list(range(255, 255 + 2 * len(range(0, len(payload), cluster_size)), 2))
    last = clusters[0] if cycle else (0xffff if bits == 16 else 0x0fffffff)
    with image.open("r+b") as out:
        entry = struct.pack("<11sB14xHI", b"MENU    BIN", 32, clusters[0], len(payload))
        write_at(out, root, entry)
        for i, cluster in enumerate(clusters):
            link = clusters[i + 1] if i + 1 < len(clusters) else last
            write_at(out, fat + cluster * width, link.to_bytes(width, "little"))
            chunk = payload[i * cluster_size:(i + 1) * cluster_size]
            write_at(out, data + (cluster - 2) * cluster_size, chunk)


def main():
    if "Z80_DIR" not in os.environ:
        raise SystemExit("Point Z80_DIR to a superzazu/z80 checkout. See tests/menu/boot/README.md")
    z80 = Path(os.environ["Z80_DIR"]).resolve()
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        runner = work / "runboot"
        image = work / "card.img"
        menu = work / "MENU.BIN"
        subprocess.run(["cc", "-std=c99", "-O2", "-I", z80, HERE / "runner.c",
                        z80 / "z80.c", "-o", runner], check=True)

        def check(lamp=0, retry=False):
            subprocess.run([runner, ROM, image, menu, f"{lamp:x}", str(int(retry))],
                           check=True, timeout=10)

        for bits in (16, 32):
            for base in (0, 128):
                print(f"FAT{bits} at LBA {base}", flush=True)
                layout = create_card(image, bits, base)
                size = 0x9000 if base else 20172
                body = random.Random(bits).randbytes(size - 2)
                crc = binascii.crc_hqx(body, 0xffff)
                payload = body + crc.to_bytes(2, "little")
                menu.write_bytes(payload)
                check(0xa2)
                install_menu(image, layout, bits, payload)
                check()
                check(retry=True)
                install_menu(image, layout, bits, payload, cycle=True)
                check(0xa3)
                install_menu(image, layout, bits, bytes(0x9001))
                check(0xa4)
                bad_crc = body + (crc ^ 1).to_bytes(2, "little")
                install_menu(image, layout, bits, bad_crc)
                check(0xa5)
        image.write_bytes(bytes(SECTOR))
        check(0xa1)


if __name__ == "__main__":
    main()
