/* Direct-to-SDRAM .SNA (48K/128K) and .Z80 (v1/v2/v3) snapshot loader.
 * Unpacks guest RAM banks into SDRAM 0x000000..0x01FFFF and emits a 256-byte
 * Z80 register-restore stub at SDRAM 0x04A000..0x04A0FF (executed while
 * core_subsystem.snap_overlay maps 0x0000..0x00FF -> 0x04A000..0x04A0FF). */
#include "snap.h"
#include <string.h>

__sfr __at (0xd6) s_dma_addr0;
__sfr __at (0xd7) s_dma_addr1;
__sfr __at (0xd8) s_dma_addr2;
__sfr __at (0xd9) s_dma_data;

#define SDRAM_STUB_BASE 0x04a000UL
#define SDRAM_TMP_BANK  0x04c000UL
#define BANK_SIZE       16384UL

typedef struct {
    uint8_t a, f, b, c, d, e, h, l;
    uint8_t a2, f2, b2, c2, d2, e2, h2, l2;
    uint16_t ix, iy, sp, pc;
    uint8_t i, r, im, iff1, border;
    uint8_t is_128k, has_ay, has_1ffd;
    uint8_t port_7ffd, port_1ffd, ay_sel;
    uint8_t ay_regs[16];
} SnapRegs;

static uint32_t stream_rem;
static uint16_t stream_pos;
static uint8_t stream_err;

static void sdram_seek(uint32_t addr) {
    s_dma_addr0 = (uint8_t)addr;
    s_dma_addr1 = (uint8_t)(addr >> 8);
    s_dma_addr2 = (uint8_t)((addr >> 16) & 0x3f);
}

static uint32_t bank_sdram_addr(uint8_t bank) {
    return (uint32_t)(bank & 7) << 14;
}

static void stream_init(const File *file) {
    stream_rem = file->size;
    stream_pos = 512;
    stream_err = 0;
}

static uint8_t stream_byte(void) {
    if (!stream_rem) {
        stream_err = 1;
        return 0;
    }
    if (stream_pos >= 512) {
        if (file_next() != 1) {
            stream_err = 1;
            return 0;
        }
        stream_pos = 0;
    }
    --stream_rem;
    return sector[stream_pos++];
}

static uint8_t stream_read(uint8_t *dst, uint16_t len) {
    while (len--) {
        *dst++ = stream_byte();
        if (stream_err) return 0;
    }
    return 1;
}

static uint8_t stream_to_sdram(uint32_t dst_addr, uint16_t len) {
    sdram_seek(dst_addr);
    while (len--) {
        uint8_t b = stream_byte();
        if (stream_err) return 0;
        s_dma_data = b;
    }
    return 1;
}

static void copy_sdram_bank(uint32_t src, uint32_t dst) {
    uint8_t buf[128];
    uint16_t off = 0;
    while (off < BANK_SIZE) {
        sdram_seek(src + off);
        for (uint8_t i = 0; i < 128; ++i) buf[i] = s_dma_data;
        sdram_seek(dst + off);
        for (uint8_t i = 0; i < 128; ++i) s_dma_data = buf[i];
        off += 128;
    }
}

static uint8_t read_guest_byte_48k(uint16_t addr) {
    uint32_t phys;
    if (addr < 0x4000) return 0;
    if (addr < 0x8000) phys = bank_sdram_addr(5) + (addr - 0x4000u);
    else if (addr < 0xc000) phys = bank_sdram_addr(2) + (addr - 0x8000u);
    else phys = bank_sdram_addr(0) + (addr - 0xc000u);
    sdram_seek(phys);
    return s_dma_data;
}

/* Decode Z80 RLE stream (ED ED count value) directly into SDRAM.
 * If compressed_len == 0, stops at 00 ED ED 00 or exact out_len bytes (v1).
 * Otherwise reads exactly compressed_len input bytes (v2/v3). */
static uint8_t decode_z80_rle(uint32_t dst_addr, uint16_t compressed_len,
                              uint8_t stop_at_end, uint32_t out_len) {
    uint32_t written = 0;
    uint16_t consumed = 0;
    uint8_t has_pend = 0;
    uint8_t pend = 0;

    sdram_seek(dst_addr);
    while (written < out_len) {
        uint8_t b;
        if (has_pend) {
            b = pend;
            has_pend = 0;
        } else {
            if (!stop_at_end && consumed >= compressed_len) return 0;
            b = stream_byte();
            if (stream_err) return 0;
            ++consumed;
        }

        if (b == 0xed) {
            uint8_t b2;
            if (!stop_at_end && consumed >= compressed_len) {
                s_dma_data = 0xed;
                ++written;
                break;
            }
            b2 = stream_byte();
            if (stream_err) return 0;
            ++consumed;
            if (b2 == 0xed) {
                uint8_t cnt, val;
                if (!stop_at_end && consumed + 2 > compressed_len) return 0;
                cnt = stream_byte();
                val = stream_byte();
                if (stream_err) return 0;
                consumed += 2;
                if (cnt == 0) return 0;
                while (cnt--) {
                    if (written >= out_len) return 0;
                    s_dma_data = val;
                    ++written;
                }
            } else {
                s_dma_data = 0xed;
                ++written;
                pend = b2;
                has_pend = 1;
            }
        } else {
            s_dma_data = b;
            ++written;
        }
    }

    /* Consume any trailing bytes in a v2/v3 block (none expected for valid blocks). */
    while (!stop_at_end && consumed < compressed_len) {
        (void)stream_byte();
        if (stream_err) return 0;
        ++consumed;
    }
    return written == out_len;
}

static void emit_stub(const SnapRegs *r) {
    uint8_t stub[256];
    uint8_t p = 0;
    uint8_t r_adj;

    memset(stub, 0x00, sizeof stub);

    /* AY register table at 0x00C0..0x00CF */
    memcpy(stub + 0xc0, r->ay_regs, 16);
    /* [F', A', F, A] stack frame at 0x00E0..0x00E3 */
    stub[0xe0] = r->f2;
    stub[0xe1] = r->a2;
    stub[0xe2] = r->f;
    stub[0xe3] = r->a;

    /* 1. DI + Border */
    stub[p++] = 0xf3; /* DI */
    stub[p++] = 0x3e; stub[p++] = r->border & 7;
    stub[p++] = 0xd3; stub[p++] = 0xfe;

    /* 2. Optional AY-3-8912 registers (16 regs + selected index) */
    if (r->has_ay) {
        stub[p++] = 0x21; stub[p++] = 0xc0; stub[p++] = 0x00; /* LD HL, 00C0h */
        stub[p++] = 0x1e; stub[p++] = 0x00;                   /* LD E, 0 */
        {
            uint8_t loop = p;
            stub[p++] = 0x01; stub[p++] = 0xfd; stub[p++] = 0xff; /* LD BC, FFFDh */
            stub[p++] = 0xed; stub[p++] = 0x59;                   /* OUT (C), E */
            stub[p++] = 0x7e;                                     /* LD A, (HL) */
            stub[p++] = 0x06; stub[p++] = 0xbf;                   /* LD B, BFh */
            stub[p++] = 0xed; stub[p++] = 0x79;                   /* OUT (C), A */
            stub[p++] = 0x23;                                     /* INC HL */
            stub[p++] = 0x1c;                                     /* INC E */
            stub[p++] = 0x7b;                                     /* LD A, E */
            stub[p++] = 0xfe; stub[p++] = 0x10;                   /* CP 16 */
            uint8_t next_pc = (uint8_t)(p + 2);
            stub[p++] = 0x20;
            stub[p++] = (uint8_t)(loop - next_pc); /* JR NZ, loop */
        }
        stub[p++] = 0x01; stub[p++] = 0xfd; stub[p++] = 0xff; /* LD BC, FFFDh */
        stub[p++] = 0x3e; stub[p++] = r->ay_sel & 0x0f;       /* LD A, ay_sel */
        stub[p++] = 0xed; stub[p++] = 0x79;                   /* OUT (C), A */
    }

    /* 3. Optional 1FFD / 7FFD paging (write 7FFD last in case bit 5 locks paging) */
    if (r->has_1ffd) {
        stub[p++] = 0x01; stub[p++] = 0xfd; stub[p++] = 0x1f;
        stub[p++] = 0x3e; stub[p++] = r->port_1ffd;
        stub[p++] = 0xed; stub[p++] = 0x79;
    }
    if (r->is_128k) {
        stub[p++] = 0x01; stub[p++] = 0xfd; stub[p++] = 0x7f;
        stub[p++] = 0x3e; stub[p++] = r->port_7ffd;
        stub[p++] = 0xed; stub[p++] = 0x79;
    }

    /* 4. Interrupt mode + I register */
    stub[p++] = 0xed;
    stub[p++] = (r->im == 2) ? 0x5e : (r->im == 1) ? 0x56 : 0x46;
    stub[p++] = 0x3e; stub[p++] = r->i;
    stub[p++] = 0xed; stub[p++] = 0x47; /* LD I, A */

    /* 5. Alternate registers BC', DE', HL', AF' */
    stub[p++] = 0x01; stub[p++] = r->c2; stub[p++] = r->b2;
    stub[p++] = 0x11; stub[p++] = r->e2; stub[p++] = r->d2;
    stub[p++] = 0x21; stub[p++] = r->l2; stub[p++] = r->h2;
    stub[p++] = 0xd9; /* EXX */
    stub[p++] = 0x31; stub[p++] = 0xe0; stub[p++] = 0x00; /* LD SP, 00E0h */
    stub[p++] = 0xf1; /* POP AF -> AF' */
    stub[p++] = 0x08; /* EX AF, AF' */

    /* 6. Main registers IX, IY, BC, DE, HL */
    stub[p++] = 0xdd; stub[p++] = 0x21; stub[p++] = (uint8_t)r->ix; stub[p++] = (uint8_t)(r->ix >> 8);
    stub[p++] = 0xfd; stub[p++] = 0x21; stub[p++] = (uint8_t)r->iy; stub[p++] = (uint8_t)(r->iy >> 8);
    stub[p++] = 0x01; stub[p++] = r->c; stub[p++] = r->b;
    stub[p++] = 0x11; stub[p++] = r->e; stub[p++] = r->d;
    stub[p++] = 0x21; stub[p++] = r->l; stub[p++] = r->h;

    /* 7. R register adjusted for the 5 remaining M1 fetches:
     *    POP AF, LD SP, JR 00FA, EI/NOP, JP pc */
    r_adj = (uint8_t)((r->r & 0x80) | ((r->r - 5) & 0x7f));
    stub[p++] = 0x3e; stub[p++] = r_adj;
    stub[p++] = 0xed; stub[p++] = 0x4f; /* LD R, A */

    /* 8. Restore AF and SP, then jump to fixed exit trampoline at 0x00FA */
    stub[p++] = 0xf1; /* POP AF from 0x00E2..0x00E3 */
    stub[p++] = 0x31; stub[p++] = (uint8_t)r->sp; stub[p++] = (uint8_t)(r->sp >> 8);
    stub[p++] = 0xc3; stub[p++] = 0xfa; stub[p++] = 0x00; /* JP 00FAh */

    /* 9. Fixed exit at 0x00FA..0x00FD: reading 0x00FD clears snap_overlay. */
    stub[0xfa] = r->iff1 ? 0xfb : 0x00; /* EI or NOP */
    stub[0xfb] = 0xc3;                  /* JP nn */
    stub[0xfc] = (uint8_t)r->pc;
    stub[0xfd] = (uint8_t)(r->pc >> 8);

    sdram_seek(SDRAM_STUB_BASE);
    for (uint16_t i = 0; i < 256; ++i) {
        s_dma_data = stub[i];
    }
}

