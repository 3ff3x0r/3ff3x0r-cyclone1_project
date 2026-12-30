#include "ui.h"
#include <string.h>

static void signed_number(byte x, byte y, int32_t value) {
    if (value < 0) {
        text(x++, y, WHITE, "-");
        value = -value;
    }
    number(x, y, WHITE, value, 10);
}

// Values fit in one Z80 word. Negative results display in two's complement.
void calculator(void) {
    int32_t a = 0, b = 0;
    byte fresh = 1;
    char op[] = " ";
    byte base = 10;
    title("Calculator");
    text(2, 4, ICE, "DEC");
    text(2, 6, ICE, "HEX");
    text(2, 8, ICE, "BIN");
    text(2, 14, WHITE, "0-9 A-F     Type digits");
    text(2, 15, WHITE, "H           Cycle input base");
    text(2, 16, WHITE, "X or *      Multiply");
    text(2, 17, WHITE, "/           Integer divide");
    text(2, 18, WHITE, "R           Clear");
    footer("Enter result   Esc back");
    for (;;) {
        for (byte i = 4; i <= 8; i += 2) {
            paint(1, i, 5, i == (base == 10 ? 4 : base == 16 ? 6 : 8) ? SELECT : ICE);
            text(8, i, WHITE, "                 ");
        }
        signed_number(8, 4, b);
        number(8, 6, WHITE, (word)b, 16);
        number(8, 8, WHITE, (word)b, 2);
        line(11, GOLD, "");
        if (*op != ' ') {
            signed_number(2, 11, a);
            text(10, 11, GOLD, op);
        }
        byte k = key();
        line(20, RED, "");
        if (k == BACK) return;
        if (k == 'H') {
            base = base == 10 ? 16 : base == 16 ? 2 : 10;
        } else if (k == 'R') {
            a = b = 0;
            *op = ' ';
            fresh = 1;
        } else if (k == DEL) {
            b /= base;
            fresh = 0;
        } else if (k == '+' || k == '-' || k == '/' || k == 'X' || k == '*' || k == OK) {
            if (*op != ' ' && !fresh) {
                if (*op == '/' && !b) {
                    notice("Division by zero");
                    continue;
                }
                int32_t result;
                if (*op == '+') result = a + b;
                else if (*op == '-') result = a - b;
                else if (*op == '/') result = a / b;
                else result = (dword)a * (dword)b;
                if (result < -32768L || result > 65535L) {
                    notice("Outside -32768 to 65535");
                    continue;
                }
                b = result;
            }
            a = b;
            *op = k == OK ? ' ' : k == 'X' ? '*' : k;
            fresh = 1;
        } else {
            byte digit;
            if (k >= '0' && k <= '9') digit = k - '0';
            else if (k >= 'A' && k <= 'F') digit = k - 'A' + 10;
            else continue;
            if (digit >= base) continue;
            int32_t value = (fresh ? 0 : b) * base + digit;
            if (value <= 65535L && value >= -32768L) {
                b = value;
                fresh = 0;
            }
        }
    }
}

void input_test(void) {
    title("Input monitor");
    text(2, 3, ICE, "Spectrum keyboard matrix");
    const char *labels[] = {"^ Z X C V", "A S D F G", "Q W E R T", "1 2 3 4 5",
                            "0 9 8 7 6", "P O I U Y", "# L K J H", "_ $ M N B"};
    for (byte i = 0; i < 8; ++i) text(11, 5 + i, WHITE, labels[i]);
    text(2, 14, DIM, "^ Caps  $ Sym  # Enter  _ Sp");
    text(2, 17, WHITE, "Joy 1    U D L R A B");
    text(2, 18, WHITE, "Joy 2    U D L R A B");
    footer("Esc or both buttons to exit");
    wait_release();
    for (;;) {
        byte rows[] = {keys0,keys1,keys2,keys3,keys4,keys5,keys6,keys7,stick1,stick2};
        if ((rows[0] & rows[7] & 1) || (rows[8] & 48) == 48 || (rows[9] & 48) == 48) return;
        for (byte i = 0; i < 10; ++i)
            for (byte j = 0; j < (i < 8 ? 5 : 6); ++j)
                paint(11 + 2 * j, i < 8 ? 5 + i : 9 + i, 1, rows[i] & (1 << j) ? SELECT : WHITE);
    }
}

void video_test(void) {
    title("VGA / TK90X 60 Hz");
    const byte bars[] = {7, 6, 5, 4, 3, 2, 1, 0};
    for (byte i = 0; i < 8; ++i)
        for (byte y = 4; y < 16; ++y)
            paint(4 * i, y, 4, bars[i] * 8 + (y < 10 ? 64 : 0));
    for (byte y = 17; y < 20; ++y)
        for (byte i = 0; i < 32; ++i) paint(i, y, 1, (i + y) & 1 ? 120 : 0);
    footer("Bright / normal   Any key");
    key();
}

void sound_test(void) {
    title("Speaker check");
    text(2, 5, WHITE, "J11 stereo output");
    text(2, 7, ICE, "Two tones on both channels");
    footer("Enter repeat   Esc back");
    do {
        for (byte tone = 0; tone < 2; ++tone) {
            for (word i = 0; i < 400; ++i) {
                control = i & 1;
                for (volatile byte delay = tone ? 10 : 20; delay; --delay) {}
            }
            control = 0;
        }
    } while (key() == OK);
}

void recovery(void) {
    title("Core recovery");
    text(2, 4, ICE, "TRHMSX v1.51 / EP1C12");
    text(2, 6, WHITE, "Use Quartus Programmer");
    text(2, 7, WHITE, "with a USB-Blaster on J8.");
    text(2, 9, GOLD, "Active Serial / EPCS4");
    text(2, 11, WHITE, "Restore the complete MSX");
    text(2, 12, WHITE, "OCM .POF including EPBIOS.");
    text(2, 14, WHITE, "Program and verify, then");
    text(2, 15, WHITE, "power cycle with the MSX SD.");
    text(2, 18, DIM, "NES image unverified");
    footer("Reference only   Any key");
    key();
}
