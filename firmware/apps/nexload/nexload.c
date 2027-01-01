/* Standalone SD app. Reuse the menu's ROM staging and snapshot commit path. */
#include "ui.h"
#include "stage.h"
#include "stage_io.h"
#include "snap.h"
#include <string.h>

#define APP_TITLE "NEX loader 1.0"
#define STATE_BASE 0x051000UL
#define BANK5_TEMP 0x05a000UL
#define SCREEN_BASE 0x014000UL
#define L2_BASE 0x2c4000UL  /* NEX loading screens start at bank 9. */
#define BANK_SIZE 16384U
#define SCREEN_L2 1
#define SCREEN_ULA 2
#define NO_PALETTE 128

static byte header[144];
static MenuState machine;
static File file;
static byte verify;
static byte palette[256];
static byte buffer[256];
static const byte order[] = {5,2,0,1,3,4,6,7};
static byte has_palette;
static byte screens;
static const char *failure;
static dword mismatch;
static byte want, got;

/* Two 8 KiB MMU pages per bank. The extended region starts 32 KiB
 * beyond the end of Layer 2 (core_subsystem.mmu_page_to_base). */
static dword nex_bank_address(byte bank) {
    if (bank < 8) return (dword)bank << 14;
    if (bank < 14) return 0x2c0000UL + ((dword)(bank - 8) << 14);
    return 0x2e0000UL + ((dword)(bank - 14) << 14);
}

static const char *inspect_file(void) {
    byte count = 0;
    dword required = 512;
    if (file.size < 512) return "E02 Truncated NEX header";
    if (!file_open(&file) || file_next() != 1) return "E03 Header read failed";
    memcpy(header, sector, sizeof header);
    if (memcmp(header, "NextV1.", 7) || header[7] < '0' || header[7] > '2')
        return "E04 Need NEX V1.0 to V1.2";
    if (header[8] > 1) return "E05 Invalid RAM flag";
    if (header[10] & 0x7c) return "E06 Need ULA or 256x192 L2";
    if (header[140] || header[141]) return "E07 Needs open file handle";
    if (header[15] < 64) return "E08 Entry PC below RAM";
    if (header[139] > 7) return "E09 Entry bank must be 0-7";
    for (byte i = 0; i < 112; ++i) {
        if (header[18+i] > 1) return "E10 Invalid bank flag";
        if (!header[18+i]) continue;
        if (i >= 64) return "E11 Bank outside 1 MiB";
        ++count;
    }
    if (!count || count != header[9]) return "E12 Bank count mismatch";
    screens = header[10] & 3;
    has_palette = (screens & SCREEN_L2) && !(header[10] & NO_PALETTE);
    if (has_palette) required += 512;
    if (screens & SCREEN_L2) required += 49152UL;
    if (screens & SCREEN_ULA) required += 6912;
    if (file.size < required + (dword)count * BANK_SIZE) return "E13 Truncated bank data";
    return 0;
}

static void hexword(byte row, byte lo) {
    const char digits[] = "0123456789ABCDEF";
    char value[6];
    value[0] = '$';
    value[1] = digits[header[lo+1] >> 4];
    value[2] = digits[header[lo+1] & 15];
    value[3] = digits[header[lo] >> 4];
    value[4] = digits[header[lo] & 15];
    value[5] = 0;
    text(19,row,WHITE,value);
}

static byte confirm_launch(void) {
    char version[] = "V1.0";
    version[3] = header[7];
    text(2,5,ICE,"NEX format");   text(19,5,WHITE,version);
    text(2,6,ICE,"Min Next core");
    if (header[135] || header[136] || header[137]) {
        number(19,6,WHITE,header[135],10);
        text(21,6,DIM,".");
        number(22,6,WHITE,header[136],10);
        text(24,6,DIM,".");
        number(25,6,WHITE,header[137],10);
    } else text(19,6,DIM,"Unspecified");
    text(2,7,ICE,"RAM requested"); text(19,7,WHITE,header[8] ? "2 MiB" : "1 MiB");
    text(2,8,ICE,"16 KiB banks"); number(19,8,WHITE,header[9],10);
    text(2,9,ICE,"Entry bank");   number(19,9,WHITE,header[139],10);
    text(2,10,ICE,"Start PC");    hexword(10,14);
    text(2,11,ICE,"Stack SP");    hexword(11,12);
    text(2,12,ICE,"Screen");
    text(19,12,WHITE,screens == 3 ? "L2 + ULA" : screens == SCREEN_ULA ?
         "ULA" : screens ? "Layer 2" : "None");
    if (has_palette) line(14,GOLD,"Palette converted to RGB332");
    if (header[8]) line(15,GOLD,"2 MiB requested. Banks fit.");
    line(16,DIM,"Next-Lite: 1 MiB available");
    footer(header[8] ? "Enter try 1 MiB   Esc back" : "Enter launch      Esc back");
    for (;;) {
        line(19,SELECT,verify ? "< Verify SDRAM       ON  >" : "< Verify SDRAM       OFF >");
        byte k = key();
        if (k == OK) return 1;
        if (k == BACK) return 0;
        if (k == LEFT || k == RIGHT) verify ^= 1;
    }
}

/* All NEX blocks are multiples of 256 bytes. ULA images leave the
 * following bank halfway through a FAT sector. Keep that half for it. */
static byte second_half;
static byte *read_block(void) {
    if (!second_half && file_next() != 1) return 0;
    second_half ^= 1;
    return second_half ? sector : sector + 256;
}

/* Layer 2 is visible only in guest mode. Render a monochrome preview on
 * the ULA during boot, keeping the full RGB332 pixels in banks 9..11. */
static void preview_row(byte y, const byte *pixels) {
    byte *out = (byte *)(0x4000 + ((word)(y & 0xc0) << 5) +
                         ((word)(y & 7) << 8) + ((y & 0x38) << 2));
    for (byte x = 0; x < 32; ++x) {
        byte bits = 0;
        for (byte i = 0; i < 8; ++i) {
            byte c = *pixels++;
            bits <<= 1;
            if ((c >> 5) + ((c >> 1) & 14) + (c & 3) >= 12) ++bits;
        }
        *out++ = bits;
    }
}

static byte transfer(dword address, const byte *data, byte checking) {
    if (!checking) {
        sdram_write_bytes(data,256);
        return 1;
    }
    sdram_read_bytes(buffer,256);
    if (!memcmp(buffer,data,256)) return 1;
    word j = 0;
    while (buffer[j] == data[j]) ++j;
    mismatch = address + j;
    want = data[j];
    got = buffer[j];
    failure = "E01 SDRAM mismatch";
    return 0;
}

static byte load_screens(byte checking) {
    if (has_palette) {
        if (file_next() != 1) return 0;
        /* Next palettes are little-endian RRRGGGBB + one extra blue bit. */
        for (word i = 0; i < 256; ++i) palette[i] = sector[i*2];
    }
    if (screens & SCREEN_L2) {
        if (!checking) {
            memset((byte *)0x4000,0,6144);
            memset((byte *)0x5800,WHITE,768);
        }
        sdram_seek(L2_BASE);
        for (byte y = 0; y < 192; ++y) {
            byte *p = read_block();
            if (!p) return 0;
            if (has_palette) {
                for (word x = 0; x < 256; ++x) p[x] = palette[p[x]];
            }
            if (!checking) preview_row(y,p);
            if (checking && header[18+9+(y >> 6)]) {
                /* A later bank payload supersedes these screen bytes. */
                if ((y & 63) == 63) sdram_seek(L2_BASE + ((dword)(y+1) << 8));
                continue;
            }
            if (!transfer(L2_BASE + ((dword)y << 8),p,checking)) return 0;
        }
    }
    if (screens & SCREEN_ULA) {
        sdram_seek(SCREEN_BASE);
        for (byte i = 0; i < 27; ++i) {
            byte *p = read_block();
            if (!p || !transfer(SCREEN_BASE + ((dword)i << 8),p,checking)) return 0;
        }
    }
    return 1;
}

static byte load_payload(byte checking) {
    failure = checking ? "E15 Verify read failed" : "E14 NEX data read failed";
    if (!file_open(&file) || file_next() != 1 || memcmp(header,sector,sizeof header)) return 0;
    second_half = 0;
    if (!load_screens(checking)) return 0;
    byte done = 0;
    for (byte i = 0; i < 64; ++i) {
        byte bank = i < 8 ? order[i] : i;
        if (!header[18+bank]) continue;
        ++done;
        if (!screens) {
            line(17,GOLD,checking ? "Verifying bank" : "Loading bank");
            number(18,17,WHITE,done,10);
            text(21,17,DIM,"/");
            number(23,17,WHITE,header[9],10);
        }
        dword base = bank == 5 ? BANK5_TEMP : nex_bank_address(bank);
        sdram_seek(base);
        for (word offset = 0; offset < BANK_SIZE; offset += 256) {
            byte *p = read_block();
            if (!p || !transfer(base + offset,p,checking)) return 0;
        }
    }
    return 1;
}

/* The UI and guest both use bank 5. Replace the UI only after the final
 * progress update. An included RAM bank supersedes a loading screen. */
static byte finish_screen(void) {
    if (!header[18+5]) {
        if (!(screens & SCREEN_ULA)) memset((byte *)0x4000,0,8192);
        else memset((byte *)0x5b00,0,1280);
        return 1;
    }
    for (word offset = 0; offset < BANK_SIZE; offset += 256) {
        sdram_seek(BANK5_TEMP + offset);
        sdram_read_bytes(sector,256);
        sdram_seek(SCREEN_BASE + offset);
        sdram_write_bytes(sector,256);
        if (verify) {
            sdram_seek(SCREEN_BASE + offset);
            if (!transfer(SCREEN_BASE + offset,sector,1)) return 0;
        }
    }
    return 1;
}

/* The snapshot overlay drops on the operand fetch at 00FD. Keep 7FFD
 * and the optional Layer 2 writes inside that overlay, before JP entry. */
static void start_stub(void) {
    static const byte start[] = {
        0xf3, 0xed,0x56,                 /* DI / IM 1 */
        0x3e,0, 0xd3,0xfe,              /* border */
        0x01,0xfd,0x7f, 0x3e,0, 0xed,0x79,
        0x31,0,0,                       /* LD SP,nn */
        0xfd,0x21,0x3a,0x5c             /* IY for the 48K ROM interrupt handler */
    };
    static const byte layer2[] = {
        0x01,0x3b,0x24, 0x3e,0x12, 0xed,0x79,
        0x04, 0x3e,9, 0xed,0x79,        /* NextReg 12h = 9 */
        0x06,0x12, 0x3e,2, 0xed,0x79    /* OUT (123Bh),2 */
    };
    memset(buffer,0,sizeof buffer);
    memcpy(buffer,start,sizeof start);
    buffer[4] = header[11] & 7;
    buffer[11] = 16 | header[139];
    memcpy(buffer+15,header+12,2);
    if (screens & SCREEN_L2) memcpy(buffer+sizeof start,layer2,sizeof layer2);
    /* Skip unused overlay bytes before the fixed exit fetch. */
    buffer[0x30] = 0xc3;
    buffer[0x31] = 0xfa;
    buffer[0xfb] = 0xc3;
    memcpy(buffer+0xfc,header+14,2);
    sdram_seek(0x04a000UL);
    sdram_write_bytes(buffer,sizeof buffer);
}

/* stage.c links this hook instead of the SNA/Z80 decoder for this app. */
byte snap_stage(const File *f, byte z80, byte allow128, byte plus2) {
    (void)f;
    (void)z80;
    (void)plus2;
    if (!allow128) return SNAP_ERR_PROFILE;
    if (!load_payload(0) || (verify && !load_payload(1)) || !finish_screen())
        return SNAP_ERR_READ;
    start_stub();
    /* is_snap has already been latched. Keep recovery from opening a NEX
     * as a classic SNA after Ctrl+F12. */
    machine.media_kind = MEDIA_NONE;
    return SNAP_OK;
}

#define ROWS 14
#define DEPTH 32

typedef struct {
    dword cluster;
    word selected;
    char name[13];
} Folder;

static Folder path[DEPTH];
static File page[ROWS];
static byte depth;
static word total;

/* Keep one sorted page in RAM. Find its neighbours by name so the
 * directory can exceed the menu's 64-entry cache. */
static int compare(const File *a, const File *b) {
    if (a->dir != b->dir) return a->dir ? -1 : 1;
    return strcmp(a->name, b->name);
}

static byte read_page(word top) {
    File item, after;
    word skipped = 0;
    byte n, status;
    do {
        n = 0;
        total = 0;
        if (!dir_open(path[depth].cluster)) return 0;
        while ((status = dir_next(&item)) == 1) {
            char *ext = strchr(item.name, '.');
            byte pos;
            if (!item.dir && (!ext || strcmp(ext, ".NEX"))) continue;
            ++total;
            if (skipped && compare(&item, &after) <= 0) continue;
            pos = n;
            while (pos && compare(&item, &page[pos-1]) < 0) {
                if (pos < ROWS) page[pos] = page[pos-1];
                --pos;
            }
            if (pos < ROWS) page[pos] = item;
            if (n < ROWS) ++n;
        }
        if (status == 2) return 0;
        if (skipped == top || n < ROWS) break;
        after = page[ROWS-1];
        skipped += ROWS;
    } while (skipped <= top);
    return 1;
}

static void draw_page(word top) {
    byte row;
    title(APP_TITLE);
    text(1,3,ICE,depth ? path[depth].name : "/");
    number(19,3,GOLD,total ? top / ROWS + 1 : 0,10);
    text(24,3,DIM,"/");
    number(26,3,GOLD,(total + 13UL) / ROWS,10);
    for (row = 0; row < ROWS && top + row < total; ++row) {
        File *item = &page[row];
        text(2,5+row,item->dir ? ICE : WHITE,item->name);
        if (item->dir) text(23,5+row,MINT,"<DIR>");
        else {
            number(19,5+row,DIM,item->size >> 10,10);
            text(26,5+row,DIM,"KiB");
        }
    }
    if (!total) line(8,GOLD,"No folders or NEX files");
    line(20,DIM,"Left/right page   Esc up");
    footer(depth ? "Enter select   Esc parent" : "Enter select   Esc menu");
}

/* Warm return only. Reopen every directory by short name, so a changed
 * card can never redirect an old cluster number into an unrelated file. */
typedef struct {
    dword magic;
    byte depth, verify;
    char names[DEPTH][13];
    word crc;
} Bookmark;
static Bookmark saved;

static void remember(void) {
    saved.magic = 0x3158454eUL;
    saved.depth = depth;
    saved.verify = verify;
    for (byte d = 0; d < depth; ++d) strcpy(saved.names[d],path[d+1].name);
    strcpy(saved.names[depth],file.name);
    saved.crc = crc16_ccitt((byte *)&saved,sizeof saved - 2);
    sdram_seek(STATE_BASE);
    sdram_write_bytes((byte *)&saved,sizeof saved);
}

