#ifndef TRH_FAT_H
#define TRH_FAT_H

#include <stdint.h>

typedef struct {
    uint32_t cluster, size;
    char name[13];              /* NUL-terminated short name with optional dot */
    uint8_t dir;
} File;

/* One read-only cursor. Opening a directory or file replaces the cursor.
 * Copy the directory entry before opening it. A final short sector still
 * occupies 512 bytes in sector[], so limit consumption using File.size. */
extern uint8_t sector[512];
uint8_t mount(void);             /* 1 = mounted, 0 = error */
uint8_t dir_open(uint32_t cluster); /* 0 = root. Returns 1 on success. */
uint8_t dir_next(File *entry);   /* 1 = entry, 0 = end, 2 = error */
uint8_t file_open(const File *file); /* Returns 1 on success. */
uint8_t file_next(void);         /* 1 = data, 0 = end, 2 = error */

#endif
