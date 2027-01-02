#ifndef MENU_UI_H
#define MENU_UI_H
#include <stdint.h>

typedef uint8_t byte;
typedef uint16_t word;
typedef uint32_t dword;

enum { UP = 1, DOWN, LEFT, RIGHT, OK, BACK, DEL, F8_KEY };
#define CHOOSE_BACK 255
#define CHOOSE_F8   254
enum { WHITE = 71, ICE = 69, GOLD = 70, MINT = 68, RED = 66,
       SELECT = 104, NAVY = 79, DIM = 7 };

void title(const char *name);
void text(byte x, byte y, byte color, const char *s);
void line(byte y, byte color, const char *s);
void number(byte x, byte y, byte color, dword n, byte base);
void paint(byte x, byte y, byte count, byte color);
void footer(const char *hint);
void notice(const char *message);
byte key(void);
byte key_menu(void);
byte choose(byte top, byte count, byte selected);
void wait_release(void);
void clear_f8_latch(void);
byte read_joysticks(void);
void tools(void);
void input_test(void);
void video_test(void);
void sound_test(void);
void recovery(void);
void about_credits(const char *menu_ver);

__sfr __at (0xe0) keys0;
__sfr __at (0xe1) keys1;
__sfr __at (0xe2) keys2;
__sfr __at (0xe3) keys3;
__sfr __at (0xe4) keys4;
__sfr __at (0xe5) keys5;
__sfr __at (0xe6) keys6;
__sfr __at (0xe7) keys7;
__sfr __at (0xe8) stick1;
__sfr __at (0xe9) stick2;
__sfr __at (0xf0) control;
__sfr __at (0xf6) snap_stat_ui;
#endif