static uint8_t z80_mode_is_128k(uint16_t ext_len, uint8_t hw_mode) {
    if (ext_len == 23) {
        return hw_mode == 3 || hw_mode == 4;
    }
    return hw_mode == 4 || hw_mode == 5 || hw_mode == 6 ||
           hw_mode == 7 || hw_mode == 8 || hw_mode == 9 ||
           hw_mode == 12 || hw_mode == 13;
}

uint8_t snap_probe(const File *file, uint8_t is_z80, uint8_t *is_128k) {
    *is_128k = 0;
    if (!is_z80) {
        if (file->size == 49179UL) {
            *is_128k = 0;
            return 1;
        }
        if (file->size == 131103UL || file->size == 147487UL) {
            *is_128k = 1;
            return 1;
        }
        return 0;
    }

    if (file->size < 34UL || !file_open(file)) return 0;
    stream_init(file);
    {
        uint8_t h[36];
        uint16_t pc, ext_len;
        if (!stream_read(h, 30)) return 0;
        pc = (uint16_t)h[6] | ((uint16_t)h[7] << 8);
        if (pc != 0) {
            *is_128k = 0;
            return 1;
        }
        if (!stream_read(h + 30, 5)) return 0;
        ext_len = (uint16_t)h[30] | ((uint16_t)h[31] << 8);
        if (ext_len != 23 && ext_len != 54 && ext_len != 55) return 0;
        if (32UL + ext_len > file->size) return 0;
        *is_128k = z80_mode_is_128k(ext_len, h[34]);
        return 1;
    }
}

