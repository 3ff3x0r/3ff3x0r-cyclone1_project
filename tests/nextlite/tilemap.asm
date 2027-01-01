; 48K snapshot: striped ULA, scrolling 40x32 map and a fixed sprite.
; Build in a scratch directory with sjasmplus tilemap.asm.
    DEVICE ZXSPECTRUM48
    ORG $8000
    MACRO regwrite n,v
        ld bc,$243b
        ld a,n
        out (c),a
        inc b
        ld a,v
        out (c),a
    ENDM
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
    ld (hl),$48
    ldir
    ld hl,$5800
    ld b,192
stripe:
    ld (hl),$58
    ld de,4
    add hl,de
    djnz stripe

    ; Pattern area begins above the ULA display. Each tile takes 32 bytes.
    ld hl,patterns
    ld de,$6000
    ld bc,64
    ldir
    ld hl,$6c00
    ld d,32
row:
    ld e,40
column:
    ld a,d
    xor e
    and 1
    ld (hl),a
    inc hl
    ld a,e
    add a,d
    and 3
    rlca
    rlca
    rlca
    rlca
    ld (hl),a
    inc hl
    dec e
    jr nz,column
    dec d
    jr nz,row

    regwrite $43,$30
    regwrite $40,0
    ld bc,$243b
    ld a,$41
    out (c),a
    ld hl,colors
    ld bc,$253b
    ld d,64
upload:
    ld a,(hl)
    out (c),a
    inc hl
    dec d
    jr nz,upload
    regwrite $6e,$2c
    regwrite $6f,$20
    regwrite $4c,15
    regwrite $6b,$81

    ld bc,$303b
    xor a
    out (c),a
    ld hl,cross
    ld bc,$005b
    otir
    ld c,$57
    ld a,152
    out (c),a
    ld a,120
    out (c),a
    xor a
    out (c),a
    ld a,$80
    out (c),a
    regwrite $15,1
    im 1
    ei
    ld hl,0
frame:
    halt
    inc hl
    ld a,h
    or a
    jr z,scroll
    ld a,l
    cp 64
    jr nz,scroll
    ld hl,0
scroll:
    regwrite $2f,h
    regwrite $30,l
    jr frame

patterns:
    db $ff,$11,$11,$ff, $f1,$22,$22,$1f
    db $12,$22,$22,$21, $12,$23,$32,$21
    db $12,$23,$32,$21, $12,$22,$22,$21
    db $f1,$22,$22,$1f, $ff,$11,$11,$ff
    db $ff,$ff,$ff,$ff, $ff,$f1,$1f,$ff
    db $ff,$12,$21,$ff, $f1,$23,$32,$1f
    db $f1,$23,$32,$1f, $ff,$12,$21,$ff
    db $ff,$f1,$1f,$ff, $ff,$ff,$ff,$ff
colors:
    db 0,$80,$e8,$fc
    ds 12,0
    db 0,$0c,$1c,$bf
    ds 12,0
    db 0,$61,$e2,$fa
    ds 12,0
    db 0,$03,$17,$7f
    ds 12,0
cross:
    DUP 16,y
        DUP 16,x
            IF (x == 7 || x == 8 || y == 7 || y == 8)
                db $ff
            ELSE
                db $e3
            ENDIF
        EDUP
    EDUP
    SAVESNA "TILEMAP.SNA",start
