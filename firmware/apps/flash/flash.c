/* Standalone on-SD EPCS4 core flasher app (/APPS/FLASH.BIN).
 *
 * Loaded at 0x6000 by MENU.BIN's run_sd_app() trampoline while boot_overlay=1.
 * Reuses MENU's FAT16/32 reader (fat.c) and Spectrum screen UI (ui.c).
 *
 * Safety workflow:
 *   1. Probe EPCS4 via ports F1h (ctrl) / F8h (fast 8-bit hardware SPI shifter)
 *      using RDID (0xAB -> 0x12).
 *   2. Browse SD card for .POF (Altera EPCS4 packet format), .PLD (OCM 512 KiB),
 *      or .RPD (raw 512 KiB).
 *   3. Detect Cyclone I EP1C12 sync word & bit order (LSB-first 6A D6 FF 7F vs
 *      MSB-first 56 6B FF FE), normalize to MSB-first EPCS4 wire bytes, stage
 *      all 524,288 bytes into SDRAM 0x080000..0x0FFFFF, and verify SDRAM
 *      readback CRC-16 BEFORE touching flash.
 *   4. Require explicit 'Y' confirmation on summary screen.
 *   5. Clear BP2..BP0 if set, erase all 8 x 64 KiB sectors (0xD8), program
 *      non-FF 256-byte pages (0x02) via hardware SPI OTIR, and readback-verify
 *      every byte (0x03).
 *   6. Park port F1h (OE_EN=0) and return cleanly to /MENU.BIN via JP 0x0000.
 */
#include <stdint.h>
#include <string.h>
#include "fat.h"
#include "ui.h"

__sfr __at (0xd6) dma_addr0;
__sfr __at (0xd7) dma_addr1;
__sfr __at (0xd8) dma_addr2;
__sfr __at (0xd9) dma_data;
__sfr __at (0xf0) tool_ctrl;
__sfr __at (0xf1) epcs_port;
__sfr __at (0xf8) epcs_data;

/* Port F1h bit definitions (epcs_asmi_bridge.v) */
#define ASMI_ASDO    0x01u
#define ASMI_DCLK    0x02u
#define ASMI_NCSO    0x04u
#define ASMI_OE_EN   0x08u
#define ASMI_PARK    ASMI_NCSO                       /* OE_EN=0 (Hi-Z), nCSO=1 */
#define ASMI_IDLE    (ASMI_OE_EN | ASMI_NCSO | ASMI_ASDO)
#define ASMI_SEL     (ASMI_OE_EN)                    /* OE_EN=1, nCSO=0, DCLK=0 */

/* EPCS4 geometry & SPI commands */
#define EPCS4_ID         0x12u
#define EPCS4_SIZE       524288UL
#define EPCS4_SECTORS    8u
#define EPCS4_PAGES      2048u

#define CMD_WRSR         0x01u
#define CMD_PP           0x02u
#define CMD_READ         0x03u
#define CMD_RDSR         0x05u
#define CMD_WREN         0x06u
#define CMD_RDID         0xabu
#define CMD_SE           0xd8u

#define SDRAM_STAGE_BASE 0x080000UL

#define MAX_ENTRIES      48u
#define PAGE_ROWS        12u
#define MAX_DEPTH        6u

static File entries[MAX_ENTRIES];
static uint32_t dir_stack[MAX_DEPTH];
static uint8_t bitrev[256];
static uint8_t crc_lo[256];
static uint8_t crc_hi[256];
static uint8_t page_buf[256];
static uint8_t verify_buf[256];

/* Streaming reader cursor over fat.c's 512-byte sector[] */
static uint16_t stream_pos;
static uint32_t stream_rem;

