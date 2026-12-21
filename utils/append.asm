; SPDX-License-Identifier: GPL-3.0-only
; APPEND: directories where files that are not found are looked for too.
;
;   APPEND [d:]path[;...] [/X[:ON|:OFF]] [/PATH:ON|/PATH:OFF] [/E]
;   APPEND ;                no directories
;   APPEND                  shows them
;
;   /X:ON     finding (AH=4Eh, 11h) and running programs (4Bh) too, not
;             only opening (3Dh, 0Fh) and file sizes (23h)
;   /PATH:ON  also for names with a drive or directory (the default)
;   /E        the list in the variable APPEND of the environment, which
;             can differ from program to program; only when it is loaded
;
; As MS-DOS 5's. The first APPEND stays in memory (under 1 KB; MS-DOS's
; needs 9 KB); later ones change it through INT 2Fh AX=B704h (ES:DI = the
; list), B706h (BX = the state) and B707h (sets it), as MS-DOS's do. DIR in
; COMMAND.COM looks only where it is told, as there. Errors go to standard
; error and give errorlevel 1.
        cpu     8086
        org     0x100

M_ON    equ     0x0001                  ; the state, as in MS-DOS
M_PATH  equ     0x2000
M_ENV   equ     0x4000
M_X     equ     0x8000
LISTMAX equ     128

start:  jmp     install

; ---- in memory ---------------------------------------------------------------
old21:  dd      0
old2f:  dd      0
mode:   dw      M_ON | M_PATH

new2f:  cmp     ah, 0xB7
        jne     .old
        cmp     al, 0                   ; there?
        jne     .list
        mov     al, 0xFF
        iret
.list:  cmp     al, 4                   ; ES:DI = the list
        jne     .get
        push    cs
        pop     es
        mov     di, list
        iret
.get:   cmp     al, 6
        jne     .set
        mov     bx, [cs:mode]
        iret
.set:   cmp     al, 7
        jne     .old
        mov     [cs:mode], bx
        iret
.old:   jmp     far [cs:old2f]

new21:  test    byte [cs:mode], M_ON
        jz      .old
        cmp     ah, 0x3D
        je      bypath
        cmp     ah, 0x0F
        je      byfcb
        cmp     ah, 0x23
        je      byfcb
        test    byte [cs:mode + 1], M_X >> 8
        jz      .old
        cmp     ah, 0x4E
        je      bypath
        cmp     ah, 0x4B
        je      bypath
        cmp     ah, 0x11
        je      byfcb
.old:   jmp     far [cs:old21]

dos:    pushf                           ; DOS itself
        cli
        call    far [cs:old21]
        ret

; All saved, BP = the frame; the list found
%macro  frame   0
        cld                             ; the caller's DF may be set
        push    ax                      ; F_ERR
        push    dx                      ; F_0
        push    ax                      ; F_LIST
        push    ax                      ; F_SEG
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    ds
        push    es
        push    bp
        mov     bp, sp
        call    findlist
%endmacro
F_AX     equ     24                      ; the call
F_ERR    equ     22                      ; its error, or the FCB's drive byte
F_0      equ     20                      ; the name, or where that byte is
F_LIST   equ     18                      ; where the list goes on
F_SEG    equ     16
F_BX     equ     14
F_CX     equ     12
F_DX     equ     10
F_DS     equ     4
F_ES     equ     2

; Names at DS:DX: the call as it came, then with each directory
bypath: push    ax
        call    dos
        jnc     found
        cmp     ax, 2                   ; not found, or no more files; as
        je      .look                   ; in MS-DOS not when the path is
        cmp     ax, 18                  ; not found
        jne     notfound
.look:  frame
        mov     ds, [bp + F_DS]
        mov     si, dx                  ; the name in it
        mov     di, dx
        xor     cx, cx                  ; CL = a directory or drive in it
.scan:  lodsb
        cmp     al, ':'
        je      .dir
        cmp     al, '\'
        je      .dir
        cmp     al, '/'
        jne     .char
.dir:   mov     di, si
        inc     cx
.char:  or      al, al
        jnz     .scan
        mov     [bp + F_0], di
        call    pathok
        jz      giveup
.entry: call    entry                   ; next directory to buf
        jc      giveup
        cmp     di, buf                 ; an empty one
        je      .entry
        mov     al, [di - 1]
        cmp     al, '\'
        je      .name
        cmp     al, ':'
        je      .name
        mov     al, '\'
        stosb
.name:  mov     ds, [bp + F_DS]          ; then the name
        mov     si, [bp + F_0]
.copy:  cmp     di, buf + 79            ; too long for buf: not here (a cut
        jae     .entry                  ; name could be another file)
        lodsb
        stosb
        or      al, al
        jnz     .copy
        push    cs
        pop     ds
        mov     dx, buf
        mov     ax, [bp + F_AX]
        mov     bx, [bp + F_BX]
        mov     cx, [bp + F_CX]
        mov     es, [bp + F_ES]
        call    dos
        jc      .entry
        jmp     short leave

giveup: mov     ax, [bp + F_ERR]
        stc
leave:  pop     bp
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        times 8 inc sp                  ; the rest of the frame; keeps CF
        jc      notfound
found:  inc     sp                      ; the call
        inc     sp
        push    bp                      ; the caller's flags, but CF
        mov     bp, sp
        and     byte [bp + 6], 0xFE
        pop     bp
        iret
notfound:
        inc     sp
        inc     sp
        push    bp
        mov     bp, sp
        or      byte [bp + 6], 1
        pop     bp
        iret

; FCBs at DS:DX: in each directory, made current for the call
byfcb:  push    ax
        call    dos
        or      al, al
        jz      found
        frame
        mov     ds, [bp + F_DS]
        mov     di, dx                  ; its drive byte
        cmp     byte [di], 0xFF
        jne     .drive
        add     di, 7
.drive: mov     [bp + F_0], di
        mov     cl, [di]
        mov     [bp + F_ERR], cl
        push    cs
        pop     ds
        call    pathok
        jz      .none
