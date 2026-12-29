/* Read-only FAT16/32 for the boot overlay. The Z80 permits unaligned
 * little-endian loads. All cursor state is explicitly set on mount/open. */
#include "fat.h"

__sfr __at (0xd0) lba0;
__sfr __at (0xd1) lba1;
__sfr __at (0xd2) lba2;
__sfr __at (0xd3) lba3;
__sfr __at (0xd4) sd_status;

uint8_t sector[512];
static uint32_t fat_start, data_start, root_start, max_cluster;
static uint8_t fat32, sectors_per_cluster;
static uint32_t cluster, lba, remaining;
static uint16_t dir_offset, dir_budget;
static uint8_t in_cluster;

#define WORD(p) (*(const uint16_t *)(p))
#define DWORD(p) (*(const uint32_t *)(p))

static uint8_t read_sector(uint32_t address) {
    lba0 = (uint8_t)address;
    lba1 = (uint8_t)(address >> 8);
    lba2 = (uint8_t)(address >> 16);
    lba3 = (uint8_t)(address >> 24);
    sd_status = 1;
    while (sd_status & 1) {}
    if (sd_status != 6) return 0;
    __asm
        ld hl,#_sector
        ld bc,#0x00d5
        inir
        inir
    __endasm;
    return 1;
}

static uint8_t valid(uint32_t n) {
    return n >= 2 && n <= max_cluster;
}

static uint8_t boot_record(uint32_t address) {
    return read_sector(address) && WORD(sector + 510) == 0xaa55;
}

uint8_t mount(void) {
    uint32_t base = 0, limit = 0xffffffffUL;
    uint32_t size, fat_size, first_root, first_data, count;
    uint16_t root_entries;
    uint8_t copies;

    if (!boot_record(0)) return 0;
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
    copies = sector[16];
    size = WORD(sector + 19);
    if (!size) size = DWORD(sector + 32);
    if (!sectors_per_cluster || (sectors_per_cluster & (sectors_per_cluster - 1)) ||
        !WORD(sector + 14) || (copies != 1 && copies != 2) ||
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
    first_root = WORD(sector + 14) + fat_size;
    if (copies == 2) first_root += fat_size;
    first_data = first_root + (root_entries >> 4);
    if (first_data >= size) return 0;
    count = size - first_data;
    for (uint8_t n = sectors_per_cluster; n > 1; n >>= 1) count >>= 1;
    if (count < 4085 || count >= 0x0fffffeeUL ||
        (count >= 65525UL) != fat32) return 0;
    max_cluster = count + 1;
    if ((max_cluster >> (fat32 ? 7 : 8)) >= fat_size) return 0;

    fat_start = base + WORD(sector + 14);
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
