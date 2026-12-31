/* Standalone on-SD Save / Load State Manager (/APPS/SAVEMGR.BIN).
 *
 * Loaded at 0x6000 by MENU.BIN's run_sd_app() trampoline while boot_overlay=1.
 * Supports:
 *   1. Instant Resume of F8-frozen guest state (SDRAM 0x04A1C0..0x04A1EF +
 *      readback ports F4h..F7h + backed-up Bank 5 screen at 0x058000..0x059FFF).
 *   2. 8 SDRAM Quick-Save Slots (0x100000..0x27FFFF, 192 KiB stride: 256B
 *      CRC-checked header + full 128 KiB guest RAM) for instant save/load.
 *   3. Save to / Load from pre-allocated SD .SNA files (SAVE01.SNA..SAVE04.SNA
 *      in /SAVES or /) via raw SPI CMD24 in-place FAT cluster writes.
 */
#include <stdint.h>
#include <string.h>
#include "fat.h"
#include "ui.h"
#include "stage.h"

__sfr __at (0xd6) dma_addr0;
__sfr __at (0xd7) dma_addr1;
__sfr __at (0xd8) dma_addr2;
__sfr __at (0xd9) dma_data;
__sfr __at (0xda) boot_cfg_status;
__sfr __at (0xdb) boot_profile_err;
__sfr __at (0xdc) boot_options_diag;
__sfr __at (0xdd) boot_diag_out;
__sfr __at (0xde) boot_commit;
__sfr __at (0xea) tap_len0;
__sfr __at (0xeb) tap_len1;
__sfr __at (0xec) tap_len2;
__sfr __at (0xed) joy2_b_port;
__sfr __at (0xee) rom_set0;
__sfr __at (0xef) rom_set1;
__sfr __at (0xf0) tool_ctrl;
__sfr __at (0xf4) snap_7ffd_port;
__sfr __at (0xf5) snap_1ffd_port;
__sfr __at (0xf6) snap_stat_port;
__sfr __at (0xf7) snap_ay_port;
__sfr __at (0xfb) joy_idx_port;
__sfr __at (0xfc) joy_key_port;

#define SDRAM_STAGE_ROM   0x030000UL
#define SDRAM_SNAP_STUB   0x04a000UL
#define SDRAM_NMI_STUB    0x04a100UL
#define SDRAM_TMP_BANK    0x04c000UL
#define SDRAM_STATE_BASE  0x050000UL
#define SDRAM_SCR_BACKUP  0x058000UL
#define SDRAM_SLOT_BASE   0x100000UL
#define SDRAM_SLOT_STRIDE 0x030000UL
#define SDRAM_SLOT_COUNT  8u
#define SD_SLOT_COUNT     4u
#define BANK_SIZE         16384UL

#define STATE_MAGIC       0x4d485254UL /* "TRHM" */
#define STATE_VER         5u
#define SLOT_MAGIC        0x53485254UL /* "TRHS" */
#define SLOT_VER          1u

typedef struct {
    const char *name;
    uint8_t profile_id;
    uint8_t ram_size_id;
    uint8_t timing_id;
    uint8_t paging_id;
    uint8_t rom_slots;
    const char *def_rom;
    const char *alt_rom;
} MgrProfile;

static const MgrProfile mgr_profiles[PROFILE_COUNT] = {
    {"TK90X 48K 60Hz",   7, 1, 4, 1, 1, "TK90X.ROM",    "TK90X48.ROM"},
    {"TK90X 48K 50Hz",   7, 1, 3, 1, 1, "TK90X.ROM",    "TK90X48.ROM"},
    {"TK90X 16K 60Hz",   7, 0, 4, 0, 1, "TK90X.ROM",    "TK90X16.ROM"},
    {"Sinclair 48K PAL", 2, 1, 0, 1, 1, "48.ROM",       "SPEC48.ROM"},
    {"Sinclair 16K PAL", 1, 0, 0, 0, 1, "48.ROM",       "SPEC16.ROM"},
    {"Sinclair 128K",    3, 2, 1, 2, 2, "128.ROM",      "SPEC128.ROM"},
    {"Spectrum +2 grey", 4, 2, 1, 2, 2, "PLUS2.ROM",    "128.ROM"},
    {"Spectrum +2A",     5, 2, 2, 3, 4, "PLUS2A.ROM",   "PLUS3.ROM"},
    {"Pentagon 128",     8, 2, 5, 4, 2, "PENTAGON.ROM", "128.ROM"},
};

typedef struct {
    uint32_t magic;
    uint8_t version;
    MenuState state;
    uint16_t crc;
} SavedMenuState;

typedef struct {
    uint32_t magic;
    uint8_t version;
    uint8_t machine;
    uint8_t ram_size_id;
    uint8_t paging_id;
    uint8_t psg_enable;
    uint8_t port_7ffd;
    uint8_t port_1ffd;
    uint8_t border;
    uint8_t im;
    uint8_t iff1;
    uint8_t ay_sel;
    uint8_t has_ay;
    uint8_t a, f, b, c, d, e, h, l;
    uint8_t a2, f2, b2, c2, d2, e2, h2, l2;
    uint16_t ix, iy, sp, pc;
    uint8_t i, r;
    uint8_t ay_regs[16];
    uint16_t ram_crc;
    uint16_t hdr_crc;
} SlotHeader;

static MenuState cur_state;
static uint8_t cur_state_valid;
static uint8_t is_frozen;
static SlotHeader frozen_hdr;
static uint8_t xfer_buf[256];
static uint8_t wr_buf[512];
static uint8_t crc_lo[256];
static uint8_t crc_hi[256];
static uint16_t wr_pos;
static uint8_t wr_err;
static uint8_t sd_mounted;

static void init_crc_table(void) {
    for (uint16_t i = 0; i < 256u; ++i) {
        uint16_t c = (uint16_t)(i << 8);
        for (uint8_t b = 8; b; --b) {
            c = (c & 0x8000u) ? (uint16_t)((c << 1) ^ 0x1021u) : (uint16_t)(c << 1);
        }
        crc_lo[i] = (uint8_t)c;
        crc_hi[i] = (uint8_t)(c >> 8);
    }
}

/* Compact Z80 NMI register-saver stub (copied to SDRAM 0x04A166..0x04A1AD). */
static const uint8_t nmi_stub_code[] = {
    0xed, 0x73, 0xdc, 0x00,       /* LD (00DCh), SP */
    0x31, 0xd4, 0x00,             /* LD SP, 00D4h */
    0xf5, 0xc5, 0xd5, 0xe5,       /* PUSH AF, BC, DE, HL */
    0xdd, 0xe5, 0xfd, 0xe5,       /* PUSH IX, IY */
    0xd9, 0xc5, 0xd5, 0xe5,       /* EXX; PUSH BC, DE, HL */
    0x08, 0xf5,                   /* EX AF,AF'; PUSH AF */
    0xed, 0x5f, 0x32, 0xd6, 0x00, /* LD A, R; LD (00D6h), A */
    0xed, 0x57, 0x31, 0xd6, 0x00, /* LD A, I; LD SP, 00D6h */
    0xf5,                         /* PUSH AF (00D4=IFF2_flags, 00D5=I) */
    0xed, 0x7b, 0xdc, 0x00,       /* LD SP, (00DCh) */
    0xe1, 0x22, 0xda, 0x00,       /* POP HL; LD (00DAh), HL (guest PC) */
    0xed, 0x73, 0xd8, 0x00,       /* LD (00D8h), SP (guest SP) */
    0x21, 0xe0, 0x00,             /* LD HL, 00E0h */
    0x1e, 0x00,                   /* LD E, 0 */
    0x01, 0xfd, 0xff,             /* LD BC, FFFDh */
    0xed, 0x59, 0xed, 0x78,       /* OUT (C), E; IN A, (C) */
    0x77, 0x23, 0x1c, 0x7b,       /* LD (HL), A; INC HL; INC E; LD A, E */
    0xfe, 0x10, 0x20, 0xf4,       /* CP 16; JR NZ, -12 */
    0x3e, 0x01, 0x32, 0xf0, 0x00, /* LD A, 1; LD (00F0h), A */
    0xc3, 0xfe, 0x00              /* JP 00FEh */
};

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

static void sdram_write(uint32_t addr, const uint8_t *buf, uint16_t len) {
    sdram_seek(addr);
    while (len >= 256) {
        sdram_out256(buf);
        buf += 256;
        len -= 256;
    }
    while (len--) dma_data = *buf++;
}

static void sdram_read(uint32_t addr, uint8_t *buf, uint16_t len) {
    sdram_seek(addr);
    while (len >= 256) {
        sdram_in256(buf);
        buf += 256;
        len -= 256;
    }
    while (len--) *buf++ = dma_data;
}

static void sdram_copy(uint32_t src, uint32_t dst, uint32_t len) {
    while (len >= 256) {
        sdram_seek(src);
        sdram_in256(xfer_buf);
        sdram_seek(dst);
        sdram_out256(xfer_buf);
        src += 256;
        dst += 256;
        len -= 256;
    }
    if (len) {
        sdram_read(src, xfer_buf, (uint16_t)len);
        sdram_write(dst, xfer_buf, (uint16_t)len);
    }
}

static uint16_t crc16_update(uint16_t crc, const uint8_t *data, uint16_t len) {
    while (len--) {
        uint8_t idx = (uint8_t)((crc >> 8) ^ *data++);
        crc = (uint16_t)(((uint16_t)(crc_hi[idx] ^ (uint8_t)crc) << 8) | crc_lo[idx]);
    }
    return crc;
}

static uint16_t crc16_sdram(uint32_t addr, uint32_t len) {
    uint16_t crc = 0xffffu;
    while (len >= 256) {
        sdram_seek(addr);
        sdram_in256(xfer_buf);
        crc = crc16_update(crc, xfer_buf, 256);
        addr += 256;
        len -= 256;
    }
    return crc;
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

static void stage_nmi_stub(void) {
    memset(xfer_buf, 0, 256);
    memcpy(xfer_buf + 0x66, nmi_stub_code, sizeof nmi_stub_code);
    xfer_buf[0xfe] = 0x18; /* JR $ */
    xfer_buf[0xff] = 0xfe;
    sdram_write(SDRAM_NMI_STUB, xfer_buf, 256);
}

static void emit_restore_stub(const SlotHeader *r) {
    uint8_t stub[256];
    uint8_t p = 0;
    uint8_t r_adj;

    memset(stub, 0, sizeof stub);
    memcpy(stub + 0xc0, r->ay_regs, 16);
    stub[0xe0] = r->f2;
    stub[0xe1] = r->a2;
    stub[0xe2] = r->f;
    stub[0xe3] = r->a;

    stub[p++] = 0xf3; /* DI */
    stub[p++] = 0x3e; stub[p++] = r->border & 7u;
    stub[p++] = 0xd3; stub[p++] = 0xfe;

    if (r->has_ay) {
        stub[p++] = 0x21; stub[p++] = 0xc0; stub[p++] = 0x00;
        stub[p++] = 0x1e; stub[p++] = 0x00;
        {
            uint8_t loop = p;
            stub[p++] = 0x01; stub[p++] = 0xfd; stub[p++] = 0xff;
            stub[p++] = 0xed; stub[p++] = 0x59;
            stub[p++] = 0x7e;
            stub[p++] = 0x06; stub[p++] = 0xbf;
            stub[p++] = 0xed; stub[p++] = 0x79;
            stub[p++] = 0x23;
            stub[p++] = 0x1c;
            stub[p++] = 0x7b;
            stub[p++] = 0xfe; stub[p++] = 0x10;
            uint8_t next_pc = (uint8_t)(p + 2);
            stub[p++] = 0x20;
            stub[p++] = (uint8_t)(loop - next_pc);
        }
        stub[p++] = 0x01; stub[p++] = 0xfd; stub[p++] = 0xff;
        stub[p++] = 0x3e; stub[p++] = r->ay_sel & 0x0fu;
        stub[p++] = 0xed; stub[p++] = 0x79;
    }

    if (r->paging_id == 3) {
        stub[p++] = 0x01; stub[p++] = 0xfd; stub[p++] = 0x1f;
        stub[p++] = 0x3e; stub[p++] = r->port_1ffd & 0x0fu;
        stub[p++] = 0xed; stub[p++] = 0x79;
    }
    if (r->ram_size_id == 2) {
        stub[p++] = 0x01; stub[p++] = 0xfd; stub[p++] = 0x7f;
        stub[p++] = 0x3e; stub[p++] = r->port_7ffd & 0x3fu;
        stub[p++] = 0xed; stub[p++] = 0x79;
    }

    stub[p++] = 0xed;
    stub[p++] = (r->im == 2) ? 0x5e : (r->im == 1) ? 0x56 : 0x46;
    stub[p++] = 0x3e; stub[p++] = r->i;
    stub[p++] = 0xed; stub[p++] = 0x47;

    stub[p++] = 0x01; stub[p++] = r->c2; stub[p++] = r->b2;
    stub[p++] = 0x11; stub[p++] = r->e2; stub[p++] = r->d2;
    stub[p++] = 0x21; stub[p++] = r->l2; stub[p++] = r->h2;
    stub[p++] = 0xd9;
    stub[p++] = 0x31; stub[p++] = 0xe0; stub[p++] = 0x00;
    stub[p++] = 0xf1;
    stub[p++] = 0x08;

    stub[p++] = 0xdd; stub[p++] = 0x21; stub[p++] = (uint8_t)r->ix; stub[p++] = (uint8_t)(r->ix >> 8);
    stub[p++] = 0xfd; stub[p++] = 0x21; stub[p++] = (uint8_t)r->iy; stub[p++] = (uint8_t)(r->iy >> 8);
    stub[p++] = 0x01; stub[p++] = r->c; stub[p++] = r->b;
    stub[p++] = 0x11; stub[p++] = r->e; stub[p++] = r->d;
    stub[p++] = 0x21; stub[p++] = r->l; stub[p++] = r->h;

    r_adj = (uint8_t)((r->r & 0x80u) | ((r->r - 5u) & 0x7fu));
    stub[p++] = 0x3e; stub[p++] = r_adj;
    stub[p++] = 0xed; stub[p++] = 0x4f;

    stub[p++] = 0xf1;
    stub[p++] = 0x31; stub[p++] = (uint8_t)r->sp; stub[p++] = (uint8_t)(r->sp >> 8);
    stub[p++] = 0xc3; stub[p++] = 0xfa; stub[p++] = 0x00;

    stub[0xfa] = r->iff1 ? 0xfb : 0x00;
    stub[0xfb] = 0xc3;
    stub[0xfc] = (uint8_t)r->pc;
    stub[0xfd] = (uint8_t)(r->pc >> 8);

    sdram_write(SDRAM_SNAP_STUB, stub, 256);
}

static void load_saved_menu_state(void) {
    SavedMenuState saved;
    sdram_read(SDRAM_STATE_BASE, (uint8_t *)&saved, sizeof saved);
    if (saved.magic == STATE_MAGIC && saved.version == STATE_VER &&
        crc16_update(0xffffu, (const uint8_t *)&saved, sizeof(SavedMenuState) - 2) == saved.crc) {
        cur_state = saved.state;
        if (cur_state.machine >= PROFILE_COUNT) cur_state.machine = 0;
        cur_state_valid = 1;
    } else {
        memset(&cur_state, 0, sizeof cur_state);
        cur_state.machine = PROFILE_48K;
        cur_state.vol_preset = 2;
        cur_state_valid = 0;
    }
}

static void save_menu_state(void) {
    SavedMenuState saved;
    saved.magic = STATE_MAGIC;
    saved.version = STATE_VER;
    saved.state = cur_state;
    saved.crc = crc16_update(0xffffu, (const uint8_t *)&saved, sizeof(SavedMenuState) - 2);
    sdram_write(SDRAM_STATE_BASE, (const uint8_t *)&saved, sizeof saved);
}

static void read_frozen_hardware_state(void) {
    uint8_t raw[64];
    uint8_t f4 = snap_7ffd_port;
    uint8_t f5 = snap_1ffd_port;
    uint8_t f6 = snap_stat_port;
    uint8_t f7 = snap_ay_port;

    is_frozen = (f6 & 0x20u) ? 1 : 0;
    memset(&frozen_hdr, 0, sizeof frozen_hdr);
    if (!is_frozen) return;

    sdram_read(SDRAM_NMI_STUB + 0xc0u, raw, 64);
    frozen_hdr.magic = SLOT_MAGIC;
    frozen_hdr.version = SLOT_VER;
    frozen_hdr.machine = cur_state.machine;
    frozen_hdr.ram_size_id = mgr_profiles[cur_state.machine].ram_size_id;
    frozen_hdr.paging_id = mgr_profiles[cur_state.machine].paging_id;
    frozen_hdr.psg_enable = (f7 & 0x10u) ? 1 : 0;
    frozen_hdr.has_ay = frozen_hdr.psg_enable;
    frozen_hdr.port_7ffd = f4 & 0x3fu;
    frozen_hdr.port_1ffd = f5 & 0x0fu;
    frozen_hdr.border = f6 & 7u;
    frozen_hdr.im = (f6 >> 6) & 3u;
    frozen_hdr.ay_sel = f7 & 0x0fu;

    frozen_hdr.f2 = raw[0];  frozen_hdr.a2 = raw[1];
    frozen_hdr.l2 = raw[2];  frozen_hdr.h2 = raw[3];
    frozen_hdr.e2 = raw[4];  frozen_hdr.d2 = raw[5];
    frozen_hdr.c2 = raw[6];  frozen_hdr.b2 = raw[7];
    frozen_hdr.iy = (uint16_t)raw[8]  | ((uint16_t)raw[9]  << 8);
    frozen_hdr.ix = (uint16_t)raw[10] | ((uint16_t)raw[11] << 8);
    frozen_hdr.l  = raw[12]; frozen_hdr.h  = raw[13];
    frozen_hdr.e  = raw[14]; frozen_hdr.d  = raw[15];
    frozen_hdr.c  = raw[16]; frozen_hdr.b  = raw[17];
    frozen_hdr.f  = raw[18]; frozen_hdr.a  = raw[19];
    frozen_hdr.iff1 = (raw[20] & 4u) ? 1 : 0;
    frozen_hdr.i  = raw[21];
    frozen_hdr.r  = (uint8_t)((raw[22] & 0x80u) | ((raw[22] - 20u) & 0x7fu));
    frozen_hdr.sp = (uint16_t)raw[24] | ((uint16_t)raw[25] << 8);
    frozen_hdr.pc = (uint16_t)raw[26] | ((uint16_t)raw[27] << 8);
    memcpy(frozen_hdr.ay_regs, raw + 0x20, 16);
}

static uint8_t ensure_sd_mounted(void) {
    if (!sd_mounted) sd_mounted = mount();
    return sd_mounted;
}

static uint8_t find_file_in(uint32_t dir_cluster, const char *name, File *out) {
    File entry;
    uint8_t res;
    if (!dir_open(dir_cluster)) return 0;
    while ((res = dir_next(&entry)) == 1) {
        if (!entry.dir && strcmp(entry.name, name) == 0) {
            *out = entry;
            return 1;
        }
    }
    return 0;
}

static uint8_t find_subdir(const char *name, uint32_t *out_cluster) {
    File entry;
    uint8_t res;
    if (!dir_open(0)) return 0;
    while ((res = dir_next(&entry)) == 1) {
        if (entry.dir && strcmp(entry.name, name) == 0) {
            *out_cluster = entry.cluster;
            return 1;
        }
    }
    return 0;
}

static uint8_t stage_rom_for_machine(uint8_t machine) {
    const MgrProfile *p = &mgr_profiles[machine];
    uint32_t roms_dir = 0;
    uint8_t has_roms = 0;
    File rom;
    uint32_t expected = (uint32_t)p->rom_slots << 14;
    uint32_t remaining;

    if (!ensure_sd_mounted()) return 0;
    has_roms = find_subdir("ROMS", &roms_dir);
    if (!((has_roms && find_file_in(roms_dir, p->def_rom, &rom)) ||
          find_file_in(0, p->def_rom, &rom) ||
          (has_roms && find_file_in(roms_dir, p->alt_rom, &rom)) ||
          find_file_in(0, p->alt_rom, &rom))) {
        return 0;
    }
    if (rom.size != expected || !file_open(&rom)) return 0;

    sdram_seek(SDRAM_STAGE_ROM);
    remaining = rom.size;
    while (remaining) {
        uint16_t chunk = remaining > 512 ? 512 : (uint16_t)remaining;
        if (file_next() != 1) return 0;
        sdram_out256(sector);
        if (chunk > 256) sdram_out256(sector + 256);
        remaining -= chunk;
    }

    memset(cur_state.roms, 0, sizeof cur_state.roms);
    cur_state.roms[0].file = rom;
    cur_state.roms[0].state = 1;
    cur_state.roms[0].span = p->rom_slots;
    for (uint8_t i = 1; i < p->rom_slots; ++i) {
        cur_state.roms[i].state = 2;
    }
    return 1;
}

static uint8_t rom_mask_for_state(void) {
    const MgrProfile *p = &mgr_profiles[cur_state.machine];
    uint8_t mask = 0;
    uint8_t max_slots = cur_state.machine == PROFILE_PENTAGON ? 3 : p->rom_slots;
    for (uint8_t i = 0; i < max_slots; ++i) {
        if (cur_state.roms[i].state) mask |= (uint8_t)(1u << i);
    }
    if (!mask) {
        for (uint8_t i = 0; i < p->rom_slots; ++i) mask |= (uint8_t)(1u << i);
    }
    return mask;
}

/* Commit configuration + restore stub + Bank 5 backup and launch guest! */
static uint8_t commit_and_launch(const SlotHeader *hdr, uint8_t need_rom_stage) {
    const MgrProfile *p;
    uint8_t mask;

    if ((boot_cfg_status & 0x38u) != 0x38u) {
        notice("Memory or clock not ready");
        return 0;
    }

    if (hdr->machine >= PROFILE_COUNT) {
        notice("Invalid machine profile");
        return 0;
    }
    if (need_rom_stage || !cur_state_valid || cur_state.machine != hdr->machine) {
        cur_state.machine = hdr->machine;
        cur_state.psg_enable = hdr->psg_enable;
        if (!stage_rom_for_machine(hdr->machine)) {
            notice("Required ROM not found on SD");
            return 0;
        }
        cur_state_valid = 1;
    }

    p = &mgr_profiles[cur_state.machine];
    cur_state.psg_enable = hdr->psg_enable;
    save_menu_state();

    emit_restore_stub(hdr);
    stage_nmi_stub();

    mask = rom_mask_for_state();
    boot_cfg_status = (uint8_t)((p->ram_size_id << 6) | (p->timing_id << 3) | p->paging_id);
    boot_profile_err = (uint8_t)((p->profile_id << 4) | mask);
    boot_options_diag = (uint8_t)((cur_state.psg_enable << 7) |
                                  (cur_state.input_map << 3) |
                                  (cur_state.joy1_b << 1));
    joy2_b_port = (uint8_t)(((cur_state.vol_preset & 3u) << 6) |
                            (cur_state.divmmc_en ? 0x20u : 0) |
                            0x10u | /* snap_boot = 1 */
                            (cur_state.turbo_mode ? 0x04u : 0) |
                            (cur_state.joy2_b & 3u));
    for (uint8_t i = 0; i < 6u; ++i) {
        joy_idx_port = i;
        joy_key_port = cur_state.joy1_custom[i] & 0x3fu;
    }
    rom_set0 = (uint8_t)(cur_state.machine + 1);
    rom_set1 = 0;
    tap_len0 = 0; tap_len1 = 0; tap_len2 = 0;
    boot_diag_out = 0;

    /* Restore guest Bank 5 screen (0x058000..0x059FFF -> 0x014000..0x015FFF) right
     * before commit so menu drawing does not overwrite guest video RAM. */
    sdram_copy(SDRAM_SCR_BACKUP, 0x014000UL, 8192UL);
    sdram_seek(0x017fffUL);
    (void)dma_data;

    boot_commit = 0x07;
    while (!(boot_cfg_status & 0x40u)) {}
    notice("Commit rejected by core");
    return 0;
}

/* -------------------------------------------------------------------------
 * 8 SDRAM Quick-Save Slots (0x100000..0x27FFFF, 192 KiB stride)
 * ------------------------------------------------------------------------- */
static uint32_t sdram_slot_addr(uint8_t idx) {
    return SDRAM_SLOT_BASE + (uint32_t)idx * SDRAM_SLOT_STRIDE;
}

static uint8_t read_slot_header(uint8_t idx, SlotHeader *out) {
    sdram_read(sdram_slot_addr(idx), (uint8_t *)out, sizeof(SlotHeader));
    if (out->magic != SLOT_MAGIC || out->version != SLOT_VER) return 0;
    if (out->machine >= PROFILE_COUNT) return 0;
    if (crc16_update(0xffffu, (const uint8_t *)out, sizeof(SlotHeader) - 2) != out->hdr_crc)
        return 0;
    return 1;
}

static void save_to_sdram_slot(uint8_t idx) {
    SlotHeader hdr;
    uint32_t base = sdram_slot_addr(idx);
    uint32_t ram_dst = base + 256UL;

    if (!is_frozen) {
        notice("Press F8 in game to freeze first");
        return;
    }

    line(20, MINT, "Saving to SDRAM slot...");
    hdr = frozen_hdr;
    /* Copy all 128 KiB guest RAM (using backed-up Bank 5 first 8 KiB). */
    sdram_copy(0x000000UL, ram_dst, 0x014000UL);
    sdram_copy(SDRAM_SCR_BACKUP, ram_dst + 0x014000UL, 8192UL);
    sdram_copy(0x016000UL, ram_dst + 0x016000UL, 0x00a000UL);

    hdr.ram_crc = crc16_sdram(ram_dst, 131072UL);
    hdr.hdr_crc = crc16_update(0xffffu, (const uint8_t *)&hdr, sizeof(SlotHeader) - 2);
    sdram_write(base, (const uint8_t *)&hdr, sizeof(SlotHeader));
    notice("Saved to SDRAM slot");
}

static void load_from_sdram_slot(uint8_t idx) {
    SlotHeader hdr;
    uint32_t base = sdram_slot_addr(idx);
    uint32_t ram_src = base + 256UL;

    if (!read_slot_header(idx, &hdr)) {
        notice("SDRAM slot is empty");
        return;
    }
    line(20, MINT, "Restoring SDRAM slot...");
    sdram_copy(ram_src, 0x000000UL, 0x014000UL);
    sdram_copy(ram_src + 0x014000UL, SDRAM_SCR_BACKUP, 8192UL);
    sdram_copy(ram_src + 0x016000UL, 0x016000UL, 0x00a000UL);
    commit_and_launch(&hdr, 0);
}

static void sdram_slots_menu(void) {
    byte sel = 0;
    for (;;) {
        SlotHeader hdr;
        title("SDRAM Quick-Save Slots");
        for (uint8_t i = 0; i < SDRAM_SLOT_COUNT; ++i) {
            char label[9] = "Slot 1:";
            byte y = (byte)(4 + i);
            label[5] = (char)('1' + i);
            text(2, y, WHITE, label);
            if (read_slot_header(i, &hdr)) {
                text(10, y, MINT, hdr.ram_size_id == 2 ? "128K" : "48K ");
                text(15, y, GOLD, "PC:");
                hex4(18, y, GOLD, hdr.pc);
                text(23, y, ICE, "7F:");
                hex2(26, y, ICE, hdr.port_7ffd);
            } else {
                text(10, y, DIM, "Empty");
            }
        }
        text(2, 15, DIM, "Instant RAM slots (cleared on");
        text(2, 16, DIM, "power-off). 192K + CRC-16.");
        footer("Enter action   Esc back");

        sel = choose(4, SDRAM_SLOT_COUNT, sel);
        if (sel == 255) return;

        {
            byte act = 0;
            uint8_t occupied = read_slot_header(sel, &hdr);
            char heading[20] = "SDRAM Slot 1";
            heading[11] = (char)('1' + sel);
            title(heading);
            text(2, 5, is_frozen ? WHITE : DIM, "Save frozen state here");
            text(2, 6, occupied ? WHITE : DIM, "Load and resume slot");
            text(2, 7, WHITE, "Back");
            footer("Enter select   Esc back");
            act = choose(5, 3, is_frozen ? 0 : (occupied ? 1 : 2));
            if (act == 0) save_to_sdram_slot(sel);
            else if (act == 1) load_from_sdram_slot(sel);
        }
    }
}

/* -------------------------------------------------------------------------
 * SD Pre-Allocated .SNA Slots (SAVE01.SNA..SAVE04.SNA via CMD24)
 * ------------------------------------------------------------------------- */
static const char *const sd_slot_names[SD_SLOT_COUNT] = {
    "SAVE01.SNA", "SAVE02.SNA", "SAVE03.SNA", "SAVE04.SNA"
};

static uint8_t find_sd_slot(uint8_t idx, File *out) {
    uint32_t saves_dir = 0;
    if (!ensure_sd_mounted()) return 0;
    if (find_subdir("SAVES", &saves_dir) &&
        find_file_in(saves_dir, sd_slot_names[idx], out)) {
        return 1;
    }
    return find_file_in(0, sd_slot_names[idx], out);
}

static void wr_begin(void) {
    wr_pos = 0;
    wr_err = 0;
}

static void wr_byte(uint8_t b) {
    if (wr_err) return;
    wr_buf[wr_pos++] = b;
    if (wr_pos == 512) {
        if (file_write_next(wr_buf) != 1) wr_err = 1;
        wr_pos = 0;
    }
}

static void wr_bytes(const uint8_t *p, uint16_t n) {
    while (n-- && !wr_err) wr_byte(*p++);
}

static void wr_flush(void) {
    if (!wr_err && wr_pos) {
        memset(wr_buf + wr_pos, 0, (uint16_t)(512 - wr_pos));
        if (file_write_next(wr_buf) != 1) wr_err = 1;
        wr_pos = 0;
    }
}

static void wr_sdram_chunk(uint32_t addr, uint16_t len) {
    while (len >= 256 && !wr_err) {
        sdram_seek(addr);
        sdram_in256(xfer_buf);
        wr_bytes(xfer_buf, 256);
        addr += 256;
        len -= 256;
    }
}

/* Stream a 16 KiB bank to the .SNA writer, using SDRAM_SCR_BACKUP for Bank 5's
 * first 8 KiB and optionally patching 2 bytes at Z80 address patch_sp (48K SNA). */
static void wr_bank_to_sna(uint8_t bank, uint8_t do_patch, uint16_t patch_sp,
                           uint16_t patch_pc, uint16_t z80_base) {
    for (uint8_t page = 0; page < 64 && !wr_err; ++page) {
        uint32_t src;
        uint16_t zaddr = (uint16_t)(z80_base + ((uint16_t)page << 8));
        if (bank == 5 && page < 32) {
            src = SDRAM_SCR_BACKUP + ((uint32_t)page << 8);
        } else {
            src = ((uint32_t)(bank & 7u) << 14) + ((uint32_t)page << 8);
        }
        sdram_seek(src);
        sdram_in256(xfer_buf);
        if (do_patch) {
            if ((uint16_t)(patch_sp - zaddr) < 256u)
                xfer_buf[patch_sp - zaddr] = (uint8_t)patch_pc;
            if ((uint16_t)((uint16_t)(patch_sp + 1u) - zaddr) < 256u)
                xfer_buf[(uint16_t)(patch_sp + 1u) - zaddr] = (uint8_t)(patch_pc >> 8);
        }
        wr_bytes(xfer_buf, 256);
    }
}

static void save_to_sd_sna(uint8_t idx) {
    File f;
    uint8_t hdr[27];
    uint8_t is_128;
    uint16_t sp_out;

    if (!is_frozen) {
        notice("Press F8 in game to freeze first");
        return;
    }
    if (!find_sd_slot(idx, &f)) {
        notice("Pre-allocate file on SD first");
        return;
    }
    if (f.size == 49179UL) {
        is_128 = 0;
    } else if (f.size == 131103UL) {
        is_128 = 1;
    } else {
        notice("File must be 49179 or 131103B");
        return;
    }
    if (!file_open(&f)) {
        notice("Could not open SD .SNA file");
        return;
    }

    line(20, MINT, "Writing .SNA to SD (CMD24)...");
    sp_out = is_128 ? frozen_hdr.sp : (uint16_t)(frozen_hdr.sp - 2u);
    hdr[0]  = frozen_hdr.i;
    hdr[1]  = frozen_hdr.l2; hdr[2]  = frozen_hdr.h2;
    hdr[3]  = frozen_hdr.e2; hdr[4]  = frozen_hdr.d2;
    hdr[5]  = frozen_hdr.c2; hdr[6]  = frozen_hdr.b2;
    hdr[7]  = frozen_hdr.f2; hdr[8]  = frozen_hdr.a2;
    hdr[9]  = frozen_hdr.l;  hdr[10] = frozen_hdr.h;
    hdr[11] = frozen_hdr.e;  hdr[12] = frozen_hdr.d;
    hdr[13] = frozen_hdr.c;  hdr[14] = frozen_hdr.b;
    hdr[15] = (uint8_t)frozen_hdr.iy; hdr[16] = (uint8_t)(frozen_hdr.iy >> 8);
    hdr[17] = (uint8_t)frozen_hdr.ix; hdr[18] = (uint8_t)(frozen_hdr.ix >> 8);
    hdr[19] = frozen_hdr.iff1 ? 0x04u : 0x00u;
    hdr[20] = frozen_hdr.r;
    hdr[21] = frozen_hdr.f;  hdr[22] = frozen_hdr.a;
    hdr[23] = (uint8_t)sp_out; hdr[24] = (uint8_t)(sp_out >> 8);
    hdr[25] = frozen_hdr.im & 3u;
    hdr[26] = frozen_hdr.border & 7u;

    wr_begin();
    wr_bytes(hdr, 27);
    if (!is_128) {
        wr_bank_to_sna(5, 1, sp_out, frozen_hdr.pc, 0x4000u);
        wr_bank_to_sna(2, 1, sp_out, frozen_hdr.pc, 0x8000u);
        wr_bank_to_sna(0, 1, sp_out, frozen_hdr.pc, 0xc000u);
    } else {
        uint8_t p7ffd = (frozen_hdr.ram_size_id == 2) ? frozen_hdr.port_7ffd : 0x30u;
        uint8_t mapped = p7ffd & 7u;
        uint8_t foot[4];
        wr_bank_to_sna(5, 0, 0, 0, 0);
        wr_bank_to_sna(2, 0, 0, 0, 0);
        wr_bank_to_sna(mapped, 0, 0, 0, 0);
        foot[0] = (uint8_t)frozen_hdr.pc;
        foot[1] = (uint8_t)(frozen_hdr.pc >> 8);
        foot[2] = p7ffd;
        foot[3] = 0;
        wr_bytes(foot, 4);
        for (uint8_t b = 0; b < 8; ++b) {
            if (b == 2 || b == 5 || b == mapped) continue;
            wr_bank_to_sna(b, 0, 0, 0, 0);
        }
    }
    wr_flush();
    notice(wr_err ? "SD write error (CMD24)" : "Saved .SNA to SD card");
}

static uint32_t rd_rem;
static uint16_t rd_pos;
static uint8_t rd_err;

static void rd_begin(uint32_t size) {
    rd_rem = size;
    rd_pos = 512;
    rd_err = 0;
}

static uint8_t rd_byte(void) {
    if (!rd_rem || rd_err) {
        rd_err = 1;
        return 0;
    }
    if (rd_pos >= 512) {
        if (file_next() != 1) {
            rd_err = 1;
            return 0;
        }
        rd_pos = 0;
    }
    --rd_rem;
    return sector[rd_pos++];
}

static void rd_to_sdram(uint32_t dst, uint16_t len) {
    sdram_seek(dst);
    while (len-- && !rd_err) {
        uint8_t b = rd_byte();
        if (!rd_err) dma_data = b;
    }
}

static uint8_t read_48k_byte(uint16_t addr) {
    uint32_t phys;
    if (addr < 0x4000u) return 0;
    if (addr < 0x6000u) phys = SDRAM_SCR_BACKUP + (addr - 0x4000u);
    else if (addr < 0x8000u) phys = 0x016000UL + (addr - 0x6000u);
    else if (addr < 0xc000u) phys = 0x008000UL + (addr - 0x8000u);
    else phys = 0x000000UL + (addr - 0xc000u);
    sdram_seek(phys);
    return dma_data;
}

static void load_from_sd_sna(uint8_t idx) {
    File f;
    SlotHeader hdr;
    uint8_t h[27];
    uint8_t is_128;

    if (!find_sd_slot(idx, &f)) {
        notice("SD .SNA file not found");
        return;
    }
    if (f.size == 49179UL) {
        is_128 = 0;
    } else if (f.size == 131103UL) {
        is_128 = 1;
    } else {
        notice("Unsupported .SNA size");
        return;
    }
    if (!file_open(&f)) {
        notice("SD .SNA open failed");
        return;
    }

    line(20, MINT, "Loading .SNA from SD...");
    memset(&hdr, 0, sizeof hdr);
    rd_begin(f.size);
    for (uint8_t i = 0; i < 27; ++i) h[i] = rd_byte();
    if (rd_err) { notice("SD .SNA read error"); return; }

    hdr.magic = SLOT_MAGIC;
    hdr.version = SLOT_VER;
    hdr.i = h[0];
    hdr.l2 = h[1]; hdr.h2 = h[2];
    hdr.e2 = h[3]; hdr.d2 = h[4];
    hdr.c2 = h[5]; hdr.b2 = h[6];
    hdr.f2 = h[7]; hdr.a2 = h[8];
    hdr.l  = h[9]; hdr.h  = h[10];
    hdr.e  = h[11]; hdr.d = h[12];
    hdr.c  = h[13]; hdr.b = h[14];
    hdr.iy = (uint16_t)h[15] | ((uint16_t)h[16] << 8);
    hdr.ix = (uint16_t)h[17] | ((uint16_t)h[18] << 8);
    hdr.iff1 = (h[19] & 4u) ? 1 : 0;
    hdr.r  = h[20];
    hdr.f  = h[21]; hdr.a = h[22];
    hdr.sp = (uint16_t)h[23] | ((uint16_t)h[24] << 8);
    hdr.im = h[25] & 3u;
    hdr.border = h[26] & 7u;

    /* Bank 5: first 8 KiB -> SDRAM_SCR_BACKUP, second 8 KiB -> 0x016000. */
    rd_to_sdram(SDRAM_SCR_BACKUP, 8192u);
    rd_to_sdram(0x016000UL, 8192u);
    /* Bank 2 -> 0x008000. */
    rd_to_sdram(0x008000UL, 16384u);

    if (!is_128) {
        rd_to_sdram(0x000000UL, 16384u);
        if (rd_err) { notice("SD .SNA read error"); return; }
        hdr.pc = (uint16_t)read_48k_byte(hdr.sp) |
                 ((uint16_t)read_48k_byte((uint16_t)(hdr.sp + 1u)) << 8);
        hdr.sp = (uint16_t)(hdr.sp + 2u);
        if (cur_state_valid && mgr_profiles[cur_state.machine].ram_size_id == 1) {
            hdr.machine = cur_state.machine;
        } else {
            hdr.machine = PROFILE_48K;
        }
        hdr.ram_size_id = 1;
        hdr.paging_id = 1;
        hdr.psg_enable = 0;
    } else {
        uint8_t foot[4];
        uint8_t mapped;
        rd_to_sdram(SDRAM_TMP_BANK, 16384u);
        for (uint8_t i = 0; i < 4; ++i) foot[i] = rd_byte();
        if (rd_err) { notice("SD .SNA read error"); return; }
        hdr.pc = (uint16_t)foot[0] | ((uint16_t)foot[1] << 8);
        hdr.port_7ffd = foot[2] & 0x3fu;
        mapped = hdr.port_7ffd & 7u;
        if (mapped == 5) {
            sdram_copy(SDRAM_TMP_BANK, SDRAM_SCR_BACKUP, 8192UL);
            sdram_copy(SDRAM_TMP_BANK + 8192UL, 0x016000UL, 8192UL);
        } else {
            sdram_copy(SDRAM_TMP_BANK, (uint32_t)mapped << 14, 16384UL);
        }
        for (uint8_t b = 0; b < 8; ++b) {
            if (b == 2 || b == 5 || b == mapped) continue;
            rd_to_sdram((uint32_t)b << 14, 16384u);
            if (rd_err) { notice("SD .SNA read error"); return; }
        }
        if (cur_state_valid && mgr_profiles[cur_state.machine].ram_size_id == 2) {
            hdr.machine = cur_state.machine;
        } else {
            hdr.machine = PROFILE_128K;
        }
        hdr.ram_size_id = mgr_profiles[hdr.machine].ram_size_id;
        hdr.paging_id = mgr_profiles[hdr.machine].paging_id;
        hdr.psg_enable = 1;
    }

    commit_and_launch(&hdr, !cur_state_valid || cur_state.machine != hdr.machine);
}

static void sd_slots_menu(void) {
    byte sel = 0;
    for (;;) {
        File f;
        title("SD .SNA Slots (CMD24)");
        for (uint8_t i = 0; i < SD_SLOT_COUNT; ++i) {
            byte y = (byte)(5 + i);
            text(2, y, WHITE, sd_slot_names[i]);
            if (find_sd_slot(i, &f)) {
                if (f.size == 49179UL) text(15, y, MINT, "48K  (49179B)");
                else if (f.size == 131103UL) text(15, y, MINT, "128K (131103B)");
                else text(15, y, RED, "Bad size");
            } else {
                text(15, y, DIM, "Not found");
            }
        }
        text(2, 12, DIM, "Place pre-allocated SAVE01-04");
        text(2, 13, DIM, ".SNA in /SAVES or / on SD:");
        text(2, 14, DIM, "49179B (48K) or 131103B (128K)");
        footer("Enter action   Esc back");

        sel = choose(5, SD_SLOT_COUNT, sel);
        if (sel == 255) return;

        {
            byte act;
            uint8_t present = find_sd_slot(sel, &f);
            title(sd_slot_names[sel]);
            text(2, 5, (is_frozen && present) ? WHITE : DIM, "Save frozen state to SD");
            text(2, 6, present ? WHITE : DIM, "Load .SNA and resume");
            text(2, 7, WHITE, "Back");
            footer("Enter select   Esc back");
            act = choose(5, 3, (is_frozen && present) ? 0 : (present ? 1 : 2));
            if (act == 0) save_to_sd_sna(sel);
            else if (act == 1) load_from_sd_sna(sel);
        }
    }
}

void main(void) {
    byte sel = 0;
    clear_f8_latch();
    init_crc_table();
    load_saved_menu_state();
    read_frozen_hardware_state();
    sd_mounted = mount();

    for (;;) {
        title("Save / Load States v0.5");
        if (is_frozen) {
            text(2, 4, MINT, "Frozen:");
            text(10, 4, WHITE, mgr_profiles[frozen_hdr.machine].name);
            text(2, 5, ICE, "PC:");
            hex4(5, 5, GOLD, frozen_hdr.pc);
            text(11, 5, ICE, "SP:");
            hex4(14, 5, GOLD, frozen_hdr.sp);
            text(20, 5, ICE, "IM:");
            hex2(23, 5, GOLD, frozen_hdr.im);
            text(2, 6, ICE, "7FFD:");
            hex2(7, 6, GOLD, frozen_hdr.port_7ffd);
            text(11, 6, ICE, "BRD:");
            hex2(15, 6, GOLD, frozen_hdr.border);
        } else {
            text(2, 4, GOLD, "No frozen state active");
            text(2, 5, DIM, "Press F8 in guest to freeze");
        }

        text(2, 9,  is_frozen ? MINT : DIM, "Resume frozen game");
        text(2, 10, WHITE, "SDRAM quick-save slots (1-8)");
        text(2, 11, WHITE, "SD .SNA slots (SAVE01-04)");
        text(2, 12, WHITE, "Return to menu");

        footer("F8 resume  Enter act  Esc menu");
        sel = choose(9, 4, is_frozen ? sel : (sel == 0 ? 1 : sel));
        if (sel == CHOOSE_F8 && is_frozen) {
            commit_and_launch(&frozen_hdr, 0);
            continue;
        }
        if (sel == CHOOSE_BACK || sel == 3) return;

        if (sel == 0) {
            if (!is_frozen) notice("No frozen game to resume");
            else commit_and_launch(&frozen_hdr, 0);
        } else if (sel == 1) {
            sdram_slots_menu();
        } else if (sel == 2) {
            sd_slots_menu();
        }
    }
}