static void init_tables(void) {
    for (uint16_t i = 0; i < 256; ++i) {
        uint8_t v = (uint8_t)i;
        uint8_t r = 0;
        for (uint8_t b = 0; b < 8; ++b) {
            r = (uint8_t)((r << 1) | (v & 1u));
            v >>= 1;
        }
        bitrev[i] = r;

        uint16_t c = (uint16_t)(i << 8);
        for (uint8_t b = 0; b < 8; ++b) {
            c = (c & 0x8000u) ? (uint16_t)((c << 1) ^ 0x1021u) : (uint16_t)(c << 1);
        }
        crc_lo[i] = (uint8_t)c;
        crc_hi[i] = (uint8_t)(c >> 8);
    }
}

static void sdram_seek(uint32_t addr) {
    dma_addr0 = (uint8_t)addr;
    dma_addr1 = (uint8_t)(addr >> 8);
    dma_addr2 = (uint8_t)((addr >> 16) & 0x3fu);
}

static void sdram_out256(const uint8_t *ptr) __naked {
    ptr;
    __asm
        ld bc,#0x00d9
        otir
        ret
    __endasm;
}

static void sdram_in256(uint8_t *ptr) __naked {
    ptr;
    __asm
        ld bc,#0x00d9
        inir
        ret
    __endasm;
}

static uint16_t asm_crc;

static uint16_t crc16_byte(uint16_t crc, uint8_t data) {
    uint8_t idx = (uint8_t)((crc >> 8) ^ data);
    return (uint16_t)(((uint16_t)(crc_hi[idx] ^ (uint8_t)crc) << 8) | crc_lo[idx]);
}

/* Fast Z80 assembly CRC-16 over 256 bytes in page_buf (updates asm_crc). */
static void crc_page_256(void) __naked {
    __asm
        push ix
        ld ix, #_page_buf
        ld de, (_asm_crc)
        ld b, #0
    00010$:
        ld a, (ix)
        inc ix
        xor d
        ld c, a
        add a, #<(_crc_hi)
        ld l, a
        adc a, #>(_crc_hi)
        sub l
        ld h, a
        ld a, (hl)
        xor e
        ld d, a
        ld a, c
        add a, #<(_crc_lo)
        ld l, a
        adc a, #>(_crc_lo)
        sub l
        ld h, a
        ld e, (hl)
        djnz 00010$
        ld (_asm_crc), de
        pop ix
        ret
    __endasm;
}

/* Fast Z80 assembly bitrev + CRC-16 over 256 bytes in page_buf (updates asm_crc). */
static void bitrev_crc_page_256(void) __naked {
    __asm
        push ix
        ld ix, #_page_buf
        ld de, (_asm_crc)
        ld b, #0
    00020$:
        ld a, (ix)
        add a, #<(_bitrev)
        ld l, a
        adc a, #>(_bitrev)
        sub l
        ld h, a
        ld a, (hl)
        ld (ix), a
        inc ix
        xor d
        ld c, a
        add a, #<(_crc_hi)
        ld l, a
        adc a, #>(_crc_hi)
        sub l
        ld h, a
        ld a, (hl)
        xor e
        ld d, a
        ld a, c
        add a, #<(_crc_lo)
        ld l, a
        adc a, #>(_crc_lo)
        sub l
        ld h, a
        ld e, (hl)
        djnz 00020$
        ld (_asm_crc), de
        pop ix
        ret
    __endasm;
}

static void hex2(byte x, byte y, byte color, uint8_t v) {
    static const char hd[] = "0123456789ABCDEF";
    char s[3];
    s[0] = hd[v >> 4];
    s[1] = hd[v & 0x0fu];
    s[2] = 0;
    text(x, y, color, s);
}

static void hex4(byte x, byte y, byte color, uint16_t v) {
    hex2(x, y, color, (uint8_t)(v >> 8));
    hex2((byte)(x + 2), y, color, (uint8_t)v);
}

static void hex6(byte x, byte y, byte color, uint32_t v) {
    hex2(x, y, color, (uint8_t)(v >> 16));
    hex4((byte)(x + 2), y, color, (uint16_t)v);
}

/* -------------------------------------------------------------------------
 * EPCS4 Hardware-Accelerated Mode-0 SPI Driver (Port F1h ctrl / F8h data)
 * ------------------------------------------------------------------------- */
static void epcs_park(void) {
    epcs_port = ASMI_PARK;
}

static void epcs_cs_low(void) {
    epcs_port = ASMI_IDLE;
    epcs_port = ASMI_SEL | ASMI_ASDO;
}

static void epcs_cs_high(void) {
    epcs_port = ASMI_IDLE;
    epcs_port = ASMI_PARK;
}

static uint8_t epcs_xfer(uint8_t tx) __naked {
    tx;
    __asm
        out (#0xf8), a
        in a, (#0xf8)
        ret
    __endasm;
}

static void epcs_out256(const uint8_t *buf) __naked {
    buf;
    __asm
        ld bc, #0x00f8
        otir
        ret
    __endasm;
}

static void epcs_in256(uint8_t *buf) __naked {
    buf;
    __asm
        ld bc, #0x00f8
        ld e, #0xff
    00001$:
        out (c), e
        ini
        jr nz, 00001$
        ret
    __endasm;
}

static uint8_t epcs_read_id(void) {
    uint8_t id;
    epcs_cs_low();
    epcs_xfer(CMD_RDID);
    epcs_xfer(0x00u);
    epcs_xfer(0x00u);
    epcs_xfer(0x00u);
    id = epcs_xfer(0xffu);
    epcs_cs_high();
    return id;
}

static uint8_t epcs_read_sr(void) {
    uint8_t sr;
    epcs_cs_low();
    epcs_xfer(CMD_RDSR);
    sr = epcs_xfer(0xffu);
    epcs_cs_high();
    return sr;
}

static void epcs_wren(void) {
    epcs_cs_low();
    epcs_xfer(CMD_WREN);
    epcs_cs_high();
}

static uint8_t epcs_wait_ready(uint32_t max_polls) {
    while (max_polls--) {
        if ((epcs_read_sr() & 0x01u) == 0u) return 1;
    }
    return 0;
}

static uint8_t epcs_clear_protect(void) {
    if ((epcs_read_sr() & 0x1cu) == 0u) return 1;
    epcs_wren();
    epcs_cs_low();
    epcs_xfer(CMD_WRSR);
    epcs_xfer(0x00u);
    epcs_cs_high();
    if (!epcs_wait_ready(200000UL)) return 0;
    return (epcs_read_sr() & 0x1cu) == 0u;
}

static uint8_t epcs_erase_sector(uint8_t sec) {
    for (uint8_t attempt = 0; attempt < 2u; ++attempt) {
        epcs_wren();
        epcs_cs_low();
        epcs_xfer(CMD_SE);
        epcs_xfer(sec);
        epcs_xfer(0x00u);
        epcs_xfer(0x00u);
        epcs_cs_high();
        if (epcs_wait_ready(500000UL)) return 1;
    }
    return 0;
}

static uint8_t epcs_program_page(uint16_t page, const uint8_t *buf) {
    epcs_wren();
    epcs_cs_low();
    epcs_xfer(CMD_PP);
    epcs_xfer((uint8_t)(page >> 8));
    epcs_xfer((uint8_t)page);
    epcs_xfer(0x00u);
    epcs_out256(buf);
    epcs_cs_high();
    return epcs_wait_ready(100000UL);
}

/* -------------------------------------------------------------------------
 * FAT Streaming Reader + POF / RPD Parser & SDRAM Staging
 * ------------------------------------------------------------------------- */
static uint8_t stream_open(const File *f) {
    if (!file_open(f)) return 0;
    stream_pos = 512u;
    stream_rem = f->size;
    return 1;
}

static uint8_t stream_read(uint8_t *dst, uint16_t len) {
    while (len) {
        if (!stream_rem) return 0;
        if (stream_pos >= 512u) {
            if (file_next() != 1) return 0;
            stream_pos = 0;
        }
        uint16_t avail = 512u - stream_pos;
        if ((uint32_t)avail > stream_rem) avail = (uint16_t)stream_rem;
        uint16_t take = len < avail ? len : avail;
        if (dst) {
            memcpy(dst, sector + stream_pos, take);
            dst += take;
        }
        stream_pos += take;
        stream_rem -= take;
        len -= take;
    }
    return 1;
}

static uint8_t stream_skip(uint32_t count) {
    while (count) {
        uint16_t step = count > 512UL ? 512u : (uint16_t)count;
        if (!stream_read(0, step)) return 0;
        count -= step;
    }
    return 1;
}

static uint16_t le16(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static uint32_t le32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

typedef struct {
    uint8_t  fmt;          /* 0 = RPD, 1 = POF, 2 = PLD */
    uint8_t  bit_reversed;
    uint16_t crc16;
} StagedImage;

static uint8_t has_ext(const char *name, const char *ext);

static uint8_t stage_and_verify_image(const File *f, StagedImage *info, const char **err_msg) {
    uint8_t hdr[12];
    uint8_t probe[64];
    uint8_t rev = 0;
    uint8_t found_sync = 0;
    uint16_t crc_w = 0xffffu;
    uint16_t crc_r = 0xffffu;

    memset(info, 0, sizeof *info);
    if (!stream_open(f)) {
        *err_msg = "Cannot open file";
        return 0;
    }

    if (f->size == EPCS4_SIZE) {
        /* Raw 512 KiB .PLD or .RPD image */
        info->fmt = has_ext(f->name, "PLD") ? 2u : 0u;
        if (!stream_read(probe, 64)) {
            *err_msg = "PLD/RPD read error";
            return 0;
        }
    } else if (f->size > EPCS4_SIZE) {
        /* Check Altera .POF container */
        uint32_t npkt;
        uint8_t saw_epcs4 = 0;
        uint8_t found_data = 0;

        if (!stream_read(hdr, 12)) {
            *err_msg = "POF header read error";
            return 0;
        }
        if (hdr[0] != 'P' || hdr[1] != 'O' || hdr[2] != 'F' || hdr[3] != 0) {
            *err_msg = "Not a valid POF/PLD/RPD";
            return 0;
        }
        info->fmt = 1u;
        npkt = le32(hdr + 8);
        if (npkt == 0 || npkt > 32UL) {
            *err_msg = "Malformed POF packets";
            return 0;
        }

        for (uint32_t i = 0; i < npkt; ++i) {
            uint8_t ph[6];
            uint16_t tag;
            uint32_t plen;
            if (!stream_read(ph, 6)) {
                *err_msg = "Truncated POF packet";
                return 0;
            }
            tag = le16(ph);
            plen = le32(ph + 2);
            if (tag == 2u) {
                /* Device name packet: verify EPCS4 */
                char dev[16];
                uint16_t dlen = plen < 15UL ? (uint16_t)plen : 15u;
                if (!stream_read((uint8_t *)dev, dlen)) {
                    *err_msg = "POF device read error";
                    return 0;
                }
                dev[dlen] = 0;
                if (plen > dlen && !stream_skip(plen - dlen)) {
                    *err_msg = "POF device skip error";
                    return 0;
                }
                if (strncmp(dev, "EPCS4", 5) == 0) saw_epcs4 = 1;
            } else if (tag == 17u || tag == 7u) {
                uint32_t subhdr = 0;
                if (tag == 17u && plen == EPCS4_SIZE + 12UL) subhdr = 12UL;
                else if (tag == 7u && plen == EPCS4_SIZE + 8UL) subhdr = 8UL;
                else if (plen == EPCS4_SIZE) subhdr = 0UL;
                else {
                    *err_msg = "POF data != 512K EPCS4";
                    return 0;
                }
                if (subhdr && !stream_skip(subhdr)) {
                    *err_msg = "POF subheader error";
                    return 0;
                }
                if (!stream_read(probe, 64)) {
                    *err_msg = "POF bitstream read error";
                    return 0;
                }
                found_data = 1;
                break;
            } else {
                if (!stream_skip(plen)) {
                    *err_msg = "POF packet skip error";
                    return 0;
                }
            }
        }
        if (!saw_epcs4) {
            *err_msg = "POF is not for EPCS4";
            return 0;
        }
        if (!found_data) {
            *err_msg = "POF missing bitstream";
            return 0;
        }
    } else {
        *err_msg = "File too small (<512K)";
        return 0;
    }

    /* Detect Cyclone I EP1C12 preamble & bit order after leading 0xFF bytes.
     * Use explicit pointer increments to avoid SDCC 4.6.0 offset-folding bugs. */
    {
        const uint8_t *p = probe;
        const uint8_t *end = probe + 57u;
        while (p < end && *p == 0xffu) ++p;
        if (p < end) {
            uint8_t b0 = p[0];
            uint8_t b1 = p[1];
            uint8_t b2 = p[2];
            uint8_t b3 = p[3];
            if (b0 == 0x6au && b1 == 0xd6u && b2 == 0xffu && b3 == 0x7fu) {
                rev = 1;
                found_sync = 1;
            } else if (b0 == 0x56u && b1 == 0x6bu && b2 == 0xffu && b3 == 0xfeu) {
                rev = 0;
                found_sync = 1;
            }
        }
    }
    if (!found_sync) {
        *err_msg = "Bad Cyclone I sync header";
        return 0;
    }
    info->bit_reversed = rev;

    /* Stage full 512 KiB normalized MSB-first image into SDRAM 0x080000..0x0FFFFF */
    line(18, MINT, "Staging 0/512K to SDRAM...");
    sdram_seek(SDRAM_STAGE_BASE);
    for (uint8_t i = 0; i < 64u; ++i) {
        uint8_t b = rev ? bitrev[probe[i]] : probe[i];
        crc_w = crc16_byte(crc_w, b);
        dma_data = b;
    }

    uint32_t written = 64UL;
    uint32_t next_ui = 32768UL;
    while (written < EPCS4_SIZE) {
        uint16_t chunk = (uint16_t)((EPCS4_SIZE - written) > 256UL ? 256UL : (EPCS4_SIZE - written));
        if (!stream_read(page_buf, chunk)) {
            *err_msg = "SD read failed mid-image";
            return 0;
        }
        if (chunk == 256u) {
            asm_crc = crc_w;
            if (rev) bitrev_crc_page_256();
            else crc_page_256();
            crc_w = asm_crc;
            sdram_out256(page_buf);
        } else {
            if (rev) {
                for (uint16_t i = 0; i < chunk; ++i) {
                    uint8_t b = bitrev[page_buf[i]];
                    page_buf[i] = b;
                    crc_w = crc16_byte(crc_w, b);
                }
            } else {
                for (uint16_t i = 0; i < chunk; ++i) {
                    crc_w = crc16_byte(crc_w, page_buf[i]);
                }
            }
            for (uint16_t i = 0; i < chunk; ++i) dma_data = page_buf[i];
        }
        written += chunk;
        if (written >= next_ui) {
            line(18, MINT, "Staging     /512K to SDRAM");
            number(10, 18, MINT, written >> 10, 10);
            next_ui += 32768UL;
        }
    }

    /* Full 512 KiB SDRAM readback CRC-16 verification before any EPCS4 erase */
    line(18, ICE, "Verifying 512K in SDRAM...");
    sdram_seek(SDRAM_STAGE_BASE);
    asm_crc = 0xffffu;
    for (uint16_t p = 0; p < EPCS4_PAGES; ++p) {
        sdram_in256(page_buf);
        crc_page_256();
    }
    crc_r = asm_crc;
    if (crc_r != crc_w) {
        *err_msg = "SDRAM CRC verify failed!";
        return 0;
    }

    info->crc16 = crc_w;
    return 1;
}

/* -------------------------------------------------------------------------
 * Directory Browser (.POF / .RPD filter)
 * ------------------------------------------------------------------------- */
static uint8_t has_ext(const char *name, const char *ext) {
    const char *dot = strchr(name, '.');
    return dot && strcmp(dot + 1, ext) == 0;
}

static uint8_t load_dir(uint32_t cluster, uint8_t has_parent) {
    File item;
    uint8_t count = 0;
    uint8_t res;
    if (has_parent) {
        memset(&entries[0], 0, sizeof entries[0]);
        strcpy(entries[0].name, "..");
        entries[0].dir = 2;
        count = 1;
    }
    if (!dir_open(cluster)) return 0xffu;
    while ((res = dir_next(&item)) == 1) {
        if (!item.dir && !has_ext(item.name, "POF") &&
            !has_ext(item.name, "PLD") && !has_ext(item.name, "RPD"))
            continue;
        if (count >= MAX_ENTRIES) break;
        uint8_t pos = count;
        while (pos > has_parent) {
            const File *prev = &entries[pos - 1];
            if (prev->dir != item.dir) {
                if (prev->dir) break;
            } else if (strcmp(prev->name, item.name) <= 0) {
                break;
            }
            entries[pos] = *prev;
            --pos;
        }
        entries[pos] = item;
        ++count;
    }
    return res == 2 ? 0xffu : count;
}

static uint8_t browse_images(uint8_t flash_id, File *picked) {
    uint8_t depth = 0;
    dir_stack[0] = 0;

    for (;;) {
        uint8_t count = load_dir(dir_stack[depth], depth > 0);
        if (count == 0xffu) {
            notice("SD directory read error");
            return 0;
        }
        uint8_t sel = 0;
        uint8_t top = 0;
        uint8_t redraw = 1;

        for (;;) {
            if (redraw) {
                title("EPCS4 Flasher v0.5");
                text(2, 3, ICE, "Flash ID:");
                hex2(12, 3, flash_id == EPCS4_ID ? MINT : RED, flash_id);
                text(15, 3, flash_id == EPCS4_ID ? MINT : RED,
                     flash_id == EPCS4_ID ? "EPCS4 OK" : "UNEXPECTED!");
                text(2, 4, DIM, depth ? "Pick .POF/.PLD/.RPD (Sub)" : "Pick .POF/.PLD/.RPD (Root)");

                if (!count) {
                    line(8, GOLD, "No .POF/.PLD/.RPD files");
                } else {
                    uint8_t shown = (uint8_t)(count - top);
                    if (shown > PAGE_ROWS) shown = PAGE_ROWS;
                    for (uint8_t i = 0; i < shown; ++i) {
                        const File *e = &entries[top + i];
                        uint8_t y = (uint8_t)(6 + i);
                        if (e->dir) {
                            text(2, y, ICE, e->name);
                            text(24, y, DIM, e->dir == 2 ? "UP" : "DIR");
                        } else {
                            text(2, y, WHITE, e->name);
                            number(23, y, DIM, (e->size + 1023UL) >> 10, 10);
                            text(27, y, DIM, "K");
                        }
                    }
                }
                footer("Enter select   Esc -> Menu");
                redraw = 0;
            }

            if (count) paint(1, (byte)(6 + (sel - top)), 30, SELECT);
            byte k = key();
            if (count) {
                byte row = (byte)(6 + (sel - top));
                paint(1, row, 30, entries[sel].dir ? ICE : WHITE);
                paint(23, row, 7, DIM);
            }

            if (k == BACK) {
                if (depth > 0) {
                    --depth;
                    break;
                }
                return 0;
            }
            if (!count) continue;
            if (k == UP) {
                sel = sel ? (uint8_t)(sel - 1) : (uint8_t)(count - 1);
                if (sel < top || sel >= top + PAGE_ROWS) {
                    top = (uint8_t)((sel / PAGE_ROWS) * PAGE_ROWS);
                    redraw = 1;
                }
            } else if (k == DOWN) {
                sel = (uint8_t)(sel + 1 < count ? sel + 1 : 0);
                if (sel < top || sel >= top + PAGE_ROWS) {
                    top = (uint8_t)((sel / PAGE_ROWS) * PAGE_ROWS);
                    redraw = 1;
                }
            } else if (k == OK) {
                const File *e = &entries[sel];
                if (e->dir == 2) {
                    --depth;
                    break;
                } else if (e->dir == 1) {
                    if (depth + 1 < MAX_DEPTH) {
                        dir_stack[++depth] = e->cluster;
                        break;
                    }
                } else {
                    *picked = *e;
                    return 1;
                }
            }
        }
    }
}

/* -------------------------------------------------------------------------
 * Erase, Program, and Full 512 KiB Readback Verify
 * ------------------------------------------------------------------------- */
static uint8_t execute_flash(const File *f, const StagedImage *info) {
    uint8_t id = epcs_read_id();
    if (id != EPCS4_ID) {
        notice("EPCS4 ID mismatch! Aborted.");
        return 0;
    }

    title("Flashing EPCS4...");
    text(2, 4, ICE, "Image:");
    text(10, 4, WHITE, f->name);
    text(2, 5, ICE, "CRC16:");
    hex4(10, 5, MINT, info->crc16);
    text(2, 7, RED, "DO NOT POWER OFF OR RESET!");

    if (!epcs_clear_protect()) {
        epcs_park();
        notice("Status unlock timeout!");
        return 0;
    }

    /* 1. Erase all 8 x 64 KiB sectors */
    for (uint8_t s = 0; s < EPCS4_SECTORS; ++s) {
        line(10, GOLD, "Erasing sector   / 8 ...");
        number(17, 10, GOLD, (dword)(s + 1), 10);
        if (!epcs_erase_sector(s)) {
            epcs_park();
            notice("Sector erase timeout!");
            return 0;
        }
    }
    line(10, MINT, "Erase 8/8 sectors OK");

    /* 2. Program 2,048 x 256-byte pages from SDRAM 0x080000 */
    sdram_seek(SDRAM_STAGE_BASE);
    for (uint16_t p = 0; p < EPCS4_PAGES; ++p) {
        uint8_t all_ff = 1;
        sdram_in256(page_buf);
        for (uint16_t i = 0; i < 256u; ++i) {
            if (page_buf[i] != 0xffu) {
                all_ff = 0;
                break;
            }
        }
        if (!all_ff) {
            if (!epcs_program_page(p, page_buf)) {
                epcs_park();
                notice("Page program timeout!");
                return 0;
            }
        }
        if ((p & 63u) == 63u) {
            line(12, GOLD, "Programming     / 512K ...");
            number(14, 12, GOLD, (dword)((p + 1u) >> 2), 10);
        }
    }
    line(12, MINT, "Program 512/512K OK");

    /* 3. Full 512 KiB readback verify (0x03) byte-for-byte against SDRAM */
    sdram_seek(SDRAM_STAGE_BASE);
    uint16_t crc_v = 0xffffu;
    uint32_t addr = 0;
    for (uint16_t p = 0; p < EPCS4_PAGES; ++p) {
        sdram_in256(page_buf);
        epcs_cs_low();
        epcs_xfer(CMD_READ);
        epcs_xfer((uint8_t)(p >> 8));
        epcs_xfer((uint8_t)p);
        epcs_xfer(0x00u);
        epcs_in256(verify_buf);
        epcs_cs_high();
        for (uint16_t i = 0; i < 256u; ++i) {
            uint8_t exp_b = page_buf[i];
            uint8_t got_b = verify_buf[i];
            if (got_b != exp_b) {
                epcs_park();
                line(14, RED, "VERIFY MISMATCH AT");
                hex6(21, 14, RED, addr);
                text(2, 16, WHITE, "Exp:");
                hex2(7, 16, MINT, exp_b);
                text(12, 16, WHITE, "Got:");
                hex2(17, 16, RED, got_b);
                footer("FLASH FAILED! Any key -> Menu");
                key();
                return 0;
            }
            crc_v = crc16_byte(crc_v, got_b);
            ++addr;
        }
        if ((p & 63u) == 63u) {
            line(14, ICE, "Verifying     / 512K ...");
            number(12, 14, ICE, (dword)((p + 1u) >> 2), 10);
        }
    }

    epcs_park();
    if (crc_v != info->crc16) {
        notice("Final verify CRC mismatch!");
        return 0;
    }

    line(14, MINT, "Verify 512/512K OK (0 errs)");
    text(2, 17, MINT, "FLASH COMPLETE! CRC:");
    hex4(23, 17, MINT, crc_v);
    line(19, GOLD, "Power cycle to boot new core");
    footer("Press any key -> Menu");
    key();
    return 1;
}

void main(void) {
    epcs_park();
    init_tables();

    if (!mount()) {
        title("TRHMSX EPCS4 Flasher");
        notice("SD card mount failed");
        return;
    }

    for (;;) {
        File picked;
        StagedImage info;
        const char *err_msg = "Stage failed";
        uint8_t flash_id = epcs_read_id();

        if (!browse_images(flash_id, &picked)) {
            epcs_park();
            return; /* crt0_app.s returns cleanly to /MENU.BIN via JP 0x0000 */
        }

        title("Staging & Verify Image");
        text(2, 4, ICE, "File:");
        text(9, 4, WHITE, picked.name);

        if (!stage_and_verify_image(&picked, &info, &err_msg)) {
            notice(err_msg);
            continue;
        }

        /* Explicit confirmation screen before any EPCS4 erase */
        flash_id = epcs_read_id();
        title("Confirm EPCS4 Flash");
        text(2, 4, ICE, "File:");
        text(10, 4, WHITE, picked.name);
        text(2, 5, ICE, "Format:");
        text(10, 5, GOLD,
             info.fmt == 1u ? "Altera POF (EPCS4)" :
             info.fmt == 2u ? "OCM PLD (512K)" : "Raw RPD (512K)");
        text(2, 6, ICE, "BitOrd:");
        text(10, 6, GOLD, info.bit_reversed ? "LSB->MSB reversed" : "MSB-first direct");
        text(2, 7, ICE, "SDRAM:");
        text(10, 7, MINT, "512K Verified CRC ");
        hex4(28, 7, MINT, info.crc16);
        text(2, 8, ICE, "Flash:");
        hex2(10, 8, flash_id == EPCS4_ID ? MINT : RED, flash_id);
        text(13, 8, flash_id == EPCS4_ID ? MINT : RED,
             flash_id == EPCS4_ID ? "(EPCS4 OK)" : "(ID != 0x12 BLOCKED)");

        line(11, RED, "Erases all 8 x 64K sectors!");
        line(12, GOLD, "DO NOT POWER OFF during flash");
        line(13, DIM, "Keep J8 USB-Blaster backup");

        if (flash_id != EPCS4_ID) {
            footer("Cannot flash: bad EPCS4 ID");
            key();
            continue;
        }

        line(16, WHITE, "Press Y to FLASH, Esc cancel");
        footer("Y Program EPCS4   Esc Back");
        byte k = key();
        if (k == 'Y') {
            execute_flash(&picked, &info);
            epcs_park();
            return;
        }
    }
}