.entry: call    entry
        jc      .none
        cmp     di, buf                 ; "\" at the end only in a root
        je      .entry                  ; (LionsDOS: MS-DOS's fails there)
        cmp     byte [di - 1], '\'
        jne     .end
        cmp     di, buf + 1
        je      .end
        cmp     byte [di - 2], ':'
        je      .end
        dec     di
.end:   mov     byte [di], 0
        mov     ah, 0x19                ; its drive
        call    dos
        cmp     byte [buf + 1], ':'
        jne     .cur
        mov     al, [buf]
        and     al, 0xDF
        sub     al, 'A'
.cur:   mov     dl, al
        inc     dx
        add     al, 'A'
        mov     ah, ':'
        mov     [curdir], ax
        mov     byte [curdir + 2], '\'
        mov     si, curdir + 3             ; what is current there
        mov     ah, 0x47
        call    dos
        jc      .entry
        mov     [curdir + 70], dl
        mov     dx, buf                 ; becomes the directory
        mov     ah, 0x3B
        call    dos
        jc      .entry
        mov     ds, [bp + F_DS]          ; the call, on that drive
        mov     di, [bp + F_0]
        mov     al, [cs:curdir + 70]
        mov     [di], al
        mov     dx, [bp + F_DX]
        mov     ax, [bp + F_AX]
        call    dos
        push    cs
        pop     ds
        push    ax
        mov     dx, curdir                 ; and it is not current again
        mov     ah, 0x3B
        call    dos
        pop     ax
        or      al, al
        jz      leave
        jmp     .entry
.none:  mov     ds, [bp + F_DS]          ; as it was
        mov     di, [bp + F_0]
        mov     al, [bp + F_ERR]
        mov     [di], al
        mov     al, 0xFF
        jmp     leave

; The list: ours, or APPEND= in the environment of the program. DS = ES = CS.
findlist:
        mov     word [bp + F_SEG], cs
        mov     word [bp + F_LIST], list
        push    cs
        pop     es
        test    byte [cs:mode + 1], M_ENV >> 8
        jz      .ret
        mov     ah, 0x62
        call    dos
        mov     ds, bx
        mov     ds, [0x2C]
        xor     si, si
        mov     ax, ds                  ; no environment
        or      ax, ax
        jz      .none
.var:   cmp     byte [si], 0
        je      .none
        mov     di, m_var
        mov     cx, 7
        push    si
        repe    cmpsb
        pop     ax
        je      .env
        mov     si, ax                  ; from its start: it may be short
.skip:  lodsb
        or      al, al
        jnz     .skip
        jmp     .var
.none:  push    cs                      ; none: an empty list
        pop     ds
        mov     si, list + LISTMAX
.env:   mov     [bp + F_SEG], ds
        mov     [bp + F_LIST], si
.ret:   push    cs
        pop     ds
        ret

; ZF if the name has a directory (CL not 0) and /PATH:OFF
pathok: or      cl, cl
        jz      .yes
        test    byte [cs:mode + 1], M_PATH >> 8
        ret
.yes:   or      sp, sp
        ret

; The next directory of the list to buf: DI its end, DS = ES = CS. Carry
; at the end.
entry:  mov     ds, [bp + F_SEG]
        mov     si, [bp + F_LIST]
        push    cs
        pop     es
        mov     di, buf
        cmp     byte [si], 0
        stc
        je      .ret
.char:  lodsb
        or      al, al
        jz      .last
        cmp     al, ';'
        je      .next
        cmp     di, buf + 66
        jae     .char
        stosb
        jmp     .char
.last:  dec     si
.next:  mov     [bp + F_LIST], si
        clc
.ret:   push    cs
        pop     ds
        ret

m_var:  db      'APPEND='
list:   times LISTMAX + 1 db 0
resident:
buf     equ     resident                ; a name, over the program below
curdir     equ     buf + 80                ; "X:\" + 64, + 3, and the drive
RESEND  equ     curdir + 72

; ---- the program -------------------------------------------------------------
install:
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     word [andm], 0xFFFF
        mov     si, 0x81
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 13
        mov     [prev], si
.next:  call    skip
        je      .parsed
        inc     byte [items]
        mov     dx, si
        cmp     al, '/'
        je      .switch
.word:  inc     si                      ; the list
        call    issep
        jne     .word
        cmp     word [path], 0
        jne     .many
        mov     [path], dx
        mov     [pathend], si
        mov     [prev], si
        jmp     .next
.many:  mov     ax, m_many
        jmp     bad

.switch:
        mov     di, swbuf               ; in upper case, up to the next one
.sw:    lodsb
        call    upper
        cmp     di, swbuf + 11
        jae     .long
        stosb
.long:  call    issep
        je      .swend
        cmp     al, '/'
        jne     .sw
.swend: mov     byte [di], 0
        cmp     word [swbuf], '/?'
        jne     .which
        cmp     byte [swbuf + 2], 0
        je      help
.which: mov     bx, switches            ; one of these?
.try:   mov     di, swbuf
.cmp:   mov     al, [bx]
        inc     bx
        cmp     al, [di]
        jne     .differ
        inc     di
        or      al, al
        jnz     .cmp
        mov     ax, [bx]                ; found: it ANDs and ORs the state
        and     [andm], ax
        and     [orm], ax
        mov     ax, [bx + 2]
        or      [orm], ax
        test    ah, M_ENV >> 8
        jz      .done
        push    word [prev]
        pop     word [envsw]
        mov     [envend], si
.done:  mov     [prev], si
        jmp     .next
.differ:
        dec     bx                      ; to the next one
.end:   inc     bx
        cmp     byte [bx - 1], 0
        jne     .end
        add     bx, 4
        cmp     byte [bx], 0
        jne     .try
        mov     ax, m_value             ; none: a wrong value,
        cmp     word [swbuf], '/X'
        jne     .path
        cmp     byte [swbuf + 2], ':'
        je      bad
.path:  mov     di, swbuf
        mov     bx, m_pathsw
        mov     cx, 5
        call    same
        jne     .sws
        mov     ax, m_value
        cmp     byte [di], ':'
        je      bad
        mov     ax, m_missing           ; none at all,
        cmp     byte [di], 0
        je      bad
.sws:   mov     ax, m_switch            ; or no such switch
        jmp     bad

.parsed:
        mov     ax, 0xB700              ; already there?
        int     0x2F
        cmp     al, 0xFF
        je      again
        jmp     load

; ---- APPEND again: change what is there ----------------------------------------
again:  mov     dx, [envsw]             ; /E only the first time
        or      dx, dx
        jz      .ok
        mov     [prev], dx
        mov     si, [envend]
        mov     ax, m_switch
        jmp     bad
.ok:    mov     ax, 0xB706
        int     0x2F
        call    newmode
        mov     ax, 0xB707
        int     0x2F
        mov     [mode], bx
        cmp     word [path], 0
        je      .show
        call    getlist
        test    byte [mode + 1], M_ENV >> 8
        jnz     .env
        mov     ax, 0xB704
        int     0x2F
        mov     si, newlist
.copy:  lodsb
        stosb
        or      al, al
        jnz     .copy
.quit:  mov     ax, 0x4C00
        int     0x21
quit    equ     .quit
.env:   call    setenv
        jmp     quit
.show:  cmp     byte [items], 0
        jne     quit
        test    byte [mode + 1], M_ENV >> 8
        jnz     .ownenv
        mov     ax, 0xB704
        int     0x2F
        push    es
        pop     ds
        mov     si, di
        jmp     short .list
.ownenv:
        mov     ds, [0x2C]              ; APPEND= in ours
        xor     si, si
.var:   cmp     byte [si], 0
        je      .empty
        push    cs
        pop     es
        mov     di, m_var
        mov     cx, 7
        repe    cmpsb
        je      .list
.skip:  lodsb
        or      al, al
        jnz     .skip
        jmp     .var
.empty: push    cs
        pop     ds
        mov     si, m_var + 7           ; (a zero there)
.list:  push    cs
        pop     es
        mov     di, line                ; "APPEND=" and it, or "No Append"
        cmp     byte [si], 0
        jne     .some
        push    cs
        pop     ds
        mov     si, m_none
        jmp     short .char
.some:  push    ds
        push    cs
        pop     ds
        push    si
        mov     si, m_var
        mov     cx, 7
        rep     movsb
        pop     si
        pop     ds
.char:  lodsb
        stosb
        or      al, al
        jnz     .char
        push    cs
        pop     ds
        mov     word [di - 1], 0x0A0D
        inc     di
        mov     cx, di
        mov     dx, line
        sub     cx, dx
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        jmp     quit

; ---- the first APPEND: stays -------------------------------------------------
load:   mov     bx, M_ON | M_PATH
        call    newmode
        mov     [mode], bx
        cmp     word [path], 0
        je      .hook
        call    getlist
        test    bh, M_ENV >> 8
        jz      .own
        call    setenv
        jmp     short .hook
.own:   mov     si, newlist
        mov     di, list
        mov     cx, LISTMAX + 1
        rep     movsb
.hook:  mov     ax, 0x3521
        int     0x21
        mov     [old21], bx
        mov     [old21 + 2], es
        mov     ax, 0x352F
        int     0x21
        mov     [old2f], bx
        mov     [old2f + 2], es
        mov     dx, new21
        mov     ax, 0x2521
        int     0x21
        mov     dx, new2f
        mov     ax, 0x252F
        int     0x21
        mov     es, [0x2C]              ; no environment of its own
        mov     ah, 0x49
        int     0x21
        mov     dx, (RESEND - $$ + 0x100 + 15) / 16
        mov     ax, 0x3100
        int     0x21

; ---- helpers --------------------------------------------------------------

; BX = the state, changed by the switches
newmode:
        and     bx, [andm]
        or      bx, [orm]
        ret

; The list from the command line to newlist, in upper case; ";" first: none
getlist:
        mov     si, [path]
        mov     di, newlist
        cmp     byte [si], ';'
        je      .end
.char:  cmp     si, [pathend]
        je      .end
        cmp     di, newlist + LISTMAX
        jae     .long
        lodsb
        call    upper
        stosb
        jmp     .char
.long:  mov     dx, [path]
        mov     [prev], dx
        mov     si, [pathend]
        mov     ax, m_param
        jmp     bad
.end:   mov     byte [di], 0
        ret

; APPEND=newlist in the environment of the program that started us (the
; shell), as its SET would
setenv: mov     es, [0x16]
        mov     es, [es:0x2C]
        xor     di, di
.var:   cmp     byte [es:di], 0         ; take the old one out
        je      .end
        mov     si, m_var
        mov     cx, 7
        mov     bx, di
        repe    cmpsb
        je      .old
        mov     di, bx
.skip:  inc     di
        cmp     byte [es:di - 1], 0
        jne     .skip
        jmp     .var
.old:   mov     si, bx                  ; DI: in it
.past:  inc     di
        cmp     byte [es:di - 1], 0
        jne     .past
.move:  mov     al, [es:di]             ; the rest down: each string, and
        mov     [es:si], al             ; the final 0
        or      al, al
        jz      .moved
.mstr:  inc     di
        inc     si
        mov     al, [es:di]
        mov     [es:si], al
        or      al, al
        jnz     .mstr
        inc     di
        inc     si
        jmp     .move
.moved: mov     di, bx
        jmp     .var
.end:   mov     ax, es                  ; DI = the final 0. Room? (Also
                                        ; for none: "APPEND=", as MS-DOS)
        dec     ax
        push    ds
        mov     ds, ax
        mov     ax, [3]
        pop     ds
        mov     cl, 4
        shl     ax, cl
        sub     ax, di
        mov     si, newlist
        mov     cx, 7 + 2
.len:   inc     cx
        lodsb
        or      al, al
        jnz     .len
        cmp     ax, cx
        jb      .full
        mov     si, m_var
        mov     cx, 7
        rep     movsb
        mov     si, newlist
.copy:  lodsb
        stosb
        or      al, al
        jnz     .copy
        stosb
        ret
.full:  mov     si, m_full
        mov     bx, 2
        call    putsz
        jmp     fail

; ZF if CX characters at DI are those at BX; DI moves past them
same:   mov     al, [bx]
        inc     bx
        scasb
        jne     .ret
        loop    same
.ret:   ret

help:   mov     si, m_help
        mov     bx, 1
        call    putsz
        jmp     quit

; Message AX, then what the command line has from [prev] up to SI
bad:    push    si
        mov     si, ax
        mov     bx, 2
        call    putsz
        pop     cx
        mov     dx, [prev]
        sub     cx, dx
        mov     ah, 0x40
        int     0x21
        mov     si, m_crlf
        call    putsz
fail:   mov     ax, 0x4C01
        int     0x21

putsz:  mov     dx, si                  ; SI to handle BX, ends with 0
.end:   lodsb
        or      al, al
        jnz     .end
        mov     cx, si
        sub     cx, dx
        dec     cx
        mov     ah, 0x40
        int     0x21
        ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 0x20
.ret:   ret

; Past blanks: AL = the next character, ZF at the end
skip:   call    issep
        jne     .ret
        cmp     al, 13
        je      .ret
        inc     si
        jmp     skip
.ret:   ret
issep:  mov     al, [si]                ; ZF if [SI] ends a parameter
        cmp     al, 13
        je      .ret
        cmp     al, ' '
        je      .ret
        cmp     al, 9
.ret:   ret

switches:                               ; name, AND, OR
        db      '/X', 0
        dw      0xFFFF, M_X
        db      '/X:ON', 0
        dw      0xFFFF, M_X
        db      '/X:OFF', 0
        dw      ~M_X, 0
        db      '/PATH:ON', 0
        dw      0xFFFF, M_PATH
        db      '/PATH:OFF', 0
        dw      ~M_PATH, 0
        db      '/E', 0
        dw      0xFFFF, M_ENV
        db      0
m_pathsw:       db '/PATH'
m_many:         db 'Too many parameters - ', 0
m_switch:       db 'Invalid switch - ', 0
m_value:        db 'Parameter value not allowed - ', 0
m_missing:      db 'Required parameter missing - ', 0
m_param:        db 'Invalid parameter - ', 0
m_full:         db 'Out of environment space'
m_crlf:         db 13, 10, 0
m_none:         db 'No Append', 0
m_help:         db 'Looks for files also in other directories.', 13, 10, 13, 10
                db 'APPEND [d:]path[;...] [/X[:ON|:OFF]] [/PATH:ON|/PATH:OFF] [/E]', 13, 10
                db 'APPEND ;', 13, 10, 13, 10
                db '  path       where to look when a file is not found', 13, 10
                db '  /X:ON      also when looking for files and running programs', 13, 10
                db '  /PATH:OFF  only for names without a drive or directory', 13, 10
                db '  /E         the list in the environment variable APPEND;', 13, 10
                db '             only the first time', 13, 10, 13, 10
                db 'APPEND ; empties the list, APPEND alone shows it.', 13, 10, 0

        section .bss
bss:
prev:   resw 1                          ; where the last parameter ended
path:   resw 1
pathend: resw 1
envsw:  resw 1
envend: resw 1
andm:   resw 1
orm:    resw 1
items:  resb 1
swbuf:  resb 12
newlist: resb LISTMAX + 1
line:   resb LISTMAX + 12
bss_end:
