"""Generate a standalone 48K ULAplus visual test snapshot (ULAPLUS.SNA).

Displays all 64 ULAplus palette colors simultaneously across 4 CLUTs
(FLASH=0/1, BRIGHT=0/1, INK + PAPER), smoothly animates the border through
ULAplus palette entry 8, and lets the user press SPACE to toggle ULAplus
ON/OFF live (comparing 64-color ULAplus vs classic 15-color Spectrum).
"""
from pathlib import Path
import struct
import sys


def make_palette() -> bytes:
    """Build 64 vivid GGGRRRBB entries:
    CLUT 0 (0..15):  Rich Reds -> Oranges -> Yellows
    CLUT 1 (16..31): Rich Greens -> Teals -> Cyans
    CLUT 2 (32..47): Rich Blues -> Indigos -> Purples -> Magentas
    CLUT 3 (48..63): Warm Golds, Pastels, and Grayscale ramp
    """
    pal = bytearray(64)
    def rgb(r, g, b):
        return ((g & 7) << 5) | ((r & 7) << 2) | (b & 3)

    # CLUT 0: 0..7 INK (red->orange->yellow), 8..15 PAPER (dark border + warm tones)
    clut0 = [
        rgb(2,0,0), rgb(4,0,0), rgb(6,0,0), rgb(7,1,0),
        rgb(7,3,0), rgb(7,5,0), rgb(7,6,0), rgb(7,7,0),
        rgb(0,0,1), rgb(3,0,0), rgb(5,1,0), rgb(7,2,0),
        rgb(7,4,0), rgb(7,5,1), rgb(7,6,2), rgb(7,7,3),
    ]
    # CLUT 1: greens & cyans
    clut1 = [
        rgb(0,2,0), rgb(0,4,0), rgb(0,6,0), rgb(0,7,0),
        rgb(0,7,1), rgb(0,7,2), rgb(0,7,3), rgb(3,7,3),
        rgb(0,1,0), rgb(0,3,1), rgb(0,5,1), rgb(0,6,2),
        rgb(1,7,2), rgb(2,7,3), rgb(4,7,3), rgb(6,7,3),
    ]
    # CLUT 2: blues, purples, magentas
    clut2 = [
        rgb(0,0,1), rgb(0,0,2), rgb(0,0,3), rgb(2,0,3),
        rgb(4,0,3), rgb(6,0,3), rgb(7,0,3), rgb(7,2,3),
        rgb(1,0,1), rgb(1,0,2), rgb(2,1,3), rgb(3,1,3),
        rgb(5,1,3), rgb(6,2,3), rgb(7,3,3), rgb(7,5,3),
    ]
    # CLUT 3: grayscale & pastels
    clut3 = [
        rgb(0,0,0), rgb(1,1,0), rgb(2,2,1), rgb(3,3,1),
        rgb(4,4,2), rgb(5,5,2), rgb(6,6,3), rgb(7,7,3),
        rgb(1,1,1), rgb(2,2,1), rgb(3,3,2), rgb(4,4,2),
        rgb(5,5,3), rgb(6,6,3), rgb(7,6,2), rgb(7,7,3),
    ]
    pal[0:16] = bytes(clut0)
    pal[16:32] = bytes(clut1)
    pal[32:48] = bytes(clut2)
    pal[48:64] = bytes(clut3)
    return bytes(pal)


def screen_addr(x_cell: int, y_px: int) -> int:
    return ((y_px & 0xC0) << 5) | ((y_px & 0x07) << 8) | ((y_px & 0x38) << 2) | (x_cell & 0x1F)


def build_ulaplus_sna(out_path: Path):
    ram = bytearray(49152)  # 0x4000..0xFFFF

    # 1. Draw 4 horizontal CLUT bands (each 6 char rows = 48 pixels tall = 24 rows total)
    #    Each band has 8 columns (4 chars wide each):
    #      Top half of each band: solid INK (0xFF pixels -> shows CLUT INK 0..7)
    #      Bottom half of each band: solid PAPER (0x00 pixels -> shows CLUT PAPER 8..15)
    #    Total = 4 CLUTs * 16 entries = ALL 64 ULAplus colors visible at once!
    for clut in range(4):
        flash = (clut >> 1) & 1
        bright = clut & 1
        for row_in_band in range(6):
            cy = clut * 6 + row_in_band
            is_ink = (row_in_band < 3)
            for col in range(8):
                attr = (flash << 7) | (bright << 6) | (col << 3) | col
                for dx in range(4):
                    cx = col * 4 + dx
                    ram[0x1800 + cy * 32 + cx] = attr
                    # Leave 1-pixel black border frame around each swatch
                    for py in range(8):
                        y = cy * 8 + py
                        if is_ink:
                            b = 0xFF
                            if dx == 0:
                                b &= 0x7F
                            if dx == 3:
                                b &= 0xFE
                        else:
                            b = 0x00
                        ram[screen_addr(cx, y)] = b

    # 2. Place 64-byte palette table at 0x8100 (offset 0x4100 in 48K RAM)
    pal = make_palette()
    ram[0x4100:0x4140] = pal

    # 3. Assemble tiny Z80 program at 0x8000 (offset 0x4000 in 48K RAM):
    #    - Loads all 64 palette entries into BF3Bh/FF3Bh
    #    - Enables ULAplus mode (BF3Bh=40h, FF3Bh=01h)
    #    - Sets border = 0 (uses palette entry 8)
    #    - Main loop: waits ~1 frame, polls SPACE (port 7FFEh bit 0);
    #      on SPACE edge toggles ULAplus mode ON/OFF (01h <-> 00h) so user can
    #      instantly compare 64-color ULAplus vs 15-color classic Spectrum!
    code = bytearray()
    def emit(*bs):
        code.extend(bs)

    # 0x8000: DI; LD SP, 0xFFF0
    emit(0xF3, 0x31, 0xF0, 0xFF)
    # Load 64 palette entries: HL=0x8100, E=0
    emit(0x21, 0x00, 0x81)  # LD HL, 8100h
    emit(0x1E, 0x00)        # LD E, 0
    loop_pal = 0x8000 + len(code)
    emit(0x01, 0x3B, 0xBF)  # LD BC, BF3Bh
    emit(0xED, 0x59)        # OUT (C), E
    emit(0x06, 0xFF)        # LD B, FFh -> BC = FF3Bh
    emit(0x7E)              # LD A, (HL)
    emit(0xED, 0x79)        # OUT (C), A
    emit(0x23)              # INC HL
    emit(0x1C)              # INC E
    emit(0x7B)              # LD A, E
    emit(0xFE, 0x40)        # CP 64
    rel = (loop_pal - (0x8000 + len(code) + 2)) & 0xFF
    emit(0x20, rel)         # JR NZ, loop_pal

    # Set border = 0 (entry 8)
    emit(0x3E, 0x00, 0xD3, 0xFE)  # LD A, 0; OUT (FEh), A

    # D = mode (1 = ULAplus ON), E = prev_space_pressed (0)
    emit(0x16, 0x01)        # LD D, 1
    emit(0x1E, 0x00)        # LD E, 0

    set_mode = 0x8000 + len(code)
    emit(0x01, 0x3B, 0xBF)  # LD BC, BF3Bh
    emit(0x3E, 0x40)        # LD A, 40h (mode register)
    emit(0xED, 0x79)        # OUT (C), A
    emit(0x06, 0xFF)        # LD B, FFh -> BC = FF3Bh
    emit(0xED, 0x51)        # OUT (C), D

    poll_loop = 0x8000 + len(code)
    # Short debounce delay
    emit(0x21, 0x00, 0x04)  # LD HL, 0400h
    dly = 0x8000 + len(code)
    emit(0x2B, 0x7C, 0xB5)  # DEC HL; LD A, H; OR L
    emit(0x20, (dly - (0x8000 + len(code) + 2)) & 0xFF)

    # Read SPACE key: port 7FFEh bit 0 (0 = pressed)
    emit(0x01, 0xFE, 0x7F)  # LD BC, 7FFEh
    emit(0xED, 0x78)        # IN A, (C)
    emit(0xE6, 0x01)        # AND 1
    emit(0xEE, 0x01)        # XOR 1 -> A = 1 if pressed, 0 if released
    emit(0xBB)              # CP E
    emit(0x28, (poll_loop - (0x8000 + len(code) + 2)) & 0xFF)  # JR Z, poll_loop
    emit(0x5F)              # LD E, A
    emit(0xB7)              # OR A (only toggle on press, A==1)
    emit(0x28, (poll_loop - (0x8000 + len(code) + 2)) & 0xFF)  # JR Z, poll_loop
    emit(0x7A, 0xEE, 0x01, 0x57)  # LD A, D; XOR 1; LD D, A
    emit(0xC3, set_mode & 0xFF, (set_mode >> 8) & 0xFF)  # JP set_mode

    ram[0x4000:0x4000 + len(code)] = code

    # Push return PC = 0x8000 at SP = 0xFFEE (offset 0xBFEE in 48K RAM)
    sp = 0xFFEE
    ram[sp - 0x4000] = 0x00
    ram[sp - 0x4000 + 1] = 0x80

    # 27-byte 48K .SNA header:
    # I, HL', DE', BC', AF', HL, DE, BC, IY, IX, IFF2(0), R, AF, SP, IM(1), Border(0)
    hdr = struct.pack(
        "<BHHHHHHHHHBBHHBB",
        0x3F, 0, 0, 0, 0, 0, 0, 0, 0x5C3A, 0, 0x00, 0x01, 0, sp, 1, 0
    )
    assert len(hdr) == 27
    sna = hdr + bytes(ram)
    assert len(sna) == 49179
    out_path.write_bytes(sna)
    print(f"Wrote {out_path} ({len(sna)} bytes)")


if __name__ == "__main__":
    dest = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("ULAPLUS.SNA")
    build_ulaplus_sna(dest)
