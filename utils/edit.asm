; SPDX-License-Identifier: GPL-3.0-only
; EDIT: a small text editor, used like nano.
;
;   EDIT [file]
;
; The text, up to 64 KB, lives in a gap buffer: what is before the cursor at
; the start of its segment, what is after it at the end, the gap between.
; Lines end in LF inside; CR LF is read and written. The screen is drawn as
; little as can be: a key inside a line draws that line, Enter and joining
; two lines move the rest with the BIOS's scroll and draw one or two lines,
; moving the cursor draws nothing. Only jumps draw the whole text.
        cpu     8086
        org     0x100

BUFSIZE equ     0xFFF0
NAMELEN equ     79
FINDLEN equ     60
; what the screen needs after a command, from little to all
D_NONE  equ     0
D_LINE  equ     1                       ; the cursor's line
D_NEWLINE equ   2                       ; Enter: the line above, the cursor's, the rest down one
D_JOIN  equ     3                       ; two lines became one: the rest up one
D_CUT   equ     4                       ; the cursor's line went: the rest up one
D_BELOW equ     5                       ; everything from row [fromrow] on
D_ALL   equ     6
A_TEXT  equ     0x07
A_BAR   equ     0x70

        %include "help.inc"
start:
        helpopt 'EDIT', ' [file]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     sp, stack_top
        call    memory
        call    argument
        mov     es, [textseg]
        mov     word [gapend], BUFSIZE
        mov     word [curline], 1
        mov     word [topline], 1
        cmp     byte [fname], 0
        je      .screen
        call    load                    ; before the screen is ours: errors to DOS
.screen:
        call    video
        mov     ax, 0x2523              ; Ctrl+Break does nothing
        mov     dx, nobreak
        int     0x21
        mov     ax, 0x2524              ; disk errors fail the call, we say so
        mov     dx, diskerr
        int     0x21
        call    title
        call    helplines
        call    clearstatus
        cmp     word [loadmsg], 0
        je      .first
        mov     si, [loadmsg]
        call    message
.first: mov     byte [draw], D_ALL

main:   call    place
        call    getkey
        push    ax
        cmp     byte [shown], 0         ; a message lasts until the next key
        je      .keep
        call    clearstatus
.keep:  pop     ax
        mov     byte [vert], 0
        mov     byte [cutting], 0
        call    dispatch
        mov     al, [cutting]           ; ^K after ^K collects
        mov     [lastcut], al
        jmp     main

nobreak:
        iret

diskerr:
        mov     al, 3                   ; fail
        iret

; ---- setting out ---------------------------------------------------------

; 64 KB for the text after our own 64 KB, 16 KB to keep the screen, what is
; left (up to 64 KB) for lines that were cut
memory: mov     ax, cs
        add     ax, 0x1000
        mov     [textseg], ax
        add     ax, 0x1000
        mov     [saveseg], ax
        add     ax, 0x400
        mov     [cutseg], ax
        mov     bx, [2]
        sub     bx, ax
        jb      .short
        cmp     bx, 0x100               ; 4 KB at least
        jb      .short
        mov     ax, BUFSIZE
        cmp     bx, 0x0FFF
        jae     .big
        mov     cl, 4
        mov     ax, bx
        shl     ax, cl
.big:   mov     [cutsize], ax
        ret
.short: mov     dx, m_memory
        jmp     fatal

; The file name: the first word after EDIT, in capitals
argument:
        mov     si, 0x81
        mov     di, fname
.blank: lodsb
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        je      .blank
.name:  cmp     al, ' '
        jbe     .end
        cmp     di, fname + NAMELEN
        jae     .skip
        call    upper
        stosb
.skip:  lodsb
        jmp     .name
.end:   mov     byte [di], 0
        ret

; Leave with the message at DX ($-terminated), the screen untouched
fatal:  mov     ah, 9
        int     0x21
        mov     ax, 0x4C01
        int     0x21

; ---- the file ------------------------------------------------------------

; Read [fname] into the text: it goes to the end of the buffer, that is
; after the cursor; CR before LF and everything from ^Z on are dropped
load:   mov     ax, 0x3D00
        mov     dx, fname
        int     0x21
        jnc     .open
        cmp     ax, 2                   ; not there: a new file
        jne     .cannot
        mov     word [loadmsg], m_new
        ret
.cannot:
        mov     word [loadmsg], m_cannot
        ret
.open:  mov     bx, ax
        mov     ax, 0x4202              ; its size
        xor     cx, cx
        xor     dx, dx
        int     0x21
        or      dx, dx
        jnz     .large
        cmp     ax, BUFSIZE
        ja      .large
        push    ax
        mov     ax, 0x4200
        xor     dx, dx
        int     0x21
        pop     cx
        mov     dx, BUFSIZE
        sub     dx, cx
        mov     [gapend], dx
        push    ds
        mov     ds, [cs:textseg]
        mov     ah, 0x3F
        int     0x21
        pop     ds
        jc      .rderr
        mov     cx, ax                  ; what came
        mov     ah, 0x3E
        int     0x21
        mov     di, [gapend]                ; up to a ^Z
        mov     si, di
        mov     al, 0x1A
        jcxz    .none
        repne   scasb
        jne     .noeof
        dec     di
.noeof: mov     cx, di                  ; [gapend] to DI is the text
        mov     si, di                  ; backwards, dropping CR before LF
        mov     di, BUFSIZE
        push    ds
        push    es
        pop     ds
        std
        mov     bx, [cs:gapend]
        xor     dx, dx                  ; lines
        cmp     si, bx
        je      .done
        mov     ah, 0                   ; the byte after
.back:  dec     si
        mov     al, [si]
        cmp     al, 13
        jne     .keep
        cmp     ah, 10
        je      .drop
.keep:  cmp     al, 10
        jne     .store
        inc     dx
.store: dec     di
        mov     [di], al
.drop:  mov     ah, al
        cmp     si, bx
        ja      .back
.done:  cld
        pop     ds
        mov     [gapend], di
        mov     ax, BUFSIZE             ; a last line without LF counts too
        cmp     di, ax
        je      .count
        cmp     byte [es:BUFSIZE - 1], 10
        je      .count
        inc     dx
.count: mov     si, m_read
        jmp     lines_msg
