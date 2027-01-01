"""Rebuild LAYER2 and DMADEMO as both 48K SNA and self-contained NEX files."""
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent


def build(tmp):
    subprocess.run(["sjasmplus", HERE / "layer2.asm"], cwd=tmp, check=True)
    subprocess.run([sys.executable, HERE / "make_dmademo.py"], cwd=tmp, check=True)
    header = bytearray(27)
    header[0] = 0x3f
    header[23:25] = b"\xfe\xff"
    header[25] = 1
    ram = bytearray(49152)
    ram[:6912] = (tmp / "ula.scr").read_bytes()
    code = (tmp / "layer.bin").read_bytes()
    ram[16384:16384+len(code)] = code
    ram[-2:] = b"\x00\x80"
    (tmp / "LAYER2.SNA").write_bytes(header + ram)

    # The NEX editions exercise both loading-screen paths. DMADEMO replaces
    # the loading image with its own scrolling layer immediately after entry.
    stripes = bytes(((x // 32) << 5) | ((y // 24) << 2) | ((x+y) >> 5 & 3)
                    for y in range(192) for x in range(256))
    (tmp / "stripes.bin").write_bytes(stripes)
    for name, screen in (("LAYER2", "SCR"), ("DMADEMO", "L2 40,0")):
        # Pages 40..45 hold assembler input only. Save banks 5,2,0 from SNA.
        src = tmp / "pack.asm"
        src.write_text(f"""    DEVICE ZXSPECTRUMNEXT
    MMU 2 7,40,$4000
    INCBIN "stripes.bin"
    MMU 2 3,10,$4000
    MMU 4 5,4
    MMU 6 7,0
    ORG $4000
    INCBIN "{name}.SNA",27
    SAVENEX OPEN "{name}.NEX",$8000,$bf00
    SAVENEX SCREEN {screen}
    SAVENEX BANK 5,2,0
    SAVENEX CLOSE
""")
        subprocess.run(["sjasmplus", src], cwd=tmp, check=True)
        for ext in ("SNA", "NEX"):
            path = tmp / f"{name}.{ext}"
            Path(path.name).write_bytes(path.read_bytes())


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        build(Path(tmp))
