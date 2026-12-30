#ifndef MENU_SNAP_H
#define MENU_SNAP_H

#include <stdint.h>
#include "fat.h"

#define SNAP_OK          0
#define SNAP_ERR_READ    1
#define SNAP_ERR_FORMAT  2
#define SNAP_ERR_PROFILE 3

/* Probe a .SNA or .Z80 file header without touching guest RAM.
 * Sets *is_128k (0 for 48K, 1 for 128K). Returns 1 if valid, 0 if unsupported. */
uint8_t snap_probe(const File *file, uint8_t is_z80, uint8_t *is_128k);

/* Unpack a .SNA or .Z80 snapshot into SDRAM guest RAM (0x000000..0x01FFFF)
 * and write the 256-byte Z80 restore stub to SDRAM 0x04A000..0x04A0FF. */
uint8_t snap_stage(const File *file, uint8_t is_z80, uint8_t allow_128k,
                   uint8_t allow_plus2a);

#endif
