; SPDX-License-Identifier: GPL-3.0-only
; LTEMS.KMD: expanded memory (LIM EMS 4.0) on a Lo-tech 2 MB EMS board, in
; place of the board's LTEMM.EXE. A kernel module (docs/MODULES.md):
;
;   MODULE=LTEMS.KMD [/P:segment] [/I:port] [/H:handles]
;
; /P: the page frame as the board's jumpers set it, A000 to E000 in steps of
; 400 (E000). /I: its port (260). /H: handles, 2 to 255, the system's handle
; 0 among them (64). Each handle takes 13 bytes, each page of the board 2.
;
; The board: four windows of 16 KB make the page frame, the page shown in
; window n is written to port + n (FFh: none). The page registers cannot be
; read, so the module keeps what it wrote (map). The board's size is found
; at the start: from page 254 down, each page gets a mark, then from page 0
; up the first one that does not show its own is the end.
;
; Programs find the EMM as EMMXXXX0 at offset 10 of the segment of INT 67h:
; the device header is at the start of a paragraph, and INT 67h comes to
; the far jump behind it, as that paragraph's segment.
;
; All of EMS 4.0, 40h to 5Dh. There are no alternate map register sets in
; the board: 5Bh keeps a pointer to a context save area instead, as the
; specification allows. Raw pages (5Ah AL=1) are the same 16 KB pages.
        cpu     8086
        org     0

%include "kmd.inc"

        kmd     'LTEMS', init, exit, dev

%include "emscore.inc"

port:   dw      0x260

; the board: window AL shows page CL, written to port + window
ems_win:
        push    ax
        push    dx
        mov     ah, 0
        mov     dx, [cs:port]
        add     dx, ax
        mov     al, cl
        out     dx, al
        pop     dx
        pop     ax
        ret

exit:   call    ems_exit
        retf

m_hooked:       db 'LTEMS: another program took INT 67h', 0

; ---- not kept: the tables come here -----------------------------------------

tables:
init:   mov     al, [es:si]             ; the switches
        inc     si
        cmp     al, ' '
        je      init
        cmp     al, 9
        je      init
        or      al, al
        jz      .args
        mov     dx, m_usage
        cmp     al, '/'
        jne     .fail
        mov     al, [es:si]
        inc     si
        and     al, 0xDF
        mov     bx, frame
        mov     cx, 16
        cmp     al, 'P'
        je      .num
        mov     bx, port
        cmp     al, 'I'
        je      .num
        mov     bx, nhand
        mov     cl, 10
        cmp     al, 'H'
        jne     .fail
.num:   cmp     byte [es:si], ':'
        jne     .digits
        inc     si
.digits:
        call    number
        jc      .fail
        mov     [bx], ax
        jmp     init
.args:  mov     dx, m_usage
        mov     ax, [nhand]
        cmp     ax, 2
        jb      .fail
        cmp     ax, MAXP
        ja      .fail
        mov     ax, [frame]
        test    ax, 0x03FF
        jnz     .fail
        cmp     ax, 0xA000
        jb      .fail
        cmp     ax, 0xE000
        ja      .fail
        mov     ax, 0x3567              ; an EMM there already?
        int     0x21
        mov     di, 10
        mov     si, dev + 10
        mov     cx, 4
        repe    cmpsw
        mov     dx, m_there
        je      .fail
        mov     es, [frame]             ; the board's pages: marks from the
        mov     ax, [es:0]              ; top down, then from 0 up as long
        mov     [keep], ax              ; as each shows its own
        mov     ax, [es:2]
        mov     [keep + 2], ax
        call    alloff
        mov     bx, MAXP - 1
.mark:  call    .page
        mov     [es:0], ax
        mov     word [es:2], 'LT'
        dec     bx
        jns     .mark
        xor     bx, bx
.look:  call    .page
        cmp     [es:0], ax
        jne     .end
        cmp     word [es:2], 'LT'
        jne     .end
        inc     bx
        cmp     bx, MAXP
        jb      .look
.end:   mov     [npages], bx
        call    alloff
        mov     ax, [keep]              ; (if it is memory of another kind)
        mov     [es:0], ax
        mov     ax, [keep + 2]
        mov     [es:2], ax
        mov     dx, m_none
        cmp     bx, 4
        jb      .fail
        shl     bx, 1
        add     bx, tables
        mov     [htab], bx
        mov     ax, 0x3567
        int     0x21
        mov     [old67], bx
        mov     [old67 + 2], es
        mov     [mseg], cs
        push    ds
        mov     ax, cs
        add     ax, (dev - $$) / 16
        mov     ds, ax
        mov     dx, entry - dev
        mov     ax, 0x2567
        int     0x21
        pop     ds
        push    cs
        pop     es
        mov     dx, m_ok
        call    say
        mov     ax, [npages]
        mov     cl, 4
        shl     ax, cl
        mov     di, num
        call    udec
        call    saynum
        mov     dx, m_ok2
        call    say
        mov     ax, [frame]
        mov     di, num
        call    hex4
        call    saynum
        mov     dx, m_ok3
        call    say
        jmp     ems_ready
.fail:  stc
        retf
.page:  mov     al, 0                   ; window 0 shows page BL: AX = its
        mov     cl, bl                  ; mark
        call    setwin
        mov     al, bl
        mov     ah, bl
        not     ah
        ret

; ES:SI = digits in base CX: AX, SI behind them; carry if none or too large
number: xor     ax, ax
        xor     di, di
.digit: mov     dl, [es:si]
        cmp     dl, 'a'
        jb      .upper
        sub     dl, 0x20
.upper: sub     dl, '0'
        cmp     dl, 10
        jb      .value
        sub     dl, 'A' - '0' - 10
        cmp     dl, 10
        jb      .end
.value: cmp     dl, cl
        jae     .end
        mov     dh, 0
        push    dx
        mul     cx
        pop     dx
        jc      .bad
        add     ax, dx
        jc      .bad
        inc     si
        inc     di
        jmp     .digit
.end:   cmp     di, 1
        ret
.bad:   stc
        ret

; AX in decimal to DI
udec:   mov     bx, 10
        xor     cx, cx
.div:   xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .div
.put:   pop     ax
        add     al, '0'
        stosb
        loop    .put
        ret

; AX in hexadecimal to DI, 4 digits
hex4:   mov     cx, 4
.digit: push    cx
        mov     cl, 4
        rol     ax, cl
        pop     cx
        push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 7
.put:   stosb
        pop     ax
        loop    .digit
        ret

saynum: mov     al, '$'
        stosb
        mov     dx, num
say:    mov     ah, 9
        int     0x21
        ret

m_usage:        db 'LTEMS: /P:segment /I:port /H:handles', 0
m_there:        db 'LTEMS: there is an EMM already', 0
m_none:         db 'LTEMS: no Lo-tech EMS board at that port and page frame', 0
m_ok:           db 'LTEMS: $'
m_ok2:          db ' KB EMS, page frame at $'
m_ok3:          db 'h', 13, 10, '$'
keep:           dw 0, 0
num:            times 6 db 0
init_end:

kmd_end equ     tables + MAXP * (2 + HSIZE)
%if init_end - tables > MAXP * (2 + HSIZE)
%error "init is longer than the tables"
%endif
