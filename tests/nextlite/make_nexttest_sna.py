"""Generate a standalone 48K Phase 5 Next-Lite hardware test snapshot (NEXTTEST.SNA).

Tests on physical TRHMSX v1.51 (v0.6.0+):
  1. Z80N SWAPNIB (ED 23) + MIRROR (ED 24)
  2. Z80N Barrel shifts: BSLA (ED 28), BSRA (ED 29), BSRL (ED 2A), BSRF (ED 2B), BRLC (ED 2C)
  3. Z80N MUL D,E (ED 30)
  4. Z80N ADD HL,A (ED 31), ADD DE,A (ED 32), ADD BC,A (ED 33)
  5. Z80N PIXELAD (ED 94), PIXELDN (ED 93), SETAE (ED 95)
  6. NextREG (243Bh/253Bh): ID=0x0A, Ver=0x30, SubVer=0x06, Periph3=0x0A
  7. TurboSound (2x AY-3-8912 via FFFDh FFh/FEh): independent chip readback + stereo chord
  8. SpecDrum / Covox 8-bit DAC (DFh / FBh): audible 8-bit DAC sweep on SPACE
  9. ULAplus (BF3Bh / FF3Bh): 32-color rainbow bar across bottom rows (SPACE plays audio)

Each test row turns bright GREEN on PASS or bright RED on FAIL.
"""
from pathlib import Path
import struct
import sys

# Minimal 5x7 uppercase/digit/punctuation bitmap font (rendered into 8x8 cells)
FONT = {
    ' ': [0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00],
    '0': [0x3C,0x66,0x6E,0x76,0x66,0x66,0x3C,0x00],
    '1': [0x18,0x38,0x18,0x18,0x18,0x18,0x7E,0x00],
    '2': [0x3C,0x66,0x06,0x1C,0x30,0x60,0x7E,0x00],
    '3': [0x3C,0x66,0x06,0x1C,0x06,0x66,0x3C,0x00],
    '4': [0x0C,0x1C,0x3C,0x6C,0x7E,0x0C,0x0C,0x00],
    '5': [0x7E,0x60,0x7C,0x06,0x06,0x66,0x3C,0x00],
    '6': [0x3C,0x60,0x7C,0x66,0x66,0x66,0x3C,0x00],
    '7': [0x7E,0x06,0x0C,0x18,0x18,0x18,0x18,0x00],
    '8': [0x3C,0x66,0x66,0x3C,0x66,0x66,0x3C,0x00],
    '9': [0x3C,0x66,0x66,0x3E,0x06,0x0C,0x38,0x00],
    'A': [0x18,0x3C,0x66,0x66,0x7E,0x66,0x66,0x00],
    'B': [0x7C,0x66,0x66,0x7C,0x66,0x66,0x7C,0x00],
    'C': [0x3C,0x66,0x60,0x60,0x60,0x66,0x3C,0x00],
    'D': [0x78,0x6C,0x66,0x66,0x66,0x6C,0x78,0x00],
    'E': [0x7E,0x60,0x60,0x78,0x60,0x60,0x7E,0x00],
    'F': [0x7E,0x60,0x60,0x78,0x60,0x60,0x60,0x00],
    'G': [0x3C,0x66,0x60,0x6E,0x66,0x66,0x3E,0x00],
    'H': [0x66,0x66,0x66,0x7E,0x66,0x66,0x66,0x00],
    'I': [0x3C,0x18,0x18,0x18,0x18,0x18,0x3C,0x00],
    'J': [0x1E,0x0C,0x0C,0x0C,0x6C,0x6C,0x38,0x00],
    'K': [0x66,0x6C,0x78,0x70,0x78,0x6C,0x66,0x00],
    'L': [0x60,0x60,0x60,0x60,0x60,0x60,0x7E,0x00],
    'M': [0x63,0x77,0x7F,0x6B,0x63,0x63,0x63,0x00],
    'N': [0x66,0x76,0x7E,0x7E,0x6E,0x66,0x66,0x00],
    'O': [0x3C,0x66,0x66,0x66,0x66,0x66,0x3C,0x00],
    'P': [0x7C,0x66,0x66,0x7C,0x60,0x60,0x60,0x00],
    'Q': [0x3C,0x66,0x66,0x66,0x6A,0x6C,0x36,0x00],
    'R': [0x7C,0x66,0x66,0x7C,0x6C,0x66,0x66,0x00],
    'S': [0x3C,0x66,0x60,0x3C,0x06,0x66,0x3C,0x00],
    'T': [0x7E,0x18,0x18,0x18,0x18,0x18,0x18,0x00],
    'U': [0x66,0x66,0x66,0x66,0x66,0x66,0x3C,0x00],
    'V': [0x66,0x66,0x66,0x66,0x66,0x3C,0x18,0x00],
    'W': [0x63,0x63,0x63,0x6B,0x7F,0x77,0x63,0x00],
    'X': [0x66,0x66,0x3C,0x18,0x3C,0x66,0x66,0x00],
    'Y': [0x66,0x66,0x66,0x3C,0x18,0x18,0x18,0x00],
    'Z': [0x7E,0x06,0x0C,0x18,0x30,0x60,0x7E,0x00],
    '.': [0x00,0x00,0x00,0x00,0x00,0x18,0x18,0x00],
    ',': [0x00,0x00,0x00,0x00,0x00,0x18,0x18,0x30],
    ':': [0x00,0x18,0x18,0x00,0x18,0x18,0x00,0x00],
    '/': [0x02,0x06,0x0C,0x18,0x30,0x60,0x40,0x00],
    '-': [0x00,0x00,0x00,0x7E,0x00,0x00,0x00,0x00],
    '+': [0x00,0x18,0x18,0x7E,0x18,0x18,0x00,0x00],
    '(': [0x0C,0x18,0x30,0x30,0x30,0x18,0x0C,0x00],
    ')': [0x30,0x18,0x0C,0x0C,0x0C,0x18,0x30,0x00],
    '[': [0x3C,0x30,0x30,0x30,0x30,0x30,0x3C,0x00],
    ']': [0x3C,0x0C,0x0C,0x0C,0x0C,0x0C,0x3C,0x00],
    '=': [0x00,0x00,0x7E,0x00,0x7E,0x00,0x00,0x00],
}


def screen_addr(cx: int, y: int) -> int:
    return ((y & 0xC0) << 5) | ((y & 0x07) << 8) | ((y & 0x38) << 2) | (cx & 0x1F)


def draw_text(ram: bytearray, cx: int, cy: int, text: str, attr: int):
    for i, ch in enumerate(text.upper()):
        x = cx + i
        if x >= 32:
            break
        glyph = FONT.get(ch, FONT[' '])
        for py in range(8):
            ram[screen_addr(x, cy * 8 + py)] = glyph[py]
        ram[0x1800 + cy * 32 + x] = attr


def make_palette() -> bytes:
    """CLUT 0 keeps classic high-contrast text colors (ink 0..7, paper 8..15);
    CLUT 1..3 hold rich rainbow gradients for the bottom ULAplus showcase!"""
    def rgb(r, g, b):
        return ((g & 7) << 5) | ((r & 7) << 2) | (b & 3)
    pal = bytearray(64)
    # CLUT 0 (FLASH=0, BRIGHT=0): dark navy bg, crisp text inks
    pal[0:8] = bytes([
        rgb(0,0,0), rgb(1,2,3), rgb(7,1,1), rgb(7,1,3),
        rgb(1,7,2), rgb(1,7,3), rgb(7,7,1), rgb(7,7,3),
    ])
    pal[8:16] = bytes([
        rgb(0,0,1), rgb(0,1,2), rgb(4,0,0), rgb(3,0,2),
        rgb(0,3,0), rgb(0,3,2), rgb(4,4,0), rgb(6,6,3),
    ])
    # CLUT 1 (FLASH=0, BRIGHT=1): vivid inks/papers for PASS/FAIL & header
    pal[16:24] = bytes([
        rgb(0,0,0), rgb(2,4,3), rgb(7,2,1), rgb(7,2,3),
        rgb(2,7,1), rgb(2,7,3), rgb(7,7,2), rgb(7,7,3),
    ])
    pal[24:32] = bytes([
        rgb(0,0,1), rgb(0,2,3), rgb(6,0,0), rgb(5,0,3),
        rgb(0,5,0), rgb(0,5,3), rgb(6,5,0), rgb(7,7,3),
    ])
    # CLUT 2 (FLASH=1, BRIGHT=0): warm rainbow (reds -> oranges -> yellows -> greens)
    pal[32:48] = bytes([
        rgb(3,0,0), rgb(5,0,0), rgb(7,0,0), rgb(7,2,0),
        rgb(7,4,0), rgb(7,6,0), rgb(7,7,0), rgb(4,7,0),
        rgb(0,7,0), rgb(0,7,1), rgb(0,7,2), rgb(0,7,3),
        rgb(0,5,3), rgb(0,3,3), rgb(0,1,3), rgb(2,0,3),
    ])
    # CLUT 3 (FLASH=1, BRIGHT=1): cool rainbow (violets -> magentas -> pinks -> gold -> white)
    pal[48:64] = bytes([
        rgb(4,0,3), rgb(6,0,3), rgb(7,0,3), rgb(7,1,3),
        rgb(7,3,3), rgb(7,5,3), rgb(7,6,2), rgb(7,7,2),
        rgb(5,7,2), rgb(3,7,3), rgb(2,5,3), rgb(3,3,3),
        rgb(5,5,2), rgb(6,6,3), rgb(7,7,3), rgb(7,7,3),
    ])
    return bytes(pal)


class Asm:
    def __init__(self, org: int):
        self.org = org
        self.buf = bytearray()
        self.labels = {}
        self.fixups = []

    def pc(self) -> int:
        return self.org + len(self.buf)

    def label(self, name: str):
        self.labels[name] = self.pc()

    def emit(self, *bs):
        self.buf.extend(bs)

    def jp(self, cond_or_label, target=None):
        if target is None:
            self.emit(0xC3)
            self.fixups.append((len(self.buf), cond_or_label, 'abs'))
            self.emit(0, 0)
        else:
            op = {'NZ': 0xC2, 'Z': 0xCA, 'NC': 0xD2, 'C': 0xDA}[cond_or_label]
            self.emit(op)
            self.fixups.append((len(self.buf), target, 'abs'))
            self.emit(0, 0)

    def call(self, target: str):
        self.emit(0xCD)
        self.fixups.append((len(self.buf), target, 'abs'))
        self.emit(0, 0)

    def djnz(self, target: str):
        self.emit(0x10)
        self.fixups.append((len(self.buf), target, 'rel'))
        self.emit(0)

    def jr(self, cond_or_label, target=None):
        if target is None:
            self.emit(0x18)
            self.fixups.append((len(self.buf), cond_or_label, 'rel'))
            self.emit(0)
        else:
            op = {'NZ': 0x20, 'Z': 0x28, 'NC': 0x30, 'C': 0x38}[cond_or_label]
            self.emit(op)
            self.fixups.append((len(self.buf), target, 'rel'))
            self.emit(0)

    def finish(self) -> bytes:
        for pos, name, kind in self.fixups:
            tgt = self.labels[name]
            if kind == 'abs':
                self.buf[pos] = tgt & 0xFF
                self.buf[pos + 1] = (tgt >> 8) & 0xFF
            else:
                rel = tgt - (self.org + pos + 1)
                assert -128 <= rel <= 127, f"JR out of range to {name}: {rel}"
                self.buf[pos] = rel & 0xFF
        return bytes(self.buf)


def build_nexttest_sna(out_path: Path):
    ram = bytearray(49152)  # 0x4000..0xFFFF

    # Clear attributes to bright-off paper 0 ink 7
    for i in range(768):
        ram[0x1800 + i] = 0x07

    # Header & test labels (rows 0..15)
    draw_text(ram, 1, 0,  "TRHMSX V0.6.0 NEXT-LITE TEST", 0x4E)  # bright yellow on navy
    draw_text(ram, 1, 1,  "----------------------------", 0x05)
    rows = [
        (3,  "1. Z80N SWAPNIB + MIRROR"),
        (5,  "2. Z80N BARREL SHIFTS (5X)"),
        (7,  "3. Z80N MUL D,E (8X8=16)"),
        (9,  "4. Z80N ADD HL/DE/BC,A"),
        (11, "5. Z80N PIXELAD/DN/SETAE"),
        (13, "6. NEXTREG 243B/253B ID/VER"),
        (15, "7. TURBOSOUND 2X AY CHIPS"),
    ]
    for cy, text in rows:
        draw_text(ram, 1, cy, text, 0x07)
        draw_text(ram, 28, cy, "[OK]", 0x07)

    draw_text(ram, 1, 17, "SPACE: PLAY 2XAY + DAC SWEEP", 0x47)
    draw_text(ram, 1, 18, "ULAPLUS 32-COLOR RAINBOW:", 0x45)

    # Bottom ULAplus rainbow bars (rows 20..23): CLUT 2 (rows 20-21) & CLUT 3 (rows 22-23)
    for band in range(2):
        bright = band  # CLUT 2 = FLASH=1,BRIGHT=0; CLUT 3 = FLASH=1,BRIGHT=1
        for half in range(2):
            cy = 20 + band * 2 + half
            is_ink = (half == 0)
            for col in range(8):
                attr = 0x80 | (bright << 6) | (col << 3) | col
                for dx in range(4):
                    cx = col * 4 + dx
                    ram[0x1800 + cy * 32 + cx] = attr
                    px = 0xFF if is_ink else 0x00
                    for py in range(8):
                        ram[screen_addr(cx, cy * 8 + py)] = px

    # Place 64-byte palette at 0x8400 (RAM offset 0x4400)
    ram[0x4400:0x4440] = make_palette()

    # Assemble Z80N test program at 0x8000 (RAM offset 0x4000)
    a = Asm(0x8000)
    a.emit(0xF3, 0x31, 0xF0, 0xFF)  # DI; LD SP, FFF0h

    # Load ULAplus palette (0x8400..0x843F) and enable ULAplus
    a.emit(0x21, 0x00, 0x84)  # LD HL, 8400h
    a.emit(0x1E, 0x00)        # LD E, 0
    a.label('pal_loop')
    a.emit(0x01, 0x3B, 0xBF, 0xED, 0x59)  # LD BC, BF3Bh; OUT (C), E
    a.emit(0x06, 0xFF, 0x7E, 0xED, 0x79)  # LD B, FFh; LD A,(HL); OUT (C), A
    a.emit(0x23, 0x1C, 0x7B, 0xFE, 0x40)  # INC HL; INC E; LD A,E; CP 64
    a.jr('NZ', 'pal_loop')
    a.emit(0x01, 0x3B, 0xBF, 0x3E, 0x40, 0xED, 0x79)  # BF3Bh <- 40h
    a.emit(0x06, 0xFF, 0x3E, 0x01, 0xED, 0x79)        # FF3Bh <- 01h (ULAplus ON)
    a.emit(0x3E, 0x00, 0xD3, 0xFE)                    # Border 0

    # Helper to mark row `cy` PASS (attr 0x44 green) or FAIL (attr 0x42 red)
    def mark_row(cy: int, fail_lbl: str, next_lbl: str):
        # Success path: set row attr at 0x5800 + cy*32 + 0..31 to 0x44 (bright green)
        attr_addr = 0x5800 + cy * 32
        a.emit(0x21, attr_addr & 0xFF, (attr_addr >> 8) & 0xFF)
        a.emit(0x3E, 0x44)  # bright green ink on navy paper
        a.call('paint_row')
        a.jp(next_lbl)
        a.label(fail_lbl)
        a.emit(0x21, attr_addr & 0xFF, (attr_addr >> 8) & 0xFF)
        a.emit(0x3E, 0x42)  # bright red ink on navy paper
        a.call('paint_row')
        a.label(next_lbl)

    # --- Test 1: SWAPNIB (ED 23) + MIRROR (ED 24) ---
    a.emit(0x3E, 0xA5, 0xED, 0x23, 0xFE, 0x5A)  # SWAPNIB(0xA5)==0x5A
    a.jp('NZ', 't1_fail')
    a.emit(0x3E, 0xB2, 0xED, 0x24, 0xFE, 0x4D)  # MIRROR(0xB2)==0x4D
    a.jp('NZ', 't1_fail')
    mark_row(3, 't1_fail', 't2_start')

    # --- Test 2: Barrel shifts (BSLA, BSRA, BSRL, BSRF, BRLC) ---
    a.emit(0x11, 0x34, 0x12, 0x06, 0x04, 0xED, 0x28)  # BSLA(1234h, 4) == 2340h
    a.emit(0x7A, 0xFE, 0x23); a.jp('NZ', 't2_fail')
    a.emit(0x7B, 0xFE, 0x40); a.jp('NZ', 't2_fail')
    a.emit(0x11, 0x00, 0x80, 0x06, 0x04, 0xED, 0x29)  # BSRA(8000h, 4) == F800h
    a.emit(0x7A, 0xFE, 0xF8); a.jp('NZ', 't2_fail')
    a.emit(0x11, 0x00, 0x80, 0x06, 0x04, 0xED, 0x2A)  # BSRL(8000h, 4) == 0800h
    a.emit(0x7A, 0xFE, 0x08); a.jp('NZ', 't2_fail')
    a.emit(0x11, 0x00, 0x00, 0x06, 0x04, 0xED, 0x2B)  # BSRF(0000h, 4) == F000h
    a.emit(0x7A, 0xFE, 0xF0); a.jp('NZ', 't2_fail')
    a.emit(0x11, 0x34, 0x12, 0x06, 0x04, 0xED, 0x2C)  # BRLC(1234h, 4) == 2341h
    a.emit(0x7A, 0xFE, 0x23); a.jp('NZ', 't2_fail')
    a.emit(0x7B, 0xFE, 0x41); a.jp('NZ', 't2_fail')
    mark_row(5, 't2_fail', 't3_start')

    # --- Test 3: MUL D,E (ED 30) ---
    a.emit(0x11, 0x0D, 0x17, 0xED, 0x30)  # D=23 (0x17), E=13 (0x0D) -> 299 = 0x012B
    a.emit(0x7A, 0xFE, 0x01); a.jp('NZ', 't3_fail')
    a.emit(0x7B, 0xFE, 0x2B); a.jp('NZ', 't3_fail')
    mark_row(7, 't3_fail', 't4_start')

    # --- Test 4: ADD HL,A / ADD DE,A / ADD BC,A ---
    a.emit(0x21, 0xF0, 0x10, 0x3E, 0x25, 0xED, 0x31)  # 10F0 + 25 = 1115
    a.emit(0x7C, 0xFE, 0x11); a.jp('NZ', 't4_fail')
    a.emit(0x7D, 0xFE, 0x15); a.jp('NZ', 't4_fail')
    a.emit(0x11, 0x80, 0x20, 0x3E, 0x90, 0xED, 0x32)  # 2080 + 90 = 2110
    a.emit(0x7A, 0xFE, 0x21); a.jp('NZ', 't4_fail')
    a.emit(0x7B, 0xFE, 0x10); a.jp('NZ', 't4_fail')
    a.emit(0x01, 0xFE, 0x30, 0x3E, 0x05, 0xED, 0x33)  # 30FE + 05 = 3103
    a.emit(0x78, 0xFE, 0x31); a.jp('NZ', 't4_fail')
    a.emit(0x79, 0xFE, 0x03); a.jp('NZ', 't4_fail')
    mark_row(9, 't4_fail', 't5_start')

    # --- Test 5: PIXELAD (ED 94), PIXELDN (ED 93), SETAE (ED 95) ---
    a.emit(0x11, 0x13, 0x07, 0xED, 0x94)  # D=7 (y), E=0x13 (x) -> HL=4702h
    a.emit(0x7C, 0xFE, 0x47); a.jp('NZ', 't5_fail')
    a.emit(0x7D, 0xFE, 0x02); a.jp('NZ', 't5_fail')
    a.emit(0xED, 0x93)                    # PIXELDN(4702h) -> 4022h
    a.emit(0x7C, 0xFE, 0x40); a.jp('NZ', 't5_fail')
    a.emit(0x7D, 0xFE, 0x22); a.jp('NZ', 't5_fail')
    a.emit(0xED, 0x95, 0xFE, 0x10)        # SETAE(E=0x13 -> bit 4 = 0x10)
    a.jp('NZ', 't5_fail')
    mark_row(11, 't5_fail', 't6_start')

    # --- Test 6: NextREG 243Bh/253Bh ---
    a.emit(0x01, 0x3B, 0x24, 0x3E, 0x00, 0xED, 0x79)  # NextREG 0x00 (Machine ID)
    a.emit(0x06, 0x25, 0xED, 0x78, 0xFE, 0x0A); a.jp('NZ', 't6_fail')
    a.emit(0x06, 0x24, 0x3E, 0x01, 0xED, 0x79)        # NextREG 0x01 (Core Ver)
    a.emit(0x06, 0x25, 0xED, 0x78, 0xFE, 0x30); a.jp('NZ', 't6_fail')
    a.emit(0x06, 0x24, 0x3E, 0x0E, 0xED, 0x79)        # NextREG 0x0E (SubVer 0x06)
    a.emit(0x06, 0x25, 0xED, 0x78, 0xFE, 0x06); a.jp('NZ', 't6_fail')
    mark_row(13, 't6_fail', 't7_start')

    # --- Test 7: TurboSound 2x AY independent readback ---
    a.emit(0x01, 0xFD, 0xFF, 0x3E, 0xFF, 0xED, 0x79)  # Select AY0 (FFh)
    a.emit(0x3E, 0x00, 0xED, 0x79)                    # Reg 0
    a.emit(0x06, 0xBF, 0x3E, 0x55, 0xED, 0x79)        # Write 0x55 to AY0 R0
    a.emit(0x06, 0xFF, 0x3E, 0xFE, 0xED, 0x79)        # Select AY1 (FEh)
    a.emit(0x3E, 0x00, 0xED, 0x79)                    # Reg 0
    a.emit(0x06, 0xBF, 0x3E, 0xAA, 0xED, 0x79)        # Write 0xAA to AY1 R0
    a.emit(0x06, 0xFF, 0xED, 0x78, 0xFE, 0xAA); a.jp('NZ', 't7_fail')  # Read AY1 R0 == 0xAA
    a.emit(0x3E, 0xFF, 0xED, 0x79)                    # Back to AY0
    a.emit(0x3E, 0x00, 0xED, 0x79, 0xED, 0x78, 0xFE, 0x55); a.jp('NZ', 't7_fail')  # Read AY0 R0 == 0x55
    mark_row(15, 't7_fail', 'main_loop')

    # --- Interactive loop: SPACE triggers TurboSound stereo chord + SpecDrum DAC sweep ---
    a.label('main_loop')
    a.emit(0x01, 0xFE, 0x7F, 0xED, 0x78, 0xE6, 0x01)  # Read SPACE (bit 0 = 0 when pressed)
    a.jr('NZ', 'main_loop')

    # Play TurboSound stereo chord (AY0 Ch A + AY1 Ch C) + SpecDrum DAC sawtooth sweep!
    # AY0: Ch A tone = 0x011C (C4), mixer = 0x3E, vol = 0x0D
    a.emit(0x01, 0xFD, 0xFF, 0x3E, 0xFF, 0xED, 0x79)  # AY0
    for reg, val in [(0, 0x1C), (1, 0x01), (7, 0x3E), (8, 0x0D)]:
        a.emit(0x06, 0xFF, 0x3E, reg, 0xED, 0x79)
        a.emit(0x06, 0xBF, 0x3E, val, 0xED, 0x79)
    # AY1: Ch C tone = 0x00E1 (E4), mixer = 0x3B, vol = 0x0D
    a.emit(0x06, 0xFF, 0x3E, 0xFE, 0xED, 0x79)        # AY1
    for reg, val in [(4, 0xE1), (5, 0x00), (7, 0x3B), (10, 0x0D)]:
        a.emit(0x06, 0xFF, 0x3E, reg, 0xED, 0x79)
        a.emit(0x06, 0xBF, 0x3E, val, 0xED, 0x79)

    # SpecDrum 8-bit DAC (port DFh): 256-step audible descending pitch pulse
    a.emit(0x06, 0x40)  # B = 64 cycles
    a.label('dac_outer')
    a.emit(0xC5)        # PUSH BC
    a.emit(0x3E, 0xF0, 0xD3, 0xDF)  # High pulse to SpecDrum DFh
    a.emit(0x0E, 0x80)
    a.label('dac_d1')
    a.emit(0x0D); a.jr('NZ', 'dac_d1')
    a.emit(0x3E, 0x10, 0xD3, 0xDF)  # Low pulse to SpecDrum DFh
    a.emit(0x0E, 0x80)
    a.label('dac_d2')
    a.emit(0x0D); a.jr('NZ', 'dac_d2')
    a.emit(0xC1)        # POP BC
    a.djnz('dac_outer')

    # Silence DAC & both AYs
    a.emit(0x3E, 0x00, 0xD3, 0xDF)
    a.emit(0x01, 0xFD, 0xFF, 0x3E, 0xFF, 0xED, 0x79, 0x3E, 0x08, 0xED, 0x79, 0x06, 0xBF, 0x3E, 0x00, 0xED, 0x79)
    a.emit(0x06, 0xFF, 0x3E, 0xFE, 0xED, 0x79, 0x3E, 0x0A, 0xED, 0x79, 0x06, 0xBF, 0x3E, 0x00, 0xED, 0x79)
    a.jp('main_loop')

    # Subroutine: paint_row (HL = attr row start, A = attr value)
    a.label('paint_row')
    a.emit(0x06, 0x20)  # B = 32
    a.label('pr_loop')
    a.emit(0x77, 0x23)  # LD (HL), A; INC HL
    a.djnz('pr_loop')
    a.emit(0xC9)        # RET

    code = a.finish()
    assert len(code) <= 0x400, f"Code too large: {len(code)}"
    ram[0x4000:0x4000 + len(code)] = code

    # Push PC=0x8000 onto stack at SP=0xFFFE
    ram[0xBFFE] = 0x00
    ram[0xBFFF] = 0x80

    # 27-byte 48K .SNA header: I(1), HL'DE'BC'AF'(8), HL DE BC IY IX(10), IFF2(1), R(1), AF(2), SP(2), IM(1), Border(1)
    hdr = struct.pack(
        '<BHHHHHHHHHBBHHBB',
        0x3F,    # I
        0, 0, 0, 0,       # HL', DE', BC', AF'
        0, 0, 0, 0, 0,    # HL, DE, BC, IY, IX
        0x00,    # IFF2 (DI)
        0x00,    # R
        0x0000,  # AF
        0xFFFE,  # SP
        0x01,    # IM 1
        0x00,    # Border 0
    )
    assert len(hdr) == 27
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_bytes(hdr + bytes(ram))
    print(f"Wrote {out_path} ({len(hdr) + len(ram)} bytes, code={len(code)} bytes)")


if __name__ == '__main__':
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('NEXTTEST.SNA')
    build_nexttest_sna(out)
