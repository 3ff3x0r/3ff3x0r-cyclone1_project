; Assemble in a scratch directory with sjasmplus sprites.asm
    DEVICE ZXSPECTRUM48
    ORG $8000
start:
    di
    ld sp,$be00
    xor a
    out ($fe),a
    ld hl,$4000
    ld de,$4001
    ld bc,6143
    ld (hl),a
    ldir
    ld hl,$5800
    ld de,$5801
    ld bc,767
    ld (hl),$0f
    ldir
    ; Alternating bright cyan paper columns show through transparent pixels.
    ld hl,$5800
    ld b,192
stripe:
    ld (hl),$77
    ld de,4
    add hl,de
    djnz stripe

    ld bc,$303b
    xor a
    out (c),a
    ld hl,arrow
    ld bc,$005b
    otir
    ; Use the last 4-bit pattern in the last hardware slot.
    ld bc,$303b
    ld a,$bf
    out (c),a
    ld hl,diamond
    ld bc,$805b
    otir
    ld bc,$243b
    ld a,$15
    out (c),a
    inc b
    ld a,1
    out (c),a
    im 1
    ei
    ld d,0
frame:
    halt
    ld bc,$303b
    xor a
    out (c),a
    ld c,$57
    ld a,d
    out (c),a
    ld a,120
    out (c),a
    xor a
    out (c),a
    ld a,$80
    out (c),a
    ; Lower arrow points left.
    ld a,d
    cpl
    out (c),a
    ld a,144
    out (c),a
    ld a,8
    out (c),a
    ld a,$80
    out (c),a
    ld bc,$303b
    ld a,127
    out (c),a
    ld c,$57
    ld a,152
    out (c),a
    ld a,120
    out (c),a
    ld a,$e0
    out (c),a
    ld a,$ff
    out (c),a
    ld a,$c0
    out (c),a
    inc d
    jr frame

arrow:
    DUP 16,y
        DUP 16,x
            IF (x < 9 && y >= 6 && y <= 9) || (x >= 8 && x+y <= 22 && x-y <= 7)
                db $fc
            ELSE
                db $e3
            ENDIF
        EDUP
    EDUP
diamond:
    DUP 16,y
        DUP 8,x
            IF (x >= 3-y/2 && x <= 4+y/2 && x >= y/2-4 && x <= 11-y/2)
                db $11
            ELSE
                db $33
            ENDIF
        EDUP
    EDUP
    SAVESNA "SPRITES.SNA",start
