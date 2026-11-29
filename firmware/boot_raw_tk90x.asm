; Milestone 1: read a raw 16 KiB TK90X ROM from sectors 1 through 32.
        org 0000h

SD_LBA0       equ 0D0h
SD_LBA1       equ 0D1h
SD_LBA2       equ 0D2h
SD_LBA3       equ 0D3h
SD_STATUS     equ 0D4h
SD_DATA       equ 0D5h
DMA_ADDR0     equ 0D6h
DMA_ADDR1     equ 0D7h
DMA_ADDR2     equ 0D8h
DMA_DATA      equ 0D9h
BOOT_CONFIG   equ 0DAh
BOOT_PROFILE  equ 0DBh
BOOT_OPTIONS  equ 0DCh
BOOT_DIAG     equ 0DDh
BOOT_COMMIT   equ 0DEh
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

        ; DMA increments across all 32 sectors of staging slot 0.
        xor a
        out (DMA_ADDR0),a
        out (DMA_ADDR1),a
        ld a,03h
        out (DMA_ADDR2),a
        ld e,1
read_sector:
        ld a,e
        out (SD_LBA0),a
        xor a
        out (SD_LBA1),a
        out (SD_LBA2),a
        out (SD_LBA3),a
        inc a
        out (SD_STATUS),a
wait_sd:
        in a,(SD_STATUS)
        bit 0,a
        jr nz,wait_sd
        cp 06h
        jr nz,fail

        ld hl,SECTOR_BUFFER
        ld c,SD_DATA
        ld b,0
        inir
        inir
        call write_sector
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
fail:
        out (BOOT_DIAG),a
        ld a,02h
        out (BORDER),a
halt_loader:
        halt

write_sector:
        ld hl,SECTOR_BUFFER
        ld c,DMA_DATA
        ld b,0
        otir
        otir
        ret
