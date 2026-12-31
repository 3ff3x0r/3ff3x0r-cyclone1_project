/* SDRAM staging, profile validation, persistent state and commit handshake. */
#include "stage.h"
#include "snap.h"
#include <string.h>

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
__sfr __at (0xf9) ver_maj_port;
__sfr __at (0xfa) ver_patch_port;
__sfr __at (0xfb) joy_idx_port;
__sfr __at (0xfc) joy_key_port;
__sfr __at (0xfd) ver_hash_port;

#define SDRAM_RAM_END       0x020000UL
#define SDRAM_STAGE_ROM     0x030000UL
#define SDRAM_STAGE_ROM_END 0x040000UL
#define SDRAM_SNAP_STUB     0x04a000UL
#define SDRAM_DIVMMC_ROM    0x280000UL
#define SDRAM_DIVMMC_RAM    0x2a0000UL
#define SDRAM_NMI_STUB      0x04a100UL
#define SDRAM_STATE_BASE    0x050000UL
#define SDRAM_SCR_BACKUP    0x058000UL
#define SDRAM_TRD_BASE      0x060000UL
#define SDRAM_TAP_BASE      0x080000UL
#define SDRAM_MEDIA_END     0x100000UL

#define STATE_MAGIC 0x4d485254UL /* "TRHM" */
#define STATE_VER   5

const Profile profiles[PROFILE_COUNT] = {
    {"TK90X 48K 60Hz",   7, 1, 4, 1, 1, 0, "TK90X.ROM",    "TK90X48.ROM"},
    {"TK90X 48K 50Hz",   7, 1, 3, 1, 1, 0, "TK90X.ROM",    "TK90X48.ROM"},
    {"TK90X 16K 60Hz",   7, 0, 4, 0, 1, 0, "TK90X.ROM",    "TK90X16.ROM"},
    {"Sinclair 48K PAL", 2, 1, 0, 1, 1, 0, "48.ROM",       "SPEC48.ROM"},
    {"Sinclair 16K PAL", 1, 0, 0, 0, 1, 0, "48.ROM",       "SPEC16.ROM"},
    {"Sinclair 128K",    3, 2, 1, 2, 2, 1, "128.ROM",      "SPEC128.ROM"},
    {"Spectrum +2 grey", 4, 2, 1, 2, 2, 1, "PLUS2.ROM",    "128.ROM"},
    {"Spectrum +2A",     5, 2, 2, 3, 4, 1, "PLUS2A.ROM",   "PLUS3.ROM"},
    {"Pentagon 128",     8, 2, 5, 4, 2, 1, "PENTAGON.ROM", "128.ROM"},
};

uint8_t last_boot_error;

typedef struct {
    uint32_t magic;
    uint8_t version;
    MenuState state;
    uint16_t crc;
} SavedState;

static void sdram_seek(uint32_t addr) {
    dma_addr0 = (uint8_t)addr;
    dma_addr1 = (uint8_t)(addr >> 8);
    dma_addr2 = (uint8_t)((addr >> 16) & 0x3f);
}

/* Stream 256 bytes from ptr to port D9h using Z80 OTIR. */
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

static void sdram_write_bytes(const uint8_t *buf, uint16_t len) {
    while (len >= 256) {
        sdram_out256(buf);
        buf += 256;
        len -= 256;
    }
    while (len--) {
        dma_data = *buf++;
    }
}

static void sdram_read_bytes(uint8_t *buf, uint16_t len) {
    while (len--) {
        *buf++ = dma_data;
    }
}

static void sdram_zero_region(uint32_t addr, uint32_t len) {
    if (addr > SDRAM_RAM_END || len > SDRAM_RAM_END - addr) return;
    memset(sector, 0, 256);
    sdram_seek(addr);
    while (len) {
        uint16_t chunk = len > 256 ? 256 : (uint16_t)len;
        sdram_write_bytes(sector, chunk);
        len -= chunk;
    }
}

static uint16_t crc16_ccitt(const uint8_t *data, uint16_t len) {
    uint16_t crc = 0xffff;
    while (len--) {
        crc ^= (uint16_t)(*data++) << 8;
        for (uint8_t b = 8; b; --b) {
            crc = (crc & 0x8000) ? (uint16_t)((crc << 1) ^ 0x1021) : (uint16_t)(crc << 1);
        }
    }
    return crc;
}

void joy1_apply_preset(MenuState *st, uint8_t preset) {
    /* Key code = (row << 3) | col, 0x3f = unmapped. Order: Up, Down, Left, Right, A, B */
    static const uint8_t presets[4][6] = {
        {0x10, 0x08, 0x29, 0x28, 0x38, 0x30}, /* QAOP + Space + Enter */
        {0x21, 0x22, 0x24, 0x23, 0x20, 0x38}, /* Sinclair 67890 + Space */
        {0x23, 0x24, 0x1c, 0x22, 0x20, 0x30}, /* Cursor 56780 + Enter */
        {0x11, 0x09, 0x08, 0x0a, 0x38, 0x30}  /* WASD + Space + Enter */
    };
    const uint8_t *p = presets[preset & 3u];
    for (uint8_t i = 0; i < 6u; ++i) st->joy1_custom[i] = p[i];
}

void state_clamp_inputs(MenuState *st) {
    if (st->machine >= PROFILE_COUNT) st->machine = 0;
    if (st->input_map > 3) st->input_map = 0;
    if (st->joy2_b > 2) st->joy2_b = 0;
    if (st->joy1_b > 3) st->joy1_b = 0;
    if (st->joy1_b == 3 && st->input_map != 1) st->joy1_b = 0;
    for (uint8_t i = 0; i < 6u; ++i) {
        if ((st->joy1_custom[i] & 7u) >= 5u) st->joy1_custom[i] = 0x3fu;
        else st->joy1_custom[i] &= 0x3fu;
    }
    st->psg_enable = st->psg_enable ? 1 : 0;
    st->turbo_mode = st->turbo_mode ? 1 : 0;
    st->vol_preset &= 3;
    st->divmmc_en = st->divmmc_en ? 1 : 0;
}

void rom_clear_all(MenuState *st) {
    memset(st->roms, 0, sizeof st->roms);
}

void state_defaults(MenuState *st, uint8_t machine) {
    if (machine >= PROFILE_COUNT) machine = 0;
    memset(st, 0, sizeof *st);
    st->machine = machine;
    st->psg_enable = profiles[machine].default_psg;
    st->turbo_mode = 0;
    st->vol_preset = 2; /* 50% default for unattenuated speakers */
    st->divmmc_en = 0;
    st->input_map = 0;
    st->joy1_b = 0;
    st->joy2_b = 0;
    joy1_apply_preset(st, 0);
    st->media_kind = MEDIA_NONE;
}

void state_save(const MenuState *st) {
    SavedState saved;
    saved.magic = STATE_MAGIC;
    saved.version = STATE_VER;
    saved.state = *st;
    saved.crc = crc16_ccitt((const uint8_t *)&saved, sizeof(SavedState) - 2);
    sdram_seek(SDRAM_STATE_BASE);
    sdram_write_bytes((const uint8_t *)&saved, sizeof saved);
}

uint8_t state_restore(MenuState *st) {
    SavedState saved;
    /* Only restore across F12 recovery return so cold power-on starts fresh. */
    if (!(boot_cfg_status & 0x80)) return 0;
    sdram_seek(SDRAM_STATE_BASE);
    sdram_read_bytes((uint8_t *)&saved, sizeof saved);
    if (saved.magic != STATE_MAGIC || saved.version != STATE_VER) return 0;
    if (crc16_ccitt((const uint8_t *)&saved, sizeof(SavedState) - 2) != saved.crc) return 0;
    *st = saved.state;
    state_clamp_inputs(st);
    return 1;
}

uint8_t sd_remount_fat(void) {
    uint16_t guard = 0xffff;
    while (!(tool_ctrl & 2) && --guard) {}
    tool_ctrl = 2;
    return mount();
}

uint8_t rom_assign(MenuState *st, uint8_t slot, const File *file) {
    uint8_t max_slots = profiles[st->machine].rom_slots;
    if (st->machine == PROFILE_PENTAGON) max_slots = 3;
    if (slot >= max_slots || file->dir) return 0;
    if (file->size == 0 || (file->size & (ROM_SLOT_SIZE - 1))) return 0;
    uint32_t count = file->size >> 14;
    if (count < 1 || count > 4 || slot + count > max_slots) return 0;

    /* Clear any existing multi-slot ROM whose span overlaps [slot, slot+count). */
    for (uint8_t i = 0; i < 4; ++i) {
        if (st->roms[i].state == 1) {
            uint8_t end = i + st->roms[i].span;
            if (i < slot + count && end > slot) {
                for (uint8_t j = i; j < end && j < 4; ++j) {
                    st->roms[j].state = 0;
                    st->roms[j].span = 0;
                }
            }
        }
    }

    st->roms[slot].file = *file;
    st->roms[slot].state = 1;
    st->roms[slot].span = (uint8_t)count;
    for (uint8_t i = 1; i < (uint8_t)count; ++i) {
        st->roms[slot + i].state = 2;
        st->roms[slot + i].span = 0;
    }
    return 1;
}

uint8_t rom_required_ready(const MenuState *st, uint8_t need_trdos) {
    uint8_t req = profiles[st->machine].rom_slots;
    for (uint8_t i = 0; i < req; ++i) {
        if (!st->roms[i].state) return 0;
    }
    if (need_trdos && (st->machine != PROFILE_PENTAGON || !st->roms[2].state)) {
        return 0;
    }
    return 1;
}

uint8_t rom_valid_mask(const MenuState *st) {
    uint8_t mask = 0;
    uint8_t max_slots = profiles[st->machine].rom_slots;
    if (st->machine == PROFILE_PENTAGON) max_slots = 3;
    for (uint8_t i = 0; i < max_slots; ++i) {
        if (st->roms[i].state) mask |= (uint8_t)(1u << i);
    }
    return mask;
}

const char *rom_slot_label(const MenuState *st, uint8_t slot) {
    if (slot >= 4 || !st->roms[slot].state) return "None";
    if (st->roms[slot].state == 1) return st->roms[slot].file.name;
    /* Covered by an earlier multi-slot ROM file. */
    for (uint8_t i = slot; i > 0; --i) {
        if (st->roms[i - 1].state == 1) return st->roms[i - 1].file.name;
    }
    return "None";
}

static uint8_t find_in_dir(uint32_t dir_cluster, const char *name, File *out) {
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

static uint8_t find_dir(uint32_t parent, const char *name, uint32_t *out_cluster) {
    File entry;
    uint8_t res;
    if (!dir_open(parent)) return 0;
    while ((res = dir_next(&entry)) == 1) {
        if (entry.dir && strcmp(entry.name, name) == 0) {
            *out_cluster = entry.cluster;
            return 1;
        }
    }
    return 0;
}

static uint8_t find_rom_candidate(uint32_t roms_dir, uint8_t has_roms_dir,
                                  const char *name, File *out) {
    if (!name) return 0;
    if (has_roms_dir && find_in_dir(roms_dir, name, out)) return 1;
    return find_in_dir(0, name, out);
}

void scan_default_roms(MenuState *st) {
    const Profile *p = &profiles[st->machine];
    uint32_t roms_dir = 0;
    uint8_t has_roms_dir = find_dir(0, "ROMS", &roms_dir);
    File found;

    if (!rom_required_ready(st, 0)) {
        if (find_rom_candidate(roms_dir, has_roms_dir, p->def_rom, &found) ||
            find_rom_candidate(roms_dir, has_roms_dir, p->alt_rom, &found)) {
            rom_assign(st, 0, &found);
        }
    }
    if (st->machine == PROFILE_PENTAGON && !st->roms[2].state) {
        if (find_rom_candidate(roms_dir, has_roms_dir, "TRDOS.ROM", &found) ||
            find_rom_candidate(roms_dir, has_roms_dir, "TR-DOS.ROM", &found)) {
            rom_assign(st, 2, &found);
        }
    }
}

static uint8_t stream_file_to_sdram(const File *file, uint32_t base, uint32_t region_end) {
    uint32_t remaining = file->size;
    if (base > region_end || remaining > region_end - base) return 0;
    if (!file_open(file)) return 0;
    sdram_seek(base);
    while (remaining) {
        uint16_t chunk = remaining > 512 ? 512 : (uint16_t)remaining;
        if (file_next() != 1) return 0;
        sdram_write_bytes(sector, chunk);
        remaining -= chunk;
    }
    return 1;
}

/* Compact Z80 NMI register-saver stub (SDRAM 0x04A166..0x04A1AD). */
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
    0xe1, 0x22, 0xda, 0x00,       /* POP HL; LD (00DAh), HL */
    0xed, 0x73, 0xd8, 0x00,       /* LD (00D8h), SP */
    0x21, 0xe0, 0x00,             /* LD HL, 00E0h */
    0x1e, 0x00,                   /* LD E, 0 */
    0x01, 0xfd, 0xff,             /* LD BC, FFFDh */
    0xed, 0x59, 0xed, 0x78,       /* OUT (C), E; IN A, (C) */
    0x77, 0x23, 0x1c, 0x7b,       /* LD (HL), A; INC HL; INC E; LD A, E */
    0xfe, 0x10, 0x20, 0xf4,       /* CP 16; JR NZ, -12 */
    0x3e, 0x01, 0x32, 0xf0, 0x00, /* LD A, 1; LD (00F0h), A */
    0xc3, 0xfe, 0x00              /* JP 00FEh */
};

static void stage_nmi_stub(void) {
    memset(sector, 0, 256);
    memcpy(sector + 0x66, nmi_stub_code, sizeof nmi_stub_code);
    sector[0xfe] = 0x18; /* JR $ (triggers nmi_done on 00FEh fetch) */
    sector[0xff] = 0xfe;
    sdram_seek(SDRAM_NMI_STUB);
    sdram_out256(sector);
}

static void write_joy1_custom(const MenuState *st) {
    for (uint8_t i = 0; i < 6u; ++i) {
        joy_idx_port = i;
        joy_key_port = st->joy1_custom[i] & 0x3fu;
    }
}

void read_core_version(uint8_t *maj, uint8_t *min, uint8_t *patch) {
    uint8_t mm = ver_maj_port;
    *maj = (uint8_t)(mm >> 4);
    *min = (uint8_t)(mm & 0x0fu);
    *patch = ver_patch_port;
}

void read_core_git_hash(char out[8]) {
    static const char hex[] = "0123456789abcdef";
    uint8_t b0, b1, b2, b3;
    ver_hash_port = 0; b0 = ver_hash_port;
    ver_hash_port = 1; b1 = ver_hash_port;
    ver_hash_port = 2; b2 = ver_hash_port;
    ver_hash_port = 3; b3 = ver_hash_port;
    out[0] = hex[b0 & 0x0fu];
    out[1] = hex[b1 >> 4];
    out[2] = hex[b1 & 0x0fu];
    out[3] = hex[b2 >> 4];
    out[4] = hex[b2 & 0x0fu];
    out[5] = hex[b3 >> 4];
    out[6] = hex[b3 & 0x0fu];
    out[7] = 0;
}

uint8_t nmi_is_frozen(void) {
    return (snap_stat_port & 0x20u) != 0;
}

/* Instant direct F8 resume from MENU.BIN (< 30 ms, zero SD reads).
 * Reuses the already-staged ROM in 0x030000..0x03FFFF and restores Bank 5
 * screen from 0x058000..0x059FFF before committing with snap_boot=1. */
uint8_t resume_frozen_game(MenuState *st) {
    const Profile *p;
    uint8_t raw[64];
    uint8_t *stub = sector;
    uint8_t f4, f5, f6, f7;
    uint8_t pos = 0;
    uint8_t im, border, iff1, r_reg, r_adj, has_ay, mask;
    uint8_t disk_kind;
    uint32_t tape_bytes;

    if (!nmi_is_frozen()) return 0;
    if ((boot_cfg_status & 0x38u) != 0x38u) return 0;
    state_clamp_inputs(st);
    p = &profiles[st->machine];

    f4 = snap_7ffd_port;
    f5 = snap_1ffd_port;
    f6 = snap_stat_port;
    f7 = snap_ay_port;
    border = f6 & 7u;
    im = (f6 >> 6) & 3u;
    has_ay = (f7 & 0x10u) ? 1u : 0u;

    sdram_seek(SDRAM_NMI_STUB + 0xc0u);
    sdram_read_bytes(raw, 64);

    memset(stub, 0, 256);
    memcpy(stub + 0xc0, raw + 0x20, 16); /* AY regs */
    stub[0xe0] = raw[0];  stub[0xe1] = raw[1];  /* F', A' */
    stub[0xe2] = raw[18]; stub[0xe3] = raw[19]; /* F, A */

    stub[pos++] = 0xf3; /* DI */
    stub[pos++] = 0x3e; stub[pos++] = border;
    stub[pos++] = 0xd3; stub[pos++] = 0xfe;

    if (has_ay) {
        stub[pos++] = 0x21; stub[pos++] = 0xc0; stub[pos++] = 0x00;
        stub[pos++] = 0x1e; stub[pos++] = 0x00;
        {
            uint8_t loop = pos;
            stub[pos++] = 0x01; stub[pos++] = 0xfd; stub[pos++] = 0xff;
            stub[pos++] = 0xed; stub[pos++] = 0x59;
            stub[pos++] = 0x7e;
            stub[pos++] = 0x06; stub[pos++] = 0xbf;
            stub[pos++] = 0xed; stub[pos++] = 0x79;
            stub[pos++] = 0x23;
            stub[pos++] = 0x1c;
            stub[pos++] = 0x7b;
            stub[pos++] = 0xfe; stub[pos++] = 0x10;
            uint8_t next_pc = (uint8_t)(pos + 2);
            stub[pos++] = 0x20;
            stub[pos++] = (uint8_t)(loop - next_pc);
        }
        stub[pos++] = 0x01; stub[pos++] = 0xfd; stub[pos++] = 0xff;
        stub[pos++] = 0x3e; stub[pos++] = f7 & 0x0fu;
        stub[pos++] = 0xed; stub[pos++] = 0x79;
    }

    if (p->paging_id == 3) {
        stub[pos++] = 0x01; stub[pos++] = 0xfd; stub[pos++] = 0x1f;
        stub[pos++] = 0x3e; stub[pos++] = f5 & 0x0fu;
        stub[pos++] = 0xed; stub[pos++] = 0x79;
    }
    if (p->ram_size_id == 2) {
        stub[pos++] = 0x01; stub[pos++] = 0xfd; stub[pos++] = 0x7f;
        stub[pos++] = 0x3e; stub[pos++] = f4 & 0x3fu;
        stub[pos++] = 0xed; stub[pos++] = 0x79;
    }

    stub[pos++] = 0xed;
    stub[pos++] = (im == 2) ? 0x5e : (im == 1) ? 0x56 : 0x46;
    stub[pos++] = 0x3e; stub[pos++] = raw[21]; /* I */
    stub[pos++] = 0xed; stub[pos++] = 0x47;

    stub[pos++] = 0x01; stub[pos++] = raw[6]; stub[pos++] = raw[7]; /* BC' */
    stub[pos++] = 0x11; stub[pos++] = raw[4]; stub[pos++] = raw[5]; /* DE' */
    stub[pos++] = 0x21; stub[pos++] = raw[2]; stub[pos++] = raw[3]; /* HL' */
    stub[pos++] = 0xd9;
    stub[pos++] = 0x31; stub[pos++] = 0xe0; stub[pos++] = 0x00;
    stub[pos++] = 0xf1;
    stub[pos++] = 0x08;

    stub[pos++] = 0xdd; stub[pos++] = 0x21; stub[pos++] = raw[10]; stub[pos++] = raw[11]; /* IX */
    stub[pos++] = 0xfd; stub[pos++] = 0x21; stub[pos++] = raw[8];  stub[pos++] = raw[9];  /* IY */
    stub[pos++] = 0x01; stub[pos++] = raw[16]; stub[pos++] = raw[17]; /* BC */
    stub[pos++] = 0x11; stub[pos++] = raw[14]; stub[pos++] = raw[15]; /* DE */
    stub[pos++] = 0x21; stub[pos++] = raw[12]; stub[pos++] = raw[13]; /* HL */

    r_reg = (uint8_t)((raw[22] & 0x80u) | ((raw[22] - 20u) & 0x7fu));
    r_adj = (uint8_t)((r_reg & 0x80u) | ((r_reg - 5u) & 0x7fu));
    stub[pos++] = 0x3e; stub[pos++] = r_adj;
    stub[pos++] = 0xed; stub[pos++] = 0x4f;

    stub[pos++] = 0xf1; /* POP AF */
    stub[pos++] = 0x31; stub[pos++] = raw[24]; stub[pos++] = raw[25]; /* SP */
    stub[pos++] = 0xc3; stub[pos++] = 0xfa; stub[pos++] = 0x00;

    iff1 = (raw[20] & 4u) ? 1u : 0u;
    stub[0xfa] = iff1 ? 0xfb : 0x00;
    stub[0xfb] = 0xc3;
    stub[0xfc] = raw[26]; /* PC low */
    stub[0xfd] = raw[27]; /* PC high */

    sdram_seek(SDRAM_SNAP_STUB);
    sdram_out256(stub);
    stage_nmi_stub();

    state_save(st);

    /* Preserve any staged TAP/TRD descriptors across F8 pause-resume! */
    disk_kind = (st->media_kind == MEDIA_TRD && st->machine == PROFILE_PENTAGON) ? 2u : 0u;
    tape_bytes = (st->media_kind == MEDIA_TAP) ? st->media_file.size : 0UL;
    mask = rom_valid_mask(st);
    if (!mask) {
        for (uint8_t i = 0; i < p->rom_slots; ++i) mask |= (uint8_t)(1u << i);
    }

    boot_cfg_status = (uint8_t)((p->ram_size_id << 6) | (p->timing_id << 3) | p->paging_id);
    boot_profile_err = (uint8_t)((p->profile_id << 4) | mask);
    boot_options_diag = (uint8_t)((st->psg_enable << 7) | (disk_kind << 5) |
                                  (st->input_map << 3) | (st->joy1_b << 1));
    joy2_b_port = (uint8_t)(((st->vol_preset & 0x03) << 6) |
                            (st->divmmc_en ? 0x20 : 0) |
                            0x10u | /* snap_boot = 1 */
                            (st->turbo_mode ? 0x04 : 0) |
                            (st->joy2_b & 0x03));
    write_joy1_custom(st);
    rom_set0 = (uint8_t)(st->machine + 1);
    rom_set1 = 0;
    tap_len0 = (uint8_t)tape_bytes;
    tap_len1 = (uint8_t)(tape_bytes >> 8);
    tap_len2 = (uint8_t)(tape_bytes >> 16);
    boot_diag_out = 0;

    /* Restore guest Bank 5 screen (0x058000..0x059FFF -> 0x014000..0x015FFF). */
    for (uint8_t pg = 0; pg < 32u; ++pg) {
        uint32_t off = (uint32_t)pg << 8;
        sdram_seek(SDRAM_SCR_BACKUP + off);
        sdram_in256(sector);
        sdram_seek(0x014000UL + off);
        sdram_out256(sector);
    }
    sdram_seek(0x017fffUL);
    (void)dma_data;

    boot_commit = 0x07;
    while (!(boot_cfg_status & 0x40u)) {}
    last_boot_error = boot_profile_err;
    return 0;
}

uint8_t launch_savemgr(void (*progress)(const char *msg)) {
    uint32_t apps_dir = 0;
    File app;
    if (find_dir(0, "APPS", &apps_dir) && find_in_dir(apps_dir, "SAVEMGR.BIN", &app))
        return run_sd_app(&app, progress);
    if (find_in_dir(0, "SAVEMGR.BIN", &app))
        return run_sd_app(&app, progress);
    return 0;
}

uint8_t stage_and_commit(MenuState *st, void (*progress)(const char *msg)) {
    const Profile *p = &profiles[st->machine];
    uint8_t need_trdos = (st->media_kind == MEDIA_TRD);
    uint8_t is_snap = (st->media_kind == MEDIA_SNA || st->media_kind == MEDIA_Z80);
    uint8_t disk_kind = 0;
    uint32_t tape_bytes = 0;
    uint8_t mask;

    state_clamp_inputs(st);
    last_boot_error = 0;

    if ((boot_cfg_status & 0x38) != 0x38) return STAGE_ERR_NOT_READY;
    if (need_trdos && st->machine != PROFILE_PENTAGON) return STAGE_ERR_TRD_PROFILE;
    if (!rom_required_ready(st, need_trdos)) return STAGE_ERR_NO_ROM;

    if (st->media_kind == MEDIA_TAP) {
        if (st->media_file.size == 0 || st->media_file.size > TAP_MAX_BYTES)
            return STAGE_ERR_TAP_SIZE;
    } else if (st->media_kind == MEDIA_TRD) {
        if (st->media_file.size != TRD_EXACT_BYTES)
            return STAGE_ERR_TRD_SIZE;
    } else if (is_snap && p->ram_size_id == 0) {
        return STAGE_ERR_SNAP_PROFILE;
    }

    /* 1. Stage ROM slots into 0x030000..0x03FFFF. */
    if (progress) progress("Staging ROM...");
    for (uint8_t i = 0; i < 4; ++i) {
        if (st->roms[i].state == 1) {
            uint32_t expected = (uint32_t)st->roms[i].span << 14;
            uint32_t dst = SDRAM_STAGE_ROM + ((uint32_t)i << 14);
            if (st->roms[i].file.size != expected) return STAGE_ERR_ROM_READ;
            if (!stream_file_to_sdram(&st->roms[i].file, dst, SDRAM_STAGE_ROM_END))
                return STAGE_ERR_ROM_READ;
        }
    }

    /* 2. Stage media (TAP, TRD, or direct-to-RAM snapshot). */
    if (st->media_kind == MEDIA_TAP) {
        if (progress) progress("Staging TAP...");
        if (!stream_file_to_sdram(&st->media_file, SDRAM_TAP_BASE, SDRAM_MEDIA_END))
            return STAGE_ERR_TAP_READ;
        tape_bytes = st->media_file.size;
        disk_kind = 0;
    } else if (st->media_kind == MEDIA_TRD) {
        if (progress) progress("Staging TRD disk...");
        if (!stream_file_to_sdram(&st->media_file, SDRAM_TRD_BASE, SDRAM_MEDIA_END))
            return STAGE_ERR_TRD_READ;
        tape_bytes = 0;
        disk_kind = 2;
    } else if (is_snap) {
        uint8_t sres;
        if (progress) progress("Loading snapshot...");
        /* Zero guest RAM before unpacking so unreferenced banks start clean. */
        if (p->ram_size_id == 2) {
            sdram_zero_region(0x000000UL, 0x014000UL);
            sdram_zero_region(0x018000UL, 0x008000UL);
        } else {
            sdram_zero_region(0x000000UL, 0x004000UL);
            sdram_zero_region(0x008000UL, 0x004000UL);
        }
        sres = snap_stage(&st->media_file, st->media_kind == MEDIA_Z80,
                          p->ram_size_id == 2, p->paging_id == 3);
        if (sres == SNAP_ERR_PROFILE) return STAGE_ERR_SNAP_PROFILE;
        if (sres == SNAP_ERR_FORMAT) return STAGE_ERR_SNAP_FORMAT;
        if (sres != SNAP_OK) return STAGE_ERR_SNAP_READ;
        tape_bytes = 0;
        disk_kind = 0;
    }

    /* 2b. Stage DivMMC 8 KiB EEPROM (ESXMMC.ROM) into 0x280000 if enabled. */
    if (st->divmmc_en) {
        File drom;
        uint32_t ddir = 0;
        uint8_t found = 0;
        if (find_dir(0, "ROMS", &ddir) && find_in_dir(ddir, "ESXMMC.ROM", &drom))
            found = 1;
        else if (find_dir(0, "SYS", &ddir) && find_in_dir(ddir, "ESXMMC.ROM", &drom))
            found = 1;
        else if (find_in_dir(0, "ESXMMC.ROM", &drom))
            found = 1;
        if (!found || drom.size != 8192UL)
            return STAGE_ERR_DIVMMC_ROM;
        if (progress) progress("Staging ESXMMC.ROM...");
        if (!stream_file_to_sdram(&drom, SDRAM_DIVMMC_ROM, SDRAM_DIVMMC_ROM + 8192UL))
            return STAGE_ERR_DIVMMC_ROM;
        /* Clear DivMMC RAM banks 0..3 so MAPRAM starts clean. */
        sdram_zero_region(SDRAM_DIVMMC_RAM, 0x008000UL);
    }

    /* 3. Persist state in 0x050000 so F12 returns to this setup. */
    state_save(st);

    /* 4. Write pending machine descriptor and media mount length. */
    mask = rom_valid_mask(st);
    boot_cfg_status = (uint8_t)((p->ram_size_id << 6) | (p->timing_id << 3) | p->paging_id);
    boot_profile_err = (uint8_t)((p->profile_id << 4) | mask);
    boot_options_diag = (uint8_t)((st->psg_enable << 7) | (disk_kind << 5) |
                                  (st->input_map << 3) | (st->joy1_b << 1));
    joy2_b_port = (uint8_t)(((st->vol_preset & 0x03) << 6) |
                            (st->divmmc_en ? 0x20 : 0) |
                            (is_snap ? 0x10 : 0) |
                            (st->turbo_mode ? 0x04 : 0) |
                            (st->joy2_b & 0x03));
    write_joy1_custom(st);
    rom_set0 = (uint8_t)(st->machine + 1);
    rom_set1 = 0;
    tap_len0 = (uint8_t)tape_bytes;
    tap_len1 = (uint8_t)(tape_bytes >> 8);
    tap_len2 = (uint8_t)(tape_bytes >> 16);
    boot_diag_out = 0;

    /* 5. Clear active guest RAM for non-snapshot boots (screen bank 5 last). */
    if (!is_snap) {
        if (progress) progress("Clearing RAM...");
        if (p->ram_size_id == 2) {
            sdram_zero_region(0x000000UL, 0x014000UL); /* Banks 0..4 */
            sdram_zero_region(0x018000UL, 0x008000UL); /* Banks 6..7 */
        } else if (p->ram_size_id == 1) {
            sdram_zero_region(0x000000UL, 0x004000UL); /* Bank 0 */
            sdram_zero_region(0x008000UL, 0x004000UL); /* Bank 2 */
        }
        sdram_zero_region(0x014000UL, 0x004000UL);     /* Bank 5 */
    }

    /* 5b. Pre-stage the Z80 NMI register-saver stub at 0x04A100..0x04A1FF
     *     so pressing F8 in the guest cleanly freezes CPU/AY state. */
    stage_nmi_stub();

    /* Read back one byte to drain SDRAM write pipeline before commit. */
    sdram_seek(0x017fffUL);
    (void)dma_data;

    /* 6. Commit: ram_init_ok (4) | stage_ok (2) | request commit (1) = 0x07. */
    boot_commit = 0x07;
    while (!(boot_cfg_status & 0x40)) {}

    /* Only reached if commit failed and the boot overlay stayed active. */
    last_boot_error = boot_profile_err;
    return STAGE_ERR_COMMIT;
}

static uint16_t crc16_update(uint16_t crc, const uint8_t *data, uint16_t len) {
    while (len--) {
        crc ^= (uint16_t)(*data++) << 8;
        for (uint8_t b = 8; b; --b) {
            crc = (crc & 0x8000) ? (uint16_t)((crc << 1) ^ 0x1021) : (uint16_t)(crc << 1);
        }
    }
    return crc;
}

/* Copy a verified on-SD Z80 app from SDRAM 0x080000 to 0x6000 and jump to it.
 * Lives in stage-1 scratch RAM at 0xF000 so it can safely overwrite MENU.BIN. */
static void jump_app_trampoline(uint16_t payload_len) {
    static const uint8_t tramp[] = {
        0xf3,                         /* DI */
        0x31, 0xff, 0xff,             /* LD SP, 0FFFFh */
        0x3e, 0x00, 0xd3, 0xd6,       /* OUT (D6h), 00h */
        0x3e, 0x00, 0xd3, 0xd7,       /* OUT (D7h), 00h */
        0x3e, 0x08, 0xd3, 0xd8,       /* OUT (D8h), 08h -> SDRAM 0x080000 */
        0x21, 0x00, 0x60,             /* LD HL, 6000h */
        /* DE holds payload_len (set below before jump): */
        0x11, 0x00, 0x00,             /* LD DE, payload_len (patched at +20,+21) */
        /* loop (+22): */
        0xdb, 0xd9,                   /* IN A, (D9h) */
        0x77,                         /* LD (HL), A */
        0x23,                         /* INC HL */
        0x1b,                         /* DEC DE */
        0x7a,                         /* LD A, D */
        0xb3,                         /* OR E */
        0x20, 0xf7,                   /* JR NZ, loop (-9) */
        0xc3, 0x00, 0x60              /* JP 6000h */
    };
    uint8_t *dst = (uint8_t *)0xf000;
    memcpy(dst, tramp, sizeof tramp);
    dst[20] = (uint8_t)payload_len;
    dst[21] = (uint8_t)(payload_len >> 8);
    __asm
        jp 0xf000
    __endasm;
}

