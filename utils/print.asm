; SPDX-License-Identifier: GPL-3.0-only
; PRINT: text files to the printer while DOS goes on with other work.
;
;   PRINT [/D:device] [/B:size] [/U:ticks1] [/M:ticks2] [/S:ticks3]
;         [/Q:qsize] [/T] [[drive:][path]filename[ ...]] [/C] [/P]
;
; As MS-DOS 5's: the queue (/Q, 4-32 files, 10 if not given) holds full
; names, 64 bytes each; INT 2Fh AX=0100h-0105h as MS-DOS's (installed?,
; submit, cancel, cancel all, status, status done), so other programs can
; print with it too. Text as it is, tabs to every 8th column, up to a ^Z;
; a form feed after each file; a file stopped while printing ends with a
; note on the paper. /C and /P count for the name before them as well.
;
; Printing is done in turns: every /S ticks (8) for at most /M ticks (2),
; when DOS is not busy and the BIOS is not at a disk, and while DOS waits
; for a key (INT 28h). A byte goes out only when the device says it is
; ready (IOCTL 4407h), so a busy printer never holds up the program in front.
; /U (1) is taken and not used. 10 seconds without the printer taking a
; byte: "Errors on list device".
;
; In memory: the code, the queue, the buffer (/B, 512 bytes) and a stack.
; Installing, the program runs on from a copy 64 KB higher, and the part that
; stays is copied down to PSP:60h with the queue and the buffer after it.
        cpu     8086
        org     0x100

ENTRY   equ     64                      ; bytes of a name in the queue

        section .text
start:  jmp     main

; ---- resident: copied down to PSP:60h -----------------------------------
        section res align=16 follows=.text vstart=0x60
IMAGE   equ     section.res.start

sig:    db      'LPR1'
qmax:   db      10
bufsize: dw     512
mticks: db      2
sticks: db      8
uticks: db      1
count:  db      1                       ; ticks until the next turn
busy:   db      0
in13:   db      0
frozen: db      0                       ; status shown: the queue stays
errors: dw      0
devh:   dw      0
fileh:  dw      0
open:   db      0                       ; fileh: the first file of the queue
closing: db     0                       ; fileh: to be closed, its file is gone
started: db     0                       ; the first file has begun
col:    db      0
spaces: db      0                       ; of a tab, still to come
held:   db      0                       ; hold: the next byte, not yet out
hold:   db      0
bufpos: dw      0
buflen: dw      0
noteptr: dw     0                       ; the rest of a note, 0: none
lastgood: dw    0                       ; tick of the last byte taken
deadline: dw    0
queue:  dw      0                       ; ENTRY bytes each, qmax + 1 (0: end)
qend:   dw      0
dbuf:   dw      0
stacktop: dw    0
ourpsp: dw      0
indosp: dd      0
sdaptr: dd      0
sdalen: dw      0
oldss:  dw      0
oldsp:  dw      0
oldpsp: dw      0
old08:  dd      0
old13:  dd      0
old28:  dd      0
old2f:  dd      0
o23:    dd      0
o24:    dd      0

new13:  inc     byte [cs:in13]          ; the disk BIOS is never interrupted
        pushf
        call    far [cs:old13]
        pushf
        dec     byte [cs:in13]
        popf
        retf    2

new08:  pushf
        call    far [cs:old08]
        dec     byte [cs:count]
        jnz     .out
        push    ax
        mov     al, [cs:sticks]
        mov     [cs:count], al
        mov     al, 0                   ; DOS must not be busy at all
        call    turn
        pop     ax
.out:   iret

new28:  pushf
        call    far [cs:old28]
        push    ax
        mov     al, 1                   ; DOS waits for a key: may be in it
        call    turn
        pop     ax
        iret

; A turn, if DOS is free enough (InDOS at most AL), on our own stack
turn:   cli
        cmp     byte [cs:busy], 0
        jne     .ret
        cmp     byte [cs:in13], 0
        jne     .ret
        push    ds
        push    bx
        lds     bx, [cs:indosp]
        cmp     byte [bx - 1], 0        ; a critical error under way
        jne     .no
        cmp     [bx], al
        ja      .no
        pop     bx
        pop     ds
        mov     byte [cs:busy], 1
        mov     [cs:oldss], ss
        mov     [cs:oldsp], sp
        push    cs
        pop     ss
        mov     sp, [cs:stacktop]
        sti
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        push    cs
        pop     ds
        push    cs
        pop     es
        cld
        call    work
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        cli
        mov     ss, [cs:oldss]
        mov     sp, [cs:oldsp]
        mov     byte [cs:busy], 0
.ret:   ret
.no:    pop     bx
        pop     ds
        ret

i23:    iret                            ; Ctrl-C: go on
i24:    mov     al, 3                   ; critical error: fail the call
        iret

; ---- printing ---------------------------------------------------------------
work:   cmp     byte [frozen], 0
        jne     .ret
        cmp     byte [closing], 0
        jne     .go
        cmp     word [noteptr], 0
        jne     .go
        mov     si, [queue]
        cmp     byte [si], 0
        jne     .go
.ret:   ret
.go:    push    ds                      ; DOS's state, to give it back as it was
        lds     si, [sdaptr]
        mov     di, sdasave
        mov     cx, [cs:sdalen]
        rep     movsb
        pop     ds
        mov     ah, 0x51
        int     0x21
        mov     [oldpsp], bx
        xor     ax, ax
        mov     es, ax
        cli
        mov     ax, i23
        xchg    ax, [es:0x23 * 4]
        mov     [o23], ax
        mov     ax, cs
        xchg    ax, [es:0x23 * 4 + 2]
        mov     [o23 + 2], ax
        mov     ax, i24
        xchg    ax, [es:0x24 * 4]
        mov     [o24], ax
        mov     ax, cs
        xchg    ax, [es:0x24 * 4 + 2]
        mov     [o24 + 2], ax
        sti
        push    cs
        pop     es
        mov     bx, [ourpsp]
        mov     ah, 0x50
        int     0x21
        call    now
        add     al, [mticks]
        adc     ah, 0
        mov     [deadline], ax

.loop:  cmp     byte [closing], 0
        je      .byte
        mov     byte [closing], 0
        mov     bx, [fileh]
        mov     ah, 0x3E
        int     0x21
.byte:  call    peek
        jc      .done
        mov     bx, [devh]
        mov     ax, 0x4407
        int     0x21
        jc      .fault
        or      al, al
        jz      .notready
        mov     ah, 0x40
        mov     cx, 1
        mov     dx, hold
        int     0x21
        jc      .fault
        or      ax, ax
        jz      .fault
        mov     byte [held], 0
        call    now
        mov     [lastgood], ax
        mov     word [errors], 0
        sub     ax, [deadline]
        jns     .done
        jmp     .loop
.notready:
        call    now
        sub     ax, [lastgood]
        cmp     ax, 182                 ; 10 seconds
        jb      .done
.fault: mov     word [errors], 1
.done:  mov     bx, [oldpsp]
        mov     ah, 0x50
        int     0x21
        xor     ax, ax
        mov     es, ax
        cli
        mov     ax, [o23]
        mov     [es:0x23 * 4], ax
        mov     ax, [o23 + 2]
        mov     [es:0x23 * 4 + 2], ax
        mov     ax, [o24]
        mov     [es:0x24 * 4], ax
        mov     ax, [o24 + 2]
        mov     [es:0x24 * 4 + 2], ax
        sti
        les     di, [sdaptr]
        mov     si, sdasave
        mov     cx, [sdalen]
        rep     movsb
        push    cs
        pop     es
        ret

now:    push    ds                      ; AX = the BIOS tick count
        xor     ax, ax
        mov     ds, ax
        mov     ax, [0x46C]
        pop     ds
        ret

; AL = the next byte for the device (held until it is out); carry: none now
peek:   cmp     byte [held], 0
        je      .new
        mov     al, [hold]
        clc
        ret
.new:   mov     si, [noteptr]
        or      si, si
        jz      .file
        lodsb
        or      al, al
        jnz     .note
        mov     word [noteptr], 0
        jmp     .file
.note:  mov     [noteptr], si
        jmp     .hold
.file:  cmp     byte [spaces], 0
        je      .read
        dec     byte [spaces]
        mov     al, ' '
        inc     byte [col]
        jmp     .hold
.read:  mov     si, [queue]
        cmp     byte [si], 0
        je      .none
        cmp     byte [open], 0
        jne     .opened
        mov     dx, si
        mov     ax, 0x3D00
        int     0x21
        jc      .gone
        mov     [fileh], ax
        xor     ax, ax
        mov     [bufpos], ax
        mov     [buflen], ax
        mov     [col], al
        mov     [started], al
        inc     byte [open]
.opened:
        mov     si, [bufpos]
        cmp     si, [buflen]
        jb      .have
        mov     bx, [fileh]
        mov     cx, [bufsize]
        mov     dx, [dbuf]
        mov     ah, 0x3F
        int     0x21
        jc      .end
        or      ax, ax
        jz      .end
        mov     [buflen], ax
        xor     si, si
.have:  mov     bx, [dbuf]
        mov     al, [bx + si]
        inc     si
        mov     [bufpos], si
        mov     byte [started], 1
        cmp     al, 0x1A
        je      .end
        cmp     al, 9
        je      .tab
        cmp     al, 13
        je      .cr
        cmp     al, 8
        je      .bs
        cmp     al, ' '
        jb      .hold
        inc     byte [col]
        jmp     .hold
.cr:    mov     byte [col], 0
        jmp     .hold
.bs:    cmp     byte [col], 0
        je      .hold
        dec     byte [col]
        jmp     .hold
.tab:   mov     al, [col]
        not     al
        and     al, 7                   ; to the next 8th column
        mov     [spaces], al
        inc     byte [col]
        mov     al, ' '
        jmp     .hold
.end:   mov     bx, [fileh]             ; done: the next one, after a form feed
        mov     ah, 0x3E
        int     0x21
        mov     byte [open], 0
        call    drop
        mov     word [noteptr], n_ff
        jmp     .new
.gone:  call    drop                    ; cannot be read: left out
        jmp     .new
.hold:  mov     [hold], al
        mov     byte [held], 1
        clc
        ret
.none:  stc
        ret

; The first file leaves the queue
drop:   mov     di, [queue]
; The file at DI leaves the queue, DI is the next one now
remove: push    di
        lea     si, [di + ENTRY]
        mov     cx, [qend]
        sub     cx, si
        rep     movsb
        pop     di
        cmp     di, [queue]
        jne     .ret
        mov     byte [started], 0
.ret:   ret

; The first file stops where it is
stopfirst:
        cmp     byte [open], 0
        je      .ret
        mov     byte [open], 0
        mov     byte [closing], 1
        mov     byte [held], 0
        mov     byte [spaces], 0
.ret:   ret

; ---- INT 2Fh AH=01h ---------------------------------------------------------
new2f:  cmp     ah, 1
        je      .ours
        jmp     far [cs:old2f]
.ours:  or      al, al
        jnz     .call
        mov     al, 0xFF
        iret
.call:  cmp     al, 4
        jne     .other
        mov     byte [cs:frozen], 1     ; 04: the queue, DX = errors
        mov     dx, [cs:errors]
        push    cs
        pop     ds
        mov     si, [cs:queue]
        xor     ax, ax
        jmp     short .flags
.other: cmp     al, 5
        jne     .more
        mov     byte [cs:frozen], 0
        xor     ax, ax
.flags: clc
        jmp     short setcf
.more:  push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        inc     byte [cs:busy]
        cld
        push    cs
        pop     es
        cmp     al, 1
        je      submit
        cmp     al, 2
        je      cancel
        cmp     al, 3
        je      cancelall
        mov     ax, 1
        stc
done2f: dec     byte [cs:busy]
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
setcf:  push    bp                      ; CF into the caller's flags: IF
        mov     bp, sp                  ; and the rest stay as they were
        jc      .set
        and     byte [bp + 6], 0xFE
        pop     bp
        iret
.set:   or      byte [bp + 6], 1
        pop     bp
        iret

; 01: DS:DX = level 0, the name's address
submit: mov     si, dx
        lds     si, [si + 1]
        call    fullname
        jc      done2f
        push    cs
        pop     ds
        mov     dx, name
        mov     ax, 0x3D00              ; there, and a file?
        int     0x21
        jc      done2f
        mov     bx, ax
        mov     ah, 0x3E
        int     0x21
        mov     di, [queue]
        cmp     byte [di], 0
        jne     .slot
        call    now                     ; (the printer's 10 seconds begin)
        mov     [lastgood], ax
.slot:  mov     cl, [qmax]
        mov     ch, 0
.find:  cmp     byte [di], 0
        je      .put
        add     di, ENTRY
        loop    .find
        mov     ax, 8                   ; full
        stc
        jmp     done2f
.put:   mov     si, name
        mov     cx, ENTRY
        rep     movsb
        xor     ax, ax
        jmp     done2f

; 02: the files that fit DS:DX leave the queue
cancel: mov     si, dx
        call    fullname
        jc      done2f
        push    cs
        pop     ds
        xor     dx, dx                  ; how many
        mov     di, [queue]
.each:  cmp     byte [di], 0
        je      .end
        push    di
        mov     si, di
        mov     di, name
        call    glob
        pop     di
        jne     .next
        inc     dx
        cmp     di, [queue]
        jne     .out
        cmp     byte [started], 0
        je      .first
        push    di
        mov     si, n_file
        mov     di, note
        call    cat
        pop     si
        push    si
        call    cat
        mov     si, n_canceled
        call    cat
        pop     di
        mov     word [noteptr], note
.first: call    stopfirst
.out:   call    remove
        jmp     .each
.next:  add     di, ENTRY
        jmp     .each
.end:   xor     ax, ax
        or      dx, dx
        jnz     .ok
        mov     ax, 2
        stc
.ok:    jmp     done2f

; 03: all of them
cancelall:
        mov     si, [cs:queue]
        cmp     byte [cs:si], 0
        je      .clear
        push    cs
        pop     ds
        cmp     byte [started], 0
        je      .first
        mov     word [noteptr], n_all
.first: call    stopfirst
.clear: mov     di, [cs:queue]
        mov     cx, [cs:qend]
        sub     cx, di
        xor     al, al
        rep     stosb
        mov     [cs:started], al
        xor     ax, ax
        jmp     done2f

; DS:SI = a name: its full form to "name"; carry and AX if it cannot be
fullname:
        mov     di, name
        mov     ah, 0x60
        int     0x21
        jc      .ret
        push    cs
        pop     ds
        mov     di, name
        mov     cx, ENTRY
        xor     al, al
        repne   scasb
        je      .ret                    ; carry clear: it fits
        mov     ax, 3
        stc
.ret:   ret

; SI = name, DI = pattern (with ? and *): ZF if it fits
glob:   mov     al, [di]
        mov     ah, [si]
        cmp     al, '*'
        je      .star
        cmp     al, '?'
        jne     .same
        call    .part                   ; ? fits one character, or none at a
        je      .skip                   ; part's end
        inc     si
.skip:  inc     di
        jmp     glob
.same:  cmp     al, ah
        jne     .ret
        inc     si
        inc     di
        or      al, al
        jnz     glob
.ret:   ret
.star:  inc     di
.try:   push    si
        push    di
        call    glob
        pop     di
        pop     si
        je      .ret
        mov     ah, [si]
        call    .part
        je      .no
        inc     si
        jmp     .try
.no:    or      sp, sp                  ; (ZF clear)
        ret
.part:  or      ah, ah                  ; AH: the end of a name's part?
        je      .pret
        cmp     ah, '.'
        je      .pret
        cmp     ah, '\'
.pret:  ret

cat:    lodsb                           ; SI to DI, up to 0 (that too)
        stosb
        or      al, al
        jnz     cat
        dec     di
        ret

n_ff:   db      12, 0
n_all:  db      13, 10, 10, 'All files canceled by operator', 13, 12, 7, 0
n_file: db      13, 10, 10, 'File ', 0
n_canceled: db  ' canceled by operator', 13, 12, 7, 0

name:   times 128 db 0
note:   times 100 db 0
sdasave: times 48 db 0
RESEND:                                 ; then the queue, the buffer, a stack

; ---- the rest goes away -------------------------------------------------
        section tool follows=res

main:   cld
        mov     di, bss_start
        mov     cx, bss_end - bss_start
        xor     al, al
        rep     stosb
        mov     word [o_buf], 512
        mov     byte [o_qmax], 10
        mov     byte [o_m], 2
        mov     byte [o_s], 8
        mov     byte [o_u], 1
        call    tokens
        mov     ax, 0x0100              ; there already?
        int     0x2F
        cmp     al, 0xFF
        jne     .check
        mov     byte [there], 1
.check: call    check
        cmp     byte [there], 0
        jne     actions
        jmp     install

; ---- the command line ---------------------------------------------------------

; The command line into tokens: switches (/x...) and names, each with a 0
tokens: mov     si, 0x81
        mov     di, toks
        mov     bx, tlist
.skip:  lodsb
        cmp     al, ' '
        je      .skip
        cmp     al, 9
        je      .skip
        cmp     al, 13
        je      .end
        cmp     bx, tlist + 2 * 64
        jae     .end
        mov     [bx], di
        inc     bx
        inc     bx
.char:  stosb
        lodsb
        cmp     al, '/'
        je      .next
        cmp     al, ' '
        je      .next
        cmp     al, 9
        je      .next
        cmp     al, 13
        jne     .char
.next:  dec     si
        mov     byte [di], 0
        inc     di
        jmp     .skip
.end:   mov     word [bx], 0
        ret

; Every switch right before anything is done
check:  mov     bx, tlist
.each:  mov     si, [bx]
        or      si, si
        jz      .ret
        cmp     byte [si], '/'
        jne     .next
        mov     al, [si + 1]
        call    upper
        cmp     al, '?'
        je      help
        mov     di, plain
        call    .in
        je      .plain
        cmp     byte [there], 0
        jne     .bad
        mov     di, seen                ; twice: not taken
        call    .in
        je      .bad
        mov     di, seen
.seen:  cmp     byte [di], 0
        je      .add
        inc     di
        jmp     .seen
.add:   mov     [di], al
        cmp     al, 'D'
        je      .device
        mov     di, valued
        mov     cx, 5
.find:  cmp     al, [di]
        je      .value
        add     di, 6
        loop    .find
.bad:   mov     dx, m_switch
        jmp     tokfail
.plain: cmp     byte [si + 2], 0        ; /T, or /T:anything
        je      .next
        cmp     byte [si + 2], ':'
        jne     .bad
.next:  inc     bx
        inc     bx
        jmp     .each
.ret:   ret
.device:
        cmp     byte [si + 2], ':'
        jne     .bad
        cmp     byte [si + 3], 0
        je      .format
        lea     ax, [si + 3]
        mov     [device], ax
        jmp     .next
.format:
        mov     dx, m_format
        jmp     tokfail
.value: cmp     byte [si + 2], 0        ; /Q alone: as it was
        je      .next
        cmp     byte [si + 2], ':'
        jne     .bad
        push    si
        add     si, 3
        xor     ax, ax
        cmp     byte [si], 0
        je      .notnum
.digit: mov     cl, [si]
        or      cl, cl
        jz      .number
        sub     cl, '0'
        cmp     cl, 9
        ja      .notnum
        mov     dx, 10
        mul     dx
        jc      .large
        add     al, cl
        adc     ah, 0
        jc      .large
        inc     si
        jmp     .digit
.large: mov     ax, 0xFFFF
.number:
        pop     si
        cmp     ax, [di + 2]
        jb      .range
        cmp     ax, [di + 4]
        ja      .range
        push    bx
        mov     bl, [di + 1]            ; where it goes
        mov     bh, 0
        mov     [bx + opts], ax
        pop     bx
        jmp     .next
.notnum:
        pop     si
        jmp     .format
.range: mov     dx, m_range
        jmp     tokfail
.in:    cmp     byte [di], 0            ; AL in the list at DI? ZF if so
        je      .notin
        cmp     al, [di]
        je      .inret
        inc     di
        jmp     .in
.notin: or      di, di
.inret: ret

plain:  db      'TCP', 0
; the letter, where it goes (from opts), the smallest, the largest
valued: db      'B', o_buf - opts
        dw      512, 16384
        db      'U', o_u - opts
        dw      1, 255
        db      'M', o_m - opts
        dw      1, 255
        db      'S', o_s - opts
        dw      1, 255
        db      'Q', o_qmax - opts
        dw      4, 32

; DX = the message, SI = the token, BX its place in the list: to standard
; error, and the end
tokfail:
        push    si
        mov     si, dx
        call    eputs
        cmp     bx, tlist               ; the first: with the blank before it
        jne     .tok
        mov     si, m_blank
        call    eputs
.tok:   pop     si
        call    eputs
        mov     si, m_crlf
        call    eputs
        mov     ax, 0x4C01
        int     0x21

help:   mov     si, m_help
        call    puts
        mov     ax, 0x4C00
        int     0x21

; ---- installing -----------------------------------------------------------------
install:
        cmp     word [device], 0
        jne     .named
        mov     si, m_ask               ; "Name of list device [PRN]: "
        call    puts
        mov     byte [answer], 60
        mov     dx, answer
        mov     ah, 0x0A
        int     0x21
        mov     si, m_crlf
        call    puts
        mov     si, answer + 2
        call    .blanks
        mov     [device], si
        mov     di, si
.end:   mov     al, [di]
        cmp     al, 13
        je      .ended
        cmp     al, ' '
        je      .ended
        cmp     al, 9
        je      .ended
        inc     di
        jmp     .end
.ended: mov     byte [di], 0
        cmp     di, si
        jne     .named
        mov     word [device], m_prn
.named: mov     si, [device]            ; "LPT1:" is LPT1
.colon: lodsb
        or      al, al
        jnz     .colon
        cmp     byte [si - 2], ':'
        jne     .open
        mov     byte [si - 2], 0
.open:  mov     dx, [device]
        mov     ax, 0x3D01
        int     0x21
        jc      .nodev
        mov     bx, ax
        mov     [dev], ax
        mov     ax, 0x4400
        int     0x21
        test    dl, 0x80
        jz      .nodev
        mov     dh, 0                   ; raw: bytes as they are
        or      dl, 0x20
        mov     ax, 0x4401
        int     0x21
        jmp     .high
.nodev: mov     si, m_nodev
        call    eputs
        mov     ax, 0x4C01
        int     0x21
.blanks:
        cmp     byte [si], ' '
        je      .blank
        cmp     byte [si], 9
        jne     .bret
.blank: inc     si
        jmp     .blanks
.bret:  ret

.high:  mov     ax, cs                  ; run on from a copy 64 KB higher
        mov     [rseg], ax
        add     ax, 0x1000
        mov     bx, bss_end + 15
        mov     cl, 4
        shr     bx, cl
        add     bx, ax
        cmp     bx, [2]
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
        mov     ax, .copied
        push    ax
        retf
.copied:
        push    cs
        pop     ds
        mov     es, [rseg]
        mov     si, IMAGE               ; ours to PSP:60h
        mov     di, 0x60
        mov     cx, RESEND - 0x60
        rep     movsb
        mov     ax, [rseg]
        mov     [es:ourpsp], ax
        mov     ax, [dev]
        mov     [es:devh], ax
        mov     al, [o_qmax]
        mov     [es:qmax], al
        mov     ah, ENTRY
        mul     ah
        add     ax, ENTRY + RESEND
        mov     word [es:queue], RESEND
        mov     [es:qend], ax
        mov     [es:dbuf], ax
        add     ax, [o_buf]
        add     ax, 256
        mov     [es:stacktop], ax
        mov     [size], ax
        mov     ax, [o_buf]
        mov     [es:bufsize], ax
        mov     al, [o_m]
        mov     [es:mticks], al
        mov     al, [o_s]
        mov     [es:sticks], al
        mov     al, [o_u]
        mov     [es:uticks], al
        mov     di, RESEND              ; an empty queue
        mov     cx, [size]
        sub     cx, di
        xor     al, al
        rep     stosb
        mov     ah, 0x34                ; where DOS says it is busy
        int     0x21
        mov     ds, [rseg]
        mov     [indosp], bx
        mov     [indosp + 2], es
        push    ds
        mov     ax, 0x5D06              ; what to keep of DOS's state
        int     0x21
        mov     ax, ds
        pop     ds
        jc      .nosda
        mov     [sdaptr], si
        mov     [sdaptr + 2], ax
        cmp     dx, 48
        jbe     .sdalen
        mov     dx, 48
.sdalen:
        mov     [sdalen], dx
.nosda: mov     si, hooks
.hook:  mov     al, [cs:si]
        or      al, al
        jz      .hooked
        mov     ah, 0x35
        int     0x21
        mov     di, [cs:si + 1]
        mov     [di], bx
        mov     [di + 2], es
        mov     dx, [cs:si + 3]
        mov     ah, 0x25
        int     0x21
        add     si, 5
        jmp     .hook
.hooked:
        push    cs
        pop     ds
        push    cs
        pop     es
        mov     byte [mine], 1
        mov     si, m_installed
        call    puts
        jmp     actions

hooks:  db      0x13
        dw      old13, new13
        db      0x28
        dw      old28, new28
        db      0x2F
        dw      old2f, new2f
        db      0x08
        dw      old08, new08
        db      0

stay:   mov     es, [rseg]
        mov     es, [es:0x2C]
        mov     ah, 0x49
        int     0x21
        mov     dx, [size]
        add     dx, 15
        mov     cl, 4
        shr     dx, cl
        mov     ax, 0x3100
        int     0x21

; ---- what the command line asks for ---------------------------------------------
actions:
        mov     byte [mode], 'P'
        mov     bx, tlist
.each:  mov     si, [bx]
        or      si, si
        jz      .status
        inc     bx
        inc     bx
        cmp     byte [si], '/'
        jne     .name
        mov     al, [si + 1]
        call    upper
        cmp     al, 'T'
        jne     .mode
        mov     ax, 0x0103
        int     0x2F
        jmp     .each
.mode:  cmp     al, 'C'
        je      .set
        cmp     al, 'P'
        jne     .each
.set:   mov     [mode], al
        jmp     .each
.name:  mov     al, [mode]              ; a /C or /P right after counts too
        mov     di, [bx]
        or      di, di
        jz      .this
        cmp     byte [di], '/'
        jne     .this
        mov     ah, [di + 1]
        and     ah, 0xDF
        cmp     ah, 'C'
        je      .after
        cmp     ah, 'P'
        jne     .this
.after: mov     al, ah
.this:  push    bx
        cmp     al, 'C'
        je      .cancel
        cmp     byte [full], 0
        jne     .done
        call    addfiles
        jmp     .done
.cancel:
        call    cancelfile
.done:  pop     bx
        jmp     .each
.status:
        call    status
        cmp     byte [mine], 0
        jne     stay
        mov     ax, 0x4C00
        int     0x21

; SI = a name, perhaps with * and ?: each file to the queue
addfiles:
        mov     [arg], si
        mov     di, path
        mov     ah, 0x60
        int     0x21
        jnc     .full
        mov     si, m_drive
        jmp     eputsnl
.full:  mov     dx, dta
        mov     ah, 0x1A
        int     0x21
        mov     dx, [arg]               ; a device: no
        mov     ax, 0x3D00
        int     0x21
        jc      .find
        mov     bx, ax
        mov     ax, 0x4400
        int     0x21
        mov     ah, 0x3E
        int     0x21
        test    dl, 0x80
        jz      .find
        mov     si, m_access
        jmp     eputsnl
.find:  mov     dx, [arg]
        xor     cx, cx
        mov     ah, 0x4E
        int     0x21
        jc      .none
        mov     di, path                ; after the last \ goes each name
.last:  mov     si, di
.scan:  lodsb
        or      al, al
        jz      .each
        cmp     al, '\'
        jne     .scan
        mov     di, si
        jmp     .last
.each:  push    di
        mov     si, dta + 0x1E
        call    tcat
        mov     word [packet + 1], path
        mov     [packet + 3], ds
        mov     dx, packet
        mov     ax, 0x0101
        int     0x2F
        pop     di
        jnc     .next
        cmp     ax, 8
        jne     .other
        mov     byte [full], 1
        mov     si, m_full
        jmp     puts
.other: cmp     ax, 5
        je      .denied
        mov     si, m_notfound
        jmp     .say
.next:  mov     ah, 0x4F
        int     0x21
        jnc     .each
        ret
.none:  mov     si, path                ; "X:\" or "DIR\"?
.end:   lodsb
        or      al, al
        jnz     .end
        cmp     byte [si - 2], '\'
        jne     .notfound
        cmp     byte [si - 3], ':'      ; "X:\": no, "DIR\": not there
        je      .denied
        mov     si, m_nopath
        jmp     .say
.denied:
        mov     si, m_access
        call    eputs
        mov     si, m_dash2
        jmp     .say
.notfound:
        mov     si, m_notfound
.say:   call    eputs
        mov     si, path
        jmp     eputsnl

; SI = a name: out of the queue
cancelfile:
        mov     di, path
        mov     ah, 0x60
        int     0x21
        jnc     .full
        mov     si, m_drive
        jmp     eputsnl
.full:  push    ds                      ; nothing there: nothing to say
        mov     ax, 0x0104
        int     0x2F
        mov     al, [si]
        pop     ds
        push    ax
        mov     ax, 0x0105
        int     0x2F
        pop     ax
        or      al, al
        jz      .ret
        mov     dx, path
        mov     ax, 0x0102
        int     0x2F
        jnc     .ret
        mov     si, m_notin
        call    puts
        mov     si, path
        call    puts
        mov     si, m_crlf
        jmp     puts
.ret:   ret

; What is in the queue
status: mov     ax, 0x0104
        int     0x2F
        push    cs
        pop     es
        mov     di, list                ; (a copy: DS is PRINT's)
        mov     cx, 33 * ENTRY / 2
        rep     movsw
        push    cs
        pop     ds
        push    dx
        mov     ax, 0x0105
        int     0x2F
        pop     dx
        or      dx, dx
        jz      .list
        mov     si, m_offline
        call    puts
.list:  mov     si, list
        cmp     byte [si], 0
        jne     .first
        mov     si, m_empty
        jmp     puts
.first: push    si
        mov     si, m_lines
        call    puts
        pop     si
        mov     dx, m_now
.line:  push    si
        mov     si, m_indent
        call    puts
        pop     si
        push    si
        call    puts
        mov     si, dx
        call    puts
        pop     si
        add     si, ENTRY
        mov     dx, m_queued
        cmp     byte [si], 0
        jne     .line
        ret

; ---- small things -------------------------------------------------------------
upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 'a' - 'A'
.ret:   ret

tcat:   lodsb
        stosb
        or      al, al
        jnz     tcat
        ret

eputsnl:
        call    eputs
        mov     si, m_crlf
eputs:  mov     cx, 2                   ; SI to 0 to standard error
        jmp     short write
puts:   mov     cx, 1                   ; to standard output
write:  push    bx
        push    dx
        mov     bx, cx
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
        pop     bx
        ret

m_installed:    db      'Resident part of PRINT installed', 13, 10, 0
m_ask:          db      'Name of list device [PRN]: ', 0
m_prn:          db      'PRN', 0
m_nodev:        db      'List output is not assigned to a device', 13, 10, 0
m_nomem:        db      'Insufficient memory', 13, 10, 0
m_switch:       db      'Invalid switch - ', 0
m_format:       db      'Parameter format not correct - ', 0
m_range:        db      'Parameter value not in allowed range - ', 0
m_blank:        db      ' ', 0
m_drive:        db      'Invalid drive specification', 0
m_notfound:     db      'File not found - ', 0
m_nopath:       db      'Path not found - ', 0
m_access:       db      'Access denied', 0
m_dash2:        db      '  - ', 0
m_full:         db      'PRINT queue is full', 13, 10, 0
m_notin:        db      'File not in PRINT queue - ', 0
m_empty:        db      'PRINT queue is empty', 13, 10, 0
m_offline:      db      'Errors on list device indicate that it', 13, 10
                db      'may be off-line. Please check it.', 13, 10, 0
m_lines:        db      13, 10, 10, 0
m_indent:       db      '  ', 0
m_now:          db      ' is currently being printed', 13, 10, 0
m_queued:       db      ' is in queue', 13, 10, 0
m_crlf:         db      13, 10, 0
m_help: db      'Prints text files while other work goes on.', 13, 10, 13, 10
        db      'PRINT [/D:device] [/B:size] [/U:ticks1] [/M:ticks2] [/S:ticks3]', 13, 10
        db      '      [/Q:qsize] [/T] [[drive:][path]filename[ ...]] [/C] [/P]', 13, 10, 13, 10
        db      '  /D:device  where to (PRN)       /B:size  the buffer, 512-16384 bytes', 13, 10
        db      '  /Q:qsize   files in the queue, 4-32 (10)', 13, 10
        db      '  /S:ticks3  a turn every so many ticks (8), /M:ticks2 at most so long (2)', 13, 10
        db      '  /T  empties the queue', 13, 10
        db      '  /C  takes the name before it and those after out of the queue,', 13, 10
        db      '  /P  puts them in.', 13, 10, 13, 10
        db      'PRINT alone shows the queue.', 13, 10, 0

        section .bss follows=tool nobits
bss_start:
rseg:   resw    1
size:   resw    1
dev:    resw    1
there:  resb    1
mine:   resb    1
mode:   resb    1
full:   resb    1
device: resw    1
seen:   resb    8
arg:    resw    1
opts:
o_buf:  resw    1
o_u:    resw    1
o_m:    resw    1
o_s:    resw    1
o_qmax: resw    1
packet: resb    5
answer: resb    64
dta:    resb    44
path:   resb    130
tlist:  resw    65
toks:   resb    260
list:   resb    33 * ENTRY
bss_end:
