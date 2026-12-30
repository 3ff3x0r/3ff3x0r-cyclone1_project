/* FAT16/32 filesystem and raw Mode-0 SD SPI driver over ports F2h/F3h.
 * The Z80 permits unaligned little-endian loads. All cursor state is
 * explicitly set on mount/open. */
#include "fat.h"

__sfr __at (0xf2) spi_ctrl;
__sfr __at (0xf3) spi_data;

uint8_t sector[512];
static uint8_t sd_flags; /* bit 0: ready/fast, bit 1: SDHC block addressing */
static uint32_t fat_start, data_start, root_start, max_cluster;
static uint8_t fat32, sectors_per_cluster;
static uint32_t cluster, lba, remaining;
static uint16_t dir_offset, dir_budget;
static uint8_t in_cluster;

#define WORD(p) (*(const uint16_t *)(p))
#define DWORD(p) (*(const uint32_t *)(p))

static uint8_t spi_xfer(uint8_t b) __naked {
    b;
    __asm
        out (#0xf3), a
    00001$:
        in a, (#0xf2)
        rrca
        jr c, 00001$
        in a, (#0xf3)
        ret
    __endasm;
}

static uint8_t spi_ff(void) {
    return spi_xfer(0xff);
}

static uint8_t sd_skip(uint8_t n) {
    uint8_t r = 0xff;
    while (n--) r = spi_ff();
    return r;
}

static void spi_read_512(uint8_t *dst) __naked {
    dst;
    __asm
        ld de, #0x02ff
        ld c, #0xf3
    00001$:
        ld b, #0
    00002$:
        out (c), e
        ini
        jr nz, 00002$
        dec d
        jr nz, 00001$
        ret
    __endasm;
}

#ifndef BOOT_STAGE1
static void spi_write_512(const uint8_t *src) __naked {
    src;
    __asm
        ld c, #0xf3
        ld b, #0
        otir
        otir
        ret
    __endasm;
}
#endif

static void sd_deselect(void) {
    spi_ctrl = (sd_flags & 1) ? 0x03 : 0x01;
    spi_ff();
}

static uint8_t sd_wait_r1(void) {
    uint8_t i = 16, r;
    do {
        r = spi_ff();
        if (!(r & 0x80)) return r;
    } while (--i);
    return 0xff;
}

static uint8_t sd_cmd_pkt(const uint8_t *pkt) {
    uint8_t i = 6;
    spi_ctrl = (sd_flags & 1) ? 0x02 : 0x00;
    do { spi_xfer(*pkt++); } while (--i);
    return sd_wait_r1();
}

static uint8_t sd_cmd_end(const uint8_t *pkt) {
    uint8_t r = sd_cmd_pkt(pkt);
    sd_deselect();
    return r;
}

static uint8_t sd_cmd_blk(uint8_t cmd, uint32_t blk) {
    const uint8_t *p = (const uint8_t *)&blk;
    spi_ctrl = 0x02; /* CS=0, fast clock */
    spi_xfer(cmd);
    if (sd_flags & 2) {
        spi_xfer(p[3]);
        spi_xfer(p[2]);
        spi_xfer(p[1]);
        spi_xfer(p[0]);
    } else {
        if (p[3] || (p[2] & 0x80)) return 0xff;
        blk += blk;
        spi_xfer(p[2]);
        spi_xfer(p[1]);
        spi_xfer(p[0]);
        spi_xfer(0);
    }
    spi_ff();
    return sd_wait_r1();
}

static const uint8_t cmd0_pkt[6]  = {0x40, 0x00, 0x00, 0x00, 0x00, 0x95};
static const uint8_t cmd8_pkt[6]  = {0x48, 0x00, 0x00, 0x01, 0xaa, 0x87};
static const uint8_t cmd55_pkt[6] = {0x77, 0x00, 0x00, 0x00, 0x00, 0x65};
static const uint8_t acmd41_v2[6] = {0x69, 0x40, 0x00, 0x00, 0x00, 0x77};
static const uint8_t acmd41_v1[6] = {0x69, 0x00, 0x00, 0x00, 0x00, 0xe5};
static const uint8_t cmd58_pkt[6] = {0x7a, 0x00, 0x00, 0x00, 0x00, 0xfd};
static const uint8_t cmd16_pkt[6] = {0x50, 0x00, 0x00, 0x02, 0x00, 0x15};

uint8_t sd_init(void) {
    uint8_t r, v2 = 0, ocr0 = 0;
    uint16_t retry = 2000;

    sd_flags = 0;
    spi_ctrl = 0x01; /* CS=1, slow ~398 kHz init clock */
    sd_skip(16);     /* 128 dummy clocks (>= 80) */

    if (sd_cmd_end(cmd0_pkt) != 1) return 0;

    r = sd_cmd_pkt(cmd8_pkt);
    if (r == 1) {
        uint8_t b2 = sd_skip(3);
        uint8_t b3 = spi_ff();
        sd_deselect();
        if ((b2 & 0x0f) != 1 || b3 != 0xaa) return 0;
        v2 = 1;
    } else {
        sd_deselect();
        if (r != 5) return 0;
    }

    do {
        if (sd_cmd_end(cmd55_pkt) > 1) return 0;
        r = sd_cmd_end(v2 ? acmd41_v2 : acmd41_v1);
        if (!r) break;
        if (r != 1) return 0;
    } while (--retry);
    if (!retry) return 0;

    if (v2) {
        r = sd_cmd_pkt(cmd58_pkt);
        if (!r) {
            ocr0 = spi_ff();
            sd_skip(3);
        }
        sd_deselect();
        if (r || !(ocr0 & 0x80)) return 0;
        if (ocr0 & 0x40) sd_flags |= 2;
    }

    if (!(sd_flags & 2) && sd_cmd_end(cmd16_pkt)) return 0;

    sd_flags |= 1;
    spi_ctrl = 0x03; /* CS=1, fast ~21.5 MHz clock */
    return 1;
}

#ifdef BOOT_STAGE1
static uint8_t read_sector(uint32_t address) {
    uint16_t wait = 0xffff;
    uint8_t tok;

    if (sd_cmd_blk(0x51, address)) goto fail;
    do {
        tok = spi_ff();
        if (tok != 0xff) break;
    } while (--wait);
    if (tok != 0xfe) goto fail;
    spi_read_512(sector);
    sd_skip(2);
    sd_deselect();
    return 1;
fail:
    sd_deselect();
    return 0;
}
#else
uint8_t sd_read_sector(uint32_t address, uint8_t *buf) {
    uint16_t wait = 0xffff;
    uint8_t tok;

    if (!(sd_flags & 1) && !sd_init()) return 0;
    if (sd_cmd_blk(0x51, address)) goto fail;
    do {
        tok = spi_ff();
        if (tok != 0xff) break;
    } while (--wait);
    if (tok != 0xfe) goto fail;
    spi_read_512(buf);
    sd_skip(2);
    sd_deselect();
    return 1;
fail:
    sd_deselect();
    return 0;
}

uint8_t sd_write_sector(uint32_t address, const uint8_t *buf) {
    uint16_t wait = 0xffff;
    uint8_t resp;

    if (!(sd_flags & 1) && !sd_init()) return 0;
    if (sd_cmd_blk(0x58, address)) goto fail;
    spi_ff();       /* Nwr >= 1 byte */
    spi_xfer(0xfe); /* Single-block write start token */
    spi_write_512(buf);
    sd_skip(2);     /* Dummy CRC16 */
    resp = spi_ff();
    if ((resp & 0x1f) != 0x05) goto fail;
    do {
        if (spi_ff()) {
            sd_deselect();
            return 1;
        }
    } while (--wait);
fail:
    sd_deselect();
    return 0;
}

static uint8_t read_sector(uint32_t address) {
    return sd_read_sector(address, sector);
}
#endif

static uint8_t valid(uint32_t n) {
    return n >= 2 && n <= max_cluster;
}

static uint8_t boot_record(uint32_t address) {
    return read_sector(address) && WORD(sector + 510) == 0xaa55;
}

uint8_t mount(void) {
    uint32_t base = 0, limit = 0xffffffffUL;
    uint32_t size, fat_size, first_root, first_data, count;
    uint16_t reserved, root_entries;
    uint8_t copies;

    if (!sd_init() || !boot_record(0)) return 0;
    if (WORD(sector + 11) != 512) {
        /* First FAT partition in the four primary MBR entries. */
        uint8_t *part = sector + 446;
        while (part < sector + 510) {
            uint8_t type = part[4];
            if (type == 4 || type == 6 || type == 11 || type == 12 || type == 14)
                break;
            part += 16;
        }
        if (part == sector + 510) return 0;
        base = DWORD(part + 8);
        limit = DWORD(part + 12);
        if (!base || !boot_record(base) || WORD(sector + 11) != 512) return 0;
    }

    sectors_per_cluster = sector[13];
    reserved = WORD(sector + 14);
    copies = sector[16];
    size = WORD(sector + 19);
    if (!size) size = DWORD(sector + 32);
    if (!sectors_per_cluster || (sectors_per_cluster & (sectors_per_cluster - 1)) ||
        !reserved || (copies != 1 && copies != 2) ||
        size > limit || base + size < base) return 0;

    root_entries = WORD(sector + 17);
    fat_size = WORD(sector + 22);
    fat32 = fat_size == 0;
    if (fat32) {
        fat_size = DWORD(sector + 36);
        if (root_entries || WORD(sector + 42)) return 0;
    } else if (!root_entries || (root_entries & 15)) return 0;

    /* Bound size before doubling or adding reserved sectors and directory. */
    if (fat_size > 0x3fffffffUL) return 0;
    first_root = reserved + fat_size;
    if (copies == 2) first_root += fat_size;
    first_data = first_root + (root_entries >> 4);
    if (first_data >= size) return 0;
    count = size - first_data;
    for (uint8_t n = sectors_per_cluster; n > 1; n >>= 1) count >>= 1;
    if (count < 4085 || count >= 0x0fffffeeUL ||
        (count >= 65525UL) != fat32) return 0;
    max_cluster = count + 1;
    if ((max_cluster >> (fat32 ? 7 : 8)) >= fat_size) return 0;

    fat_start = base + reserved;
    data_start = base + first_data;
    root_start = base + first_root;
    if (fat32) {
        if (sector[40] & 0x80) {
            uint8_t active = sector[40] & 15;
            if (active >= copies) return 0;
            if (active) fat_start += fat_size;
        }
        root_start = DWORD(sector + 44);
        if (!valid(root_start)) return 0;
    }
    return 1;
}

static uint8_t start_cluster(uint32_t n) {
    if (!valid(n)) return 0;
    cluster = n;
    n -= 2;
    for (uint8_t span = sectors_per_cluster; span > 1; span >>= 1) n <<= 1;
    lba = data_start + n;
    in_cluster = sectors_per_cluster;
    return 1;
}

/* Advance only on demand since reading a FAT sector overwrites sector[]. */
static uint8_t advance(void) {
    uint32_t next;
    if (fat32) {
        if (!read_sector(fat_start + (cluster >> 7))) return 2;
        next = DWORD(sector + ((uint16_t)cluster & 127) * 4) & 0x0fffffffUL;
        if (next >= 0x0ffffff8UL) return 0;
        if (next >= 0x0ffffff0UL) return 2;
    } else {
        if (!read_sector(fat_start + (cluster >> 8))) return 2;
        next = WORD(sector + (uint8_t)cluster * 2);
        if (next >= 0xfff8) return 0;
        if (next >= 0xfff0) return 2;
    }
    return start_cluster(next) ? 1 : 2;
}

static uint8_t next_sector(uint8_t last) {
    if (cluster) {
        if (!in_cluster) {
            uint8_t result = advance();
            if (result != 1) return result;
        }
        /* Check the final link before fetching payload. A cyclic or
         * overlong chain cannot terminate at the file's declared size. */
        if (last && advance() != 0) return 2;
        --in_cluster;
    } else if (lba == data_start) return 0; /* Fixed FAT16 root. */
    return read_sector(lba++) ? 1 : 2;
}

uint8_t dir_open(uint32_t n) {
    dir_offset = 512;
    dir_budget = 4096;  /* At most 65,536 entries, including deleted items. */
    if (!n) {
        if (!fat32) {
            cluster = 0;
            lba = root_start;
            return 1;
        }
        n = root_start;
    }
    return start_cluster(n);
}

uint8_t dir_next(File *entry) {
    const uint8_t *p;
    for (;;) {
        if (dir_offset == 512) {
            uint8_t result;
            if (!dir_budget) return 2;
            --dir_budget;
            result = next_sector(0);
            if (result != 1) return result;
            dir_offset = 0;
        }
        p = sector + dir_offset;
        dir_offset += 32;
        if (!p[0]) return 0;
        if (p[0] == 0xe5 || p[0] == '.' || (p[11] & 8)) continue;
        entry->dir = (p[11] & 16) != 0;
        entry->cluster = WORD(p + 26);
        if (fat32) entry->cluster |= (uint32_t)WORD(p + 20) << 16;
        if (entry->dir && !valid(entry->cluster)) return 2;
        entry->size = DWORD(p + 28);
        char *out = entry->name;
        for (uint8_t i = 0; i < 11; ++i) {
            if (p[i] == ' ') continue;
            if (i == 8) *out++ = '.';
            *out++ = p[i];
        }
        *out = 0;
        return 1;
    }
}

uint8_t file_open(const File *file) {
    remaining = file->size;
    return !file->dir && (!remaining || start_cluster(file->cluster));
}

uint8_t file_next(void) {
    if (!remaining) return 0;
    if (next_sector(remaining <= 512) != 1) return 2;
    remaining = remaining > 512 ? remaining - 512 : 0;
    return 1;
}

#ifndef BOOT_STAGE1
uint8_t file_write_next(const uint8_t *buf) {
    if (!remaining || !cluster) return 0;
    if (!in_cluster) {
        if (advance() != 1) return 2;
    }
    --in_cluster;
    if (!sd_write_sector(lba, buf)) return 2;
    ++lba;
    remaining = remaining > 512 ? remaining - 512 : 0;
    return 1;
}
#endif
