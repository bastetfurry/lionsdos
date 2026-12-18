; SPDX-License-Identifier: GPL-3.0-only
; Copying one file, for XCOPY and REPLACE: its bytes through a buffer above
; the program, then its date and time.
;
; The includer has bufseg and bufsize (bytes, at most 0xFE00) set by
; bufinit, and hsrc, hdst (words).

; The buffer: from 64 KB above the program to the end of its memory
bufinit:
        mov     ax, cs
        add     ax, 0x1000
        mov     [bufseg], ax
        mov     bx, [2]
        sub     bx, ax
        jbe     .none
        mov     ax, 0xFE00
        cmp     bx, 0x0FE0
        jae     .size
        mov     cl, 4
        shl     bx, cl
        xchg    ax, bx
.size:  mov     [bufsize], ax
        clc
        ret
.none:  stc
        ret

; Copy file SI to file DI. CF on failure, then AX: 1 the target cannot be
; made (DX: DOS's error), 2 it is a device, 3 the disk is full, 4 the
; source cannot be read
copyfile:
        mov     dx, si
        mov     ax, 0x3D00
        int     0x21
        mov     dx, 4
        jc      .fail
        mov     [hsrc], ax
        mov     dx, di
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        jnc     .made
        xchg    ax, dx                  ; DX: why
        mov     ax, 1
        jmp     short .close1
.made:  mov     [hdst], ax
        xchg    ax, bx
        mov     ax, 0x4400
        int     0x21
        test    dl, 0x80
        mov     ax, 2
        jnz     .close
.loop:  mov     bx, [hsrc]
        mov     cx, [bufsize]
        push    ds
        mov     ds, [bufseg]
        xor     dx, dx
        mov     ah, 0x3F
        int     0x21
        pop     ds
        mov     cx, 4
        jc      .closex
        or      ax, ax
        jz      .done
        xchg    ax, cx
        mov     bx, [hdst]
        push    ds
        mov     ds, [bufseg]
        xor     dx, dx
        mov     ah, 0x40
        int     0x21
        pop     ds
        jc      .full
        cmp     ax, cx
        je      .loop
.full:  mov     bx, [hdst]              ; the disk is full: no half file
        mov     ah, 0x3E
        int     0x21
        mov     dx, di
        mov     ah, 0x41
        int     0x21
        mov     ax, 3
        jmp     short .close1
.done:  mov     bx, [hsrc]              ; the source's date and time
        mov     ax, 0x5700
        int     0x21
        mov     bx, [hdst]
        mov     ax, 0x5701
        int     0x21
        xor     ax, ax
.close: push    ax
        mov     bx, [hdst]
        mov     ah, 0x3E
        int     0x21
        pop     ax
.close1:
        push    ax
        mov     bx, [hsrc]
        mov     ah, 0x3E
        int     0x21
        pop     ax
        cmp     ax, 1                   ; CF if AX is not 0
        cmc
        ret
.closex:
        xchg    ax, cx
        jmp     .close
.fail:  xchg    ax, dx
        stc
        ret
