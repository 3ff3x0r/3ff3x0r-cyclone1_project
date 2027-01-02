/* End-to-end Z80 runner for stage-1 (boot.hex) + stage-2 (MENU.BIN).
 * Models the boot bus, 4 MiB SDRAM + DMA (D6h-D9h), boot_loader_regs
 * (DAh-F0h), raw SPI SD card (F2h-F3h), and boot_orchestrator validation. */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "z80.h"
#include "../sd_spi_model.h"

#define SDRAM_BYTES 0x400000u

static uint8_t rom[4096];
static uint8_t sdram[SDRAM_BYTES];
static FILE *card;
static SdSpiModel sd;
static unsigned sd_remounts;

/* Loader registers (D6h-F0h) */
static uint32_t dma_addr;
static uint8_t reg_cfg;     /* DAh: ram[7:6], timing[5:3], paging[2:0] */
static uint8_t reg_prof;    /* DBh: profile[7:4], rom_mask[3:0] */
static uint8_t reg_opt;     /* DCh: psg[7], disk[6:5], map[4:3], j1b[2:1] */
static uint8_t reg_diag;    /* DDh */
static uint8_t reg_commit;  /* DEh */
static uint32_t reg_tap_len;
static uint8_t reg_joy2_b;
static uint16_t reg_rom_set = 1;
static uint8_t speaker_level;
static unsigned speaker_toggles;

static uint8_t boot_recovery;
static uint8_t snap_f4, snap_f5, snap_f6, snap_f7;
static uint8_t joy_idx;
static uint8_t joy_custom[6] = {0x3f, 0x3f, 0x3f, 0x3f, 0x3f, 0x3f};
static uint8_t f8_latch;
static uint8_t commit_done;
static uint8_t boot_error;
static int committed;

/* Scripted key/joystick playback */
static char keys[256];
static unsigned key_count, key_pos;
static unsigned idle_polls;
static char active_key;
static int active_seen;

/* Map CPU boot-overlay addresses to ROM / SDRAM bank 5 / loader RAM */
static uint8_t mem_in(void *unused, uint16_t addr) {
    (void)unused;
    if (addr >= 0x1000 && addr < 0x2000) return rom[addr - 0x1000u];
    if (addr >= 0x4000 && addr <= 0x5fff)
        return sdram[0x014000u + (addr - 0x4000u)];
    if (addr >= 0x6000)
        return sdram[0x040000u + (addr - 0x6000u)];
    return 0xff;
}

static void mem_out(void *unused, uint16_t addr, uint8_t data) {
    (void)unused;
    if (addr < 0x1000) return; /* ROM ignores writes */
    if (addr >= 0x4000 && addr <= 0x5fff) {
        sdram[0x014000u + (addr - 0x4000u)] = data;
        return;
    }
    if (addr >= 0x6000) {
        sdram[0x040000u + (addr - 0x6000u)] = data;
        return;
    }
}

/* Match rtl/top/boot_orchestrator.v profile_ok exactly. */
static int validate_profile(void) {
    uint8_t profile = (reg_prof >> 4) & 0x0f;
    uint8_t mask = reg_prof & 0x0f;
    uint8_t ram = (reg_cfg >> 6) & 0x03;
    uint8_t timing = (reg_cfg >> 3) & 0x07;
    uint8_t paging = reg_cfg & 0x07;
    uint8_t disk = (reg_opt >> 5) & 0x03;
    uint8_t imap = (reg_opt >> 3) & 0x03;
    uint8_t j1b = (reg_opt >> 1) & 0x03;
    uint8_t j2b = reg_joy2_b & 0x03;
    int ok = 0;

    switch (profile) {
        case 1: ok = (ram == 0 && paging == 0 && timing == 0 && mask == 1 && disk == 0); break;
        case 2: ok = (ram == 1 && paging == 1 && timing == 0 && mask == 1 && disk == 0); break;
        case 3:
        case 4: ok = (ram == 2 && paging == 2 && timing == 1 && mask == 3 && disk == 0); break;
        case 5: ok = (ram == 2 && paging == 3 && timing == 2 && mask == 15 && disk == 0); break;
        case 6: ok = (ram == 2 && paging == 3 && timing == 2 && mask == 15 && (disk == 0 || disk == 1)); break;
        case 7: ok = (((ram == 0 && paging == 0) || (ram == 1 && paging == 1)) &&
                      (timing == 3 || timing == 4) && mask == 1 && disk == 0); break;
        case 8: ok = (ram == 2 && paging == 4 && timing == 5 && (mask & 3) == 3 &&
                      !(mask & 8) && (disk == 0 || (disk == 2 && (mask & 4)))); break;
        default: ok = 0; break;
    }
    if (j2b == 3 || (j1b == 3 && imap != 1)) ok = 0;
    return ok;
}

static uint8_t key_row_value(uint8_t row) {
    char k = active_key;
    if (!k) return 0;
    switch (k) {
        case 'U': return (row == 0) ? 1 : (row == 4) ? 8 : 0;   /* Caps+7 */
        case 'D': return (row == 0) ? 1 : (row == 4) ? 16 : 0;  /* Caps+6 */
        case 'L': return (row == 0) ? 1 : (row == 3) ? 16 : 0;  /* Caps+5 */
        case 'R': return (row == 0) ? 1 : (row == 4) ? 4 : 0;   /* Caps+8 */
        case 'E': return (row == 6) ? 1 : 0;                    /* Enter */
        case 'B': return (row == 0) ? 1 : (row == 7) ? 1 : 0;   /* Caps+Space (Esc) */
        case 'F': return (row == 1) ? 8 : 0;                    /* F */
        case 'H': return (row == 6) ? 16 : 0;                   /* H */
        case 'X': return (row == 0) ? 4 : 0;                    /* X */
        case '+': return (row == 7) ? 2 : (row == 6) ? 4 : 0;   /* Sym+K */
        case '0': return (row == 4) ? 1 : 0;
        case '1': return (row == 3) ? 1 : 0;
        case '2': return (row == 3) ? 2 : 0;
        case '3': return (row == 3) ? 4 : 0;
        case '4': return (row == 3) ? 8 : 0;
        default: return 0;
    }
}

static void advance_input_state(void) {
    if (active_key) {
        if (active_seen) {
            active_key = 0;
            active_seen = 0;
            idle_polls = 0;
        } else {
            active_seen = 1;
        }
    } else if (key_pos < key_count) {
        if (++idle_polls >= 4) {
            active_key = keys[key_pos++];
            active_seen = 0;
            if (active_key == '8') {
                f8_latch = 1;
                active_key = 0;
                idle_polls = 0;
            }
        }
    }
}

static uint8_t io_in(z80 *cpu, uint8_t port) {
    (void)cpu;
    switch (port) {
        case 0xd6: return (uint8_t)dma_addr;
        case 0xd7: return (uint8_t)(dma_addr >> 8);
        case 0xd8: return (uint8_t)((dma_addr >> 16) & 0x3f);
        case 0xd9: {
            uint8_t v = sdram[dma_addr & 0x3fffffu];
            dma_addr = (dma_addr + 1u) & 0x3fffffu;
            return v;
        }
        case 0xda:
            return (uint8_t)((boot_recovery ? 0x80 : 0) |
                             (commit_done ? 0x40 : 0) | 0x38);
        case 0xdb: return boot_error;
        case 0xdc: return reg_diag;
        case 0xdd:
        case 0xde: return 0;
        case 0xe8:
            advance_input_state();
            return 0;
        case 0xe9: return 0;
        case 0xea: return (uint8_t)reg_tap_len;
        case 0xeb: return (uint8_t)(reg_tap_len >> 8);
        case 0xec: return (uint8_t)(reg_tap_len >> 16);
        case 0xed: return reg_joy2_b;
        case 0xee: return (uint8_t)reg_rom_set;
        case 0xef: return (uint8_t)(reg_rom_set >> 8);
        case 0xf0: return (uint8_t)((f8_latch ? 4u : 0u) | 2u | speaker_level);
        case 0xf2: return sd_spi_read_ctrl(&sd);
        case 0xf3: return sd_spi_read_data(&sd);
        case 0xf4: return snap_f4;
        case 0xf5: return snap_f5;
        case 0xf6: return snap_f6;
        case 0xf7: return snap_f7;
        case 0xf9: return 0x04;
        case 0xfa: return 0x00;
        case 0xfb: return joy_idx;
        case 0xfc: return joy_idx < 6 ? joy_custom[joy_idx] : 0x3f;
        default:
            if (port >= 0xe0 && port <= 0xe7)
                return key_row_value((uint8_t)(port - 0xe0));
            fprintf(stderr, "Unexpected port read %02x\n", port);
            exit(2);
    }
}

static void io_out(z80 *cpu, uint8_t port, uint8_t data) {
    (void)cpu;
    switch (port) {
        case 0xd6: dma_addr = (dma_addr & 0x3fff00u) | data; break;
        case 0xd7: dma_addr = (dma_addr & 0x3f00ffu) | ((uint32_t)data << 8); break;
        case 0xd8: dma_addr = (dma_addr & 0x00ffffu) | ((uint32_t)(data & 0x3f) << 16); break;
        case 0xd9:
            sdram[dma_addr & 0x3fffffu] = data;
            dma_addr = (dma_addr + 1u) & 0x3fffffu;
            break;
        case 0xda: reg_cfg = data; break;
        case 0xdb: reg_prof = data; break;
        case 0xdc: reg_opt = data; break;
        case 0xdd: reg_diag = data; break;
        case 0xde:
            reg_commit = data;
            if (data & 1) {
                commit_done = 1;
                if ((data & 6) != 6) {
                    boot_error = 2;
                } else if (!validate_profile()) {
                    boot_error = 3;
                } else {
                    boot_error = 0;
                    committed = 1;
                }
            }
            break;
        case 0xea: reg_tap_len = (reg_tap_len & 0xffff00u) | data; break;
        case 0xeb: reg_tap_len = (reg_tap_len & 0xff00ffu) | ((uint32_t)data << 8); break;
        case 0xec: reg_tap_len = (reg_tap_len & 0x00ffffu) | ((uint32_t)data << 16); break;
        case 0xed: reg_joy2_b = data; break;
        case 0xee: reg_rom_set = (uint16_t)((reg_rom_set & 0xff00u) | data); break;
        case 0xef: reg_rom_set = (uint16_t)((reg_rom_set & 0x00ffu) | ((uint16_t)data << 8)); break;
        case 0xf0:
            if ((data & 1) != speaker_level) {
                speaker_level = data & 1;
                ++speaker_toggles;
            }
            if (data & 2) ++sd_remounts;
            break;
        case 0xf2: sd_spi_write_ctrl(&sd, data); break;
        case 0xf3: sd_spi_write_data(&sd, data); break;
        case 0xf6: f8_latch = 0; break;
        case 0xfb: joy_idx = data & 7u; break;
        case 0xfc: if (joy_idx < 6) joy_custom[joy_idx] = data & 0x3fu; break;
        default:
            fprintf(stderr, "Unexpected port write %02x = %02x\n", port, data);
            exit(2);
    }
}

int main(int argc, char **argv) {
    /* args: boot.hex card.img sdram.bin keys recovery_flag [f4:f5:f6:f7] */
    assert(argc == 6 || argc == 7);
    if (argc == 7) {
        unsigned a = 0, b = 0, c = 0, d = 0;
        assert(sscanf(argv[6], "%x:%x:%x:%x", &a, &b, &c, &d) == 4);
        snap_f4 = (uint8_t)a; snap_f5 = (uint8_t)b;
        snap_f6 = (uint8_t)c; snap_f7 = (uint8_t)d;
    }
    FILE *f = fopen(argv[1], "r");
    assert(f);
    for (int i = 0; i < 4096; ++i)
        assert(fscanf(f, "%2hhx", &rom[i]) == 1);
    fclose(f);

    card = fopen(argv[2], "r+b");
    assert(card);
    sd_spi_init(&sd, card, SD_MODE_SDHC, 0);

    /* Load existing SDRAM image if present (tests F12 persistence). */
    f = fopen(argv[3], "rb");
    if (f) {
        assert(fread(sdram, 1, SDRAM_BYTES, f) == SDRAM_BYTES);
        fclose(f);
    } else {
        memset(sdram, 0xa5, SDRAM_BYTES);
    }

    strncpy(keys, argv[4], sizeof(keys) - 1);
    key_count = (unsigned)strlen(keys);
    boot_recovery = (uint8_t)atoi(argv[5]);

    z80 cpu;
    z80_init(&cpu);
    cpu.pc = 0x1000;
    cpu.read_byte = mem_in;
    cpu.write_byte = mem_out;
    cpu.port_in = io_in;
    cpu.port_out = io_out;

    int entered_stage2 = 0;
    unsigned idle_after_keys = 0;
    for (unsigned step = 0; step < 80000000u; ++step) {
        z80_step(&cpu);
        if (cpu.pc == 0x6000) entered_stage2 = 1;
        if (committed) break;
        if (key_pos == key_count && !active_key && idle_polls >= 10) {
            if (++idle_after_keys > 200000u) break;
        }
    }
    fclose(card);

    /* Save SDRAM snapshot for verification and optional F12 continuation. */
    f = fopen(argv[3], "wb");
    assert(f);
    assert(fwrite(sdram, 1, SDRAM_BYTES, f) == SDRAM_BYTES);
    fclose(f);

    printf("RESULT stage2=%d committed=%d err=%u diag=%02x cfg=%02x prof=%02x "
           "opt=%02x joy2b=%u romset=%u taplen=%u remounts=%u spk=%u cmd24=%u "
           "jmap=%02x%02x%02x%02x%02x%02x keys=%u/%u pc=%04x\n",
           entered_stage2, committed, boot_error, reg_diag, reg_cfg, reg_prof,
           reg_opt, reg_joy2_b, reg_rom_set, reg_tap_len, sd_remounts,
           speaker_toggles, sd.cmd24_count,
           joy_custom[0], joy_custom[1], joy_custom[2],
           joy_custom[3], joy_custom[4], joy_custom[5],
           key_pos, key_count, cpu.pc);

    /* When snap_boot (EDh bit 4) was committed, execute the 256-byte restore stub
     * at SDRAM 0x04A000..0x04A0FF on a clean Z80 (exact model of snap_overlay). */
    if (committed && (reg_joy2_b & 0x10)) {
        static uint8_t snap_ay[16];
        static uint8_t snap_border, snap_7ffd, snap_1ffd, snap_aysel;
        static uint8_t nextreg, layer2_bank, layer2_access;
        static int snap_ov;
        uint8_t stub_mem_in(void *u, uint16_t a) {
            (void)u;
            if (snap_ov && a < 0x100)
                return sdram[0x04a000u + a];
            return 0x76; /* HALT once outside stub */
        }
        void stub_mem_out(void *u, uint16_t a, uint8_t d) {
            (void)u; (void)a; (void)d;
            fprintf(stderr, "ERROR: snapshot stub wrote guest RAM %04x=%02x\n", a, d);
            exit(3);
        }
        uint8_t stub_io_in(z80 *c, uint8_t p) { (void)c; (void)p; return 0xff; }
        void stub_io_out(z80 *c, uint8_t p, uint8_t d) {
            uint16_t full = ((uint16_t)c->b << 8) | p;
            if (p == 0xfe) snap_border = d & 7;
            else if (full == 0x243b) nextreg = d;
            else if (full == 0x253b && nextreg == 0x12) layer2_bank = d;
            else if (full == 0x123b) layer2_access = d;
            else if (full == 0x7ffd) snap_7ffd = d;
            else if (full == 0x1ffd) snap_1ffd = d;
            else if (full == 0xfffd) snap_aysel = d & 0x0f;
            else if (full == 0xbffd) snap_ay[snap_aysel & 0x0f] = d;
        }
        memset(snap_ay, 0, sizeof snap_ay);
        snap_border = 0; snap_7ffd = 0; snap_1ffd = 0; snap_aysel = 0;
        snap_ov = 1;
        z80 scpu;
        z80_init(&scpu);
        scpu.read_byte = stub_mem_in;
        scpu.write_byte = stub_mem_out;
        scpu.port_in = stub_io_in;
        scpu.port_out = stub_io_out;
        for (unsigned i = 0; i < 5000 && snap_ov; ++i) {
            uint16_t prev_pc = scpu.pc;
            z80_step(&scpu);
            if (prev_pc == 0x00fb) snap_ov = 0; /* JP nn at 00FB..00FD finished */
        }
        assert(!snap_ov);
        printf("SNAP pc=%04x sp=%04x af=%02x%02x bc=%02x%02x de=%02x%02x hl=%02x%02x "
               "af2=%02x%02x bc2=%02x%02x de2=%02x%02x hl2=%02x%02x "
               "ix=%04x iy=%04x i=%02x r=%02x im=%u iff1=%u "
               "border=%u p7ffd=%02x aysel=%u ay0=%02x ay7=%02x ay15=%02x l2bank=%02x l2access=%02x\n",
               scpu.pc, scpu.sp,
               scpu.a, (unsigned)((scpu.sf<<7)|(scpu.zf<<6)|(scpu.yf<<5)|(scpu.hf<<4)|(scpu.xf<<3)|(scpu.pf<<2)|(scpu.nf<<1)|scpu.cf),
               scpu.b, scpu.c, scpu.d, scpu.e, scpu.h, scpu.l,
               scpu.a_, scpu.f_, scpu.b_, scpu.c_, scpu.d_, scpu.e_, scpu.h_, scpu.l_,
               scpu.ix, scpu.iy, scpu.i, scpu.r, scpu.interrupt_mode, scpu.iff1,
               snap_border, snap_7ffd, snap_aysel, snap_ay[0], snap_ay[7], snap_ay[15],
               layer2_bank, layer2_access);
    }
    return 0;
}
