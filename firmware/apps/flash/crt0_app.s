    .module flash_crt0
    .globl _main
    .globl l__INITIALIZER
    .globl s__INITIALIZED
    .globl s__INITIALIZER
    .globl l__DATA
    .globl s__DATA

    .area _HEADER (ABS)
    .org 0x6000
    di
    ld sp,#0xffff
    call gsinit
    call _main
    ; Always park EPCS4 ASMI bridge (OE_EN=0, nCSO=1, DCLK=0) before returning.
    ld a,#0x04
    out (0xf1),a
    ; Jump to on-chip stage-1 boot ROM at 0x0000 to reload /MENU.BIN cleanly.
    jp 0x0000

    .area _HOME
    .area _CODE
    .area _INITIALIZER
    .area _GSINIT
gsinit::
    ld bc,#l__DATA
    ld a,b
    or c
    jr z,zero_done
    ld hl,#s__DATA
    ld (hl),#0
    dec bc
    ld a,b
    or c
    jr z,zero_done
    ld d,h
    ld e,l
    inc de
    ldir
zero_done:
    ld bc,#l__INITIALIZER
    ld a,b
    or c
    jr z,init_done
    ld de,#s__INITIALIZED
    ld hl,#s__INITIALIZER
    ldir
init_done:
    .area _GSFINAL
    ret

    .area _DATA
    .area _INITIALIZED
    .area _BSEG
    .area _BSS
    .area _HEAP
