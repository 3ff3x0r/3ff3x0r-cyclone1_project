"""Build BANKTEST.NEX with sjasmplus and the menu's 5x7 font."""
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PAGES = (0, 1, 10, 11, 14, 15, 16, 17, 26, 27, 28, 29, 30, 31, 126, 127)
GLYPHS = "0123456789ABCDEFYNPSIL"


def pixels(x, y):
    return 0x4000 + ((y & 24) << 8) + ((y & 7) << 5) + x


def signature(page):
    return 0x80 | page, 0x7f ^ page


def build(folder):
    source = (ROOT / "firmware/menu/ui.c").read_text().split("font[][7] = {")[1].split("};")[0]
    font = [bytes(int(n) << 2 for n in row.split(",")).ljust(8, b"\0")
            for row in re.findall(r"\{([0-9,]+)\}", source)]
    screen = bytearray(6912)
    table = []
    markers = []
    registers = []
    ports = []

    def label(x, y, msg, color=71):
        assert x + len(msg) <= 32
        for col, char in enumerate(msg, x):
            for line, val in enumerate(font[ord(char)-32]):
                screen[pixels(col, y) - 0x4000 + 256*line] = val
            screen[6144 + y*32 + col] = color

    def check(y, offset, expected, columns, tag=0):
        # Row descriptor: result pointer, expected word, screen and attribute
        # addresses for the first reading, number of probes and alias tag.
        label(17, y, " " * 14)
        table.append(f"    dw results+{offset},{expected},{pixels(17,y)},{0x5800+y*32+17}")
        table.append(f"    db {columns},{tag}")

    label(0, 0, " TRHMSX   NEX BANK TEST V3      ", 79)
    label(0, 1, "ID PG  ADDR WANT REG  PORT TAG", 69)
    for index, page in enumerate(PAGES):
        row = index + 2
        slot = 6 + page % 2
        start = slot * 8192
        first, last = signature(page)
        # Decimal row number encoded as two displayable hexadecimal digits.
        tag = int(f"{index+1:02}", 16)
        offset = 6 + 5*index
        label(0, row, f"{index+1:02} {page:3} {start:04X} {first:02X}{last:02X}")
        check(row, offset, first*256 + last, 3, tag)
        markers += [f"    MMU {slot},{page},${start:04x}", f"    db {first}",
                    f"    ORG ${start+8191:04x}", f"    db {last}"]
        registers.append(f"    probe_reg {page},{slot},{start},{offset},{tag}")
        ports.append(f"    probe_port {page},{slot},{start},{offset}")

    # The initial 16 KiB windows span two consecutive 8 KiB pages.
    def initial_window(page):
        return (signature(page)[0] << 8) | signature(page + 1)[1]

    for i, (name, want) in enumerate([("STACK SP", 0xbf00), ("RAM 4000", initial_window(10)),
                                      ("RAM C000", initial_window(0))]):
        label(0, 18+i, f"{17+i} {name:<9}{want:04X}")
        check(18+i, 2*i, want, 1)
    label(0, 21, "RESULT", 70)
    label(0, 22, "HEX PAIRS = FIRST / LAST BYTE", 69)
    label(0, 23, "TAG AT +0100 MUST MATCH ID", 69)
    for name, rows in (("rows", table), ("markers", markers), ("reg", registers),
                       ("port", ports)):
        (folder / f"{name}.asm").write_text("\n".join(rows) + "\n")
    (folder / "screen.bin").write_bytes(screen)
    (folder / "digits.bin").write_bytes(b"".join(font[ord(c)-32] for c in GLYPHS))
    subprocess.run(["sjasmplus", str(Path(__file__).with_name("banktest.asm").resolve())],
                   cwd=folder, check=True)
    return (folder / "BANKTEST.NEX").read_bytes()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        Path("BANKTEST.NEX").write_bytes(build(Path(tmp)))