static void restore(void) {
    sdram_seek(STATE_BASE);
    sdram_read_bytes((byte *)&saved,sizeof saved);
    if (saved.magic != 0x3158454eUL || saved.depth >= DEPTH ||
        saved.crc != crc16_ccitt((byte *)&saved,sizeof saved - 2)) return;
    verify = saved.verify;
    for (;;) {
        File item;
        byte found = 0;
        word index = 0;
        if (!dir_open(path[depth].cluster)) return;
        while (dir_next(&item) == 1) {
            char *ext = strchr(item.name,'.');
            if (!item.dir && (!ext || strcmp(ext,".NEX"))) continue;
            byte folder = depth < saved.depth;
            int cmp = item.dir != folder ? (item.dir ? -1 : 1) :
                      strcmp(item.name,saved.names[depth]);
            if (cmp < 0) ++index;
            if (!cmp) {
                file = item;
                found = 1;
            }
        }
        if (!found) return;
        path[depth].selected = index;
        if (depth == saved.depth) return;
        ++depth;
        path[depth].cluster = file.cluster;
        strcpy(path[depth].name,file.name);
    }
}

static void launch(void) {
    title(APP_TITLE);
    line(3,GOLD,file.name);
    const char *problem = inspect_file();
    if (problem) {
        notice(problem);
        return;
    }
    byte confirmed = confirm_launch();
    remember();
    if (!confirmed) return;
    state_defaults(&machine, PROFILE_128K);
    scan_default_roms(&machine);
    if (!rom_required_ready(&machine, 0)) {
        notice("Need /ROMS/128.ROM (32K)");
        return;
    }
    machine.media_kind = MEDIA_SNA;
    machine.media_file = file;
    line(17,GOLD,"Preparing 128K ROM...");
    line(19,ICE,verify ? "SDRAM verification on" : "SDRAM verification off");
    footer("Loading NEX...");
    failure = 0;
    mismatch = 0xffffffffUL;
    byte result = stage_and_commit(&machine,0);
    title("NEX launch failed");
    line(3,WHITE,file.name);
    if (mismatch != 0xffffffffUL) {
        line(7,ICE,"SDRAM hex");
        number(18,7,GOLD,mismatch,16);
        line(9,ICE,"Expected");
        number(18,9,WHITE,want,16);
        line(11,ICE,"Read");
        number(18,11,RED,got,16);
    }
    if (failure) notice(failure);
    else if (result == STAGE_ERR_ROM_READ) notice("E16 128K ROM read failed");
    else {
        line(14,ICE,"Stage / boot error");
        number(22,14,RED,result,10);
        number(26,14,RED,last_boot_error,10);
        notice("E17 Launch rejected");
    }
}

void main(void) {
    depth = 0;
    memset(path,0,sizeof path);
    if (!sd_remount_fat()) { notice("SD mount failed"); return; }
    restore();
    for (;;) {
        Folder *folder = &path[depth];
        word top = folder->selected / ROWS * ROWS;
        if (!read_page(top)) { notice("Directory read failed"); return; }
        draw_page(top);
        for (;;) {
            word sel = folder->selected;
            byte row = 5 + sel - top;
            byte k;
            if (total) paint(1,row,30,SELECT);
            k = key();
            if (total) {
                paint(1,row,30,page[sel-top].dir ? ICE : WHITE);
                paint(19,row,11,page[sel-top].dir ? MINT : DIM);
            }
            if (k == BACK) {
                if (!depth) return;
                --depth;
                break;
            }
            if (!total) continue;
            if (k == DOWN) sel = sel+1 == total ? 0 : sel+1;
            if (k == UP) sel = sel ? sel-1 : total-1;
            if (k == LEFT && top) sel = top-ROWS;
            if (k == RIGHT && top+ROWS < total) sel = top+ROWS;
            if (k == OK) {
                file = page[sel-top];
                if (!file.dir) launch();
                else if (depth+1 >= DEPTH) notice("Folder depth limit");
                else {
                    ++depth;
                    path[depth].cluster = file.cluster;
                    path[depth].selected = 0;
                    strcpy(path[depth].name,file.name);
                }
                break;
            }
            folder->selected = sel;
            if (sel < top || sel >= top+ROWS) break;
        }
    }
}
