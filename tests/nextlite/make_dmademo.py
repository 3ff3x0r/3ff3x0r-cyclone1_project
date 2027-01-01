#!/usr/bin/env python3
"""
Generate DMADEMO.SNA (48K ZX Spectrum snapshot) to visually verify v0.10.0:
  1. Z80N NEXTREG r,n (ED 91) and NEXTREG r,A (ED 92) opcodes
  2. NextREG 0x56/0x57 8 KiB MMU mapping extended Next RAM (pages 30..35)
     and Layer 2 VRAM (pages 16..21) simultaneously at 0xC000 & 0xE000
  3. Z80-DMA (port 0x6B) high-speed block transfer (extended RAM -> Layer 2)
     and fixed-source DMA fill (0xE3 transparent window cutout)
  4. Smooth Layer 2 scroll (NEXTREG 0x16/0x17) over a classic ULA background
"""
import struct

ORG = 0x8000

class Asm:
    def __init__(self, org):
        self.org = org
        self.buf = bytearray()
        self.labels = {}
        self.fixups = []

    def pc(self):
        return self.org + len(self.buf)

    def label(self, name):
        self.labels[name] = self.pc()

    def db(self, *vals):
        for v in vals:
            self.buf.append(v & 0xFF)

    def dw(self, val):
        self.buf.append(val & 0xFF)
        self.buf.append((val >> 8) & 0xFF)

    def dw_label(self, name):
        self.fixups.append((len(self.buf), name, 'abs16'))
        self.dw(0)

    def jr_label(self, opcode, name):
        self.db(opcode)
        self.fixups.append((len(self.buf), name, 'rel8'))
        self.db(0)

    def resolve(self):
        for off, name, kind in self.fixups:
            target = self.labels[name]
            if kind == 'abs16':
                self.buf[off] = target & 0xFF
                self.buf[off + 1] = (target >> 8) & 0xFF
            elif kind == 'rel8':
                rel = target - (self.org + off + 1)
                assert -128 <= rel <= 127, f"rel8 overflow to {name}: {rel}"
                self.buf[off] = rel & 0xFF

a = Asm(ORG)

# Entry at 0x8000
a.db(0xF3)                          # DI
a.db(0x31, 0x00, 0xBF)              # LD SP, 0xBF00

# 1. Draw classic ULA checkerboard background in 0x4000-0x5AFF (white/cyan)
a.db(0x21, 0x00, 0x40)              # LD HL, 0x4000
a.db(0x01, 0x00, 0x18)              # LD BC, 0x1800
a.label('ula_pix')
a.db(0x36, 0xAA)                    # LD (HL), 0xAA
a.db(0x23)                          # INC HL
a.db(0x0B)                          # DEC BC
a.db(0x78)                          # LD A, B
a.db(0xB1)                          # OR C
a.jr_label(0x20, 'ula_pix')         # JR NZ, ula_pix

a.db(0x21, 0x00, 0x58)              # LD HL, 0x5800
a.db(0x01, 0x00, 0x03)              # LD BC, 0x0300
a.label('ula_attr')
a.db(0x7D)                          # LD A, L
a.db(0x0F); a.db(0x0F); a.db(0x0F); a.db(0x0F); a.db(0x0F) # RRCA x5 (row bit 0)
a.db(0xAD)                          # XOR L (col bit 0)
a.db(0xAC)                          # XOR H
a.db(0xE6, 0x01)                    # AND 1
a.db(0x3E, 0x38)                    # LD A, 0x38 (white paper, black ink)
a.jr_label(0x28, 'attr_st')         # JR Z, attr_st
a.db(0x3E, 0x2F)                    # LD A, 0x2F (cyan paper, white ink)
a.label('attr_st')
a.db(0x77)                          # LD (HL), A
a.db(0x23)                          # INC HL
a.db(0x0B)                          # DEC BC
a.db(0x78)                          # LD A, B
a.db(0xB1)                          # OR C
a.jr_label(0x20, 'ula_attr')        # JR NZ, ula_attr

