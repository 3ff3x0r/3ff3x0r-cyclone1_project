/* Standalone on-SD ESP8266 Wi-Fi & Terminal utility (/APPS/WIFICFG.BIN).
 *
 * Loaded at 0x6000 by MENU.BIN's run_sd_app() trampoline while boot_overlay=1.
 * Talks to the onboard TRHMSX J2 ESP-01 header via ZX Spectrum Next UART ports:
 *   133Bh: Read = status (bit0 RX avail, bit1 TX busy, bit2 RX full, bit3 FE, bit4 TX empty)
 *          Write = TX byte
 *   143Bh: Read = pop RX byte from 512-byte M4K FIFO
 *          Write = 14-bit prescaler (bit7=0 low 7 bits, bit7=1 high 7 bits)
 *   153Bh: Read = 0x00 (UART 0 / ESP8266, 8N1)
 *
 * Works with both Espressif AT firmware and Zimodem firmware.
 */
#include <stdint.h>
#include <string.h>
#include "ui.h"

/* 16-bit I/O port helpers for Next UART (133Bh / 143Bh) */
static uint8_t uart_status(void) __naked {
    __asm
        ld bc, #0x133b
        in a, (c)
        ret
    __endasm;
}

static uint8_t uart_rx_raw(void) __naked {
    __asm
        ld bc, #0x143b
        in a, (c)
        ret
    __endasm;
}

static uint8_t uart_tx_val;
static void uart_tx_raw(void) __naked {
    __asm
        ld bc, #0x133b
        ld a, (_uart_tx_val)
        out (c), a
        ret
    __endasm;
}

static void uart_presc_raw(void) __naked {
    __asm
        ld bc, #0x143b
        ld a, (_uart_tx_val)
        out (c), a
        ret
    __endasm;
}

static void uart_set_prescaler(uint16_t p) {
    uart_tx_val = (uint8_t)(p & 0x7fu);
    uart_presc_raw();
    uart_tx_val = (uint8_t)(0x80u | ((p >> 7) & 0x7fu));
    uart_presc_raw();
}

static void uart_putc(uint8_t c) {
    while (uart_status() & 0x02u) {}
    uart_tx_val = c;
    uart_tx_raw();
}

static void uart_puts(const char *s) {
    while (*s) uart_putc((uint8_t)*s++);
}

static void uart_flush_rx(void) {
    while (uart_status() & 0x01u) {
        (void)uart_rx_raw();
    }
}

/* Baud table for 28.63636 MHz UART base clock (85.90908 MHz / 3) */
static const uint16_t baud_presc[7] = { 249u, 124u, 33u, 497u, 746u, 1491u, 2983u };
static const char *const baud_names[7] = {
    "115200", "230400", "859372 (UNAPI)", "57600", "38400", "19200", "9600"
};
static uint8_t baud_idx = 0;

/* Log window: 12 lines x 28 chars (rows 5..16, cols 2..29) */
#define LOG_ROWS 12u
#define LOG_COLS 28u
static char log_lines[LOG_ROWS][LOG_COLS + 1u];
static uint8_t log_row;
static uint8_t log_col;

static void log_clear(void) {
    memset(log_lines, 0, sizeof log_lines);
    log_row = 0;
    log_col = 0;
}

static void log_redraw(void) {
    for (uint8_t r = 0; r < LOG_ROWS; ++r) {
        line((byte)(5 + r), WHITE, log_lines[r]);
    }
}

static void log_newline(void) {
    log_col = 0;
    if (log_row + 1u < LOG_ROWS) {
        ++log_row;
    } else {
        for (uint8_t r = 0; r + 1u < LOG_ROWS; ++r) {
            memcpy(log_lines[r], log_lines[r + 1u], LOG_COLS + 1u);
        }
        memset(log_lines[LOG_ROWS - 1u], 0, LOG_COLS + 1u);
    }
}

static void log_append_char(uint8_t c) {
    static const char hex[] = "0123456789ABCDEF";
    if (c == '\r') return;
    if (c == '\n') {
        log_newline();
        return;
    }
    if (c < 32u || c > 126u) {
        if (log_col + 3u > LOG_COLS) log_newline();
        log_lines[log_row][log_col++] = '<';
        log_lines[log_row][log_col++] = hex[c >> 4];
        log_lines[log_row][log_col++] = hex[c & 0x0fu];
        log_lines[log_row][log_col] = 0;
        return;
    }
    if (log_col >= LOG_COLS) log_newline();
    log_lines[log_row][log_col++] = (char)c;
    log_lines[log_row][log_col] = 0;
}

static void log_append_str(const char *s) {
    while (*s) log_append_char((uint8_t)*s++);
}

static uint16_t collect_response(uint16_t max_idle_loops) {
    uint16_t got = 0;
    uint16_t idle = 0;
    while (idle < max_idle_loops) {
        if (uart_status() & 0x01u) {
            uint8_t c = uart_rx_raw();
            log_append_char(c);
            ++got;
            idle = 0;
        } else {
            ++idle;
        }
    }
    return got;
}

static void run_at_cmd(const char *heading, const char *cmd, uint16_t wait_loops) {
    title(heading);
    text(2, 3, ICE, "Baud:");
    text(8, 3, GOLD, baud_names[baud_idx]);
    text(16, 3, DIM, "J2 ESP-01");
    log_clear();
    log_append_str("> ");
    log_append_str(cmd);
    log_newline();
    log_redraw();
    footer("Waiting for ESP-01...");

    uart_flush_rx();
    uart_puts(cmd);
    uart_puts("\r\n");

    uint16_t n = collect_response(wait_loops);
    if (!n) {
        log_append_str("(No reply - check J2/baud)");
        log_newline();
    }
    log_redraw();
    footer("Press any key");
    key();
}

/* Full ASCII text key reader: unshifted = lowercase, Caps Shift = UPPERCASE,
 * Sym Shift = standard Spectrum punctuation/symbols (for Wi-Fi SSID/password). */
static byte poll_text_key(void) {
    static const char lower_map[41] = "_zxcvasdfgqwert1234509876poiuy\005lkjh _mnb";
    static const char upper_map[41] = "_ZXCVASDFGQWERT1234509876POIUY\005LKJH _MNB";
    static const char sym_map[41]   = "_:?/^~|\\{}<=><>!@#$%_)(&'\" ;\"[\005=+-^ _.,*";
    byte rows[8];
    rows[0] = keys0; rows[1] = keys1; rows[2] = keys2; rows[3] = keys3;
    rows[4] = keys4; rows[5] = keys5; rows[6] = keys6; rows[7] = keys7;
    byte caps = rows[0] & 1u;
    byte sym  = rows[7] & 2u;
    if (caps && (rows[7] & 1u)) return BACK;
    if (caps && (rows[4] & 1u)) return DEL;
    if (rows[6] & 1u) return OK;
    rows[0] &= 30u;
    rows[7] &= 29u;
    for (byte r = 0; r < 8u; ++r) {
        if (!rows[r]) continue;
        for (byte b = 0; b < 5u; ++b) {
            if (rows[r] & (1u << b)) {
                byte idx = (byte)(r * 5u + b);
                if (sym) {
                    if (idx == 15u) return '!';
                    if (idx == 16u) return '@';
                    if (idx == 17u) return '#';
                    if (idx == 18u) return '$';
                    if (idx == 19u) return '%';
                    if (idx == 20u) return '_';
                    if (idx == 21u) return ')';
                    if (idx == 22u) return '(';
                    if (idx == 23u) return '\'';
                    if (idx == 24u) return '&';
                    if (idx == 25u) return '"';
                    if (idx == 26u) return ';';
                    if (idx == 27u) return ':';
                    if (idx == 31u) return '=';
                    if (idx == 32u) return '+';
                    if (idx == 33u) return '-';
                    if (idx == 37u) return '.';
                    if (idx == 38u) return ',';
                    if (idx == 39u) return '*';
                    if (idx == 4u)  return '/';
                    if (idx == 2u)  return '?';
                    return sym_map[idx];
                }
                return (byte)(caps ? upper_map[idx] : lower_map[idx]);
            }
        }
    }
    return 0;
}

static byte read_text_key(void) {
    byte k;
    while (poll_text_key()) {}
    for (volatile word d = 0; d < 1800u; ++d) {}
    do { k = poll_text_key(); } while (!k);
    for (volatile word d = 0; d < 1800u; ++d) {}
    return k;
}

static uint8_t prompt_text(const char *heading, const char *label, char *buf, uint8_t max_len) {
    uint8_t len = (uint8_t)strlen(buf);
    for (;;) {
        title(heading);
        text(2, 4, ICE, label);
        line(6, SELECT, buf);
        text(2, 9, DIM, "a-z, Shift=A-Z, Sym=punct");
        text(2, 10, DIM, "Del erase, Enter OK, Esc");
        text(2, 12, GOLD, "Note: ESP-01 is 2.4 GHz only");
        footer("Enter OK   Esc cancel");

        byte k = read_text_key();
        if (k == BACK) return 0;
        if (k == OK) {
            buf[len] = 0;
            return 1;
        }
        if (k == DEL) {
            if (len > 0) buf[--len] = 0;
        } else if (k >= 32u && k <= 126u && len < max_len) {
            buf[len++] = (char)k;
            buf[len] = 0;
        }
    }
}

static void join_wifi_at(void) {
    static char ssid[25];
    static char pass[25];
    if (!prompt_text("Join Wi-Fi (AT)", "Enter Wi-Fi SSID:", ssid, 24u)) return;
    if (!ssid[0]) return;
    if (!prompt_text("Join Wi-Fi (AT)", "Enter Wi-Fi password:", pass, 24u)) return;

    title("Joining Wi-Fi...");
    log_clear();
    log_append_str("> AT+CWMODE=1");
    log_newline();
    log_redraw();
    footer("Connecting (up to 10s)...");

    uart_flush_rx();
    uart_puts("AT+CWMODE=1\r\n");
    collect_response(15000u);

    log_append_str("> AT+CWJAP=\"");
    log_append_str(ssid);
    log_append_str("\",...");
    log_newline();
    log_redraw();

    uart_puts("AT+CWJAP=\"");
    uart_puts(ssid);
    uart_puts("\",\"");
    uart_puts(pass);
    uart_puts("\"\r\n");
    collect_response(65000u);
    collect_response(65000u);

    log_redraw();
    footer("Press any key");
    key();
}

static void mini_terminal(void) {
    char cmd[27];
    uint8_t len = 0;
    cmd[0] = 0;
    log_clear();
    title("ESP-01 Mini Terminal");
    text(2, 3, ICE, "Baud:");
    text(8, 3, GOLD, baud_names[baud_idx]);
    text(16, 3, DIM, "AT / Zimodem");
    log_append_str("Type cmd + Enter. Esc exit");
    log_newline();
    log_redraw();
    line(19, SELECT, "> ");
    footer("Enter send   Esc back");

    wait_release();
    for (;;) {
        /* Drain incoming UART RX FIFO continuously */
        uint8_t dirty = 0;
        while (uart_status() & 0x01u) {
            log_append_char(uart_rx_raw());
            dirty = 1;
        }
        if (dirty) log_redraw();

        /* Non-blocking keyboard poll (check if any key pressed via keys0..7) */
        if (poll_text_key() != 0) {
            byte k = read_text_key();
            if (k == BACK) return;
            if (k == OK) {
                log_append_str("> ");
                log_append_str(cmd);
                log_newline();
                log_redraw();
                uart_puts(cmd);
                uart_puts("\r\n");
                len = 0;
                cmd[0] = 0;
                line(19, SELECT, "> ");
            } else if (k == DEL) {
                if (len > 0) {
                    cmd[--len] = 0;
                    line(19, SELECT, "> ");
                    text(4, 19, SELECT, cmd);
                }
            } else if (k >= 32u && k <= 126u && len < 26u) {
                cmd[len++] = (char)k;
                cmd[len] = 0;
                line(19, SELECT, "> ");
                text(4, 19, SELECT, cmd);
            }
        }
    }
}

static void probe_msx_unapi(void) {
    uint16_t n;
    title("Probe MSX-UNAPI ESP-01");
    text(2, 3, ICE, "Baud: 859372 (presc 33)");
    text(2, 4, DIM, "Sending '?' (query) + 'g'");
    log_clear();
    log_redraw();
    footer("Probing MSX-UNAPI...");

    uart_set_prescaler(33u); /* 28.63636 MHz / 33 = 867.8k (~0.97% of 859372) */
    uart_flush_rx();
    log_append_str("> '?' (QUERY): ");
    uart_putc('?');
    n = collect_response(25000u);
    if (!n) {
        /* Fallback: some older MSX-UNAPI builds use 115200 */
        uart_set_prescaler(249u);
        uart_flush_rx();
        log_append_str("none@859k");
        log_newline();
        log_append_str("> '?' @115200: ");
        uart_putc('?');
        n = collect_response(25000u);
    }
    if (n) {
        log_newline();
        log_append_str("> 'g' (AP/SSID): ");
        uart_putc('g');
        collect_response(35000u);
        log_newline();
        log_append_str("> 'V' (VER): ");
        uart_putc('V');
        collect_response(35000u);
    } else {
        log_append_str("(No reply)");
    }
    log_newline();
    log_redraw();
    uart_set_prescaler(baud_presc[baud_idx]);
    footer("Press any key");
    key();
}

void main(void) {
    uint8_t sel = 0;
    uart_set_prescaler(baud_presc[baud_idx]);

    for (;;) {
        title("ESP8266 Wi-Fi Utility");
        text(2, 3, ICE, "TRHMSX J2 (Next 133B-153Bh)");

        text(2, 5, WHITE, "Baud rate");
        text(16, 5, GOLD, baud_names[baud_idx]);

        text(2, 6, WHITE, "Probe MSX-UNAPI (859k)");
        text(2, 7, WHITE, "Probe AT / Zimodem");
        text(2, 8, WHITE, "Firmware info (AT+GMR)");
        text(2, 9, WHITE, "Wi-Fi IP (AT+CIFSR)");
        text(2, 10, WHITE, "Zimodem info (ATI)");
        text(2, 11, WHITE, "Join Wi-Fi (AT+CWJAP)");
        text(2, 12, WHITE, "Mini AT/BBS terminal");
        text(2, 13, WHITE, "Return to Menu");

        text(2, 16, DIM, "Guest BBS apps (NXTel,");
        text(2, 17, DIM, "SpecTerm, BobsTerm) use");
        text(2, 18, DIM, "Next UART 133B-153Bh.");
        footer("Enter select   Esc -> Menu");

        sel = choose(5, 9, sel);
        if (sel == CHOOSE_BACK || sel == 8) return;
        if (sel == CHOOSE_F8) continue;

        if (sel == 0) {
            baud_idx = (uint8_t)((baud_idx + 1u) % 7u);
            uart_set_prescaler(baud_presc[baud_idx]);
        } else if (sel == 1) {
            probe_msx_unapi();
        } else if (sel == 2) {
            run_at_cmd("Probe ESP-01", "AT", 25000u);
        } else if (sel == 3) {
            run_at_cmd("ESP-01 Firmware", "AT+GMR", 35000u);
        } else if (sel == 4) {
            run_at_cmd("Wi-Fi IP Address", "AT+CIFSR", 35000u);
        } else if (sel == 5) {
            run_at_cmd("Zimodem Info", "ATI", 35000u);
        } else if (sel == 6) {
            join_wifi_at();
        } else if (sel == 7) {
            mini_terminal();
        }
    }
}
