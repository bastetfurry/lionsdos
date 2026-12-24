; SPDX-License-Identifier: GPL-3.0-only
; INT 33h, call by call: what a mouse driver answers, for test_mouse.py. The
; same on every driver, so that ours can be compared with others.
;
;   MOUSETST                the calls, one line each: AX BX CX DX (SI DI)
;   MOUSETST mode           video mode (hexadecimal), a pattern and the
;                           pointer on it, until a key; then hidden, a key
;   MOUSETST R              the wheel; a key after turning it, three times
;   MOUSETST W              what a program's handler gets, until a key
        cpu     8086
        org     0x100

        mov     si, 0x81
.arg:   lodsb
        cmp     al, ' '
        je      .arg
        cmp     al, 13
        je      calls
        and     al, 0xDF
        cmp     al, 'W'
        je      watch
        cmp     al, 'R'
        je      wheel
        dec     si
        jmp     show

%macro  m 1-5 0, 0, 0, 0                ; a name, then AX BX CX DX
        mov     ax, %2
        mov     bx, %3
        mov     cx, %4
        mov     dx, %5
        call    one
        db      %1, 0
%endmacro

calls:  m       'reset', 0
        m       'where', 3
        m       'move', 4, 0, 100, 50
        m       'where', 3
        m       'beyond', 4, 0, 1000, 1000
        m       'where', 3
        m       'before', 4, 0, -5, -5
        m       'where', 3
        m       'columns', 7, 0, 80, 160
        m       'rows', 8, 0, 120, 40
        m       'where', 3
        m       'beyond', 4, 0, 1000, 1000
        m       'where', 3
        m       'pressed', 5, 0
        m       'released', 6, 1
        m       'moved', 0x0B
        m       'sensitivity', 0x1B
        m       'set it', 0x1A, 20, 30, 100
        m       'sensitivity', 0x1B
        m       'reset', 0x21
        m       'where', 3
        m       'handler', 0x0C, 0, 0x7F, 0x1234
        m       'swap', 0x14, 0, 0x03, 0x5678
        m       'swap', 0x14, 0, 0, 0
        m       'where', 3
        m       'range', 0x26
        m       'page', 0x1E
        mov     ax, 1                   ; the state, saved and back
        int     0x33
        mov     ax, 4
        mov     cx, 320
        mov     dx, 80
        int     0x33
        mov     ax, 0x16
        mov     bx, 1024
        mov     dx, buffer
        int     0x33
        mov     ax, 0
        int     0x33
        mov     ax, 0x17
        mov     bx, 1024
        mov     dx, buffer
        int     0x33
        m       'restored', 3
        mov     ax, 0xB800              ; the pointer in text: on, off
        mov     es, ax
        mov     word [es:10 * 160 + 80], 0x1E41
        mov     ax, 0
        int     0x33
        mov     ax, 4
        mov     cx, 320
        mov     dx, 80
        int     0x33
        call    cell
        mov     ax, 1
        int     0x33
        call    cell
        mov     ax, 2
        int     0x33
        call    cell
        mov     ax, 1                   ; twice off, twice on
        int     0x33
        mov     ax, 2
        int     0x33
        mov     ax, 2
        int     0x33
        mov     ax, 1
        int     0x33
        call    cell
        mov     ax, 1
        int     0x33
        call    cell
        mov     ax, 1
        int     0x33
        call    cell
        mov     ax, 0x10                ; the region without
        mov     cx, 300
        mov     dx, 60
        mov     si, 340
        mov     di, 100
        int     0x33
        call    cell
        mov     ax, 1
        int     0x33
        call    cell
        mov     ax, 0x0A                ; another shape
        xor     bx, bx
        mov     cx, 0x00FF
        mov     dx, 0x4E00
        int     0x33
        call    cell
        mov     ax, 0
        int     0x33
        call    cell
        int     0x20

cell:   mov     ax, [es:10 * 160 + 80]
        call    hex
        ret

one:    mov     si, 0xAAAA
        mov     di, 0x5555
        int     0x33
        pop     si
        push    ds
        pop     es
        push    dx
        push    cx
        push    bx
        push    ax
.name:  lodsb
        or      al, al
        jz      .named
        mov     dl, al
        mov     ah, 2
        int     0x21
        jmp     .name
.named: mov     dl, ' '
        mov     ah, 2
        int     0x21
        pop     ax
        call    hex
        pop     ax
        call    hex
        pop     ax
        call    hex
        pop     ax
        call    hex
        mov     dl, 13
        mov     ah, 2
        int     0x21
        mov     dl, 10
        int     0x21
        jmp     si

; ---- the pointer in a video mode --------------------------------------------

show:   xor     bx, bx
.digit: lodsb
        cmp     al, ' '
        jbe     .mode
        or      al, 0x20
        sub     al, '0'
        cmp     al, 9
        jbe     .add
        sub     al, 'a' - '0' - 10
.add:   shl     bx, 1
        shl     bx, 1
        shl     bx, 1
        shl     bx, 1
        or      bl, al
        jmp     .digit
.mode:  xchg    ax, bx
        xor     ah, ah
        push    ax
        int     0x10
        pop     ax
        mov     dx, 0xB800              ; something to see through
        mov     cx, 4000
        cmp     al, 3
        jbe     .there
        mov     cx, 16384
        cmp     al, 6
        jbe     .there
        mov     dh, 0xB0
        mov     cx, 4000
        cmp     al, 7
        je      .there
        mov     dh, 0xA0
        mov     cx, 38400
.there: mov     es, dx
        xor     di, di
.fill:  add     al, 37
        stosb
        loop    .fill
        xor     ax, ax
        int     0x33
        mov     ax, 1
        int     0x33
        xor     ah, ah
        int     0x16
        mov     ax, 2
        int     0x33
        xor     ah, ah
        int     0x16
        mov     ax, 3
        int     0x10
        int     0x20

; ---- a program's handler ----------------------------------------------------

watch:  xor     ax, ax
        int     0x33
        mov     ax, 0x0C
        mov     cx, 0xFF
        mov     dx, handler
        int     0x33
.next:  cmp     byte [cs:seen], 0
        je      .key
        push    cs
        pop     ds
        mov     cx, 6
        mov     si, got
.word:  lodsw
        call    hex
        loop    .word
        mov     dl, 13
        mov     ah, 2
        int     0x21
        mov     dl, 10
        int     0x21
        mov     byte [seen], 0
.key:   mov     ah, 1
        int     0x16
        jz      .next
        xor     ah, ah
        int     0x16
        xor     ax, ax
        int     0x33
        m       'pressed', 5, 0
        int     0x20

; What a driver with a wheel says of it (CuteMouse's calls), until a key
wheel:  xor     ax, ax
        int     0x33
        m       'wheel', 0x11
        xor     ah, ah                  ; (it is turned now)
        int     0x16
        m       'pressed', 5, 0
        m       'wheel', 5, -1
        m       'again', 5, -1
        xor     ah, ah
        int     0x16
        m       'where', 3
        m       'where', 3
        xor     ah, ah
        int     0x16
        m       'wheel', 6, -1
        int     0x20

handler:
        push    cs
        pop     ds
        cmp     byte [seen], 0
        jne     .ret
        mov     [got], ax
        mov     [got + 2], bx
        mov     [got + 4], cx
        mov     [got + 6], dx
        mov     [got + 8], si
        mov     [got + 10], di
        inc     byte [seen]
.ret:   retf

seen:   db      0
got:    times 6 dw 0

hex:    push    bx
        push    cx
        push    dx
        mov     bx, ax
        mov     cx, 4
.digit: rol     bx, 1
        rol     bx, 1
        rol     bx, 1
        rol     bx, 1
        mov     dl, bl
        and     dl, 15
        add     dl, '0'
        cmp     dl, '9'
        jbe     .out
        add     dl, 7
.out:   mov     ah, 2
        int     0x21
        loop    .digit
        mov     dl, ' '
        int     0x21
        pop     dx
        pop     cx
        pop     bx
        ret

buffer:
