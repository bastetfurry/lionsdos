; SPDX-License-Identifier: GPL-3.0-only
; REDIR.COM: file calls on drive D: one by one, a redirector's drive (an
; MSCDEX CD-ROM in the tests), each result printed: "ok" and what the call
; defines, or "E" and the error. The same on MS-DOS 5 and on LionsDOS.
        cpu     8086
        org     0x100
        mov     dx, t_drive             ; 0E, 19: D: current, and back
        call    say
        mov     ah, 0x19
        int     0x21
        push    ax
        mov     ah, 0x0E
        mov     dl, 3
        int     0x21
        mov     ah, 0x19
        int     0x21
        call    hexal
        pop     dx
        mov     ah, 0x0E
        int     0x21
        call    crlf

        mov     dx, t_cd                ; 3B, 47: into a directory
        call    say
        mov     ah, 0x3B
        mov     dx, n_sub
        int     0x21
        call    result
        mov     ah, 0x47
        mov     dl, 4
        mov     si, buf
        int     0x21
        call    result
        mov     dx, buf
        call    sayz
        call    crlf

        mov     dx, t_true              ; 60: the name as DOS sees it
        call    say
        mov     ah, 0x60
        mov     si, n_true
        mov     di, buf
        int     0x21
        call    result
        mov     dx, buf
        call    sayz
        call    crlf

        mov     dx, t_free              ; 36: space
        call    say
        mov     ah, 0x36
        mov     dl, 4
        int     0x21
        call    hexax
        mov     ax, bx
        call    hexax
        mov     ax, cx
        call    hexax
        mov     ax, dx
        call    hexax
        call    crlf

        mov     dx, t_remote            ; 4409: a remote drive
        call    say
        mov     ax, 0x4409
        mov     bl, 4
        int     0x21
        call    result
        mov     ax, dx
        call    hexax
        call    crlf

        mov     dx, t_find              ; 4E, 4F: the root, all kinds
        call    say
        mov     ah, 0x4E
        mov     cx, 0x16
        mov     dx, n_all
        int     0x21
.next:  jc      .nomore
        call    entry
        mov     ah, 0x4F
        int     0x21
        jmp     .next
.nomore:
        call    result
        call    crlf

        mov     dx, t_fcb               ; 11, 12: an FCB search, the label too
        call    say
        mov     ah, 0x11
        mov     dx, fcb
        int     0x21
.fnext: or      al, al
        jnz     .fdone
        mov     si, 0x80 + 1            ; a plain FCB's name
        mov     cx, 11
        call    sayn
        mov     al, ' '
        call    chr
        mov     ah, 0x12
        mov     dx, fcb
        int     0x21
        jmp     .fnext
.fdone: call    hexal
        mov     ah, 0x11
        mov     dx, xfcb
        int     0x21
        call    hexal
        mov     si, 0x80 + 8            ; an extended FCB's
        mov     cx, 11
        call    sayn
        call    crlf

        mov     dx, t_open              ; 3D, 3F, 42, 57, 44, 3E: a file
        call    say
        mov     ax, 0x3D00
        mov     dx, n_file
        int     0x21
        call    result
        mov     bx, ax
        mov     ax, 0x4400
        int     0x21
        call    result
        mov     ax, dx
        call    hexax
        mov     ax, 0x440A
        int     0x21
        call    result
        mov     ax, dx
        call    hexax
        mov     ax, 0x5700
        int     0x21
        call    result
        mov     ax, cx
        call    hexax
        mov     ax, dx
        call    hexax
        call    crlf
        mov     ax, 0x4200              ; 12 bytes across sectors 1 and 2
        xor     cx, cx
        mov     dx, 2042
        int     0x21
        call    result
        call    readshow
        mov     ax, 0x4202              ; the size, from the end
        xor     cx, cx
        xor     dx, dx
        int     0x21
        call    result
        mov     ax, dx
        call    hexax
        mov     ax, 0x4202              ; the last bytes
        mov     cx, 0xFFFF
        mov     dx, -7
        int     0x21
        call    result
        call    readshow
        mov     ah, 0x3F                ; and nothing more
        mov     cx, 10
        mov     dx, buf
        int     0x21
        call    result
        mov     ah, 0x40                ; a CD: no writing
        mov     cx, 1
        int     0x21
        call    result
        mov     ah, 0x3E
        int     0x21
        call    result
        mov     ah, 0x3E                ; closed already
        int     0x21
        call    result
        call    crlf

        mov     dx, t_ext               ; 6C: open if there (not CX, what
        call    say                     ; happened: 0 in MS-DOS 5, as
        mov     ax, 0x6C00              ; MSCDEX says in LionsDOS)
        mov     bx, 0x0040
        xor     cx, cx
        mov     dx, 0x0001
        mov     si, n_file
        int     0x21
        call    result
        mov     bx, ax
        mov     ah, 0x3E
        int     0x21
        call    result
        call    crlf

        mov     dx, t_attr              ; 43: attributes
        call    say
        mov     ax, 0x4300
        mov     dx, n_file
        int     0x21
        call    result
        mov     ax, cx
        call    hexax
        mov     ax, 0x4300
        mov     dx, n_sub
        int     0x21
        call    result
        mov     ax, cx
        call    hexax
        mov     ax, 0x4300
        mov     dx, n_none
        int     0x21
        call    result
        call    crlf

        mov     dx, t_write             ; what a CD cannot do
        call    say
        mov     ah, 0x41
        mov     dx, n_file
        int     0x21
        call    result
        mov     ah, 0x39
        mov     dx, n_new
        int     0x21
        call    result
        mov     ah, 0x3A
        mov     dx, n_sub
        int     0x21
        call    result
        mov     ah, 0x3C
        xor     cx, cx
        mov     dx, n_new
        int     0x21
        call    result
        mov     ah, 0x56
        mov     dx, n_file
        push    ds
        pop     es
        mov     di, n_new
        int     0x21
        call    result
        mov     ax, 0x4301
        xor     cx, cx
        mov     dx, n_file
        int     0x21
        call    result
        call    crlf

        mov     ah, 0x3B                ; back to the root
        mov     dx, n_root
        int     0x21
        ret

; Read 12 bytes, show them
readshow:
        mov     ah, 0x3F
        mov     cx, 12
        mov     dx, buf
        int     0x21
        call    result
        mov     cx, ax
        mov     si, buf
        jcxz    .ret
.show:  lodsb
        cmp     al, ' '
        jae     .pr
        mov     al, '.'
.pr:    call    chr
        loop    .show
.ret:   mov     al, ' '
        jmp     chr

; The DTA's entry: name, attributes, size
entry:  mov     dx, 0x80 + 0x1E
        call    sayz
        mov     al, '/'
        call    chr
        mov     al, [0x80 + 0x15]
        call    hexal
        mov     ax, [0x80 + 0x1C]
        call    hexax
        mov     ax, [0x80 + 0x1A]
        jmp     hexax

; carry: "E" and AX, else "o"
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

t_drive: db     '0E 19: $'
t_cd:   db      '3B 47: $'
t_true: db      '60: $'
t_free: db      '36: $'
t_remote: db    '4409: $'
t_find: db      '4E 4F: $'
t_fcb:  db      '11 12: $'
t_open: db      'open: $'
t_ext:  db      '6C: $'
t_attr: db      '43: $'
t_write: db     'write: $'
n_sub:  db      'D:\DIR1\SUB', 0
n_root: db      'D:\', 0
n_true: db      'D:..\..\DIR1\.\SUB\..\FILE.BIN', 0
n_all:  db      'D:\*.*', 0
n_file: db      'D:\DIR1\FILE.BIN', 0
n_none: db      'D:\NONE.TXT', 0
n_new:  db      'D:\NEW', 0
fcb:    db      4, '????????TXT'
        times 25 db 0
xfcb:   db      0xFF, 0, 0, 0, 0, 0, 8, 4, '???????????'
        times 25 db 0
buf:    times 128 db 0
