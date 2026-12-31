"""End-to-end Z80 tests for stage-1 boot.hex -> stage-2 MENU.BIN."""
import binascii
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
SAVEMGR_BIN = ROOT / "firmware/apps/savemgr/SAVEMGR.BIN"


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


def run_case(runner: Path, card: Path, sdram: Path, keys: str, recovery: int = 0,
             snap_ports: str | None = None) -> tuple[dict[str, int], dict[str, str]]:
    cmd = [str(runner), str(BOOT_HEX), str(card), str(sdram), keys, str(recovery)]
    if snap_ports is not None:
        cmd.append(snap_ports)
    out = subprocess.check_output(cmd, text=True, timeout=60)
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
        elif k == "jmap":
            res[k] = v
        else:
            res[k] = int(v, 16 if k in ("diag", "cfg", "prof", "opt", "pc") else 10)
    snap = {}
    ms = re.search(r"SNAP (.+)", out)
    if ms:
        for pair in ms.group(1).split():
            k, v = pair.split("=")
            snap[k] = v
    return res, snap


def make_sna48(b5: bytes, b2: bytes, b0: bytes) -> bytes:
    """Build a 48K .SNA snapshot with PC=0x8234 pushed at SP=0xFF00."""
    b0_mut = bytearray(b0)
    b0_mut[0x3F00] = 0x34  # PC lo at 0xFF00
    b0_mut[0x3F01] = 0x82  # PC hi at 0xFF01
    hdr = struct.pack(
        "<BHHHHHHHHHBBHHBB",
        0x3B,          # I
        0x1122, 0x3344, 0x5566, 0x7788,  # HL', DE', BC', AF'
        0x99AA, 0xBBCC, 0xDDEE,          # HL, DE, BC
        0x5C3A, 0x4321,                  # IY, IX
        0x04,          # IFF2=1 -> EI
        0xA5,          # R (bit7=1, low7=0x25)
        0xAA55,        # AF (A=0xAA, F=0x55)
        0xFF00,        # SP (PC popped -> SP becomes 0xFF02)
        1,             # IM 1
        5,             # border 5
    )
    assert len(hdr) == 27
    return hdr + b5 + b2 + bytes(b0_mut)


def rle_z80(raw: bytes) -> bytes:
    """Compress a 16 KiB page using Z80 RLE (ED ED count value)."""
    out = bytearray()
    i, n = 0, len(raw)
    while i < n:
        b = raw[i]
        j = i + 1
        while j < n and raw[j] == b and (j - i) < 255:
            j += 1
        run = j - i
        if b == 0xED:
            if run >= 2:
                out.extend([0xED, 0xED, run, 0xED])
                i = j
            else:
                out.append(0xED)
                i += 1
                if i < n:
                    out.append(raw[i])
                    i += 1
        elif run >= 5:
            out.extend([0xED, 0xED, run, b])
            i = j
        else:
            out.append(b)
            i += 1
    return bytes(out)


