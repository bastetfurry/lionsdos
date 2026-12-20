; SPDX-License-Identifier: GPL-3.0-only
; KEYDUMP: every key as the BIOS hands it over, "SSCC" in hex (scan code,
; character), 8 to a line, up to Esc. INT 16h AH=10h with an enhanced
; keyboard, so the buffer's words come as they are; AH=00h otherwise.
        cpu     8086
        org     0x100

        xor     ax, ax
        mov     es, ax
        mov     byte [fn], 0x10
        test    byte [es:0x496], 0x10
        jnz     key
        mov     byte [fn], 0
key:    mov     ah, [fn]
        int     0x16
        push    ax
        mov     cx, 4                   ; four hex digits
.digit: push    cx
        mov     cl, 4
        rol     ax, cl
        pop     cx
        push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 'A' - '0' - 10
.put:   mov     dl, al
        mov     ah, 2
        int     0x21
        pop     ax
        loop    .digit
        inc     byte [count]
        mov     dl, ' '
        test    byte [count], 7
        jnz     .sep
        mov     ah, 2
        mov     dl, 13
        int     0x21
        mov     dl, 10
.sep:   mov     ah, 2
        int     0x21
        pop     ax
        cmp     ah, 1                   ; Esc
        jne     key
        mov     ah, 2
        mov     dl, 13
        int     0x21
        mov     dl, 10
        int     0x21
        mov     ax, 0x4C00
        int     0x21

fn:     db      0
count:  db      0
