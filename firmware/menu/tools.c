#include "ui.h"
#include "stage.h"
#include <string.h>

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
                for (volatile byte delay = tone ? 15 : 30; delay; --delay) {}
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

void about_credits(const char *menu_ver) {
    uint8_t cmaj, cmin, cpat;
    char hash[8];
    read_core_version(&cmaj, &cmin, &cpat);
    read_core_git_hash(hash);

    title("About & credits");
    text(2, 3, ICE, "TRHMSX v1.51 / EP1C12Q240C8");

    text(2, 5, WHITE, "Core:");
    text(8, 5, MINT, "v");
    number(9, 5, MINT, cmaj, 10);
    text(10, 5, MINT, ".");
    number(11, 5, MINT, cmin, 10);
    text(12, 5, MINT, ".");
    number(13, 5, MINT, cpat, 10);
    text(15, 5, GOLD, "(");
    text(16, 5, GOLD, hash);
    text(23, 5, GOLD, ")");

    text(2, 6, WHITE, "Menu:");
    text(8, 6, MINT, menu_ver);

    text(2, 8, GOLD, "Thanks & upstream credits:");
    text(2, 10, WHITE, "Fabio Belavenuto (TBBlue/Next)");
    text(2, 11, WHITE, "Victor Trucco (TBBlue/Next)");
    text(2, 12, WHITE, "Daniel Wallner (T80 CPU)");
    text(2, 13, WHITE, "Sorgelig & MikeJ (MiST ZX)");
    text(2, 14, WHITE, "Cristiano Goncalves (TRHMSX)");
    text(2, 15, WHITE, "KdL & K. Tsujikawa (OCM-PLD)");
    text(2, 16, WHITE, "Rodolfo Guerra (TK90X)");
    text(2, 18, DIM, "Open-source FPGA community");

    footer("Press any key");
    key();
}
