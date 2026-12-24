; SPDX-License-Identifier: GPL-3.0-only
; Finding a mouse, for MOUSE.KMD and the drivers it loads (mousedrv.asm).
; Start-up code, none of it is kept.

; The arguments at ES:SI: AL = the digit in them, a serial port, 0 for none
portarg:
        mov     al, [es:si]
        inc     si
        or      al, al
        jz      .none
        sub     al, '1'
        cmp     al, 4
        jae     portarg
        inc     ax
.none:  ret

%ifndef SERIAL
; A mouse at the PS/2 port, through the BIOS, reset: carry if there is none
ps2init:
        int     0x11
        test    al, 4                   ; (on an XT too: then INT 15h says no)
        stc
        jz      .ret
        mov     ax, 0xC205              ; packets of 3 bytes
        mov     bh, 3
ps2call:
        stc                             ; for a BIOS that ignores it
        int     0x15
        jc      ps2init.ret
        cmp     ah, 1                   ; AH = 0: done
        cmc
ps2init.ret:
        ret

; ZF: it has a wheel, and tells of it from now on, in packets of 4 bytes. It
; wants to be asked with 200, 100, 80 reports a second
ps2wheel:
        mov     bh, 6
        call    .rate
        mov     bh, 5
        call    .rate
        mov     bh, 4
        call    .rate
        mov     bh, 0
        mov     ax, 0xC204              ; what it is: 3 now
        call    ps2call
        cmp     bh, 3
        ret
.rate:  mov     ax, 0xC202
        jmp     ps2call
%endif

%ifndef PS2
; A mouse at serial port AL (1 to 4): DX = the port's address, 0 if the BIOS
; knows none; AL = 'M' for a Microsoft mouse, '3' for a Logitech with three
; buttons (it says M3), 'Z' with a wheel (MZ), 0 for none. As CuteMouse does it: power off and on
; through DTR and RTS, and it says who it is.
sertest:
        push    es
        mov     bx, 0x40
        mov     es, bx
        cbw
        mov     bx, ax
        shl     bx, 1
        mov     dx, [es:bx - 2]
        xor     bx, bx                  ; BL = the answer
        or      dx, dx
        jz      .out
        push    dx
        inc     dx                      ; no interrupts, no FIFO
        xor     ax, ax
        out     dx, ax
        inc     dx
        inc     dx                      ; 1200 baud, 7 bits, 1 stop bit
        mov     al, 0x80
        out     dx, al
        sub     dx, 3
        mov     ax, 96
        out     dx, ax
        add     dx, 3
        mov     ax, 2                   ; and power off
        out     dx, ax
        mov     cl, 3
        call    .wait
        sub     dx, 3
        in      al, dx                  ; what was left there
        add     dx, 4
        mov     al, 3                   ; on: DTR and RTS
        out     dx, al
        sub     dx, 4
.byte:  mov     cl, 5                   ; 1/4 s for each byte
        call    .wait
        jnc     .end
        sub     dx, 5                   ; (at the line status now)
        in      al, dx
        and     al, 0x7F
        cmp     al, 'M'
        je      .is
        cmp     al, 'Z'
        je      .kind
        cmp     al, '3'
        jne     .other
.kind:
        cmp     bl, 'M'
        jne     .byte
.is:    mov     bl, al
        jmp     .byte
.other: or      bl, bl                  ; before the M: noise from the start
        jz      .byte
.end:   pop     dx
.out:   xchg    ax, bx
        pop     es
        ret

; CL ticks. Called with DX = the port's address: carry as soon as there is
; a byte, DX = the line status then. (With power off, DX is the line
; control register and what is read there means nothing: no early end.)
.wait:  mov     ah, [es:0x6C]
.same:  test    dl, 7                   ; at the address itself?
        jnz     .tick
        push    dx
        add     dx, 5
        in      al, dx
        test    al, 1
        jz      .none
        add     sp, 2
        stc
        ret
.none:  pop     dx
.tick:  cmp     ah, [es:0x6C]
        je      .same
        dec     cl
        jnz     .wait
        clc
        ret
%endif
