; SPDX-License-Identifier: GPL-3.0-only
; MOUSE.KMD: finds the mouse and loads the driver for it (mousedrv.asm) in
; its own place, so nothing of itself stays.
;
;   MODULE=MOUSE.KMD [/n]               or LOADMOD MOUSE [/n]
;
; First the PS/2 port, then COM1 to COM4; with /n only COMn. The driver is
; in MOUSE.KMD's directory:
;
;   MSMSEPS2.KMD, LGMSEPS2.KMD          PS/2, two and three buttons
;   MSMSESER.KMD, LGMSESER.KMD          serial, the same
;   WHMSEPS2.KMD, WHMSESER.KMD          three buttons and a wheel
;
; A PS/2 mouse has three buttons if it is a Logitech, which says how many
; it has when asked Logitech's way.
;
; It copies itself out of the way, reads the driver to the start of its
; block, header and all, and goes on in the driver's init: who loaded it
; (LOADMOD, the kernel) finds the driver there as if it had been loaded.

        cpu     8086
        %include "kmd.inc"

ROOM    equ     0x100                   ; paragraphs for the driver

        kmd     'MOUSE', init, 0, 0

init:   push    si                      ; the arguments
        push    es
        push    ds
        push    es                      ; the directory: MOUSE.KMD's path is
        pop     ds                      ; at ES:DI
        push    cs
        pop     es
        mov     si, di
        mov     di, path
        mov     bx, di                  ; BX = behind the last \ or :
.path:  lodsb
        stosb
        cmp     al, '\'
        je      .dir
        cmp     al, '/'
        je      .dir
        cmp     al, ':'
        jne     .char
.dir:   mov     bx, di
.char:  or      al, al
        jz      .copied
        cmp     di, path + 80
        jb      .path
.copied:
        pop     ds
        pop     es
        pop     si
        push    si
        push    es
        push    bx
        call    portarg
        cbw
        or      ax, ax
        jnz     .port                   ; that port, whatever is there
        call    ps2init
        jnc     .ps2
        mov     cx, 4
.search:
        mov     al, 5
        sub     al, cl
        push    ax
        push    cx
        call    sertest
        pop     cx
        or      al, al
        pop     ax
        jnz     .port
        loop    .search
        pop     bx
        mov     dx, m_none
        jmp     .fail
.port:  add     al, '0'                 ; for the driver
        mov     [arg], al
        sub     al, '0'
        call    sertest
        mov     word [name + 5], 'SE'
        mov     byte [name + 7], 'R'
        jmp     short .which
.ps2:   call    kind
.which: cmp     al, 'Z'
        jne     .three
        mov     word [name], 'WH'
.three: cmp     al, '3'
        jne     .two
        mov     word [name], 'LG'
.two:   pop     di
        push    cs
        pop     es
        mov     si, name
        mov     cx, name_end - name
        rep     movsb
        mov     dx, path
        mov     ax, 0x3D00
        int     0x21
        mov     dx, m_file
        jc      .fail
        xchg    ax, bx
        mov     dx, cs                  ; out of the way
        mov     ax, dx
        add     ax, ROOM
        mov     es, ax
        xor     si, si
        xor     di, di
        mov     cx, (kmd_file - $$ + 1) / 2
        rep     movsw
        push    ax
        mov     ax, .moved
        push    ax
        retf
.moved: mov     ds, dx                  ; the driver to its start
        xor     dx, dx
        mov     cx, ROOM * 16
        mov     ah, 0x3F
        int     0x21
        pushf
        push    ax
        mov     ah, 0x3E
        int     0x21
        pop     cx
        popf
        jc      .bad
        cmp     cx, KMD_size
        jb      .bad
        cmp     word [KMD.sig], 'KM'
        jne     .bad
        cmp     word [KMD.sig + 2], 'D' + 256 * KMD_VERSION
        jne     .bad
        cmp     word [KMD.paras], ROOM
        ja      .bad
        mov     ax, ds                  ; the memory block's name
        dec     ax
        mov     es, ax
        mov     si, KMD.name
        mov     di, 8
        mov     cx, 4
        rep     movsw
        pop     es                      ; and on in its init, the port as
        pop     si                      ; its argument
        push    cs
        pop     es
        mov     si, arg
        push    ds
        push    word [KMD.init]
        retf
.bad:   xor     dx, dx                  ; (the message was overwritten)
        add     sp, 4
        stc
        retf
.fail:  pop     es
        pop     si
        stc
        retf

; AL = 'Z' for a PS/2 mouse with a wheel, '3' for one with three buttons
kind:   call    ps2wheel
        pushf
        mov     ax, 0xC201              ; without the wheel again
        call    ps2call
        popf
        mov     al, 'Z'
        je      .ret
        mov     bh, 0                   ; resolution 0, scaling 1:1 three
        mov     ax, 0xC203              ; times: a Logitech tells its buttons
        call    ps2call                 ; where others have the resolution
        mov     cx, 3
.three: push    cx
        mov     bh, 1
        mov     ax, 0xC206
        call    ps2call
        pop     cx
        loop    .three
        mov     bh, 0
        mov     ax, 0xC206
        call    ps2call
        mov     al, 0
        jc      .ret
        add     cl, '0'
        xchg    ax, cx
.ret:   ret

arg:    db      0, 0
name:   db      'MSMSEPS2.KMD', 0
name_end:
m_none: db      'No mouse found', 0
m_file: db      'The mouse driver is missing', 0

        %include "mousedet.inc"

kmd_file:
        absolute kmd_file
path:   resb    96
        resb    ROOM * 16               ; the copy, ROOM further
kmd_end:
