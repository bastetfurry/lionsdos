; SPDX-License-Identifier: GPL-3.0-only
; FC: compare files, as text or binary.
;
;   FC [/A] [/C] [/L] [/LBn] [/N] [/T] [/W] [/nnnn] file1 file2
;   FC /B file1 file2
;
;   /A  abbreviate: of each side only its first and last line
;   /B  binary              /L  as text (the default but for .EXE .COM
;   /C  capitals and small      .SYS .OBJ .LIB .BIN)
;       letters alike       /LBn  at most n lines apart (100)
;   /N  line numbers        /T  tabs as they are
;   /W  blanks and tabs: any number of them alike, none at either end
;   /nnnn  lines that must match again after a difference (2)
;
; As MS-DOS 5's FC: file1 may have wildcards, file2 may be a pattern like
; *.BAK; a difference is shown as the lines from the one before it up to
; the first line of what matches again.
        cpu     8086
        org     0x100

O_A     equ     1
O_B     equ     2
O_C     equ     4
O_L     equ     8
O_N     equ     16
O_T     equ     32
O_W     equ     64

MAXL    equ     127                     ; longer lines are cut in parts
SLOTP   equ     9                       ; a line: 144 bytes
S_LINE  equ     0                       ;   its number
S_HASH  equ     2                       ;   of its text as compared
S_LEN   equ     4
S_TEXT  equ     5
RDSIZE  equ     16384
OUTSIZE equ     512

; A file
F_H     equ     0                       ; handle
F_SEG   equ     2                       ; its lines: LB of them, a ring
F_START equ     4                       ; the first in the ring
F_CNT   equ     6                       ; how many are in it
F_LINE  equ     8                       ; the number of the next to read
F_LEFT  equ     10                      ; bytes read, not yet taken
F_PTR   equ     12
F_DROP  equ     14                      ; lines dropped while showing
F_NAME  equ     16
F_BUF   equ     18
F_EOF   equ     20
F_SIZE  equ     22

        %include "help.inc"
start:
        helpopt 'FC', ' [/A] [/B] [/C] [/L] [/LBn] [/N] [/T] [/W] [/nnnn] file1 file2'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     word [outp], outbuf
        mov     word [lb], 100
        mov     word [sync], 2
        mov     word [f1 + F_NAME], full1
        mov     word [f1 + F_BUF], rbuf1
        mov     word [f2 + F_NAME], full2
        mov     word [f2 + F_BUF], rbuf2
        mov     si, 0x81
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 13
        call    parse
        mov     al, [opts]
        and     al, O_B | O_L
        cmp     al, O_B | O_L
        mov     si, m_incompat
        je      fail
        cmp     byte [name2], 0
        mov     si, m_few
        je      fail
        cmp     word [lb], 2            ; (fewer: 2)
        jae     .lb
        mov     word [lb], 2
.lb:    mov     ax, [lb]                ; room for the lines of both
        mov     dx, SLOTP
        mul     dx
        or      dx, dx
        jnz     .nomem
        mov     bx, cs
        add     bx, 0x1000
        mov     [f1 + F_SEG], bx
        add     bx, ax
        jc      .nomem
        mov     [f2 + F_SEG], bx
        add     bx, ax
        jc      .nomem
        cmp     bx, [2]
        jbe     .files
.nomem: mov     si, m_memory
        jmp     fail
.files: mov     dx, dta1
        mov     ah, 0x1A
        int     0x21
        mov     dx, name1
        xor     cx, cx
        mov     ah, 0x4E
        int     0x21
        jnc     .each
        mov     si, m_notfound
        call    puts
        mov     si, name1
        call    puts
        call    nl
        jmp     short exit0
.each:  push    ds
        pop     es
        call    fullname
        call    fulltwo
        mov     si, m_comparing
        call    puts
        mov     si, full1
        call    puts
        mov     si, m_and
        call    puts
        mov     si, full2
        call    puts
        call    nl
        call    pair
        mov     ah, 0x4F
        int     0x21
        jnc     .each
exit0:  xor     al, al
exital: push    ax
        call    flush
        pop     ax
        mov     ah, 0x4C
        int     0x21

; "FC: " and the message SI, errorlevel 1
fail:   push    si
        mov     si, m_fc
        call    puts
        pop     si
        call    puts
        call    nl
        mov     al, 1
        jmp     exital

; ---- the command line ------------------------------------------------------

parse:  call    skip
        cmp     al, 13
        je      .ret
        mov     bx, si                  ; the item: up to a blank or "/"
.end:   inc     si
        mov     al, [si]
        cmp     al, ' '
        je      .item
        cmp     al, 9
        je      .item
        cmp     al, 13
        je      .item
        cmp     al, '/'
        jne     .end
.item:  cmp     byte [bx], '/'
        je      .switch
        mov     di, name1               ; a name: the first free place
        cmp     byte [di], 0
        je      .name
        mov     di, name2
        cmp     byte [di], 0
        je      .name
        mov     si, m_many
        jmp     fail
.name:  mov     al, [bx]
        call    upper
        stosb
        inc     bx
        cmp     bx, si
        jb      .name
        mov     byte [di], 0
        jmp     parse
.switch:
        inc     bx
        call    decimal                 ; /nnnn
        jc      .letter
        cmp     bx, si                  ; /2X: not that (MS-DOS's takes
        jne     .bad                    ; /LB2X, though)
        mov     [sync], ax
        jmp     parse
.letter:
        mov     al, [bx]
        call    upper
        mov     ah, O_L
        cmp     al, 'L'
        jne     .flags
        mov     al, [bx + 1]
        call    upper
        cmp     al, 'B'
        jne     .flag
        add     bx, 2                   ; /LBn
        call    decimal
        jc      parse
        mov     [lb], ax
        jmp     parse
.flags: mov     di, letters
        mov     cx, 6
        repne   scasb
        jne     .bad
        mov     ah, [di + 5]
.flag:  or      [opts], ah
        jmp     parse
.bad:   push    si
        mov     si, m_fc
        call    puts
        mov     si, m_switch
        call    puts
        call    nl
        call    nl
        pop     si
        jmp     parse
.ret:   ret

; The number at BX, before SI: AX, BX past it; CF if there is none
decimal:
        xor     ax, ax
        mov     cx, bx
.digit: cmp     bx, si
        je      .end
        mov     dl, [bx]
        sub     dl, '0'
        cmp     dl, 9
        ja      .end
        push    dx
        mov     dx, 10
        mul     dx
        pop     dx
        xor     dh, dh
        add     ax, dx
        inc     bx
        jmp     .digit
.end:   cmp     cx, bx                  ; CF if there are digits
        cmc
        ret

; ---- a pair of files -------------------------------------------------------

pair:   mov     dx, full1
        call    open
        jc      .cannot1
        mov     [f1 + F_H], ax
        mov     dx, full2
        call    open
        jc      .cannot2
        mov     [f2 + F_H], ax
        mov     bx, f1                  ; nothing read yet
        call    reset
        mov     bx, f2
        call    reset
        mov     [blocks], ax
        test    byte [opts], O_B
        jnz     .binary
        test    byte [opts], O_L
        jnz     .text
        mov     si, full1
        call    binext
        je      .binary
        mov     si, full2
        call    binext
        je      .binary
.text:  call    text
        jmp     short .close
.binary:
        call    binary
.close: mov     bx, [f2 + F_H]
        mov     ah, 0x3E
        int     0x21
.close1:
        mov     bx, [f1 + F_H]
        mov     ah, 0x3E
        int     0x21
        ret
.cannot2:
        push    ax
        call    .close1
        pop     ax
        mov     si, full2
        jmp     short .cannot
.cannot1:
        mov     si, full1
.cannot:
        mov     di, m_denied            ; FC: cannot open X - why
        cmp     ax, 5
        je      .why
        mov     di, m_nofile
.why:   push    si
        mov     si, m_fc
        call    puts
        mov     si, m_cannot
        call    puts
        pop     si
        call    puts
        mov     si, di
        call    puts
        call    nl
        jmp     nl

reset:  xor     ax, ax
        mov     [bx + F_START], ax
        mov     [bx + F_CNT], ax
        mov     [bx + F_LEFT], ax
        mov     [bx + F_EOF], al
        inc     ax
        mov     [bx + F_LINE], ax
        dec     ax
        ret

; ZF if the name at SI ends in one of the binary extensions
binext: push    ds
        pop     es
        call    filepart
.dot:   lodsb
        or      al, al
        jz      .no
        cmp     al, '.'
        jne     .dot
        mov     di, exts
.ext:   push    si
        mov     cx, 4                   ; three letters and the end
        repe    cmpsb
        pop     si
        je      .ret
        add     di, cx
        cmp     byte [di], 0
        jne     .ext
.no:    or      sp, sp
.ret:   ret

; ---- binary ----------------------------------------------------------------

binary: xor     ax, ax
        mov     [offset], ax
        mov     [offset + 2], ax
.loop:  mov     bx, f1
        call    getc
        jc      .end1
        mov     [byte1], al
        mov     bx, f2
        call    getc
        jc      .long1
        cmp     al, [byte1]
        je      .same
        mov     [byte2], al
        inc     word [blocks]
        mov     word [numpad], 0x3008   ; 00000003: 03 56
        mov     ax, [offset]
        mov     dx, [offset + 2]
        mov     bx, 16
        call    number
        mov     si, m_colon
        call    puts
        mov     byte [numpad], 2
        mov     al, [byte1]
        call    .byte
        mov     al, ' '
        call    putc
        mov     al, [byte2]
        call    .byte
        call    nl
.same:  add     word [offset], 1
        adc     word [offset + 2], 0
        jmp     .loop
.byte:  xor     ah, ah
        xor     dx, dx
        jmp     number
.end1:  mov     bx, f2
        call    getc
        jc      nodiff
        mov     si, full2               ; file2 is longer
        mov     di, full1
        jmp     short .longer
.long1: mov     si, full1
        mov     di, full2
.longer:
        push    si
        mov     si, m_fc
        call    puts
        pop     si
        call    puts
        mov     si, m_longer
        call    puts
        mov     si, di
        call    puts
        call    nl
        jmp     nl

; The end of a pair: when nothing differed, that it didn't
nodiff: cmp     word [blocks], 0
        jne     .nl
        mov     si, m_fc
        call    puts
        mov     si, m_nodiff
        call    puts
        call    nl
.nl:    jmp     nl

; ---- text ------------------------------------------------------------------

text:   mov     word [ctx], 0           ; no line before yet
.next:  mov     ax, [ctx]               ; the next line of each
        mov     bx, f1
        call    need
        sbb     cl, cl
        mov     bx, f2
        call    need
        sbb     ch, ch
        jcxz    .compare
        inc     cx
        jz      nodiff                  ; both have ended
        mov     ax, [ctx]               ; one has ended: the rest of the other
        mov     bx, f1
        call    drop
        mov     bx, f2
        call    drop
.rest:  mov     ax, -1
        mov     dx, ax
        call    block
        jmp     nodiff
.compare:
        mov     dx, ax
        call    same
        jne     .differ
        mov     bx, f1                  ; alike: it is the line before now
        call    drop
        mov     bx, f2
        call    drop
        mov     word [ctx], 1
        jmp     .next
.differ:
        mov     bx, f1                  ; as many lines as there is room for
        call    fill
        mov     bx, f2
        call    fill
        mov     ax, [f1 + F_CNT]        ; where do they match again? Each
        cmp     ax, [f2 + F_CNT]        ; time one line further in both:
        jae     .most                   ; that line against the other's
        mov     ax, [f2 + F_CNT]        ; from the first on
.most:  sub     ax, [ctx]
        mov     [most], ax
        xor     si, si
.level: cmp     si, [most]
        jae     .none
        xor     di, di
.pair:  mov     ax, si
        mov     dx, di
        call    try
        jnc     .found
        mov     ax, di
        mov     dx, si
        call    try
        jnc     .found
        inc     di
        cmp     di, si
        jbe     .pair
        inc     si
        jmp     .level
.found: mov     ax, [fi]                ; up to the first that matches
        add     ax, [ctx]
        mov     dx, [fj]
        add     dx, [ctx]
        push    dx
        push    ax
        inc     ax
        inc     dx
        call    block
        pop     ax
        mov     bx, f1
        call    drop
        pop     ax
        mov     bx, f2
        call    drop
        mov     word [ctx], 1
        jmp     .next
.none:  mov     ax, [lb]                ; no room to look further?
        cmp     [f1 + F_CNT], ax
        je      .failed
        cmp     [f2 + F_CNT], ax
        jne     .rest
.failed:
        mov     si, m_resync
        call    puts
        call    nl
        mov     ax, [f1 + F_CNT]
        mov     dx, [f2 + F_CNT]
        call    block
        jmp     nodiff

; Do lines fi of file1 and fj of file2, after ctx, and the sync - 1 after
; them match (or as many as there are before one file ends)? AX = fi,
; DX = fj; CF if not
try:    mov     [fi], ax
        mov     [fj], dx
        add     ax, [ctx]
        add     dx, [ctx]
        mov     cx, [sync]
.line:  jcxz    .yes
        cmp     ax, [f1 + F_CNT]
        jae     .end
        cmp     dx, [f2 + F_CNT]
        jae     .end
        call    same
        jne     .no
        inc     ax
        inc     dx
        dec     cx
        jmp     .line
.end:   cmp     cx, [sync]              ; after one that matches, the end of
        je      .no                     ; a file (not of the ring) will do
        cmp     ax, [f1 + F_CNT]
        jb      .end2
        cmp     byte [f1 + F_EOF], 0
        jne     .yes
.end2:  cmp     dx, [f2 + F_CNT]
        jb      .no
        cmp     byte [f2 + F_EOF], 0
        je      .no
.yes:   clc
        ret
.no:    stc
        ret

; ZF if line AX of file1 and line DX of file2 are alike
same:   push    bx
        push    cx
        push    si
        push    di
        push    es
        push    dx
        push    ax
        mov     bx, f1
        call    slot
        mov     cx, [es:S_HASH]
        mov     ax, dx
        mov     bx, f2
        call    slot
        cmp     cx, [es:S_HASH]
        jne     .ret
        test    byte [opts], O_C | O_W
        jnz     .norm
        mov     cl, [es:S_LEN]          ; as they are: straight from the ring
        mov     di, es
        pop     ax
        push    ax
        mov     bx, f1
        call    slot
        cmp     cl, [es:S_LEN]
        jne     .ret
        xor     ch, ch
        push    ds
        push    es
        pop     ds
        mov     es, di
        mov     si, S_TEXT
        mov     di, si
        repe    cmpsb
        pop     ds
        jmp     short .ret
.norm:  mov     di, cmp2
        call    norm
        mov     [cmplen], cx
        pop     ax
        push    ax
        mov     bx, f1
        call    slot
        mov     di, cmp1
        call    norm
        cmp     cx, [cmplen]
        jne     .ret
        push    ds
        pop     es
        mov     si, cmp1
        mov     di, cmp2
        repe    cmpsb
.ret:   pop     ax
        pop     dx
        pop     es
        pop     di
        pop     si
        pop     cx
        pop     bx
        ret

; The text of the line at ES:0 as compared (/C, /W) to DI: CX long
norm:   push    dx
        push    di
        mov     si, S_TEXT
        mov     cl, [es:S_LEN]
        xor     ch, ch
        xor     dx, dx                  ; DL 0: nothing yet, 1: a blank
        jcxz    .end                    ; to put, 2: text
.char:  mov     al, [es:si]
        inc     si
        test    byte [opts], O_W
        jz      .keep
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        je      .blank
        cmp     dl, 1
        jne     .keep
        mov     byte [di], ' '
        inc     di
.keep:  mov     dl, 2
        test    byte [opts], O_C
        jz      .put
        call    upper
.put:   mov     [di], al
        inc     di
        jmp     short .next
.blank: cmp     dl, 2
        jne     .next
        mov     dl, 1
.next:  loop    .char
.end:   mov     cx, di
        pop     di
        sub     cx, di
        pop     dx
        ret

; ES: line AX in the ring of file BX
slot:   push    ax
        push    dx
        add     ax, [bx + F_START]
        cmp     ax, [lb]
        jb      .in
        sub     ax, [lb]
.in:    mov     dx, SLOTP
        mul     dx
        add     ax, [bx + F_SEG]
        mov     es, ax
        pop     dx
        pop     ax
        ret

; The first AX lines of file BX are done with
drop:   push    ax
        add     ax, [bx + F_START]
        cmp     ax, [lb]
        jb      .in
        sub     ax, [lb]
.in:    mov     [bx + F_START], ax
        pop     ax
        sub     [bx + F_CNT], ax
        ret

; Line AX of file BX read; CF if the file ends before
need:   cmp     ax, [bx + F_CNT]
        jb      .yes
        push    ax
        call    readline
        pop     ax
        jnc     need
        ret
.yes:   clc
        ret

; As many lines of file BX as there is room for
fill:   mov     ax, [bx + F_CNT]
        cmp     ax, [lb]
        jae     .ret
        call    readline
        jnc     fill
.ret:   ret

; The next line of file BX, into the ring; CF at the end
readline:
        cmp     byte [bx + F_EOF], 0
        jne     .none
        push    cx
        push    dx
        push    si
        push    di
.again: mov     ax, [bx + F_CNT]
        call    slot
        mov     ax, [bx + F_LINE]
        mov     [es:S_LINE], ax
        mov     di, S_TEXT
        xor     dx, dx                  ; DL: something read
        mov     si, [bx + F_PTR]        ; what is read: SI, CX of it left
        mov     cx, [bx + F_LEFT]
.char:  jcxz    .read
        lodsb
        dec     cx
.got:   mov     dl, 1
        cmp     al, 10
        je      .done
        test    byte [opts], O_T
        jnz     .put
        cmp     al, 13
        je      .char
        cmp     al, 9
        jne     .put
.tab:   mov     byte [es:di], ' '       ; tabs: to the next eighth column
        inc     di
        cmp     di, S_TEXT + MAXL
        je      .done
        mov     ax, di
        sub     al, S_TEXT
        test    al, 7
        jnz     .tab
        jmp     .char
.put:   mov     [es:di], al
        inc     di
        cmp     di, S_TEXT + MAXL
        jne     .char
        jmp     short .done
.read:  mov     [bx + F_LEFT], cx
        call    getc
        mov     si, [bx + F_PTR]
        mov     cx, [bx + F_LEFT]
        jnc     .got
.eof:   mov     byte [bx + F_EOF], 1
        or      dl, dl
        jnz     .done
.nothing:
        pop     di
        pop     si
        pop     dx
        pop     cx
.none:  stc
        ret
.done:  mov     [bx + F_PTR], si
        mov     [bx + F_LEFT], cx
        mov     ax, di
        sub     al, S_TEXT
        mov     [es:S_LEN], al
        push    ds                      ; its hash, of the text as compared
        test    byte [opts], O_C | O_W
        jnz     .norm
        mov     cx, ax                  ; as it is
        mov     si, S_TEXT
        push    es
        pop     ds
        jmp     short .text
.norm:  mov     di, cmp1
        call    norm
        mov     si, di
        test    byte [opts], O_W        ; /W: blank lines left out
        jz      .text
        jcxz    .blank
.text:  mov     dx, cx
.hash:  jcxz    .hashed
        lodsb
        rol     dx, 1
        xor     dl, al
        dec     cx
        jmp     .hash
.hashed:
        pop     ds
        mov     [es:S_HASH], dx
        inc     word [bx + F_LINE]
        inc     word [bx + F_CNT]
        pop     di
        pop     si
        pop     dx
        pop     cx
        clc
        ret
.blank: pop     ds
        inc     word [bx + F_LINE]
        cmp     byte [bx + F_EOF], 0
        jne     .nothing
        jmp     .again

; The next byte of file BX: AL; CF at its end
getc:   cmp     word [bx + F_LEFT], 0
        jne     .have
        push    cx
        push    dx
        mov     dx, [bx + F_BUF]
        mov     [bx + F_PTR], dx
        mov     cx, RDSIZE
        push    bx
        mov     bx, [bx + F_H]
        mov     ah, 0x3F
        int     0x21
        pop     bx
        pop     dx
        pop     cx
        jc      .end
        mov     [bx + F_LEFT], ax
        or      ax, ax
        jz      .end
.have:  push    si
        mov     si, [bx + F_PTR]
        lodsb
        mov     [bx + F_PTR], si
        pop     si
        dec     word [bx + F_LEFT]
        clc
        ret
.end:   stc
        ret

; ---- showing differences ---------------------------------------------------

; The first AX lines of file1 and DX of file2 (-1: all, to the end)
block:  inc     word [blocks]
        push    dx
        mov     bx, f1
        call    .side
        pop     ax
        mov     bx, f2
        call    .side
        mov     si, m_stars
        call    puts
        call    nl
        jmp     nl
.side:  push    ax
        mov     si, m_stars
        call    puts
        mov     al, ' '
        call    putc
        mov     si, [bx + F_NAME]
        call    puts
        call    nl
        pop     word [limit]
        xor     ax, ax
        mov     [bx + F_DROP], ax
        mov     [pk], ax
.line:  mov     ax, [pk]
        call    exists
        jc      .ret
        test    byte [opts], O_A
        jz      .show
        mov     ax, [pk]                ; /A: the first, the last; between
        or      ax, ax                  ; them "...", unless only one
        jz      .show
        inc     ax
        call    exists
        jc      .last
        cmp     word [pk], 1
        jne     .skip
        mov     ax, 3
        call    exists
        jnc     .skip
        jmp     short .show
.last:  cmp     word [pk], 3
        jb      .show
        mov     si, m_dots
        call    puts
        call    nl
.show:  mov     ax, [pk]
        sub     ax, [bx + F_DROP]
        call    slot
        call    putline
.skip:  inc     word [pk]
        jmp     .line
.ret:   ret

; Is there a line AX of those shown of file BX? CF if not. Reads more as
; needed, leaving out of the ring those shown already
exists: cmp     ax, [limit]
        jae     .no
        sub     ax, [bx + F_DROP]
.load:  cmp     ax, [bx + F_CNT]
        jb      .yes
        mov     cx, [bx + F_CNT]
        cmp     cx, [lb]
        jb      .read
        mov     cx, [bx + F_DROP]
        cmp     cx, [pk]
        jae     .no
        push    ax
        mov     ax, 1
        call    drop
        pop     ax
        inc     word [bx + F_DROP]
        dec     ax
        jmp     .load
.read:  push    ax
        call    readline
        pop     ax
        jnc     .load
.no:    stc
        ret
.yes:   clc
        ret

; The line at ES:0
putline:
        test    byte [opts], O_N
        jz      .text
        push    bx
        mov     ax, [es:S_LINE]
        xor     dx, dx
        mov     bx, 10
        mov     word [numpad], 0x2005
        call    number
        pop     bx
        mov     si, m_colon
        call    puts
        mov     al, ' '
        call    putc
.text:  mov     cl, [es:S_LEN]
        xor     ch, ch
        mov     si, S_TEXT
        jcxz    .end
.char:  mov     al, [es:si]
        inc     si
        call    putc
        loop    .char
.end:   jmp     nl

%include "pairs.inc"

letters:    db 'ABCNTW'
            db O_A, O_B, O_C, O_N, O_T, O_W
exts:       db 'EXE', 0, 'COM', 0, 'SYS', 0, 'OBJ', 0, 'LIB', 0, 'BIN', 0, 0
m_fc:       db 'FC: ', 0
m_comparing: db 'Comparing files ', 0
m_and:      db ' and ', 0
m_notfound: db 'File(s) not found : ', 0
m_cannot:   db 'cannot open ', 0
m_nofile:   db ' - No such file or directory', 0
m_denied:   db ' - Permission denied', 0
m_nodiff:   db 'no differences encountered', 0
m_longer:   db ' longer than ', 0
m_resync:   db 'Resync failed.  Files are too different', 0
m_stars:    db '*****', 0
m_dots:     db '...', 0
m_colon:    db ': ', 0
m_switch:   db 'Invalid switch', 0
m_many:     db 'Too many filenames', 13, 10, 0
m_few:      db 'Insufficient number of filespecs', 0
m_incompat: db 'Incompatible switches', 0
m_memory:   db 'Insufficient memory', 0

        align   2
bss:
        absolute bss
opts:           resb 1
byte1:          resb 1
byte2:          resb 1
                resb 1
lb:             resw 1
sync:           resw 1
outp:           resw 1
numpad:         resw 1
blocks:         resw 1
ctx:            resw 1
fi:             resw 1
fj:             resw 1
pk:             resw 1
limit:          resw 1
cmplen:         resw 1
most:           resw 1
offset:         resw 2
f1:             resb F_SIZE
f2:             resb F_SIZE
name1:          resb 128
name2:          resb 128
bss_end:
full1:          resb 128 + 16          ; a directory and a name
full2:          resb 128 + 16
numbuf:         resb 11
numend:         resb 1
dta1:           resb 43
fcb1:           resb 37
fcb2:           resb 37
cmp1:           resb 132
cmp2:           resb 132
outbuf:         resb OUTSIZE
rbuf1:          resb RDSIZE
rbuf2:          resb RDSIZE