# Border = blue (1)
a.db(0x3E, 0x01)                    # LD A, 1
a.db(0xD3, 0xFE)                    # OUT (0xFE), A

# 2. Configure Layer 2 via Z80N NEXTREG r, n (ED 91)
a.db(0xED, 0x91, 0x12, 0x08)        # NEXTREG 0x12, 8  (Layer 2 active bank = 8 -> pages 16..21)
a.db(0xED, 0x91, 0x14, 0xE3)        # NEXTREG 0x14, 0xE3 (global transparency = 0xE3)
a.db(0xED, 0x91, 0x15, 0x00)        # NEXTREG 0x15, 0x00 (Layer 2 over ULA)
a.db(0xED, 0x91, 0x16, 0x00)        # NEXTREG 0x16, 0 (scroll X = 0)
a.db(0xED, 0x91, 0x17, 0x00)        # NEXTREG 0x17, 0 (scroll Y = 0)

# Enable Layer 2 visibility via port 0x123B (bit 1 = 1)
a.db(0x01, 0x3B, 0x12)              # LD BC, 0x123B
a.db(0x3E, 0x02)                    # LD A, 0x02
a.db(0xED, 0x79)                    # OUT (C), A

# 3. Generate 6 x 8 KiB = 48 KiB pattern in EXTENDED Next RAM pages 30..35
#    using NEXTREG 0x56, A (ED 92 56) -> mapped at 0xC000..0xDFFF!
#    Each pixel (x, y) = RRRGGGBB rainbow diagonal wave, avoiding 0xE3.
a.db(0x06, 0x06)                    # LD B, 6 (6 pages: 30..35)
a.db(0x16, 0x00)                    # LD D, 0 (global y = 0..191)
a.db(0x0E, 0x1E)                    # LD C, 30 (starting extended RAM page 30)

a.label('gen_page')
a.db(0x79)                          # LD A, C
a.db(0xED, 0x92, 0x56)              # NEXTREG 0x56, A  (map extended page C at 0xC000)
a.db(0x21, 0x00, 0xC0)              # LD HL, 0xC000
a.db(0x1E, 0x20)                    # LD E, 32 (32 rows per 8 KiB page)

a.label('gen_row')
a.db(0xC5)                          # PUSH BC
a.db(0x06, 0x00)                    # LD B, 0 (256 columns: L = x)
a.label('gen_col')
# Color = ((x + y) & 0xE0) | (((x - y) >> 3) & 0x1C) | ((y >> 5) & 0x03)
a.db(0x7D)                          # LD A, L (x)
a.db(0x82)                          # ADD A, D (x + y)
a.db(0xE6, 0xE0)                    # AND 0xE0 (R)
a.db(0x4F)                          # LD C, A
a.db(0x7D)                          # LD A, L (x)
a.db(0x92)                          # SUB D (x - y)
a.db(0x0F); a.db(0x0F); a.db(0x0F)  # RRCA x3
a.db(0xE6, 0x1C)                    # AND 0x1C (G)
a.db(0xB1)                          # OR C
a.db(0x4F)                          # LD C, A
a.db(0x7A)                          # LD A, D (y)
a.db(0x0F); a.db(0x0F); a.db(0x0F); a.db(0x0F); a.db(0x0F) # RRCA x5
a.db(0xE6, 0x03)                    # AND 0x03 (B)
a.db(0xB1)                          # OR C
a.db(0xFE, 0xE3)                    # CP 0xE3 (avoid accidental transparency)
a.jr_label(0x20, 'pix_ok')          # JR NZ, pix_ok
a.db(0x3E, 0xE2)                    # LD A, 0xE2
a.label('pix_ok')
a.db(0x77)                          # LD (HL), A
a.db(0x23)                          # INC HL
a.jr_label(0x10, 'gen_col')         # DJNZ gen_col
a.db(0xC1)                          # POP BC
a.db(0x14)                          # INC D (y++)
a.db(0x1D)                          # DEC E (rows left in page)
a.jr_label(0x20, 'gen_row')         # JR NZ, gen_row

a.db(0x0C)                          # INC C (next extended page)
a.jr_label(0x10, 'gen_page')        # DJNZ gen_page

# 4. Copy all 6 x 8 KiB pages from Extended RAM (30..35 @ 0xC000)
#    to Layer 2 VRAM (16..21 @ 0xE000) using Z80-DMA (port 0x6B)!
a.db(0x06, 0x06)                    # LD B, 6
a.db(0x16, 0x1E)                    # LD D, 30 (src ext RAM page)
a.db(0x1E, 0x10)                    # LD E, 16 (dst Layer 2 page)

a.label('dma_copy_page')
a.db(0x7A)                          # LD A, D
a.db(0xED, 0x92, 0x56)              # NEXTREG 0x56, A (src @ 0xC000)
a.db(0x7B)                          # LD A, E
a.db(0xED, 0x92, 0x57)              # NEXTREG 0x57, A (dst @ 0xE000)

# Send 13-byte DMA copy program to port 0x6B using OTIR
a.db(0xC5)                          # PUSH BC
a.db(0x21); a.dw_label('dma_copy_prog')
a.db(0x06, 13)                      # LD B, 13
a.db(0x0E, 0x6B)                    # LD C, 0x6B
a.db(0xED, 0xB3)                    # OTIR
a.db(0xC1)                          # POP BC

a.db(0x14)                          # INC D
a.db(0x1C)                          # INC E
a.jr_label(0x10, 'dma_copy_page')   # DJNZ dma_copy_page

# 5. Cut a 96x64 transparent window (0xE3) in the center of Layer 2
#    using Z80-DMA FIXED-SOURCE FILL! (y = 64..127 -> pages 18..19 @ 0xE000)
a.db(0x1E, 0x12)                    # LD E, 18 (page 18 = y 64..95, then 19 = y 96..127)
a.db(0x06, 0x02)                    # LD B, 2 pages
a.label('win_page')
a.db(0x7B)                          # LD A, E
a.db(0xED, 0x92, 0x57)              # NEXTREG 0x57, A (map Layer 2 page at 0xE000)
a.db(0x21, 0x50, 0xE0)              # LD HL, 0xE050 (x = 80, row 0 of page)
a.db(0xC5)                          # PUSH BC
a.db(0x06, 0x20)                    # LD B, 32 rows
a.label('win_row')
# Patch destination address in dma_fill_prog+8..9
a.db(0x22); a.dw_label('dma_fill_dst')
a.db(0xC5)                          # PUSH BC
a.db(0xE5)                          # PUSH HL
a.db(0x21); a.dw_label('dma_fill_prog')
a.db(0x06, 13)                      # LD B, 13
a.db(0x0E, 0x6B)                    # LD C, 0x6B
a.db(0xED, 0xB3)                    # OTIR
a.db(0xE1)                          # POP HL
a.db(0xC1)                          # POP BC
a.db(0x24)                          # INC H (+256 bytes = next scanline)
a.jr_label(0x10, 'win_row')         # DJNZ win_row
a.db(0xC1)                          # POP BC
a.db(0x1C)                          # INC E
a.jr_label(0x10, 'win_page')        # DJNZ win_page

# 6. Main loop: smooth hardware X/Y scroll via NEXTREG 0x16/0x17 (ED 92)
a.db(0x16, 0x00)                    # LD D, 0 (scroll X)
a.db(0x1E, 0x00)                    # LD E, 0 (scroll Y)
a.db(0xFB)                          # EI
a.label('main_loop')
a.db(0x76)                          # HALT (wait vsync)
a.db(0x14)                          # INC D (scroll X++)
a.db(0x7A)                          # LD A, D
a.db(0xED, 0x92, 0x16)              # NEXTREG 0x16, A
a.db(0xCB, 0x42)                    # BIT 0, D (scroll Y every 2 frames)
a.jr_label(0x20, 'main_loop')       # JR NZ, main_loop
a.db(0x1C)                          # INC E
a.db(0x7B)                          # LD A, E
a.db(0xFE, 0xC0)                    # CP 192
a.jr_label(0x38, 'y_ok')            # JR C, y_ok
a.db(0x1E, 0x00)                    # LD E, 0
a.db(0xAF)                          # XOR A
a.label('y_ok')
a.db(0xED, 0x92, 0x17)              # NEXTREG 0x17, A
a.jr_label(0x18, 'main_loop')       # JR main_loop

# --- DMA program tables ---
# 13 bytes: Copy 8192 bytes from 0xC000 -> 0xE000 (both incrementing memory)
a.label('dma_copy_prog')
a.db(
    0xC3,                           # WR6: Reset
    0x7D, 0x00, 0xC0, 0x00, 0x20,   # WR0: A->B, src=0xC000, len=0x2000 (8192)
    0x14,                           # WR1: Port A = mem, increment
    0x10,                           # WR2: Port B = mem, increment
    0xAD, 0x00, 0xE0,               # WR4: Continuous, dst=0xE000
    0xCF,                           # WR6: Load
    0x87,                           # WR6: Enable DMA
)

# 13 bytes: Fill 96 bytes from fixed byte 'fill_val' (0xE3) -> dst (patched)
a.label('dma_fill_prog')
a.db(0xC3)                          # WR6: Reset
a.db(0x7D); a.dw_label('fill_val')  # WR0: A->B, src=fill_val
a.db(96, 0x00)                      # len = 96
a.db(0x24)                          # WR1: Port A = mem, FIXED
a.db(0x10)                          # WR2: Port B = mem, increment
a.db(0xAD)                          # WR4: Continuous, dst follows
a.label('dma_fill_dst')
a.db(0x50, 0xE0)                    # patched dst
a.db(0xCF)                          # WR6: Load
a.db(0x87)                          # WR6: Enable DMA

a.label('fill_val')
a.db(0xE3)                          # Transparent magenta

a.resolve()

# Build 48K SNA (27-byte header + 49152-byte RAM 0x4000..0xFFFF)
ram = bytearray(49152)
ram[ORG - 0x4000 : ORG - 0x4000 + len(a.buf)] = a.buf

# Put return address 0x8000 on stack at SP=0xBF00 (offset 0x7F00 in RAM)
sp = 0xBF00
ram[sp - 0x4000] = ORG & 0xFF
ram[sp - 0x4000 + 1] = (ORG >> 8) & 0xFF

# 27-byte SNA header:
# I(1), HL'(2), DE'(2), BC'(2), AF'(2), HL(2), DE(2), BC(2), IY(2), IX(2),
# IFF2(1), R(1), AF(2), SP(2), IM(1), Border(1)
hdr = struct.pack(
    '<BHHHHHHHHHBBHHBB',
    0x3F,       # I
    0, 0, 0, 0, # HL', DE', BC', AF'
    0, 0, 0,    # HL, DE, BC
    0x5C3A, 0,  # IY, IX
    0x00,       # IFF2 (DI)
    0x00,       # R
    0x0000,     # AF
    sp,         # SP -> pops 0x8000 on RETN!
    1,          # IM 1
    1,          # Border = blue
)
assert len(hdr) == 27

out_path = 'DMADEMO.SNA'
with open(out_path, 'wb') as f:
    f.write(hdr)
    f.write(ram)
print(f"Wrote {out_path}: {len(hdr)+len(ram)} bytes (code {len(a.buf)} bytes @ 0x{ORG:04X})")
