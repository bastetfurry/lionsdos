; SPDX-License-Identifier: GPL-3.0-only
; Console input and output, INT 21h AH=01h-0Ch, and device reads and writes.

; Device request. DX:SI = device header, AL = command, ES:DI = buffer, CX = count.
; Returns the status word in AX and carry on error. Keeps all else.
chardev:
        mov     word [conreq + REQ.buf], di
        mov     word [conreq + REQ.buf + 2], es
        mov     [conreq + REQ.count], cx
devsend:                                ; the rest of conreq is filled in
        push    bx
        push    es
        mov     byte [conreq + REQ.len], REQ_size
        mov     [conreq + REQ.cmd], al
        mov     word [conreq + REQ.status], 0
        mov     bx, conreq
        call    calldev
        mov     ax, [conreq + REQ.status]
        pop     es
        pop     bx
        test    ah, 0x80
        jz      .fine
        stc
        ret
.fine:  clc
        ret

; Send request DS:BX to device DX:SI
calldev:
        push    ax
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        push    ds
        pop     es                      ; ES:BX = request
        mov     ds, dx
        push    cs
        mov     ax, .back
        push    ax
        push    ds                      ; the interrupt routine, taken now:
        push    word [si + 8]           ; strategy may change DS and SI
        push    cs
        mov     ax, .second
        push    ax                      ; the driver returns here
        push    ds
        push    word [si + 6]
        retf                            ; strategy
.second:
        retf                            ; interrupt
.back:  pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     ax
        cld
        ret

; Handle BX to SFT pointer SI. Carry and AX on a bad handle.
getsft: push    es
        push    di
        mov     es, [cur_psp]
        cmp     bx, [es:PSP.jftsize]
        jae     .bad
        les     di, [es:PSP.jftptr]
        mov     al, [es:di + bx]
        cmp     al, [nfiles]
        jae     .bad
        call    sftptr
        cmp     word [si + SFT.refs], 0
        je      .bad
        mov     [cur_sft], si           ; as MS-DOS: SHARE reads it
        mov     [cur_sft + 2], ds
        pop     di
        pop     es
        clc
        ret
.bad:   pop     di
        pop     es
        mov     ax, E_HANDLE
        stc
        ret

sftptr: push    ax                      ; AL = SFT number, returns SI
        mov     si, sfts
        cmp     al, NFILES
        jb      .first
        mov     si, [sft2]              ; the part that FILES= has added
.first: mov     ah, SFT_size
        mul     ah
        add     si, ax
        pop     ax
        ret

; DX:SI = device of standard input (0) or output (1) in BX; carry if that is
; not a device. SI is the SFT then, or 0 if the handle is closed.
stddev: cmp     byte [criterr], 0   ; INT 24h asks on the console, as in
        je      .std                ; MS-DOS: not into a redirected file
        mov     si, [lol_con]
        mov     dx, [lol_con + 2]
        clc
        ret
.std:   mov     si, [linesft]       ; a line read from an opened CON
        or      si, si
        jnz     .dev
        call    getsft
        jc      .closed
.dev:   test    byte [si + SFT.info], 0x80
        jz      .file
        mov     dx, [si + SFT.dev + 2]
        mov     si, [si + SFT.dev]
        clc
        ret
.closed:
        xor     si, si
.file:  stc
        ret

; ---- output ------------------------------------------------------------

; AL to standard output. Keeps all registers.
putc:   push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    es
        mov     bx, 1
        push    ax
        call    stddev
        pop     ax
        jc      .file
        call    devout
        jmp     short .out
.file:  or      si, si
        jz      .out
        mov     [conchar], al
        push    ds
        pop     es
        mov     di, conchar
        mov     cx, 1
        call    file_write
.out:   pop     es
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; AL to device DX:SI in cooked mode: expand tabs, follow the column
devout: cmp     al, 9
        jne     .plain
.tab:   mov     al, ' '
        call    .plain
        test    byte [con_column], 7
        jnz     .tab
        ret
.plain: cmp     al, ' '
        jb      .control
        inc     byte [con_column]
        jmp     short devraw
.control:
        cmp     al, 13
        jne     .bs
        mov     byte [con_column], 0
.bs:    cmp     al, 8
        jne     devraw
        cmp     byte [con_column], 0
        je      devraw
        dec     byte [con_column]
devraw: push    es
        mov     es, dx
        test    byte [es:si + 4], 0x10  ; fast console
        pop     es
        jz      .slow
        int     0x29
        ret
.slow:  push    es
        push    di
        push    cx
        mov     [conchar], al
        push    ds
        pop     es
        mov     di, conchar
        mov     cx, 1
        mov     al, 8
        call    chardev
        pop     cx
        pop     di
        pop     es
        ret

crlf:   mov     al, 13
        call    putc
        mov     al, 10
        jmp     putc

; AL to the console, control characters as ^X
echo:   cmp     al, ' '
        jae     putc
        cmp     al, 8
        je      putc
        cmp     al, 9
        je      putc
        cmp     al, 10
        je      putc
        cmp     al, 13
        je      putc
        push    ax
        mov     al, '^'
        call    putc
        pop     ax
        push    ax
        add     al, '@'
        call    putc
        pop     ax
        ret

; ---- input -------------------------------------------------------------

; Look at standard input: ZF set if nothing waits, else AL = next byte
peekc:  push    bx
        push    dx
        push    si
        xor     bx, bx
        call    stddev
        jc      .file
        mov     al, 5
        call    chardev
        test    ah, 2                   ; busy = nothing there
        jnz     .none
        mov     al, [conreq + REQ_CHAR]
.some:  or      bl, 1                   ; clears ZF
        jmp     short .out
.file:  or      si, si
        jz      .none
        mov     al, 0                   ; a file is always ready
        jmp     .some
.none:  xor     bx, bx                  ; sets ZF
.out:   pop     si
        pop     dx
        pop     bx
        ret

; Wait for a byte from standard input and return it in AL
getc:   push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    es
.again: xor     bx, bx
        call    stddev
        jc      .file
.wait:  call    peekc
        jnz     .ready
        cmp     sp, disk_stack          ; INT 28h only on the character stack:
        jbe     .wait                   ; a TSR there may use the disk stack
        call    far [idle_ptr]
        jmp     .wait
.ready: push    ds
        pop     es
        mov     di, conchar
        mov     cx, 1
        mov     al, 4
        call    chardev
        mov     al, [conchar]
        jmp     short .out
.file:  mov     al, 0x1A
        or      si, si
        jz      .out
        push    ds
        pop     es
        mov     di, conchar
        mov     cx, 1
        call    file_read
        mov     al, 0x1A
        jc      .out
        jcxz    .out
        mov     al, [conchar]
.out:   pop     es
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        ret

; Act on Ctrl-C if one is waiting
check_break:
        call    peekc
        jz      .no
        cmp     al, 3
        jne     .no
        call    getc
        jmp     ctrl_c
.no:    ret

fn_getche:                              ; 01: read with echo
        call    getc
        cmp     al, 3
        je      ctrl_c
        call    putc
ret_al: mov     [bp + R.ax], al
        ret
fn_rawin:                               ; 07: read, no echo, no Ctrl-C
        call    getc
        jmp     ret_al
fn_getch:                               ; 08: read, no echo
        call    getc
        cmp     al, 3
        je      ctrl_c
        jmp     ret_al

; Output checks for Ctrl-C first: after INT 23h the call starts again, and
; nothing must come out twice.
fn_putch:                               ; 02
        call    check_break
        mov     al, dl
        call    putc
        mov     [bp + R.ax], dl
        cmp     dl, 9
        jne     .ret
        mov     byte [bp + R.ax], ' '
.ret:   ret

fn_dircon:                              ; 06
        mov     al, dl
        cmp     dl, 0xFF
        je      .input
        call    putc
        jmp     ret_al
.input: call    peekc
        jz      .none
        call    getc
        and     byte [bp + R.fl], ~0x40
        jmp     ret_al
.none:  or      byte [bp + R.fl], 0x40
        mov     al, 0
        jmp     ret_al

fn_puts:                                ; 09
        push    es
        call    check_break
        pop     es
        mov     si, dx
.next:  mov     al, [es:si]
        inc     si
        cmp     al, '$'
        je      .end
        call    putc
        jmp     .next
.end:   mov     byte [bp + R.ax], '$'
        ret

fn_constat:                             ; 0B
        call    peekc
        mov     al, 0
        jz      ret_al
        mov     al, [conreq + REQ_CHAR]
        cmp     al, 3
        jne     .yes
        call    check_break
.yes:   mov     al, 0xFF
        jmp     ret_al

fn_flushin:                             ; 0C
        push    ax
        push    dx
        push    es
        xor     bx, bx
        call    stddev
        jc      .file
        mov     al, 7
        call    chardev
.file:  mov     word [line_left], 0
        pop     es
        pop     dx
        pop     ax
        cmp     al, 1
        je      fn_getche
        cmp     al, 6
        je      fn_dircon
        cmp     al, 7
        je      fn_rawin
        cmp     al, 8
        je      fn_getch
        cmp     al, 10
        je      fn_gets
        mov     byte [bp + R.ax], 0
        ret

fn_auxin:                               ; 03
        mov     si, dev_aux
        mov     al, 4
        call    .dev
        mov     al, [conchar]
        jmp     ret_al
.dev:   mov     dx, ds
        mov     es, dx
        mov     di, conchar
        mov     cx, 1
        jmp     chardev
fn_auxout:                              ; 04
        mov     si, dev_aux
        jmp     short dev1
fn_prnout:                              ; 05
        mov     si, dev_prn
dev1:   mov     al, dl
        mov     dx, ds
        jmp     devraw

; 0A: edited line. ES:DX = size, length, text. The old text is the template.
fn_gets:
        mov     di, dx
        mov     cl, [es:di]
        xor     ch, ch
        jcxz    .ret
        ; The old line is the template for F1 and F3, kept apart from what
        ; is typed over it (in exbuf: no EXEC while we are here). Not
        ; shorter than the buffer: no template, as in MS-DOS.
        mov     al, [es:di + 1]
        cmp     al, cl
        jb      .some
        xor     al, al
.some:  cmp     al, EXBUF - 1
        jb      .fits
        mov     al, EXBUF - 1
.fits:  mov     [exbuf], al
        push    cx
        push    di
        push    ds
        push    es
        mov     cl, al
        lea     si, [di + 2]
        mov     di, exbuf + 1
        push    es
        push    ds
        pop     es
        pop     ds
        rep     movsb
        pop     es
        pop     ds
        pop     di
        pop     cx
        add     di, 2                   ; ES:DI = text
        xor     bx, bx                  ; BX = length so far
.key:   call    getc
        cmp     al, 3
        je      ctrl_c
        or      al, al
        jz      .extended
        cmp     al, 13
        je      .enter
        cmp     al, 10
        je      .key
        cmp     al, 8
        je      .erase
        cmp     al, 27
        je      .cancel
        call    .add
        jmp     .key
.enter: mov     byte [es:di + bx], 13
        mov     [es:di - 1], bl
        jmp     putc
.ret:   ret
.add:   mov     dx, bx                  ; keep room for the return
        inc     dx
        cmp     dx, cx
        jae     .beep
        mov     [es:di + bx], al
        inc     bx
        jmp     echo
.beep:  mov     al, 7
        jmp     putc
.erase: or      bx, bx
        jz      .key
        call    .rub
        jmp     .key
.rub:   dec     bx
        mov     al, [es:di + bx]
        cmp     al, 9
        je      .one                    ; good enough for tabs
        cmp     al, ' '
        jae     .one
        call    .one
.one:   mov     al, 8
        call    putc
        mov     al, ' '
        call    putc
        mov     al, 8
        jmp     putc
.cancel:
        mov     al, '\'
        call    putc
        call    crlf
        xor     bx, bx
        jmp     .key
.extended:
        call    getc
        cmp     al, 0x3B                ; F1: one character of the old line
        je      .f1
        cmp     al, 0x4D                ; right arrow: same
        je      .f1
        cmp     al, 0x40                ; F6: end of file
        jne     .notf6
        mov     al, 0x1A
        call    .add
        jmp     .key
.notf6: cmp     al, 0x3D                ; F3: the rest of it
        jne     .key
.f3:    cmp     bl, [exbuf]
        jae     .key
        lea     dx, [bx + 1]            ; the line is full
        cmp     dx, cx
        jae     .key
        mov     al, [exbuf + 1 + bx]
        cmp     al, 13
        je      .key
        call    .add
        jmp     .f3
.f1:    cmp     bl, [exbuf]
        jae     .key
        mov     al, [exbuf + 1 + bx]
        cmp     al, 13
        je      .key
        call    .add
        jmp     .key

; ---- handle I/O on character devices -----------------------------------
; SI = SFT, ES:DI = buffer, CX = count. Return CX = bytes done.

device_read:
        jcxz    .ret
        test    byte [si + SFT.info], 0x20
        jnz     .raw
        test    byte [si + SFT.info], 1
        jz      .cooked                 ; only the console has lines
        ; hand out what is left of the last line, or read a new one
        cmp     word [line_left], 0
        jne     .copy
        push    cx
        push    di
        push    es
        push    si
        push    ds
        pop     es
        mov     byte [linebuf_max], 128
        mov     dx, linebuf_max
        mov     [linesft], si           ; from this CON, not handle 0
        call    fn_gets
        mov     word [linesft], 0
        mov     al, 10
        call    putc
        mov     bl, [linebuf_len]
        xor     bh, bh
        mov     byte [linebuf + bx + 1], 10
        add     bx, 2
        mov     [line_left], bx
        mov     word [line_pos], linebuf
        pop     si
        pop     es
        pop     di
        pop     cx
        cmp     byte [linebuf], 0x1A    ; Ctrl-Z at the start ends the file
        jne     .copy
        mov     word [line_left], 0
        xor     cx, cx
.ret:   clc
        ret
.copy:  cmp     cx, [line_left]
        jbe     .fits
        mov     cx, [line_left]
.fits:  push    cx
        mov     si, [line_pos]
        rep     movsb
        mov     [line_pos], si
        pop     cx
        sub     [line_left], cx
        clc
        ret
.cooked:                                ; one by one, up to a return
        test    byte [si + SFT.info], 0x0C
        jnz     .raw                    ; NUL, CLOCK$
        mov     dx, [si + SFT.dev + 2]
        mov     si, [si + SFT.dev]
        mov     bx, cx                  ; BX = left
        push    di
.byte:  mov     cx, 1
        mov     al, 4
        call    chardev
        jc      .badbyte
        cmp     word [conreq + REQ.count], 0
        je      .end
        mov     al, [es:di]
        cmp     al, 0x1A
        je      .end
        inc     di
        cmp     al, 13
        je      .end
        dec     bx
        jnz     .byte
.end:   mov     cx, di
        pop     di
        sub     cx, di
        clc
        ret
.badbyte:
        pop     di
        jmp     short .err
.raw:   mov     dx, [si + SFT.dev + 2]
        mov     si, [si + SFT.dev]
        mov     al, 4
        call    chardev
        jc      .err
        mov     cx, [conreq + REQ.count]
        clc
        ret
.err:   xor     cx, cx
        mov     ax, E_ACCESS
        stc
        ret

device_write:
        jcxz    .ret
        test    byte [si + SFT.info], 0x20      ; raw: no Ctrl-C, as MS-DOS
        jnz     .nobreak                        ; (PRINT took the user's)
        push    cx
        push    di
        push    es
        call    check_break
        pop     es
        pop     di
        pop     cx
.nobreak:
        mov     al, [si + SFT.info]
        mov     dx, [si + SFT.dev + 2]
        mov     si, [si + SFT.dev]
        test    al, 0x2C                ; raw, or NUL or CLOCK$: all at once
        jnz     .raw
        xor     bx, bx
.next:  mov     al, [es:di + bx]
        cmp     al, 0x1A                ; cooked output stops at Ctrl-Z
        je      .stop
        push    bx
        push    cx
        call    devout
        pop     cx
        pop     bx
        inc     bx
        cmp     bx, cx
        jb      .next
.stop:
.ret:   clc
        ret
.raw:   mov     al, 8
        call    chardev
        mov     cx, [conreq + REQ.count] ; what the driver took
        jc      device_read.err
        ret
