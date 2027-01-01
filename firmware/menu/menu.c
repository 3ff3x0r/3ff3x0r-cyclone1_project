/* Stage-2 TRHMSX Spectrum startup menu. Loaded at 0x6000 from MENU.BIN. */
#include "ui.h"
#include "fat.h"
#include "stage.h"
#include "snap.h"
#include <string.h>

#define MENU_VERSION "v0.10.0"

#define MAX_ENTRIES 64
#define PAGE_ROWS   13
#define MAX_DEPTH   8

enum {
    FILTER_ALL  = 0,
    FILTER_SNAP = 1,
    FILTER_TAP  = 2,
    FILTER_ROM  = 3,
    FILTER_TRD  = 4,
    FILTER_BIN  = 5
};

static MenuState state;
static File entries[MAX_ENTRIES];
static uint32_t dir_stack[MAX_DEPTH];
static byte sd_ready;

static byte has_ext(const char *name, const char *ext) {
    const char *dot = strchr(name, '.');
    return dot && strcmp(dot + 1, ext) == 0;
}

static void format_size(char *out, dword bytes) {
    dword val;
    char unit;
    if (bytes >= 1024UL) {
        val = (bytes + 1023UL) >> 10;
        unit = 'K';
    } else {
        val = bytes;
        unit = 'B';
    }
    char tmp[8];
    byte n = 0;
    do {
        tmp[n++] = (char)('0' + (val % 10));
        val /= 10;
    } while (val);
    byte i = 0;
    while (n) out[i++] = tmp[--n];
    out[i++] = unit;
    out[i] = 0;
}

static void show_progress(const char *msg) {
    line(20, MINT, msg);
}

static void show_stage_error(byte err) {
    const char *msg = "Commit rejected";
    if (err == STAGE_ERR_NOT_READY) msg = "Memory or clock not ready";
    else if (err == STAGE_ERR_NO_ROM) msg = "Select required ROM first";
    else if (err == STAGE_ERR_ROM_READ) msg = "ROM file read failed";
    else if (err == STAGE_ERR_TAP_SIZE) msg = "TAP must be 1 to 512K";
    else if (err == STAGE_ERR_TAP_READ) msg = "TAP file read failed";
    else if (err == STAGE_ERR_TRD_SIZE) msg = "TRD must be 640K (655360B)";
    else if (err == STAGE_ERR_TRD_READ) msg = "TRD file read failed";
    else if (err == STAGE_ERR_TRD_PROFILE) msg = "TRD needs Pentagon 128";
    else if (err == STAGE_ERR_SNAP_FORMAT) msg = "Unsupported SNA/Z80 format";
    else if (err == STAGE_ERR_SNAP_READ) msg = "Snapshot file read failed";
    else if (err == STAGE_ERR_SNAP_PROFILE) msg = "Snapshot needs 48K or 128K";
    else if (err == STAGE_ERR_DIVMMC_ROM) msg = "Need 8K /ROMS/ESXMMC.ROM";
    notice(msg);
}

static byte matches_filter(const File *f, byte filter) {
    if (f->dir) return 1;
    if (filter == FILTER_ALL) return 1;
    if (filter == FILTER_SNAP) return has_ext(f->name, "SNA") || has_ext(f->name, "Z80");
    if (filter == FILTER_TAP) return has_ext(f->name, "TAP");
    if (filter == FILTER_ROM) return has_ext(f->name, "ROM");
    if (filter == FILTER_TRD) return has_ext(f->name, "TRD");
    if (filter == FILTER_BIN) return has_ext(f->name, "BIN");
    return 1;
}

static byte load_directory(uint32_t cluster, byte filter, byte has_parent,
                           byte *truncated) {
    File item;
    byte count = 0;
    byte res;
    *truncated = 0;
    if (has_parent) {
        memset(&entries[0], 0, sizeof entries[0]);
        strcpy(entries[0].name, "..");
        entries[0].dir = 2; /* Parent marker */
        count = 1;
    }
    if (!dir_open(cluster)) return 0xff;
    while ((res = dir_next(&item)) == 1) {
        if (!matches_filter(&item, filter)) continue;
        if (count >= MAX_ENTRIES) {
            *truncated = 1;
            break;
        }
        /* Keep directories before files, sorted alphabetically by 8.3 name. */
        byte pos = count;
        while (pos > has_parent) {
            const File *prev = &entries[pos - 1];
            if (prev->dir != item.dir) {
                if (prev->dir) break;
            } else if (strcmp(prev->name, item.name) <= 0) {
                break;
            }
            entries[pos] = *prev;
            --pos;
        }
        entries[pos] = item;
        ++count;
    }
    return res == 2 ? 0xff : count;
}

static const char *const filter_names[] = {"ALL", "SNAP", "TAP", "ROM", "TRD", "BIN"};

/* Browse FAT directories starting at start_cluster (0 = root). */
static byte browse_files_at(const char *heading, uint32_t start_cluster,
                            byte filter, byte allow_filter_cycle, File *picked) {
    byte depth = 0;
    dir_stack[0] = start_cluster;
    if (!sd_ready) {
        sd_ready = sd_remount_fat();
        if (!sd_ready) {
            notice("No readable FAT SD card");
            return 0;
        }
    }

    for (;;) {
        byte truncated = 0;
        byte count = load_directory(dir_stack[depth], filter, depth > 0, &truncated);
        if (count == 0xff) {
            sd_ready = 0;
            notice("SD directory read error");
            return 0;
        }

        byte sel = 0;
        byte top = 0;
        byte redraw = 1;

        for (;;) {
            if (redraw) {
                title(heading);
                text(2, 3, ICE, "Filter:");
                text(10, 3, GOLD, filter_names[filter]);
                text(16, 3, DIM, depth ? "Subdir" : "Root");
                if (truncated) text(24, 3, GOLD, "64 max");

                if (!count) {
                    line(7, GOLD, "No matching files");
                } else {
                    byte shown = count - top;
                    if (shown > PAGE_ROWS) shown = PAGE_ROWS;
                    for (byte i = 0; i < shown; ++i) {
                        const File *e = &entries[top + i];
                        byte y = 5 + i;
                        if (e->dir) {
                            text(2, y, ICE, e->name);
                            text(24, y, DIM, e->dir == 2 ? "UP" : "DIR");
                        } else {
                            char sz[8];
                            format_size(sz, e->size);
                            text(2, y, WHITE, e->name);
                            text(24, y, DIM, sz);
                        }
                    }
                    if (count > PAGE_ROWS) {
                        text(2, 19, DIM, "Page");
                        number(7, 19, DIM, (top / PAGE_ROWS) + 1, 10);
                        text(10, 19, DIM, "/");
                        number(12, 19, DIM, ((count - 1) / PAGE_ROWS) + 1, 10);
                    }
                }
                footer(allow_filter_cycle ? "Enter open  F filter  Esc back"
                                          : "Enter select   Esc back");
                redraw = 0;
            }

            if (count) {
                byte row = 5 + (sel - top);
                paint(1, row, 30, SELECT);
            }

            byte k = key();
            if (count) {
                byte row = 5 + (sel - top);
                paint(1, row, 30, entries[sel].dir ? ICE : WHITE);
                paint(24, row, 6, DIM);
            }

            if (k == BACK) {
                if (depth > 0) {
                    --depth;
                    break;
                }
                return 0;
            }
            if (allow_filter_cycle && k == 'F') {
                filter = (filter + 1) % 5;
                break;
            }
            if (!count) continue;

            if (k == UP) {
                if (sel > 0) --sel;
                else sel = count - 1;
                if (sel < top || sel >= top + PAGE_ROWS) {
                    top = (sel / PAGE_ROWS) * PAGE_ROWS;
                    redraw = 1;
                }
            } else if (k == DOWN) {
                if (sel + 1 < count) ++sel;
                else sel = 0;
                if (sel < top || sel >= top + PAGE_ROWS) {
                    top = (sel / PAGE_ROWS) * PAGE_ROWS;
                    redraw = 1;
                }
            } else if (k == LEFT && top >= PAGE_ROWS) {
                top -= PAGE_ROWS;
                sel = top;
                redraw = 1;
            } else if (k == RIGHT && top + PAGE_ROWS < count) {
                top += PAGE_ROWS;
                sel = top;
                redraw = 1;
            } else if (k == OK) {
                const File *e = &entries[sel];
                if (e->dir == 2) {
                    --depth;
                    break;
                } else if (e->dir == 1) {
                    if (depth + 1 < MAX_DEPTH) {
                        dir_stack[++depth] = e->cluster;
                        break;
                    }
                    notice("Folder nesting limit reached");
                    redraw = 1;
                } else {
                    *picked = *e;
                    return 1;
                }
            }
        }
    }
}

