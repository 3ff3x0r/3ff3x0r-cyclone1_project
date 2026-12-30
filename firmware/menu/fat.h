#ifndef TRH_FAT_H
#define TRH_FAT_H

#include <stdint.h>

typedef struct {
    uint32_t cluster, size;
    char name[13];              /* NUL-terminated short name with optional dot */
    uint8_t dir;
} File;

/* Raw SD SPI block I/O over ports F2h (control) / F3h (data). */
uint8_t sd_init(void);                                    /* 1 = ok, 0 = error */
uint8_t sd_read_sector(uint32_t lba, uint8_t *buf);       /* 1 = ok, 0 = error */
uint8_t sd_write_sector(uint32_t lba, const uint8_t *buf);/* 1 = ok, 0 = error */

/* One read-only cursor. Opening a directory or file replaces the cursor.
 * Copy the directory entry before opening it. A final short sector still
 * occupies 512 bytes in sector[], so limit consumption using File.size. */
extern uint8_t sector[512];
uint8_t mount(void);             /* 1 = mounted, 0 = error */
uint8_t dir_open(uint32_t cluster); /* 0 = root. Returns 1 on success. */
uint8_t dir_next(File *entry);   /* 1 = entry, 0 = end, 2 = error */
uint8_t file_open(const File *file); /* Returns 1 on success. */
uint8_t file_next(void);         /* 1 = data, 0 = end, 2 = error */
uint8_t file_write_next(const uint8_t *buf); /* Overwrite next 512B sector in-place (buf != sector). */

#endif