uint8_t run_sd_app(const File *file, void (*progress)(const char *msg)) {
    uint32_t remaining;
    uint16_t payload_len;
    uint16_t crc = 0xffff;
    uint8_t trailer[2];
    uint8_t trailer_pos = 0;

    if (file->dir || file->size < 3 || file->size > APP_MAX_BYTES) return 0;
    if (!file_open(file)) return 0;
    if (progress) progress("Loading SD app...");

    payload_len = (uint16_t)(file->size - 2);
    remaining = file->size;
    sdram_seek(SDRAM_TAP_BASE);
    while (remaining) {
        uint16_t chunk = remaining > 512 ? 512 : (uint16_t)remaining;
        uint16_t data_part;
        if (file_next() != 1) return 0;
        if (remaining > 2) {
            data_part = (remaining - 2) < chunk ? (uint16_t)(remaining - 2) : chunk;
            crc = crc16_update(crc, sector, data_part);
            sdram_write_bytes(sector, data_part);
            for (uint16_t i = data_part; i < chunk; ++i)
                trailer[trailer_pos++] = sector[i];
        } else {
            for (uint16_t i = 0; i < chunk; ++i)
                trailer[trailer_pos++] = sector[i];
        }
        remaining -= chunk;
    }

    if (trailer_pos != 2) return 0;
    if (((uint16_t)trailer[0] | ((uint16_t)trailer[1] << 8)) != crc) return 0;

    jump_app_trampoline(payload_len);
    return 1;
}
