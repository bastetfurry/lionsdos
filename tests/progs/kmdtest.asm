; SPDX-License-Identifier: GPL-3.0-only
; KMDTEST.KMD: a kernel module for the tests of LOADMOD and the kernel.
;
;   LOADMOD KMDTEST          a device KMDDEV: what is written to it is read
;                            back from it (up to 64 bytes), then its end
;   LOADMOD KMDTEST /C       the console instead: everything in capitals,
;                            keys from INT 16h
;   LOADMOD KMDTEST /S       it refuses to be unloaded
;   LOADMOD KMDTEST /F       it refuses to be loaded
;   LOADMOD /U KMDTEST       gone again
;
; Its start-up code is not kept: only what is before "init" stays.
        cpu     8086
        org     0

%include "kmd.inc"

        kmd     'KMDTEST', init, exit, dev

dev:    dd      -1                      ; the device header
attr:   dw      0x8000
        dw      strategy, interrupt
name:   db      'KMDDEV  '

req:    dd      0
rpos:   dw      0
wpos:   dw      0
con:    db      0
BUFLEN  equ     64
buf:    times BUFLEN db 0

strategy:
        mov     [cs:req], bx
        mov     [cs:req + 2], es
        retf

interrupt:
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    ds
        push    es
        push    cs
        pop     ds
        les     bx, [req]
        mov     word [es:bx + 3], 0x0100        ; done
        mov     al, [es:bx + 2]
        mov     cx, [es:bx + 18]
        les     di, [es:bx + 14]
        cmp     al, 4
        je      read
        cmp     al, 5
        je      peek
        cmp     al, 8
        je      write
        cmp     al, 9
        je      write
        cmp     al, 6                   ; status, flush, open, close: done
        jb      unknown
        cmp     al, 7
        jbe     out
        cmp     al, 10
        je      out
        cmp     al, 13
        je      out
        cmp     al, 14
        je      out
unknown:
        les     bx, [req]
        mov     word [es:bx + 3], 0x8103
out:    pop     es
        pop     ds
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        retf

read:   cmp     byte [con], 0
        jne     .keys
        mov     si, [rpos]              ; the bytes written, then nothing
        mov     ax, [wpos]
        sub     ax, si
        cmp     cx, ax
        jbe     .some
        mov     cx, ax
.some:  add     si, buf
        push    cx
        rep     movsb
        pop     cx
        add     [rpos], cx
        jmp     short count
.keys:  jcxz    count
        push    cx
.key:   xor     ah, ah
        int     0x16
        stosb
        loop    .key
        pop     cx
count:  les     bx, [req]
        mov     [es:bx + 18], cx
        jmp     out

peek:   cmp     byte [con], 0
        jne     .keys
        mov     si, [rpos]
        cmp     si, [wpos]
        je      busy
        mov     al, [buf + si]
        jmp     short .got
.keys:  mov     ah, 1
        int     0x16
        jz      busy
.got:   les     bx, [req]
        mov     [es:bx + 13], al
        jmp     out
busy:   les     bx, [req]
        mov     word [es:bx + 3], 0x0300
        jmp     out

write:  push    cx
        cmp     byte [con], 0
        jne     .screen
        mov     si, di                  ; keep what fits
        mov     di, [wpos]
        mov     ax, BUFLEN
        sub     ax, di
        cmp     cx, ax
        jbe     .fits
        mov     cx, ax
.fits:  add     [wpos], cx
        add     di, buf
        push    es
        pop     ds
        push    cs
        pop     es
        rep     movsb
        push    cs
        pop     ds
        pop     cx                      ; (all of it counts as written)
        jmp     count
.screen:
        jcxz    .done
.char:  mov     al, [es:di]
        inc     di
        cmp     al, 'a'
        jb      .put
        cmp     al, 'z'
        ja      .put
        sub     al, 0x20
.put:   int     0x29
        loop    .char
.done:  pop     cx
        jmp     count

exit:   cmp     byte [stay], 0          ; nothing to undo: a device only
        je      .ret
        mov     dx, m_stay
        stc
.ret:   retf

stay:   db      0
m_stay: db      'KMDTEST stays', 0

; ---- not kept ---------------------------------------------------------------

init:   mov     al, [es:si]             ; the switches
        inc     si
        or      al, al
        jz      .done
        cmp     al, '/'
        jne     init
        mov     al, [es:si]
        and     al, 0xDF
        cmp     al, 'F'
        je      .fail
        cmp     al, 'S'
        jne     .con
        mov     byte [stay], 1
.con:   cmp     al, 'C'
        jne     init
        mov     byte [con], 1
        mov     word [attr], 0x8003
        mov     word [name], 'CO'
        mov     word [name + 2], 'N '
        mov     word [name + 4], '  '
        jmp     init
.done:  mov     ax, init                ; keep what is before init
        retf
.fail:  mov     dx, m_fail
        stc
        retf

m_fail:         db      'KMDTEST does not want to', 0
kmd_end:
