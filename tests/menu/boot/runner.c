/* Execute the compiled startup ROM with Z80 I/O callbacks. Stop strictly
 * before stage 2 so generated menu bytes can never execute as a program. */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "z80.h"

static uint8_t memory[65536], expected[0x9000];
static FILE *card;
static uint8_t sector[512], status, lamp;
static uint32_t lba;
static unsigned offset, initializations, polls;
static int inject_failure;

static uint8_t mem_in(void *unused, uint16_t addr) {
    (void)unused;
    assert(addr < 4096 || addr >= 0x4000);
    return memory[addr];
}

static void mem_out(void *unused, uint16_t addr, uint8_t data) {
    (void)unused;
    assert(addr >= 0x4000);
    memory[addr] = data;
}

static uint8_t io_in(z80 *cpu, uint8_t port) {
    (void)cpu;
    switch (port) {
        case 0xda: return 0x38; /* Clock and SDRAM ready */
        case 0xd4: return status;
        case 0xd5:
            assert(status == 6 && offset < sizeof sector);
            return sector[offset++];
        case 0xe6:
            assert(lamp == 0xa1);
            return polls++ >= 2; /* Release, then press Enter */
        case 0xe8: return 0;
        default:
            fprintf(stderr, "Unexpected port read %02x\n", port);
            exit(2);
    }
}

static void io_out(z80 *cpu, uint8_t port, uint8_t data) {
    (void)cpu;
    if (port >= 0xd0 && port <= 0xd3) {
        unsigned shift = 8 * (port - 0xd0);
        lba = (lba & ~((uint32_t)255 << shift)) | ((uint32_t)data << shift);
        return;
    }
    switch (port) {
        case 0xd4:
            assert(data == 1);
            assert(initializations);
            status = 0x52;
            if (inject_failure && initializations == 1) break;
            assert(fseek(card, 512UL * lba, SEEK_SET) == 0);
            assert(fread(sector, 1, sizeof sector, card) == sizeof sector);
            status = 6;
            offset = 0;
            break;
        case 0xdd:
            lamp = data;
            break;
        case 0xf0:
            assert(data == 2);
            ++initializations;
            break;
        default:
            fprintf(stderr, "Unexpected port write %02x\n", port);
            exit(2);
    }
}

int main(int argc, char **argv) {
    assert(argc == 6);
    memset(memory, 0x3c, sizeof memory);
    FILE *rom = fopen(argv[1], "r");
    assert(rom);
    for (int i = 0; i < 4096; ++i)
        assert(fscanf(rom, "%2hhx", &memory[i]) == 1);
    fclose(rom);

    card = fopen(argv[2], "rb");
    assert(card);
    FILE *menu = fopen(argv[3], "rb");
    assert(menu);
    size_t size = fread(expected, 1, sizeof expected, menu);
    fclose(menu);
    unsigned expected_lamp = strtoul(argv[4], NULL, 16);
    inject_failure = atoi(argv[5]);

    z80 cpu;
    z80_init(&cpu);
    cpu.read_byte = mem_in;
    cpu.write_byte = mem_out;
    cpu.port_in = io_in;
    cpu.port_out = io_out;
    for (unsigned i = 0; i < 12000000; ++i) {
        z80_step(&cpu);
        if (cpu.pc == 0x6000 || (lamp && initializations > (unsigned)inject_failure))
            break;
        assert(cpu.pc < 4096);
    }
    fclose(card);
    if (inject_failure) assert(initializations == 2 && polls >= 3);
    assert(lamp == expected_lamp);
    if (!lamp) {
        assert(cpu.pc == 0x6000);
        assert(memcmp(memory + 0x6000, expected, size) == 0);
    } else {
        assert(cpu.pc < 4096);
    }
    printf("PASS boot PC %04x, diagnostic %02x, %lu CPU cycles\n", cpu.pc, lamp, cpu.cyc);
}
