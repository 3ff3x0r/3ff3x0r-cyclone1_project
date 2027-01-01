    DEVICE ZXSPECTRUMNEXT
    ORG $8000
start:
    di
    ld hl,0
    add hl,sp
    ld (results),hl
    ld sp,$be00

    ; Record the initial 16 KiB windows before the display changes.
    ld a,($4000)
    ld (results+3),a
    ld a,($7fff)
    ld (results+2),a
    ld a,($c000)
    ld (results+5),a
    ld a,($ffff)
    ld (results+4),a

    ; Each page has a unique pair of bytes in its NEX payload.
    ; Record the first byte as the high half of the displayed word.
    MACRO endpoints base,offset
        ld a,(base)
        ld (results+offset+1),a
        ld a,(base+8191)
        ld (results+offset),a
    ENDM

    MACRO probe_reg pageNum,slotNum,base,offset,tag
        nextreg $50+slotNum,pageNum
        endpoints base,offset
        ld a,tag
        ld (base+$100),a
    ENDM
    INCLUDE "reg.asm"

    ; Only read tags after all writes, so page aliases are visible.
    MACRO probe_port pageNum,slotNum,base,offset
        ld bc,$243b
        ld a,$50+slotNum
        out (c),a
        inc b
        ld a,pageNum
        out (c),a
        endpoints base,offset+2
        ld a,(base+$100)
        ld (results+offset+4),a
    ENDM
    INCLUDE "port.asm"

    ld hl,screen
    ld de,$4000
    ld bc,6912
    ldir
    ld ix,rows
    ld b,(rows_end-rows)/10
check:
    push bc
    ld l,(ix+0)
    ld h,(ix+1)
    push hl
    pop iy
    ld l,(ix+4)
    ld h,(ix+5)
    ld a,16             ; Y
    ld (status),a
    call draw_pair
    inc hl
    ld a,(ix+8)
    cp 1
    jr z,mark
    inc iy
    inc iy
    call draw_pair
    inc hl
    ld a,(iy+2)
    cp (ix+9)
    call nz,bad
    ld a,(iy+2)
    call hexbyte
mark:
    ld l,(ix+4)
    ld h,(ix+5)
    ld de,13
    add hl,de
    ld a,(status)
    call glyph
    ld l,(ix+6)
    ld h,(ix+7)
    ld de,13
    add hl,de
    ld a,(status)
    cp 16
    ld (hl),$44
    jr z,next
    ld (hl),$57
next:
    ld de,10
    add ix,de
    pop bc
    djnz check
    ld a,(border)
    out ($fe),a
    cp 4
    ld de,passed
    ld c,$44
    jr z,summary
    ld de,failed
    ld c,$57
summary:
    ld hl,$50a9         ; row 21, column 9
    ld b,4
letters:
    ld a,(de)
    inc de
    push bc
    push de
    call glyph
    pop de
    pop bc
    djnz letters
    ld hl,$5aa9
    ld b,4
colors:
    ld (hl),c
    inc hl
    djnz colors
    jr $

; Highlight the exact byte(s) whose value differs.
draw_pair:
    ld a,(iy+1)
    cp (ix+3)
    call nz,bad
    ld a,(iy+1)
    call hexbyte
    ld a,(iy+0)
    cp (ix+2)
    call nz,bad
    ld a,(iy+0)
    jp hexbyte
bad:
    ld a,17             ; N
    ld (status),a
    ld a,2
    ld (border),a
    push hl
    ld a,h
    and 24
    rrca
    rrca
    rrca
    add a,$58
    ld h,a
    ld (hl),$57
    inc hl
    ld (hl),$57
    pop hl
    ret

hexbyte:
    push af
    rrca
    rrca
    rrca
    rrca
    and 15
    call glyph
    pop af
    and 15
glyph:
    push hl
    ld e,a
    ld d,0
    ex de,hl
    add hl,hl
    add hl,hl
    add hl,hl
    ld bc,font
    add hl,bc
    ld b,8
draw:
    ld a,(hl)
    ld (de),a
    inc hl
    inc d
    djnz draw
    pop hl
    inc hl
    ret
border: db 4
status: db 16
results: ds 6+16*5,0
rows:
    INCLUDE "rows.asm"
rows_end:
    ASSERT rows_end-rows == 19*10
font:
    INCBIN "digits.bin"
passed: db 18,10,19,19
failed: db 15,10,20,21
screen:
    INCBIN "screen.bin"
    ASSERT $ < $be00
    INCLUDE "markers.asm"
    SAVENEX OPEN "BANKTEST.NEX",start,$bf00
    ; Bank 63 requires the larger NEX RAM flag even though we fit in 1 MiB.
    SAVENEX CFG 0,0,0,1
    SAVENEX BANK 5,2,0,7,8,13,14,15,63
    SAVENEX CLOSE
