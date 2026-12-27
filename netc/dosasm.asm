; SPDX-License-Identifier: GPL-3.0-only
; net.c's call of TCPIP.KMD's far entry, with all registers given and
; returned (large model, cdecl):
;
;   void tcall(struct tregs far *r, void (far *entry)(void))
;
; struct tregs: ax, bx, cx, dx, si, di, ds, es, carry (-1 if set)

        cpu     8086
segment dosasm_TEXT class=CODE public
        global  _tcall
_tcall: push    bp
        mov     bp, sp
        push    si
        push    di
        push    ds
        push    es
        lds     bx, [bp + 6]
        mov     ax, [bx]
        mov     cx, [bx + 4]
        mov     dx, [bx + 6]
        mov     si, [bx + 8]
        mov     di, [bx + 10]
        mov     es, [bx + 14]
        push    word [bx + 12]
        mov     bx, [bx + 2]
        pop     ds
        call    far [bp + 10]           ; (SS:BP)
        push    ds                      ; (none of these change the flags)
        push    bx
        lds     bx, [bp + 6]
        mov     [bx], ax
        pop     word [bx + 2]
        pop     word [bx + 12]
        mov     [bx + 4], cx
        mov     [bx + 6], dx
        mov     [bx + 8], si
        mov     [bx + 10], di
        mov     [bx + 14], es
        sbb     ax, ax
        mov     [bx + 16], ax
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     bp
        retf
