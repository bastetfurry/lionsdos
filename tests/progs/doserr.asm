; SPDX-License-Identifier: GPL-3.0-only
; DOSERR name: what ten calls say of it, one character each (0: it worked),
; in the order of the table below. Behind 4Eh's a "+" if the DTA has changed
; though nothing was found.
        cpu     8086
        org     0x100

        mov     dx, dta
        mov     ah, 0x1A
        int     0x21
        mov     si, 0x81
.blank: lodsb
        cmp     al, ' '
        je      .blank
        dec     si
        mov     [name], si
.end:   lodsb
        cmp     al, 13
        jne     .end
        mov     byte [si - 1], 0
        mov     bx, calls
.next:  mov     ax, [bx]
        or      ax, ax
        jz      .exit
        push    bx
        mov     dx, [name]
        mov     si, dx
        xor     cx, cx                  ; (attributes: none)
        xor     bx, bx
        mov     di, buf
        cmp     ah, 0x6C
        jne     .call
        mov     dx, 1                   ; only if it is there
.call:  int     0x21
        mov     dl, '0'
        jnc     .show
        mov     dl, al                  ; (18, no more files: I; 80, exists: Y)
        add     dl, '0'
        cmp     al, 10
        jb      .show
        add     dl, 7
        cmp     al, 18
        jbe     .show
        mov     dl, 'Y'
.show:  mov     ah, 2
        int     0x21
        pop     bx
        cmp     byte [bx + 1], 0x4E
        jne     .same
        cmp     dl, '0'
        je      .same
        mov     di, dta
        mov     cx, 44
        mov     al, 0xEE
        repe    scasb
        je      .same
        mov     dl, '+'
        mov     ah, 2
        int     0x21
.same:  inc     bx
        inc     bx
        jmp     .next
.exit:  int     0x20

        ; open, attributes, find, full name, delete, chdir, rmdir, mkdir,
        ; create new, open or fail
calls:  dw      0x3D00, 0x4300, 0x4E00, 0x6000, 0x4100, 0x3B00, 0x3A00, 0x3900, 0x5B00, 0x6C00, 0
name:   dw      0
buf:    times 200 db 0
dta:    times 128 db 0xEE
