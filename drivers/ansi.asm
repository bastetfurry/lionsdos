; SPDX-License-Identifier: GPL-3.0-only
; ANSI.SYS: a console driver that understands escape sequences.
;
;   DEVICE=ANSI.SYS [/X] [/K] [/L]
;
; ESC [ ... H f A B C D s u J K m n h l p, as described in the MS-DOS manual.
; /X tells the extra keys of 101-key keyboards apart, /K ignores that they are
; extra (the default here), /L is accepted.
        cpu     8086
        org     0

MAXPAR  equ     128                     ; bytes of one sequence
KEYMEM  equ     512                     ; redefined keys
QUEUE   equ     12                      ; report, or the rest of a key

header: dw      0xFFFF, 0xFFFF
        dw      0xC053                  ; IOCTL, generic, INT 29h, output, input
        dw      strategy, interrupt
        db      'CON     '

request:        dd 0
old2f:          dd 0

; state of the screen
attr:           db 7
wrap:           db 1
saved:          dw 0                    ; cursor, for s and u
row:            db 0                    ; keep these two together: the cursor,
col:            db 0                    ; while we work on it
cols:           db 80
lastrow:        db 24
page_:          db 0
direct:         db 0                    ; text mode: segment to write to is known
snow:           db 0                    ; CGA: wait for the beam
vidseg:         dw 0xB800
vidofs:         dw 0                    ; start of the page
; state of the sequence
state:          dw st_text
npar:           dw 0
number:         db 0
filled:         db 0                    ; odd = a number is due, 2 = after a string
quote:          db 0
; keyboard
xkeys:          db 0                    ; 10h with /X or an enhanced keyboard
qpos:           dw queue                ; waiting bytes
qlen:           dw 0
broken:         db 0                    ; Ctrl-Break
keyend:         dw keymem

strategy:
        mov     [cs:request], bx
        mov     [cs:request + 2], es
        retf

interrupt:
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        cld
        push    cs
        pop     ds
        les     bx, [request]
        mov     al, [es:bx + 2]
        mov     di, [es:bx + 14]        ; buffer
        mov     cx, [es:bx + 18]        ; count
        xor     ah, ah
        cmp     al, 19
        ja      .unknown
        mov     si, ax
        shl     si, 1
        xor     ax, ax                  ; status
        call    [si + commands]
.done:  push    cs
        pop     ds
        les     bx, [request]
        or      ah, 1
        mov     [es:bx + 3], ax
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        retf
.unknown:
        mov     ax, 0x8003
        jmp     .done

commands:
        dw      c_init, c_bad, c_bad, c_bad, c_read, c_peek, c_fine, c_flush
        dw      c_write, c_write, c_fine, c_fine, c_bad, c_fine, c_fine, c_bad
        dw      c_bad, c_bad, c_bad, c_generic

c_bad:  mov     ax, 0x8003
c_fine: ret

; ---- output ------------------------------------------------------------
c_write:
        jcxz    c_fine
        mov     es, [es:bx + 16]
        call    look
.next:  mov     al, [es:di]
        inc     di
        push    cx
        push    di
        push    es
        call    [state]
        pop     es
        pop     di
        pop     cx
        loop    .next
        call    setcursor
        xor     ax, ax
        ret

int29:  push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    ds
        push    es
        cld
        push    cs
        pop     ds
        push    ax
        call    look
        pop     ax
        call    [state]
        call    setcursor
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

; Learn from the BIOS data what the screen is like: programs may have changed
; it. Keeps CX, DI, ES.
look:   push    es
        push    cx
        mov     ax, 0x40
        mov     es, ax
        mov     al, [es:0x4A]
        mov     [cols], al
        mov     bl, [es:0x62]
        mov     [page_], bl
        xor     bh, bh
        shl     bx, 1
        mov     ax, [es:bx + 0x50]
        xchg    al, ah
        mov     [row], ax
        mov     ax, [es:0x4E]
        mov     [vidofs], ax
        mov     al, [es:0x84]           ; since the EGA
        or      al, al
        jnz     .rows
        mov     al, 24
.rows:  mov     [lastrow], al
        mov     byte [snow], 0
        mov     byte [direct], 0
        mov     al, [es:0x49]
        mov     cx, 0xB000
        cmp     al, 7
        je      .text
        cmp     al, 3
        ja      .out
        mov     ch, 0xB8
        cmp     byte [es:0x87], 0       ; no EGA or later
        jne     .text
        cmp     al, 2
        jb      .text
        inc     byte [snow]
.text:  mov     [vidseg], cx
        inc     byte [direct]
.out:   pop     cx
        pop     es
        ret

setcursor:
        mov     dx, [row]
        xchg    dl, dh
        mov     bh, [page_]
        mov     ah, 2
        jmp     bios

; INT 10h, for BIOSes that do not keep registers
bios:   push    si
        push    di
        push    bp
        push    ds
        push    es
        int     0x10
        pop     es
        pop     ds
        pop     bp
        pop     di
        pop     si
        cld
        ret

; Plain text: the character in AL. DOS has expanded the tabs.
st_text:
        cmp     al, 27
        je      .escape
.noesc: cmp     al, 13
        ja      .glyph
        je      .return
        cmp     al, 10
        je      linefeed
        cmp     al, 8
        je      .back
        cmp     al, 7
        je      .bell
.glyph: cmp     byte [direct], 0
        je      .slow
        mov     bl, al
        mov     bh, [attr]
        mov     al, [cols]
        mul     byte [row]
        add     al, [col]
        adc     ah, 0
        shl     ax, 1
        add     ax, [vidofs]
        mov     di, ax
        mov     es, [vidseg]
        cmp     byte [snow], 0
        jne     .careful
        mov     [es:di], bx
        jmp     short .advance
.careful:
        mov     dx, 0x3DA
        mov     ah, bh
        pushf                           ; as the caller had them after
        cli
.in:    in      al, dx                  ; start of a horizontal retrace
        test    al, 1
        jnz     .in
.not:   in      al, dx
        test    al, 1
        jz      .not
        mov     [es:di], bl
.in2:   in      al, dx
        test    al, 1
        jnz     .in2
.not2:  in      al, dx
        test    al, 1
        jz      .not2
        mov     [es:di + 1], ah
        popf
        jmp     short .advance
.slow:  push    ax
        call    setcursor
        pop     ax
        mov     bl, [attr]
        mov     bh, [page_]
        mov     cx, 1
        mov     ah, 9
        call    bios
.advance:
        mov     al, [col]
        inc     ax
        cmp     al, [cols]
        jae     .edge
        mov     [col], al
.ret:   ret
.edge:  cmp     byte [wrap], 0
        je      .ret
        mov     byte [col], 0
        jmp     short linefeed
.escape:
        mov     word [state], st_escape
        ret
.return:
        mov     byte [col], 0
        ret
.back:  cmp     byte [col], 0
        je      .ret
        dec     byte [col]
        ret
.bell:  mov     ax, 0x0E07
        mov     bh, [page_]
        jmp     bios

linefeed:
        mov     al, [row]
        cmp     al, [lastrow]
        jae     .scroll
        inc     byte [row]
        ret
.scroll:
        mov     ax, 0x0601
        xor     cx, cx
        mov     dh, [lastrow]
; Scroll or clear the rows CH to DH from column CL on, AX as for INT 10h
clear:  mov     bh, [attr]
        mov     dl, [cols]
        dec     dl
        cmp     byte [direct], 0
        jne     .go
        xor     bh, bh
.go:    jmp     bios

; After ESC
st_escape:
        cmp     al, '['
        je      .start
        cmp     al, 27
        je      .ret
        mov     word [state], st_text
        jmp     st_text
.start: mov     word [state], st_param
        xor     ax, ax
        mov     [npar], ax
        mov     [number], ax            ; and filled
.ret:   ret

; Inside of a sequence
st_param:
        cmp     al, '0'
        jb      .other
        cmp     al, '9'
        ja      .other
        sub     al, '0'
        mov     bl, al
        mov     al, 10
        mul     byte [number]
        add     al, bl
        mov     [number], al
        mov     byte [filled], 1
        ret
.other: cmp     al, ';'
        je      .next
        cmp     al, '"'
        je      .string
        cmp     al, "'"
        je      .string
        cmp     al, '='
        je      .ret
        cmp     al, '?'
        je      .ret
        ; anything else ends it
        mov     word [state], st_text
        test    byte [filled], 1
        jz      .end
        push    ax
        call    store
        pop     ax
.end:   mov     di, letters
        mov     cx, nletters
        push    cs
        pop     es
        repne   scasb
        jne     st_text.noesc           ; unknown: shown, even if it is an ESC
        sub     di, letters + 1
        shl     di, 1
        mov     al, [params]            ; the usual case: a count, at least 1
        cmp     word [npar], 0
        jne     .given
        mov     al, 0
.given: mov     dl, al                  ; DL = as it is
        or      al, al
        jnz     .one
        inc     ax
.one:   jmp     [di + handlers]
.next:  cmp     byte [filled], 2        ; a string has been stored already
        jne     .store
        mov     byte [filled], 0
        ret
.store: call    store
        mov     byte [filled], 3        ; "33;" is as good as "33;0"
.ret:   ret
.string:
        mov     [quote], al
        mov     word [state], st_string
        ret

st_string:
        cmp     al, [quote]
        je      .end
        jmp     short store.al
.end:   mov     word [state], st_param
        mov     byte [filled], 2
        ret

store:  mov     al, [number]
        mov     word [number], 0
.al:    mov     bx, [npar]
        cmp     bx, MAXPAR
        jae     .ret
        mov     [params + bx], al
        inc     word [npar]
.ret:   ret

letters:        db 'HfABCDsuJKmnhlp'
nletters        equ $ - letters
handlers:       dw a_goto, a_goto, a_up, a_down, a_right, a_left, a_save
                dw a_restore, a_clear, a_eol, a_attr, a_report, a_set, a_reset
                dw a_key

a_goto: dec     ax
        cmp     al, [lastrow]
        ja      .ret                    ; too far down: stay where we are
        mov     [row], al
        mov     al, 0
        cmp     word [npar], 2
        jb      .col
        mov     al, [params + 1]
        or      al, al
        jz      .col
        dec     ax
        cmp     al, [cols]
        jb      .col
        mov     al, [cols]
        dec     ax
.col:   mov     [col], al
.ret:   ret
a_up:   sub     [row], al
        jae     .ret
        mov     byte [row], 0
.ret:   ret
a_down: add     al, [row]
        jc      .last
        cmp     al, [lastrow]
        jbe     .set
.last:  mov     al, [lastrow]
.set:   mov     [row], al
        ret
a_right:
        add     al, [col]
        jc      .last
        cmp     al, [cols]
        jb      .set
.last:  mov     al, [cols]
        dec     ax
.set:   mov     [col], al
        ret
a_left: sub     [col], al
        jae     .ret
        mov     byte [col], 0
.ret:   ret
a_save: mov     ax, [row]
        mov     [saved], ax
        ret
a_restore:
        mov     ax, [saved]
        mov     [row], ax
        ret

a_clear:
        xor     cx, cx
        mov     [row], cx
        mov     dh, [lastrow]
        mov     ax, 0x0600
        jmp     clear
a_eol:  mov     ch, [row]
        mov     dh, ch
        mov     cl, [col]
        mov     ax, 0x0600
        jmp     clear

a_attr: mov     cx, [npar]
        mov     si, params
        or      cx, cx
        jnz     .next
        mov     byte [si], 0
        inc     cx
.next:  lodsb
        mov     bx, attrs
.find:  cmp     al, [bx]
        je      .found
        add     bx, 3
        cmp     bx, attrs_end
        jb      .find
        jmp     short .more
.found: mov     al, [attr]
        and     al, [bx + 1]
        or      al, [bx + 2]
        mov     [attr], al
.more:  loop    .next
        ret
attrs:  db      0, 0, 0x07
        db      1, 0xFF, 0x08
        db      4, 0xF8, 0x01
        db      5, 0xFF, 0x80
        db      7, 0xF8, 0x70
        db      8, 0x88, 0
        db      30, 0xF8, 0, 31, 0xF8, 4, 32, 0xF8, 2, 33, 0xF8, 6
        db      34, 0xF8, 1, 35, 0xF8, 5, 36, 0xF8, 3, 37, 0xF8, 7
        db      40, 0x8F, 0, 41, 0x8F, 0x40, 42, 0x8F, 0x20, 43, 0x8F, 0x60
        db      44, 0x8F, 0x10, 45, 0x8F, 0x50, 46, 0x8F, 0x30, 47, 0x8F, 0x70
attrs_end:

; Cursor position as key presses: ESC [ row ; column R, Return
a_report:
        cmp     dl, 6
        jne     .ret
        push    cs
        pop     es
        mov     di, queue
        mov     [qpos], di
        mov     ax, '[' * 256 + 27
        stosw
        mov     al, [row]
        call    .two
        mov     al, ';'
        stosb
        mov     al, [col]
        call    .two
        mov     ax, 13 * 256 + 'R'
        stosw
        mov     word [qlen], 9
.ret:   ret
.two:   inc     ax
        mov     ah, 0
        mov     cl, 10
        div     cl
        add     ax, '00'
        stosw
        ret

a_set:  mov     dh, 1
        jmp     short a_mode
a_reset:
        mov     dh, 0
a_mode: cmp     dl, 7
        je      .wrap
        cmp     dl, 19
        ja      .ret
        mov     al, dl
        mov     ah, 0
        call    bios
        jmp     look
.wrap:  mov     [wrap], dh
.ret:   ret

; Key redefinition: key, or 0 and its scan code; then what it shall send.
; Each entry in keymem is: length of the text, key, scan code, text
k_none: ret
a_key:  mov     cx, [npar]
        jcxz    k_none
        mov     si, params
        push    cs
        pop     es
        lodsb
        dec     cx
        xor     ah, ah
        or      al, al
        jnz     .key
        jcxz    .ret
        lodsb
        dec     cx
        xchg    al, ah
.key:   mov     dx, ax
        cmp     word [qpos], queue      ; the rest of a text being read is
        je      .scan                   ; gone, as in MS-DOS: it may move
        mov     word [qlen], 0
.scan:  push    si
        push    cx
        call    findkey
        mov     di, 0                   ; DI = size of the old entry
        jc      .room
        mov     al, [bx]
        mov     ah, 0
        add     ax, 3
        mov     di, ax
.room:  mov     ax, keymem + KEYMEM     ; will the new one fit, once the old
        sub     ax, [keyend]            ; one is gone? If not, both stay
        add     ax, di
        jcxz    .fits
        sub     ax, 3
        jb      .full
        cmp     ax, cx
        jb      .full
.fits:  or      di, di
        jz      .new
        mov     ax, di                  ; forget the old text
        mov     di, bx
        mov     si, bx
        add     si, ax
        mov     cx, [keyend]
        sub     cx, si
        rep     movsb
        mov     [keyend], di
.new:   pop     cx
        pop     si
        jcxz    .ret
        mov     di, [keyend]
        mov     ax, di
        add     ax, cx
        add     ax, 3
        cmp     ax, keymem + KEYMEM
        ja      .ret
        mov     [keyend], ax
        mov     al, cl
        stosb
        mov     ax, dx
        stosw
        rep     movsb
.ret:   ret
.full:  pop     cx
        pop     si
        ret

; Entry of key DX: BX; carry if there is none. Keeps DX.
findkey:
        mov     bx, keymem
.next:  cmp     bx, [keyend]
        jae     .none
        cmp     dx, [bx + 1]
        je      .ret
        mov     al, [bx]
        mov     ah, 0
        add     bx, ax
        add     bx, 3
        jmp     .next
.none:  stc
.ret:   ret

; ---- input -------------------------------------------------------------
c_read: jcxz    .ret
        mov     es, [es:bx + 16]
.next:  call    getkey
        stosb
        loop    .next
.ret:   xor     ax, ax
        ret

c_peek: call    waiting
        jz      .none
        mov     bx, [request]
        mov     [es:bx + 13], al
        xor     ax, ax
        ret
.none:  mov     ax, 0x0200
        ret

c_flush:
        mov     word [qlen], 0
        mov     byte [broken], 0
.more:  mov     ah, 1
        call    keybios
        jz      .done
        mov     ah, 0
        call    keybios
        jmp     .more
.done:  xor     ax, ax
        ret

; INT 16h with AH = 0 or 1. Extra keys look like the old ones or have their
; own codes, as AL = 0.
keybios:
        or      ah, [xkeys]
        int     0x16
        pushf                           ; ZF: a key waits (only for AH = 1)
        cmp     al, 0xE0
        jne     .ok
        or      ah, ah
        jz      .ok
        mov     al, 0
.ok:    popf
        ret

; Is there a byte to read? ZF set if not, else it is in AL.
waiting:
        mov     al, 3
        cmp     byte [broken], 0
        jne     .ret
        cmp     word [qlen], 0
        je      .bios
        push    bx
        mov     bx, [qpos]
        mov     al, [bx]
        pop     bx
        ret
.bios:  mov     ah, 1
        call    keybios
        jz      .ret
        or      ax, ax                  ; what Ctrl-Break leaves is no key
        jnz     .key
        mov     ah, 0
        call    keybios
        jmp     .bios
.key:   push    bx
        push    dx
        call    lookup
        jc      .plain
        mov     al, [bx + 3]
.plain: pop     dx
        pop     bx
        or      ah, 1                   ; clears ZF
.ret:   ret

; AX from INT 16h: redefined? BX = entry, carry if not. Keeps AX.
lookup: push    ax
        or      al, al
        jz      .scan
        mov     ah, 0
.scan:  mov     dx, ax
        call    findkey
        pop     ax
        ret

; Wait for the next byte, return it in AL
getkey: cmp     byte [broken], 0
        je      .queue
        mov     byte [broken], 0
        mov     al, 3
        ret
.queue: cmp     word [qlen], 0
        je      .bios
        mov     bx, [qpos]
        mov     al, [bx]
        inc     word [qpos]
        dec     word [qlen]
        ret
.bios:  mov     ah, 0
        call    keybios
        or      ax, ax
        jz      getkey                  ; Ctrl-Break leaves this
        call    lookup
        jc      .plain
        lea     ax, [bx + 3]            ; its text is the queue now
        mov     [qpos], ax
        mov     al, [bx]
        mov     ah, 0
        mov     [qlen], ax
        jmp     .queue
.plain: or      al, al
        jnz     .ret
        mov     [queue], ah             ; 0, then the scan code
        mov     word [qpos], queue
        mov     word [qlen], 1
.ret:   ret

int1b:  mov     byte [cs:broken], 1
        iret

; ---- screen information ------------------------------------------------
int2f:  cmp     ah, 0x1A
        jne     .chain
        cmp     al, 0
        je      .here
        cmp     al, 1
        je      .info
.chain: jmp     far [cs:old2f]
.here:  mov     al, 0xFF
        iret
.info:  push    bx                      ; DS:DX = packet, CL = function
        push    cx
        push    dx
        push    si
        push    di
        push    ds
        push    es
        push    ds
        pop     es
        mov     di, dx
        push    cs
        pop     ds
        cld
        call    display
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        push    bp
        mov     bp, sp
        or      ax, ax
        mov     al, 1                   ; what AX=1A01h returns is not documented
        jz      .fine
        or      byte [bp + 6], 1
        pop     bp
        iret
.fine:  and     byte [bp + 6], 0xFE
        pop     bp
        iret

c_unknown:
        mov     ax, 0x8003
        ret
c_generic:
        mov     cx, [es:bx + 13]
        cmp     cl, 3
        jne     c_unknown
        mov     cl, ch
        les     di, [es:bx + 19]
; Function CL = 7Fh: get, 5Fh: set, packet at ES:DI. AX = driver status.
display:
        cmp     byte [es:di], 0
        jne     c_unknown
        cmp     word [es:di + 2], 14
        jne     c_unknown
        cmp     cl, 0x5F
        je      .set
        cmp     cl, 0x7F
        jne     c_unknown
.get:   call    look
        push    es
        mov     ax, 0x40
        mov     es, ax
        mov     dl, [es:0x49]           ; mode
        mov     dh, [es:0x65]           ; bit 5: text blinks
        pop     es
        mov     word [es:di + 4], 1     ; bright backgrounds, no blinking
        mov     si, modes
.find:  cmp     dl, [si]
        je      .found
        add     si, 8
        cmp     si, modes_end
        jb      .find
        jmp     c_unknown
.found: inc     si
        lodsb                           ; 1 = text, 2 = graphics
        mov     ah, 0
        mov     [es:di + 6], ax
        test    dh, 0x20
        jz      .size
        dec     ax
        jnz     .size
        mov     [es:di + 4], ax
.size:
        lodsw
        mov     [es:di + 8], ax
        lodsw
        mov     [es:di + 10], ax
        lodsw
        mov     [es:di + 12], ax
        mov     al, [cols]
        mov     ah, 0
        mov     [es:di + 14], ax
        mov     al, [lastrow]
        inc     ax
        mov     [es:di + 16], ax
        xor     ax, ax
        ret

.set:   mov     bx, [es:di + 14]        ; columns
        cmp     byte [es:di + 6], 1
        jne     .graphics
        mov     ax, 0x0003
        cmp     bx, 80
        je      .lines
        mov     al, 1
        cmp     bx, 40
        jne     c_unknown
.lines: mov     cx, [es:di + 16]        ; 25, or 43 and 50 with the small font
        push    ax
        mov     ax, 0x1202              ; a VGA: 400 lines from the next mode on,
        cmp     cx, 43                  ; 350 for 43
        jne     .scan
        dec     ax
.scan:  mov     bl, 0x30
        call    bios
        pop     ax
        call    bios
        cmp     cx, 25
        je      .setok
        push    cx
        mov     ax, 0x1112
        mov     bl, 0
        call    bios
        call    look
        pop     cx
        mov     al, [lastrow]
        mov     ah, 0
        inc     ax
        cmp     ax, cx
        jne     c_unknown
.setok: xor     ax, ax
        ret
.graphics:
        mov     si, modes
.try:   cmp     byte [si + 1], 2
        jne     .no
        mov     ax, [si + 2]
        cmp     ax, [es:di + 8]
        jne     .no
        mov     ax, [si + 4]
        cmp     ax, [es:di + 10]
        jne     .no
        mov     ax, [si + 6]
        cmp     ax, [es:di + 12]
        je      .mode
.no:    add     si, 8
        cmp     si, modes_end
        jb      .try
        jmp     c_unknown
.mode:  mov     al, [si]
        mov     ah, 0
        call    bios
        jmp     .setok

%macro mode 5           ; number, kind, colours, width, height in pixels
        db      %1, %2
        dw      %3, %4, %5
%endmacro
modes:  mode    0, 1, 16, 0xFFFF, 0xFFFF
        mode    1, 1, 16, 0xFFFF, 0xFFFF
        mode    2, 1, 16, 0xFFFF, 0xFFFF
        mode    3, 1, 16, 0xFFFF, 0xFFFF
        mode    4, 2, 4, 320, 200
        mode    5, 2, 4, 320, 200
        mode    6, 2, 2, 640, 200
        mode    7, 1, 0, 0xFFFF, 0xFFFF
        mode    0x0D, 2, 16, 320, 200
        mode    0x0E, 2, 16, 640, 200
        mode    0x0F, 2, 2, 640, 350
        mode    0x10, 2, 16, 640, 350
        mode    0x11, 2, 2, 640, 480
        mode    0x12, 2, 16, 640, 480
        mode    0x13, 2, 256, 320, 200
modes_end:

; ---- start-up: what follows is overwritten by the buffers --------------
        align   2, db 0
params  equ     $
queue   equ     params + MAXPAR
keymem  equ     queue + QUEUE
resident equ    keymem + KEYMEM

c_init: mov     word [es:bx + 14], resident
        mov     [es:bx + 16], cs
        lds     si, [es:bx + 18]        ; options
.next:  lodsb
        cmp     al, 13
        je      .end
        cmp     al, 10
        je      .end
        cmp     al, '/'
        jne     .next
        lodsb
        and     al, 0xDF
        cmp     al, 'X'
        jne     .next
        mov     byte [cs:xkeys], 0x10
        jmp     .next
.end:   push    cs
        pop     ds
        cmp     byte [xkeys], 0         ; does this BIOS know the extra keys?
        je      .vectors
        mov     ah, 0x12
        mov     al, 0xFF
        int     0x16
        cmp     ax, 0x12FF              ; an XT returns this unchanged
        jne     .vectors
        mov     byte [xkeys], 0
.vectors:
        xor     ax, ax
        mov     es, ax
        mov     al, [es:0x496]
        and     al, 0x10
        or      [xkeys], al
        mov     ax, 0x352F
        int     0x21
        mov     [old2f], bx
        mov     [old2f + 2], es
        mov     dx, int2f
        mov     ax, 0x252F
        int     0x21
        mov     dx, int29
        mov     ax, 0x2529
        int     0x21
        mov     dx, int1b
        mov     ax, 0x251B
        int     0x21
        xor     ax, ax
        ret
