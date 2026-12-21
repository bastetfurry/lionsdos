; SPDX-License-Identifier: GPL-3.0-only
; DOSKEY: editing of command lines, their history, and macros.
;
;   DOSKEY [/REINSTALL] [/BUFSIZE=size] [/MACROS] [/HISTORY]
;          [/INSERT | /OVERSTRIKE] [name=[text]]
;
; As MS-DOS 5's: COMMAND.COM reads its lines through INT 2Fh AX=4810h
; (AX=4800h: is it there?), other programs' lines are not touched. Keys:
; Left, Right, Ctrl+Left, Ctrl+Right, Home, End, Backspace, Del, Ins, Esc,
; Ctrl+Home and Ctrl+End (delete to the start, the end), Up, Down, PgUp,
; PgDn, F7 (the history), Alt+F7 (cleared), F8 (search), F9 (a line by
; number), Alt+F10 (the macros cleared), F1 and F3 (from the last line), F6
; (^Z). In macros: $1-$9, $*, $T (the next command), $G > $L < $B | $$ $.
; A line that starts with a blank is never a macro. Ours (an extension): Tab
; completes the file name before the cursor, Tab again gives the next one.
;
; In memory: the code, the line being edited, and the buffer (/BUFSIZE,
; 512 bytes if not given) for the history and the macros, ~3 KB in all.
; Installing, the program runs on from a copy 64 KB higher, so the part that
; stays is copied down to PSP:60h with the buffer right after it.
        cpu     8086
        org     0x100

MAXLINE equ     127

        section .text
start:  jmp     main

; ---- resident: copied down to PSP:60h -----------------------------------
        section res align=16 follows=.text vstart=0x60
IMAGE   equ     section.res.start

sig:    db      'LDK1'                  ; (what the transient looks for)
bufsize: dw     512
hlen:   dw      0                       ; history: BUF .. BUF + hlen
mlen:   dw      0                       ; macros: the last mlen bytes
insdef: db      0                       ; insert mode to start with
qpos:   dw      0                       ; the next command of a macro, 0: none
old2f:  dd      0

new2f:  cmp     ah, 0x48
        jne     .on
        or      al, al
        jz      .check
        cmp     al, 0x10
        jne     .on
        push    bx                      ; no room at all: not ours (AX
        mov     bx, dx                  ; as it came, as MS-DOS's)
        cmp     byte [bx], 0
        pop     bx
        jne     readline
        iret
.on:    jmp     far [cs:old2f]
.check: mov     ax, 0xAA02              ; here (as MS-DOS's), ES = us
        push    cs
        pop     es
        iret

; ---- 4810h: a line to DS:DX (as for INT 21h AH=0Ah) -------------------------
readline:
        sti
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        cld
        mov     [cs:ubuf], dx
        mov     [cs:ubuf + 2], ds
        mov     bx, dx
        mov     al, [bx]                ; the most it takes, with the CR
        dec     ax
        cmp     al, MAXLINE
        jbe     .max
        mov     al, MAXLINE
.max:   push    cs
        pop     ds
        push    cs
        pop     es
        mov     [max], al
        xor     ax, ax
        mov     [len], al
        mov     [cur], al
        mov     [col], al
        mov     [shown], al
        mov     si, [qpos]              ; a macro's next command?
        or      si, si
        jz      edit
        mov     di, ed
        xor     cx, cx
.queue: lodsb
        or      al, al
        jz      .qend
        cmp     cl, [max]
        jae     .queue
        stosb
        inc     cx
        jmp     .queue
.qend:  cmp     si, [qend]              ; the last one?
        jb      .more
        xor     si, si
.more:  mov     [qpos], si
        mov     [len], cl
        mov     bl, 0
        call    redraw
        jmp     finish

edit:   mov     al, [insdef]
        mov     [ins], al
        mov     ax, [hlen]
        add     ax, BUF
        mov     [hptr], ax
        call    capture
key:    mov     ah, 8
        int     0x21
        cmp     al, 9
        je      k_tab
        mov     byte [tabbing], 0
        or      al, al
        jz      .ext
        cmp     al, 13
        je      enter
        cmp     al, 8
        je      k_back
        cmp     al, 27
        je      k_esc
        jmp     k_char
.ext:   mov     ah, 8
        int     0x21
        mov     si, keys
.find:  cmp     byte [si], 0
        je      key
        cmp     al, [si]
        je      .found
        add     si, 3
        jmp     .find
.found: jmp     [si + 1]

keys:   db      0x4B
        dw      k_left
        db      0x4D
        dw      k_right
        db      0x47
        dw      k_home
        db      0x4F
        dw      k_end
        db      0x73
        dw      k_wleft
        db      0x74
        dw      k_wright
        db      0x53
        dw      k_del
        db      0x52
        dw      k_ins
        db      0x75
        dw      k_cend
        db      0x77
        dw      k_chome
        db      0x48
        dw      k_up
        db      0x50
        dw      k_down
        db      0x49
        dw      k_pgup
        db      0x51
        dw      k_pgdn
        db      0x41
        dw      k_f7
        db      0x6E
        dw      k_af7
        db      0x42
        dw      k_f8
        db      0x43
        dw      k_f9
        db      0x71
        dw      k_af10
        db      0x3B
        dw      k_f1
        db      0x3D
        dw      k_f3
        db      0x40
        dw      k_f6
        db      0

; A typed character AL: over the one at the cursor, or put in
k_char: call    putin
        jmp     key
putin:  mov     bl, [cur]
        mov     bh, 0
        cmp     byte [ins], 0
        jne     .insert
        cmp     bl, [len]
        jb      .set
.insert:
        mov     cl, [len]
        cmp     cl, [max]
        jae     .ret
        mov     ch, 0
        sub     cl, bl                  ; the rest one to the right
        lea     si, [ed + bx]
        add     si, cx
        lea     di, [si + 1]
        dec     si
        dec     di
        std
        rep     movsb
        cld
        inc     byte [len]
.set:   mov     [ed + bx], al
        inc     byte [cur]
        jmp     redraw
.ret:   ret

k_back: cmp     byte [cur], 0
        je      key
        dec     byte [cur]
k_del:  mov     bl, [cur]
        cmp     bl, [len]
        jae     key
        mov     bh, 0
        lea     di, [ed + bx]
        lea     si, [di + 1]
        mov     cl, [len]
        sub     cl, bl
        mov     ch, 0
        rep     movsb
        dec     byte [len]
        jmp     redrawkey

k_esc:  xor     ax, ax
        mov     [len], al
        mov     [cur], al
        mov     bl, al
        jmp     redrawkey

k_cend: mov     bl, [cur]
        mov     [len], bl
        jmp     redrawkey

k_chome:
        mov     bl, [cur]               ; the part before the cursor goes
        mov     bh, 0
        lea     si, [ed + bx]
        mov     di, ed
        mov     cl, [len]
        sub     cl, bl
        mov     ch, 0
        mov     [len], cl
        rep     movsb
        mov     byte [cur], 0
        mov     bl, 0
        jmp     redrawkey

k_left: cmp     byte [cur], 0
        je      key
        dec     byte [cur]
        jmp     movekey
k_right:
        mov     al, [cur]
        cmp     al, [len]
        jae     k_f1                    ; at the end: from the last line
        inc     byte [cur]
        jmp     movekey
k_home: mov     byte [cur], 0
        jmp     movekey
k_end:  mov     al, [len]
        mov     [cur], al
        jmp     movekey

k_wleft:                                ; to the start of this or the last word
        mov     bl, [cur]
        mov     bh, 0
.blank: or      bl, bl
        jz      .set
        cmp     byte [ed + bx - 1], ' '
        jne     .word
        dec     bx
        jmp     .blank
.word:  or      bl, bl
        jz      .set
        cmp     byte [ed + bx - 1], ' '
        je      .set
        dec     bx
        jmp     .word
.set:   mov     [cur], bl
        jmp     movekey

k_wright:                               ; to the start of the next word
        mov     bl, [cur]
        mov     bh, 0
.word:  cmp     bl, [len]
        jae     .set
        cmp     byte [ed + bx], ' '
        je      .blank
        inc     bx
        jmp     .word
.blank: cmp     bl, [len]
        jae     .set
        cmp     byte [ed + bx], ' '
        jne     .set
        inc     bx
        jmp     .blank
.set:   mov     [cur], bl
        jmp     movekey

k_ins:  xor     byte [ins], 1
        jmp     key

; Tab (ours): the word before the cursor completed from the directory; again:
; the next file that fits. The search uses the queue's room (idle now).
PATTERN equ     queue
DTA     equ     queue + 132
k_tab:  xor     bp, bp                  ; (from the first once at most)
        mov     ah, 0x2F                ; the caller's DTA, ours instead
        int     0x21
        push    es
        push    bx
        push    cs
        pop     es
        mov     dx, DTA
        mov     ah, 0x1A
        int     0x21
        cmp     byte [tabbing], 0
        jne     .next
        mov     bl, [cur]               ; where the word starts
        mov     bh, 0
.start: or      bl, bl
        jz      .word
        mov     al, [ed + bx - 1]
        cmp     al, ' '
        je      .word
        cmp     al, '<'
        je      .word
        cmp     al, '>'
        je      .word
        cmp     al, '|'
        je      .word
        dec     bx
        jmp     .start
.word:  mov     di, PATTERN
        mov     [namepos], bl
        mov     ah, 0                   ; a '.' in the name?
.copy:  cmp     bl, [cur]
        jae     .copied
        mov     al, [ed + bx]
        stosb
        inc     bx
        cmp     al, '.'
        jne     .notdot
        mov     ah, al
.notdot:
        cmp     al, '\'
        je      .path
        cmp     al, ':'
        jne     .copy
.path:  mov     [namepos], bl
        mov     ah, 0
        jmp     .copy
.copied:
        mov     al, '*'
        stosb
        or      ah, ah
        jnz     .ended
        mov     ax, '.*'
        stosw
.ended: mov     byte [di], 0
        mov     bl, [namepos]           ; typed in small letters?
        mov     al, [ed + bx]
        mov     [small], al
.first: inc     bp
        cmp     bp, 1
        ja      .done
        mov     ah, 0x4E
        mov     cx, 0x10
        mov     dx, PATTERN
        int     0x21
        jc      .done
        jmp     short .found
.next:  mov     ah, 0x4F
        int     0x21
        jc      .first                  ; all of them: from the first again
.found: cmp     byte [DTA + 0x1E], '.'
        je      .next
        mov     byte [tabbing], 1
        mov     bl, [namepos]           ; what was there goes
        mov     bh, 0
        lea     di, [ed + bx]
        mov     al, [cur]
        mov     ah, 0
        mov     si, ax
        add     si, ed
        mov     cl, [len]
        sub     cl, al
        mov     ch, 0
        rep     movsb
        sub     al, bl
        sub     [len], al
        mov     [cur], bl
        mov     al, [ins]
        push    ax
        mov     byte [ins], 1
        mov     si, DTA + 0x1E
.put:   lodsb
        or      al, al
        jz      .dir
        cmp     byte [small], 'a'
        jb      .case
        call    lower
.case:  push    si
        call    putin
        pop     si
        jmp     .put
.dir:   pop     ax
        mov     [ins], al
        mov     bl, [cur]               ; (if nothing was put in)
        call    redraw
.done:  pop     dx
        pop     ds
        mov     ah, 0x1A
        int     0x21
        push    cs
        pop     ds
        jmp     key

lower:  cmp     al, 'A'
        jb      .ret
        cmp     al, 'Z'
        ja      .ret
        add     al, 'a' - 'A'
.ret:   ret

k_f6:   mov     al, 0x1A
        jmp     k_char

; F1: the character of the last line at the cursor; F3: all the rest of it
k_f1:   call    template
        jmp     key
k_f3:   call    template
        jnc     k_f3
        jmp     key
template:
        mov     si, [hlen]              ; the newest line
        add     si, BUF
        call    prev
        jc      .none
        mov     cl, [cur]
.char:  lodsb
        or      al, al
        jz      .none
        dec     cl
        jns     .char
        jmp     short .typed
.none:  stc
        ret
.typed: mov     cl, [cur]               ; typed over, not in
        mov     ch, [ins]
        mov     byte [ins], 0
        push    cx
        call    putin
        pop     cx
        mov     [ins], ch
        cmp     cl, [cur]               ; carry if it did not fit
        je      .none
        clc
        ret

; ---- the history ------------------------------------------------------------

; SI = the start of a line (or BUF + hlen): SI = the one before; carry if
; there is none
prev:   cmp     si, BUF
        je      .none
        dec     si                      ; its 0
.back:  cmp     si, BUF
        je      .ret
        cmp     byte [si - 1], 0
        je      .ret
        dec     si
        jmp     .back
.none:  stc
.ret:   ret

; SI = the start of a line: SI = the next one (or BUF + hlen)
next:   lodsb
        or      al, al
        jnz     next
        ret

k_up:   mov     si, [hptr]
        call    prev
        jc      key
        jmp     recall
k_down: mov     si, [hptr]
        mov     dx, [hlen]
        add     dx, BUF
        cmp     si, dx
        je      .empty
        call    next
        cmp     si, dx
        jne     recall
.empty: mov     [hptr], si
        jmp     k_esc
k_pgup: mov     si, BUF
        cmp     word [hlen], 0
        je      key
        jmp     recall
k_pgdn: mov     si, [hlen]
        add     si, BUF
        call    prev
        jc      key
recall: mov     [hptr], si
        call    setline
        jmp     key

; The line at SI is the one edited now, the cursor at its end
setline:
        mov     di, ed
        xor     cx, cx
.copy:  lodsb
        or      al, al
        jz      .end
        cmp     cl, [max]
        jae     .copy
        stosb
        inc     cx
        jmp     .copy
.end:   mov     [len], cl
        mov     [cur], cl
        mov     bl, 0
        jmp     redraw

k_af7:  mov     word [hlen], 0
        mov     word [hptr], BUF
        jmp     key

k_af10: mov     word [mlen], 0
        jmp     key

; F7: all of them, numbered; then the prompt and the line again
k_f7:   call    crlf
        mov     si, BUF
        mov     dx, 1
.line:  mov     ax, [hlen]
        add     ax, BUF
        cmp     si, ax
        jae     .again
        mov     ax, dx
        call    putdec
        mov     al, ':'
        call    putc
        mov     al, ' '
        call    putc
        call    puts
        call    crlf
        inc     dx
        jmp     .line
.again: mov     si, prompt              ; what stood before the line
        mov     cl, [plen]
        mov     ch, 0
        jcxz    .shown
.p:     lodsb
        call    putc
        loop    .p
.shown: xor     ax, ax
        mov     [col], al
        mov     [shown], al
        mov     bl, al
        jmp     redrawkey

; F8: the last line before this one that starts as the text before the cursor
k_f8:   mov     si, [hptr]
.older: call    prev
        jc      key
        push    si
        mov     di, ed
        mov     cl, [cur]
        mov     ch, 0
        jcxz    .found
.cmp:   lodsb
        call    upper
        mov     ah, al
        mov     al, [di]
        inc     di
        call    upper
        cmp     al, ah
        jne     .not
        loop    .cmp
.found: pop     si
        mov     [hptr], si
        mov     al, [cur]
        push    ax
        call    setline
        pop     ax
        mov     [cur], al
        mov     bl, al
        call    goto
        jmp     key
.not:   pop     si
        jmp     .older

; F9: "Line number: ", then that line
k_f9:   mov     byte [len], 0           ; the line off the screen
        mov     byte [cur], 0
        mov     bl, 0
        call    redraw
        mov     si, m_lineno
        call    puts
        xor     dx, dx                  ; the number
        xor     cx, cx                  ; its digits
.digit: mov     ah, 8
        int     0x21
        cmp     al, 13
        je      .got
        cmp     al, 27
        je      .got
        cmp     al, 8
        je      .back
        cmp     al, '0'
        jb      .digit
        cmp     al, '9'
        ja      .digit
        cmp     cl, 4
        jae     .digit
        call    putc
        inc     cx
        push    ax
        mov     ax, 10
        mul     dx
        mov     dx, ax
        pop     ax
        sub     al, '0'
        add     dl, al
        adc     dh, 0
        jmp     .digit
.back:  jcxz    .digit
        dec     cx
        call    rubout
        mov     ax, dx
        mov     bx, 10
        xor     dx, dx
        div     bx
        mov     dx, ax
        jmp     .digit
.got:   add     cx, m_lineno_len        ; that off the screen too
.erase: call    rubout
        loop    .erase
        mov     si, BUF                 ; line DX, from 1
        mov     bx, [hlen]
        add     bx, BUF
.find:  cmp     si, bx
        jae     .none
        dec     dx
        jz      .this
        call    next
        jmp     .find
.this:  jmp     recall
.none:  jmp     key

rubout: mov     al, 8
        call    putc
        mov     al, ' '
        call    putc
        mov     al, 8
        jmp     putc

; The line ends: into the history, a macro started, to the caller
enter:  mov     al, 13
        call    putc
        mov     cl, [len]
        mov     ch, 0
        jcxz    finish
        call    addline
        call    macro
finish: les     di, [ubuf]              ; length, text, CR
        inc     di
        mov     al, [len]
        stosb
        mov     cl, al
        mov     ch, 0
        mov     si, ed
        rep     movsb
        mov     al, 13
        stosb
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        xor     ax, ax
        iret

; The line [ed], CX long, to the history; the oldest go if need be
addline:
        inc     cx                      ; with its 0
        mov     ax, [bufsize]
        sub     ax, [mlen]
        cmp     cx, ax
        ja      .ret                    ; never fits
.room:  mov     ax, [hlen]
        add     ax, cx
        mov     dx, [bufsize]
        sub     dx, [mlen]
        cmp     ax, dx
        jbe     .put
        call    dropline
        jmp     .room
.put:   mov     di, [hlen]
        add     di, BUF
        add     [hlen], cx
        dec     cx
        mov     si, ed
        rep     movsb
        mov     al, 0
        stosb
.ret:   ret

; The oldest line of the history goes. Keeps CX.
dropline:
        push    cx
        mov     si, BUF
        call    next
        mov     cx, si
        sub     cx, BUF
        sub     [hlen], cx
        mov     di, BUF
        mov     cx, [hlen]
        rep     movsb
        pop     cx
        ret

; Is the line a macro? Then its commands go to the queue, and the line is
; given back empty.
macro:  mov     bx, BUF                 ; the macros
        add     bx, [bufsize]
        mov     dx, bx
        sub     bx, [mlen]
.each:  cmp     bx, dx
        jae     .ret
        mov     si, bx
        mov     di, ed
        xor     cx, cx                  ; where its name ends in the line
.name:  lodsb
        cmp     al, '='
        je      .end
        mov     ah, al
        cmp     cl, [len]
        jae     .not
        mov     al, [di]
        inc     di
        inc     cx
        call    upper
        cmp     al, ah
        je      .name
.not:   mov     si, bx
        call    next
        mov     bx, si
        jmp     .each
.end:   cmp     cl, [len]               ; the name, and then a blank or the end
        je      .found
        cmp     byte [di], ' '
        jne     .not
.found: mov     [argpos], cl
        mov     di, queue
        mov     [qpos], di
.text:  lodsb
        or      al, al
        jz      .done
        cmp     al, '$'
        jne     .put
        lodsb
        or      al, al
        jz      .done
        call    upper
        cmp     al, 'T'
        mov     ah, 0
        je      .code
        cmp     al, 'G'
        mov     ah, '>'
        je      .code
        cmp     al, 'L'
        mov     ah, '<'
        je      .code
        cmp     al, 'B'
        mov     ah, '|'
        je      .code
        cmp     al, '$'
        mov     ah, al
        je      .code
        cmp     al, '*'
        je      .all
        sub     al, '1'
        cmp     al, 8
        ja      .other
        call    arg
        jmp     .text
.all:   mov     al, 0xFF
        call    arg
        jmp     .text
.other: jmp     .text                   ; not a code: dropped (as MS-DOS)
.put:   call    qput
        jmp     .text
.code:  mov     al, ah
        jmp     .put
.done:  mov     al, 0
        stosb
        mov     [qend], di
        mov     byte [len], 0
.ret:   ret

; AL to the queue, if there is room (the 0 at its end always fits)
qput:   cmp     di, queue + QSIZE - 1
        jae     .ret
        stosb
.ret:   ret

; Word AL (0-8) of the line after the macro's name to the queue; 0FFh: all
arg:    push    si
        mov     bl, [argpos]
        mov     bh, 0
        mov     ah, al
.word:  call    .blanks
        cmp     ah, 0xFF
        je      .copy
        or      ah, ah
        jz      .copy
        dec     ah
.skip:  cmp     bl, [len]
        jae     .out
        cmp     byte [ed + bx], ' '
        je      .word
        inc     bx
        jmp     .skip
.copy:  cmp     bl, [len]
        jae     .out
        mov     al, [ed + bx]
        cmp     ah, 0xFF
        je      .any
        cmp     al, ' '
        je      .out
.any:   call    qput
        inc     bx
        jmp     .copy
.out:   pop     si
        ret
.blanks:
        cmp     bl, [len]
        jae     .ret
        cmp     byte [ed + bx], ' '
        jne     .ret
        inc     bx
        jmp     .blanks
.ret:   ret

; ---- the screen -------------------------------------------------------------

; ed[BL..len) has changed: shown, the rest of what was there blanked, the
; cursor to [cur]
redrawkey:
        call    redraw
        jmp     key
movekey:
        mov     bl, [cur]
        call    goto
        jmp     key
redraw: call    goto
.out:   mov     bl, [col]
        mov     bh, 0
        cmp     bl, [len]
        jae     .pad
        mov     al, [ed + bx]
        call    putc
        inc     byte [col]
        jmp     .out
.pad:   mov     al, [col]
        cmp     al, [shown]
        jae     .back
        mov     al, ' '
        call    putc
        inc     byte [col]
        jmp     .pad
.back:  mov     al, [len]
        mov     [shown], al
        mov     bl, [cur]
; The cursor from [col] to BL (back, or over the text)
goto:   mov     bh, 0
.left:  cmp     [col], bl
        jbe     .right
        mov     al, 8
        call    putc
        dec     byte [col]
        jmp     .left
.right: mov     al, [col]
        cmp     al, bl
        jae     .ret
        push    bx
        mov     bl, al
        mov     al, [ed + bx]
        call    putc
        pop     bx
        inc     byte [col]
        jmp     .right
.ret:   ret

; What stands left of the cursor on its row, for F7 to show again
capture:
        mov     ah, 0x0F
        int     0x10                    ; BH = the page
        mov     ah, 3
        int     0x10
        mov     [plen], dl
        mov     cx, dx                  ; where it was
        mov     di, prompt
        xor     dl, dl
.char:  cmp     dl, cl
        jae     .back
        cmp     di, prompt + 80
        jae     .back
        mov     ah, 2
        int     0x10
        mov     ah, 8
        int     0x10
        stosb
        inc     dx
        jmp     .char
.back:  mov     dx, cx
        mov     ah, 2
        int     0x10
        ret

putc:   push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret

puts:   lodsb                           ; SI to 0; SI after it
        or      al, al
        jz      .ret
        call    putc
        jmp     puts
.ret:   ret

crlf:   mov     al, 13
        call    putc
        mov     al, 10
        jmp     putc

putdec: push    dx                      ; AX
        mov     bx, 10
        xor     dx, dx
        div     bx
        or      ax, ax
        jz      .digit
        call    putdec
.digit: mov     al, dl
        add     al, '0'
        call    putc
        pop     dx
        ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 'a' - 'A'
.ret:   ret

m_lineno:       db      'Line number: ', 0
m_lineno_len    equ     $ - m_lineno - 1

ubuf:   dd      0                       ; the caller's buffer
max:    db      0
len:    db      0
cur:    db      0
col:    db      0                       ; where the cursor is on the screen
shown:  db      0                       ; how much of the line is there
ins:    db      0
argpos: db      0
plen:   db      0
hptr:   dw      0                       ; the line Up and Down are at
qend:   dw      0                       ; after the queue's last command
tabbing: db     0                       ; the last key was Tab
namepos: db     0                       ; where Tab puts its names
small:  db      0
QSIZE   equ     256
queue:  times QSIZE db 0
prompt: times 80 db 0
ed:     times MAXLINE + 1 db 0
BUF:                                    ; the buffer: /BUFSIZE bytes

; ---- the rest goes away -------------------------------------------------
        section tool follows=res

main:   cld
        mov     di, bss_start
        mov     cx, bss_end - bss_start
        xor     al, al
        rep     stosb
        mov     word [newsize], 512
        call    parse
        mov     ax, 0x4800              ; ours already there?
        int     0x2F
        or      al, al
        jz      install
        cmp     word [es:sig], 'LD'
        jne     install
        cmp     word [es:sig + 2], 'K1'
        jne     install
        test    byte [flags], F_REINSTALL
        jnz     install
        mov     [rseg], es
        test    byte [flags], F_BUFSIZE
        jz      work
        mov     si, m_nobufsize
        call    t_puts
        jmp     work

; Run on from a copy 64 KB higher; ours from PSP:60h
install:
        mov     ax, cs
        mov     [rseg], ax
        add     ax, 0x1000
        mov     bx, bss_end + 15
        mov     cl, 4
        shr     bx, cl
        add     bx, ax
        cmp     bx, [2]                 ; the top of our memory
        jb      .room
        mov     si, m_nomem
        call    eputs
        mov     ax, 0x4C01
        int     0x21
.room:  mov     es, ax
        xor     si, si
        xor     di, di
        mov     cx, bss_end
        rep     movsb
        push    es
        mov     ax, .high
        push    ax
        retf
.high:  push    cs
        pop     ds
        mov     es, [rseg]
        mov     si, IMAGE
        mov     di, 0x60
        mov     cx, BUF - 0x60
        rep     movsb
        mov     ax, [newsize]
        mov     [es:bufsize], ax
        mov     byte [mine], 1
        mov     si, m_installed
        call    t_puts

work:   mov     es, [rseg]
        mov     al, [flags]
        test    al, F_INSERT
        jz      .over
        mov     byte [es:insdef], 1
.over:  test    al, F_OVERSTRIKE
        jz      .macro
        mov     byte [es:insdef], 0
.macro: cmp     word [define], 0
        je      .lists
        call    define_macro
.lists: test    byte [flags], F_HISTORY
        jz      .macros
        call    history
.macros:
        test    byte [flags], F_MACROS
        jz      .end
        call    macros
.end:   cmp     byte [mine], 1
        je      stay
        mov     ax, 0x4C00
        int     0x21

stay:   mov     es, [rseg]
        push    es
        mov     ax, 0x352F
        int     0x21
        mov     di, old2f
        pop     ds                      ; DS = the resident part
        mov     [di], bx
        mov     [di + 2], es
        mov     dx, new2f
        mov     ax, 0x252F
        int     0x21
        mov     es, [0x2C]
        mov     ah, 0x49
        int     0x21
        mov     dx, [bufsize]
        add     dx, BUF + 15
        mov     cl, 4
        shr     dx, cl
        mov     ax, 0x3100
        int     0x21

; ---- the command line ---------------------------------------------------------

F_REINSTALL     equ 1
F_BUFSIZE       equ 2
F_MACROS        equ 4
F_HISTORY       equ 8
F_INSERT        equ 16
F_OVERSTRIKE    equ 32

parse:  mov     si, 0x81
.next:  call    blanks
        cmp     al, 13
        je      .ret
        cmp     al, '/'
        je      .switch
        mov     [define], si            ; the rest of the line is a macro
.ret:   ret
.switch:
        inc     si
        cmp     byte [si], '?'
        je      help
        mov     bx, switches
.try:   cmp     byte [bx], 0
        je      .bad
        mov     di, si
        push    bx
        add     bx, 2
.cmp:   mov     al, [di]
        call    t_upper
        cmp     al, [bx]
        jne     .end
        inc     bx
        inc     di
        jmp     .cmp
.end:   cmp     byte [bx], 0            ; all of the name, or as much as given
        pop     bx
        jne     .short
.whole: mov     si, di
        mov     al, [bx]
        or      [flags], al
        cmp     al, F_BUFSIZE
        jne     .next
        call    bufsize_value
        jmp     .next
.short: cmp     byte [bx + 1], 0        ; may it be short?
        je      .other
        call    isend
        jne     .other
        cmp     di, si
        jne     .whole
.other: add     bx, 2
.skip:  inc     bx
        cmp     byte [bx - 1], 0
        jne     .skip
        jmp     .try
.bad:   dec     si
        mov     [define], si            ; MS-DOS: an "Invalid macro definition"
        ret

; F_ flag, 1 if a beginning will do, the name
switches:
        db      F_REINSTALL, 0, 'REINSTALL', 0
        db      F_BUFSIZE, 0, 'BUFSIZE=', 0
        db      F_MACROS, 1, 'MACROS', 0
        db      F_HISTORY, 1, 'HISTORY', 0
        db      F_INSERT, 0, 'INSERT', 0
        db      F_OVERSTRIKE, 0, 'OVERSTRIKE', 0
        db      0

; AL: a blank, '/' or the end? ZF if so
isend:  mov     al, [di]
        cmp     al, ' '
        je      .ret
        cmp     al, 9
        je      .ret
        cmp     al, '/'
        je      .ret
        cmp     al, 13
.ret:   ret

; The number after /BUFSIZE=: 256 to 32000
bufsize_value:
        xor     ax, ax
        mov     cx, 10
.digit: mov     bl, [si]
        sub     bl, '0'
        cmp     bl, 9
        ja      .end
        mul     cx
        add     al, bl
        adc     ah, 0
        inc     si
        cmp     ax, 32000
        jbe     .digit
        mov     ax, 32000
        jmp     .digit
.end:   cmp     ax, 256
        jae     .set
        mov     ax, 256
.set:   mov     [newsize], ax
        ret

blanks: lodsb
        cmp     al, ' '
        je      blanks
        cmp     al, 9
        je      blanks
        dec     si
        ret

; ---- macros ---------------------------------------------------------------------

; "name=text" at [define]: defined; "name=": gone
define_macro:
        push    cs
        pop     es
        mov     si, [define]
        mov     di, name                ; the name, in capitals, to "name"
.name:  lodsb
        cmp     al, 13
        je      .bad
        cmp     al, '='
        je      .named
        call    t_upper
        cmp     di, name + 32
        jae     .name
        stosb
        jmp     .name
.bad:   mov     si, m_badmacro
        jmp     eputs
.named: cmp     di, name                ; "=x": nothing
        je      .ret
.trim:  cmp     byte [di - 1], ' '
        jne     .text
        dec     di
        cmp     di, name
        jne     .trim
        ret
.text:  mov     al, '='
        stosb
        call    blanks
        mov     [textpos], si
        mov     [namelen], di
        sub     word [namelen], name
        call    undefine
        mov     si, [textpos]
        cmp     byte [si], 13
        je      .ret                    ; no text: just gone
        mov     di, name                ; the text after "NAME=", $X as $x
        add     di, [namelen]
.copy:  lodsb
        cmp     al, 13
        je      .copied
        stosb
        cmp     al, '$'
        jne     .copy
        lodsb
        cmp     al, 13
        je      .copied
        cmp     al, 'A'
        jb      .keep
        cmp     al, 'Z'
        ja      .keep
        or      al, 0x20
.keep:  stosb
        jmp     .copy
.copied:
        mov     al, 0
        stosb
        mov     cx, di
        sub     cx, name                ; its size, with the 0
        mov     es, [rseg]
.room:  mov     ax, [es:bufsize]
        sub     ax, [es:hlen]
        sub     ax, [es:mlen]
        cmp     ax, cx
        jae     .put
        cmp     word [es:hlen], 0
        je      .full
        push    ds
        push    es
        pop     ds
        call    t_dropline
        pop     ds
        jmp     .room
.full:  mov     si, m_nomacro
        jmp     eputs
.put:   push    cx                      ; the macros down by CX, it at the top
        mov     si, BUF
        add     si, [es:bufsize]
        mov     di, si
        sub     si, [es:mlen]
        mov     ax, si
        sub     di, cx
        sub     di, [es:mlen]
        mov     cx, [es:mlen]
        push    ds
        push    es
        pop     ds
        rep     movsb
        pop     ds
        pop     cx
        add     [es:mlen], cx
        mov     si, name
        rep     movsb
.ret:   ret

; The macro called [name] (with its "=", [namelen] long) goes
undefine:
        push    ds
        mov     ds, [rseg]
        mov     bx, BUF
        add     bx, [bufsize]
        mov     dx, bx
        sub     bx, [mlen]
.each:  cmp     bx, dx
        jae     .out
        mov     si, bx
        push    es
        push    cs
        pop     es
        mov     di, name
        mov     cx, [es:namelen]
        repe    cmpsb
        pop     es
        mov     si, bx
        je      .found
        call    t_next
        mov     bx, si
        jmp     .each
.found: call    t_next                    ; SI = after it
        mov     cx, si
        sub     cx, bx                  ; its size
        push    es                      ; those below it up by CX
        push    ds
        pop     es
        mov     di, si
        dec     di
        mov     si, bx
        dec     si
        push    cx
        mov     cx, bx
        sub     cx, dx
        add     cx, [mlen]              ; how many lie below it
        std
        rep     movsb
        cld
        pop     cx
        sub     [mlen], cx
        pop     es
.out:   pop     ds
        ret

; DOSKEY /HISTORY and /MACROS
history:
        push    ds
        mov     ds, [rseg]
        mov     si, BUF
        mov     dx, [hlen]
        add     dx, si
        jmp     short list
macros: push    ds
        mov     ds, [rseg]
        mov     si, BUF
        add     si, [bufsize]
        mov     dx, si
        sub     si, [mlen]
list:   cmp     si, dx
        jae     .out
        call    eputs.out
        push    si
        push    ds
        push    cs
        pop     ds
        mov     si, m_crlf
        call    eputs.out
        pop     ds
        pop     si
        jmp     list
.out:   pop     ds
        ret

; SI to 0 to standard error; .out: to standard output. SI after it.
eputs:  mov     bx, 2
        jmp     short .write
.out:   mov     bx, 1
.write: push    dx
        mov     dx, si
.len:   lodsb
        or      al, al
        jnz     .len
        mov     cx, si
        sub     cx, dx
        dec     cx
        mov     ah, 0x40
        int     0x21
        pop     dx
        ret

; The transient's own (the resident ones are made for PSP:60h)
t_puts: jmp     eputs.out
t_upper:
        cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 'a' - 'A'
.ret:   ret
t_next: lodsb
        or      al, al
        jnz     t_next
        ret
t_dropline:                             ; (DS = ES = the resident part)
        push    cx
        mov     si, BUF
        call    t_next
        mov     cx, si
        sub     cx, BUF
        sub     [hlen], cx
        mov     di, BUF
        mov     cx, [hlen]
        rep     movsb
        pop     cx
        ret

help:   mov     si, m_help
        call    t_puts
        mov     ax, 0x4C00
        int     0x21

m_crlf:         db      13, 10, 0
m_installed:    db      'DOSKey installed.', 13, 10, 0
m_nobufsize:    db      'Cannot change BUFSIZE.', 13, 10, 0
m_badmacro:     db      'Invalid macro definition.', 13, 10, 0
m_nomacro:      db      'Insufficient memory to store macro.', 13, 10, 0
m_nomem:        db      'Not enough memory.', 13, 10, 0
m_help: db      'Edits command lines, keeps them and runs macros.', 13, 10, 13, 10
        db      'DOSKEY [/REINSTALL] [/BUFSIZE=size] [/MACROS] [/HISTORY]', 13, 10
        db      '       [/INSERT | /OVERSTRIKE] [name=[text]]', 13, 10, 13, 10
        db      '  /BUFSIZE=size  for history and macros (512 bytes)', 13, 10
        db      '  name=text      a macro: $1-$9 its words, $* all, $T the next', 13, 10
        db      '                 command, $G > $L < $B | $$ $; name= removes it', 13, 10, 13, 10
        db      'Up, Down, PgUp, PgDn: the lines before; F7 shows them, Alt+F7 clears', 13, 10
        db      'them; F8 searches; F9 picks one by number; Esc clears the line;', 13, 10
        db      'Ins: insert or overstrike; Alt+F10 clears the macros;', 13, 10
        db      'Tab completes a file name, again for the next one.', 13, 10, 0


        section .bss follows=tool nobits
bss_start:
rseg:   resw    1
mine:   resb    1
flags:  resb    1
define: resw    1
newsize: resw   1
textpos: resw   1
namelen: resw   1
name:   resb    32 + 1 + 130
bss_end:
