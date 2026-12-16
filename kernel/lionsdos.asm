; SPDX-License-Identifier: GPL-3.0-only
; LIONSDOS.SYS: placeholder kernel. It only proves the boot handover.
; Entry: CS:IP = 0800:0000, DL = boot drive, boot sector at 0000:7C00.
        cpu     8086
        org     0
start:
        cli
        mov     ax, cs
        mov     ds, ax
        mov     ss, ax
        mov     sp, stack_top
        sti
        cld
        mov     si, msg_hello
        call    print
        int     0x12                    ; conventional memory in KB
        call    print_dec
        mov     si, msg_kb
        call    print
.idle:  hlt
        jmp     .idle

print:  lodsb
        or      al, al
        jz      .done
        call    putc
        jmp     print
.done:  ret

print_dec:                              ; AX as unsigned decimal
        xor     cx, cx
        mov     bx, 10
.split: xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .split
.out:   pop     ax
        add     al, '0'
        call    putc
        loop    .out
        ret

putc:   push    bx
        mov     ah, 0x0E
        mov     bx, 7
        int     0x10
        pop     bx
        ret

msg_hello:      db 13, 10, 'LionsDOS 0.0', 13, 10, 0
msg_kb:         db ' KB conventional memory', 13, 10, 0
        align   2
        times   256 db 0
stack_top:
