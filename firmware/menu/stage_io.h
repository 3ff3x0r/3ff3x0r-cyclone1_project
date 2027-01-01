#ifndef TRH_STAGE_IO_H
#define TRH_STAGE_IO_H
#include <stdint.h>

/* Shared boot-overlay SDRAM cursor and state checksum for SD apps. */
void sdram_seek(uint32_t addr);
void sdram_write_bytes(const uint8_t *buf, uint16_t len);
void sdram_read_bytes(uint8_t *buf, uint16_t len);
uint16_t crc16_ccitt(const uint8_t *data, uint16_t len);

#endif