def make_z80_128k(banks: list[bytes]) -> bytes:
    """Build a v3 128K .Z80 snapshot with RLE pages, 7FFDh=0x13, and AY regs."""
    ay_regs = bytes([0x11, 0x02, 0x33, 0x04, 0x55, 0x06, 0x07, 0x38,
                     0x0F, 0x0E, 0x0D, 0x10, 0x20, 0x08, 0x00, 0xAB])
    # 30-byte main header (PC=0 -> v2/v3)
    f1 = ((0xC3 >> 7) & 1) | (3 << 1)  # R[7]=1, border=3
    h30 = struct.pack(
        "<BBHHHHBBBH HHH BB HH BBB",
        0xFE, 0x45,        # A, F
        0x1234, 0x5678,    # BC, HL
        0x0000,            # PC=0 (v3)
        0xE123,            # SP
        0x3F, 0xC3 & 0x7F, # I, R[6:0]
        f1,                # flags1
        0x9ABC,            # DE
        0x2211, 0x4433, 0x6655,  # BC', DE', HL'
        0x88, 0x77,        # A', F'
        0x6789, 0xABCD,    # IY, IX
        1, 1,              # IFF1, IFF2
        2,                 # IM 2
    )
    assert len(h30) == 30
    ext = bytearray(54)
    struct.pack_into("<H", ext, 0, 0x6123)  # true PC
    ext[2] = 4          # hw_mode 4 = 128K (v3)
    ext[3] = 0x13       # port_7ffd = ROM1 + bank 3
    ext[5] = 0x04       # AY enabled
    ext[6] = 0x07       # ay_sel = 7
    ext[7:23] = ay_regs
    out = bytearray(h30 + struct.pack("<H", 54) + ext)
    for b in range(8):
        if b == 4:
            # Test uncompressed 0xFFFF block on bank 4
            out.extend(struct.pack("<HB", 0xFFFF, b + 3))
            out.extend(banks[b])
        else:
            comp = rle_z80(banks[b])
            out.extend(struct.pack("<HB", len(comp), b + 3))
            out.extend(comp)
    return bytes(out)


def make_demo_app() -> bytes:
    """Tiny CRC-16-checked on-SD Z80 app: writes 'OK' to 0x5800 and halts."""
    code = bytes([
        0x3E, 0x4F, 0x32, 0x00, 0x58,  # LD A,'O'; LD (5800h),A
        0x3E, 0x4B, 0x32, 0x01, 0x58,  # LD A,'K'; LD (5801h),A
        0x18, 0xFE,                    # JR $
    ])
    crc = binascii.crc_hqx(code, 0xFFFF)
    return code + struct.pack("<H", crc)


def main():
    if "Z80_DIR" not in os.environ:
        raise SystemExit("Point Z80_DIR to a superzazu/z80 checkout. See tests/menu/app/README.md")
    if not MENU_BIN.exists():
        raise SystemExit("Build firmware/menu/MENU.BIN first via firmware/menu/build_menu.py")

    z80 = Path(os.environ["Z80_DIR"]).resolve()
    rng = random.Random(20261230)

    tk90x_rom = rng.randbytes(16384)
    rom_128 = rng.randbytes(32768)
    pent_rom = rng.randbytes(32768)
    trdos_rom = rng.randbytes(16384)
    plus2a_rom = rng.randbytes(65536)
    tap_good = rng.randbytes(12345)
    tap_big = rng.randbytes(524289)
    trd_good = rng.randbytes(655360)
    trd_bad = rng.randbytes(655359)

    sna_b5 = rng.randbytes(16384)
    sna_b2 = rng.randbytes(16384)
    sna_b0 = rng.randbytes(16384)
    sna48 = make_sna48(sna_b5, sna_b2, sna_b0)

    # Make 128K banks with repeated runs + 0xED bytes to stress RLE decoder!
    z80_banks = []
    for b in range(8):
        chunk = bytearray(rng.randbytes(8192))
        chunk.extend(bytes([0x00]) * 4096)
        chunk.extend(bytes([0xED]) * 100)
        chunk.extend(bytes([0xED, 0x42, 0xED, 0xED, 0xED]))
        chunk.extend(rng.randbytes(16384 - len(chunk)))
        z80_banks.append(bytes(chunk))
    z80_128 = make_z80_128k(z80_banks)
    demo_app = make_demo_app()

    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        runner = work / "runmenu"
        subprocess.run(
            ["cc", "-std=gnu99", "-O2", "-I", str(z80),
             str(HERE / "runner.c"), str(z80 / "z80.c"), "-o", str(runner)],
            check=True
        )

        card = work / "card.img"
        make_fat_card(card, {
            "MENU.BIN": MENU_BIN.read_bytes(),
            "APPS/DEMO.BIN": demo_app,
            "APPS/SAVEMGR.BIN": SAVEMGR_BIN.read_bytes(),
            "SAVES/SAVE01.SNA": bytes(131103),
            "SAVES/SAVE02.SNA": bytes(49179),
            "DISKS/DEMO.TRD": trd_good,
            "DISKS/SHORT.TRD": trd_bad,
            "ROMS/TK90X.ROM": tk90x_rom,
            "ROMS/128.ROM": rom_128,
            "ROMS/PENTAGON.ROM": pent_rom,
            "ROMS/TRDOS.ROM": trdos_rom,
            "ROMS/PLUS2A.ROM": plus2a_rom,
            "SNAPS/CUBIX48.SNA": sna48,
            "SNAPS/GAME128.Z80": z80_128,
            "TAPES/GAME.TAP": tap_good,
            "TAPES/BIG.TAP": tap_big,
        }, fat_bits=32)

        # Root dirs A-Z: APPS(0), DISKS(1), ROMS(2), SAVES(3), SNAPS(4), TAPES(5)
        print("Case 1: Cold boot + subfolder TAP browse + TK90X 60Hz launch")
        sdram = work / "sdram1.bin"
        keys = (
            "DE"       # Browse SD card
            "DDDDDE"   # Open TAPES/ (dir 5)
            "DDE"      # Select GAME.TAP (..=0, BIG.TAP=1, GAME.TAP=2)
            "E"        # Dismiss "TAP ready" notice
            "UE"       # Move up to Start machine and launch!
        )
        res, _ = run_case(runner, card, sdram, keys, recovery=0)
        assert res["stage2"] == 1 and res["committed"] == 1 and res["err"] == 0
        assert res["cfg"] == ((1 << 6) | (4 << 3) | 1)
        assert res["prof"] == ((7 << 4) | 0x1)
        assert res["opt"] == 0x00
        assert res["joy2b"] == (2 << 6)  # vol_preset defaults to 2 (50%)
        assert res["taplen"] == len(tap_good)
        mem = sdram.read_bytes()
        assert mem[0x030000:0x034000] == tk90x_rom
        assert mem[0x080000:0x080000 + len(tap_good)] == tap_good
        assert mem[0x014000:0x018000] == bytes(0x4000)
        # Verify stage_and_commit() pre-staged the NMI saver stub at 0x04A166 + 0x04A1FE
        assert mem[0x04a166:0x04a16a] == bytes([0xed, 0x73, 0xdc, 0x00]), "NMI stub missing at 0x04A166"
        assert mem[0x04a1fe:0x04a200] == bytes([0x18, 0xfe]), "NMI done JR $ missing at 0x04A1FE"
        print("PASS Case 1")

        print("Case 2: F12 restore + Settings (Kempston, AY, Turbo, Volume, Diagnostics)")
        keys = (
            "DDDDDE"   # Settings and tools (item 5)
            "E"        # Input map (0) -> 1 (Kempston)
            "DDEEE"    # Joy 1 B (2) -> 3 (Kempston B2)
            "DE"       # Joy 2 B (3) -> 1 (Space)
            "DE"       # AY sound (4) -> 1 (Enabled)
            "DE"       # CPU speed (5): 0 -> 1 (Turbo)
            "DE"       # Volume (6): 2 (50%) -> 3 (25%)
            "DDDE"     # Skip DivMMC (7) & Eject (8) -> Input monitor (9)
            "B"        # Exit Input monitor
            "DE"       # VGA test (10)
            "E"        # Exit VGA test
            "DE"       # Speaker check (11)
            "B"        # Exit Speaker check
            "DDDE"     # Core recovery guide (14)
            "E"        # Exit recovery guide
            "B"        # Back to Home
            "DE"       # Wrap from Tools (5) -> Start machine (0)
        )
        res, _ = run_case(runner, card, sdram, keys, recovery=1)
        assert res["stage2"] == 1 and res["committed"] == 1 and res["err"] == 0
        assert res["opt"] == ((1 << 7) | (0 << 5) | (1 << 3) | (3 << 1))
        assert res["joy2b"] == ((3 << 6) | 0x04 | 1)  # vol=25%, turbo=1, joy2_b=1
        assert res["taplen"] == len(tap_good)
        assert res["spk"] >= 2
        print("PASS Case 2")

        print("Case 3: Reject oversized TAP and short TRD safely")
        sdram3 = work / "sdram3.bin"
        keys = (
            "DE"       # Browse SD card
            "DDDDDE"   # Open TAPES/ (dir 5)
            "DE"       # BIG.TAP (rejected)
            "E"
            "DE"       # Browse SD card
            "DE"       # Open DISKS/ (dir 1)
            "DDE"      # SHORT.TRD (rejected)
            "E"
        )
        res, _ = run_case(runner, card, sdram3, keys, recovery=0)
        assert res["stage2"] == 1 and res["committed"] == 0
        mem3 = sdram3.read_bytes()
        assert mem3[0x060000:0x100000] == bytes([0xA5]) * 0xA0000
        print("PASS Case 3")

        print("Case 4: TR-DOS / Pentagon 128 with 640K TRD")
        sdram4 = work / "sdram4.bin"
        keys = (
            "DDDE"     # TR-DOS
            "E"        # Select TRD disk
            "DE"       # Open DISKS/ (dir 1)
            "DE"       # DEMO.TRD
            "DDDDE"    # Start Pentagon + TR-DOS
        )
        res, _ = run_case(runner, card, sdram4, keys, recovery=0)
        assert res["stage2"] == 1 and res["committed"] == 1 and res["err"] == 0
        assert res["cfg"] == ((2 << 6) | (5 << 3) | 4)
        assert res["prof"] == ((8 << 4) | 0x7)
        assert res["opt"] == ((1 << 7) | (2 << 5))
        assert res["taplen"] == 0
        mem4 = sdram4.read_bytes()
        assert mem4[0x060000:0x100000] == trd_good
        print("PASS Case 4")

        print("Case 5: Custom Joy 1 remap preset + Spectrum +2A (64K ROM) + Retry SD")
        sdram5 = work / "sdram5.bin"
        keys = (
            "DDDDDE"            # Tools (item 5)
            "DE"                # Remap Joy 1 (item 1)
            "DDDDDDDE"          # Preset: Sinclair 67890 (item 7 -> applies preset + sets input_map=3)
            "E"                 # Dismiss notice
            "B"                 # Back to Tools (sel=1)
            "DDDDDDDDDDDE"      # Retry SD card (item 12)
            "E"                 # Dismiss notice
            "B"                 # Back to Home (sel=5)
            "UUUE"              # Machine and ROM (item 2)
            "E"
            "DDDDDDDE"          # Spectrum +2A (index 7)
            "B"
            "UUE"               # Start machine
        )
        res, _ = run_case(runner, card, sdram5, keys, recovery=0)
        assert res["stage2"] == 1 and res["committed"] == 1 and res["err"] == 0
        assert res["prof"] == ((5 << 4) | 0xF)
        assert ((res["opt"] >> 3) & 3) == 3, "Custom input map (3) not committed"
        assert res["jmap"] == "212224232038", f"Sinclair custom map mismatch: {res['jmap']}"
        assert res["remounts"] >= 2
        print("PASS Case 5")

        print("Case 6: Instant 48K .SNA snapshot load + full Z80 register stub execution")
        sdram6 = work / "sdram6.bin"
        keys = (
            "DE"       # Browse SD card
            "DDDDE"    # Open SNAPS/ (dir 4)
            "DE"       # Select CUBIX48.SNA (..=0, CUBIX48.SNA=1, GAME128.Z80=2)
            "E"        # Dismiss notice
            "UE"       # Start machine!
        )
        res, snap = run_case(runner, card, sdram6, keys, recovery=0)
        assert res["committed"] == 1 and res["err"] == 0
        assert (res["joy2b"] & 0x10) == 0x10, "snap_boot bit not set"
        mem6 = sdram6.read_bytes()
        assert mem6[0x014000:0x018000] == sna_b5, "SNA48 Bank 5 mismatch"
        assert mem6[0x008000:0x00C000] == sna_b2, "SNA48 Bank 2 mismatch"
        assert mem6[0x000000:0x003F00] == sna_b0[:0x3F00], "SNA48 Bank 0 mismatch"
        assert snap["pc"] == "8234" and snap["sp"] == "ff02"
        assert snap["af"] == "aa55" and snap["bc"] == "ddee" and snap["de"] == "bbcc" and snap["hl"] == "99aa"
        assert snap["af2"] == "7788" and snap["bc2"] == "5566" and snap["de2"] == "3344" and snap["hl2"] == "1122"
        assert snap["ix"] == "4321" and snap["iy"] == "5c3a"
        assert snap["i"] == "3b" and snap["r"] == "a5" and snap["im"] == "1" and snap["iff1"] == "1"
        assert snap["border"] == "5"
        print("PASS Case 6")

        print("Case 7: Instant 128K v3 compressed .Z80 snapshot + AY + 7FFDh stub execution")
        sdram7 = work / "sdram7.bin"
        keys = (
            "DE"       # Browse SD card
            "DDDDE"    # Open SNAPS/ (dir 4)
            "DDE"      # Select GAME128.Z80 (item 2 -> auto-switches to Sinclair 128K!)
            "E"        # Dismiss notice
            "UE"       # Start machine!
        )
        res, snap = run_case(runner, card, sdram7, keys, recovery=0)
        assert res["committed"] == 1 and res["err"] == 0
        assert res["prof"] == ((3 << 4) | 0x3), "Did not auto-select Sinclair 128K"
        assert (res["joy2b"] & 0x10) == 0x10
        mem7 = sdram7.read_bytes()
        for b in range(8):
            assert mem7[b * 16384 : (b + 1) * 16384] == z80_banks[b], f"Z80 128K Bank {b} mismatch"
        assert snap["pc"] == "6123" and snap["sp"] == "e123"
        assert snap["af"] == "fe45" and snap["bc"] == "1234" and snap["de"] == "9abc" and snap["hl"] == "5678"
        assert snap["af2"] == "8877" and snap["bc2"] == "2211" and snap["de2"] == "4433" and snap["hl2"] == "6655"
        assert snap["ix"] == "abcd" and snap["iy"] == "6789"
        assert snap["i"] == "3f" and snap["r"] == "c3" and snap["im"] == "2" and snap["iff1"] == "1"
        assert snap["border"] == "3" and snap["p7ffd"] == "13"
        assert snap["aysel"] == "7" and snap["ay0"] == "11" and snap["ay7"] == "38" and snap["ay15"] == "ab"
        print("PASS Case 7")

        print("Case 8: Modular on-SD app (/APPS/DEMO.BIN) CRC check & trampoline launch")
        sdram8 = work / "sdram8.bin"
        keys = (
            "DDDDDE"           # Tools (item 5)
            "DDDDDDDDDDDDDE"   # SD apps (/APPS) (item 13)
            "E"                # Launch DEMO.BIN (item 0 inside /APPS)
        )
        res, _ = run_case(runner, card, sdram8, keys, recovery=0)
        assert res["stage2"] == 1 and res["committed"] == 0
        mem8 = sdram8.read_bytes()
        # DEMO.BIN writes 'O','K' to 0x5800..0x5801 (Bank 5 at SDRAM 0x015800..0x015801)!
        assert mem8[0x015800:0x015802] == b"OK", f"DEMO.BIN did not run: {mem8[0x015800:0x015802]!r}"
        print("PASS Case 8")

        print("Case 9: F8 NMI freeze -> boot.hex Bank5 backup -> SAVEMGR (SDRAM slot + SD CMD24 .SNA + Resume)")
        sdram9 = work / "sdram9.bin"
        m9 = bytearray(sdram7.read_bytes())
        # Populate exact NMI register + AY frame at 0x04A1C0..0x04A1F0
        r_target = 0xA5
        r_raw = (r_target & 0x80) | ((r_target + 20) & 0x7F)
        nmi_frame = bytes([
            0x88, 0x77,  # F', A'
            0x22, 0x11,  # L', H'
            0x44, 0x33,  # E', D'
            0x66, 0x55,  # C', B'
            0xAA, 0x99,  # IYl, IYh
            0x88, 0x77,  # IXl, IXh
            0x66, 0x55,  # L, H
            0x44, 0x33,  # E, D
            0x22, 0x11,  # C, B
            0xFE, 0xCA,  # F, A
            0x04, 0x3F,  # IFF2=1 (bit 2), I=3Fh
            r_raw, 0x00, # R_raw, pad
            0x00, 0xE4,  # guest SP = E400h
            0x89, 0x67,  # guest PC = 6789h
        ])
        m9[0x04a1c0:0x04a1c0 + len(nmi_frame)] = nmi_frame
        ay_saved = bytes([0x34, 0x01, 0x22, 0x03, 0x44, 0x05, 0x06, 0x38,
                          0x0F, 0x0E, 0x0D, 0x10, 0x20, 0x08, 0xFF, 0xAB])
        m9[0x04a1e0:0x04a1f0] = ay_saved
        m9[0x04a1f0] = 0x01  # screen_backup_flag = 1 -> boot.hex backs up 0x014000..0x015FFF!
        sdram9.write_bytes(m9)

        # F4=13 (7FFDh), F5=00, F6=AB (IM=2, frozen=1, mic=0, beeper=1, border=3), F7=15 (psg=1, ay_sel=5)
        keys = (
            "UUE"       # MENU.BIN defaults to item 6 (Resume F8); move up 2 -> item 4 (Save / Load states)!
            "DE"        # SDRAM quick-save slots (item 1)
            "E"         # Slot 1
            "E"         # Save frozen state here (item 0)
            "E"         # Dismiss "Saved to SDRAM slot" notice
            "B"         # Back to SAVEMGR home (sel=1)
            "DE"        # SD .SNA slots (item 2)
            "E"         # SAVE01.SNA (128K)
            "E"         # Save frozen state to SD (CMD24)
            "E"         # Dismiss "Saved .SNA to SD card" notice
            "B"         # Back to SAVEMGR home (sel=2)
            "UUE"       # Resume frozen game (item 0) -> commits with snap_boot=1!
        )
        res, snap = run_case(runner, card, sdram9, keys, recovery=1, snap_ports="13:00:ab:15")
        assert res["committed"] == 1 and res["err"] == 0 and (res["joy2b"] & 0x10) == 0x10
        m9_out = sdram9.read_bytes()
        assert m9_out[0x04a1f0] == 0x00 or m9_out[0x04a1f0] == 0x00  # cleared by boot.hex & re-staged
        # Verify Bank 5 screen (0x014000..0x015FFF) survived boot.hex + MENU + SAVEMGR bit-exact!
        assert m9_out[0x014000:0x018000] == z80_banks[5], "Frozen Bank 5 screen was corrupted!"
        for b in range(8):
            assert m9_out[b * 16384:(b + 1) * 16384] == z80_banks[b], f"Frozen Bank {b} corrupted!"
        assert snap["pc"] == "6789" and snap["sp"] == "e400"
        assert snap["af"] == "cafe" and snap["bc"] == "1122" and snap["de"] == "3344" and snap["hl"] == "5566"
        assert snap["af2"] == "7788" and snap["bc2"] == "5566" and snap["de2"] == "3344" and snap["hl2"] == "1122"
        assert snap["ix"] == "7788" and snap["iy"] == "99aa"
        assert snap["i"] == "3f" and snap["r"] == "a5" and snap["im"] == "2" and snap["iff1"] == "1"
        assert snap["border"] == "3" and snap["p7ffd"] == "13"
        assert snap["aysel"] == "5" and snap["ay0"] == "34" and snap["ay7"] == "38" and snap["ay15"] == "ab"
        print("PASS Case 9")

        print("Case 10: Load SDRAM Quick-Save Slot 1 after clobbering all guest RAM (fast load, no slow RAM CRC)")
        sdram10 = work / "sdram10.bin"
        m10 = bytearray(m9_out)
        m10[0x000000:0x020000] = bytes([0x55]) * 0x20000  # clobber ALL guest RAM!
        sdram10.write_bytes(m10)
        keys = (
            "DDDDE"             # Save / Load states (item 4 on Home!) -> launches /APPS/SAVEMGR.BIN
            "E"                 # Not frozen -> defaults to item 1 (SDRAM quick-save slots)
            "E"                 # Slot 1
            "E"                 # Not frozen, occupied -> defaults to item 1 (Load and resume slot)
        )
        res, snap = run_case(runner, card, sdram10, keys, recovery=1, snap_ports="00:00:00:00")
        assert res["committed"] == 1 and res["err"] == 0 and (res["joy2b"] & 0x10) == 0x10
        m10_out = sdram10.read_bytes()
        for b in range(8):
            assert m10_out[b * 16384:(b + 1) * 16384] == z80_banks[b], f"SDRAM slot Bank {b} mismatch!"
        assert snap["pc"] == "6789" and snap["sp"] == "e400" and snap["af"] == "cafe"
        assert snap["p7ffd"] == "13" and snap["border"] == "3" and snap["ay0"] == "34" and snap["aysel"] == "5"
        print("PASS Case 10")

        print("Case 11: Load SD SAVE01.SNA (128K written via CMD24) from cold boot")
        sdram11 = work / "sdram11.bin"
        keys = (
            "DDDDE"             # Save / Load states (item 4 on Home!) -> launches /APPS/SAVEMGR.BIN
            "DE"                # SD .SNA slots (item 2, since cursor started at 1)
            "E"                 # SAVE01.SNA
            "E"                 # Not frozen, present -> defaults to item 1 (Load .SNA and resume)
        )
        res, snap = run_case(runner, card, sdram11, keys, recovery=0, snap_ports="00:00:00:00")
        assert res["committed"] == 1 and res["err"] == 0 and (res["joy2b"] & 0x10) == 0x10
        m11_out = sdram11.read_bytes()
        for b in range(8):
            assert m11_out[b * 16384:(b + 1) * 16384] == z80_banks[b], f"SD SAVE01.SNA Bank {b} mismatch!"
        assert snap["pc"] == "6789" and snap["sp"] == "e400" and snap["af"] == "cafe"
        assert snap["bc"] == "1122" and snap["de"] == "3344" and snap["hl"] == "5566"
        assert snap["ix"] == "7788" and snap["iy"] == "99aa" and snap["i"] == "3f" and snap["r"] == "a5"
        assert snap["im"] == "2" and snap["iff1"] == "1" and snap["border"] == "3" and snap["p7ffd"] == "13"
        print("PASS Case 11")

        print("Case 12: Direct F8 Resume right from MENU.BIN (zero SAVEMGR.BIN SD load!)")
        sdram12 = work / "sdram12.bin"
        sdram12.write_bytes(m9)
        res, snap = run_case(runner, card, sdram12, "8", recovery=1, snap_ports="13:00:ab:15")
        assert res["committed"] == 1 and res["err"] == 0 and (res["joy2b"] & 0x10) == 0x10
        m12_out = sdram12.read_bytes()
        assert m12_out[0x014000:0x018000] == z80_banks[5], "Direct F8 resume Bank 5 corrupted!"
        assert snap["pc"] == "6789" and snap["sp"] == "e400" and snap["af"] == "cafe"
        assert snap["p7ffd"] == "13" and snap["border"] == "3" and snap["ay0"] == "34" and snap["aysel"] == "5"
        print("PASS Case 12")

        print("ALL 12 STAGE-2 MENU, SNAPSHOT, DIRECT F8 RESUME & SAVE-STATE TESTS PASSED")


if __name__ == "__main__":
    main()
