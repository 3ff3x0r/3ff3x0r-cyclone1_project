; Milestone 1: read a raw 16 KiB TK90X ROM from sectors 1 through 32
; using raw_spi_master on ports F2h (control) and F3h (data).
        org 0000h

DMA_ADDR0     equ 0D6h
DMA_ADDR1     equ 0D7h
DMA_ADDR2     equ 0D8h
DMA_DATA      equ 0D9h
BOOT_CONFIG   equ 0DAh
BOOT_PROFILE  equ 0DBh
BOOT_OPTIONS  equ 0DCh
BOOT_DIAG     equ 0DDh
BOOT_COMMIT   equ 0DEh
SPI_CTRL      equ 0F2h
SPI_DATA      equ 0F3h
BORDER        equ 0FEh
SECTOR_BUFFER equ 6000h

        di
        ld a,01h
        out (BORDER),a
        xor a
        out (BOOT_DIAG),a

        ; A failed promotion may have already reset the CPU.
        in a,(BOOT_CONFIG)
        bit 6,a
        jr z,wait_ready
        in a,(BOOT_PROFILE)
        or a
        jp nz,fail

wait_ready:
        in a,(BOOT_CONFIG)
        and 18h
        cp 18h
        jr nz,wait_ready
        ld sp,0FFFFh

        ; Power-up: CS=1, slow clock (~398 kHz), send 80 dummy clocks (10 bytes).
        ld a,01h
        out (SPI_CTRL),a
        ld b,10
init_clks:
        call spi_rx
        djnz init_clks

        ; CMD0 (GO_IDLE_STATE): 40 00 00 00 00 95 -> expect R1 = 01h
        xor a
        out (SPI_CTRL),a
        ld a,40h
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        ld a,95h
        call spi_tx
        call sd_wait_r1
        call sd_desel_slow
        cp 01h
        jp nz,sd_fail

        ; CMD8 (SEND_IF_COND): 48 00 00 01 AA 87 -> expect R1 = 01h + 4 bytes
        xor a
        out (SPI_CTRL),a
        ld a,48h
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        ld a,01h
        call spi_tx
        ld a,0AAh
        call spi_tx
        ld a,87h
        call spi_tx
        call sd_wait_r1
        cp 01h
        jp nz,sd_fail
        call spi_rx
        call spi_rx
        call spi_rx
        call spi_rx
        call sd_desel_slow
        cp 0AAh
        jp nz,sd_fail

        ; CMD55 + ACMD41 (HCS=1) until R1 == 00h
acmd41_loop:
        xor a
        out (SPI_CTRL),a
        ld a,77h
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        ld a,65h
        call spi_tx
        call sd_wait_r1
        call sd_desel_slow

        xor a
        out (SPI_CTRL),a
        ld a,69h
        call spi_tx
        ld a,40h
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        ld a,77h
        call spi_tx
        call sd_wait_r1
        call sd_desel_slow
        or a
        jr z,acmd41_ok
        cp 01h
        jp nz,sd_fail
        jr acmd41_loop

acmd41_ok:
        ; CMD58 (READ_OCR): 7A 00 00 00 00 FD -> expect R1 = 00h + 4 bytes
        xor a
        out (SPI_CTRL),a
        ld a,7Ah
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        ld a,0FDh
        call spi_tx
        call sd_wait_r1
        or a
        jp nz,sd_fail
        call spi_rx
        call spi_rx
        call spi_rx
        call spi_rx
        call sd_desel_slow

        ; Switch to fast SPI clock (~21.5 MHz), CS=1
        ld a,03h
        out (SPI_CTRL),a

        ; DMA increments across all 32 sectors of staging slot 0.
        xor a
        out (DMA_ADDR0),a
        out (DMA_ADDR1),a
        ld a,03h
        out (DMA_ADDR2),a
        ld e,1
read_sector:
        ld a,02h
        out (SPI_CTRL),a
        ld a,51h
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        xor a
        call spi_tx
        ld a,e
        call spi_tx
        ld a,0FFh
        call spi_tx
        call sd_wait_r1
        or a
        jp nz,sd_fail

        ; Wait for data start token 0xFE
        ld b,0
wait_tok:
        call spi_rx
        cp 0FFh
        jr nz,got_tok
        djnz wait_tok
        ld a,42h
        jp fail
got_tok:
        cp 0FEh
        jp nz,sd_fail

        ; Stream 512 bytes directly from SPI_DATA (F3h) to DMA_DATA (D9h).
        push de
        ld c,SPI_DATA
        ld e,0FFh
        ld d,2
rd_half:
        ld b,128
rd_stream:
        out (c),e
        in a,(SPI_DATA)
        out (DMA_DATA),a
        out (c),e
        in a,(SPI_DATA)
        out (DMA_DATA),a
        djnz rd_stream
        dec d
        jr nz,rd_half
        pop de

        ; Discard 2 CRC16 bytes and deselect with 8 idle clocks
        call spi_rx
        call spi_rx
        ld a,03h
        out (SPI_CTRL),a
        call spi_rx

        inc e
        ld a,e
        cp 33
        jr nz,read_sector

        ; Propagate one zero through the 512-byte scratch buffer.
        ld hl,SECTOR_BUFFER
        ld (hl),0
        ld de,SECTOR_BUFFER
        inc de
        ld bc,511
        ldir

        ; Clear all of physical bank 5, including the half outside the CPU window.
        xor a
        out (DMA_ADDR0),a
        ld a,40h
        out (DMA_ADDR1),a
        ld a,01h
        out (DMA_ADDR2),a
        ld e,32
clear_bank:
        call write_sector
        dec e
        jr nz,clear_bank

wait_commit_ready:
        in a,(BOOT_CONFIG)
        bit 5,a
        jr z,wait_commit_ready
        ld a,61h              ; 48 KiB RAM, TK90X 60 Hz, fixed 48K paging
        out (BOOT_CONFIG),a
        ld a,71h              ; TK90X, ROM slot 0 valid
        out (BOOT_PROFILE),a
        xor a
        out (BOOT_OPTIONS),a
        ld a,07h              ; RAM initialized, ROM staged, commit valid
        out (BOOT_COMMIT),a

        ; Successful promotion resets the CPU and removes the boot overlay.
wait_commit_done:
        in a,(BOOT_CONFIG)
        bit 6,a
        jr z,wait_commit_done
        in a,(BOOT_PROFILE)
        or a
        jr z,halt_loader
        jr fail

sd_fail:
        ld a,42h
fail:
        out (BOOT_DIAG),a
        ld a,02h
        out (BORDER),a
halt_loader:
        halt

spi_rx:
        ld a,0FFh
spi_tx:
        out (SPI_DATA),a
spi_wait:
        in a,(SPI_CTRL)
        bit 0,a
        jr nz,spi_wait
        in a,(SPI_DATA)
        ret

sd_wait_r1:
        ld b,16
r1_loop:
        call spi_rx
        bit 7,a
        jr z,r1_done
        djnz r1_loop
r1_done:
        ret

sd_desel_slow:
        push de
        ld d,a
        ld a,01h
        out (SPI_CTRL),a
        call spi_rx
        ld a,d
        pop de
        ret

write_sector:
        ld hl,SECTOR_BUFFER
        ld c,DMA_DATA
        ld b,0
        otir
        otir
        ret
