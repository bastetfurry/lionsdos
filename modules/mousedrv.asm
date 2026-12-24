; SPDX-License-Identifier: GPL-3.0-only
; Mouse drivers, INT 33h: six modules from this file, two buttons (MS), three
; (LG) or three and a wheel (WH), at a serial port or the PS/2 port. MOUSE.KMD (mouse.asm) finds
; out which one is right and loads it in its own place.
;
;   MODULE=MOUSE.KMD [/n]               the one that fits
;   MODULE=MSMSESER.KMD [/n]            Microsoft mouse, serial, -DSERIAL
;   MODULE=LGMSESER.KMD [/n]            Logitech's third button, -DSERIAL -DLG
;   MODULE=MSMSEPS2.KMD                 -DPS2
;   MODULE=LGMSEPS2.KMD                 -DPS2 -DLG
;   MODULE=WHMSESER.KMD [/n]            a wheel, -DSERIAL -DWH
;   MODULE=WHMSEPS2.KMD                 -DPS2 -DWH
;
; /n: COM1 to COM4, taken even if no mouse answers there. The BIOS's table
; gives the address; IRQ 4 for the ports at 3xxh, IRQ 3 for the others.
;
; The calls are those of Microsoft's driver, version 7.05, that programs
; use: 00h to 10h, 13h to 17h, 1Ah, 1Bh, 1Eh to 21h, 24h, 26h; with a wheel
; also CuteMouse's for it (its doc/wheelapi.txt), 11h first. The pointer is
; drawn in the text modes, CGA's graphics, EGA's and VGA's (0Dh to 13h).
; What only EGA and VGA need is at the end and not kept without one.
; The mice's protocols and the drawing over EGA's latches are as CuteMouse
; (github.com/davidebreso/ctmouse, GPL version 2 or later) has them.

        cpu     8086
        %include "kmd.inc"

%ifdef WH                               ; a wheel is a button, too
 %define LG
%endif
%ifdef LG
NB      equ     3                       ; buttons
%else
NB      equ     2
%endif

%ifdef SERIAL
 %ifdef WH
        kmd     'WHMSESER', init, exit, 0
 %elifdef LG
        kmd     'LGMSESER', init, exit, 0
 %else
        kmd     'MSMSESER', init, exit, 0
 %endif
%else
 %ifdef WH
        kmd     'WHMSEPS2', init, exit, 0
 %elifdef LG
        kmd     'LGMSEPS2', init, exit, 0
 %else
        kmd     'MSMSEPS2', init, exit, 0
 %endif
%endif

struc F                                 ; the caller's registers, at BP
.ax:    resw 1
.bx:    resw 1
.cx:    resw 1
.dx:    resw 1
.si:    resw 1
.di:    resw 1
.bp:    resw 1
.es:    resw 1
.ds:    resw 1
.iret:  resw 3
endstruc

; ---- the mouse --------------------------------------------------------------

%ifdef SERIAL
; A packet: 1LRyyxxx's high bits, x, y; on a Logitech a fourth byte while the
; middle button is down, 20h for it; with a wheel always a fourth, 10h for
; the button and four bits of the wheel, with their sign
isr:    call    enter
        db      0xBA                    ; MOV DX, the port's address
base:   dw      0
        in      al, dx
        xchg    ax, cx
        mov     al, 0x20
        out     0x20, al
        xchg    ax, cx
        mov     bx, count
        mov     dx, [bx]                ; DL = bytes so far, DH = the first
        test    al, 0x40
        jz      .more
        mov     ah, al                  ; the first one
        mov     al, 1
        mov     [bx], ax
%ifdef LG
        cmp     dl, 3                   ; none after the third: the middle
        jne     .out                    ; button is up
        xor     ax, ax
        jmp     short .middle
%else
        jmp     short .out
%endif
.more:  inc     byte [bx]
        dec     dl
        js      .lost                   ; not in a packet
        jnz     .third
        mov     [xbyte], al
        jmp     short .out
.lost:  mov     byte [bx], 0
        jmp     short .out
.third: dec     dl
%ifdef LG
        jnz     .fourth
%else
        mov     [bx], dl                ; (0)
%endif
        mov     dl, dh
        mov     cl, 4                   ; y, its high bits from the first
        shl     dl, cl
        and     dl, 0xC0
        or      al, dl
        cbw
        xchg    ax, bx                  ; BX = y
        mov     al, dh
        ror     al, 1
        ror     al, 1
        and     ax, 0x00C0
        or      al, [xbyte]
        cbw
        xchg    ax, cx                  ; CX = x, AL = 4
        mov     al, [btn]
        and     al, 4                   ; the middle one as it was
        test    dh, 0x20
        jz      .right
        inc     ax
.right: test    dh, 0x10
        jz      .event
        or      al, 2
.event:
%ifdef LG
 %ifndef WH
        mov     ah, bl                  ; nothing new: then it must be the
        or      ah, cl                  ; middle button that was let go
        jnz     .changed
        cmp     al, [btn]
        jne     .changed
        and     al, 3
 %endif
%endif
.changed:
        call    event
.out:   jmp     leave
%ifdef LG
.fourth:
        mov     byte [bx], 0
%ifdef WH
        mov     ah, al
        and     ah, 0x0F
        xor     ah, 8
        sub     ah, 8
        mov     [turn], ah
        mov     cl, 2
%else
        mov     cl, 3
%endif
        shr     al, cl
.middle:
        and     al, 4
        xor     cx, cx
        xor     bx, bx
        mov     ah, [btn]
        and     ah, 3
        or      al, ah
        jmp     .changed
%endif

%elifdef WH
; IRQ 12, past the BIOS: what it makes of packets of four bytes differs from
; one to the other. The status byte (0 0 y's sign, x's sign, 1 M R L), x, y,
; and with a wheel how far that was turned
isr:    call    enter
        in      al, 0x60
        mov     ah, al
        mov     al, 0x20
        out     0xA0, al
        out     0x20, al
        xor     bx, bx                  ; after two ticks without a byte a
        mov     es, bx                  ; packet begins, should one be lost
        mov     al, [es:0x46C]
        mov     cl, al
        xchg    al, [tick]
        sub     al, cl
        inc     al                      ; (not AH, the byte)
        cmp     al, 1
        ja      .first
        or      bl, [count]
        jnz     .in
.first: test    ah, 8                   ; the first of a packet?
        jz      .out
.in:    mov     [packet + bx], ah
        inc     bx
        cmp     bl, [size]
        jb      .more
        mov     bl, 0
.more:  mov     [count], bl
        jne     .out                    ; (of the compare)
        mov     al, [packet + 3]
        mov     [turn], al
        mov     al, [packet]
        mov     dl, al
        mov     cl, 3
        shl     al, cl
        sbb     bh, bh
        cbw
        mov     bl, [packet + 2]
        neg     bx                      ; (up is more there)
        mov     al, [packet + 1]
        xchg    ax, cx
        xchg    ax, dx
        and     al, 7
        call    event
.out:   jmp     leave

%else
; The BIOS calls this far with four words: the status byte, x, y, 0
ps2:    pushf
        push    cs
        call    .frame
        retf
.frame: call    enter
        mov     al, [bp + F_size + 10]  ; 0 0 y's sign, x's sign, 1 M R L
        mov     dl, al
        mov     cl, 3
        shl     al, cl
        sbb     bh, bh                  ; y's sign
        cbw                             ; x's
        mov     bl, [bp + F_size + 6]
        neg     bx                      ; (up is more there)
        mov     al, [bp + F_size + 8]
        xchg    ax, cx
        xchg    ax, dx
        and     al, (1 << NB) - 1
        call    event
        jmp     leave
%endif

; AL = the buttons (left, right, middle), CX, BX = the way it moved
event:  mov     ah, [btn]
        mov     [btn], al
        xor     ah, al                  ; those that changed
        push    ax
        xor     di, di                  ; DI = what happened: 1 moved
        xchg    ax, bx
        mov     bx, 2
        call    move
        xchg    ax, cx
        xor     bx, bx
        call    move
%ifdef WH
        mov     al, 0
        xchg    al, [turn]
        cbw
        or      al, al
        jz      .still
        add     [wheel], ax
        add     [turned], al
        call    getxy
        mov     [wheel + 2], cx
        mov     [wheel + 4], dx
        or      di, 0x80
.still:
%endif
        pop     ax
        mov     si, press
        mov     dx, 2                   ; its bit: pressed, then released
.each:  mov     bx, si
        push    dx
        shr     al, 1
        jc      .down
        add     bx, 6
        shl     dx, 1
.down:  shr     ah, 1
        jnc     .same
        or      di, dx
        inc     word [bx]
        call    getxy
        mov     [bx + 2], cx
        mov     [bx + 4], dx
.same:  pop     dx
        add     si, 12
        shl     dx, 1
        shl     dx, 1
        cmp     dl, 2 << (2 * NB)
        jb      .each
        and     di, [mask]             ; does the program want to know?
        jz      refresh
        mov     al, 1
        xchg    al, [inuser]            ; (not while it still works on one)
        or      al, al
        jnz     refresh
        call    getall
%ifdef WH
        xchg    bh, [turned]
%endif
        mov     ax, di
        mov     si, [mick]
        mov     di, [mick + 2]
        sti
        call    far [user]
        cli
        cld
        push    cs
        pop     ds
        mov     byte [inuser], 0
; and into REFRESH

; Pointer where it belongs. While that is being done, whoever comes in
; between only leaves word to do it again.
refresh:
        cli
        inc     byte [busy]
        cmp     byte [busy], 1
        jne     .ret
        push    bp
.again: mov     byte [busy], 1
        sti
        call    redraw
        cli
        dec     byte [busy]
        jnz     .again
        pop     bp
.ret:   ret

; AX = the way along x (BX = 0) or y (BX = 2)
move:   or      ax, ax
        jz      .ret
        mov     di, 1
        add     [mick + bx], ax
        cwd                             ; twice as far when it is fast,
        mov     si, ax                  ; taking 16 packets for a second
        xor     si, dx
        sub     si, dx
        push    cx
        mov     cl, 4
        shl     si, cl
        cmp     si, [speed]
        jbe     .slow
        shl     ax, 1
.slow:  dec     cx                      ; times 8
        shl     ax, cl
        pop     cx
        add     ax, [rest + bx]
        cwd
        idiv    word [per8 + bx]
        mov     [rest + bx], dx
        add     ax, [pos + bx]
        jo      .ret
; AX = the new place on an axis, within its range
place:  cmp     ax, [most + bx]
        jle     .max
        mov     ax, [most + bx]
.max:   cmp     ax, [least + bx]
        jge     .min
        mov     ax, [least + bx]
.min:   mov     [pos + bx], ax
move.ret:
        ret

; BX = the buttons, CX, DX = the place as programs see it
getall: mov     bl, [btn]
        xor     bh, bh
getxy:  mov     cx, [pos]
        and     cx, [grain]
        mov     dx, [pos + 2]
        and     dx, [grain + 2]
        ret

; ---- interrupts -------------------------------------------------------------

; All registers but the caller's DS, which takes this call's return address's
; place. BP = the frame, DS = CS; the others as they were.
enter:  push    es
        push    bp
        push    di
        push    si
        push    dx
        push    cx
        push    bx
        push    ax
        mov     bp, sp
        mov     ax, ds
        xchg    ax, [bp + F.ds]
        push    cs
        pop     ds
        cld
        push    ax
        mov     ax, [bp + F.ax]
        ret

int33:  call    enter
        cmp     ax, NFUNCS
        jae     leave
        mov     si, ax
        mov     al, [functions + si]
        shl     ax, 1
        add     ax, f_base
        xchg    ax, si                  ; (AX = the function again)
        call    si
leave:  pop     ax
        pop     bx
        pop     cx
        pop     dx
        pop     si
        pop     di
        pop     bp
        pop     es
        pop     ds
        iret

; A new video mode or character set: the pointer off before it, then as
; after a reset, but for the program's own settings
int10:  or      ah, ah
        jz      .mode
        cmp     ax, 0x4F02
        je      .mode
        cmp     ah, 0x11
        jne     .on
        cmp     al, 0x10
        jb      .on
        cmp     al, 0x20
        jb      .mode
.on:    jmp     far [cs:v10 + 2]
.mode:  push    ax
        mov     ax, 2
        pushf
        push    cs
        call    int33
        pop     ax
        pushf
        call    far [cs:v10 + 2]
        call    enter
        call    setup
        jmp     leave

; ---- INT 33h ----------------------------------------------------------------

; Where each function starts, in words from F_BASE on
%macro fn 1-*
 %rep %0
        db      (%1 - f_base) / 2
 %rotate 1
 %endrep
%endmacro

functions:
        fn      f_reset2, f_show, f_hide, f_get, f_set, f_press
        fn      f_release, f_xrange, f_yrange, f_shape, f_text, f_moved
%ifdef WH
        fn      f_user, f_none, f_none, f_ratio, f_region, f_wheel
%else
        fn      f_user, f_none, f_none, f_ratio, f_region, f_none
%endif
        fn      f_none, f_speed, f_swap, f_size, f_save, f_load
        fn      f_none, f_none, f_sens, f_getsens, f_none, f_none
        fn      f_page, f_stop, f_start, f_reset2, f_none, f_none
        fn      f_version, f_none, f_limits
NFUNCS  equ     $ - functions

f_reset:
        mov     word [bp + F.ax], -1
        mov     word [bp + F.bx], NB
        call    f_hide
        push    cs
        pop     es
        mov     si, defaults
        mov     di, state
        mov     cx, (defaults_end - defaults) / 2
        rep     movsw
        xchg    ax, cx                  ; 0
        stosw                           ; the arrow's tip
        stosw
        mov     cx, 16
        mov     dx, 0xC000              ; DX = the row above
.row:   lodsb                           ; the arrow, and where it or its edge
        mov     ah, al                  ; is, black
        mov     al, 0
        shr     ax, 1
        mov     [di + 32], ax
        mov     bx, ax
        shl     ax, 1
        or      dx, ax
        shr     ax, 1
        or      dx, ax
        shr     ax, 1
        or      dx, ax
        not     dx
        xchg    ax, dx
        stosw
        mov     dx, bx
        loop    .row
        add     di, 32
        mov     cx, (state_end - pointer - 64) / 2
        xor     ax, ax
        rep     stosw
; and into SETUP

; The current video mode: how to draw there, the range, the pointer in the
; middle and hidden
setup:  mov     ax, 0x40
        mov     es, ax
        xor     ax, ax
        mov     [rest], ax
        mov     [rest + 2], ax
        mov     [least], ax
        mov     [least + 2], ax
        mov     [weave], ax
        mov     [drawer], ax            ; no pointer in a mode unknown
        inc     ax
        mov     [hidden], al
        mov     word [around], none
        mov     word [xshift], 0x0300   ; graphics: 1 bit a pixel, 3 bytes
        mov     word [wide], 3
        mov     word [rower], row1
        mov     al, [es:0x49]
        and     al, 0x7F
        mov     cx, [es:0x4A]           ; bytes a line, or columns
        mov     bx, -1                  ; steps down
        mov     dx, bx                  ; and along
        mov     di, 200                 ; lines
        mov     ah, 0xB8
        cmp     al, 7
        je      .mono
        cmp     al, 3
        jbe     .text
        cmp     al, 6
        ja      .vga
        je      .cga
        dec     dx
.cga:   mov     cl, 80
        mov     word [weave], 0x2000
        mov     word [bufoff], 0x1F50   ; behind the even lines
.graph: mov     word [drawer], drawgraph
.set:   mov     [vseg + 1], ah
        mov     [line], cx
        mov     [grain], dx
        mov     [grain + 2], bx
        mov     [high], di
        mov     ax, 640
        cmp     bl, bh                  ; graphics: always as wide
        je      .wide
        mov     ax, cx                  ; text: 8 or 16 a column
        mov     cl, [xshift]
        shl     ax, cl
.wide:  dec     ax
        dec     di
        mov     [most], ax
        mov     [most + 2], di
        inc     ax
        inc     di
        shr     ax, 1
        shr     di, 1
        mov     [pos], ax
        mov     [pos + 2], di
.ret:   ret
none    equ     setup.ret
.vga:   cmp     al, 0x0D
        jb      .set
.tail:  jmp     near vgamode            ; (to .set without EGA or VGA)
.mono:  mov     ah, 0xB0
.text:  mov     bl, 0xF8
        mov     dl, bl
        mov     byte [xshift], 3
        cmp     cl, 40
        ja      .rows
        shl     dx, 1
        inc     byte [xshift]
.rows:  mov     word [drawer], drawtext
        push    ax
        mov     al, [es:0x84]           ; lines - 1; 0 before the EGA
        cbw
        or      al, al
        jz      .old
        inc     ax
        shl     ax, 1
        shl     ax, 1
        shl     ax, 1
        xchg    ax, di
.old:   pop     ax
        jmp     .set

        align   2
f_base:
f_none: ret
        align   2
f_reset2:                               ; (too far away for the table)
        jmp     f_reset
        align   2
f_start:
        jmp     start
        align   2
f_stop: jmp     stop

        align   2
f_show: mov     byte [regionon], 0
        cmp     byte [hidden], 0
        je      none
        dec     byte [hidden]
        jmp     refresh

        align   2
f_hide: inc     byte [hidden]
        jmp     refresh

        align   2
f_get:  call    getall
%ifdef WH
        xor     ax, ax
        xchg    ax, [wheel]
        mov     bh, al
%endif
ret_bcd:
        mov     [bp + F.bx], bx
ret_cd: mov     [bp + F.cx], cx
        mov     [bp + F.dx], dx
        ret

        align   2
f_release:
        mov     si, press + 6
        jmp     short f_press.which
        align   2
f_press:
        mov     si, press
.which: mov     al, [btn]
%ifdef WH
        mov     ah, [wheel]
%endif
        mov     [bp + F.ax], ax
        cmp     bx, NB
        jae     .other
        mov     al, 12
        mul     bl
        add     si, ax
.at:    xor     bx, bx
        xchg    bx, [si]
        mov     cx, [si + 2]
        mov     dx, [si + 4]
        jmp     ret_bcd
.other:
%ifdef WH
        mov     si, wheel               ; button -1
        inc     bx
        jz      .at
%endif
        ret

%ifdef WH
        align   2
f_wheel:
        mov     word [bp + F.ax], 0x574D
        mov     cx, 1
        xor     bx, bx
        jmp     ret_bcd
%endif

        align   2
f_xrange:
        xor     bx, bx
        jmp     short f_yrange.range
        align   2
f_yrange:
        mov     bx, 2
.range: cmp     cx, dx
        jle     .order
        xchg    cx, dx
.order: mov     [least + bx], cx
        mov     [most + bx], dx
        mov     cx, [pos]
        mov     dx, [pos + 2]
        align   2
f_set:  xor     bx, bx
        mov     [rest], bx
        mov     [rest + 2], bx
        xchg    ax, cx
        call    place
        mov     bl, 2
        xchg    ax, dx
        call    place
        jmp     refresh

        align   2
f_shape:
        mov     [pointer - 4], bx
        mov     [pointer - 2], cx
        mov     di, pointer
        mov     cx, 64
        jmp     short f_load.copy

        align   2
f_text: mov     [hardware], bl
        mov     [textand], cx
        mov     [textxor], dx
        or      bl, bl
        jz      again
        mov     ch, cl                  ; the real cursor: its lines
        mov     cl, dl
        mov     ah, 1
        int     0x10
again:  mov     byte [force], 1
        jmp     refresh

        align   2
f_load: mov     di, state
        mov     cx, state_end - state
.copy:  mov     si, dx
        push    es
        pop     ds
        push    cs
        pop     es
        rep     movsb
        push    cs
        pop     ds
        jmp     again

        align   2
f_save: mov     di, dx
        mov     si, state
        mov     cx, state_end - state
        rep     movsb
        ret

        align   2
f_size: mov     word [bp + F.bx], state_end - state
        ret

        align   2
f_moved:
        xor     cx, cx
        xor     dx, dx
        xchg    cx, [mick]
        xchg    dx, [mick + 2]
        jmp     ret_cd

        align   2
f_swap: xchg    cx, [mask]
        xchg    dx, [user]
        mov     ax, es
        xchg    ax, [user + 2]
        mov     [bp + F.es], ax
        jmp     ret_cd

        align   2
f_user: mov     [mask], cx
        mov     [user], dx
        mov     [user + 2], es
        ret

        align   2
f_region:
        mov     [region], cx
        mov     [region + 2], dx
        mov     ax, [bp + F.si]
        mov     [region + 4], ax
        mov     [region + 6], di
        mov     byte [regionon], 1
        jmp     refresh

        align   2
f_speed:
        or      dx, dx
        jnz     .set
        mov     dl, 64
.set:   mov     [speed], dx
        ret

        align   2
f_sens: lea     ax, [bx - 1]            ; 1 to 100 each, else as it was
        cmp     ax, 100
        jae     f_page.ret
        mov     ax, cx
        dec     ax
        cmp     ax, 100
        jae     f_page.ret
        mov     [sens], bx
        mov     [sens + 2], cx
        call    f_speed
        jmp     short ratios

        align   2
f_ratio:
        jcxz    f_page.ret
        or      dx, dx
        jz      f_page.ret
        mov     [ratio], cx
        mov     [ratio + 2], dx
; Steps of the mouse for 8 of the pointer: as set, less if more sensitive
ratios: mov     bx, 2
.axis:  mov     ax, 50
        mul     word [ratio + bx]
        mov     cx, [sens + bx]
        cmp     dx, cx
        jae     .most
        div     cx
        cmp     ax, 1
        adc     ax, 0
        jns     .fits
.most:  mov     ax, 0x7FFF
.fits:  mov     [per8 + bx], ax
        sub     bx, 2
        jnc     .axis
        ret

        align   2
f_getsens:
        mov     bx, [sens]
        mov     cx, [sens + 2]
        mov     dx, [speed]
        jmp     ret_bcd

        align   2
f_page: mov     ax, 0x40
        mov     es, ax
        mov     al, [es:0x62]
        cbw
        mov     [bp + F.bx], ax
.ret:   ret

        align   2
f_version:
        mov     bx, 0x0705
%ifdef SERIAL
        db      0xB9                    ; MOV CX, 2 = serial and its IRQ
irq:    dw      0x0204
%else
        mov     cx, 0x0400
%endif
        jmp     ret_bcd

        align   2
f_limits:
        xor     bx, bx
        cmp     [on], bl
        jne     .on
        dec     bx
.on:    mov     cx, 639
        cmp     word [grain], 0xFFF8
        jne     .same
        mov     cx, [line]
        shl     cx, 1
        shl     cx, 1
        shl     cx, 1
        dec     cx
.same:  mov     dx, [high]
        dec     dx
        jmp     ret_bcd

; ---- on and off -------------------------------------------------------------

; Function 1Fh: ES:BX = the INT 33h before ours
stop:   mov     ax, [v33 + 2]
        mov     [bp + F.bx], ax
        mov     ax, [v33 + 4]
        mov     [bp + F.es], ax
off:    xor     ax, ax
        xchg    al, [on]
        or      al, al
        jz      f_page.ret
%ifdef SERIAL
        in      al, 0x21
        or      al, [irqbit]
        out     0x21, al
        mov     dx, [base]
        inc     dx
        mov     al, 0
        out     dx, al
        mov     si, vserial
%elifdef WH
        mov     bh, 0
        call    ps2on
        mov     si, vps2
%else
        mov     bh, 0
        jmp     short ps2on
%endif
; The vector at SI: change places with the one in memory
swapvec:
        pushf
        cli
        push    es
        xor     ax, ax
        mov     es, ax
        lodsw
        xchg    ax, di
        mov     ax, [es:di]
        xchg    ax, [si]
        stosw
        mov     ax, [es:di]
        xchg    ax, [si + 2]
        stosw
        pop     es
        popf
        ret

start:  mov     al, 1
        xchg    al, [on]
        or      al, al
        jnz     f_page.ret
%ifdef SERIAL
        mov     [count], al             ; (0)
        mov     si, vserial
        call    swapvec
        mov     dx, [base]
        add     dx, 3
        mov     al, 0x80                ; 1200 baud
        out     dx, al
        sub     dx, 3
        mov     ax, 96
        out     dx, ax
        add     dx, 3
        mov     ax, 0x0B02              ; 7 bits, 1 stop bit; DTR, RTS, OUT2
        out     dx, ax
        sub     dx, 2
        mov     ax, 1                   ; interrupts for data, no FIFO
        out     dx, ax
        dec     dx
        in      al, dx
        mov     ah, [irqbit]
        not     ah
        in      al, 0x21
        and     al, ah
        out     0x21, al
        ret
%else
        push    cs
        pop     es
 %ifdef WH
        mov     bx, far_ret             ; (some BIOSes want one)
 %else
        mov     bx, ps2
 %endif
        mov     ax, 0xC207
        int     0x15
        mov     bh, 1
 %ifdef WH
        call    ps2on                   ; before our interrupt: the mouse's
        mov     byte [count], 0         ; answer comes with one, too
        mov     si, vps2
        jmp     short swapvec
 %endif
ps2on:  mov     ax, 0xC200
        int     0x15
        ret
%endif

exit:   xor     ax, ax
        mov     es, ax
        mov     ax, cs
        mov     dx, m_taken
        cmp     ax, [es:0x33 * 4 + 2]
        jne     .no
        cmp     ax, [es:0x10 * 4 + 2]
        jne     .no
        call    f_hide
        call    off
        mov     si, v10
        call    swapvec
        mov     si, v33
        call    swapvec
        clc
        retf
.no:    stc
        retf

%ifdef WH
far_ret equ     exit.no + 1
%endif

m_taken:        db 'Its interrupts are taken', 0

; ---- the pointer ------------------------------------------------------------

redraw: xor     ax, ax
        xchg    al, [force]             ; AL: also if it did not move
        mov     si, [drawer]
        or      si, si
        jz      .off
        cmp     [hidden], ah
        jne     .off
        call    getxy
        mov     di, 8                   ; its size
        cmp     si, drawtext
        je      .box
        sub     cx, [pointer - 4]
        sub     dx, [pointer - 2]
        shl     di, 1
.box:   cmp     [regionon], ah          ; hidden in the region of function 10h
        je      .see
        cmp     cx, [region + 4]
        jg      .see
        cmp     dx, [region + 6]
        jg      .see
        mov     bx, cx
        add     bx, di
        cmp     bx, [region]
        jle     .see
        add     di, dx
        cmp     di, [region + 2]
        jg      .off
.see:   or      al, al
        jnz     .draw
        cmp     [drawn], al
        je      .draw
        cmp     cx, [last]
        jne     .draw
        cmp     dx, [last + 2]
        je      .ret
.draw:  mov     [last], cx
        mov     [last + 2], dx
        push    dx
        push    cx
        call    [around]
        call    erase
        pop     cx
        pop     dx
        mov     ax, 0x40
        mov     es, ax
        call    [drawer]
        jmp     [around]
.off:   cmp     byte [drawn], 0
        je      .ret
        call    [around]
        call    erase
        jmp     [around]
.ret:   ret

erase:  cmp     byte [drawn], 0
        je      redraw.ret
        mov     byte [drawn], 0
        mov     dh, 1
        cmp     word [drawer], drawtext
        jne     copy
        les     di, [where]
        mov     ax, [put]               ; unless something else is there now
        cmp     ax, [es:di]
        jne     redraw.ret
        mov     ax, [under]
        stosw
        ret

drawtext:
        mov     bx, cx
        mov     cl, [xshift]
        sar     bx, cl
        mov     cl, 3
        xchg    ax, dx
        sar     ax, cl
        mul     word [line]
        add     bx, ax
        shl     bx, 1
        add     bx, [es:0x4E]
        cmp     byte [hardware], 0
        jne     .real
        mov     es, [vseg]
        mov     ax, [es:bx]
        mov     [under], ax
        and     ax, [textand]
        xor     ax, [textxor]
        mov     [es:bx], ax
        mov     [put], ax
        mov     [where], bx
        inc     byte [drawn]
        ret
.real:  shr     bx, 1
        mov     dx, [es:0x63]
        mov     al, 0x0E
        mov     ah, bh
        out     dx, ax
        inc     ax
        mov     ah, bl
        out     dx, ax
        ret

; What is seen of SI units from AX on of DI there are: AX = the first, BX =
; how many are cut off before it, CX = how many; not greater: none
clip:   xor     bx, bx
        or      ax, ax
        jns     .in
        sub     bx, ax
        xor     ax, ax
.in:    mov     cx, si
        sub     cx, bx
        sub     di, ax
        cmp     cx, di
        jle     .some
        mov     cx, di
.some:  or      cx, cx
        ret

drawgraph:
        push    dx
        xchg    ax, cx
        mov     cl, [xshift]
        sar     ax, cl
        mov     [shift], al
        mov     cl, [xshift + 1]        ; a byte's pixels
        sar     ax, cl
        mov     si, [wide]
        mov     di, [line]
        call    clip
        pop     dx
        jle     redraw.ret
        mov     [cols], cx
        mov     [skip], bx
        xchg    ax, dx
        mov     si, 16
        mov     di, [high]
        call    clip
        jle     redraw.ret
        mov     [rows], cx
        shl     bx, 1
        lea     si, [bx + pointer]
        push    si
        mov     bx, dx
        cmp     word [weave], 0         ; CGA: odd lines 8 KB further
        je      .line
        shr     ax, 1
        jnc     .line
        add     bx, [weave]
.line:  mul     word [line]
        add     bx, ax
        add     bx, [es:0x4E]
        mov     [where], bx
        mov     dh, 0
        call    copy
        inc     byte [drawn]
        pop     si
        mov     bx, [where]
        mov     cx, [rows]
.row:   push    cx
        push    bx
        mov     es, [vseg]
        mov     di, bx
        lodsw                           ; what stays
        mov     dx, [si + 30]           ; and what is turned over
        push    si
        call    [rower]
        pop     si
        pop     bx
        pop     cx
        call    down
        loop    .row
        ret

; BX one line down
down:   xor     bx, [cs:weave]
        test    bx, [cs:weave]
        jnz     .ret
        add     bx, [cs:line]
.ret:   ret

; What is under the pointer: DH = 0 to the buffer, in the part of the screen's
; memory that no picture uses, 1 back
copy:   mov     dl, [rows]
        mov     bx, [where]
        mov     bp, [bufoff]
        mov     ax, [vseg]
        mov     ds, ax
        mov     es, ax
.row:   mov     si, bx
        mov     di, bp
        or      dh, dh
        jz      .from
        xchg    si, di
.from:  mov     cx, [cs:cols]
        add     bp, cx
        rep     movsb
        call    down
        dec     dl
        jnz     .row
        push    cs
        pop     ds
        ret

; A row, 1 bit a pixel (or 2 bits as if they were two): AX, DX at ES:DI
row1:   push    dx
        mov     bx, masks
        mov     dx, -1
        call    .spread
        pop     ax
        xor     dx, dx
        call    .spread
        mov     si, [skip]
        add     si, masks
        mov     cx, [cols]
        cmp     byte [vseg + 1], 0xA0
        je      rowvga
.byte:  lodsb
        and     al, [es:di]
        xor     al, [si + 2]
        stosb
        loop    .byte
        ret
; 16 bits to three bytes at BX, shifted, DX = what comes in at both sides
.spread:
        mov     cl, [shift]
        and     cx, 7
        jz      .there
.bit:   shr     dh, 1
        rcr     ax, 1
        rcr     dl, 1
        loop    .bit
.there: xchg    al, ah
        mov     [bx], ax
        mov     [bx + 2], dl
        add     bx, 3
        ret

; ---- data -------------------------------------------------------------------

defaults:
        dw      8, 16, 8, 16, 50, 50, 64, 0x77FF, 0x7700
defaults_end:
arrow:  db      0x00, 0x80, 0xC0, 0xE0, 0xF0, 0xF8, 0xFC, 0xFE
        db      0xFF, 0xF8, 0xD8, 0x8C, 0x0C, 0x06, 0x06, 0x00

v33:    dw      0x33 * 4, int33, 0      ; vectors: ours, or those before
v10:    dw      0x10 * 4, int10, 0
%ifdef SERIAL
vserial: dw     0, isr, 0
irqbit: db      0
count:  db      0                       ; bytes of a packet so far
first:  db      0                       ; and the first two
xbyte:  db      0
%endif
%ifdef WH
turn:   db      0                       ; the wheel in this packet
 %ifdef PS2
vps2:   dw      0x74 * 4, isr, 0
count:  db      0
tick:   db      0                       ; when the last byte came
packet: db      0, 0, 0, 0
size:   db      3
 %endif
%endif
on:     db      0                       ; the mouse is on
btn:    db      0                       ; buttons down
busy:   db      0
force:  db      0
inuser: db      0
drawn:  db      0

; what function 16h saves
state:
ratio:  dw      0, 0                    ; as DEFAULTS from here
per8:   dw      0, 0
sens:   dw      0, 0
speed:  dw      0
textand: dw     0
textxor: dw     0                       ; to here
        dw      0, 0                    ; the pointer's hot spot
pointer:                                ; its AND and XOR masks
        times 32 dw 0
hardware: db    0
hidden: db      0
mask:  dw      0                       ; the program's handler
user:   dd      0
region: dw      0, 0, 0, 0
regionon: dw    0
mick:   dw      0, 0
%ifdef WH
wheel:  dw      0, 0, 0                 ; how far, and x, y where
turned: dw      0                       ; and since the program's handler ran
%endif
press:  times NB * 6 dw 0               ; for each button pressed, released:
rest:   dw      0, 0                    ; times, x, y
least:    dw      0, 0
most:    dw      0, 0
pos:    dw      0, 0
state_end:

; the video mode
drawer: dw      0                       ; its routine, 0: no pointer
rower:  dw      0
around: dw      none                    ; before and after drawing
grain:  dw      0, 0
high:   dw      0
line:   dw      0
weave:  dw      0
xshift: db      0, 0
wide:   dw      0
bufoff: dw      0
; the pointer on the screen
where:  dw      0
vseg:   dw      0
last:   dw      0, 0
rows:   dw      0
cols:   dw      0
skip:   dw      0
shift:  db      0
masks:  times 6 db 0
put:    dw      0
under:  dw      0

; ---- with an EGA or VGA only ------------------------------------------------
tail:

vgamode:
        cmp     al, 0x13
        ja      .set
        mov     ah, 0xA0
        mov     si, 0xFA00              ; behind the picture
        je      .linear
        mov     word [around], vgaregs
        mov     si, 0x3FD0
        cmp     al, 0x0E
        je      .graph
        jb      .low
        mov     di, 350
        mov     si, 0x7FD0
        cmp     al, 0x10
        jbe     .graph
        mov     di, 480
        mov     si, 0x9FD0
        jmp     short .graph
.linear:
        mov     cx, 320
        mov     word [wide], 16
        mov     word [rower], row256
        mov     byte [xshift + 1], 0
.low:   inc     byte [xshift]
        dec     dx
.graph: mov     [bufoff], si
        jmp     setup.graph
.set:   jmp     setup.set

; Mode 13h: a byte a pixel
row256: mov     cl, [skip]
        shl     ax, cl
        shl     dx, cl
        mov     cx, [cols]
.pixel: shl     ax, 1
        sbb     bl, bl
        and     bl, [es:di]
        shl     dx, 1
        sbb     bh, bh
        and     bh, 0x0F
        xor     bl, bh
        mov     [es:di], bl
        inc     di
        loop    .pixel
        ret

; The planes: AND and XOR done by the controller, with its latches
rowvga: mov     dx, 0x3CE
        mov     ax, 0x0005              ; write mode 0
        out     dx, ax
        mov     al, 3
        out     dx, al
        inc     dx
.byte:  mov     al, 0x08
        out     dx, al
        lodsb
        xchg    al, [es:di]
        mov     al, 0x18
        out     dx, al
        mov     al, [si + 2]
        xchg    al, [es:di]
        inc     di
        loop    .byte
        mov     al, 0                   ; and back, as VGAREGS had them
        out     dx, al
        dec     dx
        mov     ax, 0x0105
        out     dx, ax
        ret

; The registers as drawing wants them (write mode 1: a byte copied is all
; four planes'), and with the second call as the program had them. An EGA's
; cannot be read: there they get the BIOS's values.
vgaregs:
        mov     si, regs
        mov     dx, 0x3C4
        mov     cx, 1
        call    .port
        mov     dl, 0xCE
        mov     cl, 4
.port:  in      al, dx
        xchg    al, [si]                ; the index, too
        inc     si
        push    ax
.each:  lodsb
        out     dx, al
        inc     dx
.swap:  mov     ax, [si]                ; (INIT puts READABLE here for a VGA)
        out     dx, al
        xchg    al, ah
        mov     [si], ax
.swapped:
        inc     si
        inc     si
        dec     dx
        loop    .each
        pop     ax
        out     dx, al
        ret

regs:   db      0                       ; index, ours, the BIOS's
        db      2, 0x0F, 0x0F
        db      0
        db      1, 0, 0
        db      3, 0, 0
        db      5, 1, 0
        db      8, 0xFF, 0xFF

; ---- not kept ---------------------------------------------------------------

init:
%ifdef SERIAL
        call    portarg
        or      al, al
        jz      .search
        call    sertest
        mov     ax, dx
        jmp     short .found
.search:
        mov     cx, 4
.port:  mov     al, 5
        sub     al, cl
        push    cx
        call    sertest
        pop     cx
        or      al, al
        loopz   .port
        cbw
.found: or      ax, ax
        jz      .nomouse
        mov     [base], dx
        mov     ax, 0x0803              ; IRQ 3
        test    dh, 1
        jz      .irq
        mov     ax, 0x1004              ; IRQ 4
.irq:   mov     [irq], al
        mov     [irqbit], ah
        add     al, 8
        cbw
        shl     ax, 1
        shl     ax, 1
        mov     [vserial], ax
        mov     [vserial + 4], cs
%else
        call    ps2init
        jc      .nomouse
        mov     ax, 0xC203              ; 8 steps a millimetre
        mov     bh, 3
        call    ps2call
 %ifdef WH
        mov     [vps2 + 4], cs
        call    ps2wheel
        jne     .plain
        inc     byte [size]
.plain:
 %endif
%endif
        xor     ax, ax
        mov     es, ax
        mov     bx, [es:0x33 * 4 + 2]
        or      bx, bx
        jz      .new
        int     0x33
        mov     dx, m_there
        or      ax, ax
        jnz     .fail
.new:   mov     [v33 + 4], cs
        mov     [v10 + 4], cs
        mov     si, v33
        call    swapvec
        mov     si, v10
        call    swapvec
        mov     ax, 0x1A00              ; a VGA?
        int     0x10
        cmp     al, 0x1A
        jne     .ega
        push    cs
        pop     es
        mov     si, readable
        mov     di, vgaregs.swap
        mov     cx, vgaregs.swapped - vgaregs.swap
        rep     movsb
.ega:   mov     ah, 0x12                ; an EGA at least?
        mov     bl, 0x10
        int     0x10
        mov     ax, init
        cmp     bl, 0x10
        jne     .keep
        mov     word [setup.tail + 1], setup.set - (setup.tail + 3)
        mov     ax, tail
.keep:  push    ax
        xor     ax, ax
        int     0x33
        call    start
        pop     ax
        clc
        retf
.nomouse:
        mov     dx, m_none
.fail:  stc
        retf

readable:
        in      al, dx
        xchg    al, [si]
        out     dx, al
        times   vgaregs.swapped - vgaregs.swap - ($ - readable) nop

m_none:         db 'No mouse found', 0
m_there:        db 'A mouse driver is there already', 0

        %include "mousedet.inc"
kmd_end:
