/* Behavioral SPI Mode-0 SDv1 / SDv2 SDSC / SDHC card model on boot ports F2h/F3h.
 *
 * Matches rtl/storage/boot_spi_bridge.v + rtl/storage/raw_spi_master.v:
 *   Port F2h write: [0]=cs_n (1=deselected, 0=selected), [1]=fast_clk
 *   Port F2h read : {5'b00000, fast_clk, cs_n, busy=0}
 *   Port F3h write: full-duplex 8-bit shift of tx byte
 *   Port F3h read : last shifted rx byte
 *
 * Supported SD SPI commands:
 *   CMD0 (0x40), CMD8 (0x48), CMD16 (0x50), CMD17 (0x51), CMD24 (0x58),
 *   CMD55 (0x77), ACMD41 (0x69), CMD58 (0x7A).
 */
#ifndef TRH_SD_SPI_MODEL_H
#define TRH_SD_SPI_MODEL_H

#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

enum {
    SD_MODE_V1   = -1,
    SD_MODE_SDSC =  0,
    SD_MODE_SDHC =  1
};

enum {
    SD_ST_CMD         = 0,
    SD_ST_RESP        = 1,
    SD_ST_WAIT_WR_TOK = 2,
    SD_ST_WR_DATA     = 3,
    SD_ST_WR_CRC      = 4
};

typedef struct {
    FILE *card;
    int mode;            /* SD_MODE_SDHC, SD_MODE_SDSC, or SD_MODE_V1 */
    int fail_first;      /* if non-zero, fail CMD0 on first init attempt */
    int initialized;
    int app_cmd;
    int acmd41_polls;
    int next_after_resp;
    unsigned idle_clocks;
    unsigned init_count;
    unsigned cmd17_count;
    unsigned cmd24_count;

    uint8_t ctrl;        /* bit 0 = cs_n, bit 1 = fast_clk */
    uint8_t rx_byte;

    int state;
    uint8_t cmd_buf[6];
    unsigned cmd_pos;
    uint8_t resp_buf[520];
    unsigned resp_len;
    unsigned resp_pos;

    uint64_t write_offset;
    uint8_t write_buf[512];
    unsigned write_pos;
    unsigned write_crc_pos;
} SdSpiModel;

static void sd_spi_init(SdSpiModel *sd, FILE *card, int mode, int fail_first) {
    memset(sd, 0, sizeof *sd);
    sd->card = card;
    sd->mode = mode;
    sd->fail_first = fail_first;
    sd->ctrl = 0x01; /* CS=1, slow clock */
    sd->rx_byte = 0xff;
    sd->state = SD_ST_CMD;
}

static void sd_spi_write_ctrl(SdSpiModel *sd, uint8_t data) {
    uint8_t prev_cs = sd->ctrl & 1u;
    uint8_t next_cs = data & 1u;
    sd->ctrl = data & 3u;
    if (prev_cs != next_cs) {
        sd->state = SD_ST_CMD;
        sd->cmd_pos = 0;
        sd->resp_len = 0;
        sd->resp_pos = 0;
        sd->next_after_resp = SD_ST_CMD;
    }
}

static uint8_t sd_spi_read_ctrl(const SdSpiModel *sd) {
    /* {5'b00000, fast_clk_reg, cs_n_reg, busy=0} */
    return (uint8_t)((sd->ctrl & 3u) << 1);
}

static void sd_spi_queue_resp(SdSpiModel *sd, const uint8_t *bytes, unsigned len, int next_state) {
    assert(len <= sizeof sd->resp_buf);
    memcpy(sd->resp_buf, bytes, len);
    sd->resp_len = len;
    sd->resp_pos = 0;
    sd->next_after_resp = next_state;
    sd->state = SD_ST_RESP;
}

static void sd_spi_exec_cmd(SdSpiModel *sd) {
    uint8_t cmd = sd->cmd_buf[0] & 0x3fu;
    uint32_t arg = ((uint32_t)sd->cmd_buf[1] << 24) |
                   ((uint32_t)sd->cmd_buf[2] << 16) |
                   ((uint32_t)sd->cmd_buf[3] << 8)  |
                   (uint32_t)sd->cmd_buf[4];
    uint8_t crc = sd->cmd_buf[5];
    uint8_t r[8];

    if (sd->app_cmd && cmd == 41) {
        sd->app_cmd = 0;
        if (sd->acmd41_polls++ == 0) {
            r[0] = 0xff; r[1] = 0x01; /* Busy on first poll */
        } else {
            sd->initialized = 1;
            r[0] = 0xff; r[1] = 0x00; /* Ready */
        }
        sd_spi_queue_resp(sd, r, 2, SD_ST_CMD);
        return;
    }
    sd->app_cmd = 0;

    switch (cmd) {
        case 0: /* CMD0: GO_IDLE_STATE */
            assert(sd->idle_clocks >= 74);
            assert(arg == 0 && crc == 0x95);
            sd->init_count++;
            sd->initialized = 0;
            sd->acmd41_polls = 0;
            if (sd->fail_first && sd->init_count == 1) {
                r[0] = 0xff; r[1] = 0xff;
            } else {
                r[0] = 0xff; r[1] = 0x01;
            }
            sd_spi_queue_resp(sd, r, 2, SD_ST_CMD);
            break;

        case 8: /* CMD8: SEND_IF_COND */
            assert(arg == 0x000001aaUL && crc == 0x87);
            if (sd->mode == SD_MODE_V1) {
                r[0] = 0xff; r[1] = 0x05; /* Illegal command */
                sd_spi_queue_resp(sd, r, 2, SD_ST_CMD);
            } else {
                r[0] = 0xff; r[1] = 0x01;
                r[2] = 0x00; r[3] = 0x00; r[4] = 0x01; r[5] = 0xaa;
                sd_spi_queue_resp(sd, r, 6, SD_ST_CMD);
            }
            break;

        case 55: /* CMD55: APP_CMD */
            sd->app_cmd = 1;
            r[0] = 0xff; r[1] = sd->initialized ? 0x00 : 0x01;
            sd_spi_queue_resp(sd, r, 2, SD_ST_CMD);
            break;

        case 58: /* CMD58: READ_OCR */
            assert(sd->initialized);
            r[0] = 0xff; r[1] = 0x00;
            r[2] = (sd->mode == SD_MODE_SDHC) ? 0xc0 : 0x80;
            r[3] = 0xff; r[4] = 0x80; r[5] = 0x00;
            sd_spi_queue_resp(sd, r, 6, SD_ST_CMD);
            break;

        case 16: /* CMD16: SET_BLOCKLEN */
            assert(sd->initialized && arg == 512u);
            r[0] = 0xff; r[1] = 0x00;
            sd_spi_queue_resp(sd, r, 2, SD_ST_CMD);
            break;

        case 17: { /* CMD17: READ_SINGLE_BLOCK */
            assert(sd->initialized && (sd->ctrl & 2u));
            uint64_t off;
            if (sd->mode == SD_MODE_SDHC) {
                off = (uint64_t)arg * 512ULL;
            } else {
                assert((arg & 511u) == 0);
                off = (uint64_t)arg;
            }
            sd->resp_buf[0] = 0xff;
            if (fseek(sd->card, (long)off, SEEK_SET) == 0 &&
                fread(sd->resp_buf + 4, 1, 512, sd->card) == 512) {
                sd->resp_buf[1] = 0x00; /* R1 OK */
                sd->resp_buf[2] = 0xff; /* Nac gap */
                sd->resp_buf[3] = 0xfe; /* Start block token */
                sd->resp_buf[516] = 0xaa;
                sd->resp_buf[517] = 0x55;
                sd->resp_len = 518;
                sd->resp_pos = 0;
                sd->next_after_resp = SD_ST_CMD;
                sd->state = SD_ST_RESP;
                sd->cmd17_count++;
            } else {
                r[0] = 0xff; r[1] = 0x40; /* Parameter/address error */
                sd_spi_queue_resp(sd, r, 2, SD_ST_CMD);
            }
            break;
        }

        case 24: { /* CMD24: WRITE_BLOCK */
            assert(sd->initialized && (sd->ctrl & 2u));
            uint64_t off;
            if (sd->mode == SD_MODE_SDHC) {
                off = (uint64_t)arg * 512ULL;
            } else {
                assert((arg & 511u) == 0);
                off = (uint64_t)arg;
            }
            sd->write_offset = off;
            sd->write_pos = 0;
            sd->write_crc_pos = 0;
            r[0] = 0xff; r[1] = 0x00;
            sd_spi_queue_resp(sd, r, 2, SD_ST_WAIT_WR_TOK);
            break;
        }

        default:
            fprintf(stderr, "sd_spi_model: unexpected CMD%u arg=%08x crc=%02x\n", cmd, arg, crc);
            assert(0 && "Unexpected SD SPI command");
    }
}

static void sd_spi_write_data(SdSpiModel *sd, uint8_t tx) {
    if (sd->ctrl & 1u) {
        /* CS high: count power-up idle clocks, MISO idle high */
        sd->idle_clocks += 8;
        sd->rx_byte = 0xff;
        return;
    }

    switch (sd->state) {
        case SD_ST_CMD:
            sd->rx_byte = 0xff;
            if (sd->cmd_pos == 0) {
                if (tx == 0xff) break;
                assert((tx & 0xc0u) == 0x40u);
            }
            sd->cmd_buf[sd->cmd_pos++] = tx;
            if (sd->cmd_pos == 6) {
                sd->cmd_pos = 0;
                sd_spi_exec_cmd(sd);
            }
            break;

        case SD_ST_RESP:
            sd->rx_byte = sd->resp_buf[sd->resp_pos++];
            if (sd->resp_pos >= sd->resp_len) {
                sd->state = sd->next_after_resp;
                sd->next_after_resp = SD_ST_CMD;
            }
            break;

        case SD_ST_WAIT_WR_TOK:
            sd->rx_byte = 0xff;
            if (tx == 0xfe) {
                sd->write_pos = 0;
                sd->state = SD_ST_WR_DATA;
            }
            break;

        case SD_ST_WR_DATA:
            sd->rx_byte = 0xff;
            sd->write_buf[sd->write_pos++] = tx;
            if (sd->write_pos == 512) {
                sd->write_crc_pos = 0;
                sd->state = SD_ST_WR_CRC;
            }
            break;

        case SD_ST_WR_CRC:
            sd->rx_byte = 0xff;
            if (++sd->write_crc_pos == 2) {
                uint8_t wr_resp[4];
                if (fseek(sd->card, (long)sd->write_offset, SEEK_SET) == 0 &&
                    fwrite(sd->write_buf, 1, 512, sd->card) == 512 &&
                    fflush(sd->card) == 0) {
                    sd->cmd24_count++;
                    wr_resp[0] = 0x05; /* Data accepted */
                    wr_resp[1] = 0x00; /* Busy programming */
                    wr_resp[2] = 0x00; /* Busy programming */
                    wr_resp[3] = 0xff; /* Ready */
                    sd_spi_queue_resp(sd, wr_resp, 4, SD_ST_CMD);
                } else {
                    wr_resp[0] = 0x0d; /* Write error */
                    wr_resp[1] = 0xff;
                    sd_spi_queue_resp(sd, wr_resp, 2, SD_ST_CMD);
                }
            }
            break;

        default:
            sd->rx_byte = 0xff;
            break;
    }
}

static uint8_t sd_spi_read_data(const SdSpiModel *sd) {
    return sd->rx_byte;
}

#endif
