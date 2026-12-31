/* Z80 simulator harness for /APPS/FLASH.BIN end-to-end verification.
 *
 * Models:
 *   - Stage-1 boot ROM (boot.hex) + 4 MiB SDRAM + DMA (D6h-D9h) + raw SPI SD (F2h-F3h)
 *   - epcs_asmi_bridge on port F1h + full 512 KiB behavioral EPCS4 SPI flash
 *     (RDID 0xAB, RDSR 0x05, WRSR 0x01, WREN 0x06, WRDI 0x04, SE 0xD8,
 *      PP 0x02 with NOR 1->0 bit semantics, READ 0x03)
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "z80.h"
#include "../../../tests/menu/sd_spi_model.h"

#define SDRAM_BYTES 0x400000u
#define EPCS4_BYTES 0x080000u

static uint8_t rom[4096];
static uint8_t sdram[SDRAM_BYTES];
static uint8_t epcs_mem[EPCS4_BYTES];
static FILE *card;
static SdSpiModel sd;

/* Loader registers */
static uint32_t dma_addr;

/* EPCS4 ASMI bridge + flash state (F1h) */
static uint8_t epcs_silicon_id = 0x12;
static uint8_t epcs_port_reg = 0x04;  /* OE_EN=0, nCSO=1, DCLK=0 */
static uint8_t epcs_prev_cs = 1;
static uint8_t epcs_prev_clk = 0;
static uint8_t epcs_data0 = 1;
static uint8_t epcs_hw_rx = 0xff;
static uint8_t epcs_wel = 0;
static uint8_t epcs_bp = 0;           /* BP2:BP0 in bits 4:2 */
static uint8_t epcs_cmd = 0;
static uint32_t epcs_addr = 0;
static uint32_t epcs_prog_base = 0;
static uint8_t epcs_rx_shift = 0;
static uint8_t epcs_tx_shift = 0xff;
static unsigned epcs_bit_pos = 0;
static unsigned epcs_byte_pos = 0;
static uint8_t epcs_page_buf[256];
static uint8_t epcs_page_dirty[256];
static int epcs_pending_se = 0;
static int epcs_pending_pp = 0;
static int epcs_pending_wrsr = 0;
static uint8_t epcs_wrsr_val = 0;

static unsigned stat_sector_erases = 0;
static unsigned stat_page_programs = 0;
static unsigned stat_wrsr_writes = 0;
static unsigned stat_reloads = 0;

/* Scripted key playback */
static char keys[256];
static unsigned key_count, key_pos;
static unsigned idle_polls;
static char active_key;
static int active_seen;

static uint8_t epcs_next_tx(uint8_t cmd, uint32_t addr, unsigned bpos) {
    switch (cmd) {
        case 0x05: return (uint8_t)((epcs_bp & 0x1cu) | (epcs_wel ? 0x02u : 0x00u));
        case 0xab: return (bpos >= 4u) ? epcs_silicon_id : 0xffu;
        case 0x03: return epcs_mem[addr & (EPCS4_BYTES - 1u)];
        default:   return 0xffu;
    }
}

static void epcs_port_write(uint8_t val) {
    uint8_t oe_en = (val >> 3) & 1u;
    uint8_t cs_n  = oe_en ? ((val >> 2) & 1u) : 1u;
    uint8_t clk   = oe_en ? ((val >> 1) & 1u) : 0u;
    uint8_t sdo   = oe_en ? (val & 1u) : 1u;

    epcs_port_reg = oe_en ? (val & 0x0fu) : 0x04u;

    if (epcs_prev_cs && !cs_n) {
        /* Falling edge of nCSO */
        epcs_bit_pos = 0;
        epcs_byte_pos = 0;
        epcs_cmd = 0;
        epcs_addr = 0;
        epcs_rx_shift = 0;
        epcs_tx_shift = 0xff;
        epcs_data0 = 1;
        epcs_pending_se = 0;
        epcs_pending_pp = 0;
        epcs_pending_wrsr = 0;
        memset(epcs_page_dirty, 0, sizeof epcs_page_dirty);
    } else if (!epcs_prev_cs && cs_n) {
        /* Rising edge of nCSO: commit pending operation */
        epcs_data0 = 1;
        if (epcs_pending_wrsr && epcs_wel) {
            epcs_bp = epcs_wrsr_val & 0x1cu;
            epcs_wel = 0;
            ++stat_wrsr_writes;
        } else if (epcs_pending_se && epcs_wel && (epcs_bp == 0)) {
            uint32_t base = epcs_addr & 0x070000u;
            memset(epcs_mem + base, 0xff, 65536u);
            epcs_wel = 0;
            ++stat_sector_erases;
        } else if (epcs_pending_pp && epcs_wel && (epcs_bp == 0)) {
            uint32_t base = epcs_prog_base & 0x07ff00u;
            for (unsigned i = 0; i < 256u; ++i) {
                if (epcs_page_dirty[i])
                    epcs_mem[base + i] &= epcs_page_buf[i];
            }
            epcs_wel = 0;
            ++stat_page_programs;
        }
        epcs_pending_se = 0;
        epcs_pending_pp = 0;
        epcs_pending_wrsr = 0;
    } else if (!cs_n) {
        if (!epcs_prev_clk && clk) {
            /* Rising edge of DCLK: sample ASDO */
            uint8_t rx = (uint8_t)((epcs_rx_shift << 1) | sdo);
            epcs_rx_shift = rx;
            if (epcs_bit_pos == 7u) {
                epcs_bit_pos = 0;
                if (epcs_byte_pos == 0u) {
                    epcs_cmd = rx;
                    if (rx == 0x06u) epcs_wel = 1;
                    else if (rx == 0x04u) epcs_wel = 0;
                    epcs_tx_shift = epcs_next_tx(rx, epcs_addr, 1u);
                } else if (epcs_cmd == 0x01u) {
                    if (epcs_byte_pos == 1u) {
                        epcs_wrsr_val = rx;
                        epcs_pending_wrsr = 1;
                    }
                } else if (epcs_cmd == 0x03u || epcs_cmd == 0xd8u || epcs_cmd == 0x02u) {
                    if (epcs_byte_pos == 1u)      epcs_addr = (epcs_addr & 0x00ffffu) | ((uint32_t)rx << 16);
                    else if (epcs_byte_pos == 2u) epcs_addr = (epcs_addr & 0xff00ffu) | ((uint32_t)rx << 8);
                    else if (epcs_byte_pos == 3u) {
                        epcs_addr = (epcs_addr & 0xffff00u) | rx;
                        if (epcs_cmd == 0xd8u) epcs_pending_se = 1;
                        else if (epcs_cmd == 0x02u) {
                            epcs_prog_base = epcs_addr;
                            epcs_pending_pp = 1;
                        } else if (epcs_cmd == 0x03u) {
                            epcs_tx_shift = epcs_mem[epcs_addr & (EPCS4_BYTES - 1u)];
                        }
                    } else if (epcs_cmd == 0x03u) {
                        epcs_addr = (epcs_addr + 1u) & (EPCS4_BYTES - 1u);
                        epcs_tx_shift = epcs_mem[epcs_addr];
                    } else if (epcs_cmd == 0x02u) {
                        uint8_t off = (uint8_t)epcs_addr;
                        epcs_page_buf[off] = rx;
                        epcs_page_dirty[off] = 1;
                        epcs_addr = (epcs_addr & 0xffff00u) | ((off + 1u) & 0xffu);
                    }
                } else {
                    epcs_tx_shift = epcs_next_tx(epcs_cmd, epcs_addr, epcs_byte_pos + 1u);
                }
                ++epcs_byte_pos;
            } else {
                ++epcs_bit_pos;
            }
        } else if (epcs_prev_clk && !clk) {
            /* Falling edge of DCLK: shift next DATA0 */
            epcs_data0 = (epcs_tx_shift >> 7) & 1u;
            epcs_tx_shift = (uint8_t)((epcs_tx_shift << 1) | 1u);
        }
    }

    epcs_prev_cs = cs_n;
    epcs_prev_clk = clk;
}

static void epcs_data_write(uint8_t tx) {
    uint8_t rx = 0;
    if (!(epcs_port_reg & 0x08u)) return;
    uint8_t base = (uint8_t)(epcs_port_reg & 0x0cu); /* keep OE_EN & nCSO */
    for (int b = 7; b >= 0; --b) {
        uint8_t sdo = (uint8_t)((tx >> b) & 1u);
        epcs_port_write((uint8_t)(base | sdo));
        epcs_port_write((uint8_t)(base | 0x02u | sdo));
        rx = (uint8_t)((rx << 1) | (epcs_data0 & 1u));
        epcs_port_write((uint8_t)(base | sdo));
    }
    epcs_hw_rx = rx;
}

static uint8_t mem_in(void *unused, uint16_t addr) {
    (void)unused;
    if (addr < 0x1000) return rom[addr];
    if (addr >= 0x4000 && addr <= 0x5fff)
        return sdram[0x014000u + (addr - 0x4000u)];
    if (addr >= 0x6000)
        return sdram[0x040000u + (addr - 0x6000u)];
    return 0xff;
}

static void mem_out(void *unused, uint16_t addr, uint8_t data) {
    (void)unused;
    if (addr < 0x1000) return;
    if (addr >= 0x4000 && addr <= 0x5fff) {
        sdram[0x014000u + (addr - 0x4000u)] = data;
        return;
    }
    if (addr >= 0x6000) {
        sdram[0x040000u + (addr - 0x6000u)] = data;
        return;
    }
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
        case 'Y': return (row == 5) ? 16 : 0;                   /* Y (row 5 bit 4: P,O,I,U,Y) */
        case 'N': return (row == 7) ? 8 : 0;                    /* N (row 7 bit 3: Sp,SS,M,N,B) */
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
        case 0xda: return 0x38;
        case 0xdb:
        case 0xdc:
        case 0xdd:
        case 0xde: return 0;
        case 0xe8:
            advance_input_state();
            return 0;
        case 0xe9: return 0;
        case 0xf0: return 2;
        case 0xf1:
            return (uint8_t)((epcs_port_reg & 0x0eu) | (epcs_data0 & 1u) |
                             ((epcs_port_reg & 1u) << 4));
        case 0xf2: return sd_spi_read_ctrl(&sd);
        case 0xf3: return sd_spi_read_data(&sd);
        case 0xf4:
        case 0xf5:
        case 0xf6:
        case 0xf7: return 0;
        case 0xf8: return epcs_hw_rx;
        case 0xf9: return 0x04;
        case 0xfa: return 0x00;
        case 0xfb:
        case 0xfc: return 0;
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
        case 0xdd:
        case 0xf0:
            break;
        case 0xf1:
            epcs_port_write(data);
            break;
        case 0xf2: sd_spi_write_ctrl(&sd, data); break;
        case 0xf3: sd_spi_write_data(&sd, data); break;
        case 0xf6: break;
        case 0xf8: epcs_data_write(data); break;
        case 0xfb:
        case 0xfc: break;
        default:
            fprintf(stderr, "Unexpected port write %02x = %02x\n", port, data);
            exit(2);
    }
}

int main(int argc, char **argv) {
    /* args: boot.hex card.img flash_out.bin keys silicon_id_hex init_bp_hex */
    assert(argc == 7);
    FILE *f = fopen(argv[1], "r");
    assert(f != NULL);
    for (unsigned i = 0; i < 4096; ++i) {
        unsigned v = 0;
        assert(fscanf(f, "%x", &v) == 1);
        rom[i] = (uint8_t)v;
    }
    fclose(f);

    card = fopen(argv[2], "r+b");
    assert(card != NULL);
    sd_spi_init(&sd, card, SD_MODE_SDHC, 0);

    memset(sdram, 0xa5, sizeof sdram);
    memset(epcs_mem, 0xaa, sizeof epcs_mem); /* Non-FF initial flash contents */

    strncpy(keys, argv[4], sizeof(keys) - 1);
    key_count = (unsigned)strlen(keys);
    epcs_silicon_id = (uint8_t)strtoul(argv[5], NULL, 16);
    epcs_bp = (uint8_t)strtoul(argv[6], NULL, 16);

    z80 cpu;
    z80_init(&cpu);
    cpu.read_byte = mem_in;
    cpu.write_byte = mem_out;
    cpu.port_in = io_in;
    cpu.port_out = io_out;

    int launched_app = 0;
    int returned_menu = 0;
    uint16_t prev_pc = 0xffff;
    for (unsigned long step = 0; step < 300000000UL; ++step) {
        if (cpu.pc == 0xf000) launched_app = 1;
        if (launched_app && prev_pc >= 0x6000 && cpu.pc == 0x0000) {
            ++stat_reloads;
        }
        if (stat_reloads >= 1 && cpu.pc == 0x6000) {
            returned_menu = 1;
            break;
        }
        prev_pc = cpu.pc;
        z80_step(&cpu);
    }

    FILE *out = fopen(argv[3], "wb");
    assert(out != NULL);
    fwrite(epcs_mem, 1, sizeof epcs_mem, out);
    fclose(out);
    fclose(card);

    printf("RESULT launched=%d returned_menu=%d reloads=%u erases=%u pages=%u wrsr=%u oe_en=%u keys=%u/%u pc=%04x\n",
           launched_app, returned_menu, stat_reloads, stat_sector_erases,
           stat_page_programs, stat_wrsr_writes, (epcs_port_reg >> 3) & 1u,
           key_pos, key_count, cpu.pc);
    return 0;
}
