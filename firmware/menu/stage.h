#ifndef MENU_STAGE_H
#define MENU_STAGE_H

#include <stdint.h>
#include "fat.h"

#define PROFILE_COUNT 9
#define PROFILE_48K   3
#define PROFILE_128K  5
#define PROFILE_PENTAGON 8

#define ROM_SLOT_SIZE 16384UL
#define TAP_MAX_BYTES 524288UL
#define TRD_EXACT_BYTES 655360UL
#define APP_MAX_BYTES 36864UL

enum {
    MEDIA_NONE = 0,
    MEDIA_TAP = 1,
    MEDIA_TRD = 2,
    MEDIA_SNA = 3,
    MEDIA_Z80 = 4
};

enum {
    STAGE_OK = 0,
    STAGE_ERR_NOT_READY,
    STAGE_ERR_NO_ROM,
    STAGE_ERR_ROM_READ,
    STAGE_ERR_TAP_SIZE,
    STAGE_ERR_TAP_READ,
    STAGE_ERR_TRD_SIZE,
    STAGE_ERR_TRD_READ,
    STAGE_ERR_TRD_PROFILE,
    STAGE_ERR_SNAP_FORMAT,
    STAGE_ERR_SNAP_READ,
    STAGE_ERR_SNAP_PROFILE,
    STAGE_ERR_DIVMMC_ROM,
    STAGE_ERR_COMMIT
};

typedef struct {
    const char *name;
    uint8_t profile_id;
    uint8_t ram_size_id;
    uint8_t timing_id;
    uint8_t paging_id;
    uint8_t rom_slots;     /* Required base ROM slots: 1, 2, or 4 */
    uint8_t default_psg;
    const char *def_rom;
    const char *alt_rom;
} Profile;

typedef struct {
    File file;
    uint8_t state;         /* 0 = empty, 1 = assigned start slot, 2 = covered by earlier slot */
    uint8_t span;          /* 1..4 slots when state == 1 */
} RomSlot;

typedef struct {
    uint8_t machine;       /* Index into profiles[] */
    uint8_t psg_enable;    /* 0 or 1 */
    uint8_t turbo_mode;    /* 0 = normal 3.5 MHz, 1 = turbo */
    uint8_t vol_preset;    /* 0 = 100%, 1 = 75%, 2 = 50% (default), 3 = 25% */
    uint8_t divmmc_en;     /* 0 = off, 1 = DivMMC (esxDOS) enabled */
    uint8_t input_map;     /* 0 dual IF2, 1 P1 Kempston + P2 IF2, 2 keyboard, 3 P1 custom + P2 IF2 */
    uint8_t joy1_b;        /* 0 off, 1 Space, 2 Sym, 3 Kempston B2 (map 1 only) */
    uint8_t joy2_b;        /* 0 off, 1 Space, 2 Sym */
    uint8_t joy1_custom[6]; /* Custom Joy 1 keys: Up,Down,Left,Right,A,B as (row<<3)|col, 0x3F=off */
    uint8_t media_kind;    /* MEDIA_NONE..MEDIA_Z80 */
    File media_file;
    RomSlot roms[4];
} MenuState;

extern const Profile profiles[PROFILE_COUNT];
extern uint8_t last_boot_error;

void state_defaults(MenuState *st, uint8_t machine);
void state_clamp_inputs(MenuState *st);
uint8_t state_restore(MenuState *st);
void state_save(const MenuState *st);

uint8_t sd_remount_fat(void);
void scan_default_roms(MenuState *st);

void rom_clear_all(MenuState *st);
uint8_t rom_assign(MenuState *st, uint8_t slot, const File *file);
uint8_t rom_required_ready(const MenuState *st, uint8_t need_trdos);
uint8_t rom_valid_mask(const MenuState *st);
const char *rom_slot_label(const MenuState *st, uint8_t slot);

uint8_t stage_and_commit(MenuState *st, void (*progress)(const char *msg));

/* Hardware NMI freeze status (port F6h bit 5), instant F8 resume, core version,
 * and /APPS/SAVEMGR.BIN launcher. */
uint8_t nmi_is_frozen(void);
uint8_t resume_frozen_game(MenuState *st);
uint8_t launch_savemgr(void (*progress)(const char *msg));
void read_core_version(uint8_t *maj, uint8_t *min, uint8_t *patch);
void read_core_git_hash(char out[8]);
void joy1_apply_preset(MenuState *st, uint8_t preset);

/* Stage, CRC-verify, and launch an on-SD modular Z80 app from /APPS at 0x6000.
 * Returns 0 on failure (size, read, or CRC error); never returns on success. */
uint8_t run_sd_app(const File *file, void (*progress)(const char *msg));

#endif
