; SPDX-License-Identifier: GPL-3.0-only
; CDENT.COM: the seldom used calls of INT 2Fh AH=15h, on drive D:, each
; result printed. The same with MSCDEX and with CDEX.KMD.
;
;   CDENT path       150Fh, the file's directory record as it is
;   CDENT +path      copied to the uniform structure (CH = 1)
;   CDENT -path      of drive C:, which is no CD
;   CDENT /          1506h, 1507h, 1509h and 150Eh
;   CDENT !          INT 21h's errors for paths that are not there
        cpu     8086
        org     0x100
        cld
        mov     si, 0x81
.blank: lodsb
        cmp     al, ' '
        je      .blank
        cmp     al, '/'
        je      calls
        cmp     al, '!'
        je      errors
        mov     cx, 0x0103
        cmp     al, '+'
        je      .path
        mov     cx, 2
        cmp     al, '-'
        je      .path
        mov     cx, 3
        dec     si
.path:  mov     bx, si
.end:   lodsb
        cmp     al, 13
        jne     .end
        mov     byte [si - 1], 0
        mov     di, buf
        push    cx
        mov     cx, 300
        mov     al, 0xEE
        rep     stosb
        pop     cx
        xor     dx, dx
        mov     si, ds
        mov     di, buf
        mov     ax, 0x150F
        push    cx
        call    try
        pop     cx
        jc      exit                    ; (MSCDEX leaves rubbish then)
        test    ch, 1
        jz      .whole
        mov     bl, [buf + 0x17]        ; and behind the name
        xor     bh, bh
        lea     di, [buf + 0x18 + bx]
        mov     cx, buf + 0x38
        sub     cx, di
        inc     di                      ; (its 0 shows)
        dec     cx
        mov     al, '.'
        rep     stosb
        mov     bl, [buf + 0x3A]        ; and behind the system use area
        lea     di, [buf + 0x3B + bx]
        jmp     short .last
.whole: mov     di, buf + 300           ; what it wrote
.last:  cmp     di, buf
        je      exit
        dec     di
        cmp     byte [di], 0xEE
        je      .last
        mov     si, buf
        xor     cx, cx
.dump:  lodsb
        call    hexb
        mov     al, ' '
        call    chr
        inc     cx
        test    cl, 15
        jnz     .more
        call    crlf
.more:  cmp     si, di
        jbe     .dump
        call    crlf
exit:   mov     ax, 0x4C00
        int     0x21

; A line a path: AH=3Dh, 43h, 4Eh, 3Bh, 6Ch, the error of each
errors: mov     si, paths
.each:  cmp     byte [si], 0
        je      near exit
        mov     bx, funcs
.func:  push    si
        push    bx
        mov     dx, si
        mov     ax, [bx]
        cmp     ah, 0x6C
        jne     .call
        mov     dx, 1                   ; open what is there
.call:  xor     cx, cx
        xor     bx, bx
        int     0x21
        jc      .err
        xor     ax, ax
.err:   call    hexax
        pop     bx
        pop     si
        inc     bx
        inc     bx
        cmp     bx, funcs_end
        jb      .func
.name:  lodsb
        or      al, al
        jz      .end
        call    chr
        jmp     .name
.end:   call    crlf
        jmp     .each

funcs:  dw      0x3D00, 0x4300, 0x4E00, 0x3B00, 0x6C00
funcs_end:
paths:  db      'D:\NONE', 0
        db      'D:\NO\X', 0
        db      'D:\README.TXT\X', 0
        db      'D:\DIR1\NO\X', 0
        db      'D:\DIR1\NONE', 0
        db      'D:\README.TXT', 0
        db      0

calls:  mov     si, table
.each:  lodsw
        or      ax, ax
        jz      exit
        push    ax
        lodsw
        mov     bx, ax
        lodsw
        mov     cx, ax
        lodsw
        mov     dx, ax
        pop     ax
        push    si
        xor     si, si
        mov     di, 20
        call    try
        pop     si
        jmp     .each

; AX, BX, CX, DX
table:  dw      0x1506, 0, 3, 0
        dw      0x1507, 0, 3, 0
        dw      0x1509, buf, 3, 1
        dw      0x1509, buf, 2, 1
        dw      0x150E, 0, 3, 0         ; get
        dw      0x150E, 0, 3, 1         ; get, DX not 0
        dw      0x150E, 0, 2, 0         ; of C:
        dw      0x150E, 1, 3, 0x0100    ; set: primary
        dw      0x150E, 0, 3, 0
        dw      0x150E, 1, 3, 0x0200    ; supplementary
        dw      0x150E, 0, 3, 0
        dw      0x150E, 1, 3, 0x0300    ; there is none such
        dw      0x150E, 1, 3, 0x0101
        dw      0x150E, 0, 3, 5
        dw      0x150E, 1, 3, 0x0001
        dw      0x150E, 1, 2, 0x0100
        dw      0x150E, 2, 3, 0x0100    ; neither get nor set
        dw      0x150E, 1, 3, 0x0100
        dw      0x150E, 0, 3, 0
        dw      0x1511, 0, 3, 0         ; no such call
        dw      0

; INT 2Fh; what went in, all registers after, and carry, which it returns
try:    push    ax
        call    hexax
        mov     ax, dx
        call    hexax
        mov     al, ':'
        call    chr
        pop     ax
        clc
        int     0x2F
        push    ds
        pop     es
        pushf
        push    dx
        push    cx
        push    bx
        push    ax
        mov     al, ' '
        call    chr
        pop     ax
        call    hexax
        pop     ax
        cmp     ax, 0x100               ; (an address: it differs)
        ja      .addr
        call    hexax
.addr:  pop     ax
        call    hexax
        pop     ax
        call    hexax
        popf
        pushf
        mov     al, '-'
        jnc     .c
        mov     al, 'C'
.c:     call    chr
        call    crlf
        popf
        ret

crlf:   mov     al, 13
        call    chr
        mov     al, 10
        jmp     chr

hexax:  push    ax
        mov     al, ah
        call    hexb
        pop     ax
        call    hexb
        mov     al, ' '
        jmp     chr
hexb:   push    ax
        push    cx
        mov     cl, 4
        shr     al, cl
        pop     cx
        call    hexn
        pop     ax
        push    ax
        call    hexn
        pop     ax
        ret
hexn:   and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     chr
        add     al, 7
chr:    push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret
buf:
