/* Stage 1. Everything here runs with the guest held in reset. */
#include <string.h>
#include "fat.h"

__sfr __at (0xda) boot_status;
__sfr __at (0xdd) diagnostic;
__sfr __at (0xe6) enter_row;
__sfr __at (0xe8) joy1;
__sfr __at (0xf0) control;

#define MENU ((uint8_t *)0x6000)

/* Page-aligned split lookup tables in stage-1 scratch RAM. */
static void crc_table(void) {
    for (uint16_t i = 0; i < 256; ++i) {
        uint16_t crc = i << 8;
        for (uint8_t bit = 8; bit; --bit)
            crc = (crc << 1) ^ ((crc & 0x8000) ? 0x1021 : 0);
        ((uint8_t *)0xf400)[i] = crc;
        ((uint8_t *)0xf500)[i] = crc >> 8;
    }
}

/* SDCC Z80 ABI v1: HL length (nonzero) to DE CRC16-CCITT.
 * Updating from the two lookup pages keeps boot time under control. */
static uint16_t menu_crc(uint16_t length) __naked {
    length;
    __asm
        push ix
        ld ix,#0x6000
        ld b,h
        ld c,l
        ld de,#0xffff
        ld h,#0xf4
    crc_loop:
        ld a,0(ix)
        inc ix
        xor d
        ld l,a
        inc h
        ld a,(hl)
        dec h
        xor e
        ld d,a
        ld e,(hl)
        dec bc
        ld a,b
        or c
        jr nz,crc_loop
        pop ix
        ret
    __endasm;
}

/* Boot text uses only uppercase letters, spaces and dots. */
static const uint8_t font[][7] = {
    {14,17,17,31,17,17,17}, {30,17,17,30,17,17,30}, {14,17,16,16,16,17,14},
    {30,17,17,17,17,17,30}, {31,16,16,30,16,16,31}, {31,16,16,30,16,16,16},
    {14,17,16,23,17,17,14}, {17,17,17,31,17,17,17}, {14,4,4,4,4,4,14},
    {7,2,2,2,2,18,12}, {17,18,20,24,20,18,17}, {16,16,16,16,16,16,31},
    {17,27,21,21,17,17,17}, {17,25,21,19,17,17,17}, {14,17,17,17,17,17,14},
    {30,17,17,30,16,16,16}, {14,17,17,17,21,18,13}, {30,17,17,30,20,18,17},
    {15,16,16,14,1,1,30}, {31,4,4,4,4,4,4}, {17,17,17,17,17,17,14},
    {17,17,17,17,17,10,4}, {17,17,17,21,21,21,10}, {17,17,10,4,10,17,17},
    {17,17,10,4,4,4,4}, {31,1,2,4,8,16,31}, {0,0,0,0,0,6,6}
};

static void print(uint8_t row, const char *s) {
    uint8_t *cell = (uint8_t *)0x4804 + row * 32;
    while (*s) {
        char c = *s++;
        if (c != ' ') {
            const uint8_t *src = font[c == '.' ? 26 : c - 'A'];
            uint8_t *p = cell;
            for (uint8_t y = 7; y; --y) {
                *p = *src++ << 2;
                p += 256;
            }
        }
        ++cell;
    }
}

static const char *const errors[] = {
    "CHECK FAT SD CARD", "MENU.BIN MISSING", "FILE READ ERROR",
    "BAD MENU.BIN SIZE", "MENU.BIN CRC ERROR"
};

static uint8_t menu_load(void) {
    File menu;
    uint8_t result;
    uint16_t remaining;
    uint8_t *dest = MENU;

    if (!mount() || !dir_open(0)) return 0xa1;
    do {
        result = dir_next(&menu);
        if (result != 1) return result ? 0xa3 : 0xa2;
    } while (menu.dir || strcmp(menu.name, "MENU.BIN"));

    if (menu.size < 3 || menu.size > 0x9000UL) return 0xa4;
    if (!file_open(&menu)) return 0xa3;
    remaining = (uint16_t)menu.size;
    while (remaining) {
        uint16_t len = remaining > 512 ? 512 : remaining;
        if (file_next() != 1) return 0xa3;
        memcpy(dest, sector, len);
        dest += len;
        remaining -= len;
    }

    dest -= 2;
    crc_table();
    return menu_crc(dest - MENU) == *(uint16_t *)dest ? 0 : 0xa5;
}

void main(void) {
    for (;;) {
        diagnostic = 0;
        memset((void *)0x5800, 0, 768);
        memset((void *)0x4000, 0, 6144);
        memset((void *)0x5800, 0x47, 768);
        memset((void *)0x5920, 0x4f, 32);
        print(1, "TRHMSX   SPECTRUM");
        print(3, "READING MENU.BIN");
        control = 2;
        uint8_t error = menu_load();
        if (!error) {
            __asm
                jp 0x6000
            __endasm;
        }
        for (uint8_t y = 0; y < 8; ++y)
            memset((void *)(0x4860 + (uint16_t)y * 256), 0, 32);
        print(3, errors[error - 0xa1]);
        print(5, "ENTER OR FIRE TO RETRY");
        diagnostic = error;
        while ((enter_row & 1) || (joy1 & 16)) {}
        while (!(enter_row & 1) && !(joy1 & 16)) {}
    }
}
