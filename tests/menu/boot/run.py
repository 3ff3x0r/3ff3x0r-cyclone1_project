"""Exercise stage 1 against disposable FAT cards and verify CMD24 sector write."""
import binascii
import os
from pathlib import Path
import random
import shutil
import struct
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
ROM = ROOT / "firmware/menu/boot.hex"
MENU_DIR = ROOT / "firmware/menu"
SECTOR = 512


def find_tool(name):
    trh_bin = Path("/tmp/trh-tools/usr/bin") / name
    if trh_bin.is_file():
        return str(trh_bin)
    found = shutil.which(name)
    if found:
        return found
    raise SystemExit(f"Required tool '{name}' not found")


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


def test_sd_write_readback(work, z80):
    """Verify sd_write_sector (CMD24) and sd_read_sector (CMD17) across SDHC/SDSC/SDv1."""
    env = os.environ.copy()
    trh_dir = "/tmp/trh-tools/usr/bin"
    if os.path.isdir(trh_dir):
        env["PATH"] = trh_dir + os.pathsep + env.get("PATH", "")

    sdcc = find_tool("sdcc")
    sdasz80 = find_tool("sdasz80")
    makebin = find_tool("makebin")

    rw_dir = work / "sd_rw"
    rw_dir.mkdir()
    (rw_dir / "crt0.s").write_text(
        ".module crt0\n.globl _main\n.area _HEADER (ABS)\n.org 0\n"
        "di\nld sp,#0xffff\ncall _main\nhalt\n"
    )
    (rw_dir / "rw_test.c").write_text(
        '#include "fat.h"\n'
        '__sfr __at (0xdd) diag;\n'
        'static uint8_t tx[512], rx[512];\n'
        'void main(void) {\n'
        '    uint16_t i;\n'
        '    for (i = 0; i < 512; ++i) {\n'
        '        tx[i] = (uint8_t)((i & 0xff) ^ 0xa5 ^ (i >> 8));\n'
        '        rx[i] = 0;\n'
        '    }\n'
        '    if (!sd_init()) { diag = 0xe1; return; }\n'
        '    if (!sd_write_sector(17UL, tx)) { diag = 0xe2; return; }\n'
        '    if (!sd_read_sector(17UL, rx)) { diag = 0xe3; return; }\n'
        '    for (i = 0; i < 512; ++i) {\n'
        '        if (rx[i] != tx[i]) { diag = 0xe4; return; }\n'
        '    }\n'
        '    diag = 0x55;\n'
        '}\n'
    )
    subprocess.run([sdasz80, "-o", "crt0.s"], cwd=rw_dir, env=env, check=True)
    for src in (MENU_DIR / "fat.c", rw_dir / "rw_test.c"):
        subprocess.run([sdcc, "-mz80", "--opt-code-size", f"-I{MENU_DIR}", "-c", str(src)],
                       cwd=rw_dir, env=env, check=True)
    subprocess.run([sdcc, "-mz80", "--opt-code-size", "--no-std-crt0",
                    "--code-loc", "0x10", "--data-loc", "0xc000",
                    "crt0.rel", "rw_test.rel", "fat.rel", "-o", "rw_test.ihx"],
                   cwd=rw_dir, env=env, check=True)
    subprocess.run([makebin, "-p", "rw_test.ihx", "rw_test.bin"], cwd=rw_dir, env=env, check=True)

    rw_runner_c = rw_dir / "rw_runner.c"
    rw_runner_c.write_text(
        '#include <assert.h>\n'
        '#include <stdint.h>\n'
        '#include <stdio.h>\n'
        '#include <stdlib.h>\n'
        '#include <string.h>\n'
        '#include "z80.h"\n'
        f'#include "{(HERE.parent / "sd_spi_model.h").as_posix()}"\n'
        'static uint8_t mem[65536];\n'
        'static SdSpiModel sd;\n'
        'static uint8_t diag = 0;\n'
        'static uint8_t mem_in(void *u, uint16_t a) { (void)u; return mem[a]; }\n'
        'static void mem_out(void *u, uint16_t a, uint8_t d) { (void)u; mem[a] = d; }\n'
        'static uint8_t io_in(z80 *c, uint8_t p) {\n'
        '    (void)c;\n'
        '    if (p == 0xf2) return sd_spi_read_ctrl(&sd);\n'
        '    if (p == 0xf3) return sd_spi_read_data(&sd);\n'
        '    fprintf(stderr, "Unexpected read %02x\\n", p); exit(2);\n'
        '}\n'
        'static void io_out(z80 *c, uint8_t p, uint8_t d) {\n'
        '    (void)c;\n'
        '    if (p == 0xdd) { diag = d; return; }\n'
        '    if (p == 0xf2) { sd_spi_write_ctrl(&sd, d); return; }\n'
        '    if (p == 0xf3) { sd_spi_write_data(&sd, d); return; }\n'
        '    fprintf(stderr, "Unexpected write %02x=%02x\\n", p, d); exit(2);\n'
        '}\n'
        'int main(int argc, char **argv) {\n'
        '    assert(argc == 4);\n'
        '    memset(mem, 0x76, sizeof mem);\n'
        '    FILE *f = fopen(argv[1], "rb"); assert(f);\n'
        '    size_t n = fread(mem, 1, 0xc000, f); assert(n > 0); fclose(f);\n'
        '    FILE *card = fopen(argv[2], "r+b"); assert(card);\n'
        '    int mode = atoi(argv[3]);\n'
        '    sd_spi_init(&sd, card, mode, 0);\n'
        '    z80 cpu; z80_init(&cpu);\n'
        '    cpu.read_byte = mem_in; cpu.write_byte = mem_out;\n'
        '    cpu.port_in = io_in; cpu.port_out = io_out;\n'
        '    for (unsigned i = 0; i < 2000000 && !cpu.halted; ++i) z80_step(&cpu);\n'
        '    fclose(card);\n'
        '    assert(cpu.halted && diag == 0x55);\n'
        '    assert(sd.cmd24_count == 1 && sd.cmd17_count == 1);\n'
        '    printf("PASS CMD24 write + CMD17 readback (mode=%d, cyc=%lu)\\n", mode, cpu.cyc);\n'
        '    return 0;\n'
        '}\n'
    )
    rw_runner = rw_dir / "rw_runner"
    subprocess.run(["cc", "-std=c99", "-O2", "-I", str(z80), str(rw_runner_c),
                    str(z80 / "z80.c"), "-o", str(rw_runner)], check=True)

    expected = bytes(((i & 0xff) ^ 0xa5 ^ (i >> 8)) for i in range(512))
    for mode, label in ((1, "SDHC"), (0, "SDv2-SDSC"), (-1, "SDv1")):
        card_rw = rw_dir / f"card_{label}.img"
        card_rw.write_bytes(bytes([0x33]) * (32 * SECTOR))
        subprocess.run([str(rw_runner), str(rw_dir / "rw_test.bin"), str(card_rw), str(mode)],
                       check=True, timeout=10)
        raw = card_rw.read_bytes()
        assert raw[16 * SECTOR:17 * SECTOR] == bytes([0x33]) * SECTOR, f"{label}: LBA 16 clobbered"
        assert raw[17 * SECTOR:18 * SECTOR] == expected, f"{label}: LBA 17 write mismatch"
        assert raw[18 * SECTOR:19 * SECTOR] == bytes([0x33]) * SECTOR, f"{label}: LBA 18 clobbered"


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

        def check(lamp=0, retry=False, mode=1):
            subprocess.run([runner, ROM, image, menu, f"{lamp:x}", str(int(retry)), str(mode)],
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
                check(mode=1)   # SDHC
                if bits == 32 and base == 128:
                    check(mode=0)   # SDv2 SDSC (byte-addressed + CMD16)
                    check(mode=-1)  # SDv1 (CMD8 illegal + byte-addressed + CMD16)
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

        print("SD CMD24 write + CMD17 readback (SDHC / SDv2-SDSC / SDv1)", flush=True)
        test_sd_write_readback(work, z80)


if __name__ == "__main__":
    main()