static byte browse_files(const char *heading, byte filter, byte allow_filter_cycle,
                         File *picked) {
    return browse_files_at(heading, 0, filter, allow_filter_cycle, picked);
}

static void select_snapshot(const File *picked, byte is_z80) {
    byte is_128k = 0;
    if (!snap_probe(picked, is_z80, &is_128k)) {
        notice("Unsupported SNA/Z80 file");
        return;
    }
    if (is_128k && profiles[state.machine].ram_size_id < 2) {
        state.machine = PROFILE_128K;
        state.psg_enable = 1;
        rom_clear_all(&state);
        if (sd_ready) scan_default_roms(&state);
    } else if (!is_128k && profiles[state.machine].ram_size_id != 1) {
        state.machine = PROFILE_48K;
        rom_clear_all(&state);
        if (sd_ready) scan_default_roms(&state);
    }
    state.media_kind = is_z80 ? MEDIA_Z80 : MEDIA_SNA;
    state.media_file = *picked;
    notice(is_128k ? "128K snapshot ready: Start" : "48K snapshot ready: Start");
}

static void browse_sd_menu(void) {
    File picked;
    if (!browse_files("Browse SD card", FILTER_ALL, 1, &picked)) return;

    if (has_ext(picked.name, "SNA")) {
        select_snapshot(&picked, 0);
    } else if (has_ext(picked.name, "Z80")) {
        select_snapshot(&picked, 1);
    } else if (has_ext(picked.name, "TAP")) {
        if (picked.size == 0 || picked.size > TAP_MAX_BYTES) {
            notice("TAP must be 1 to 512K");
            return;
        }
        state.media_kind = MEDIA_TAP;
        state.media_file = picked;
        notice("TAP ready. LOAD \"\" then F9");
    } else if (has_ext(picked.name, "TRD")) {
        if (picked.size != TRD_EXACT_BYTES) {
            notice("TRD must be 640K (655360B)");
            return;
        }
        if (state.machine != PROFILE_PENTAGON) {
            state.machine = PROFILE_PENTAGON;
            state.psg_enable = 1;
            rom_clear_all(&state);
            scan_default_roms(&state);
        }
        state.media_kind = MEDIA_TRD;
        state.media_file = picked;
        notice("TRD mounted on Pentagon 128");
    } else if (has_ext(picked.name, "ROM")) {
        if (!rom_assign(&state, 0, &picked)) {
            notice("ROM size does not fit model");
            return;
        }
        notice("ROM selected for slot 0");
    } else if (has_ext(picked.name, "BIN")) {
        if (!run_sd_app(&picked, show_progress)) {
            notice("Invalid or corrupt .BIN app");
        }
    } else {
        notice("Use SNA/Z80/TAP/ROM/TRD/BIN");
    }
}

static void select_profile_menu(void) {
    title("Choose machine");
    for (byte i = 0; i < PROFILE_COUNT; ++i) {
        text(2, 4 + i, WHITE, profiles[i].name);
    }
    footer("Enter select   Esc back");
    byte pick = choose(4, PROFILE_COUNT, state.machine);
    if (pick == 255 || pick == state.machine) return;
    state.machine = pick;
    state.psg_enable = profiles[pick].default_psg;
    if (state.media_kind == MEDIA_TRD && pick != PROFILE_PENTAGON) {
        state.media_kind = MEDIA_NONE;
    }
    rom_clear_all(&state);
    if (sd_ready) scan_default_roms(&state);
}

