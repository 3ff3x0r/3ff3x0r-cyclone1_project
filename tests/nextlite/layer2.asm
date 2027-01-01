; TRHMSX Layer 2 scrolling colour bars. Reconstructed from the project's
; v0.9.0 LAYER2.SNA. The first video plane is a striped ULA checkerboard.
    DEVICE ZXSPECTRUMNEXT
    ORG $4000
    DUP 96
        ds 32,$55
        ds 32,$aa
    EDUP
    DUP 12
        DUP 16
            db $4d,$4f
        EDUP
        DUP 16
            db $4f,$4d
        EDUP
    EDUP
    SAVEBIN "ula.scr",$4000,6912

    ORG $8000
start:
    di
    ld a,0
    out ($fe),a
    ld d,0
bank:
    ld a,d
    rrca
    rrca
    or 3
    ld bc,$123b
    out (c),a
    ld hl,0
pixel:
    ; Make a 128 x 32 transparent window in the middle bank.
    ld a,d
    cp 1
    jr nz,colour
    ld a,h
    sub 16
    cp 32
    jr nc,colour
    ld a,l
    sub 64
    cp 128
    jr nc,colour
    ld a,$e3
    jr store
colour:
    ld a,l
    and $e0
    ld c,a
    ld a,h
    srl a
    and $1c
    or c
    ld c,a
    ld a,d
    and 3
    or c
    cp $e3
    jr nz,store
    ld a,$e2
store:
    ld (hl),a
    inc hl
    ld a,h
    cp 64
    jr nz,pixel
    inc d
    ld a,d
    cp 3
    jr nz,bank
    ld bc,$123b
    ld a,2
    out (c),a
    im 1
    ei
    ld de,0
frame:
    halt
    inc e
    ld bc,$243b
    ld a,$16
    out (c),a
    ld b,$25
    out (c),e
    bit 0,e
    jr nz,next_frame
    inc d
    ld a,d
    cp 192
    jr c,scroll
    ld d,0
scroll:
    ld bc,$243b
    ld a,$17
    out (c),a
    ld b,$25
    out (c),d
next_frame:
    jr frame
    SAVEBIN "layer.bin",start,$-start
