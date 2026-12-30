"""End-to-end Z80 tests for stage-1 boot.hex -> stage-2 MENU.BIN."""
import os
from pathlib import Path
import random
import re
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
BOOT_HEX = ROOT / "firmware/menu/boot.hex"
MENU_BIN = ROOT / "firmware/menu/MENU.BIN"


def make_fat_card(img: Path, files: dict[str, bytes], fat_bits: int = 32):
    """Create a formatted FAT card and copy files/directories using mtools."""
    size_mb = 64
    with img.open("wb") as f:
        f.truncate(size_mb * 1024 * 1024)
    subprocess.run(["mkfs.fat", "-F", str(fat_bits), "-f", "1", str(img)],
                   check=True, stdout=subprocess.DEVNULL)
    created_dirs = set()
    with tempfile.TemporaryDirectory() as stage:
        stage_dir = Path(stage)
        for rel, data in files.items():
            parts = rel.strip("/").split("/")
            for i in range(1, len(parts)):
                d = "/".join(parts[:i])
                if d not in created_dirs:
                    subprocess.run(["mmd", "-i", str(img), f"::/{d}"], check=True)
                    created_dirs.add(d)
            local = stage_dir / parts[-1]
            local.write_bytes(data)
            subprocess.run(["mcopy", "-i", str(img), str(local), f"::/{rel}"], check=True)


def run_case(runner: Path, card: Path, sdram: Path, keys: str, recovery: int = 0) -> dict[str, int]:
    out = subprocess.check_output(
        [str(runner), str(BOOT_HEX), str(card), str(sdram), keys, str(recovery)],
        text=True, timeout=60
    )
    print(out.strip(), flush=True)
    m = re.search(r"RESULT (.+)", out)
    assert m, f"Missing RESULT line: {out}"
    res = {}
    for pair in m.group(1).split():
        k, v = pair.split("=")
        if k == "keys":
            u, t = v.split("/")
            res["keys_used"] = int(u)
            res["keys_total"] = int(t)
        else:
            res[k] = int(v, 16 if k in ("diag", "cfg", "prof", "opt", "pc") else 10)
    return res


def main():
    if "Z80_DIR" not in os.environ:
        raise SystemExit("Point Z80_DIR to a superzazu/z80 checkout. See tests/menu/app/README.md")
    if not MENU_BIN.exists():
        raise SystemExit("Build firmware/menu/MENU.BIN first via firmware/menu/build_menu.py")

    z80 = Path(os.environ["Z80_DIR"]).resolve()
    rng = random.Random(20261230)

    tk90x_rom = rng.randbytes(16384)
    pent_rom = rng.randbytes(32768)
    trdos_rom = rng.randbytes(16384)
    plus2a_rom = rng.randbytes(65536)
    tap_good = rng.randbytes(12345)          # Deliberately non-sector-aligned
    tap_big = rng.randbytes(524289)          # 1 byte over 512 KiB limit
    trd_good = rng.randbytes(655360)         # Exact 640 KiB TRD
    trd_bad = rng.randbytes(655359)          # 1 byte short

    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        runner = work / "runmenu"
        subprocess.run(
            ["cc", "-std=c99", "-O2", "-I", str(z80),
             str(HERE / "runner.c"), str(z80 / "z80.c"), "-o", str(runner)],
            check=True
        )

        card = work / "card.img"
        make_fat_card(card, {
            "MENU.BIN": MENU_BIN.read_bytes(),
            "ROMS/TK90X.ROM": tk90x_rom,
            "ROMS/PENTAGON.ROM": pent_rom,
            "ROMS/TRDOS.ROM": trdos_rom,
            "ROMS/PLUS2A.ROM": plus2a_rom,
            "TAPES/GAME.TAP": tap_good,
            "TAPES/BIG.TAP": tap_big,
            "DISKS/DEMO.TRD": trd_good,
            "DISKS/SHORT.TRD": trd_bad,
        }, fat_bits=32)

        # Case 1: Cold boot -> auto-finds TK90X.ROM -> Browse SD -> TAPES/ -> GAME.TAP -> Start machine
        # Root dirs are sorted first: DISKS(0), ROMS(1), TAPES(2), then files.
        # Inside TAPES: ..(0), GAME.TAP(1), BIG.TAP(2).
        # Home: Start(0), Browse(1), Machine&ROM(2), TR-DOS(3), Calc(4), Tools(5)
        print("Case 1: Cold boot + subfolder TAP browse + TK90X 60Hz launch")
        sdram = work / "sdram1.bin"
        keys = (
            "DE"      # Browse SD card
            "DDE"     # Open TAPES/ (dirs A-Z: DISKS=0, ROMS=1, TAPES=2)
            "DDE"     # Select GAME.TAP (..=0, BIG.TAP=1, GAME.TAP=2)
            "E"       # Dismiss "TAP ready" notice
            "UE"      # Move up to Start machine and launch!
        )
        res = run_case(runner, card, sdram, keys, recovery=0)
        assert res["stage2"] == 1 and res["committed"] == 1 and res["err"] == 0
        assert res["cfg"] == ((1 << 6) | (4 << 3) | 1)  # 48K, TK90X 60Hz, paging 1
        assert res["prof"] == ((7 << 4) | 0x1)          # profile 7, ROM mask 0001
        assert res["opt"] == 0x00                       # PSG 0, disk 0, IF2, joy1_b 0
        assert res["taplen"] == len(tap_good)
        mem = sdram.read_bytes()
        assert mem[0x030000:0x034000] == tk90x_rom, "TK90X ROM mismatch"
        assert mem[0x080000:0x080000 + len(tap_good)] == tap_good, "TAP data mismatch"
        assert mem[0x080000 + len(tap_good)] == 0xA5, "Overran TAP length"
        assert mem[0x014000:0x018000] == bytes(0x4000), "Bank 5 not cleared"
        assert mem[0x008000:0x00C000] == bytes(0x4000), "Bank 2 not cleared"
        assert mem[0x000000:0x004000] == bytes(0x4000), "Bank 0 not cleared"
        print("PASS Case 1")

        # Case 2: F12 recovery return -> restores TK90X+GAME.TAP -> Tools:
        # change Input map to Kempston (1), Joy1 B -> Kempston B2 (3), Joy2 B -> Space (1),
        # AY sound -> On (1), run Input monitor, VGA test, Speaker check, Recovery guide -> Start machine!
        print("Case 2: F12 state restore + Settings & tools + Kempston/AY launch")
        keys = (
            "DDDDDE"  # Open Settings and tools (item 5)
            "E"       # Input map: 0 -> 1 (P1 Kemp + P2 IF2)
            "DEEE"    # Joy 1 B: 0 -> 1 -> 2 -> 3 (Kempston B2)
            "DE"      # Joy 2 B: 0 -> 1 (Space)
            "DE"      # AY sound: 0 -> 1 (Enabled)
            "DDE"     # Input monitor (item 5)
            "B"       # Exit Input monitor (Esc)
            "DE"      # VGA test pattern (item 6)
            "E"       # Exit VGA test
            "DE"      # Speaker check (item 7)
            "B"       # Exit Speaker check
            "DDE"     # Core recovery guide (item 9)
            "E"       # Exit recovery guide
            "B"       # Back to home screen
            "DE"      # Wait: sel on Home was 5 (Tools), Down wraps to 0 (Start machine)!
        )
        res = run_case(runner, card, sdram, keys, recovery=1)
        assert res["stage2"] == 1 and res["committed"] == 1 and res["err"] == 0
        assert res["prof"] == ((7 << 4) | 0x1)
        assert res["opt"] == ((1 << 7) | (0 << 5) | (1 << 3) | (3 << 1))
        assert res["joy2b"] == 1
        assert res["taplen"] == len(tap_good)  # Restored across F12!
        assert res["spk"] >= 2, "Speaker test did not toggle audio"
        print("PASS Case 2")

        # Case 3: Reject oversized TAP (>512K) and short TRD (!=640K) without touching SDRAM media!
        print("Case 3: Reject oversized TAP and short TRD safely")
        sdram3 = work / "sdram3.bin"
        keys = (
            "DE"      # Browse SD card
            "DDE"     # Open TAPES/
            "DE"      # Select BIG.TAP (..=0, BIG.TAP=1 -> rejected!)
            "E"       # Dismiss error notice
            "DE"      # Browse SD card again
            "E"       # Open DISKS/ (item 0)
            "DDE"     # Select SHORT.TRD (..=0, DEMO.TRD=1, SHORT.TRD=2 -> rejected!)
            "E"       # Dismiss error notice
        )
        res = run_case(runner, card, sdram3, keys, recovery=0)
        assert res["stage2"] == 1 and res["committed"] == 0
        mem3 = sdram3.read_bytes()
        assert mem3[0x060000:0x100000] == bytes([0xA5]) * 0xA0000, "Media SDRAM modified on rejected files"
        print("PASS Case 3")

        # Case 4: Pentagon 128 + TR-DOS (.TRD 640K) end-to-end staging & commit
        print("Case 4: TR-DOS / Pentagon 128 with 640K TRD")
        sdram4 = work / "sdram4.bin"
        keys = (
            "DDDE"    # Open TR-DOS (item 3; auto-loads PENTAGON.ROM + TRDOS.ROM)
            "E"       # Select TRD disk (item 0)
            "E"       # Open DISKS/ (dir 0)
            "DE"      # Select DEMO.TRD (..=0, DEMO.TRD=1)
            "DDDDE"   # Start Pentagon + TR-DOS (item 4)
        )
        res = run_case(runner, card, sdram4, keys, recovery=0)
        assert res["stage2"] == 1 and res["committed"] == 1 and res["err"] == 0
        assert res["cfg"] == ((2 << 6) | (5 << 3) | 4)  # 128K, Pentagon timing 5, paging 4
        assert res["prof"] == ((8 << 4) | 0x7)          # profile 8, ROM slots 0,1,2 valid
        assert res["opt"] == ((1 << 7) | (2 << 5))      # PSG 1, disk_kind 2 (Beta Disk)
        assert res["taplen"] == 0                       # TAP ejected when TRD mounted
        mem4 = sdram4.read_bytes()
        assert mem4[0x030000:0x038000] == pent_rom, "Pentagon ROM mismatch"
        assert mem4[0x038000:0x03C000] == trdos_rom, "TR-DOS ROM mismatch"
        assert mem4[0x060000:0x100000] == trd_good, "TRD disk mismatch"
        assert mem4[0x000000:0x020000] == bytes(0x20000), "128K guest RAM not cleared"
        print("PASS Case 4")

        # Case 5: Calculator arithmetic + Spectrum +2A 64K ROM (4 slots) + SD retry
        print("Case 5: Calculator + Spectrum +2A (64K ROM) + Retry SD")
        sdram5 = work / "sdram5.bin"
        keys = (
            "DDDDE"   # Open Calculator (item 4)
            "12+34E"  # Compute 12 + 34 = 46
            "H"       # Cycle base to HEX
            "B"       # Exit Calculator
            "DE"      # Open Tools (item 5)
            "DDDDDDDDE"  # Retry SD card (item 8)
            "E"       # Dismiss "SD card mounted"
            "B"       # Back to Home
            "DDDE"    # From Tools (5): +3 wraps to Machine and ROM (2)
            "E"       # Choose machine (item 0)
            "DDDDDDDE"# Select Spectrum +2A (index 7; auto-loads PLUS2A.ROM!)
            "B"       # Back to Home
            "UUE"     # From Machine&ROM (2) -> Start machine (0) and launch!
        )
        res = run_case(runner, card, sdram5, keys, recovery=0)
        assert res["stage2"] == 1 and res["committed"] == 1 and res["err"] == 0
        assert res["cfg"] == ((2 << 6) | (2 << 3) | 3)  # 128K, +2A timing 2, paging 3
        assert res["prof"] == ((5 << 4) | 0xF)          # profile 5 (+2A), 4 ROM slots
        assert res["opt"] == (1 << 7)                   # PSG 1, disk 0
        assert res["remounts"] >= 2                     # Stage-1 + Tools Retry SD
        mem5 = sdram5.read_bytes()
        assert mem5[0x030000:0x040000] == plus2a_rom, "+2A 64K ROM mismatch"
        assert mem5[0x000000:0x020000] == bytes(0x20000), "+2A 128K RAM not cleared"
        print("PASS Case 5")

        print("ALL STAGE-2 MENU TESTS PASSED")


if __name__ == "__main__":
    main()