static void machine_and_rom_menu(void) {
    byte sel = 0;
    for (;;) {
        const Profile *p = &profiles[state.machine];
        byte slots = state.machine == PROFILE_PENTAGON ? 3 : p->rom_slots;
        byte count = 1 + slots + 1; /* Machine + slots + Eject media */
        if (sel >= count) sel = 0;

        title("Machine and ROM");
        text(2, 4, ICE, "Machine");
        text(12, 4, GOLD, p->name);

        for (byte i = 0; i < slots; ++i) {
            char label[10] = "ROM slot ";
            label[8] = (char)('0' + i);
            label[9] = 0;
            text(2, 6 + i, WHITE, label);
            if (state.machine == PROFILE_PENTAGON && i == 2) {
                text(12, 6 + i, ICE, "TRDOS:");
                text(19, 6 + i, state.roms[i].state ? MINT : DIM,
                     rom_slot_label(&state, i));
            } else {
                text(12, 6 + i, state.roms[i].state ? MINT : RED,
                     rom_slot_label(&state, i));
            }
        }
        text(2, 6 + slots, WHITE, "Clear ROM slots");

        text(2, 14, DIM, "Pick 16K/32K/48K/64K .ROM");
        text(2, 15, DIM, "Auto-loads from /ROMS or /");
        footer("Enter change   Esc back");

        /* Custom row highlight mapping: item 0 -> row 4, item 1.. -> row 5+item */
        for (;;) {
            byte row = sel == 0 ? 4 : (byte)(5 + sel);
            paint(1, row, 30, SELECT);
            byte k = key();
            paint(1, row, 30, sel == 0 ? GOLD : WHITE);
            if (sel == 0) {
                paint(2, 4, 9, ICE);
            } else if (sel <= slots) {
                byte s = sel - 1;
                if (state.machine == PROFILE_PENTAGON && s == 2) {
                    paint(12, row, 7, ICE);
                    paint(19, row, 12, state.roms[s].state ? MINT : DIM);
                } else {
                    paint(12, row, 19, state.roms[s].state ? MINT : RED);
                }
            }
            if (k == BACK) return;
            if (k == UP) sel = sel ? sel - 1 : count - 1;
            else if (k == DOWN) sel = sel + 1 == count ? 0 : sel + 1;
            else if (k == OK || k == RIGHT) break;
        }

        if (sel == 0) {
            select_profile_menu();
        } else if (sel <= slots) {
            byte slot = sel - 1;
            File picked;
            if (browse_files("Select ROM file", FILTER_ROM, 0, &picked)) {
                if (!rom_assign(&state, slot, &picked)) {
                    notice("Invalid ROM size for slot");
                }
            }
        } else {
            rom_clear_all(&state);
        }
    }
}

static void launch_now(void) {
    byte err = stage_and_commit(&state, show_progress);
    if (err != STAGE_OK) {
        show_stage_error(err);
    }
}

static void trdos_menu(void) {
    byte sel = 0;
    if (state.machine != PROFILE_PENTAGON) {
        state.machine = PROFILE_PENTAGON;
        state.psg_enable = 1;
        if (state.media_kind == MEDIA_TAP) state.media_kind = MEDIA_NONE;
        rom_clear_all(&state);
        if (sd_ready) scan_default_roms(&state);
    }

    for (;;) {
        title("TR-DOS / Pentagon 128");
        text(2, 4, ICE, "128/48 ROM");
        text(14, 4, rom_required_ready(&state, 0) ? MINT : RED,
             rom_slot_label(&state, 0));
        text(2, 5, ICE, "TR-DOS ROM");
        text(14, 5, state.roms[2].state ? MINT : RED,
             rom_slot_label(&state, 2));
        text(2, 6, ICE, "TRD disk");
        text(14, 6, state.media_kind == MEDIA_TRD ? GOLD : DIM,
             state.media_kind == MEDIA_TRD ? state.media_file.name : "None");

        text(2, 9, WHITE, "Select TRD disk (640K)");
        text(2, 10, WHITE, "Select Pentagon ROM");
        text(2, 11, WHITE, "Select TR-DOS ROM (slot 2)");
        text(2, 12, WHITE, "Eject TRD disk");
        text(2, 13, WHITE, "Start Pentagon + TR-DOS");

        text(2, 16, DIM, "Read-only drive A (655360B)");
        text(2, 17, DIM, "48 BASIC: RANDOMIZE USR 15616");
        footer("Enter select   Esc back");

        sel = choose(9, 5, sel);
        if (sel == 255) return;

        if (sel == 0) {
            File picked;
            if (browse_files("Select TRD disk", FILTER_TRD, 0, &picked)) {
                if (picked.size != TRD_EXACT_BYTES) {
                    notice("TRD must be 640K (655360B)");
                } else {
                    state.media_kind = MEDIA_TRD;
                    state.media_file = picked;
                }
            }
        } else if (sel == 1) {
            File picked;
            if (browse_files("Pentagon ROM", FILTER_ROM, 0, &picked)) {
                if (!rom_assign(&state, 0, &picked)) {
                    notice("Need 16K, 32K or 48K ROM");
                }
            }
        } else if (sel == 2) {
            File picked;
            if (browse_files("TR-DOS ROM", FILTER_ROM, 0, &picked)) {
                if (picked.size != ROM_SLOT_SIZE || !rom_assign(&state, 2, &picked)) {
                    notice("TR-DOS ROM must be 16K");
                }
            }
        } else if (sel == 3) {
            if (state.media_kind == MEDIA_TRD) state.media_kind = MEDIA_NONE;
        } else if (sel == 4) {
            if (state.media_kind != MEDIA_TRD) {
                notice("Select a 640K .TRD disk first");
            } else {
                launch_now();
            }
        }
    }
}

static const char *const input_map_names[] = {
    "Dual Sinclair", "P1 Kemp + P2 IF2", "Keyboard only", "P1 Custom+P2 IF2"
};
static const char *const btn_b_names[] = {
    "Off", "Space", "Sym Shift", "Kempston B2"
};

static const char *key_code_name(uint8_t code) {
    static const char *const names[40] = {
        "CAPS", "Z", "X", "C", "V",
        "A", "S", "D", "F", "G",
        "Q", "W", "E", "R", "T",
        "1", "2", "3", "4", "5",
        "0", "9", "8", "7", "6",
        "P", "O", "I", "U", "Y",
        "ENTER", "L", "K", "J", "H",
        "SPACE", "SYM", "M", "N", "B"
    };
    uint8_t row = (uint8_t)((code >> 3) & 7u);
    uint8_t col = (uint8_t)(code & 7u);
    if (col >= 5u) return "Off";
    return names[row * 5u + col];
}

static uint8_t capture_spectrum_key(void) {
    wait_release();
    for (;;) {
        byte rows[8];
        if (read_joysticks() & 32) return 0x3fu; /* Joy B = Unmapped/Off */
        rows[0] = keys0; rows[1] = keys1; rows[2] = keys2; rows[3] = keys3;
        rows[4] = keys4; rows[5] = keys5; rows[6] = keys6; rows[7] = keys7;
        for (byte r = 0; r < 8; ++r) {
            if (!rows[r]) continue;
            for (byte c = 0; c < 5; ++c) {
                if (rows[r] & (1u << c)) {
                    uint8_t code = (uint8_t)((r << 3) | c);
                    wait_release();
                    return code;
                }
            }
        }
    }
}

static void remap_joy1_menu(void) {
    static const char *const labels[6] = {
        "Joy 1 Up", "Joy 1 Down", "Joy 1 Left",
        "Joy 1 Right", "Joy 1 Fire A", "Joy 1 Fire B"
    };
    byte sel = 0;
    for (;;) {
        title("Remap Joy 1 (Custom)");
        for (byte i = 0; i < 6; ++i) {
            text(2, (byte)(4 + i), WHITE, labels[i]);
            text(18, (byte)(4 + i), GOLD, key_code_name(state.joy1_custom[i]));
        }
        text(2, 11, ICE, "Preset: QAOP + Space/Ent");
        text(2, 12, ICE, "Preset: Sinclair 67890");
        text(2, 13, ICE, "Preset: Cursor 56780");
        text(2, 14, ICE, "Preset: WASD + Space/Ent");

        text(2, 17, DIM, "Active when Input map is set");
        text(2, 18, DIM, "to P1 Custom+P2 IF2.");
        footer("Enter bind/preset  Esc back");

        /* Map item 0..5 -> row 4..9, item 6..9 -> row 11..14 */
        for (;;) {
            byte row = sel < 6 ? (byte)(4 + sel) : (byte)(5 + sel);
            paint(1, row, 30, SELECT);
            byte k = key();
            paint(1, row, 30, sel < 6 ? WHITE : ICE);
            if (sel < 6) paint(18, row, 12, GOLD);
            if (k == BACK) return;
            if (k == UP) sel = sel ? (byte)(sel - 1) : 9;
            else if (k == DOWN) sel = sel == 9 ? 0 : (byte)(sel + 1);
            else if (k == OK || k == RIGHT) break;
        }

        if (sel < 6) {
            line(20, MINT, "Press any key (Joy B = Off)");
            state.joy1_custom[sel] = capture_spectrum_key();
            state.input_map = 3;
        } else {
            joy1_apply_preset(&state, (byte)(sel - 6));
            state.input_map = 3;
            notice("Preset applied (Custom map)");
        }
    }
}

static void apps_menu(void) {
    File entry, picked;
    uint32_t apps_cluster = 0;
    byte res;
    if (!sd_ready) {
        sd_ready = sd_remount_fat();
        if (!sd_ready) {
            notice("No readable FAT SD card");
            return;
        }
    }
    if (dir_open(0)) {
        while ((res = dir_next(&entry)) == 1) {
            if (entry.dir && strcmp(entry.name, "APPS") == 0) {
                apps_cluster = entry.cluster;
                break;
            }
        }
    }
    if (!browse_files_at(apps_cluster ? "SD apps (/APPS)" : "SD apps (Root)",
                         apps_cluster, FILTER_BIN, 0, &picked)) {
        return;
    }
    if (!run_sd_app(&picked, show_progress)) {
        notice("Bad .BIN size or CRC error");
    }
}

static void open_savemgr(void) {
    if (!sd_ready) {
        sd_ready = sd_remount_fat();
        if (!sd_ready) {
            notice("No readable FAT SD card");
            return;
        }
    }
    state_save(&state);
    if (!launch_savemgr(show_progress)) {
        notice("Copy /APPS/SAVEMGR.BIN to SD");
    }
}

void tools(void) {
    static const char *const vol_names[4] = {
        "100% PgUp/Dn",
        "75%  PgUp/Dn",
        "50%  PgUp/Dn",
        "25%  PgUp/Dn"
    };
    byte sel = 0;
    for (;;) {
        state_clamp_inputs(&state);
        title("Settings and tools");

        text(2, 3, WHITE, "Input map");
        text(14, 3, GOLD, input_map_names[state.input_map]);

        text(2, 4, WHITE, "Remap Joy 1");
        text(14, 4, state.input_map == 3 ? MINT : DIM,
             state.input_map == 3 ? "Custom active" : "Edit / presets");

        text(2, 5, WHITE, "Joy 1 B");
        text(14, 5, state.input_map == 3 ? DIM : GOLD,
             state.input_map == 3 ? "Via Custom" : btn_b_names[state.joy1_b]);

        text(2, 6, WHITE, "Joy 2 B");
        text(14, 6, GOLD, btn_b_names[state.joy2_b]);

        text(2, 7, WHITE, "AY sound");
        text(14, 7, GOLD, state.psg_enable ? "Enabled" : "Disabled");

        text(2, 8, WHITE, "CPU speed");
        text(14, 8, GOLD, state.turbo_mode ? "Turbo (F11)" : "Normal (F11)");

        text(2, 9, WHITE, "Volume");
        text(14, 9, GOLD, vol_names[state.vol_preset & 3]);

        text(2, 10, WHITE, "DivMMC");
        text(14, 10, state.divmmc_en ? MINT : GOLD,
             state.divmmc_en ? "On (esxDOS)" : "Off");

        text(2, 11, WHITE, "Eject media");
        text(2, 12, WHITE, "Input monitor");
        text(2, 13, WHITE, "VGA test pattern");
        text(2, 14, WHITE, "Speaker check");
        text(2, 15, WHITE, "Retry SD card");
        text(2, 16, WHITE, "SD apps (/APPS)");
        text(2, 17, WHITE, "Core recovery guide");
        text(2, 18, WHITE, "About & credits");

        text(2, 19, DIM, "F8 sav F9 tap F11 turbo");
        text(2, 20, DIM, "PgUp/Dn vol  F12/Ctrl+F12");
        footer("Enter toggle/run   Esc back");

        sel = choose(3, 16, sel);
        if (sel == CHOOSE_BACK) return;
        if (sel == CHOOSE_F8) continue;

        if (sel == 0) {
            state.input_map = (state.input_map + 1) & 3;
            state_clamp_inputs(&state);
        } else if (sel == 1) {
            remap_joy1_menu();
        } else if (sel == 2) {
            if (state.input_map != 3) {
                byte limit = state.input_map == 1 ? 4 : 3;
                state.joy1_b = (state.joy1_b + 1) % limit;
            }
        } else if (sel == 3) {
            state.joy2_b = (state.joy2_b + 1) % 3;
        } else if (sel == 4) {
            state.psg_enable = !state.psg_enable;
        } else if (sel == 5) {
            state.turbo_mode = !state.turbo_mode;
        } else if (sel == 6) {
            state.vol_preset = (state.vol_preset + 1) & 3;
        } else if (sel == 7) {
            state.divmmc_en = !state.divmmc_en;
        } else if (sel == 8) {
            state.media_kind = MEDIA_NONE;
            notice("Media ejected");
        } else if (sel == 9) {
            input_test();
        } else if (sel == 10) {
            video_test();
        } else if (sel == 11) {
            sound_test();
        } else if (sel == 12) {
            sd_ready = sd_remount_fat();
            if (sd_ready) {
                state.media_kind = MEDIA_NONE;
                rom_clear_all(&state);
                scan_default_roms(&state);
                notice("SD card mounted");
            } else {
                notice("SD mount failed");
            }
        } else if (sel == 13) {
            apps_menu();
        } else if (sel == 14) {
            recovery();
        } else if (sel == 15) {
            about_credits(MENU_VERSION);
        }
    }
}

void main(void) {
    clear_f8_latch();
    sd_ready = mount();
    if (!state_restore(&state)) {
        state_defaults(&state, 0);
        if (sd_ready) scan_default_roms(&state);
    }

    byte frozen = nmi_is_frozen();
    byte sel = frozen ? 6 : 0;
    for (;;) {
        const Profile *p = &profiles[state.machine];
        frozen = nmi_is_frozen();
        title("TRHMSX Spectrum " MENU_VERSION);

        text(2, 4, ICE, "Machine");
        text(12, 4, WHITE, p->name);

        text(2, 5, ICE, "ROM");
        text(12, 5, rom_required_ready(&state, 0) ? MINT : GOLD,
             rom_required_ready(&state, 0) ? rom_slot_label(&state, 0)
                                           : "Select ROM");

        text(2, 6, ICE, "Media");
        if (state.media_kind == MEDIA_TAP) {
            text(12, 6, GOLD, state.media_file.name);
            text(26, 6, DIM, "TAP");
        } else if (state.media_kind == MEDIA_TRD) {
            text(12, 6, GOLD, state.media_file.name);
            text(26, 6, DIM, "TRD");
        } else if (state.media_kind == MEDIA_SNA) {
            text(12, 6, MINT, state.media_file.name);
            text(26, 6, DIM, "SNA");
        } else if (state.media_kind == MEDIA_Z80) {
            text(12, 6, MINT, state.media_file.name);
            text(26, 6, DIM, "Z80");
        } else {
            text(12, 6, DIM, "None");
        }

        text(2, 9, WHITE, "Start machine");
        text(2, 10, WHITE, "Browse SD card");
        text(2, 11, WHITE, "Machine and ROM");
        text(2, 12, WHITE, "TR-DOS");
        text(2, 13, WHITE, "Save / Load states");
        text(2, 14, WHITE, "Settings and tools");
        if (frozen) {
            text(2, 15, MINT, "Resume game");
        }

        if (frozen) {
            text(2, 18, MINT, "Frozen: press F8 to resume");
        } else if (!sd_ready) {
            text(2, 18, RED, "SD offline: use Tools > Retry");
        } else if (state.media_kind == MEDIA_TAP) {
            text(2, 18, DIM, "Guest: LOAD \"\" then F9 play");
        } else if (state.media_kind == MEDIA_TRD) {
            text(2, 18, DIM, "Guest: RANDOMIZE USR 15616");
        } else if (state.media_kind == MEDIA_SNA || state.media_kind == MEDIA_Z80) {
            text(2, 18, MINT, "Snapshot ready: Start machine");
        }
        footer(frozen ? "F8 resume  Enter sel  Esc back"
                      : "Up/Down  Enter sel  Esc back");

        sel = choose(9, frozen ? 7 : 6, sel);
        if (sel == CHOOSE_F8) {
            if (frozen) {
                if (!resume_frozen_game(&state))
                    notice("Resume failed");
            }
            sel = frozen ? 6 : 0;
            continue;
        }
        if (sel == CHOOSE_BACK) {
            sel = 0;
            continue;
        }
        if (sel == 0) launch_now();
        else if (sel == 1) browse_sd_menu();
        else if (sel == 2) machine_and_rom_menu();
        else if (sel == 3) trdos_menu();
        else if (sel == 4) open_savemgr();
        else if (sel == 5) tools();
        else if (sel == 6) {
            if (!resume_frozen_game(&state))
                notice("Resume failed");
        }
    }
}