static uint8_t stage_sna(const File *file, uint8_t allow_128k) {
    SnapRegs r;
    uint8_t h[27];
    uint8_t is_128 = (file->size != 49179UL);

    if (file->size != 49179UL && file->size != 131103UL && file->size != 147487UL)
        return SNAP_ERR_FORMAT;
    if (is_128 && !allow_128k)
        return SNAP_ERR_PROFILE;
    if (!file_open(file)) return SNAP_ERR_READ;
    stream_init(file);

    memset(&r, 0, sizeof r);
    if (!stream_read(h, 27)) return SNAP_ERR_READ;
    r.i = h[0];
    r.l2 = h[1]; r.h2 = h[2];
    r.e2 = h[3]; r.d2 = h[4];
    r.c2 = h[5]; r.b2 = h[6];
    r.f2 = h[7]; r.a2 = h[8];
    r.l = h[9];  r.h = h[10];
    r.e = h[11]; r.d = h[12];
    r.c = h[13]; r.b = h[14];
    r.iy = (uint16_t)h[15] | ((uint16_t)h[16] << 8);
    r.ix = (uint16_t)h[17] | ((uint16_t)h[18] << 8);
    r.iff1 = (h[19] & 4) ? 1 : 0;
    r.r = h[20];
    r.f = h[21]; r.a = h[22];
    r.sp = (uint16_t)h[23] | ((uint16_t)h[24] << 8);
    r.im = h[25] & 3;
    r.border = h[26] & 7;

    /* First 48K: Bank 5 (4000-7FFF), Bank 2 (8000-BFFF), top 16K (C000-FFFF). */
    if (!stream_to_sdram(bank_sdram_addr(5), BANK_SIZE)) return SNAP_ERR_READ;
    if (!stream_to_sdram(bank_sdram_addr(2), BANK_SIZE)) return SNAP_ERR_READ;

    if (!is_128) {
        if (!stream_to_sdram(bank_sdram_addr(0), BANK_SIZE)) return SNAP_ERR_READ;
        r.pc = (uint16_t)read_guest_byte_48k(r.sp) |
               ((uint16_t)read_guest_byte_48k((uint16_t)(r.sp + 1)) << 8);
        r.sp = (uint16_t)(r.sp + 2);
        if (allow_128k) {
            r.is_128k = 1;
            r.port_7ffd = 0x30; /* 48K BASIC ROM (slot 1) + lock 128K paging */
        } else {
            r.is_128k = 0;
        }
    } else {
        uint8_t foot[4];
        uint8_t mapped_bank;
        if (!stream_to_sdram(SDRAM_TMP_BANK, BANK_SIZE)) return SNAP_ERR_READ;
        if (!stream_read(foot, 4)) return SNAP_ERR_READ;
        r.pc = (uint16_t)foot[0] | ((uint16_t)foot[1] << 8);
        r.port_7ffd = foot[2];
        r.is_128k = 1;
        mapped_bank = r.port_7ffd & 7;
        copy_sdram_bank(SDRAM_TMP_BANK, bank_sdram_addr(mapped_bank));

        for (uint8_t b = 0; b < 8; ++b) {
            if (b == 2 || b == 5 || b == mapped_bank) continue;
            if (!stream_to_sdram(bank_sdram_addr(b), BANK_SIZE))
                return SNAP_ERR_READ;
        }
    }

    emit_stub(&r);
    return SNAP_OK;
}

static uint8_t stage_z80(const File *file, uint8_t allow_128k, uint8_t allow_plus2a) {
    SnapRegs r;
    uint8_t h[30];
    uint8_t f1;
    uint16_t pc;

    if (file->size < 34UL) return SNAP_ERR_FORMAT;
    if (!file_open(file)) return SNAP_ERR_READ;
    stream_init(file);

    memset(&r, 0, sizeof r);
    if (!stream_read(h, 30)) return SNAP_ERR_READ;

    f1 = (h[12] == 0xff) ? 1 : h[12];
    r.a = h[0];  r.f = h[1];
    r.c = h[2];  r.b = h[3];
    r.l = h[4];  r.h = h[5];
    pc = (uint16_t)h[6] | ((uint16_t)h[7] << 8);
    r.sp = (uint16_t)h[8] | ((uint16_t)h[9] << 8);
    r.i = h[10];
    r.r = (uint8_t)((h[11] & 0x7f) | ((f1 & 1) << 7));
    r.border = (f1 >> 1) & 7;
    r.e = h[13]; r.d = h[14];
    r.c2 = h[15]; r.b2 = h[16];
    r.e2 = h[17]; r.d2 = h[18];
    r.l2 = h[19]; r.h2 = h[20];
    r.a2 = h[21]; r.f2 = h[22];
    r.iy = (uint16_t)h[23] | ((uint16_t)h[24] << 8);
    r.ix = (uint16_t)h[25] | ((uint16_t)h[26] << 8);
    r.iff1 = h[27] ? 1 : 0;
    r.im = h[29] & 3;

    if (pc != 0) {
        /* Version 1 (48K): unpack contiguous 48 KiB into Banks 5, 2, 0.
         * Use SDRAM 0x080000..0x08BFFF as linear 48K unpack staging, then
         * copy into physical banks 5, 2, 0. */
        r.pc = pc;
        r.is_128k = 0;
        if (f1 & 0x20) {
            if (!decode_z80_rle(0x080000UL, 0, 1, 49152UL)) return SNAP_ERR_FORMAT;
        } else {
            if (!stream_to_sdram(0x080000UL, BANK_SIZE)) return SNAP_ERR_READ;
            if (!stream_to_sdram(0x084000UL, BANK_SIZE)) return SNAP_ERR_READ;
            if (!stream_to_sdram(0x088000UL, BANK_SIZE)) return SNAP_ERR_READ;
        }
        copy_sdram_bank(0x080000UL, bank_sdram_addr(5));
        copy_sdram_bank(0x084000UL, bank_sdram_addr(2));
        copy_sdram_bank(0x088000UL, bank_sdram_addr(0));
        if (allow_128k) {
            r.is_128k = 1;
            r.port_7ffd = 0x30;
        }
    } else {
        /* Version 2 (ext_len=23) or Version 3 (ext_len=54 or 55) */
        uint8_t ext[55];
        uint16_t ext_len;
        uint8_t len_hdr[2];
        if (!stream_read(len_hdr, 2)) return SNAP_ERR_READ;
        ext_len = (uint16_t)len_hdr[0] | ((uint16_t)len_hdr[1] << 8);
        if (ext_len != 23 && ext_len != 54 && ext_len != 55)
            return SNAP_ERR_FORMAT;
        if (!stream_read(ext, ext_len)) return SNAP_ERR_READ;

        r.pc = (uint16_t)ext[0] | ((uint16_t)ext[1] << 8);
        r.is_128k = z80_mode_is_128k(ext_len, ext[2]);
        if (r.is_128k && !allow_128k)
            return SNAP_ERR_PROFILE;
        r.port_7ffd = ext[3];
        r.has_ay = (r.is_128k || (ext[5] & 4)) ? 1 : 0;
        r.ay_sel = ext[6] & 0x0f;
        memcpy(r.ay_regs, ext + 7, 16);
        if (ext_len == 55 && allow_plus2a) {
            r.has_1ffd = 1;
            r.port_1ffd = ext[54];
        }

        while (stream_rem >= 3) {
            uint8_t bh[3];
            uint16_t clen;
            uint8_t page, bank = 0xff;
            if (!stream_read(bh, 3)) return SNAP_ERR_READ;
            clen = (uint16_t)bh[0] | ((uint16_t)bh[1] << 8);
            page = bh[2];

            if (!r.is_128k) {
                if (page == 4) bank = 2;
                else if (page == 5) bank = 0;
                else if (page == 8) bank = 5;
            } else {
                if (page >= 3 && page <= 10) bank = (uint8_t)(page - 3);
            }

            if (bank == 0xff) {
                /* Skip unsupported/ROM page safely */
                uint16_t skip = (clen == 0xffff) ? (uint16_t)BANK_SIZE : clen;
                while (skip--) {
                    (void)stream_byte();
                    if (stream_err) return SNAP_ERR_READ;
                }
            } else if (clen == 0xffff) {
                if (!stream_to_sdram(bank_sdram_addr(bank), BANK_SIZE))
                    return SNAP_ERR_READ;
            } else {
                if (!decode_z80_rle(bank_sdram_addr(bank), clen, 0, BANK_SIZE))
                    return SNAP_ERR_FORMAT;
            }
        }
        if (!r.is_128k && allow_128k) {
            r.is_128k = 1;
            r.port_7ffd = 0x30;
        }
    }

    emit_stub(&r);
    return SNAP_OK;
}

uint8_t snap_stage(const File *file, uint8_t is_z80, uint8_t allow_128k,
                   uint8_t allow_plus2a) {
    return is_z80 ? stage_z80(file, allow_128k, allow_plus2a)
                  : stage_sna(file, allow_128k);
}
