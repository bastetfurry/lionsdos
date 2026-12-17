; SPDX-License-Identifier: GPL-3.0-only
; Shows what the mouse driver reports, until a key is pressed:
; driver (FFFF = there), buttons it has; next line: x, y, buttons pressed
        cpu     8086
        org     0x100

        xor     ax, ax
        int     0x33
        call    hex
        mov     ax, bx
        call    hex
        mov     ah, 2                   ; the values get a line of their own
        mov     dl, 13
        int     0x21
        mov     dl, 10
        int     0x21
        mov     ax, 1                   ; show the pointer
        int     0x33
.next:  mov     ax, 3
        int     0x33
        mov     ax, cx
        call    hex
        mov     ax, dx
        call    hex
        mov     ax, bx
        call    hex
        mov     dl, 13
        mov     ah, 2
        int     0x21
        mov     ah, 1
        int     0x16
        jz      .next
        xor     ah, ah
        int     0x16
        mov     ax, 2
        int     0x33
        int     0x20

hex:    push    bx
        push    cx
        push    dx
        mov     bx, ax
        mov     cx, 4
.digit: rol     bx, 1
        rol     bx, 1
        rol     bx, 1
        rol     bx, 1
        mov     dl, bl
        and     dl, 15
        add     dl, '0'
        cmp     dl, '9'
        jbe     .out
        add     dl, 7
.out:   mov     ah, 2
        int     0x21
        loop    .digit
        mov     dl, ' '
        int     0x21
        pop     dx
        pop     cx
        pop     bx
        ret
