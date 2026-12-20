; SPDX-License-Identifier: GPL-3.0-only
; Started in place of COMMAND.COM on LionsDOS, from a hard disk whose
; partition ends 100 sectors before the file system its boot sector
; describes (and before the end of the disk). INT 25h may not read past it.
        cpu     8086
        org     0x100
%include "log.inc"

start:  mov     sp, stack_top
        mov     [pk + 8], cs
        mov     word [pk], 0            ; the boot sector of C:
        mov     word [pk + 2], 0
        call    read
        SHOW    'boot', cf
        mov     ax, [buf + 0x13]
        xor     dx, dx
        or      ax, ax
        jnz     .small
        mov     ax, [buf + 0x20]
        mov     dx, [buf + 0x22]
.small: sub     ax, 101                 ; the last sector of the partition
        sbb     dx, 0
        mov     [pk], ax
        mov     [pk + 2], dx
        call    read
        SHOW    'last', cf
        mov     word [pk + 4], 2        ; one too many
        call    read
        SHOW    'last two', cf
        mov     word [pk + 4], 1
        add     word [pk], 1
        adc     word [pk + 2], 0
        call    read
        SHOW    'behind', cf
        LOG     'END', 10
.halt:  hlt
        jmp     .halt

read:   mov     al, 2
        mov     cx, 0xFFFF
        mov     bx, pk
        int     0x25
        pop     dx                      ; the flags it leaves
        ret

log_code
pk:     dd      0
        dw      1
        dw      buf, 0
buf     equ     $
stack_top equ   buf + 512 + 256
