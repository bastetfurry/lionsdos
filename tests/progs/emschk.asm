; SPDX-License-Identifier: GPL-3.0-only
; EMSCHK: calls the functions of LIM EMS 4.0, the wrong ways too, and prints
; what the EMM answers, one line each: its name, AH and the registers that
; function returns. For comparing EMMs (tests/test_ems.py: LTEMS.KMD with
; the Lo-tech board's LTEMM.EXE). What the specification leaves to the EMM
; is not printed (sizes of saved maps, the OS/E key). Needs 128 free pages
; of 16 KB, as on a 2 MB board.
        cpu     8086
        org     0x100

S_AL    equ     1                       ; what a line shows besides AH
S_BX    equ     2
S_CX    equ     4
S_DX    equ     8

; t "name", AX, BX, CX, DX, what: INT 67h with them, SI = [r_si], DI =
; [r_di]; the results in o_ax ... and printed
%macro t 6
        mov     ax, %2
        mov     [r_ax], ax
        mov     ax, %3
        mov     [r_bx], ax
        mov     ax, %4
        mov     [r_cx], ax
        mov     ax, %5
        mov     [r_dx], ax
        mov     byte [show], %6
        call    try
        db      %1, 0
%endmacro

; say "text": a line of its own
%macro say 1
        call    text
        db      %1, 13, 10, 0
%endmacro

        jmp     start

r_ax:   dw 0
r_bx:   dw 0
r_cx:   dw 0
r_dx:   dw 0
r_si:   dw 0
r_di:   dw 0
o_ax:   dw 0
o_bx:   dw 0
o_cx:   dw 0
o_dx:   dw 0
show:   db 0
frame:  dw 0
h1:     dw 0
h2:     dw 0
h3:     dw 0
key:    dd 0
seen:   dw 0
seg_:   dw 0

try:    pop     si                      ; the name behind the call
        call    puts
        push    si
        call    text
        db      ': ', 0
        mov     ax, [r_ax]
        mov     bx, [r_bx]
        mov     cx, [r_cx]
        mov     dx, [r_dx]
        mov     si, [r_si]
        mov     di, [r_di]
        push    ds
        push    es
        int     0x67
        pop     es
        pop     ds
        mov     [o_ax], ax
        mov     [o_bx], bx
        mov     [o_cx], cx
        mov     [o_dx], dx
        mov     al, ah
        call    hex2
        test    byte [show], S_AL
        jz      .bx
        call    text
        db      ' AL=', 0
        mov     al, [o_ax]
        call    hex2
.bx:    test    byte [show], S_BX
        jz      .cx
        call    text
        db      ' BX=', 0
        mov     ax, [o_bx]
        call    hex4
.cx:    test    byte [show], S_CX
        jz      .dx
        call    text
        db      ' CX=', 0
        mov     ax, [o_cx]
        call    hex4
.dx:    test    byte [show], S_DX
        jz      .nl
        call    text
        db      ' DX=', 0
        mov     ax, [o_dx]
        call    hex4
.nl:    call    crlf
        ret

; the word at the start of window AL: printed
peek:   push    es
        push    ax
        call    text
        db      ' w', 0
        pop     ax
        push    ax
        add     al, '0'
        call    putc
        call    text
        db      '=', 0
        pop     ax
        call    winseg
        mov     ax, [es:0]
        call    hex4
        pop     es
        ret

; the word BX to the start of window AL
poke:   push    es
        call    winseg
        mov     [es:0], bx
        pop     es
        ret

winseg: mov     ah, 0                   ; ES = window AL's segment
        mov     cl, 10
        shl     ax, cl
        add     ax, [frame]
        mov     es, ax
        ret

; CX bytes from buf: printed
dump:   mov     si, buf
dumpat: push    cx                      ; CX bytes at SI: printed
        call    text
        db      ' ', 0
        lodsb
        call    hex2
        pop     cx
        loop    dumpat
        jmp     crlf

text:   push    bp                      ; the text behind the call
        mov     bp, sp
        push    si
        mov     si, [bp + 2]
        call    puts
        mov     [bp + 2], si
        pop     si
        pop     bp
        ret
puts:   lodsb                           ; DS:SI up to 0, SI behind it
        or      al, al
        jz      .ret
        call    putc
        jmp     puts
.ret:   ret
crlf:   mov     al, 13
        call    putc
        mov     al, 10
putc:   push    dx
        push    ax
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     ax
        pop     dx
        ret
hex4:   push    ax
        mov     al, ah
        call    hex2
        pop     ax
hex2:   push    ax
        mov     cl, 4
        shr     al, cl
        call    .digit
        pop     ax
.digit: and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 7
.put:   jmp     putc

start:  mov     ax, 0x3567              ; an EMM?
        int     0x21
        mov     di, 10
        mov     si, emmname
        mov     cx, 8
        repe    cmpsb
        push    cs
        pop     es
        je      .emm
        say     'no EMM'
        mov     ax, 0x4C01
        int     0x21
.emm:   mov     word [r_si], buf
        mov     word [r_di], buf

        t       '40 status', 0x4000, 0, 0, 0, 0
        t       '41 page frame', 0x4100, 0, 0, 0, S_BX
        mov     ax, [o_bx]
        mov     [frame], ax
        t       '42 pages', 0x4200, 0, 0, 0, S_BX | S_DX
        t       '46 version', 0x4600, 0, 0, 0, S_AL
        t       '4B handles', 0x4B00, 0, 0, 0, S_BX
        t       '4C system handle', 0x4C00, 0, 0, 0, S_BX
        t       '43 0 pages', 0x4300, 0, 0, 0, 0
        t       '43 200 pages', 0x4300, 200, 0, 0, 0
        t       '43 4 pages', 0x4300, 4, 0, 0, S_DX
        mov     ax, [o_dx]
        mov     [h1], ax
        t       '43 125 pages', 0x4300, 125, 0, 0, 0
        t       '4C', 0x4C00, 0, 0, [h1], S_BX
        t       '4C handle 200', 0x4C00, 0, 0, 200, 0
        t       '4C handle 5', 0x4C00, 0, 0, 5, 0
        t       '4B', 0x4B00, 0, 0, 0, S_BX
        t       '42', 0x4200, 0, 0, 0, S_BX | S_DX

        t       '44 page 0 to 0', 0x4400, 0, 0, [h1], 0
        t       '44 window 4', 0x4404, 0, 0, [h1], 0
        t       '44 page 4', 0x4400, 4, 0, [h1], 0
        t       '44 handle 200', 0x4400, 0, 0, 200, 0
        t       '44 none to 1', 0x4401, 0xFFFF, 0, [h1], 0
        mov     al, 0                   ; pages 0 to 3 marked A0 to A3
        mov     bx, 0xA0A0
        call    poke
        t       '44 page 1 to 0', 0x4400, 1, 0, [h1], 0
        mov     al, 0
        mov     bx, 0xA1A1
        call    poke
        t       '44 page 2 to 0', 0x4400, 2, 0, [h1], 0
        mov     al, 0
        mov     bx, 0xA2A2
        call    poke
        t       '44 page 3 to 0', 0x4400, 3, 0, [h1], 0
        mov     al, 0
        mov     bx, 0xA3A3
        call    poke
        t       '44 page 0 to 1', 0x4401, 0, 0, [h1], 0
        t       '44 page 2 to 3', 0x4403, 2, 0, [h1], 0
        t       '44 page 1 to 2', 0x4402, 1, 0, [h1], 0
        call    text
        db      'frame', 0
        call    peeks

        t       '47 save', 0x4700, 0, 0, [h1], 0
        t       '47 again', 0x4700, 0, 0, [h1], 0
        t       '45 while saved', 0x4500, 0, 0, [h1], 0
        t       '44 page 1 to 1', 0x4401, 1, 0, [h1], 0
        t       '48 restore', 0x4800, 0, 0, [h1], 0
        t       '48 again', 0x4800, 0, 0, [h1], 0
        t       '47 handle 200', 0x4700, 0, 0, 200, 0
        call    text
        db      'frame', 0
        call    peeks

        t       '4E03 size', 0x4E03, 0, 0, 0, 0
        t       '4E00 get', 0x4E00, 0, 0, 0, 0
        t       '44 page 3 to 1', 0x4401, 3, 0, [h1], 0
        t       '4E01 set', 0x4E01, 0, 0, 0, 0
        call    text
        db      'frame', 0
        call    peeks
        mov     word [r_di], buf2
        t       '4E02 get and set', 0x4E02, 0, 0, 0, 0
        mov     word [r_di], buf
        t       '4E04', 0x4E04, 0, 0, 0, 0
        mov     byte [buf], 0x99        ; a page that is not there
        t       '4E01 bad', 0x4E01, 0, 0, 0, 0

        t       '4F02 size 2', 0x4F02, 2, 0, 0, 0
        t       '4F02 size 5', 0x4F02, 5, 0, 0, 0
        mov     word [list], 2          ; windows 1 and 3
        mov     ax, [frame]
        add     ax, 0x400
        mov     [list + 2], ax
        add     ax, 0x800
        mov     [list + 4], ax
        mov     word [r_si], list
        t       '4F00 get 1 3', 0x4F00, 0, 0, 0, 0
        mov     word [r_si], buf
        t       '44 page 0 to 3', 0x4403, 0, 0, [h1], 0
        t       '44 page 0 to 1', 0x4401, 0, 0, [h1], 0
        t       '4F01 set', 0x4F01, 0, 0, 0, 0
        call    text
        db      'frame', 0
        call    peeks
        mov     ax, [frame]
        inc     ax
        mov     [list + 2], ax
        mov     word [r_si], list
        t       '4F00 bad segment', 0x4F00, 0, 0, 0, 0
        mov     word [r_si], buf
        t       '44 page 256', 0x4400, 256, 0, [h1], 0

        mov     word [list], 3          ; pages 3 2 1 0 to windows 0 1 2 3
        mov     word [list + 2], 0
        mov     word [list + 4], 2
        mov     word [list + 6], 1
        mov     word [list + 8], 1
        mov     word [list + 10], 2
        mov     word [list + 12], 0
        mov     word [list + 14], 3
        mov     word [r_si], list
        t       '5000', 0x5000, 0, 4, [h1], 0
        call    text
        db      'frame', 0
        call    peeks
        mov     ax, [frame]             ; by segments: 0 1 2 3
        mov     word [list], 0
        mov     [list + 2], ax
        mov     word [list + 4], 1
        add     ax, 0x400
        mov     [list + 6], ax
        mov     word [list + 8], 2
        add     ax, 0x400
        mov     [list + 10], ax
        mov     word [list + 12], 3
        add     ax, 0x400
        mov     [list + 14], ax
        t       '5001', 0x5001, 0, 4, [h1], 0
        call    text
        db      'frame', 0
        call    peeks
        mov     word [list + 2], 7
        t       '5000 window 7', 0x5000, 0, 2, [h1], 0
        mov     word [list + 2], 0
        mov     word [list], 9
        t       '5000 page 9', 0x5000, 0, 2, [h1], 0
        t       '5002', 0x5002, 0, 2, [h1], 0
        t       '5000 handle 200', 0x5000, 0, 2, 200, 0
        mov     word [r_si], buf

        t       '51 to 6', 0x5100, 6, 0, [h1], S_BX
        t       '4C', 0x4C00, 0, 0, [h1], S_BX
        t       '42', 0x4200, 0, 0, 0, S_BX | S_DX
        t       '44 page 5 to 0', 0x4400, 5, 0, [h1], 0
        t       '51 to 2', 0x5100, 2, 0, [h1], S_BX
        t       '4C', 0x4C00, 0, 0, [h1], S_BX
        t       '44 page 2 to 0', 0x4400, 2, 0, [h1], 0
        t       '44 page 0 to 0', 0x4400, 0, 0, [h1], 0
        t       '44 page 1 to 1', 0x4401, 1, 0, [h1], 0
        call    text
        db      'frame', 0
        call    peeks
        t       '51 to 200', 0x5100, 200, 0, [h1], 0
        t       '51 to 4', 0x5100, 4, 0, [h1], S_BX
        t       '51 handle 200', 0x5100, 4, 0, 200, 0
        t       '51 to 0', 0x5100, 0, 0, [h1], S_BX
        t       '4C', 0x4C00, 0, 0, [h1], S_BX
        t       '51 to 4', 0x5100, 4, 0, [h1], S_BX

        t       '5200 get', 0x5200, 0, 0, [h1], S_AL
        t       '5201 volatile', 0x5201, 0, 0, [h1], 0
        t       '5201 non-volatile', 0x5201, 1, 0, [h1], 0
        t       '5201 2', 0x5201, 2, 0, [h1], 0
        t       '5202 capability', 0x5202, 0, 0, 0, S_AL
        t       '5200 handle 200', 0x5200, 0, 0, 200, 0
        t       '5203', 0x5203, 0, 0, [h1], 0

        mov     word [r_si], name1
        t       '5301 name', 0x5301, 0, 0, [h1], 0
        mov     word [r_di], buf
        t       '5300 get', 0x5300, 0, 0, [h1], 0
        mov     cx, 8
        call    dump
        t       '43 2 pages', 0x4300, 2, 0, 0, S_DX
        mov     ax, [o_dx]
        mov     [h2], ax
        t       '5301 same name', 0x5301, 0, 0, [h2], 0
        t       '5301 same name, same handle', 0x5301, 0, 0, [h1], 0
        mov     word [r_si], name2
        t       '5301 other name', 0x5301, 0, 0, [h2], 0
        mov     word [r_si], name1
        t       '5401 find', 0x5401, 0, 0, 0, S_DX
        mov     word [r_si], name3
        t       '5401 not there', 0x5401, 0, 0, 0, 0
        mov     word [r_si], name0
        t       '5401 no name', 0x5401, 0, 0, 0, 0
        t       '5400 directory', 0x5400, 0, 0, 0, S_AL
        mov     cl, [o_ax]
        mov     ch, 0
        mov     ax, 10
        mul     cx
        xchg    ax, cx
        call    dump
        t       '5402 handles', 0x5402, 0, 0, 0, S_BX
        t       '5403', 0x5403, 0, 0, 0, 0
        t       '5302', 0x5302, 0, 0, [h1], 0
        t       '5300 handle 200', 0x5300, 0, 0, 200, 0
        mov     word [r_si], name1
        t       '45 h2', 0x4500, 0, 0, [h2], 0
        t       '4D all', 0x4D00, 0, 0, 0, S_BX
        mov     cx, [o_bx]
        shl     cx, 1
        shl     cx, 1
        call    dump
        mov     word [r_si], buf

        call    moves

        t       '5800 array', 0x5800, 0, 0, 0, S_CX
        mov     cx, 16
        call    dump
        t       '5801 entries', 0x5801, 0, 0, 0, S_CX
        t       '5802', 0x5802, 0, 0, 0, 0
        t       '5900 hardware', 0x5900, 0, 0, 0, 0
        call    text                    ; (not the save area's size)
        db      ' raw page, alternate sets', 0
        mov     si, buf
        mov     cx, 4
        call    dumpat
        call    text
        db      ' DMA sets, channel', 0
        mov     si, buf + 6
        mov     cx, 4
        call    dumpat
        t       '5901 raw pages', 0x5901, 0, 0, 0, S_BX | S_DX
        t       '5A00 0 pages', 0x5A00, 0, 0, 0, S_DX
        mov     ax, [o_dx]
        mov     [h3], ax
        t       '4C', 0x4C00, 0, 0, [h3], S_BX
        t       '45', 0x4500, 0, 0, [h3], 0
        t       '5A01 3 raw pages', 0x5A01, 3, 0, 0, S_DX
        mov     ax, [o_dx]
        mov     [h3], ax
        t       '4C', 0x4C00, 0, 0, [h3], S_BX
        t       '45', 0x4500, 0, 0, [h3], 0
        t       '5B03 allocate set', 0x5B03, 0, 0, 0, S_BX
        t       '5B05 allocate DMA set', 0x5B05, 0, 0, 0, S_BX
        t       '5B09', 0x5B09, 0, 0, 0, 0

        call    jumps

        t       '5D00 enable', 0x5D00, 0, 0, 0, 0
        mov     ax, [o_bx]
        mov     [key], ax
        mov     ax, [o_cx]
        mov     [key + 2], ax
        t       '5D01 wrong key', 0x5D01, 0, 0, 0, 0
        t       '5D01 disable', 0x5D01, [key], [key + 2], 0, 0
        t       '5901 disabled', 0x5901, 0, 0, 0, 0
        t       '5B02 disabled', 0x5B02, 0, 0, 0, 0
        t       '5D00 enable', 0x5D00, [key], [key + 2], 0, 0
        t       '5901', 0x5901, 0, 0, 0, 0
        t       '5D02 return key', 0x5D02, [key], [key + 2], 0, 0
        t       '5D03', 0x5D03, 0, 0, 0, 0

        t       '45 h1', 0x4500, 0, 0, [h1], 0
        t       '45 again', 0x4500, 0, 0, [h1], 0
        t       '45 handle 0', 0x4500, 0, 0, 0, 0
        t       '4B', 0x4B00, 0, 0, 0, S_BX
        t       '42', 0x4200, 0, 0, 0, S_BX | S_DX
        t       '49', 0x4900, 0, 0, 0, 0
        t       '4A', 0x4A00, 0, 0, 0, 0
        t       '5E', 0x5E00, 0, 0, 0, 0
        t       '3F', 0x3F00, 0, 0, 0, 0
        t       '5C warm boot', 0x5C00, 0, 0, 0, 0
        mov     ax, 0x4C00
        int     0x21

; the first word of each window
peeks:  xor     ax, ax
.win:   push    ax
        call    peek
        pop     ax
        inc     ax
        cmp     al, 4
        jb      .win
        jmp     crlf

; ---- 57h ----------------------------------------------------------------

; the move's description: len, from (type, handle, offset, segment/page),
; to (the same)
%macro mv 9
        mov     word [mov_], (%1) & 0xFFFF
        mov     word [mov_ + 2], (%1) >> 16
        mov     byte [mov_ + 4], %2
        mov     ax, %3
        mov     [mov_ + 5], ax
        mov     word [mov_ + 7], %4
        mov     ax, %5
        mov     [mov_ + 9], ax
        mov     byte [mov_ + 11], %6
        mov     ax, %7
        mov     [mov_ + 12], ax
        mov     word [mov_ + 14], %8
        mov     ax, %9
        mov     [mov_ + 16], ax
%endmacro

moves:  mov     word [r_si], mov_
        mov     di, buf                 ; 0 1 2 ... 255 in buf
        xor     ax, ax
.fill:  stosb
        inc     al
        jnz     .fill
        ; buf to page 0 at 3FF0h, over into page 1
        mv      256, 0, 0, buf, cs, 1, [h1], 0x3FF0, 0
        t       '5700 to EMS', 0x5700, 0, 0, 0, 0
        mv      32, 1, [h1], 0x3FF0, 0, 0, 0, buf2, cs
        t       '5700 back', 0x5700, 0, 0, 0, 0
        mov     si, buf2
        mov     cx, 32
        call    dumpat
        ; across into page 1: its start
        mv      16, 1, [h1], 0, 1, 0, 0, buf2, cs
        t       '5700 page 1', 0x5700, 0, 0, 0, 0
        mov     si, buf2
        mov     cx, 16
        call    dumpat
        ; overlapping, up by 3 in the same handle
        mv      8, 1, [h1], 0x3FFE, 0, 1, [h1], 0x0001, 1
        t       '5700 up, overlapping', 0x5700, 0, 0, 0, 0
        mv      16, 1, [h1], 0x3FF8, 0, 0, 0, buf2, cs
        t       '5700 back', 0x5700, 0, 0, 0, 0
        mov     si, buf2
        mov     cx, 16
        call    dumpat
        ; and down by 5
        mv      8, 1, [h1], 0x3FFC, 0, 1, [h1], 0x3FF7, 0
        t       '5700 down, overlapping', 0x5700, 0, 0, 0, 0
        mv      16, 1, [h1], 0x3FF4, 0, 0, 0, buf2, cs
        t       '5700 back', 0x5700, 0, 0, 0, 0
        mov     si, buf2
        mov     cx, 16
        call    dumpat
        ; below 1 MB, overlapping
        mv      8, 0, 0, buf + 2, cs, 0, 0, buf + 4, cs
        t       '5700 below 1 MB, overlapping', 0x5700, 0, 0, 0, 0
        mov     si, buf
        mov     cx, 12
        call    dumpat
        ; exchange
        mv      4, 0, 0, buf, cs, 1, [h1], 0, 1
        t       '5701 exchange', 0x5701, 0, 0, 0, 0
        mov     si, buf
        mov     cx, 4
        call    dumpat
        mv      8, 1, [h1], 0, 0, 1, [h1], 4, 0
        t       '5701 overlapping', 0x5701, 0, 0, 0, 0
        mv      0, 0, 0, buf, cs, 0, 0, buf, cs
        t       '5700 0 bytes', 0x5700, 0, 0, 0, 0
        mv      0x100001, 0, 0, 0, 0x2000, 0, 0, 0, 0x4000
        t       '5700 past 1 MB long', 0x5700, 0, 0, 0, 0
        mv      16, 2, 0, buf, cs, 0, 0, buf2, cs
        t       '5700 type 2', 0x5700, 0, 0, 0, 0
        mv      16, 0, 0, buf, cs, 1, [h1], 0x4000, 0
        t       '5700 offset 4000', 0x5700, 0, 0, 0, 0
        mv      16, 0, 0, buf, cs, 1, 200, 0, 0
        t       '5700 handle 200', 0x5700, 0, 0, 0, 0
        mv      16, 0, 0, buf, cs, 1, [h1], 0, 4
        t       '5700 page 4', 0x5700, 0, 0, 0, 0
        mv      0x10001, 0, 0, 0, 0x2000, 1, [h1], 0, 0
        t       '5700 more than the handle', 0x5700, 0, 0, 0, 0
        mv      0x10000, 0, 0, 0, 0x2000, 1, [h1], 0, 0
        t       '5700 all of the handle', 0x5700, 0, 0, 0, 0
        mv      16, 0, 0, 8, 0xFFFF, 0, 0, buf, cs
        t       '5700 past 1 MB', 0x5700, 0, 0, 0, 0
        mov     ax, [frame]
        add     ax, 0x800
        mov     [seg_], ax
        mv      16, 0, 0, 0, [seg_], 1, [h1], 0, 0
        t       '5700 the frame', 0x5700, 0, 0, 0, 0
        sub     word [seg_], 0x801
        mv      32, 0, 0, 0, [seg_], 1, [h1], 0, 0
        t       '5700 into the frame', 0x5700, 0, 0, 0, 0
        mv      16, 0, 0, 0, [seg_], 1, [h1], 0, 0
        t       '5700 up to the frame', 0x5700, 0, 0, 0, 0
        mv      16, 1, [h1], 0, 0, 0, 0, 0, [seg_]
        t       '5700 from EMS up to the frame', 0x5700, 0, 0, 0, 0
        mv      17, 1, [h1], 0, 0, 0, 0, 0, [seg_]
        t       '5700 from EMS into the frame', 0x5700, 0, 0, 0, 0
        t       '5702', 0x5702, 0, 0, 0, 0
        mov     word [r_si], buf
        ret


; ---- 55h, 56h -----------------------------------------------------------

jumps:  t       '5602 stack', 0x5602, 0, 0, 0, 0
        mov     cx, 3                   ; pages 3 2 1 marked C3 C2 C1
.mark:  push    cx
        mov     [r_bx], cx
        mov     word [r_ax], 0x4400
        mov     ax, [h1]
        mov     [r_dx], ax
        mov     byte [show], 0
        call    try
        db      '44', 0
        mov     al, 0
        pop     bx
        push    bx
        mov     bh, bl
        or      bx, 0xC0C0
        call    poke
        pop     cx
        loop    .mark
        t       '44 page 0 to 0', 0x4400, 0, 0, [h1], 0
        mov     word [list], 2          ; page 2 to window 0
        mov     word [list + 2], 0
        mov     word [jmp_], .jumped
        mov     [jmp_ + 2], cs
        mov     byte [jmp_ + 4], 1
        mov     word [jmp_ + 5], list
        mov     [jmp_ + 7], cs
        mov     ax, 0x5500
        mov     dx, [h1]
        mov     si, jmp_
        int     0x67
        push    ax
        call    text
        db      '5500: not there, ', 0
        pop     ax
        mov     al, ah
        call    hex2
        call    crlf
        jmp     .call
.jumped:
        push    ax
        call    text
        db      '5500: there, ', 0
        pop     ax
        mov     al, ah
        call    hex2
        mov     al, 0
        call    peek
        call    crlf
.call:  mov     word [list2], 3         ; page 3 to window 0 for the call,
        mov     word [list2 + 2], 0     ; page 1 afterwards
        mov     word [list3], 1
        mov     word [list3 + 2], 0
        mov     word [call_], .called
        mov     [call_ + 2], cs
        mov     byte [call_ + 4], 1
        mov     word [call_ + 5], list2
        mov     [call_ + 7], cs
        mov     byte [call_ + 9], 1
        mov     word [call_ + 10], list3
        mov     [call_ + 12], cs
        mov     word [r_si], call_
        t       '5600 call', 0x5600, 0, 0, [h1], 0
        call    text
        db      ' seen there', 0
        mov     ax, [seen]
        call    hex4
        call    text
        db      ', afterwards', 0
        mov     al, 0
        call    peek
        call    crlf
        mov     word [call_ + 5], list4 ; a bad map: not called
        mov     word [list4], 9
        mov     word [list4 + 2], 0
        mov     word [seen], 0
        t       '5600 bad page', 0x5600, 0, 0, [h1], 0
        call    text
        db      ' seen there', 0
        mov     ax, [seen]
        call    hex4
        call    crlf
        mov     word [r_si], buf
        ret
.called:
        push    es
        push    ax
        mov     es, [cs:frame]
        mov     ax, [es:0]
        mov     [cs:seen], ax
        pop     ax
        pop     es
        retf

emmname:        db 'EMMXXXX0'
name0:          times 8 db 0
name1:          db 'LIONSDOS'
name2:          db 'SECOND', 0, 0
name3:          db 'NOSUCH', 0, 0
mov_:           times 18 db 0
jmp_:           times 9 db 0
call_:          times 22 db 0
list:           times 16 db 0
list2:          dw 0, 0
list3:          dw 0, 0
list4:          dw 0, 0
buf:            times 256 db 0
buf2:           times 256 db 0
