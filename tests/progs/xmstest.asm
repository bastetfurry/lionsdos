; SPDX-License-Identifier: GPL-3.0-only
; XMSTEST.COM: the XMS functions one after the other, what each returns, for
; comparing XMS.KMD with HIMEM.SYS. Each line: what was called, AX, BL or what
; else it gives. Not printed: the version, which differs on purpose.
        cpu     286
        org     0x100

start:  mov     ax, 0x4300
        int     0x2F
        call    hexb
        mov     ax, 0x4310
        int     0x2F
        mov     [xms], bx
        mov     [xms + 2], es
        push    cs
        pop     es
        xor     ah, ah                  ; is there an HMA
        call    far [xms]
        mov     ax, dx
        call    hexw
        call    crlf

        ; the HMA: DOS may have it
        mov     si, t_hma
        call    say
        mov     ah, 1
        mov     dx, 0xFFFF
        call    xcall
        mov     ah, 2
        call    xcall
        mov     ah, 2
        call    xcall
        call    crlf

        ; A20
        mov     si, t_a20
        call    say
        mov     ah, 7
        call    xcall
        mov     ah, 5
        call    xcall
        mov     ah, 7
        call    xcall
        mov     ah, 6
        call    xcall
        mov     ah, 3
        call    xcall
        mov     ah, 5
        call    xcall
        mov     ah, 4
        call    xcall
        mov     ah, 6
        call    xcall
        mov     ah, 7
        call    xcall
        call    crlf
        mov     si, t_a20b              ; counted, and with global
        call    say
        mov     ah, 5
        call    xcall
        mov     ah, 5
        call    xcall
        mov     ah, 6
        call    xcall
        mov     ah, 7
        call    xcall
        mov     ah, 6
        call    xcall
        mov     ah, 7
        call    xcall
        mov     ah, 3
        call    xcall
        mov     ah, 6
        call    xcall
        mov     ah, 7
        call    xcall
        call    crlf
        mov     si, t_a20c
        call    say
        mov     ah, 4
        call    xcall
        mov     ah, 7
        call    xcall
        mov     ah, 5
        call    xcall
        mov     ah, 3
        call    xcall
        mov     ah, 4
        call    xcall
        mov     ah, 7
        call    xcall
        mov     ah, 6
        call    xcall
        mov     ah, 7
        call    xcall
        call    crlf
        mov     si, t_a20d              ; as Windows' WIN386 starts: local
        call    say                     ; disables until A20 is off (with
        xor     cx, cx                  ; DOS=HIGH DOS holds one), counted,
.w_off: mov     ah, 7                   ; then as many enables
        call    far [xms]
        or      ax, ax
        jz      .w_cnt
        mov     ah, 6
        call    far [xms]
        inc     cx
        cmp     cx, 8
        jb      .w_off
.w_cnt: mov     ax, cx
        call    hexw
        jcxz    .w_on
.w_en:  mov     ah, 5
        call    far [xms]
        loop    .w_en
.w_on:  mov     ah, 7
        call    xcall
        call    crlf

        ; blocks
        mov     si, t_free
        call    say
        call    free
        mov     si, t_alloc
        call    say
        mov     dx, 0
        call    alloc
        mov     [h0], dx
        mov     dx, 100
        call    alloc
        mov     [h1], dx
        mov     dx, 2000
        call    alloc
        mov     [h2], dx
        mov     dx, 1000
        call    alloc
        mov     ah, 9
        mov     dx, 0x7FFF
        call    xcall
        call    crlf
        mov     si, t_free
        call    say
        call    free

        ; a pattern there and back
        mov     di, buf
        mov     cx, 4096
        xor     al, al
.fill:  stosb
        add     al, 7
        loop    .fill
        mov     si, t_move
        call    say
        mov     word [mv.len], 4096
        mov     word [mv.sh], 0         ; from buf
        mov     word [mv.so], buf
        mov     [mv.so + 2], cs
        mov     ax, [h1]
        mov     [mv.dh], ax
        mov     word [mv.do], 1000
        mov     word [mv.do + 2], 1     ; 65536 + 1000
        call    xmove
        mov     di, buf2                ; and back
        mov     cx, 4096
        xor     al, al
        rep     stosb
        mov     ax, [h1]
        mov     [mv.sh], ax
        mov     word [mv.so], 1000
        mov     word [mv.so + 2], 1
        mov     word [mv.dh], 0
        mov     word [mv.do], buf2
        mov     [mv.do + 2], cs
        call    xmove
        call    same
        ; overlapping, upwards: 4096 bytes from 65536 + 1000 to + 1002
        mov     ax, [h1]
        mov     [mv.sh], ax
        mov     [mv.dh], ax
        mov     word [mv.so], 1000
        mov     word [mv.so + 2], 1
        mov     word [mv.do], 1002
        mov     word [mv.do + 2], 1
        call    xmove
        mov     word [mv.do], 1000
        call    back
        mov     ax, [buf2 + 2]          ; the pattern two bytes on
        cmp     ax, [buf]
        call    yesno
        mov     ax, [buf2 + 4094]
        cmp     ax, [buf + 4092]
        call    yesno
        ; and downwards
        mov     word [mv.so], 1002
        mov     word [mv.do], 1000
        call    xmove
        mov     word [mv.do], 1000
        call    back
        call    same
        call    crlf

        ; what a move refuses
        mov     si, t_bad
        call    say
        mov     word [mv.len], 3        ; odd
        call    xmove
        mov     word [mv.len], 2
        mov     word [mv.sh], 0x1234    ; no handle
        call    xmove
        mov     ax, [h1]
        mov     [mv.sh], ax
        mov     word [mv.so + 2], 2     ; 100 KB end before 128 KB
        call    xmove
        mov     word [mv.so + 2], 1
        mov     word [mv.dh], 0x1234
        call    xmove
        mov     ax, [h0]
        mov     [mv.dh], ax
        mov     word [mv.do], 0
        mov     word [mv.do + 2], 0
        call    xmove
        call    crlf

        ; locks
        mov     si, t_lock
        call    say
        mov     ah, 0x0C
        mov     dx, [h1]
        call    xcall
        mov     [addr], bx
        mov     [addr + 2], dx
        mov     ah, 0x0C
        mov     dx, [h2]
        call    xcall
        sub     bx, [addr]              ; how far the second one is
        sbb     dx, [addr + 2]
        mov     ax, dx
        call    hexw
        mov     ax, bx
        call    hexw
        mov     ah, 0x0A                ; free a locked one
        mov     dx, [h1]
        call    xcall
        mov     ah, 0x0E
        mov     dx, [h1]
        call    xcall
        mov     ax, bx
        call    hexw
        mov     ax, dx
        call    hexw
        mov     ah, 0x0D
        mov     dx, [h1]
        call    xcall
        mov     ah, 0x0D
        mov     dx, [h1]
        call    xcall
        mov     ah, 0x0D
        mov     dx, [h2]
        call    xcall
        mov     ah, 0x0E
        mov     dx, 0x1234
        call    xcall
        call    crlf

        ; sizes: smaller in place, larger elsewhere with what was there
        mov     si, t_size
        call    say
        mov     word [mv.len], 4096
        mov     word [mv.sh], 0
        mov     word [mv.so], buf
        mov     [mv.so + 2], cs
        mov     ax, [h1]
        mov     [mv.dh], ax
        mov     word [mv.do], 1000
        mov     word [mv.do + 2], 0
        call    xmove
        mov     ah, 0x0F
        mov     bx, 50
        mov     dx, [h1]
        call    xcall
        mov     ah, 0x0F
        mov     bx, 3000
        mov     dx, [h1]
        call    xcall
        mov     ah, 0x0F
        mov     bx, 500
        mov     dx, [h1]
        call    xcall
        mov     word [mv.len], 4096
        mov     ax, [h1]
        mov     [mv.sh], ax
        mov     word [mv.so], 1000
        mov     word [mv.so + 2], 0
        mov     word [mv.dh], 0
        mov     word [mv.do], buf2
        mov     [mv.do + 2], cs
        call    xmove
        call    same
        mov     ah, 0x0E
        mov     dx, [h1]
        call    xcall
        mov     ax, dx
        call    hexw
        call    crlf
        mov     si, t_free
        call    say
        call    free

        ; all freed
        mov     si, t_release
        call    say
        mov     ah, 0x0A
        mov     dx, [h0]
        call    xcall
        mov     ah, 0x0A
        mov     dx, [h1]
        call    xcall
        mov     ah, 0x0A
        mov     dx, [h2]
        call    xcall
        mov     ah, 0x0A
        mov     dx, [h2]
        call    xcall
        call    crlf
        mov     si, t_free
        call    say
        call    free

        ; what it does not have
        mov     si, t_other
        call    say
        mov     ah, 0x10
        mov     dx, 0xFFFF
        call    xcall
        mov     ah, 0x11
        call    xcall
        mov     ah, 0x13
        call    xcall
        call    crlf
        mov     ax, 0x4C00
        int     0x21

; ---- helpers -----------------------------------------------------------

xcall:  cmp     ah, 0x0F                ; AX and BL after the call
        je      .call                   ; (0Fh: BX is the size)
        mov     bl, 0xEE
.call:  call    far [xms]
        push    ax
        call    hexw
        pop     ax
        or      ax, ax
        jnz     .ret
        push    ax
        mov     al, bl
        call    hexb
        pop     ax
.ret:   ret

free:   mov     ah, 8                   ; largest, total
        call    xcall
        mov     ax, dx
        call    hexw
        jmp     crlf

alloc:  mov     ah, 9
        call    xcall
        ret

xmove:  mov     ah, 0x0B
        mov     si, mv
        jmp     xcall

; 4096 bytes from [mv.dh]:[mv.do] into buf2, mv as it was
back:   mov     ax, [mv.dh]
        mov     [mv2.sh], ax
        mov     ax, [mv.do]
        mov     [mv2.so], ax
        mov     ax, [mv.do + 2]
        mov     [mv2.so + 2], ax
        mov     [mv2.do + 2], cs
        mov     ah, 0x0B
        mov     si, mv2
        jmp     xcall

same:   mov     si, buf
        mov     di, buf2
        mov     cx, 2048
        repe    cmpsw
yesno:  mov     al, 'y'
        je      .put
        mov     al, 'n'
.put:   call    putc
        mov     al, ' '
        jmp     putc

say:    lodsb
        or      al, al
        jz      .ret
        call    putc
        jmp     say
.ret:   ret

hexw:   push    ax
        mov     al, ah
        call    hex2
        pop     ax
hexb:   call    hex2
        mov     al, ' '
        jmp     putc
hex2:   push    ax
        shr     al, 4
        call    hex1
        pop     ax
hex1:   and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 7
putc:   pusha
        mov     dl, al
        mov     ah, 2
        int     0x21
        popa
        ret
crlf:   mov     al, 13
        call    putc
        mov     al, 10
        jmp     putc

t_hma:          db 'hma ', 0
t_a20:          db 'a20 ', 0
t_a20b:         db 'a20b ', 0
t_a20c:         db 'a20c ', 0
t_a20d:         db 'a20d ', 0
t_free:         db 'free ', 0
t_alloc:        db 'alloc ', 0
t_move:         db 'move ', 0
t_bad:          db 'bad ', 0
t_lock:         db 'lock ', 0
t_size:         db 'size ', 0
t_release:      db 'release ', 0
t_other:        db 'other ', 0

xms:    dd      0
h0:     dw      0
h1:     dw      0
h2:     dw      0
addr:   dd      0
mv:
.len:   dd      0
.sh:    dw      0
.so:    dd      0
.dh:    dw      0
.do:    dd      0
mv2:
.len:   dd      4096
.sh:    dw      0
.so:    dd      0
.dh:    dw      0
.do:    dw      buf2, 0
buf:    times 4096 db 0
buf2:   times 4096 db 0
