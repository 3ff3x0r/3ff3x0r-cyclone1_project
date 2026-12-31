"""End-to-end Z80 verification of /APPS/FLASH.BIN launched via MENU.BIN.

Requires a superzazu/z80 checkout (Z80_DIR or /tmp/trh-tools/z80) and mtools.
"""
import os
from pathlib import Path
import random
import re
import struct
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
BOOT_HEX = ROOT / "firmware/menu/boot.hex"
MENU_BIN = ROOT / "firmware/menu/MENU.BIN"
FLASH_BIN = HERE / "FLASH.BIN"

BITREV = bytes(int(f"{i:08b}"[::-1], 2) for i in range(256))


def bitrev_bytes(data: bytes) -> bytes:
    return data.translate(BITREV)


def make_pof(device_name: str, raw_512k: bytes) -> bytes:
    """Build an Altera Quartus II 11.0 SP1-compatible EPCS4 .POF file."""
    assert len(raw_512k) == 524288
    p1 = b"Quartus II Programmer Version 11.0 Build 208\x00"
    p2 = device_name.encode("ascii") + b"\x00"
    p3 = b"TestCore\x00"
    p17 = b"\x00\x00\x00\x00\x00\x00\x00\x00\x40\x00\x01\x00" + raw_512k
    p8 = struct.pack("<H", sum(raw_512k) & 0xFFFF)

    packets = [(1, p1), (2, p2), (3, p3), (17, p17), (8, p8)]
    out = bytearray(b"POF\x00")
    out += struct.pack("<II", 0x00010000, len(packets))
    for tag, payload in packets:
        out += struct.pack("<HI", tag, len(payload))
        out += payload
    return bytes(out)


def make_cyclone1_payload(seed: int, msb_first: bool = False) -> bytes:
    """Create a realistic 512 KiB EP1C12 image (~24 KiB active + trailing 0xFF)."""
    rng = random.Random(seed)
    buf = bytearray(b"\xff" * 524288)
    # Leading 16 x 0xFF + Cyclone I sync bytes (LSB-first 6A D6 FF 7F or MSB-first 56 6B FF FE)
    sync = bytes([0x56, 0x6B, 0xFF, 0xFE]) if msb_first else bytes([0x6A, 0xD6, 0xFF, 0x7F])
    buf[16:20] = sync
    buf[20:4096] = rng.randbytes(4096 - 20)
    # Also place non-FF data in sector 2 (0x020000) and sector 7 (0x07FF00) to test full span
    buf[0x020000:0x020400] = rng.randbytes(1024)
    buf[0x07FF00:0x080000] = rng.randbytes(256)
    return bytes(buf)


def make_fat_card(img: Path, files: dict[str, bytes]):
    with img.open("wb") as f:
        f.truncate(64 * 1024 * 1024)
    subprocess.run(["mkfs.fat", "-F", "32", "-f", "1", str(img)],
                   check=True, stdout=subprocess.DEVNULL)
    created = set()
    with tempfile.TemporaryDirectory() as st:
        stage_dir = Path(st)
        for rel, data in files.items():
            parts = rel.strip("/").split("/")
            for i in range(1, len(parts)):
                d = "/".join(parts[:i])
                if d not in created:
                    subprocess.run(["mmd", "-i", str(img), f"::/{d}"], check=True)
                    created.add(d)
            local = stage_dir / parts[-1]
            local.write_bytes(data)
            subprocess.run(["mcopy", "-i", str(img), str(local), f"::/{rel}"], check=True)


def run_sim(runner: Path, card: Path, flash_out: Path, keys: str,
            silicon_id: int = 0x12, init_bp: int = 0x00) -> dict[str, int]:
    out = subprocess.check_output(
        [str(runner), str(BOOT_HEX), str(card), str(flash_out),
         keys, f"{silicon_id:02x}", f"{init_bp:02x}"],
        text=True, timeout=120
    )
    print(out.strip(), flush=True)
    m = re.search(r"RESULT (.+)", out)
    assert m, f"Missing RESULT: {out}"
    res = {}
    for pair in m.group(1).split():
        k, v = pair.split("=")
        if k == "keys":
            u, t = v.split("/")
            res["keys_used"], res["keys_total"] = int(u), int(t)
        else:
            res[k] = int(v, 16 if k == "pc" else 10)
    return res


