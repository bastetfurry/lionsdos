; SPDX-License-Identifier: GPL-3.0-only
; A terminal as the VT100 and ANSI's are, on the BIOS's text screen, for
; TELNET (and SSH). What comes from the other side goes to vtput, byte by
; byte; vtkey turns a key into what the other side wants for it.
;
; The includer has "vtreply": DS:SI, CX bytes back to the other side (the
; answers to ESC [ 6 n and ESC [ c). vtinit first, vtsync after a chunk
; (the cursor), vtdone at the end.
;
; Cursor: A B C D E F G H f d, s u, ESC 7 8; erasing: J K X; lines and
; characters: L M P @, S T; the scroll region (r); colours and bold,
; blinking and reverse (m); the DEC line drawing set for G0 and G1 (ESC ( 0,
; SO, SI); modes ?1 (cursor keys), ?7 (wrapping), ?25 (the cursor); ESC D
; E M c. UTF-8 to the PC's characters (cp437.inc), unless [vtraw].

; ---- start and end ----------------------------------------------------------

vtinit: mov     ah, 0x0F                ; the page and how wide
        int     0x10
        mov     [vtpage], bh
        mov     [vtcols], ah
        push    es
        xor     ax, ax
        mov     es, ax
        mov     al, [es:0x484]          ; rows - 1 (EGA and later)
        pop     es
        or      al, al
        jnz     .rows
        mov     al, 24
.rows:  mov     [vtbot], al
        inc     ax
        mov     [vtrows], al
        mov     ah, 3
        mov     bh, [vtpage]
        int     0x10
        mov     [vtshape], cx
        mov     [vtrow], dh
        mov     [vtcol], dl
        jmp     vtreset

; The cursor as it was, and where the terminal's is
vtdone: mov     cx, [vtshape]
        mov     ah, 1
        int     0x10
        ; fall through

; The BIOS's cursor where ours is
vtsync: push    ax
        push    bx
        push    dx
        mov     dh, [vtrow]
        mov     dl, [vtcol]
        mov     bh, [vtpage]
        mov     ah, 2
        int     0x10
        pop     dx
        pop     bx
        pop     ax
        ret

; ESC c: as at the start, but where the cursor is
vtreset:
        call    vtsgr0
        and     byte [vtraw], 1
        mov     byte [vttop], 0
        mov     al, [vtrows]
        dec     ax
        mov     [vtbot], al
        mov     byte [vtwrap], 1
        mov     word [vtg0], 'BB'
        mov     byte [vtshift], 0
        mov     byte [vtapp], 0
        mov     byte [vtnext], 0
        mov     byte [vtstate], 0
        call    vtattr
        mov     cx, [vtshape]
        mov     ah, 1
        int     0x10
        ret

; ---- what comes in ----------------------------------------------------------

; AL, one byte from the other side; keeps all
vtput:  push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    es
        push    ds
        pop     es
        mov     bl, [vtstate]
        mov     bh, 0
        shl     bx, 1
        call    [bx + .states]
        pop     es
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret
.states:
        dw      vtplain, vtesc, vtcsi, vtcharset, vtosc, vtutf

S_PLAIN equ     0
S_ESC   equ     1
S_CSI   equ     2
S_CHARS equ     3
S_OSC   equ     4
S_UTF   equ     5

vtplain:
        cmp     al, 0x20
        jb      vtcontrol
        cmp     al, 0x7F
        je      .ret                    ; DEL: nothing
        jb      vtshow
        cmp     byte [vtraw], 0         ; (or ESC [ 11 m: the PC's own)
        jne     vtchar
        cmp     al, 0xC2                ; UTF-8: the first of 2, 3 or 4
        jb      .bad
        mov     ah, 0
        mov     cl, 1
        and     al, 0x3F
        cmp     al, 0x20
        jb      .first
        and     al, 0x1F
        inc     cx
        cmp     al, 0x10
        jb      .first
        inc     cx                      ; 4: past what a word holds
        mov     ax, 0xFFFF
.first: mov     [vtuni], ax
        mov     [vtmore], cl
        mov     byte [vtstate], S_UTF
.ret:   ret
.bad:   mov     al, '?'
        jmp     vtchar

vtutf:  mov     ah, al
        and     ah, 0xC0
        cmp     ah, 0x80
        je      .more
        mov     byte [vtstate], S_PLAIN ; broken off: the new one as it is
        push    ax
        mov     al, '?'
        call    vtchar
        pop     ax
        jmp     vtplain
.more:  mov     bx, [vtuni]
        cmp     bx, 0xFFFF
        je      .count
        and     al, 0x3F
        mov     cl, 6
        shl     bx, cl
        or      bl, al
        mov     [vtuni], bx
.count: dec     byte [vtmore]
        jnz     .ret
        mov     byte [vtstate], S_PLAIN
        xchg    ax, bx
        mov     di, unicode
        mov     cx, CP437N
        repne   scasw
        mov     al, '?'
        jne     .show
        sub     di, unicode + 2
        shr     di, 1
        mov     al, [di + cp437]
.show:  jmp     vtchar
.ret:   ret

; A character to show, through the line drawing set if it is chosen
vtshow: cmp     al, 0x5F
        jb      vtchar
        mov     bl, [vtshift]
        mov     bh, 0
        cmp     byte [bx + vtg0], '0'
        jne     vtchar
        mov     bx, vtdec - 0x5F
        xlat
        ; fall through

; AL to the screen at the cursor, in the colours; wraps as the VT100 does:
; at the last column the next character goes to the next line first
vtchar: cmp     byte [vtnext], 0
        je      .here
        mov     byte [vtnext], 0
        mov     byte [vtcol], 0
        push    ax
        call    vtindex
        pop     ax
.here:  call    vtsync
        mov     bh, [vtpage]
        mov     bl, [vtcur]
        mov     cx, 1
        mov     ah, 9
        int     0x10
        mov     al, [vtcol]
        inc     ax
        cmp     al, [vtcols]
        jb      .right
        mov     al, [vtwrap]            ; the last column: wrap next time
        mov     [vtnext], al
        ret
.right: mov     [vtcol], al
        ret

vtcontrol:
        cmp     al, 27
        je      .esc
        mov     byte [vtnext], 0
        cmp     al, 13
        je      .cr
        cmp     al, 10
        je      vtindex
        cmp     al, 11
        je      vtindex
        cmp     al, 12
        je      vtindex
        cmp     al, 8
        je      .bs
        cmp     al, 9
        je      .tab
        cmp     al, 7
        je      .bell
        cmp     al, 14
        je      .so
        cmp     al, 15
        je      .si
        ret
.esc:   mov     byte [vtstate], S_ESC
        ret
.cr:    mov     byte [vtcol], 0
        ret
.bs:    cmp     byte [vtcol], 0
        je      .ret
        dec     byte [vtcol]
.ret:   ret
.tab:   mov     al, [vtcol]
        or      al, 7
        inc     ax
        cmp     al, [vtcols]
        jb      .col
        mov     al, [vtcols]
        dec     ax
.col:   mov     [vtcol], al
        ret
.bell:  mov     ax, 0x0E07
        mov     bh, [vtpage]
        int     0x10
        ret
.so:    mov     byte [vtshift], 1
        ret
.si:    mov     byte [vtshift], 0
        ret

; Down a line; at the bottom of the region it scrolls
vtindex:
        mov     al, [vtrow]
        cmp     al, [vtbot]
        je      .scroll
        inc     ax
        cmp     al, [vtrows]
        jae     .ret
        mov     [vtrow], al
.ret:   ret
.scroll:
        mov     al, 1
        mov     ah, 6
        jmp     vtregion

; Up a line; at the top of the region it scrolls back
vtrindex:
        mov     al, [vtrow]
        cmp     al, [vttop]
        je      .scroll
        or      al, al
        jz      .ret
        dec     byte [vtrow]
.ret:   ret
.scroll:
        mov     al, 1
        mov     ah, 7
        ; fall through

; AH = 6 (up) or 7 (down), AL lines, from row CH = [vttop] to [vtbot]
vtregion:
        mov     ch, [vttop]
; ... from row CH
vtfrom: mov     dh, [vtbot]
; ... from row CH to DH, all of the width
vtlines:
        mov     cl, 0
        mov     dl, [vtcols]
        dec     dx
; ... the rectangle CX to DX; AL = 0 or more than it has: empty
vtrect: push    ax
        mov     al, dh
        sub     al, ch
        inc     ax                      ; its height
        pop     bx
        cmp     bl, al
        jb      .ok
        mov     bl, 0
.ok:    xchg    ax, bx
        mov     bh, [vtblank]
        int     0x10
        ret

; After ESC
vtesc:  mov     byte [vtstate], S_PLAIN
        cmp     al, '['
        je      .csi
        cmp     al, ']'
        je      .osc
        cmp     al, '('
        je      .g0
        cmp     al, ')'
        je      .g1
        cmp     al, 'D'
        je      vtindex
        cmp     al, 'M'
        je      vtrindex
        cmp     al, 'E'
        je      .nel
        cmp     al, '7'
        je      vtsave
        cmp     al, '8'
        je      vtrestore
        cmp     al, 'c'
        je      .reset
        ret                             ; = > and others: nothing
.csi:   mov     byte [vtstate], S_CSI
        mov     di, vtpar
        mov     cx, 8 * 2 + 2 + 1       ; the numbers, how many, '?'
        xor     ax, ax
        rep     stosb
        ret
.osc:   mov     byte [vtstate], S_OSC
        ret
.g0:    mov     byte [vtg], 0
        jmp     short .g
.g1:    mov     byte [vtg], 1
.g:     mov     byte [vtstate], S_CHARS
        ret
.nel:   mov     byte [vtcol], 0
        jmp     vtindex
.reset: call    vtreset
        mov     word [vtrow], 0
        mov     ax, 0x0600
        mov     ch, 0
        jmp     vtlinesall

vtcharset:
        mov     byte [vtstate], S_PLAIN
        mov     bl, [vtg]
        mov     bh, 0
        mov     [bx + vtg0], al
        ret

; ESC ] ... BEL or ESC \: a title for a window we do not have
vtosc:  cmp     al, 7
        je      .end
        cmp     al, 27
        jne     .ret
.end:   mov     byte [vtstate], S_PLAIN
        cmp     al, 27                  ; (the \ after it shows nothing)
        jne     .ret
        mov     byte [vtstate], S_ESC
.ret:   ret

vtsave: mov     ax, [vtrow]             ; (and vtcol)
        mov     [vtsaved], ax
        mov     ax, [vtfg]
        mov     [vtsaved + 2], ax
        mov     ax, [vtbg]
        mov     [vtsaved + 4], ax
        ret

vtrestore:
        mov     ax, [vtsaved]
        mov     [vtrow], ax
        mov     ax, [vtsaved + 2]
        mov     [vtfg], ax
        mov     ax, [vtsaved + 4]
        mov     [vtbg], ax
        mov     byte [vtnext], 0
        jmp     vtattr

; ---- ESC [ -----------------------------------------------------------------

vtcsi:  mov     bx, [vtn]
        cmp     al, '0'
        jb      .other
        cmp     al, '9'
        ja      .other
        sub     al, '0'
        cbw
        xchg    ax, cx
        shl     bx, 1
        mov     ax, [bx + vtpar]
        mov     dx, 10
        mul     dx
        add     ax, cx
        mov     [bx + vtpar], ax
        ret
.other: cmp     al, ';'
        jne     .notsep
        cmp     bx, 7
        jae     .ret
        inc     word [vtn]
.ret:   ret
.notsep:
        cmp     al, '?'
        je      .priv
        cmp     al, '>'
        je      .priv
        cmp     al, 0x40                ; a final byte ends it
        jb      .ret
        mov     byte [vtstate], S_PLAIN
        inc     word [vtn]              ; the numbers given
        mov     bx, vtfinals
.find:  cmp     byte [bx], 0
        je      .ret
        cmp     al, [bx]
        je      .found
        add     bx, 3
        jmp     .find
.found: cmp     byte [vtpriv], 0        ; ?: modes only
        je      .go
        cmp     al, 'h'
        je      .go
        cmp     al, 'l'
        jne     .ret
.go:    mov     cx, [vtpar]             ; the first, at least 1 (CX), as given (DX)
        mov     dx, cx
        or      cx, cx
        jnz     .one
        inc     cx
.one:   or      ch, ch
        jz      .jump
        mov     cx, 255
.jump:  jmp     [bx + 1]
.priv:  mov     [vtpriv], al
        ret

vtfinals:
        db      'A'
        dw      vtup
        db      'B'
        dw      vtdown
        db      'C'
        dw      vtright
        db      'D'
        dw      vtleft
        db      'E'
        dw      vtnextl
        db      'F'
        dw      vtprevl
        db      'G'
        dw      vtcolumn
        db      '`'
        dw      vtcolumn
        db      'H'
        dw      vtgoto
        db      'f'
        dw      vtgoto
        db      'd'
        dw      vtline
        db      'J'
        dw      vterase
        db      'K'
        dw      vteline
        db      'X'
        dw      vtechars
        db      'L'
        dw      vtinsl
        db      'M'
        dw      vtdell
        db      'P'
        dw      vtdelc
        db      '@'
        dw      vtinsc
        db      'S'
        dw      vtsup
        db      'T'
        dw      vtsdown
        db      'm'
        dw      vtsgr_
        db      'r'
        dw      vtscroll
        db      's'
        dw      vtsave
        db      'u'
        dw      vtrestore
        db      'h'
        dw      vtset
        db      'l'
        dw      vtclear
        db      'n'
        dw      vtstatus
        db      'c'
        dw      vtwhat
        db      0

vtup:   mov     al, [vtrow]
        mov     ah, 0
        cmp     al, [vttop]
        jb      .top
        mov     ah, [vttop]             ; (in the region: to its top)
.top:   sub     al, cl
        jc      .min
        cmp     al, ah
        jae     .set
.min:   mov     al, ah
.set:   mov     [vtrow], al
        jmp     short vtnowrap

vtdown: mov     al, [vtrow]
        mov     ah, [vtrows]
        dec     ah
        cmp     al, [vtbot]
        ja      .bot
        mov     ah, [vtbot]
.bot:   add     al, cl
        jc      .max
        cmp     al, ah
        jbe     .set
.max:   mov     al, ah
.set:   mov     [vtrow], al
        ; fall through
vtnowrap:
        mov     byte [vtnext], 0
        ret

vtright:
        mov     al, [vtcol]
        add     al, cl
        jc      .max
        cmp     al, [vtcols]
        jb      .set
.max:   mov     al, [vtcols]
        dec     ax
.set:   mov     [vtcol], al
        jmp     vtnowrap

vtleft: mov     al, [vtcol]
        sub     al, cl
        jnc     .set
        mov     al, 0
.set:   mov     [vtcol], al
        jmp     vtnowrap

vtnextl:
        mov     byte [vtcol], 0
        jmp     vtdown

vtprevl:
        mov     byte [vtcol], 0
        jmp     vtup

vtcolumn:
        mov     ah, [vtrow]
        jmp     short vtto

vtline: mov     ah, cl                  ; the row, as given
        dec     ah
        mov     cl, [vtcol]
        inc     cl
        jmp     short vtto

vtgoto: mov     ax, [vtpar + 2]         ; row CX, column
        or      ax, ax
        jnz     .col
        inc     ax
.col:   mov     ah, cl
        dec     ah                      ; AH = row, AL = column (from 1)
        mov     cl, al
; Row AH (from 0), column CL (from 1), within the screen
vtto:   dec     cx
        cmp     ah, [vtrows]
        jb      .row
        mov     ah, [vtrows]
        dec     ah
.row:   cmp     cl, [vtcols]
        jb      .set
        mov     cl, [vtcols]
        dec     cx
.set:   mov     [vtrow], ah
        mov     [vtcol], cl
        jmp     vtnowrap

; J: 0 from the cursor on, 1 up to it, 2 all
vterase:
        cmp     dl, 1
        je      .before
        ja      .all
        call    vteline0
        mov     ch, [vtrow]
        inc     ch
        cmp     ch, [vtrows]
        jae     vtret
        mov     ax, 0x0600
        mov     dh, [vtrows]
        dec     dh
        jmp     vtlines
.before:
        call    vteline1
        mov     dh, [vtrow]
        or      dh, dh
        jz      vtret
        dec     dh
        mov     ch, 0
        mov     ax, 0x0600
        jmp     vtlines
.all:   mov     ax, 0x0600
        mov     ch, 0
vtlinesall:
        mov     dh, [vtrows]
        dec     dh
        jmp     vtlines
vtret:  ret

; K: 0 from the cursor on, 1 up to it, 2 the line
vteline:
        cmp     dl, 1
        je      vteline1
        jb      vteline0
        mov     ax, 0x0600
        mov     ch, [vtrow]
        mov     dh, ch
        jmp     vtlines
vteline0:
        mov     ch, [vtrow]
        mov     cl, [vtcol]
        mov     dh, ch
        mov     dl, [vtcols]
        dec     dx
        mov     ax, 0x0600
        jmp     vtrect
vteline1:
        mov     ch, [vtrow]
        mov     dh, ch
        mov     dl, [vtcol]
        mov     cl, 0
        mov     ax, 0x0600
        jmp     vtrect

; X: CX characters, from the cursor
vtechars:
        mov     al, [vtcol]
        mov     ah, 0
        add     ax, cx
        dec     ax
        mov     dl, [vtcols]
        mov     dh, 0
        dec     dx
        cmp     ax, dx
        ja      .rect
        mov     dl, al
.rect:  mov     ch, [vtrow]
        mov     cl, [vtcol]
        mov     dh, ch
        mov     ax, 0x0600
        jmp     vtrect

; L and M: CX lines at the cursor, within the region
vtinsl: mov     ah, 7
        jmp     short vtlinesat
vtdell: mov     ah, 6
vtlinesat:
        mov     al, cl
        mov     ch, [vtrow]
        cmp     ch, [vttop]
        jb      .ret
        cmp     ch, [vtbot]
        ja      .ret
        mov     byte [vtcol], 0
        jmp     vtfrom
.ret:   ret

; S and T: the region up or down
vtsup:  mov     ah, 6
        jmp     short vtsboth
vtsdown:
        mov     ah, 7
vtsboth:
        mov     al, cl
        jmp     vtregion

; P: CX characters away, the rest of the line comes left
vtdelc: mov     dl, [vtcol]
.next:  mov     al, dl
        add     al, cl
        jc      .blank
        cmp     al, [vtcols]
        jae     .blank
        call    vtread                  ; the one CL to the right
        jmp     short .put
.blank: mov     ax, [vtblank - 1]       ; (AH = the blank's colours)
        mov     al, ' '
.put:   push    cx
        call    vtwrite
        pop     cx
        inc     dx
        cmp     dl, [vtcols]
        jb      .next
        ret

; @: CX blanks at the cursor, the rest of the line goes right
vtinsc: mov     dl, [vtcols]
.next:  dec     dx
        mov     al, dl
        sub     al, cl
        jc      .blank
        cmp     al, [vtcol]
        jb      .blank
        call    vtread
        jmp     short .put
.blank: mov     ax, [vtblank - 1]
        mov     al, ' '
.put:   push    cx
        call    vtwrite
        pop     cx
        cmp     dl, [vtcol]
        ja      .next
        ret

; The character at column AL of the cursor's row: AX (AH = colours)
vtread: push    dx
        mov     dl, al
        mov     dh, [vtrow]
        mov     bh, [vtpage]
        mov     ah, 2
        int     0x10
        mov     ah, 8
        int     0x10
        pop     dx
        ret

; AX (AH = colours) to column DL of the cursor's row; keeps DX
vtwrite:
        push    dx
        push    ax
        mov     dh, [vtrow]
        mov     bh, [vtpage]
        mov     ah, 2
        int     0x10
        pop     ax
        mov     bl, ah
        mov     cx, 1
        mov     ah, 9
        int     0x10
        pop     dx
        ret

; r: the scroll region, rows CX to the second (from 1); and the cursor home
vtscroll:
        mov     ax, [vtpar + 2]
        mov     ah, [vtrows]
        or      al, al
        jz      .bot
        cmp     al, ah
        jbe     .set
.bot:   mov     al, ah
.set:   dec     ax
        dec     cx
        cmp     cl, al
        jae     .ret                    ; (at least two lines)
        mov     [vttop], cl
        mov     [vtbot], al
        mov     word [vtrow], 0
        mov     byte [vtnext], 0
.ret:   ret

; h and l: modes on and off
vtset:  mov     al, 1
        jmp     short vtmode
vtclear:
        mov     al, 0
vtmode: cmp     byte [vtpriv], '?'
        jne     .ret
        cmp     dx, 1
        jne     .wrap
        mov     [vtapp], al
.ret:   ret
.wrap:  cmp     dx, 7
        jne     .cursor
        mov     [vtwrap], al
        ret
.cursor:
        cmp     dx, 25
        jne     .ret
        mov     cx, [vtshape]
        or      al, al
        jnz     .shape
        mov     cx, 0x2000              ; none
.shape: mov     ah, 1
        int     0x10
        ret

; n: 6, where the cursor is; 5, all is well
vtstatus:
        cmp     dx, 5
        je      .ok
        cmp     dx, 6
        jne     .ret
        mov     di, vtbuf
        mov     ax, 0x5B1B              ; ESC [
        stosw
        mov     al, [vtrow]
        call    .num
        mov     al, ';'
        stosb
        mov     al, [vtcol]
        call    .num
        mov     al, 'R'
        stosb
        mov     si, vtbuf
        mov     cx, di
        sub     cx, si
        jmp     vtreply
.ok:    mov     si, vt_ok
        mov     cx, 4
        jmp     vtreply
.ret:   ret
.num:   inc     ax                      ; AL + 1, in digits
        mov     ah, 0
        mov     bl, 10
        div     bl
        or      al, al
        jz      .one
        push    ax
        mov     ah, 0
        div     bl
        or      al, al
        jz      .two
        add     al, '0'
        stosb
.two:   mov     al, ah
        add     al, '0'
        stosb
        pop     ax
.one:   mov     al, ah
        add     al, '0'
        stosb
        ret

; c: what we are, a VT100 with more attributes
vtwhat: cmp     byte [vtpriv], 0
        jne     .ret
        mov     si, vt_da
        mov     cx, 7
        jmp     vtreply
.ret:   ret

; m: the colours, each number in turn
vtsgr_: mov     si, vtpar
        mov     cx, [vtn]
.next:  lodsw
        cmp     ax, 38                  ; 38;5;n and 48: colours we have
        je      .done                   ; not: the rest as it was
        cmp     ax, 48
        je      .done
        call    .one
        loop    .next
.done:  jmp     vtattr
.one:   or      ax, ax
        jz      .reset
        cmp     al, 1
        je      .bold
        cmp     al, 22
        je      .normal
        cmp     al, 5
        je      .blink
        cmp     al, 25
        je      .steady
        cmp     al, 7
        je      .rev
        cmp     al, 27
        je      .unrev
        cmp     al, 39
        je      .deffg
        cmp     al, 49
        je      .defbg
        cmp     al, 11
        je      .acs
        cmp     al, 10
        je      .noacs
        mov     bx, vtfg
        sub     al, 30
        jb      .ret
        cmp     al, 8
        jb      .colour
        mov     bx, vtbg
        sub     al, 10
        jb      .ret
        cmp     al, 8
        jb      .colour
        mov     bx, vtfg                ; 90 to 97: bright
        sub     al, 50
        jb      .ret
        cmp     al, 8
        jb      .bright
        mov     bx, vtbg                ; 100 to 107
        sub     al, 10
        jb      .ret
        cmp     al, 8
        jae     .ret
.bright:
        or      al, 8
.colour:
        mov     [bx], al
.ret:   ret
.reset: jmp     vtsgr0
.bold:  or      byte [vtsgr], 8
        ret
.normal:
        and     byte [vtsgr], ~8
        ret
.blink: or      byte [vtsgr], 0x80
        ret
.steady:
        and     byte [vtsgr], 0x7F
        ret
.rev:   or      byte [vtsgr], 1
        ret
.unrev: and     byte [vtsgr], ~1
        ret
.deffg: mov     byte [vtfg], 9
        ret
.defbg: mov     byte [vtbg], 9
        ret
.acs:   or      byte [vtraw], 2
        ret
.noacs: and     byte [vtraw], ~2
        ret

; The colours as at the start
vtsgr0: mov     byte [vtfg], 9          ; (9: the default)
        mov     byte [vtbg], 9
        mov     byte [vtsgr], 0
        ret

; The colours of what comes, from vtfg, vtbg, vtsgr: [vtcur], [vtblank]
vtattr: push    bx
        mov     bx, vtpc
        mov     al, [vtbg]              ; the background, as the PC has it
        cmp     al, 9
        jne     .bg
        mov     al, 0
.bg:    xlat
        mov     ah, al
        mov     al, [vtfg]
        cmp     al, 9
        jne     .fg
        mov     al, 7
.fg:    xlat
        mov     bl, ah                  ; BL = background, AL = foreground
        test    byte [vtsgr], 1
        jz      .order
        xchg    al, bl
.order: and     bl, 7                   ; (its bright bit: blinking)
        mov     cl, 4
        shl     bl, cl
        or      al, bl
        mov     bl, [vtsgr]
        and     bl, 0x88
        or      al, bl
        mov     [vtcur], al
        mov     al, ah
        and     al, 7
        shl     al, cl
        or      al, 7
        mov     [vtblank], al
        pop     bx
        ret

; ---- keys -------------------------------------------------------------------

; The key AX from INT 16h: DS:SI = what to send, CX bytes (0: none)
vtkey:  push    ds
        pop     es
        mov     si, vtbuf
        or      al, al
        jz      .special
        cmp     al, 0xE0
        je      .special
        mov     [si], al
        mov     cx, 1
        cmp     al, 8                   ; Backspace: DEL, as on Unix
        jne     .ret
        cmp     ah, 0x0E
        jne     .ret
        mov     byte [si], 0x7F
.ret:   ret
.special:
        mov     bx, vtkeys
.find:  mov     al, [bx]
        or      al, al
        jz      .none
        cmp     al, ah
        je      .found
        add     bx, 2
        jmp     .find
.none:  xor     cx, cx
        ret
.found: mov     al, [bx + 1]            ; the end of ESC [ x or ESC O x
        mov     word [si], 0x5B1B       ; ESC [
        cmp     al, 'A'
        jb      .tilde
        cmp     al, 'D'
        jbe     .cursor
        cmp     al, 'P'
        jb      .three
        mov     byte [si + 1], 'O'      ; F1 to F4: ESC O P to S
        jmp     short .three
.cursor:
        cmp     byte [vtapp], 0
        je      .three
        mov     byte [si + 1], 'O'
.three: mov     [si + 2], al
        mov     cx, 3
        ret
.tilde: mov     ah, 0                   ; ESC [ n ~
        mov     cl, 10
        div     cl
        mov     di, si
        inc     di
        inc     di
        or      al, al
        jz      .units
        add     al, '0'
        stosb
.units: mov     al, ah
        add     al, '0'
        mov     ah, '~'
        stosw
        mov     cx, di
        sub     cx, si
        ret

; Scan code, the end: a letter, or the number before ~
vtkeys: db      0x48, 'A', 0x50, 'B', 0x4D, 'C', 0x4B, 'D'
        db      0x47, 1, 0x4F, 4, 0x52, 2, 0x53, 3, 0x49, 5, 0x51, 6
        db      0x3B, 'P', 0x3C, 'Q', 0x3D, 'R', 0x3E, 'S'
        db      0x3F, 15, 0x40, 17, 0x41, 18, 0x42, 19, 0x43, 20, 0x44, 21
        db      0x85, 23, 0x86, 24, 0
vt_ok:  db      27, '[0n'
vt_da:  db      27, '[?1;2c'
; ANSI's colours as the PC numbers them
vtpc:   db      0, 4, 2, 6, 1, 5, 3, 7, 8, 12, 10, 14, 9, 13, 11, 15
; The DEC line drawing set, 5Fh to 7Eh
vtdec:  db      ' ', 0x04, 0xB1, '>', '>', '<', '<', 0xF8, 0xF1, '%', 'v', 0xD9
        db      0xBF, 0xDA, 0xC0, 0xC5, 0xC4, 0xC4, 0xC4, 0xC4, 0xC4, 0xC3, 0xB4
        db      0xC1, 0xC2, 0xB3, 0xF3, 0xF2, 0xE3, 0xD8, 0x9C, 0xFA
        %include "cp437.inc"

vtraw:  db      0                       ; bytes as they are, no UTF-8: 1 (the
                                        ; caller's), 2 (ESC [ 11 m)
vtstate:
        db      0
vtpage: db      0
vtrows: db      25
vtcols: db      80
vtrow:  db      0                       ; (vtrow, then vtcol)
vtcol:  db      0
vttop:  db      0
vtbot:  db      24
vtnext: db      0                       ; at the last column: wrap first
vtwrap: db      1
vtapp:  db      0                       ; cursor keys: ESC O x
vtfg:   db      7                       ; (vtfg, then vtsgr) 9: default
vtsgr:  db      0                       ; 1 reverse, 8 bold, 80h blinking
vtbg:   db      0                       ; (vtbg, then vtcur)
vtcur:  db      7
vtblank:
        db      7
vtg0:   db      'B'                     ; G0 and G1: B ASCII, 0 lines
vtg1:   db      'B'
vtg:    db      0
vtshift:
        db      0
vtshape:
        dw      0x0607
vtuni:  dw      0
vtmore: db      0
vtpar:  times 8 dw 0                    ; (vtpar, vtn, vtpriv: ESC [ clears)
vtn:    dw      0
vtpriv: db      0
vtsaved:
        times 6 db 0
vtbuf:  times 12 db 0