.none:  mov     word [gapend], BUFSIZE
        xor     dx, dx
        mov     si, m_read
        jmp     lines_msg
.rderr: mov     ah, 0x3E                ; (BX: the file still)
        int     0x21
        mov     word [gapend], BUFSIZE
        mov     word [loadmsg], m_cannot
        ret
.large: mov     ah, 0x3E
        int     0x21
        mov     dx, m_large
        jmp     fatal

; "Read 12 lines" and the like to msgbuf, for [loadmsg]: text SI, DX lines
lines_msg:
        mov     di, msgbuf
        call    copystr
        mov     ax, dx
        call    utoa
        mov     si, m_lines
        cmp     dx, 1
        jne     .more
        mov     si, m_line
.more:  call    copystr
        mov     byte [di], 0
        mov     word [loadmsg], msgbuf
        ret

; Write the text to [fname] with CR LF, and an end to the last line. Not
; begun without room for all of it: the file would be gone.
save:   call    room
        jnc     .room
        mov     si, m_noroom
        call    message
        stc
        ret
.room:  mov     ah, 0x3C
        xor     cx, cx
        mov     dx, fname
        int     0x21
        jc      .cannot
        mov     [handle], ax
        xor     dx, dx                  ; lines
        mov     di, outbuf
        xor     si, si                  ; logical position
        call    textlen
        mov     bp, ax
.next:  cmp     si, bp
        jae     .end
        call    charat
        inc     si
        cmp     al, 10
        jne     .put
        inc     dx
        mov     byte [di], 13
        inc     di
.put:   mov     [di], al
        inc     di
        cmp     di, outbuf + 1024
        jb      .next
        call    flush
        jc      .error
        jmp     .next
.end:   or      bp, bp                  ; nano's way: the last line ends too
        jz      .close
        dec     si
        call    charat
        cmp     al, 10
        je      .close
        inc     dx
        mov     word [di], 0x0A0D
        add     di, 2
.close: call    flush
        jc      .error
        push    dx
        mov     ah, 0x3E
        mov     bx, [handle]
        int     0x21
        mov     byte [modified], 0
        call    title
        pop     dx
        mov     si, m_wrote
        call    lines_msg
        mov     si, msgbuf
        call    message
        clc
        ret
.error: mov     ah, 0x3E
        mov     bx, [handle]
        int     0x21
.cannot:
        mov     si, m_werror
        call    message
        stc
        ret

; Carry if the disk has no room for the text as save writes it, with what
; the file takes now
room:   call    textlen
        mov     bp, ax
        xor     si, si
        mov     bx, 2                   ; DI:BX = bytes: an end, CR LF
        xor     di, di
.count: cmp     si, bp
        jae     .free
        call    charat
        inc     si
        add     bx, 1
        adc     di, 0
        cmp     al, 10
        jne     .count
        add     bx, 1
        adc     di, 0
        jmp     .count
.free:  mov     dl, 0                   ; its drive, or the current one
        cmp     byte [fname + 1], ':'
        jne     .drive
        mov     dl, [fname]
        and     dl, 0xDF
        sub     dl, 'A' - 1
.drive: push    bx
        push    di
        mov     ah, 0x36
        int     0x21
        pop     di
        pop     si                      ; DI:SI = the bytes needed
        cmp     ax, 0xFFFF
        je      .yes                    ; (writing will say)
        mul     cx                      ; DX:AX = a cluster's bytes
        mov     cx, dx
        mul     bx                      ; times the free ones
        jcxz    .less
        add     dx, bx                  ; (64 KB clusters)
.less:  call    .minus
        jbe     .yes
        mov     ah, 0x4E                ; and the file's (the DTA is the PSP's)
        mov     cx, 7
        mov     dx, fname
        int     0x21
        jc      .no
        mov     ax, [0x80 + 26]
        mov     dx, [0x80 + 28]
        call    .minus
        jbe     .yes
.no:    stc
        ret
.yes:   clc
        ret
.minus: sub     si, ax                  ; DI:SI - DX:AX; CF or ZF: it fits
        sbb     di, dx
        jc      .ret
        mov     ax, si
        or      ax, di
.ret:   ret

flush:  push    dx
        mov     cx, di
        mov     dx, outbuf
        sub     cx, dx
        mov     ah, 0x40
        mov     bx, [handle]
        int     0x21
        pop     dx
        jc      .ret
        mov     di, outbuf
        cmp     ax, cx                  ; the disk is full
        jne     .full
        clc
.ret:   ret
.full:  stc
        ret

; ---- the gap buffer ------------------------------------------------------

; The length of the text to AX
textlen:
        mov     ax, [gapst]
        add     ax, BUFSIZE
        sub     ax, [gapend]
        ret

; The character at logical position SI to AL
charat: push    si
        cmp     si, [gapst]
        jb      .before
        add     si, [gapend]
        sub     si, [gapst]
.before:
        mov     al, [es:si]
        pop     si
        ret

; The gap to logical position AX: the cursor goes there. Counts the lines it
; passes into [curline].
moveto: cmp     ax, [gapst]
        je      .ret
        push    cx
        push    si
        push    di
        push    dx
        xor     dx, dx
        cmp     ax, [gapst]
        jb      .back
        mov     cx, ax                  ; forward: from after the gap to before it
        sub     cx, [gapst]
        mov     si, [gapend]
        mov     di, [gapst]
        add     [gapst], cx
        add     [gapend], cx
        push    ds
        push    es
        pop     ds
.fwd:   lodsb
        stosb
        cmp     al, 10
        jne     .f1
        inc     dx
.f1:    loop    .fwd
        pop     ds
        add     [curline], dx
        jmp     short .out
.back:  mov     cx, [gapst]                ; back: from before the gap to after it
        sub     cx, ax
        mov     si, [gapst]
        dec     si
        mov     di, [gapend]
        dec     di
        sub     [gapst], cx
        sub     [gapend], cx
        push    ds
        push    es
        pop     ds
        std
.bk:    lodsb
        stosb
        cmp     al, 10
        jne     .b1
        inc     dx
.b1:    loop    .bk
        cld
        pop     ds
        sub     [curline], dx
.out:   pop     dx
        pop     di
        pop     si
        pop     cx
.ret:   ret

; The start of the line that SI is in, to AX: a search backwards, after
; the gap and then before it
linestart:
        push    cx
        push    di
        mov     di, si
        cmp     di, [gapst]
        jbe     .before
        mov     cx, di                  ; logical [gapst, SI) lies after the gap
        sub     cx, [gapst]
        add     di, [gapend]
        sub     di, [gapst]
        dec     di
        mov     al, 10
        std
        repne   scasb
        cld
        jne     .notafter
        add     di, 2                   ; after the LF
        sub     di, [gapend]
        add     di, [gapst]
        jmp     short .found
.notafter:
        mov     di, [gapst]
.before:
        mov     cx, di
        jcxz    .first
        dec     di
        mov     al, 10
        std
        repne   scasb
        cld
        jne     .first
        add     di, 2
.found: mov     ax, di
        pop     di
        pop     cx
        ret
.first: xor     ax, ax
        pop     di
        pop     cx
        ret

; The end of the line that SI is in (its LF, or the end of the text), to AX
lineend:
        push    cx
        push    di
        mov     di, si
        cmp     di, [gapst]
        jae     .after
        mov     cx, [gapst]             ; before the gap first
        sub     cx, di
        mov     al, 10
        repne   scasb
        jne     .notbefore
        dec     di
        mov     ax, di
        jmp     short .done
.notbefore:
        mov     di, [gapst]
.after: add     di, [gapend]            ; to where it is
        sub     di, [gapst]
        mov     cx, BUFSIZE
        sub     cx, di
        jcxz    .end
        mov     al, 10
        repne   scasb
        jne     .end
        dec     di
        jmp     short .back
.end:   mov     di, BUFSIZE
.back:  sub     di, [gapend]
        add     di, [gapst]
        mov     ax, di
.done:  pop     di
        pop     cx
        ret

; The start of the line after the one at SI, to SI; FFFF when there is none
nextline:
        cmp     si, 0xFFFF
        je      .ret
        call    lineend
        mov     si, ax
        push    ax
        call    textlen
        cmp     si, ax
        pop     ax
        je      .none
        inc     si
        ret
.none:  mov     si, 0xFFFF
.ret:   ret

; The column the screen shows logical position SI in (tabs every 8), to AX
column: push    si
        push    bx
        push    cx
        mov     cx, si
        call    linestart
        mov     si, ax
        xor     bx, bx
.next:  cmp     si, cx
        jae     .done
        call    charat
        inc     si
        inc     bx
        cmp     al, 9
        jne     .next
        add     bx, 7
        and     bx, ~7
        jmp     .next
.done:  mov     ax, bx
        pop     cx
        pop     bx
        pop     si
        ret

; In the line starting at SI, the position at column BX or the last before
; it, to AX
atcolumn:
        push    si
        push    cx
        push    dx
        push    di
        call    textlen
        mov     dx, ax
        xor     cx, cx                  ; the column SI is at
.next:  cmp     cx, bx
        jae     .done
        cmp     si, dx
        jae     .done
        call    charat
        cmp     al, 10
        je      .done
        mov     di, cx                  ; where the next one starts
        inc     di
        cmp     al, 9
        jne     .plain
        add     di, 7
        and     di, ~7
.plain: cmp     di, bx                  ; a tab over the column: before it
        ja      .done
        mov     cx, di
        inc     si
        jmp     .next
.done:  mov     ax, si
        pop     di
        pop     dx
        pop     cx
        pop     si
        ret

; AL in at the cursor: CF if the text is full
insert: mov     bx, [gapst]
        cmp     bx, [gapend]
        jae     .full
        mov     [es:bx], al
        inc     word [gapst]
        call    changed
        clc
        ret
.full:  mov     si, m_full
        call    message
        stc
        ret

changed:
        cmp     byte [modified], 0
        jne     .ret
        mov     byte [modified], 1
        call    title
.ret:   ret

; ---- keys ----------------------------------------------------------------

getkey: mov     ah, 0
        int     0x16
        ret

; AL, AH from INT 16h: to the command
dispatch:
        cmp     al, 0
        je      .ext
        cmp     al, 0xE0
        jne     .ascii
        or      ah, ah
        jnz     .ext
.ascii: cmp     al, 32
        jb      .ctrl
        cmp     al, 127                 ; Ctrl+Backspace
        je      .ret
        jmp     k_char
.ctrl:  mov     bl, al
        xor     bh, bh
        shl     bx, 1
        mov     bx, [ctrlkeys + bx]
        or      bx, bx
        jz      .ret
        jmp     bx
.ext:   mov     si, extkeys
.find:  cmp     word [si], 0
        je      .ret
        cmp     ah, [si]
        je      .found
        add     si, 3
        jmp     .find
.found: jmp     [si + 1]
.ret:   ret

ctrlkeys:
        dw      0, k_home, k_left, k_where_am_i, k_del, k_end, k_right, k_help ; @ A B C D E F G
        dw      k_bs, k_tab, k_enter, k_cut, 0, k_enter, k_down, k_write ; H I J K L M N O
        dw      k_up, 0, 0, 0, 0, k_paste, k_pgdn, k_find ; P Q R S T U V W
        dw      k_exit, k_pgup, 0, 0, 0, 0, 0, 0 ; X Y Z [ \ ] ^ _
extkeys:
        db      0x48
        dw      k_up
        db      0x50
        dw      k_down
        db      0x4B
        dw      k_left
        db      0x4D
        dw      k_right
        db      0x47
        dw      k_home
        db      0x4F
        dw      k_end
        db      0x49
        dw      k_pgup
        db      0x51
        dw      k_pgdn
        db      0x53
        dw      k_del
        db      0x77                    ; Ctrl+Home
        dw      k_top
        db      0x75                    ; Ctrl+End
        dw      k_bottom
        db      0x3B                    ; F1
        dw      k_help
        db      0x3C                    ; F2
        dw      k_exit
        db      0x3D                    ; F3
        dw      k_write
        db      0x40                    ; F6
        dw      k_find
        db      0x43                    ; F9
        dw      k_cut
        db      0x44                    ; F10
        dw      k_paste
        dw      0

k_char: call    insert
        jc      .ret
        mov     byte [draw], D_LINE
.ret:   ret

k_tab:  mov     al, 9
        jmp     k_char

k_enter:
        mov     al, 10
        call    insert
        jc      .ret
        inc     word [curline]
        mov     byte [draw], D_NEWLINE
.ret:   ret

k_bs:   mov     bx, [gapst]
        or      bx, bx
        jz      .ret
        dec     bx
        mov     [gapst], bx
        call    changed
        cmp     byte [es:bx], 10
        jne     .line
        dec     word [curline]
        mov     byte [draw], D_JOIN
        mov     ax, [curline]
        cmp     ax, [topline]
        jae     .ret
        mov     byte [draw], D_ALL
.ret:   ret
.line:  mov     byte [draw], D_LINE
        ret

k_del:  mov     bx, [gapend]
        cmp     bx, BUFSIZE
        jae     .ret
        inc     word [gapend]
        call    changed
        mov     byte [draw], D_LINE
        cmp     byte [es:bx], 10
        jne     .ret
        mov     byte [draw], D_JOIN
.ret:   ret

k_left: mov     ax, [gapst]
        or      ax, ax
        jz      .ret
        dec     ax
        call    moveto
.ret:   ret

k_right:
        cmp     word [gapend], BUFSIZE
        jae     .ret
        mov     ax, [gapst]
        inc     ax
        call    moveto
.ret:   ret

k_home: mov     si, [gapst]
        call    linestart
        jmp     moveto

k_end:  mov     si, [gapst]
        call    lineend
        jmp     moveto

k_up:   mov     byte [vert], 1
        mov     si, [gapst]
        call    linestart
        or      ax, ax
        jz      .ret
        mov     si, ax
        dec     si
        call    linestart
        mov     si, ax
        mov     bx, [wantcol]
        call    atcolumn
        call    moveto
.ret:   ret

k_down: mov     byte [vert], 1
        mov     si, [gapst]
        call    nextline
        cmp     si, 0xFFFF
        je      .ret
        mov     bx, [wantcol]
        call    atcolumn
        call    moveto
.ret:   ret

k_top:  xor     ax, ax
        jmp     moveto

k_bottom:
        call    textlen
        jmp     moveto

; A page down: the cursor and the view, both by a screen less a line
k_pgdn: mov     cx, [nrows]
        dec     cx
        jnz     .lines
        inc     cx
.lines: push    cx
        call    k_down
        pop     cx
        mov     si, [top]               ; the view along, if it can
        call    nextline
        cmp     si, 0xFFFF
        je      .stuck
        mov     [top], si
        inc     word [topline]
.stuck: loop    .lines
        mov     byte [vert], 1
        mov     byte [draw], D_ALL
        ret

k_pgup: mov     cx, [nrows]
        dec     cx
        jnz     .lines
        inc     cx
.lines: push    cx
        call    k_up
        pop     cx
        mov     si, [top]
        or      si, si
        jz      .stuck
        dec     si
        call    linestart
        mov     [top], ax
        dec     word [topline]
.stuck: loop    .lines
        mov     byte [vert], 1
        mov     byte [draw], D_ALL
        ret

; ^K: the cursor's line to the cut buffer; one ^K after another collect
k_cut:  mov     byte [cutting], 1
        cmp     byte [lastcut], 0
        jne     .more
        mov     word [cutlen], 0
.more:  call    k_home
        mov     si, [gapst]
        call    lineend
        mov     cx, ax
        sub     cx, [gapst]
        push    cx
        call    textlen
        pop     cx
        cmp     [gapst], ax                ; the last line, empty: nothing
        je      .ret
        mov     si, [gapst]
        add     si, cx
        cmp     si, ax
        jae     .nolf
        inc     cx                      ; with its LF
.nolf:  mov     ax, [cutlen]
        add     ax, cx
        jc      .full
        cmp     ax, [cutsize]
        ja      .full
        push    ds
        push    es
        mov     si, [gapend]
        mov     di, [cutlen]
        add     [gapend], cx
        add     [cutlen], cx
        mov     ax, [cutseg]
        push    es
        pop     ds
        mov     es, ax
        rep     movsb
        pop     es
        pop     ds
        call    changed
        mov     byte [draw], D_CUT
.ret:   ret
.full:  mov     si, m_cutfull
        jmp     message

; ^U: what was cut, at the cursor
k_paste:
        mov     cx, [cutlen]
        jcxz    .ret
        mov     ax, [gapend]
        sub     ax, [gapst]
        cmp     ax, cx
        jb      .full
        mov     ax, [curline]
        sub     ax, [topline]
        mov     [fromrow], ax
        push    ds
        mov     di, [gapst]
        add     [gapst], cx
        xor     si, si
        xor     dx, dx
        mov     ds, [cutseg]
.copy:  lodsb
        stosb
        cmp     al, 10
        jne     .c1
        inc     dx
.c1:    loop    .copy
        pop     ds
        add     [curline], dx
        call    changed
        mov     byte [draw], D_BELOW
.ret:   ret
.full:  mov     si, m_full
        jmp     message

; ^W: look for a text, from the cursor on and then from the top
k_find: mov     di, msgbuf              ; "Search [last]: ", as nano asks
        mov     si, m_search
        call    copystr
        cmp     byte [findbuf], 0
        je      .colon
        mov     byte [di], '['
        inc     di
        mov     si, findbuf
        call    copystr
        mov     byte [di], ']'
        inc     di
.colon: dec     di                      ; no blank before the colon
        cmp     byte [di], ' '
        je      .nobl
        inc     di
.nobl:  mov     si, m_colon
        call    copystr
        mov     byte [di], 0
        mov     byte [inbuf], 0
        mov     si, msgbuf
        mov     di, inbuf
        mov     cx, FINDLEN
        call    prompt
        jc      .ret
        cmp     byte [inbuf], 0         ; Enter alone: the last one again
        je      .again
        mov     si, inbuf
        mov     di, findbuf
        call    copystr
        mov     byte [di], 0
.again: mov     di, findbuf             ; its length
        xor     cx, cx
.len:   cmp     byte [di], 0
        je      .counted
        inc     di
        inc     cx
        jmp     .len
.counted:
        jcxz    .ret
        call    textlen
        mov     bp, ax
        mov     dx, [gapst]                ; from the character after the cursor
        inc     dx
        call    search
        jnc     .found
        xor     dx, dx                  ; again from the top
        call    search
        jc      .none
        mov     ax, dx
        call    moveto
        mov     si, m_wrapped
        jmp     message
.found: mov     ax, dx
        jmp     moveto
.none:  mov     di, msgbuf
        mov     byte [di], '"'
        inc     di
        mov     si, findbuf
        call    copystr
        mov     si, m_notfound
        call    copystr
        mov     byte [di], 0
        mov     si, msgbuf
        jmp     message
.ret:   ret

; Find findbuf (CX long) from DX on, case ignored: carry if not, else DX
search: mov     ax, bp
        sub     ax, cx
        jb      .no
.try:   cmp     dx, ax
        ja      .no
        push    cx
        mov     si, dx
        mov     di, findbuf
.cmp:   call    charat
        call    upper
        mov     bl, al
        mov     al, [di]
        call    upper
        cmp     al, bl
        jne     .miss
        inc     si
        inc     di
        loop    .cmp
        pop     cx
        clc
        ret
.miss:  pop     cx
        inc     dx
        jmp     .try
.no:    stc
        ret

; ^C: where the cursor is
k_where_am_i:
        xor     si, si                  ; all lines
        xor     cx, cx
        call    textlen
        mov     bx, ax
.count: cmp     si, bx
        jae     .counted
        call    charat
        inc     si
        cmp     al, 10
        jne     .count
        inc     cx
        jmp     .count
.counted:
        inc     cx
        mov     di, msgbuf
        mov     si, m_line_at
        call    copystr
        mov     ax, [curline]
        mov     bx, cx
        call    fraction
        mov     si, m_col_at
        call    copystr
        mov     si, [gapst]
        call    column
        inc     ax
        push    ax
        call    lineend
        mov     si, ax
        call    column
        inc     ax
        mov     bx, ax
        pop     ax
        call    fraction
        mov     si, m_char_at
        call    copystr
        call    textlen
        mov     bx, ax
        mov     ax, [gapst]
        call    fraction
        mov     byte [di], 0
        mov     si, msgbuf
        jmp     message

; "AX/BX (P%)" at DI
fraction:
        push    ax
        call    utoa
        mov     byte [di], '/'
        inc     di
        mov     ax, bx
        call    utoa
        mov     si, m_open
        call    copystr
        pop     ax
        or      bx, bx
        jz      .zero
        mov     cx, 100
        mul     cx
        div     bx
        jmp     short .pct
.zero:  xor     ax, ax
.pct:   call    utoa
        mov     si, m_close
        jmp     copystr

; ^O: write the file, under the name asked for
k_write:
        mov     si, fname               ; the name as it was, for giving up
        mov     di, oldname
        call    .copy
        mov     si, m_writename
        mov     di, fname
        mov     cx, NAMELEN
        call    prompt
        jc      .back
        cmp     byte [fname], 0
        je      .back
        call    title
        jmp     save
.back:  pushf                           ; (carry: cancelled)
        mov     si, oldname
        mov     di, fname
        call    .copy
        popf
        ret
.copy:  push    es
        push    ds
        pop     es
        mov     cx, NAMELEN + 1
        rep     movsb
        pop     es
        ret

; ^X: leave, asking first if there are changes
k_exit: cmp     byte [modified], 0
        je      leave
.ask:   mov     si, m_savemod
        call    statusbar
        call    getkey
        call    upper
        cmp     al, 'N'
        je      leave
        cmp     al, 3                   ; ^C
        je      .cancel
        cmp     al, 27
        je      .cancel
        cmp     al, 'Y'
        jne     .ask
        call    k_write
        jc      .cancel
        cmp     byte [modified], 0
        je      leave
.cancel:
        mov     si, m_cancelled
        jmp     message

; The old screen back, and to DOS
leave:  push    ds
        mov     es, [vseg]
        mov     di, [vbase]
        mov     cx, [screenw]
        mov     ds, [saveseg]
        xor     si, si
        rep     movsw
        pop     ds
        mov     ah, 2
        mov     bh, [page]
        mov     dx, [oldcursor]
        int     0x10
        mov     ax, 0x4C00
        int     0x21

; ^G: what the keys do
k_help: mov     si, helptext
        xor     dx, dx
.row:   cmp     dx, [nrows]
        jae     .wait
        call    textrow
        inc     dx
        cmp     byte [si], 0xFF
        jne     .row
.blank: cmp     dx, [nrows]
        jae     .wait
        push    si
        mov     si, m_empty
        call    textrow
        pop     si
        inc     dx
        jmp     .blank
.wait:  mov     si, m_anykey
        call    statusbar
        call    getkey
        call    clearstatus
        mov     byte [draw], D_ALL
        ret

; Text SI as row DX of the text area; SI to after its 0
textrow:
        push    dx
        mov     di, linebuf
        mov     ah, A_TEXT
        call    fillrow
        mov     di, linebuf
        mov     cx, [cols]
.char:  lodsb
        or      al, al
        jz      .end
        jcxz    .char
        mov     [di], al
        add     di, 2
        dec     cx
        jmp     .char
.end:   pop     dx
        push    dx
        push    si
        inc     dx
        call    showrow
        pop     si
        pop     dx
        ret

; ---- the screen ----------------------------------------------------------

; The video mode, the size and the page; the old screen kept
video:  mov     ah, 0x0F
        int     0x10
        mov     [page], bh
        mov     bl, ah
        xor     bh, bh
        cmp     bl, 132                 ; linebuf's width, and with 60
        jbe     .cols                   ; rows what saveseg keeps
        mov     bl, 132
.cols:  mov     [cols], bx
        mov     word [vseg], 0xB800
        cmp     al, 7
        jne     .colour
        mov     word [vseg], 0xB000
        jmp     short .mode
.colour:
        cmp     al, 3
        jbe     .mode
        mov     ax, 3                   ; a graphics mode: text it is
        int     0x10
        mov     word [cols], 80
        mov     byte [page], 0
.mode:  push    es
        xor     ax, ax
        mov     es, ax
        mov     ax, [es:0x44E]
        mov     [vbase], ax
        mov     al, [es:0x484]          ; rows less one, on EGA and later
        pop     es
        xor     ah, ah
        inc     ax
        cmp     ax, 25
        jb      .std
        cmp     ax, 60
        jbe     .rows
.std:   mov     ax, 25
.rows:  mov     [rows], ax
        sub     ax, 4                   ; title, status, two lines of keys
        mov     [nrows], ax
        mov     ax, [rows]
        mul     word [cols]
        mov     [screenw], ax
        mov     ah, 3
        mov     bh, [page]
        int     0x10
        mov     [oldcursor], dx
        push    ds
        push    es
        mov     cx, [screenw]
        mov     si, [vbase]
        mov     ds, [vseg]
        mov     es, [cs:saveseg]
        xor     di, di
        rep     movsw
        pop     es
        pop     ds
        ret

; Linebuf (cols words) to screen row DX
showrow:
        push    es
        push    dx
        push    si
        mov     ax, dx
        mul     word [cols]
        shl     ax, 1
        add     ax, [vbase]
        mov     di, ax
        mov     es, [vseg]
        mov     si, linebuf
        mov     cx, [cols]
        rep     movsw
        pop     si
        pop     dx
        pop     es
        ret

; Linebuf full of blanks with attribute AH
fillrow:
        push    es
        push    ds
        pop     es
        mov     di, linebuf
        mov     al, ' '
        mov     cx, [cols]
        rep     stosw
        pop     es
        ret

; Text SI into linebuf from column BX on, attribute kept; BX after it
putstr: push    ax
.next:  lodsb
        or      al, al
        jz      .end
        cmp     bx, [cols]
        jae     .next
        push    bx
        shl     bx, 1
        mov     [linebuf + bx], al
        pop     bx
        inc     bx
        jmp     .next
.end:   pop     ax
        ret

; The title bar: the name of the program, of the file, and if it changed
title:  mov     ah, A_BAR
        call    fillrow
        mov     si, m_title
        mov     bx, 2
        call    putstr
        mov     si, fname
        cmp     byte [si], 0
        jne     .named
        mov     si, m_nobuffer
.named: push    si                      ; in the middle
        xor     cx, cx
.len:   lodsb
        inc     cx
        or      al, al
        jnz     .len
        pop     si
        mov     bx, [cols]
        sub     bx, cx
        sar     bx, 1
        jns     .mid
        xor     bx, bx
.mid:   call    putstr
        cmp     byte [modified], 0
        je      .show
        mov     si, m_modified
        mov     bx, [cols]
        sub     bx, 10
        call    putstr
.show:  xor     dx, dx
        jmp     showrow

; The two lines of keys at the bottom
helplines:
        mov     si, keys1
        mov     dx, [rows]
        sub     dx, 2
        call    .line
        mov     si, keys2
        inc     dx
.line:  push    dx
        mov     ah, A_TEXT
        call    fillrow
        xor     bx, bx
.item:  cmp     byte [si], 0
        je      .show
        push    bx
        mov     cx, 2                   ; the key, inverted
.key:   lodsb
        cmp     bx, [cols]
        jae     .k1
        push    bx
        shl     bx, 1
        mov     [linebuf + bx], al
        mov     byte [linebuf + bx + 1], A_BAR
        pop     bx
.k1:    inc     bx
        loop    .key
        inc     bx
        call    putstr
        pop     bx
        add     bx, 13
        jmp     .item
.show:  inc     si
        pop     dx
        jmp     showrow

statusrow:
        mov     dx, [rows]
        sub     dx, 3
        ret

clearstatus:
        mov     byte [shown], 0
        mov     ah, A_TEXT
        call    fillrow
        call    statusrow
        jmp     showrow

; "[ text ]" in the middle of the status line until the next key
message:
        push    si
        mov     ah, A_TEXT
        call    fillrow
        pop     si
        push    si
        xor     cx, cx
.len:   lodsb
        inc     cx
        or      al, al
        jnz     .len
        pop     si
        add     cx, 3                   ; "[ " and " ]", less the 0
        mov     bx, [cols]
        sub     bx, cx
        sar     bx, 1
        jns     .at
        xor     bx, bx
.at:    push    bx
        add     cx, bx
.inv:   cmp     bx, cx
        jae     .text
        cmp     bx, [cols]
        jae     .text
        push    bx
        shl     bx, 1
        mov     byte [linebuf + bx + 1], A_BAR
        pop     bx
        inc     bx
        jmp     .inv
.text:  pop     bx
        push    si
        mov     si, m_lbr
        call    putstr
        pop     si
        call    putstr
        mov     si, m_rbr
        call    putstr
        call    statusrow
        call    showrow
        mov     byte [shown], 1
        ret

; Text SI over the whole status line, inverted, the cursor after it
statusbar:
        mov     ah, A_BAR
        call    fillrow
        xor     bx, bx
        call    putstr
        call    statusrow
        call    showrow
        mov     dh, dl
        mov     dl, bl
        jmp     setcursor

; Ask on the status line: prompt SI, answer edited in DI (CX long at most,
; 0 at its end). Carry if ^C or Esc.
prompt: mov     [pr_text], si
        mov     [pr_buf], di
        mov     [pr_max], cx
.show:  mov     ah, A_BAR
        call    fillrow
        xor     bx, bx
        mov     si, [pr_text]
        call    putstr
        mov     si, [pr_buf]
        call    putstr
        push    bx
        call    statusrow
        call    showrow
        pop     bx
        call    statusrow
        mov     dh, dl
        mov     dl, bl
        cmp     dl, [cols]
        jb      .cur
        mov     dl, [cols]
        dec     dl
.cur:   call    setcursor
        call    getkey
        mov     di, [pr_buf]            ; to its end
        xor     cx, cx
.end:   cmp     byte [di], 0
        je      .at
        inc     di
        inc     cx
        jmp     .end
.at:    cmp     al, 13
        je      .done
        cmp     al, 27
        je      .cancel
        cmp     al, 3
        je      .cancel
        cmp     al, 8
        je      .back
        cmp     al, 32
        jb      .show
        cmp     cx, [pr_max]
        jae     .show
        cmp     di, fname               ; names in capitals
        jb      .store
        cmp     di, fname + NAMELEN
        ja      .store
        call    upper
.store: mov     [di], al
        inc     di
        mov     byte [di], 0
        jmp     .show
.back:  jcxz    .show
        mov     byte [di - 1], 0
        jmp     .show
.done:  call    clearstatus
        clc
        ret
.cancel:
        call    clearstatus
        mov     si, m_cancelled
        call    message
        stc
        ret

; Cursor to row DH, column DL of the screen
setcursor:
        mov     ah, 2
        mov     bh, [page]
        int     0x10
        ret

; Text row DX from logical position SI on (FFFF: no line), SI to the next
; line's start. Reads the buffer where it is, around the gap.
drawline:
        push    dx
        push    bp
        mov     ah, A_TEXT
        call    fillrow
        mov     byte [past], 0
        cmp     si, 0xFFFF
        je      .show
        mov     dx, [gapst]             ; DX: where the gap is ahead, if it is
        cmp     si, dx
        jb      .phys
        add     si, [gapend]
        sub     si, dx
        mov     dx, 0xFFFF
.phys:  mov     bp, [leftcol]
        add     bp, [cols]              ; the first column not shown
        xor     bx, bx                  ; the column
.char:  cmp     si, dx
        je      .gap
.next:  cmp     si, BUFSIZE
        jae     .eof
        mov     al, [es:si]
        inc     si
        cmp     al, 10
        je      .eol
        cmp     al, 9
        je      .tab
        cmp     bx, bp
        jae     .more
        mov     di, bx
        sub     di, [leftcol]
        jb      .skip
        shl     di, 1
        mov     [linebuf + di], al
.skip:  inc     bx
        jmp     .char
.more:  mov     byte [past], 1
        jmp     .char
.tab:   cmp     bx, bp
        jae     .more
        mov     di, bx
        sub     di, [leftcol]
        jb      .tskip
        shl     di, 1
        mov     byte [linebuf + di], ' '
.tskip: inc     bx
        test    bx, 7
        jnz     .tab
        jmp     .char
.gap:   mov     si, [gapend]
        mov     dx, 0xFFFF
        jmp     .next
.eol:   cmp     dx, 0xFFFF              ; back to a logical position
        jne     .show
        sub     si, [gapend]
        add     si, [gapst]
        jmp     short .show
.eof:   mov     si, 0xFFFF
.show:  cmp     byte [past], 0          ; more to the right
        je      .left
        mov     di, [cols]
        shl     di, 1
        mov     byte [linebuf + di - 2], '>'
.left:  cmp     word [leftcol], 0       ; and to the left
        je      .out
        mov     byte [linebuf], '<'
.out:   pop     bp
        pop     dx
        push    dx
        push    si
        inc     dx                      ; below the title
        call    showrow
        pop     si
        pop     dx
        ret

; Rows DX to the last from position SI on
drawfrom:
        cmp     dx, [nrows]
        jae     .ret
        call    drawline
        inc     dx
        jmp     drawfrom
.ret:   ret

; The position row DX of the text area starts at, to SI
rowstart:
        mov     si, [top]
        mov     cx, dx
        jcxz    .ret
.next:  call    nextline
        loop    .next
.ret:   ret

; Move text rows CH to DH by one: AH 6 up, 7 down
scroll: cmp     ch, dh
        ja      .ret
        inc     ch
        inc     dh
        mov     al, 1
        mov     bh, A_TEXT
        xor     cl, cl
        mov     dl, [cols]
        dec     dl
        int     0x10
.ret:   ret

; After a command: keep the cursor in view and draw what [draw] says
place:  mov     ax, [curline]
        mov     bx, [topline]
        cmp     ax, bx
        jae     .notabove
        mov     cx, bx                  ; above the view
        sub     cx, ax
        cmp     cx, 1
        jne     .jump
        cmp     byte [draw], D_LINE
        ja      .jump
        mov     ah, 7                   ; one line: the view down by one
        mov     ch, 0
        mov     dh, [nrows]
        dec     dh
        call    scroll
        dec     word [topline]
        mov     si, [top]
        dec     si
        call    linestart
        mov     [top], ax
        mov     byte [draw], D_LINE
        jmp     .across
.notabove:
        add     bx, [nrows]
        cmp     ax, bx
        jb      .across
        sub     ax, bx                  ; below the view
        cmp     ax, 0
        jne     .jump
        mov     al, [draw]
        cmp     al, D_LINE
        jbe     .up
        cmp     al, D_NEWLINE
        jne     .jump
.up:    mov     ah, 6                   ; one line: the view up by one
        mov     ch, 0
        mov     dh, [nrows]
        dec     dh
        call    scroll
        inc     word [topline]
        mov     si, [top]
        call    nextline
        mov     [top], si
        cmp     byte [draw], D_NEWLINE
        jne     .bottom
        mov     dx, [nrows]             ; the line Enter cut, and the new one
        sub     dx, 2
        call    rowstart
        call    drawline
        inc     dx
        call    drawline
        mov     byte [draw], D_NONE
        jmp     short .across
.bottom:
        mov     byte [draw], D_LINE
        jmp     short .across
.jump:  mov     ax, [nrows]             ; far: the cursor in the middle
        shr     ax, 1
        mov     cx, [curline]
        dec     cx
        cmp     cx, ax
        jbe     .some
        mov     cx, ax
.some:  mov     ax, [curline]
        sub     ax, cx
        mov     [topline], ax
        mov     si, [gapst]
        call    linestart
        jcxz    .settop
.back:  mov     si, ax
        dec     si
        call    linestart
        loop    .back
.settop:
        mov     [top], ax
        mov     byte [draw], D_ALL
.across:
        mov     si, [gapst]                ; the column in view?
        call    column
        mov     [col], ax
        cmp     byte [vert], 0
        jne     .want
        mov     [wantcol], ax
.want:  mov     bx, [leftcol]
        cmp     ax, bx
        jb      .shift
        add     bx, [cols]
        dec     bx
        cmp     ax, bx
        jb      .draw
        or      bx, bx
.shift: mov     bx, [cols]
        shr     bx, 1
        sub     ax, bx
        jae     .left
        xor     ax, ax
.left:  and     ax, ~7
        mov     [leftcol], ax
        mov     byte [draw], D_ALL
.draw:  mov     al, [draw]
        mov     byte [draw], D_NONE
        mov     dx, [curline]
        sub     dx, [topline]           ; the cursor's row
        cmp     al, D_LINE
        je      .line
        cmp     al, D_NEWLINE
        je      .newline
        cmp     al, D_JOIN
        je      .join
        cmp     al, D_CUT
        je      .cut
        cmp     al, D_BELOW
        je      .below
        cmp     al, D_ALL
        je      .all
        jmp     .cursor
.line:  push    dx
        mov     si, [gapst]
        call    linestart
        mov     si, ax
        call    drawline
        pop     dx
        jmp     .cursor
.newline:
        push    dx
        mov     ch, dl                  ; the rows from the cursor's down one
        mov     dh, [nrows]
        dec     dh
        mov     ah, 7
        call    scroll
        pop     dx
        push    dx
        dec     dx
        call    rowstart
        call    drawline
        inc     dx
        call    drawline
        pop     dx
        jmp     .cursor
.join:  push    dx
        mov     ch, dl                  ; the rows below the cursor's up one
        inc     ch
        mov     dh, [nrows]
        dec     dh
        mov     ah, 6
        call    scroll
        pop     dx
        push    dx
        mov     si, [gapst]
        call    linestart
        mov     si, ax
        call    drawline
        jmp     short .last
.cut:   push    dx
        mov     ch, dl                  ; the rows from the cursor's up one
        mov     dh, [nrows]
        dec     dh
        mov     ah, 6
        call    scroll
.last:  mov     dx, [nrows]             ; and what comes in at the bottom
        dec     dx
        call    rowstart
        call    drawline
        pop     dx
        jmp     short .cursor
.below: push    dx
        mov     dx, [fromrow]
        call    rowstart
        call    drawfrom
        pop     dx
        jmp     short .cursor
.all:   push    dx
        xor     dx, dx
        mov     si, [top]
        call    drawfrom
        pop     dx
.cursor:
        mov     dh, dl
        inc     dh
        mov     dl, [col]
        sub     dl, [leftcol]
        jmp     setcursor

; ---- small things --------------------------------------------------------

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 32
.ret:   ret

; Text SI to DI, without its 0
copystr:                                ; (ES is the text's: no STOSB)
        lodsb
        or      al, al
        jz      .ret
        mov     [di], al
        inc     di
        jmp     copystr
.ret:   ret

; AX in decimal to DI
utoa:   push    bx
        push    cx
        push    dx
        mov     bx, 10
        xor     cx, cx
.div:   xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .div
.put:   pop     ax
        add     al, '0'
        mov     [di], al
        inc     di
        loop    .put
        pop     dx
        pop     cx
        pop     bx
        ret


m_memory:   db 'Not enough memory', 13, 10, '$'
m_large:    db 'The file is larger than 64 KB', 13, 10, '$'
m_title:    db 'LionsDOS Edit', 0
m_nobuffer: db 'New Buffer', 0
m_modified: db 'Modified', 0
m_new:      db 'New File', 0
m_cannot:   db 'Cannot read the file', 0
m_read:     db 'Read ', 0
m_wrote:    db 'Wrote ', 0
m_line:     db ' line', 0
m_lines:    db ' lines', 0
m_werror:   db 'Error writing the file', 0
m_noroom:   db 'Not enough room on the disk: not written', 0
m_full:     db 'The text is full (64 KB)', 0
m_cutfull:  db 'The cut buffer is full', 0
m_search:   db 'Search ', 0
m_colon:    db ': ', 0
m_wrapped:  db 'Search Wrapped', 0
m_notfound: db '" not found', 0
m_writename: db 'File Name to Write: ', 0
m_savemod:  db 'Save modified buffer? (Y)es, (N)o, ^C cancels ', 0
m_cancelled: db 'Cancelled', 0
m_anykey:   db 'Press any key to go back to the text ', 0
m_line_at:  db 'line ', 0
m_col_at:   db ', col ', 0
m_char_at:  db ', char ', 0
m_open:     db ' (', 0
m_close:    db '%)', 0
m_lbr:      db '[ ', 0
m_rbr:      db ' ]', 0
m_empty:    db 0
keys1:  db '^GHelp', 0, '^OWrite Out', 0, '^WWhere Is', 0, '^KCut', 0
        db '^CLocation', 0, '^YPrev Page', 0, 0
keys2:  db '^XExit', 0, '^ALine Start', 0, '^ELine End', 0, '^UPaste', 0
        db '^DDelete', 0, '^VNext Page', 0, 0
helptext:
        db 'LionsDOS Edit, a small editor in the manner of nano.', 0
        db 0
        db 'Arrows, Home, End, PgUp and PgDn move, as do ^P ^N ^B ^F; Ctrl+Home', 0
        db 'and Ctrl+End go to the start and the end. Typing puts it in at the cursor.', 0
        db 0
        db '  ^G  F1   this help              ^O  F3   write the file', 0
        db '  ^X  F2   leave                  ^W  F6   search', 0
        db '  ^K  F9   cut the line           ^U  F10  paste what was cut', 0
        db '  ^A  Home start of the line      ^E  End  end of the line', 0
        db '  ^Y  PgUp a page up              ^V  PgDn a page down', 0
        db '  ^D  Del  delete a character     ^C       where the cursor is', 0
        db 0
        db 'Lines cut one after another are collected; ^U puts them all back,', 0
        db 'as often as wanted. Files of up to 64 KB; lines end in CR LF.', 0
        db 0xFF

        align   2
bss:
        absolute bss
gapst:           resw 1                  ; the gap: [gapst, gapend) in the text segment
gapend:           resw 1
textseg:        resw 1
saveseg:        resw 1
cutseg:         resw 1
cutsize:        resw 1
cutlen:         resw 1
top:            resw 1                  ; where the first row's line starts
topline:        resw 1                  ; its number
curline:        resw 1
col:            resw 1
wantcol:        resw 1                  ; for up and down
leftcol:        resw 1
fromrow:        resw 1
nrows:          resw 1                  ; rows of text
rows:           resw 1
cols:           resw 1
screenw:        resw 1                  ; words on the screen
vseg:           resw 1
vbase:          resw 1
oldcursor:      resw 1
handle:         resw 1
loadmsg:        resw 1
pr_text:        resw 1
pr_buf:         resw 1
pr_max:         resw 1
page:           resb 1
draw:           resb 1
vert:           resb 1
modified:       resb 1
shown:          resb 1
cutting:        resb 1
lastcut:        resb 1
past:           resb 1
fname:          resb NAMELEN + 1
oldname:        resb NAMELEN + 1
findbuf:        resb FINDLEN + 1
inbuf:          resb FINDLEN + 1
msgbuf:         resb 100
                alignb 2
linebuf:        resw 132
outbuf:         resb 1026
                resb 512
stack_top:
bss_end:
