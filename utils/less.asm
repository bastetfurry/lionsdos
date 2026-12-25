; SPDX-License-Identifier: GPL-3.0-only
; LESS: look through a text, up and down, and search in it. A LionsDOS
; extension, simpler than less on Linux.
;
;   LESS file      command | LESS      LESS < file
;
; The whole text is kept in memory (all of it that fits), long lines wrap.
; Keys: arrows, PgUp/PgDn, Home/End and less's own (j k space b d u g G),
; / and ? search forward and back (case does not matter), n and N again,
; h help, q leaves and brings the screen back as it was.
;
; With -DMAN it is MAN.COM: MAN [name] shows a page of the manual, MAN.DAT
; next to it (tools/mkman.py), or prints it when the output goes elsewhere.
        cpu     8086
        org     0x100

SAVEPARAS equ   0x400                   ; 16 KB for the screen underneath
NORMAL  equ     0x07
REVERSE equ     0x70
MAXPAT  equ     40

        %include "help.inc"
start:
%ifdef MAN
        helpopt 'MAN', ' [name]'
%else
        helpopt 'LESS', ' [file]'
%endif
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     ax, cs
        add     ax, 0x1000
        mov     [saveseg], ax
        add     ax, SAVEPARAS
        mov     [textseg], ax
%ifdef MAN
        add     ax, 0x1000              ; a page and its packed form
%else
        add     ax, 0x100
%endif
        cmp     ax, [2]
        jb      .mem
        mov     si, m_memory
        jmp     die
.mem:   call    video
        call    args
        call    load
        call    scan
        call    screen_save
        mov     word [topline], 1
        call    drawall

; ---- keys ----------------------------------------------------------------

keys:   xor     ah, ah
        int     0x16
        mov     si, extkeys
        or      al, al
        jz      .ext
        cmp     al, 0xE0
        jne     .ascii
        or      ah, ah
        jz      .ascii
.ext:   mov     al, ah
        jmp     short .find
.ascii: mov     si, asciikeys
.find:  cmp     byte [si], 0
        je      keys
        cmp     al, [si]
        je      .found
        add     si, 3
        jmp     .find
.found: call    [si + 1]
        jmp     keys

extkeys:
        db      0x48
        dw      up1
        db      0x50
        dw      down1
        db      0x49
        dw      pageup
        db      0x51
        dw      pagedown
        db      0x47
        dw      home
        db      0x4F
        dw      end
        db      0x3B
        dw      help
        db      0
asciikeys:
        db      'q'
        dw      quit
        db      'Q'
        dw      quit
        db      27
        dw      quit
        db      3
        dw      quit
        db      'j'
        dw      down1
        db      'e'
        dw      down1
        db      13
        dw      down1
        db      14                      ; ^N
        dw      down1
        db      'k'
        dw      up1
        db      'y'
        dw      up1
        db      16                      ; ^P
        dw      up1
        db      ' '
        dw      pagedown
        db      'f'
        dw      pagedown
        db      'z'
        dw      pagedown
        db      6                       ; ^F
        dw      pagedown
        db      'b'
        dw      pageup
        db      'w'
        dw      pageup
        db      2                       ; ^B
        dw      pageup
        db      'd'
        dw      halfdown
        db      4
        dw      halfdown
        db      'u'
        dw      halfup
        db      21
        dw      halfup
        db      'g'
        dw      home
        db      '<'
        dw      home
        db      'G'
        dw      end
        db      '>'
        dw      end
        db      '/'
        dw      ask
        db      '?'
        dw      ask
        db      'n'
        dw      again
        db      'N'
        dw      back
        db      'h'
        dw      help
        db      'H'
        dw      help
        db      0

quit:   call    screen_back
        mov     ax, 0x4C00
        int     0x21

die:    call    puts                    ; SI, then out
        mov     ax, 0x4C01
        int     0x21

; ---- start ---------------------------------------------------------------

video:  mov     ah, 0x0F                ; AH = columns, AL = mode, BH = page
        int     0x10
        mov     [page], bh
        mov     [cols], ah
        mov     dx, 0xB800
        cmp     al, 7
        jne     .seg
        mov     dx, 0xB000
.seg:   push    ds
        xor     ax, ax
        mov     ds, ax
        mov     ax, [0x44E]             ; where the page starts
        mov     cl, [0x484]             ; rows - 1, on an EGA or VGA
        pop     ds
        mov     cl, 4
        shr     ax, cl
        add     dx, ax
        mov     [vseg], dx
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     al, [0x484]
        pop     ds
        cmp     al, 24
        jb      .r25
        cmp     al, 59
        jbe     .rows
.r25:   mov     al, 24
.rows:  xor     ah, ah
        mov     [trows], ax             ; the rows for text: all but one
        ret

%ifdef MAN
; The page to show: its name to [name], INDEX without one. "CONFIG.SYS" is
; CONFIG.
args:   mov     si, 0x81
        mov     di, name
.skip:  lodsb
        cmp     al, ' '
        je      .skip
        cmp     al, 9
        je      .skip
        cmp     al, 13
        jne     .char
        mov     si, m_index
        mov     cx, 5
        rep     movsb
        ret
.copy:  lodsb
.char:  cmp     al, ' '
        jbe     .ret
        cmp     al, '.'
        je      .ret
        cmp     di, name + 63
        jae     .copy
        call    upper
        stosb
        jmp     .copy
.ret:   ret

; MAN.DAT, from the directory our path behind the environment names; the
; page is read to 8000h in the text's segment and unpacked to 0
load:   mov     es, [0x2C]
        xor     di, di
        xor     ax, ax
        mov     cx, -1
.var:   repne   scasb
        scasb
        jne     .var
        lea     si, [di + 2]
        push    ds
        push    es
        pop     ds
        pop     es
        mov     di, path
.path:  lodsb
        stosb
        cmp     al, '\'
        jne     .part
        mov     bx, di
.part:  or      al, al
        jnz     .path
        push    cs
        pop     ds
        mov     di, bx
        mov     si, m_mandat
        mov     cx, 8
        rep     movsb
        mov     dx, path
        mov     ax, 0x3D00
        int     0x21
        mov     si, m_nodat
        jc      .die
        xchg    bx, ax
        mov     dx, pairs
        mov     cx, 512
        call    .read
.entry: mov     dx, entry
        mov     cx, 13
        call    .read
        mov     si, entry
        cmp     byte [si], 0
        je      .none
        mov     di, name
.same:  cmpsb
        jne     .entry
        cmp     byte [si - 1], 0
        jne     .same
        mov     dx, [entry + 9]
        xor     cx, cx
        mov     ax, 0x4200
        int     0x21
        mov     cx, [entry + 11]
        mov     dx, 0x8000
        mov     es, [textseg]
        push    es
        pop     ds
        call    .read
        mov     si, dx
        xor     di, di
.code:  lodsb
        call    .put
        loop    .code
        push    cs
        pop     ds
        push    cs
        pop     es
        mov     [endp], di
        mov     ax, 0x4400              ; is it for the screen?
        mov     bx, 1
        int     0x21
        and     dl, 0x82
        cmp     dl, 0x82
        je      .ret
        mov     cx, di                  ; no: only printed
        xor     dx, dx
        mov     ds, [textseg]
        mov     ah, 0x40
        int     0x21
        mov     ax, 0x4C00
        int     0x21
.read:  mov     ah, 0x3F                ; CX bytes, or it is broken
        int     0x21
        jc      .bad
        cmp     ax, cx
        je      .ret
.bad:   push    cs
        pop     ds
        mov     si, m_read
.die:   jmp     die
.none:  mov     si, m_nopage
        call    puts
        mov     si, name
        call    puts
        mov     si, m_list
        jmp     die
.put:   xor     ah, ah                  ; what the code AL stands for
        mov     bx, ax
        shl     bx, 1
        mov     ax, [cs:pairs + bx]
        or      ah, ah
        jz      .one
        push    ax
        call    .put
        pop     ax
        mov     al, ah
        jmp     .put
.one:   stosb
.ret:   ret

%else
; The file named on the command line, or standard input
args:   mov     si, 0x81
.skip:  lodsb
        cmp     al, ' '
        je      .skip
        cmp     al, 9
        je      .skip
        dec     si
        cmp     al, 13
        je      .stdin
        mov     di, name
        mov     dx, di
.copy:  lodsb
        cmp     al, ' '
        jbe     .named
        cmp     di, name + 63
        jae     .copy
        call    upper
        stosb
        jmp     .copy
.named: mov     byte [di], 0
        mov     ax, 0x3D00
        int     0x21
        jnc     .open
        mov     si, m_notfound
        call    puts
        mov     si, name
        call    puts
        mov     si, m_crlf
        jmp     die
.open:  mov     [handle], ax
        ret
.stdin: mov     ax, 0x4400              ; the keyboard has no text to show
        xor     bx, bx
        int     0x21
        test    dl, 0x80
        jz      .pipe
        test    dl, 1
        jz      .pipe
        mov     si, m_usage
        jmp     die
.pipe:  mov     word [handle], 0
        mov     si, m_stdin
        mov     di, name
.cp:    lodsb
        stosb
        or      al, al
        jnz     .cp
        ret

; All of it that fits into memory, 32 KB at a time
load:   mov     bx, [handle]
        mov     ax, [textseg]
.read:  mov     cx, [2]                 ; paragraphs left
        sub     cx, ax
        cmp     cx, 0x800
        jb      .last
        mov     cx, 0x8000
        jmp     short .go
.last:  mov     byte [cut], 1           ; this may be the last that fits
        push    cx
        mov     cl, 4
        pop     dx
        shl     dx, cl
        mov     cx, dx
        jcxz    .done
.go:    push    ax
        push    cx
        push    ds
        mov     ds, ax
        xor     dx, dx
        mov     ah, 0x3F
        int     0x21
        pop     ds
        pop     cx
        jc      .err
        add     [endp], ax
        adc     word [endp + 2], 0
        cmp     ax, cx
        pop     ax
        jb      .all
        cmp     byte [cut], 0
        jne     .done
        add     ax, 0x800
        jmp     .read
.all:   mov     byte [cut], 0
.done:  ret
.err:   mov     si, m_read
        jmp     die

%endif
; The text ends at ^Z; count its lines
scan:   xor     ax, ax
        xor     dx, dx
.chunk: call    remain                  ; CX = what is left, up to 32 KB
        jcxz    .end
        call    norm
        mov     di, si
        push    cx
        push    di
        mov     al, 0x1A
        repne   scasb
        mov     bx, di
        pop     di
        pop     cx
        jne     .noeof
        mov     ax, bx                  ; it ends here
        sub     ax, di
        dec     ax
        jmp     short .eof
.noeof: push    cx
        mov     al, 10
.lf:    repne   scasb
        jne     .lfdone
        add     word [lfcount], 1
        adc     word [lfcount + 2], 0
        jcxz    .lfdone
        jmp     .lf
.lfdone:
        pop     cx
        mov     ax, [pos]
        mov     dx, [pos + 2]
        add     ax, cx
        adc     dx, 0
        mov     [pos], ax
        mov     [pos + 2], dx
        jmp     .chunk
.eof:   ; AX = bytes of this chunk before the ^Z
        push    ax
        mov     cx, ax
        mov     di, si
        mov     al, 10
        jcxz    .ez
.lf2:   repne   scasb
        jne     .ez
        add     word [lfcount], 1
        adc     word [lfcount + 2], 0
        jcxz    .ez
        jmp     .lf2
.ez:    pop     ax
        add     ax, [pos]
        mov     dx, [pos + 2]
        adc     dx, 0
        mov     [endp], ax
        mov     [endp + 2], dx
.end:   mov     ax, [lfcount]
        mov     [total], ax
        mov     ax, [lfcount + 2]
        mov     [total + 2], ax
        mov     ax, [endp]              ; a last line without its line end
        mov     dx, [endp + 2]
        mov     cx, ax
        or      cx, dx
        jz      .ret
        sub     ax, 1
        sbb     dx, 0
        call    peek
        cmp     al, 10
        je      .ret
        add     word [total], 1
        adc     word [total + 2], 0
.ret:   ret

; CX = bytes from [pos] to the end, up to 32 KB, [last] = 1 if that is
; all; DX:AX = [pos]
remain: mov     ax, [pos]
        mov     dx, [pos + 2]
        mov     cx, [endp]
        push    bx
        mov     bx, [endp + 2]
        mov     byte [last], 0
        sub     cx, ax
        sbb     bx, dx
        jnz     .big
        cmp     cx, 0x8000
        ja      .big
        mov     byte [last], 1
        jmp     short .ok
.big:   mov     cx, 0x8000
.ok:    pop     bx
        ret

; ---- the text ------------------------------------------------------------

; DX:AX (from the start of the text) to ES:SI. Keeps the rest.
norm:   push    ax
        push    cx
        push    dx
        mov     si, ax
        and     si, 15
        mov     cl, 4
        shr     ax, cl
        mov     cl, 12
        shl     dx, cl
        or      ax, dx
        add     ax, [textseg]
        mov     es, ax
        pop     dx
        pop     cx
        pop     ax
        ret

peek:   push    es                      ; AL = the byte at DX:AX
        push    si
        push    ax
        call    norm
        pop     ax
        mov     al, [es:si]
        pop     si
        pop     es
        ret

; Start of the line that has the byte at DX:AX
linestart:
.back:  mov     cx, ax
        or      cx, dx
        jz      .ret
        sub     ax, 1
        sbb     dx, 0
        push    ax
        call    peek
        cmp     al, 10
        pop     ax
        jne     .back
        add     ax, 1
        adc     dx, 0
.ret:   ret

; The screen row that starts at DX:AX (before the end) into rowbuf. DX:AX
; = where the next row starts; [crossed] = 1 if a line ended with this row.
fetchrow:
        push    bx
        push    cx
        push    si
        push    di
        push    es
        mov     [rstart], ax
        mov     [rstart + 2], dx
        call    norm
        mov     [rsi0], si
        mov     cx, [endp]
        mov     bx, [endp + 2]
        sub     cx, ax
        sbb     bx, dx
        jnz     .big
        cmp     cx, 0xFF00
        jbe     .small
.big:   mov     cx, 0xFF00
.small: mov     byte [crossed], 0
        mov     byte [hlleft], 0
        mov     di, rowbuf
        xor     bx, bx                  ; the column
.next:  jcxz    .eof
        mov     al, [es:si]
        cmp     al, 10
        je      .lf
        cmp     al, 13
        je      .skip
        cmp     bx, [cols]
        jae     .done
        call    mark
        cmp     al, 9
        je      .tab
        mov     [di], ax
        inc     di
        inc     di
        inc     bx
.skip:  inc     si
        dec     cx
        jmp     .next
.tab:   mov     al, ' '
.blank: mov     [di], ax
        inc     di
        inc     di
        inc     bx
        test    bl, 7
        jz      .skip
        cmp     bx, [cols]
        jb      .blank
        jmp     .skip
.lf:    inc     si
.eof:   mov     byte [crossed], 1
.done:  mov     cx, [cols]
        sub     cx, bx
        push    ds
        pop     es
        mov     ax, NORMAL * 256 + ' '
        rep     stosw
        mov     ax, si
        sub     ax, [rsi0]
        xor     dx, dx
        add     ax, [rstart]
        adc     dx, [rstart + 2]
        pop     es
        pop     di
        pop     si
        pop     cx
        pop     bx
        ret

; AH = the colour of the byte at ES:SI (AL), CX bytes from the end: found
; text stands out
mark:   cmp     byte [hlleft], 0
        jne     .on
        mov     ah, NORMAL
        cmp     cx, [plen]
        jb      .ret
        cmp     word [plen], 0
        je      .ret
        push    ax
        call    upper
        cmp     al, [pat]
        pop     ax
        jne     .ret
        call    match
        jne     .ret
        mov     ah, [plen]
        mov     [hlleft], ah
.on:    dec     byte [hlleft]
        mov     ah, REVERSE
.ret:   ret

; ZF if the pattern is at ES:SI. Keeps all.
match:  push    ax
        push    cx
        push    si
        push    di
        mov     di, pat
        mov     cx, [plen]
.cmp:   mov     al, [es:si]
        call    upper
        cmp     al, [di]
        jne     .out
        inc     si
        inc     di
        loop    .cmp
        cmp     al, al                  ; all of it: ZF (INC changed it)
.out:   pop     di
        pop     si
        pop     cx
        pop     ax
        ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 32
.ret:   ret

; The row before the one at DX:AX (not the first); [crossed] if it is in
; the line before
prevrow:
        mov     [target], ax
        mov     [target + 2], dx
        sub     ax, 1
        sbb     dx, 0
        push    ax
        call    peek
        cmp     al, 10
        pop     ax
        mov     bl, 0
        jne     .same
        mov     bl, 1
.same:  push    bx
        call    linestart
.walk:  mov     [cand], ax
        mov     [cand + 2], dx
        call    fetchrow
        cmp     dx, [target + 2]
        jne     .cmp
        cmp     ax, [target]
.cmp:   jb      .walk
        pop     bx
        mov     [crossed], bl
        mov     ax, [cand]
        mov     dx, [cand + 2]
        ret

; ---- the screen ----------------------------------------------------------

; Row BX of the screen from DX:AX; DX:AX = the next
drawrow:
        cmp     dx, [endp + 2]
        jne     .cmp
        cmp     ax, [endp]
.cmp:   jb      .text
        push    ax                      ; after the end: ~
        push    cx
        push    di
        push    es
        push    ds
        pop     es
        mov     di, rowbuf
        mov     ax, NORMAL * 256 + '~'
        stosw
        mov     al, ' '
        mov     cx, [cols]
        dec     cx
        rep     stosw
        pop     es
        pop     di
        pop     cx
        pop     ax
        jmp     short putrow
.text:  call    fetchrow
putrow: push    ax                      ; rowbuf to row BX
        push    cx
        push    dx
        push    si
        push    di
        push    es
        mov     ax, [cols]
        shl     ax, 1
        mul     bx
        mov     di, ax
        mov     es, [vseg]
        mov     si, rowbuf
        mov     cx, [cols]
        rep     movsw
        pop     es
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     ax
        ret

drawall:
        mov     ax, [top]
        mov     dx, [top + 2]
        xor     bx, bx
.row:   cmp     bx, [trows]
        jae     .done
        call    drawrow
        inc     bx
        jmp     .row
.done:  mov     [after], ax
        mov     [after + 2], dx
        jmp     status

; [after] again, from [top]
findafter:
        mov     ax, [top]
        mov     dx, [top + 2]
        mov     cx, [trows]
.row:   cmp     dx, [endp + 2]
        jne     .cmp
        cmp     ax, [endp]
.cmp:   jae     .done
        call    fetchrow
        loop    .row
.done:  mov     [after], ax
        mov     [after + 2], dx
        ret

; The last row: what is shown, or a message
status: mov     es, [vseg]
        mov     ax, [cols]
        mul     word [trows]
        shl     ax, 1
        mov     di, ax
        mov     [statusdi], di
        mov     cx, [cols]
        mov     ax, REVERSE * 256 + ' '
        rep     stosw
        mov     di, [statusdi]
        add     di, 2
        mov     si, [msg]
        or      si, si
        jz      .where
        mov     word [msg], 0
        call    sput
        jmp     .keys
.where: mov     si, name
        call    sput
        mov     si, m_line
        call    sput
        mov     ax, [topline]
        mov     dx, [topline + 2]
        call    sputnum
        mov     si, m_of
        call    sput
        mov     ax, [total]
        mov     dx, [total + 2]
        call    sputnum
        mov     si, m_cut
        cmp     byte [cut], 0
        je      .notcut
        call    sput
.notcut:
        add     di, 4
        mov     ax, [after]
        mov     dx, [after + 2]
        cmp     dx, [endp + 2]
        jne     .cmpend
        cmp     ax, [endp]
.cmpend:
        jb      .percent
        mov     si, m_end
        call    sput
        jmp     short .keys
.percent:
        mov     bx, [endp]              ; after * 100 / end, in 16 bits
        mov     cx, [endp + 2]
.shift: or      cx, cx
        jz      .div
        shr     cx, 1
        rcr     bx, 1
        shr     dx, 1
        rcr     ax, 1
        jmp     .shift
.div:   mov     cx, 100
        mul     cx
        div     bx
        xor     dx, dx
        call    sputnum
        mov     si, m_percent
        call    sput
.keys:  mov     di, [statusdi]
        mov     ax, [cols]
        sub     ax, m_keys_len + 1
        shl     ax, 1
        add     di, ax
        mov     si, m_keys
        call    sput
        mov     ah, 2                   ; the cursor out of the way, at the end
        mov     bh, [page]
        mov     dh, [trows]
        mov     dl, [cols]
        dec     dl
        int     0x10
        ret

; SI to ES:DI in reverse, as long as the row lasts
sput:   mov     ah, REVERSE
.next:  lodsb
        or      al, al
        jz      .ret
        mov     dx, [statusdi]
        add     dx, [cols]
        add     dx, [cols]
        cmp     di, dx
        jae     .ret
        stosw
        jmp     .next
.ret:   ret

; DX:AX in decimal, the same way
sputnum:
        push    di
        mov     si, numend
        mov     byte [si], 0
        mov     bx, 10
.digit: mov     cx, ax
        mov     ax, dx
        xor     dx, dx
        div     bx
        xchg    ax, cx
        div     bx
        add     dl, '0'
        dec     si
        mov     [si], dl
        mov     dx, cx
        mov     cx, ax
        or      cx, dx
        jnz     .digit
        pop     di
        jmp     sput

screen_save:
        mov     ah, 3
        mov     bh, [page]
        int     0x10
        mov     [cursor], dx
        mov     [shape], cx
        mov     ah, 1                   ; no cursor while looking
        mov     cx, 0x2000
        int     0x10
        call    screenwords
        push    ds
        mov     es, [saveseg]
        mov     ds, [vseg]
        xor     si, si
        xor     di, di
        rep     movsw
        pop     ds
        ret

screen_back:
        call    screenwords
        push    ds
        mov     es, [vseg]
        mov     ds, [saveseg]
        xor     si, si
        xor     di, di
        rep     movsw
        pop     ds
        mov     ah, 1
        mov     cx, [shape]
        int     0x10
        mov     ah, 2
        mov     bh, [page]
        mov     dx, [cursor]
        int     0x10
        ret

screenwords:
        mov     ax, [trows]
        inc     ax
        mul     word [cols]
        mov     cx, ax
        cmp     cx, SAVEPARAS * 8
        jbe     .ret
        mov     cx, SAVEPARAS * 8
.ret:   ret

; BIOS scrolling of the text rows: AH = 6 up, 7 down
scroll: mov     al, 1
        mov     bh, NORMAL
        xor     cx, cx
        mov     dh, [trows]
        dec     dh
        mov     dl, [cols]
        dec     dl
        int     0x10
        ret

; ---- moving --------------------------------------------------------------

atend:  mov     ax, [after]             ; CF clear if the end is on the screen
        mov     dx, [after + 2]
        cmp     dx, [endp + 2]
        jne     .ret
        cmp     ax, [endp]
.ret:   ret

; One row down: [top] and [topline]
stepdown:
        mov     ax, [top]
        mov     dx, [top + 2]
        call    fetchrow
        mov     [top], ax
        mov     [top + 2], dx
        mov     al, [crossed]
        xor     ah, ah
        add     [topline], ax
        adc     word [topline + 2], 0
        ret

stepup: mov     ax, [top]
        mov     dx, [top + 2]
        call    prevrow
        mov     [top], ax
        mov     [top + 2], dx
        mov     al, [crossed]
        xor     ah, ah
        sub     [topline], ax
        sbb     word [topline + 2], 0
        ret

attop:  mov     ax, [top]               ; ZF at the start
        or      ax, [top + 2]
        ret

down1:  call    atend
        jae     .ret
        call    stepdown
        mov     ah, 6
        call    scroll
        mov     bx, [trows]
        dec     bx
        mov     ax, [after]
        mov     dx, [after + 2]
        call    drawrow
        mov     [after], ax
        mov     [after + 2], dx
        jmp     status
.ret:   ret

up1:    call    attop
        jz      .ret
        call    stepup
        mov     ah, 7
        call    scroll
        xor     bx, bx
        mov     ax, [top]
        mov     dx, [top + 2]
        call    drawrow
        call    findafter
        jmp     status
.ret:   ret

; CX rows down or up, then all of the screen
rowsdown:
.next:  push    cx
        call    atend
        jae     .done
        call    stepdown
        mov     ax, [after]
        mov     dx, [after + 2]
        call    fetchrow
        mov     [after], ax
        mov     [after + 2], dx
        pop     cx
        loop    .next
        jmp     drawall
.done:  pop     cx
        jmp     drawall

rowsup:
.next:  call    attop
        jz      .done
        push    cx
        call    stepup
        pop     cx
        loop    .next
.done:  jmp     drawall

pagedown:
        mov     cx, [trows]
        jmp     rowsdown
pageup: mov     cx, [trows]
        jmp     rowsup
halfdown:
        mov     cx, [trows]
        shr     cx, 1
        jmp     rowsdown
halfup: mov     cx, [trows]
        shr     cx, 1
        jmp     rowsup

home:   xor     ax, ax
        mov     [top], ax
        mov     [top + 2], ax
        mov     word [topline], 1
        mov     [topline + 2], ax
        jmp     drawall

end:    mov     ax, [endp]              ; a screen that ends with the text
        mov     dx, [endp + 2]
        mov     [top], ax
        mov     [top + 2], dx
        mov     cx, [lfcount]
        mov     bx, [lfcount + 2]
        add     cx, 1
        adc     bx, 0
        mov     [topline], cx
        mov     [topline + 2], bx
        mov     cx, [trows]
        jmp     rowsup

; ---- searching -----------------------------------------------------------

; / or ? (AL): the pattern on the last row
ask:    mov     [dir], al
        mov     es, [vseg]
        mov     di, [statusdi]
        mov     cx, [cols]
        mov     ah, NORMAL
        push    ax
        mov     al, ' '
        rep     stosw
        pop     ax
        mov     di, [statusdi]
        stosw
        xor     bx, bx                  ; typed so far
.show:  mov     ah, 2
        push    bx
        mov     dl, bl
        inc     dl
        mov     dh, [trows]
        mov     bh, [page]
        int     0x10
        mov     ah, 1
        mov     cx, [shape]
        int     0x10
        pop     bx
        xor     ah, ah
        int     0x16
        cmp     al, 13
        je      .done
        cmp     al, 27
        je      .cancel
        cmp     al, 8
        je      .bs
        cmp     al, ' '
        jb      .show
        cmp     bx, MAXPAT
        jae     .show
        mov     [typed + bx], al
        inc     bx
        mov     di, bx
        shl     di, 1
        add     di, [statusdi]
        mov     ah, NORMAL
        stosw
        jmp     .show
.bs:    or      bx, bx
        jz      .show
        dec     bx
        mov     di, bx
        inc     di
        shl     di, 1
        add     di, [statusdi]
        mov     ax, NORMAL * 256 + ' '
        stosw
        jmp     .show
.cancel:
        call    hide
        jmp     status
.done:  call    hide
        or      bx, bx
        jz      .last
        mov     [plen], bx              ; the new pattern, in capitals
        mov     cx, bx
        xor     si, si
.up:    mov     al, [typed + si]
        call    upper
        mov     [pat + si], al
        inc     si
        loop    .up
        jmp     short .go
.last:  cmp     word [plen], 0
        jne     .go
        jmp     status
.go:    cmp     byte [dir], '?'
        je      back.go
        jmp     again.go

hide:   mov     ah, 1
        mov     cx, 0x2000
        int     0x10
        ret

; n: forward again; N: back. As less, ? turns them around.
again:  cmp     byte [dir], '?'
        je      back.go
.go:    cmp     word [plen], 0
        je      .ret
        jmp     forward
.ret:   ret

back:   cmp     byte [dir], '?'
        je      again.go
.go:    cmp     word [plen], 0
        je      again.ret
        jmp     backward

; From the row after the top one to the end
forward:
        mov     ax, [top]
        mov     dx, [top + 2]
        call    fetchrow
        mov     [pos], ax
        mov     [pos + 2], dx
        mov     bl, [crossed]
        xor     bh, bh
        mov     [lfs], bx
        mov     word [lfs + 2], 0
.chunk: call    remain
        jcxz    notfound
        call    norm
        mov     di, si
        mov     bl, [pat]
.byte:  mov     al, [es:si]
        cmp     al, 10
        jne     .notlf
        add     word [lfs], 1
        adc     word [lfs + 2], 0
.notlf: call    upper
        cmp     al, bl
        jne     .next
        cmp     byte [last], 0
        je      .try
        cmp     cx, [plen]
        jb      notfound
.try:   call    match
        je      .found
.next:  inc     si
        loop    .byte
        mov     ax, si
        sub     ax, di
        add     [pos], ax
        adc     word [pos + 2], 0
        jmp     .chunk
.found: mov     ax, si
        sub     ax, di
        xor     dx, dx
        add     ax, [pos]
        adc     dx, [pos + 2]
        mov     bx, [lfs]
        mov     cx, [lfs + 2]
        add     [topline], bx
        adc     [topline + 2], cx
found:  call    linestart
        mov     [top], ax
        mov     [top + 2], dx
        jmp     drawall

notfound:
        mov     word [msg], m_notfound2
        jmp     status

; From just before the top row back to the start
backward:
        mov     ax, [top]
        mov     dx, [top + 2]
        mov     word [lfs], 0
        mov     word [lfs + 2], 0
.chunk: mov     cx, ax                  ; DX:AX: examine the bytes before it
        or      cx, dx
        jz      notfound
        sub     ax, 1                   ; the last byte to look at
        sbb     dx, 0
        mov     [pos], ax
        mov     [pos + 2], dx
        mov     bx, 0x7FF0              ; a chunk of up to 32 KB before it
        or      dx, dx
        jnz     .base
        cmp     ax, bx
        jae     .base
        mov     bx, ax
.base:  sub     ax, bx                  ; DX:AX = the chunk's first byte,
        sbb     dx, 0                   ; on a paragraph
        and     ax, 0xFFF0
        mov     [cand], ax
        mov     [cand + 2], dx
        call    norm                    ; ES:SI = it, SI < 16
        mov     di, si
        mov     cx, [pos]
        sub     cx, ax
        add     si, cx                  ; ES:SI = the last byte
        inc     cx
        mov     bl, [pat]
.byte:  mov     al, [es:si]
        cmp     al, 10
        jne     .notlf
        add     word [lfs], 1
        adc     word [lfs + 2], 0
.notlf: call    upper
        cmp     al, bl
        jne     .next
        call    match
        je      .found
.next:  dec     si
        loop    .byte
        mov     ax, [cand]
        mov     dx, [cand + 2]
        jmp     .chunk
.found: mov     ax, si
        sub     ax, di
        xor     dx, dx
        add     ax, [cand]
        adc     dx, [cand + 2]
        mov     bx, [lfs]
        mov     cx, [lfs + 2]
        sub     [topline], bx
        sbb     [topline + 2], cx
        jmp     found

; ---- help ----------------------------------------------------------------

help:   mov     es, [vseg]
        xor     di, di
        mov     si, helptext
        xor     bx, bx
.row:   cmp     bx, [trows]
        jae     .wait
        mov     dx, di                  ; this row
        mov     ah, NORMAL
.char:  cmp     byte [si], 0xFF
        je      .fill
        lodsb
        or      al, al
        jz      .fill
        mov     cx, di                  ; not past the row's end (40
        sub     cx, dx                  ; columns): the rest left out
        shr     cx, 1
        cmp     cx, [cols]
        jae     .char
        stosw
        jmp     .char
.fill:  mov     cx, [cols]              ; the rest of the row blank
        shl     cx, 1
        add     cx, dx
        sub     cx, di
        shr     cx, 1
        mov     al, ' '
        rep     stosw
        inc     bx
        jmp     .row
.wait:  mov     word [msg], m_anykey
        call    status
        xor     ah, ah
        int     0x16
        jmp     drawall

; ---- output before the screen is ours ------------------------------------

puts:   lodsb
        or      al, al
        jz      .ret
        mov     dl, al
        mov     ah, 2
        int     0x21
        jmp     puts
.ret:   ret

m_memory:       db      'Not enough memory', 13, 10, 0
%ifdef MAN
m_index:        db      'INDEX'
m_mandat:       db      'MAN.DAT', 0
m_nodat:        db      'No MAN.DAT next to MAN.COM', 13, 10, 0
m_nopage:       db      'No page about ', 0
m_list:         db      '; MAN alone lists all', 13, 10, 0
m_read:         db      'Cannot read MAN.DAT', 13, 10, 0
%else
m_notfound:     db      'File not found - ', 0
m_crlf:         db      13, 10, 0
m_usage:        db      'LESS file, or: command | LESS', 13, 10, 0
m_read:         db      'Cannot read the file', 13, 10, 0
m_stdin:        db      '(input)', 0
%endif
m_line:         db      '  line ', 0
m_of:           db      ' of ', 0
m_cut:          db      ' (not all: memory is full)', 0
m_end:          db      '(END)', 0
m_percent:      db      '%', 0
m_keys:         db      'h help  q quit', 0
m_keys_len      equ     $ - m_keys - 1
m_notfound2:    db      'Not found', 0
m_anykey:       db      'Any key goes back', 0

helptext:
        db      0
        db      '  LESS: looking through a text', 0
        db      0
        db      '  Down  j  e  Enter  ^N   one row down', 0
        db      '  Up    k  y  ^P          one row up', 0
        db      '  PgDn  Space  f  z  ^F   a screen down', 0
        db      '  PgUp  b  w  ^B          a screen up', 0
        db      '  d  ^D     u  ^U         half a screen down, up', 0
        db      '  Home  g  <              the start', 0
        db      '  End   G  >              the end', 0
        db      0
        db      '  /text   search forward  (Enter alone: the last text again)', 0
        db      '  ?text   search back     (capitals or not, all the same)', 0
        db      '  n  N    the next one found, the one before', 0
        db      0
        db      '  h  F1   this help', 0
        db      '  q  Esc  leave', 0
        db      0xFF

        align   2
bss:
        absolute bss
saveseg:        resw 1
textseg:        resw 1
vseg:           resw 1
cols:           resw 1
trows:          resw 1
statusdi:       resw 1
handle:         resw 1
cursor:         resw 1
shape:          resw 1
msg:            resw 1
plen:           resw 1
rsi0:           resw 1
endp:           resd 1
pos:            resd 1
top:            resd 1
after:          resd 1
topline:        resd 1
total:          resd 1
lfcount:        resd 1
lfs:            resd 1
rstart:         resd 1
target:         resd 1
cand:           resd 1
page:           resb 1
cut:            resb 1
crossed:        resb 1
hlleft:         resb 1
dir:            resb 1
last:           resb 1
name:           resb 64
pat:            resb MAXPAT
typed:          resb MAXPAT
numbuf:         resb 11
numend:         resb 1
        alignb  2
rowbuf:         resw 132
%ifdef MAN
path:           resb 80
pairs:          resw 256
entry:          resb 13
%endif
bss_end:
