; SPDX-License-Identifier: GPL-3.0-only
; LFNTEST.COM: the long name calls (INT 21h AH=71h) one at a time, for
; tests/test_lfn.py. "LFNTEST x rest": rest is one name, blanks and all
; (a rename's two: "old^new"):
;   c  create (716Ch, replacing), the name written into it
;   o  open (716Ch) and type it
;   l  list (714Eh, 714Fh, 71A1h): long name, short name, size, attributes
;   m  make directory (7139h)     r  remove directory (713Ah)
;   d  delete (7141h)             w  delete with wildcards (7141h, SI = 1)
;   n  rename (7156h)             h  change directory (713Bh)
;   g  current directory (7147h)  0 1 2  full path (7160h, CL = 0, 1, 2)
;   v  volume information (71A0h) s  short name (71A8h)
;   a  attributes (7143h BL = 0)  t  time conversion both ways (71A7h)
;   p  its own path, as the environment has it (argv[0])
; Failure: "error " and AX in hex.
        cpu     8086
        org     0x100
        mov     si, 0x81
.skip:  lodsb
        cmp     al, ' '
        je      .skip
        mov     [cmd], al
        cmp     byte [si], ' '
        jne     .name
        inc     si
.name:  mov     di, name                ; the rest, without its CR
.copy:  lodsb
        cmp     al, 13
        je      .end
        cmp     al, '^'
        jne     .put
        xor     al, al
        stosb
        mov     di, name2
        jmp     .copy
.put:   stosb
        jmp     .copy
.end:   xor     al, al
        stosb
        mov     al, [cmd]
        mov     bx, cmds
.find:  cmp     [bx], al
        je      .go
        add     bx, 3
        cmp     byte [bx], 0
        jne     .find
        mov     dx, m_usage
        call    say
        int     0x20
.go:    call    [bx + 1]
        jnc     .ok
        push    ax
        mov     dx, m_error
        call    say
        pop     ax
        call    hexax
.ok:    call    crlf
        int     0x20

cmds:   db      'c'
        dw      create
        db      'o'
        dw      open
        db      'l'
        dw      list
        db      'L'
        dw      list10
        db      'm'
        dw      mkdir
        db      'r'
        dw      rmdir
        db      'd'
        dw      delete
        db      'w'
        dw      wild
        db      'n'
        dw      rename
        db      'h'
        dw      chdir
        db      'g'
        dw      getcwd
        db      '0'
        dw      true0
        db      '1'
        dw      true1
        db      '2'
        dw      true2
        db      'v'
        dw      volume
        db      's'
        dw      sname
        db      'a'
        dw      attr
        db      'p'
        dw      ownpath
        db      't'
        dw      ttest
        db      0

lfn:    stc                             ; INT 21h, carry set first (it
        int     0x21                    ; stays without the module)
        ret

create: mov     ax, 0x716C
        mov     bx, 0x0002
        xor     cx, cx
        mov     dx, 0x0012
        mov     si, name
        call    lfn
        jc      .ret
        mov     bx, ax
        mov     di, name
        mov     cx, -1
        xor     al, al
        repne   scasb
        not     cx
        dec     cx
        mov     dx, name
        mov     ah, 0x40
        int     0x21
        mov     ah, 0x3E
        int     0x21
.ret:   ret

open:   mov     ax, 0x716C
        xor     bx, bx
        xor     cx, cx
        mov     dx, 0x0001
        mov     si, name
        call    lfn
        jc      .ret
        mov     bx, ax
        mov     ah, 0x3F
        mov     cx, 200
        mov     dx, buf
        int     0x21
        mov     cx, ax
        mov     ah, 0x40
        push    bx
        mov     bx, 1
        int     0x21
        pop     bx
        mov     ah, 0x3E
        int     0x21
        clc
.ret:   ret

list10: mov     cx, 0x0010                ; as DIR asks
        jmp     short list.cx
list:   mov     cx, 0x0016
.cx:    mov     ax, 0x714E
        mov     si, 1
        mov     dx, name
        mov     di, find
        call    lfn
        jc      .ret
        mov     [handle], ax
.one:   mov     dx, find + 44           ; long|short|size|attributes
        call    sayz
        mov     dl, '|'
        call    putc
        mov     dx, find + 304
        call    sayz
        mov     dl, '|'
        call    putc
        mov     ax, [find + 32]
        call    decax
        mov     dl, '|'
        call    putc
        mov     al, [find]
        call    hexal
        call    crlf
        mov     ax, 0x714F
        mov     bx, [handle]
        mov     si, 1
        mov     di, find
        call    lfn
        jnc     .one
        push    ax
        mov     ax, 0x71A1
        mov     bx, [handle]
        call    lfn
        pop     ax
        cmp     ax, 18
        stc
        jne     .ret
        clc
.ret:   ret

mkdir:  mov     ax, 0x7139
        jmp     short dxcall
rmdir:  mov     ax, 0x713A
        jmp     short dxcall
chdir:  mov     ax, 0x713B
        jmp     short dxcall
delete: mov     ax, 0x7141
        xor     si, si
        jmp     short dxcall
wild:   mov     ax, 0x7141
        mov     si, 1
        mov     cx, 0
dxcall: mov     dx, name
        jmp     lfn

rename: mov     ax, 0x7156
        mov     dx, name
        mov     di, name2
        jmp     lfn

getcwd: mov     ax, 0x7147
        xor     dl, dl
        mov     si, buf
        call    lfn
        jc      .ret
        mov     dx, buf
        call    sayz
        clc
.ret:   ret

true0:  xor     cl, cl
        jmp     short truename
true1:  mov     cl, 1
        jmp     short truename
true2:  mov     cl, 2
truename:
        mov     ax, 0x7160
        xor     ch, ch
        mov     si, name
        mov     di, buf
        call    lfn
        jc      .ret
        mov     dx, buf
        call    sayz
        clc
.ret:   ret

volume: mov     ax, 0x71A0
        mov     dx, name
        mov     di, buf
        mov     cx, 32
        call    lfn
        jc      .ret
        push    cx
        push    dx
        mov     ax, bx
        call    hexax
        mov     dl, ' '
        call    putc
        pop     ax
        pop     dx
        push    ax
        mov     ax, dx
        call    decax
        mov     dl, ' '
        call    putc
        pop     ax
        call    decax
        mov     dl, ' '
        call    putc
        mov     dx, buf
        call    sayz
        clc
.ret:   ret

sname:  mov     ax, 0x71A8
        mov     si, name
        mov     di, buf
        mov     dx, 0x0100
        call    lfn
        jc      .ret
        mov     dx, buf
        call    sayz
        clc
.ret:   ret

attr:   mov     ax, 0x7143
        mov     bl, 0
        mov     dx, name
        call    lfn
        jc      .ret
        mov     al, cl
        call    hexal
        clc
.ret:   ret

; 2024-02-29 13:45:58.50 there and back
ttest:  mov     ax, 0x71A7
        mov     bl, 1
        mov     cx, (13 << 11) | (45 << 5) | (58 / 2)
        mov     dx, ((2024 - 1980) << 9) | (2 << 5) | 29
        mov     bh, 50
        mov     di, buf
        call    lfn
        jc      .ret
        mov     si, buf + 8
.hex:   dec     si
        mov     al, [si]
        call    hexal
        cmp     si, buf
        ja      .hex
        mov     dl, ' '
        call    putc
        mov     ax, 0x71A7
        xor     bl, bl
        mov     si, buf
        call    lfn
        jc      .ret
        push    dx
        push    bx
        mov     ax, cx
        call    hexax
        pop     bx
        pop     ax
        call    hexax
        mov     al, bh
        call    hexal
        clc
.ret:   ret

; ---- output ----------------------------------------------------------------

ownpath:                                ; behind the environment's last 0
        push    ds
        mov     ds, [0x2C]
        xor     si, si
.var:   lodsb
        or      al, al
        jnz     .var
        cmp     byte [si], 0
        jne     .var
        add     si, 3
.char:  lodsb
        or      al, al
        jz      .end
        mov     dl, al
        mov     ah, 2
        int     0x21
        jmp     .char
.end:   pop     ds
        clc
        ret

say:    mov     ah, 9
        int     0x21
        ret
sayz:   mov     si, dx                  ; up to its 0
.next:  lodsb
        or      al, al
        jz      .ret
        mov     dl, al
        call    putc
        jmp     .next
.ret:   ret
putc:   mov     ah, 2
        int     0x21
        ret
crlf:   mov     dx, m_crlf
        jmp     say
hexax:  push    ax
        mov     al, ah
        call    hexal
        pop     ax
hexal:  push    ax
        mov     cl, 4
        shr     al, cl
        call    .digit
        pop     ax
.digit: and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 'A' - '9' - 1
.put:   mov     dl, al
        jmp     putc
decax:  xor     cx, cx                  ; AX in decimal
        mov     bx, 10
.div:   xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .div
.out:   pop     dx
        add     dl, '0'
        call    putc
        loop    .out
        ret

m_usage:        db      'LFNTEST command name', 13, 10, '$'
m_error:        db      'error $'
m_crlf:         db      13, 10, '$'
cmd:            db      0
handle:         dw      0
name:           times 262 db 0
name2:          times 262 db 0
buf:            times 262 db 0
find:           times 318 db 0
