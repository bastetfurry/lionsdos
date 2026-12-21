; SPDX-License-Identifier: GPL-3.0-only
; Linking a kernel module's device in and out of DOS, through the List of
; Lists as MS-DOS 5 lays it out: shared by LOADMOD and the kernel's start-up
; code (MODULE= in CONFIG.SYS). Not in the resident kernel: DOS runs one
; program at a time, and while that program's own code runs no DOS call is
; half done. The includer defines kl_lol: dd the List of Lists (AH=52h).

KL_NUL          equ     0x22            ; in the List of Lists: NUL's header
KL_CON          equ     0x0C            ; the console's
KL_SFT          equ     0x04            ; the first table of open files
KL_SFTSIZE      equ     0x3B            ; and in such an entry:
KL_REFS         equ     0x00
KL_INFO         equ     0x05            ; bit 7 of it: a device
KL_DEV          equ     0x07            ; its header

; Character device at DX:DI into the chain right behind NUL, so it is found
; before one of the same name. With the console bits (0 and 1) it is the
; console from now on: handles open on the old one go over to it.
kl_link:
        push    ds
        push    si
        lds     si, [kl_lol]
        mov     es, dx
        cli
        mov     ax, [si + KL_NUL]
        mov     [es:di], ax
        mov     ax, [si + KL_NUL + 2]
        mov     [es:di + 2], ax
        mov     [si + KL_NUL], di
        mov     [si + KL_NUL + 2], es
        sti
        test    byte [es:di + 4], 3
        jz      .ret
        mov     ax, [si + KL_CON]
        mov     cx, [si + KL_CON + 2]
        mov     [si + KL_CON], di
        mov     [si + KL_CON + 2], es
        call    kl_move
.ret:   pop     si
        pop     ds
        ret

; Device DX:DI out of the chain again. If it is the console, the next
; console in the chain takes over, open handles too. Carry and AX = 5 if a
; handle is open on another device, AX = 1 if it is not in the chain.
kl_unlink:
        push    bp
        push    ds
        push    si
        lds     si, [kl_lol]
        push    ds                      ; [BP + 4]: the List of Lists
        push    si
        add     si, KL_NUL              ; DS:SI = the link that leads to it
.find:  mov     ax, [si]
        mov     cx, [si + 2]
        cmp     ax, 0xFFFF
        je      .absent
        cmp     ax, di
        jne     .next
        cmp     cx, dx
        je      .found
.next:  mov     si, ax
        mov     ds, cx
        jmp     .find
.found: push    ds
        push    si
        mov     bp, sp
        lds     si, [bp + 4]
        mov     ax, di                  ; CX:AX = it
        cmp     ax, [si + KL_CON]
        jne     .notcon
        cmp     cx, [si + KL_CON + 2]
        jne     .notcon
        mov     es, cx                  ; the console: the next one after it
        les     di, [es:di]
.con:   cmp     di, 0xFFFF
        je      .busy                   ; (there is always the kernel's)
        test    byte [es:di + 4], 3
        jnz     .take
        les     di, [es:di]
        jmp     .con
.take:  mov     [si + KL_CON], di
        mov     [si + KL_CON + 2], es
        call    kl_move
        jmp     short .unlink
.notcon:
        mov     di, 0xFFFF              ; another device: not while open
        call    kl_move
        jnz     .busy
.unlink:
        mov     di, ax                  ; DX:DI = it
        mov     es, dx
        pop     si
        pop     ds
        cli
        mov     ax, [es:di]
        mov     [si], ax
        mov     ax, [es:di + 2]
        mov     [si + 2], ax
        sti
        add     sp, 4
        xor     ax, ax
        jmp     short .ret
.busy:  mov     di, ax
        add     sp, 8
        mov     ax, 5
        stc
        jmp     short .ret
.absent:
        add     sp, 4
        mov     ax, 1
        stc
.ret:   pop     si
        pop     ds
        pop     bp
        ret

; Handles open on device CX:AX go over to ES:DI; DS:SI = the List of Lists.
; With DI = FFFFh none moves: ZF clear if one is open. Keeps all registers.
kl_move:
        push    bx
        push    dx
        push    si
        push    ds
        lds     bx, [si + KL_SFT]
.block: mov     dx, [bx + 4]            ; its entries
        lea     si, [bx + 6]
.entry: dec     dx
        js      .more
        cmp     word [si + KL_REFS], 0
        je      .skip
        test    byte [si + KL_INFO], 0x80
        jz      .skip
        cmp     [si + KL_DEV], ax
        jne     .skip
        cmp     [si + KL_DEV + 2], cx
        jne     .skip
        cmp     di, 0xFFFF
        jne     .move
        or      sp, sp                  ; ZF clear: one is open
        jmp     short .out
.move:  mov     [si + KL_DEV], di
        mov     [si + KL_DEV + 2], es
.skip:  add     si, KL_SFTSIZE
        jmp     .entry
.more:  cmp     word [bx], 0xFFFF
        je      .none
        lds     bx, [bx]
        jmp     .block
.none:  cmp     ax, ax
.out:   pop     ds
        pop     si
        pop     dx
        pop     bx
        ret
