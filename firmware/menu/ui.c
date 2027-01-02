#include "ui.h"
#include <string.h>

// Five pixels per glyph, high contrast at a distance. Each column starts
// at bit 4. Glyphs are positioned in 8x8 cells to match Spectrum attributes.
static const byte font[][7] = {
    {0}, {4,4,4,4,4,0,4}, {10,10,10}, {10,31,10,10,31,10},
    {4,15,20,14,5,30,4}, {25,25,2,4,8,19,19}, {12,18,20,8,21,18,13}, {4,4,8},
    {2,4,8,8,8,4,2}, {8,4,2,2,2,4,8}, {0,4,21,14,21,4}, {0,4,4,31,4,4},
    {0,0,0,0,0,4,8}, {0,0,0,31}, {0,0,0,0,0,6,6}, {1,1,2,4,8,16,16},
    {14,17,19,21,25,17,14}, {4,12,4,4,4,4,14}, {14,17,1,6,8,16,31}, {30,1,1,14,1,1,30},
    {2,6,10,18,31,2,2}, {31,16,16,30,1,1,30}, {14,16,16,30,17,17,14}, {31,1,2,4,8,8,8},
    {14,17,17,14,17,17,14}, {14,17,17,15,1,1,14}, {0,6,6,0,6,6}, {0,6,6,0,6,4,8},
    {1,2,4,8,4,2,1}, {0,0,31,0,31}, {16,8,4,2,4,8,16}, {14,17,1,2,4,0,4},
    {14,17,23,21,23,16,14},
    {14,17,17,31,17,17,17}, {30,17,17,30,17,17,30}, {15,16,16,16,16,16,15},
    {30,17,17,17,17,17,30}, {31,16,16,30,16,16,31}, {31,16,16,30,16,16,16},
    {15,16,16,23,17,17,15}, {17,17,17,31,17,17,17}, {14,4,4,4,4,4,14},
    {7,2,2,2,2,18,12}, {17,18,20,24,20,18,17}, {16,16,16,16,16,16,31},
    {17,27,21,21,17,17,17}, {17,17,25,21,19,17,17}, {14,17,17,17,17,17,14},
    {30,17,17,30,16,16,16}, {14,17,17,17,21,18,13}, {30,17,17,30,20,18,17},
    {15,16,16,14,1,1,30}, {31,4,4,4,4,4,4}, {17,17,17,17,17,17,14},
    {17,17,17,17,17,10,4}, {17,17,17,21,21,21,10}, {17,17,10,4,10,17,17},
    {17,17,10,4,4,4,4}, {31,1,2,4,8,16,31}, {14,8,8,8,8,8,14},
    {16,16,8,4,2,1,1}, {14,2,2,2,2,2,14}, {4,10,17}, {0,0,0,0,0,0,31},
    {8,4,2}, {0,0,14,1,15,17,15}, {16,16,30,17,17,17,30}, {0,0,15,16,16,16,15},
    {1,1,15,17,17,17,15}, {0,0,14,17,31,16,15}, {6,9,8,28,8,8,8},
    {0,0,15,17,15,1,14}, {16,16,30,17,17,17,17}, {4,0,12,4,4,4,14},
    {2,0,6,2,2,18,12}, {16,16,18,20,24,20,18}, {12,4,4,4,4,4,14},
    {0,0,26,21,21,21,17}, {0,0,30,17,17,17,17}, {0,0,14,17,17,17,14},
    {0,0,30,17,30,16,16}, {0,0,15,17,15,1,1}, {0,0,22,25,16,16,16},
    {0,0,15,16,14,1,30}, {8,8,30,8,8,9,6}, {0,0,17,17,17,17,15},
    {0,0,17,17,17,10,4}, {0,0,17,17,21,21,10}, {0,0,17,10,4,10,17},
    {0,0,17,17,15,1,14}, {0,0,31,2,4,8,31}, {2,4,4,8,4,4,2},
    {4,4,4,4,4,4,4}, {8,4,4,2,4,4,8}, {0,0,8,21,2}
};

#define ATTR ((byte *)0x5800)

static byte *pixels(byte x, byte y) {
    return (byte *)(0x4000 + ((word)(y & 24) << 8) + ((y & 7) << 5) + x);
}

void paint(byte x, byte y, byte count, byte color) {
    memset(ATTR + y * 32u + x, color, count);
}

void text(byte x, byte y, byte color, const char *s) {
    byte *cell = pixels(x, y);
    byte *attr = ATTR + y * 32u + x;
    while (*s && x++ < 32) {
        byte c = *s++;
        const byte *src = font[c < 32 || c > 126 ? 31 : c - 32];
        byte *p = cell++;
        for (byte j = 0; j < 7; ++j) {
            *p = *src++ << 2;
            p += 256;
        }
        *p = 0;
        *attr++ = color;
    }
}

void line(byte y, byte color, const char *s) {
    byte *p = pixels(1, y);
    for (byte j = 0; j < 8; ++j) {
        memset(p, 0, 30);
        p += 256;
    }
    paint(1, y, 30, color);
    text(2, y, color, s);
}

void number(byte x, byte y, byte color, dword n, byte base) {
    char digits[33];
    byte i = 32;
    digits[i] = 0;
    do {
        digits[--i] = "0123456789ABCDEF"[n % base];
        n /= base;
    } while (n);
    text(x, y, color, digits + i);
}

void title(const char *name) {
    memset(ATTR, 0, 768);
    memset((byte *)0x4000, 0, 6144);
    paint(0, 1, 32, NAVY);
    text(2, 1, NAVY, name);
    // Diagonal red, gold, green and cyan ribbon on the title bar.
    const byte ribbon[] = {1, 2, 6, 4, 5, 1};
    for (byte i = 0; i < 5; ++i) {
        byte *p = pixels(26 + i, 1);
        for (byte j = 0; j < 8; ++j) {
            *p = 255 >> (7 - j);
            p += 256;
        }
        paint(26 + i, 1, 1, 64 + 8 * ribbon[i] + ribbon[i + 1]);
    }
}

void footer(const char *hint) {
    line(22, NAVY, hint);
}

byte read_joysticks(void) __naked {
    __asm
        in  a, (0xe8)
        ld  c, a
        in  a, (0xe9)
        or  c
        ret
    __endasm;
}

static void debounce_delay(void) {
    for (volatile word d = 0; d < 1800; ++d) {}
}

void clear_f8_latch(void) {
    snap_stat_ui = 0;
}

static byte pressed(void) {
    byte rows[8];
    if (control & 4) {
        snap_stat_ui = 0;
        return F8_KEY;
    }
    byte joy = read_joysticks();
    if (joy & 32) return BACK;
    if (joy & 16) return OK;
    if (joy & 1) return UP;
    if (joy & 2) return DOWN;
    if (joy & 4) return LEFT;
    if (joy & 8) return RIGHT;
    rows[0] = keys0;
    rows[1] = keys1;
    rows[2] = keys2;
    rows[3] = keys3;
    rows[4] = keys4;
    rows[5] = keys5;
    rows[6] = keys6;
    rows[7] = keys7;
    if (rows[0] & 1) {
        if (rows[7] & 1) return BACK;
        if (rows[4] & 1) return DEL;
        if (rows[3] & 16) return LEFT;
        if (rows[4] & 16) return DOWN;
        if (rows[4] & 8) return UP;
        if (rows[4] & 4) return RIGHT;
    }
    if (rows[7] & 2) {
        if (rows[6] & 4) return '+';
        if (rows[6] & 8) return '-';
        if (rows[7] & 16) return '*';
        if (rows[0] & 16) return '/';
        if (rows[6] & 2) return OK;
    }
    rows[0] &= 30;
    rows[7] &= 29;
    for (byte r = 0; r < 8; ++r)
        for (byte b = 0; b < 5; ++b)
            if (rows[r] & (1 << b))
                return "_ZXCVASDFGQWERT1234509876POIUY\005LKJH _MNB"[r * 5 + b];
    return 0;
}

static byte repeat_key = 0;
static byte repeat_active = 0;

void wait_release(void) {
    repeat_key = 0;
    repeat_active = 0;
    while (pressed()) {}
    debounce_delay();
}

byte key(void) {
    byte k;
    wait_release();
    do k = pressed(); while (!k);
    debounce_delay();
    return k;
}

static byte key_menu(void) {
    byte k;
    if (repeat_key == UP || repeat_key == DOWN) {
        word wait = repeat_active ? 3500u : 12000u;
        for (volatile word i = 0; i < wait; ++i) {
            k = pressed();
            if (k != repeat_key) {
                repeat_key = 0;
                repeat_active = 0;
                if (k) {
                    debounce_delay();
                    if (k == UP || k == DOWN) repeat_key = k;
                    return k;
                }
                break;
            }
        }
        if (repeat_key) {
            repeat_active = 1;
            return repeat_key;
        }
    }
    k = key();
    if (k == UP || k == DOWN) {
        repeat_key = k;
        repeat_active = 0;
    } else {
        repeat_key = 0;
        repeat_active = 0;
    }
    return k;
}

byte choose(byte top, byte count, byte selected) {
    for (;;) {
        paint(1, top + selected, 30, SELECT);
        byte k = key_menu();
        if (k == F8_KEY) {
            repeat_key = 0;
            repeat_active = 0;
            return CHOOSE_F8;
        }
        if (k == OK || k == RIGHT) {
            repeat_key = 0;
            repeat_active = 0;
            return selected;
        }
        if (k == BACK || k == LEFT) {
            repeat_key = 0;
            repeat_active = 0;
            return CHOOSE_BACK;
        }
        paint(1, top + selected, 30, WHITE);
        if (k == UP) selected = selected ? selected - 1 : count - 1;
        if (k == DOWN) selected = selected + 1 == count ? 0 : selected + 1;
    }
}

void notice(const char *message) {
    line(20, GOLD, message);
    footer("Press any key");
    key();
}