def main():
    z80_dir = Path(os.environ.get("Z80_DIR", "/tmp/trh-tools/z80"))
    if not (z80_dir / "z80.c").is_file():
        raise SystemExit(f"superzazu/z80 not found at {z80_dir}")
    assert FLASH_BIN.is_file(), "Run build_flash.py first"

    pof_raw = make_cyclone1_payload(101, msb_first=False)
    pof_good = make_pof("EPCS4", pof_raw)
    pof_bad_dev = make_pof("EPCS16", pof_raw)
    pld_lsb = make_cyclone1_payload(303, msb_first=False)
    rpd_msb = make_cyclone1_payload(202, msb_first=True)
    rpd_bad_sync = bytes([0xAA]) * 524288

    # Menu nav: Tools (5 downs + Enter) -> SD apps (/APPS) (12 downs + Enter) -> FLASH.BIN (Enter)
    LAUNCH_FLASH = "DDDDDE" + "D" * 12 + "E" + "E"

    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        runner = work / "sim_flash"
        subprocess.run(
            ["cc", "-std=gnu99", "-O2", "-I", str(z80_dir),
             str(HERE / "sim_runner.c"), str(z80_dir / "z80.c"), "-o", str(runner)],
            check=True
        )

        card = work / "card.img"
        # Root dirs/files matching .POF/.PLD/.RPD sorted:
        # 0: APPS (dir), 1: BADDEV.POF, 2: BADSYNC.RPD, 3: CORE.POF, 4: OCMMSX.PLD, 5: RAWMSB.RPD
        make_fat_card(card, {
            "MENU.BIN": MENU_BIN.read_bytes(),
            "APPS/FLASH.BIN": FLASH_BIN.read_bytes(),
            "BADDEV.POF": pof_bad_dev,
            "BADSYNC.RPD": rpd_bad_sync,
            "CORE.POF": pof_good,
            "OCMMSX.PLD": pld_lsb,
            "RAWMSB.RPD": rpd_msb,
        })

        # Case 1: Full .POF flash with BP protection initially set (0x1C) -> unlock,
        #         erase 8 sectors, program bit-reversed pages, verify 512 KiB, return to MENU.BIN!
        print("Case 1: End-to-end MENU -> /APPS/FLASH.BIN -> EPCS4 .POF flash + verify + return")
        f1 = work / "flash1.bin"
        keys1 = (
            LAUNCH_FLASH
            + "DDDE"  # Select CORE.POF (index 3)
            + "Y"     # Confirm FLASH
            + "E"     # Dismiss "FLASH COMPLETE" -> return cleanly to /MENU.BIN
        )
        res1 = run_sim(runner, card, f1, keys1, silicon_id=0x12, init_bp=0x1c)
        assert res1["launched"] == 1 and res1["returned_menu"] == 1
        assert res1["wrsr"] == 1, "Should clear initial BP protection via WRSR"
        assert res1["erases"] == 8, "Should erase all 8 x 64 KiB sectors"
        assert res1["pages"] == 21, f"Expected 21 non-FF pages programmed, got {res1['pages']}"
        assert res1["oe_en"] == 0, "ASMI bridge must be parked (OE_EN=0) on exit"
        assert f1.read_bytes() == bitrev_bytes(pof_raw), "EPCS4 flash contents mismatch bit-reversed POF!"
        print("PASS Case 1")

        # Case 2: Raw MSB-first .RPD (no double bit-reversal!)
        print("Case 2: Raw MSB-first 512 KiB .RPD flash + verify + return")
        f2 = work / "flash2.bin"
        keys2 = LAUNCH_FLASH + "DDDDDE" + "Y" + "E"  # RAWMSB.RPD (index 5)
        res2 = run_sim(runner, card, f2, keys2, silicon_id=0x12, init_bp=0x00)
        assert res2["launched"] == 1 and res2["returned_menu"] == 1
        assert res2["erases"] == 8 and res2["wrsr"] == 0 and res2["oe_en"] == 0
        assert f2.read_bytes() == rpd_msb, "EPCS4 flash contents mismatch MSB-first RPD!"
        print("PASS Case 2")

        # Case 2b: OCM 512 KiB .PLD (LSB-first bit-reversed Cyclone I image)
        print("Case 2b: OCM 512 KiB .PLD flash + verify + return")
        f2b = work / "flash2b.bin"
        keys2b = LAUNCH_FLASH + "DDDDE" + "Y" + "E"  # OCMMSX.PLD (index 4)
        res2b = run_sim(runner, card, f2b, keys2b, silicon_id=0x12, init_bp=0x00)
        assert res2b["launched"] == 1 and res2b["returned_menu"] == 1
        assert res2b["erases"] == 8 and res2b["wrsr"] == 0 and res2b["oe_en"] == 0
        assert f2b.read_bytes() == bitrev_bytes(pld_lsb), "EPCS4 flash contents mismatch OCM PLD!"
        print("PASS Case 2b")

        # Case 3: Safety guards — reject BADDEV.POF, reject BADSYNC.RPD, cancel on confirmation,
        #         and exit cleanly with 0 erases / 0 writes!
        print("Case 3: Safety guards (EPCS16 POF reject, bad sync reject, cancel confirm)")
        f3 = work / "flash3.bin"
        keys3 = (
            LAUNCH_FLASH
            + "DE" + "E"     # BADDEV.POF (index 1) -> rejected notice -> dismiss
            + "DDE" + "E"    # BADSYNC.RPD (index 2) -> rejected notice -> dismiss
            + "DDDE" + "B"   # CORE.POF (index 3) -> confirm screen -> Esc cancel!
            + "B"            # Esc browser -> clean return to /MENU.BIN
        )
        res3 = run_sim(runner, card, f3, keys3, silicon_id=0x12, init_bp=0x00)
        assert res3["launched"] == 1 and res3["returned_menu"] == 1
        assert res3["erases"] == 0 and res3["pages"] == 0 and res3["oe_en"] == 0
        assert f3.read_bytes() == bytes([0xAA]) * 524288, "Flash must remain completely untouched"
        print("PASS Case 3")

        # Case 4: Wrong EPCS4 Silicon ID (0xFF) blocks flashing completely
        print("Case 4: Wrong Silicon ID (0xFF != 0x12) blocks flashing")
        f4 = work / "flash4.bin"
        keys4 = LAUNCH_FLASH + "DDDE" + "Y" + "B"  # Confirm screen blocks on bad ID, 'Y' dismisses, Esc exits
        res4 = run_sim(runner, card, f4, keys4, silicon_id=0xff, init_bp=0x00)
        assert res4["launched"] == 1 and res4["returned_menu"] == 1
        assert res4["erases"] == 0 and res4["pages"] == 0 and res4["oe_en"] == 0
        print("PASS Case 4")

        print("ALL 5 END-TO-END /APPS/FLASH.BIN Z80 TESTS PASSED")


if __name__ == "__main__":
    main()
