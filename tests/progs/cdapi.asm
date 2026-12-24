; SPDX-License-Identifier: GPL-3.0-only
; CDAPI.COM: the calls of INT 2Fh AH=15h that MSCDEX offers programs, on
; drive D:, each result printed. The same with MSCDEX and with CDEX.KMD.
        cpu     8086
        org     0x100
        mov     dx, t_count             ; 1500: how many, the first
        call    say
        mov     ax, 0x1500
        xor     bx, bx
        int     0x2F
        mov     ax, bx
        call    hexax
        mov     ax, cx
        call    hexax
        call    crlf

        mov     dx, t_check             ; 150B: D: is one, C: is not
        call    say
        mov     cx, 3
        call    check
        mov     cx, 2
        call    check
        call    crlf

        mov     dx, t_version           ; 150C
        call    say
        mov     ax, 0x150C
        xor     bx, bx
        int     0x2F
        mov     ax, bx
        call    hexax
        call    crlf

        mov     dx, t_letters           ; 150D, 1501: letters and units
        call    say
        mov     ax, 0x150D
        mov     bx, buf
        int     0x2F
        mov     al, [buf]
        call    hexal
        mov     ax, 0x1501
        mov     bx, buf
        int     0x2F
        mov     al, [buf]
        call    hexal
        call    crlf

        mov     dx, t_vtoc              ; 1505: descriptors 0 and 1, and of C:
        call    say
        xor     dx, dx
        mov     cx, 3
        call    vtoc
        mov     dx, 1
        mov     cx, 3
        call    vtoc
        xor     dx, dx
        mov     cx, 2
        call    vtoc
        call    crlf

        mov     dx, t_names             ; 1502, 1503, 1504: the files named
        call    say                     ; in the volume descriptor
        mov     al, 2
.name:  push    ax
        mov     ah, 0x15
        mov     cx, 3
        mov     bx, buf
        mov     byte [buf], '-'
        mov     byte [buf + 1], 0
        int     0x2F
        call    result
        mov     dx, buf
        call    sayz
        mov     al, '|'
        call    chr
        pop     ax
        inc     ax
        cmp     al, 4
        jbe     .name
        call    crlf

        mov     dx, t_read              ; 1508: sectors 16 and 17, of C:
        call    say
        mov     ax, 0x1508
        mov     bx, buf
        mov     cx, 3
        mov     dx, 2
        xor     si, si
        mov     di, 16
        int     0x2F
        call    result
        mov     si, buf + 1
        mov     cx, 5
        call    sayn
        mov     al, [buf + 2048]
        call    hexal
        mov     ax, 0x1508
        mov     bx, buf
        mov     cx, 2
        mov     dx, 1
        xor     si, si
        mov     di, 16
        int     0x2F
        call    result
        call    crlf

        mov     dx, t_request           ; 1510: IOCTL input 8, the size
        call    say
        mov     byte [req], 26
        mov     byte [req + 2], 3
        mov     word [req + 14], ctl
        mov     [req + 16], cs
        mov     word [req + 18], 5
        mov     byte [ctl], 8
        mov     ax, 0x1510
        mov     cx, 3
        mov     bx, req
        int     0x2F
        call    result
        mov     ax, [req + 3]
        call    hexax
        mov     ax, [ctl + 3]
        call    hexax
        mov     ax, [ctl + 1]
        call    hexax
        call    crlf
        mov     ax, 0x4C00
        int     0x21

check:  mov     ax, 0x150B
        xor     bx, bx
        int     0x2F
        or      ax, ax
        mov     al, 'n'
        jz      .say
        mov     al, 'y'
.say:   call    chr
        mov     ax, bx
        jmp     hexax

vtoc:   mov     ax, 0x1505
        mov     bx, buf
        int     0x2F
        call    result
        jc      .ret
        call    hexax
        mov     si, buf + 1
        mov     cx, 5
        call    sayn
        mov     si, buf + 40
        mov     cx, 11
        call    sayn
        mov     al, ' '
        call    chr
.ret:   ret

result: pushf
        push    ax
        mov     al, 'o'
        jnc     .c
        mov     al, 'E'
.c:     call    chr
        pop     ax
        popf
        jnc     .ok
        push    ax
        call    hexax
        pop     ax
        stc
        ret
.ok:    push    ax
        mov     al, ' '
        call    chr
        pop     ax
        ret
hexax:  push    ax
        mov     al, ah
        call    hexb
        pop     ax
hexal:  push    ax
        call    hexb
        mov     al, ' '
        call    chr
        pop     ax
        ret
hexb:   push    ax
        push    cx
        mov     cl, 4
        shr     al, cl
        call    hexn
        pop     cx
        pop     ax
hexn:   push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .o
        add     al, 7
.o:     call    chr
        pop     ax
        ret
chr:    push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret
say:    mov     ah, 9
        int     0x21
        ret
sayz:   push    si
        mov     si, dx
.l:     lodsb
        or      al, al
        jz      .e
        call    chr
        jmp     .l
.e:     pop     si
        ret
sayn:   lodsb                           ; CX characters at SI
        call    chr
        loop    sayn
        ret
crlf:   mov     al, 13
        call    chr
        mov     al, 10
        jmp     chr

t_count:        db '1500: $'
t_check:        db '150B: $'
t_version:      db '150C: $'
t_letters:      db '150D 1501: $'
t_vtoc:         db '1505: $'
t_names:        db '1502-4: $'
t_read:         db '1508: $'
t_request:      db '1510: $'
req:            times 26 db 0
ctl:            times 8 db 0
buf:
