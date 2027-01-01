"""Boot NEXLOAD from FAT and compare the loaded pages to the actual RTL translation.

Run with Z80_DIR pointing to superzazu/z80 and pass BANKTEST.NEX on the command line.
Additional V1.0-1.2 files may contain ULA and 256x192 Layer 2 screens.
"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
MENU_TEST = ROOT / "tests/menu/app"
sys.path.insert(0, str(MENU_TEST))
from run import MENU_BIN, make_fat_card, run_case


def rtl_addresses(work):
    rtl = (ROOT / "rtl/core/core_subsystem.v").read_text()
    start = rtl.index("function [8:0] mmu_page_to_base")
    end = rtl.index("endfunction", start) + len("endfunction")
    source = work / "pages.v"
    source.write_text(f"""module pages;
{rtl[start:end]}
integer p;
initial for (p=0; p<128; p=p+1)
    $display("%0d", mmu_page_to_base(p[6:0]));
endmodule
""")
    subprocess.run(["iverilog", "-g2001", "-o", work / "pages", source], check=True)
    output = subprocess.check_output(["vvp", work / "pages"], text=True)
    addresses = [int(base)*8192 for base in output.splitlines()]
    assert len(set(addresses)) == 128
    return addresses


def verify(work, addresses, filename):
    data = filename.read_bytes()
    sd = work / "sd.img"
    ram = work / (filename.name + ".ram")
    ram.unlink(missing_ok=True)
    make_fat_card(sd, {
        "MENU.BIN": MENU_BIN.read_bytes(),
        "APPS/NEXLOAD.BIN": (ROOT / "firmware/apps/nexload/NEXLOAD.BIN").read_bytes(),
        "ROMS/128.ROM": bytes(32768),
        "SPECTRUM/DEMO.NEX": data,
    })
    keys = "D"*5 + "E" + "D"*13 + "EE"
    # On relaunch the browser must return to SPECTRUM/DEMO.NEX. Select
    # readback on the second run. The runner preserves SDRAM between boots.
    for suffix in ("DDEEE", "ERE"):
        result, snap = run_case(work / "cpu", sd, ram, keys + suffix)
        assert result["committed"] and result["joy2b"] & 16
        assert result["keys_used"] == len(keys + suffix)
        assert int(snap["pc"], 16) == int.from_bytes(data[14:16], "little")
        assert int(snap["sp"], 16) == int.from_bytes(data[12:14], "little")
        assert int(snap["p7ffd"], 16) == 16 | data[139]
        assert int(snap["border"]) == data[11] & 7
        if data[10] & 1:
            assert (snap["l2bank"], snap["l2access"]) == ("09", "02")
        else:
            assert snap["l2access"] == "00"
        memory = ram.read_bytes()
        assert memory[0x51005] == (suffix == "ERE")
        verify_pages(data, memory, addresses)
    print(f"PASS {filename.name} ({data[9]*2} pages, SDRAM gap intact)")


def verify_pages(data, memory, addresses):
    offset = 512
    pages = {}
    if data[10] & 1:
        palette = bytes(range(256))
        if not data[10] & 128:
            palette = data[offset:offset+512:2]
            offset += 512
        for page in range(18, 24):
            pages[page] = data[offset:offset+8192].translate(palette)
            offset += 8192
    if data[10] & 2:
        pages[10] = data[offset:offset+6912]
        offset += 6912
    for bank in (5, 2, 0, 1, 3, 4, *range(6, 64)):
        if not data[18+bank]:
            continue
        for page in (2*bank, 2*bank+1):
            pages[page] = data[offset:offset+8192]
            offset += 8192
    for page, expected in pages.items():
        base = addresses[page]
        assert memory[base:base+len(expected)] == expected, (page, hex(base))
    assert offset <= len(data)
    assert memory[0x2d8000:0x2e0000] == bytes([0xa5])*32768


if __name__ == "__main__":
    if not sys.argv[1:]:
        raise SystemExit("Usage: verify_nex.py BANKTEST.NEX [other.nex ...]")
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        z80 = Path(os.environ["Z80_DIR"])
        subprocess.run(["cc", "-O2", "-I", z80, MENU_TEST / "runner.c",
                        z80 / "z80.c", "-o", work / "cpu"], check=True)
        addresses = rtl_addresses(work)
        for arg in sys.argv[1:]:
            verify(work, addresses, Path(arg))
