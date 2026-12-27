; SPDX-License-Identifier: GPL-3.0-only
; KEYB: a keyboard layout.
;
;   KEYB [xx[,[yyy][,[drive:][path]filename]]] [/E] [/ID:nnn]
;
; As MS-DOS 5's: the layouts US, UK, GR and FR for code pages 437 and 850,
; and ours, GRTANDY for the German keyboard of the Tandy 1000 (on a Tandy
; 1000 its Up, Left and keypad . stay those in every layout), from
; KEYBOARD.SYS (ours: tools/keyboard.py; by default next to KEYB.COM,
; else in the current directory). AltGr is the right Alt key, on a keyboard
; without one Ctrl+Alt; dead keys; Ctrl+Alt+F1 switches to US, Ctrl+Alt+F2
; back. Run again, it changes the layout of the KEYB in memory; alone, it
; tells which one that is. INT 2Fh AX=AD80h finds it.
;
; In memory stay the PSP, the code below and one layout: under 1 KB (MS-DOS
; 5's: 6 KB). The BIOS handles every key first, Shift, Caps Lock, Ctrl-Break
; and Ctrl+Alt+Del included; KEYB then changes the key it put into the
; buffer, takes it out or puts one in. So it works with any BIOS, the XT's
; too, which knows nothing of INT 15h AH=4Fh.
        cpu     8086
        org     0x100

TABLE_MAX       equ     400             ; (tools/keyboard.py)
KEYS            equ     53

; ---- the rest ---------------------------------------------------------------
        %include "help.inc"
install:
        helpopt 'KEYB', ' [xx[,[yyy][,[drive:][path]filename]]] [/E] [/ID:nnn]'
        cld
        mov     di, code                ; the variables: 0
        mov     cx, fbuf - code
        xor     al, al
        rep     stosb
        mov     si, 0x81
        call    blanks
        cmp     al, 13
        jne     .args
        jmp     status
.args:  cmp     al, '/'
        je      .switch
        mov     di, code                ; xx
        mov     bx, code + 78
        call    word_
        cmp     al, ','
        jne     .switch
        inc     si                      ; ,yyy
        call    number
        mov     [page], dx
        cmp     byte [si], ','
        jne     .switch
        inc     si                      ; ,file
        mov     di, file
        mov     bx, file + 78
        call    word_
.switch:
        call    blanks
        cmp     al, 13
        je      .load
        cmp     al, ','                 ; (more commas: nothing)
        jne     .sw
        inc     si
        jmp     .switch
.sw:    mov     [badat], si
        cmp     al, '/'
        jne     .bad
        mov     al, [si + 1]
        call    upper
        cmp     al, 'E'
        jne     .id
        add     si, 2
        jmp     .end
.id:    cmp     al, 'I'
        jne     .bad
        mov     ax, [si + 2]
        and     al, 0xDF
        cmp     ax, 'D:'
        jne     .bad
        add     si, 4
.digit: lodsb
        cmp     al, '0'
        jb      .done
        cmp     al, '9'
        jbe     .digit
.done:  dec     si
.end:   mov     al, [si]
        cmp     al, ' '
        je      .switch
        cmp     al, 9
        je      .switch
        cmp     al, 13
        je      .switch
        cmp     al, '/'
        je      .switch
.bad:   mov     dx, m_switch            ; "Invalid switch - x"
        call    print
        mov     si, [badat]
.badc:  lodsb
        cmp     al, ' '
        je      .bade
        cmp     al, 9
        je      .bade
        cmp     al, 13
        je      .bade
        mov     dl, al
        mov     ah, 2
        int     0x21
        cmp     byte [si], '/'
        jne     .badc
.bade:  mov     dx, m_crlf
        call    print
        mov     al, 1
        jmp     quit

.load:  call    readfile                ; the table for xx and yyy
        mov     bx, 0
        cmp     byte [code + 8], 0      ; eight letters at most
        jne     .none
        push    cs
        pop     es
        mov     si, fbuf + 9
        mov     cl, [fbuf + 8]
        mov     ch, 0
        mov     bx, 0                   ; a table for xx at all
.find:  jcxz    .none
        push    si
        push    cx
        mov     di, code
        mov     cx, 8
        repe    cmpsb
        pop     cx
        pop     si
        jne     .next
        inc     bx
        mov     ax, [si + 8]
        cmp     word [page], 0
        jne     .page
        cmp     ax, 437                 ; (437 when none is asked for)
        je      .found
.page:  cmp     ax, [page]
        je      .found
.next:  add     si, 14
        loop    .find
.none:  mov     dx, m_code
        or      bx, bx
        jz      .err
        mov     dx, m_page
.err:   call    print
        mov     al, 1
        jmp     quit

.found: mov     [page], ax
        push    si                      ; room for the largest table
        mov     si, fbuf + 9 + 12
        mov     cl, [fbuf + 8]
        mov     ch, 0
        xor     dx, dx
.max:   cmp     dx, [si]
        jae     .less
        mov     dx, [si]
.less:  add     si, 14
        loop    .max
        mov     [most], dx
        pop     si
        mov     cx, [si + 12]
        mov     si, [si + 10]
        add     si, fbuf
        call    tandy
        mov     ax, 0xAD80              ; KEYB in memory already: ours?
        push    si
        push    cx
        int     0x2F
        pop     cx
        pop     si
        cmp     al, 0xFF
        jne     .new
        cmp     word [es:di], 'LK'
        jne     .new
        cmp     word [es:di + 2], 'B' + 512
        jne     .new
        mov     dx, m_room
        cmp     cx, [es:room]
        ja      .err
        call    settle                  ; it gets the table (one KEYB:
        xor     al, al                  ; the same places)
        jmp     quit

.new:   push    cs                      ; another one's AD80h may have
        pop     es                      ; changed ES
        jmp     resident

; KEYB alone: the layout in memory
status: mov     ax, 0xAD80
        int     0x2F
        mov     dx, m_none
        cmp     al, 0xFF
        jne     .say
        cmp     word [es:di], 'LK'
        jne     .say
        mov     dx, m_current
        call    print
        push    es
        push    ds
        push    es
        pop     ds
        mov     si, kbcode
        push    cs
        pop     es
        mov     di, code
        mov     cx, 4
        rep     movsw
        pop     ds
        pop     es
        mov     byte [code + 8], 0
        mov     dx, code
        call    print
        mov     dx, m_page2
        call    print
        mov     ax, [es:kbpage]
        call    decimal
        mov     dx, m_crlf
.say:   call    print
        mov     dx, m_con
        call    print
        xor     al, al
        jmp     quit

quit:   mov     ah, 0x4C
        int     0x21

; KEYBOARD.SYS to fbuf: the one asked for, or next to KEYB.COM, or here
readfile:
        mov     dx, file
        cmp     byte [file], 0
        jne     .open
        mov     es, [0x2C]              ; KEYB.COM's directory
        xor     di, di
        xor     al, al
.var:   mov     cx, 0xFFFF
        repne   scasb
        cmp     byte [es:di], 0
        jne     .var
        add     di, 3                   ; (past the count)
        mov     si, di
        mov     bx, file                ; up to its last backslash
        push    es
        pop     ds
        push    cs
        pop     es
        mov     di, bx
.copy:  lodsb
        stosb
        cmp     al, '\'
        jne     .nosl
        mov     bx, di
.nosl:  or      al, al
        jnz     .copy
        push    cs
        pop     ds
        mov     di, bx
        mov     si, m_file
.name:  lodsb
        stosb
        or      al, al
        jnz     .name
        mov     dx, file
        call    .try
        mov     dx, m_file
.open:  call    .try
        mov     dx, m_bad
        call    print
        mov     al, 2
        jmp     quit
.try:   mov     ax, 0x3D00
        int     0x21
        jc      .ret
        mov     bx, ax
        mov     dx, fbuf
        mov     cx, FBUF
        mov     ah, 0x3F
        int     0x21
        pushf
        mov     ah, 0x3E
        int     0x21
        popf
        jc      .ret
        cmp     ax, 9
        jb      .ret
        mov     ax, [fbuf]              ; ours?
        cmp     ax, 'LI'
        jne     .ret
        mov     ax, [fbuf + 2]
        cmp     ax, 'ON'
        jne     .ret
        cmp     word [fbuf + 6], '2' + 0x1A00   ; (8-letter codes)
        jne     .ret
        pop     ax                      ; yes: done
.ret:   ret

; On a Tandy 1000 its keyboard's Up, Left and keypad . send 29h, 2Bh and
; 56h, the scan codes of a PC's keys left of 1, right of ' and left of Z:
; these stay the BIOS's in the table at SI, whatever the layout. A Tandy
; 1000: 21h at F000:C000 (as Tandy's own programs ask) and an IBM PC's model
; byte, FFh.
tandy:  push    ds
        mov     ax, 0xF000
        mov     ds, ax
        cmp     byte [0xC000], 0x21
        jne     .no
        mov     ax, 0xFFFF
        mov     ds, ax
        cmp     byte [0x000E], 0xFF
.no:    pop     ds
        jne     .ret
        or      byte [si + 1 + (0x29 - 2) * 6 + 5], 0x80
        or      byte [si + 1 + (0x2B - 2) * 6 + 5], 0x80
        or      byte [si + 1 + (KEYS - 1) * 6 + 5], 0x80
.ret:   ret

blanks: lodsb
        cmp     al, ' '
        je      blanks
        cmp     al, 9
        je      blanks
        dec     si
        ret

; a word (up to a comma, blank or switch) at SI, upper case, to DI (up to BX)
word_:  call    blanks
.next:  lodsb
        cmp     al, ','
        je      .end
        cmp     al, ' '
        je      .end
        cmp     al, 9
        je      .end
        cmp     al, 13
        je      .end
        cmp     al, '/'
        je      .end
        call    upper
        cmp     di, bx
        jae     .next
        stosb
        jmp     .next
.end:   dec     si
        mov     byte [di], 0
        ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 'a' - 'A'
.ret:   ret

; a decimal number at SI to DX; letters in it: an invalid code page
number: call    blanks
        xor     dx, dx
.digit: lodsb
        cmp     al, '0'
        jb      .end
        cmp     al, '9'
        ja      .end
        sub     al, '0'
        cbw
        xchg    ax, dx
        mov     cx, 10
        push    dx
        mul     cx
        pop     dx
        add     dx, ax
        jmp     .digit
.end:   dec     si
        call    blanks
        cmp     al, ','
        je      .ret
        cmp     al, 13
        je      .ret
        cmp     al, '/'
        je      .ret
        mov     dx, 1                   ; (no code page is 1)
.ret:   ret

; AX in decimal
decimal:
        mov     bx, 10
        xor     cx, cx
.div:   xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .div
.out:   pop     dx
        add     dl, '0'
        mov     ah, 2
        int     0x21
        loop    .out
        ret

; the text at DX, ending with 0
print:  push    si
        mov     si, dx
.len:   lodsb
        or      al, al
        jnz     .len
        mov     cx, si
        sub     cx, dx
        dec     cx
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        pop     si
        ret

m_file:         db      'KEYBOARD.SYS', 0
m_room:         db      'The KEYB in memory has no room for this layout', 13, 10, 0
m_switch:       db      'Invalid switch - ', 0
m_crlf:         db      13, 10, 0
m_code:         db      'Invalid keyboard code specified', 13, 10, 0
m_page:         db      'Invalid code page specified', 13, 10, 0
m_bad:          db      'Bad or missing Keyboard Definition File', 13, 10, 0
m_none:         db      'KEYB has not been installed', 13, 10, 0
m_current:      db      'Current keyboard code: ', 0
m_page2:        db      '  code page: ', 0
m_con:          db      'Active code page not available from CON device', 13, 10, 0

; ours, resident: the code down into the PSP, the table, the vectors.
; (Last: the code from here on is above where all of it goes.)
resident:
        push    si
        push    cx
        mov     si, section.res.start
        mov     di, sig
        mov     cx, tbl - sig
        rep     movsb
        pop     cx
        pop     si
        mov     ax, [most]
        mov     [room], ax
        call    settle
        xor     ax, ax
        mov     es, ax
        mov     ax, [es:0x480]          ; the key buffer, if the BIOS says
        or      ax, ax
        jz      .vec
        mov     [bufbeg], ax
        mov     ax, [es:0x482]
        mov     [bufend], ax
.vec:   mov     ah, 0xC0                ; does INT 9 tell INT 15h AH=4Fh?
        stc                             ; then the byte comes from there:
        int     0x15                    ; on an AT, reading port 60h
        jc      .xt                     ; again may take the next one
        or      ah, ah
        jnz     .xt
        test    byte [es:bx + 5], 0x10
        jz      .xt
        mov     ax, 0x3515
        int     0x21
        mov     [old15], bx
        mov     [old15 + 2], es
        mov     dx, int15
        mov     ax, 0x2515
        int     0x21
        jmp     short .nine
.xt:    mov     word [int9.xt], 0x9090  ; an XT: the port, which keeps it
.nine:  mov     ax, 0x3509
        int     0x21
        mov     [old9], bx
        mov     [old9 + 2], es
        mov     ax, 0x352F
        int     0x21
        mov     [old2f], bx
        mov     [old2f + 2], es
        mov     dx, int9
        mov     ax, 0x2509
        int     0x21
        mov     dx, int2f
        mov     ax, 0x252F
        int     0x21
        mov     es, [0x2C]              ; no environment
        mov     ah, 0x49
        int     0x21
        mov     word [0x2C], 0
        mov     dx, [room]              ; the PSP's head, the code, the room
        add     dx, tbl + 15
        mov     cl, 4
        shr     dx, cl
        mov     ax, 0x3100
        int     0x21


; (high, as resident: the table goes where the low code is)
; the table (CX bytes at SI), the code and the code page to the KEYB at ES
settle: mov     di, tbl
        pushf                           ; no key while the table is half
        cli                             ; old, half new
        rep     movsb
        mov     byte [es:active], 1
        mov     byte [es:pending], 0
        popf
        mov     si, code
        mov     di, kbcode
        mov     cx, 4
        rep     movsw
        mov     ax, [page]
        mov     [es:kbpage], ax
        ret

; ---- resident: moved down into the PSP, from 50h on ------------------------
        section res follows=.text vstart=0x50
sig:    db      'LKB', 2                ; INT 2Fh AX=AD80h: ES:DI here
active: db      1                       ; 0: US (Ctrl+Alt+F1)
kbcode: times 8 db 0                    ; GR, GRTANDY
kbpage: dw      0
pending: db     0                       ; a dead key's accent
prefix: db      0                       ; E0h or E1h before this key
ralt:   db      0                       ; bit 7: the right Alt key is down
room:   dw      0                       ; for a table, from tbl on
bufbeg: dw      0x1E                    ; the BIOS's key buffer
bufend: dw      0x3E
old9:   dd      0
old2f:  dd      0
old15:  dd      0
scan:   db      0                       ; the byte from port 60h, 0: none

int2f:  cmp     ax, 0xAD80
        jne     .chain
        mov     al, 0xFF
        push    cs
        pop     es
        mov     di, sig
        iret
.chain: jmp     far [cs:old2f]

; the byte the BIOS takes from port 60h, after the other handlers
int15:  cmp     ah, 0x4F
        jne     .chain
        pushf
        call    far [cs:old15]
        jnc     .eaten                  ; (CF clear: someone took it)
        mov     [cs:scan], al
.eaten: retf    2
.chain: jmp     far [cs:old15]

int9:   push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        mov     ax, 0x40                ; ES: the BIOS's data, DS: ours
        mov     es, ax
        push    cs
        pop     ds
        mov     di, [es:0x1C]
.xt:    jmp     short .bios9            ; an XT: NOPs, the port keeps its
        in      al, 0x60                ; byte (an AT: from INT 15h AH=4Fh)
        mov     [scan], al
.bios9: pushf                           ; the BIOS first
        call    far [old9]
        call    .key9
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        iret
.key9:  xor     ax, ax                  ; the byte, the next time none
        xchg    al, [scan]
        or      al, al                  ; no byte for us
        jz      .r
        xchg    ah, [prefix]            ; DH: E0h for a grey key
        cmp     al, 0xE0
        je      .pre
        cmp     al, 0xE1
        jne     .go
.pre:   mov     [prefix], al
.go:    mov     dx, ax
        cmp     dh, 0xE0                ; the right Alt key: AltGr
        jne     .notr
        mov     al, dl
        and     al, 0x7F
        cmp     al, 0x38
        jne     .notr
        not     dl                      ; (up: bit 7)
        mov     [ralt], dl
.r:     ret
.notr:  test    dl, 0x80
        jnz     .r                      ; let go, E0h, E1h
        cmp     dl, 0x46                ; Ctrl+Break empties the buffer:
        je      .r                      ; the BIOS's (Scroll Lock gives none)
        xor     bp, bp                  ; BP: the BIOS gave CX
        cmp     di, [es:0x1C]
        je      .hot
        mov     cx, [es:di]
        mov     [es:0x1C], di           ; out again, for now
        inc     bp
.hot:   mov     al, [es:0x17]           ; Ctrl+Alt+F1, F2
        and     al, 0x0C
        cmp     al, 0x0C
        jne     .key
        or      dh, dh
        jnz     .key
        mov     al, dl
        sub     al, 0x3B
        cmp     al, 1
        ja      .key
        mov     [active], al
        jmp     .none                   ; a waiting accent: out alone
.bios:  or      bp, bp                  ; not ours: the BIOS's key, if any
        jz      .r
        mov     bx, cx
        jmp     .word
.key:   cmp     byte [active], 0
        je      .bios
        or      dh, dh
        jnz     .bios
        mov     al, dl                  ; its row: scan codes 02h-35h, 56h
        cmp     al, 0x56
        je      .less
        cmp     al, 0x35
        ja      .bios
        sub     al, 2
        jb      .bios
        jmp     .row
.less:  mov     al, KEYS - 1
.row:   mov     ah, 6
        mul     ah
        add     ax, tbl + 1
        mov     si, ax
        test    byte [si + 5], 0x80
        jnz     .bios
        mov     al, [es:0x17]           ; Shift, Ctrl, Alt, Caps Lock
        test    byte [ralt], 0x80       ; right Alt: AltGr
        jnz     .altgr
        test    al, 8
        jz      .ctrl                   ; no Alt
        test    al, 4
        jz      .alt                    ; Alt alone
        test    byte [es:0x96], 0x10    ; Ctrl+Alt: AltGr, but on an
        jnz     .leave                  ; enhanced keyboard the BIOS's
.altgr: test    al, 3
        jnz     .leave                  ; Shift+AltGr: the BIOS's
        mov     bl, [si + 4]
        or      bl, bl
        jz      .leave
        mov     ah, 8
        jmp     .char
.alt:   mov     bh, [si + 3]
        mov     bl, 0
        or      bh, bh
        jz      .none
        jmp     .word
.ctrl:  test    al, 4
        jz      .plain
        mov     bl, [si + 2]
        cmp     bl, 0xFF
        je      .none
        jmp     .scan
.plain: xor     bx, bx                  ; 0: without Shift, 1: with
        test    al, 3
        jz      .caps
        inc     bx
.caps:  test    al, 0x40
        jz      .pick
        test    byte [tbl], 1        ; a Shift Lock
        jnz     .lock
        test    byte [si + 5], 1     ; a letter
        jz      .pick
        xor     bl, 1
        jmp     .pick
.lock:  mov     bl, 1
.pick:  mov     ah, 2
        or      bl, bl
        jz      .get
        mov     ah, 4
.get:   mov     bl, [bx + si]
        or      bl, bl
        jz      .none
.char:  test    [si + 5], ah
        jz      .scan
        mov     [pending], bl           ; a dead key: waits for the next
        ret
.scan:  mov     bh, dl
        jmp     .word

.leave: or      bp, bp
        jz      .none
        cmp     dl, 0x56                ; the 102nd key: some BIOSes know it,
        je      .none                   ; but not here
        mov     bx, cx
.word:  mov     al, 0                   ; after a dead key
        xchg    al, [pending]
        or      al, al
        jz      .put
        call    combine
        jc      .one
        cmp     bl, ' '
        je      .acc
        push    bx                      ; the accent, then the key
        mov     bl, al
        mov     bh, 0
        call    .put
        pop     bx
        jmp     .put
.none:  mov     bl, 0                   ; nothing: a dead key's accent alone
        xchg    bl, [pending]
        or      bl, bl
        jnz     .one
.done:  ret
.acc:   mov     bl, al
.one:   mov     bh, 0                   ; BX into the BIOS's key buffer
.put:   mov     di, [es:0x1C]           ; (ES: 40h), if there is room
        lea     ax, [di + 2]
        cmp     ax, [bufend]
        jb      .in
        mov     ax, [bufbeg]
.in:    cmp     ax, [es:0x1A]
        je      .full
        mov     [es:di], bx
        mov     [es:0x1C], ax
.full:  ret

; the letter BL with the accent AL: CF and BL
combine:
        mov     si, tbl + 1 + KEYS * 6
.accent:
        mov     ah, [si]
        or      ah, ah
        jz      .no
        mov     cl, [si + 1]
        mov     ch, 0
        inc     si
        inc     si
        cmp     ah, al
        je      .pair
        shl     cx, 1
        add     si, cx
        jmp     .accent
.pair:  jcxz    .no
.next:  cmp     bl, [si]
        je      .hit
        inc     si
        inc     si
        loop    .next
.no:    clc
        ret
.hit:   mov     bl, [si + 1]
        stc
        ret

tbl:                                    ; [room] bytes from here (up to TABLE_MAX)


        section vars nobits vstart=0x1000   ; (above the file: a test sees to it)
code:   resb    80
page:   resw    1
most:   resw    1
badat:  resw    1
file:   resb    128 + 16                ; a directory and KEYBOARD.SYS
FBUF    equ     8192
fbuf:   resb    FBUF
