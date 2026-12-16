; SPDX-License-Identifier: GPL-3.0-only
; Child program with a hand-made EXE header: a relocation and a stack segment
; of its own. Logs what it was started with and exits with code 42.
        cpu     8086
%include "log.inc"
HDR     equ     48
IMAGE   equ     image_end - image
STACK   equ     512

        section HEAD start=0 vstart=0
        db      'MZ'
        dw      (HDR + IMAGE) % 512, (HDR + IMAGE + 511) / 512
        dw      1, HDR / 16, 0x30, 0x0100
        dw      (IMAGE + 15) / 16, STACK, 0, start, 0, 28, 0
        dw      reloc + 1, 0
        times HDR - ($ - $$) db 0

        section IMG vstart=0 follows=HEAD align=1
image:
start:  SHOW    'child entry', ax
        mov     bp, sp
        LOG     'child sp='
        mov     ax, sp
        call    log_hex
        LOG     ' ds=es '
        mov     ax, ds
        mov     bx, es
        sub     ax, bx
        call    log_hex
        LOG     ' cs-ds '
        mov     ax, cs
        mov     bx, ds
        sub     ax, bx
        call    log_hex
        LOG     ' ss-cs '
        mov     ax, ss
        mov     bx, cs
        sub     ax, bx
        call    log_hex
reloc:  mov     ax, 0                   ; patched to our segment
        mov     bx, cs
        sub     ax, bx
        LOG     ' reloc '
        call    log_hex
        call    log_nl
        LOG     'child tail: '
        mov     si, 0x80
        lodsb
        xor     ah, ah
        mov     cx, ax
        call    log_hex
        LOG     ' "'
        jcxz    .notail
.tail:  lodsb
        out     0xE9, al
        loop    .tail
.notail:
        LOG     '" fcb1 '
        mov     si, 0x5C
        mov     cx, 12
.fcb:   lodsb
        call    log_hex2
        loop    .fcb
        call    log_nl
        LOG     'child env '
        push    ds
        mov     ds, [0x2C]
        xor     si, si
        mov     cx, 40
.env:   lodsb
        cmp     al, ' '
        jae     .visible
        add     al, '0'                 ; 0 and 1 as digits
.visible:
        out     0xE9, al
        ; stop after the program name
        cmp     byte [si - 1], 0
        jne     .envnext
        mov     al, [si - 2]
        and     al, 0xDF                ; either case
        cmp     al, 'E'
        je      .envdone
.envnext:
        loop    .env
.envdone:
        pop     ds
        call    log_nl
        mov     ah, 0x62
        int     0x21
        mov     ax, ds
        sub     ax, bx
        SHOW    'child psp is ds', ax
        mov     ax, [2]                 ; the most memory was asked for
        mov     bx, ds
        sub     ax, bx
        SHOW    'child block', ax
        mov     ah, 0x2F
        int     0x21
        SHOW    'child dta', bx
        mov     ax, 0x4400              ; handle 5 is inherited and open
        mov     bx, 5
        int     0x21
        SHOW    'child handle 5', cf
        mov     ax, 0x4C2A
        int     0x21
log_hex2:
        push    ax
        call    log_hex
        pop     ax
        ret
        log_code
image_end:
