; SPDX-License-Identifier: GPL-3.0-only
; Kernel modules: what LOADMOD needs from the kernel (MODULES.md). INT 2Fh
; AX=4C44h, a LionsDOS extension, called through lionsfn (parts.asm):
;
;   5  ES:DI = a character device's header, in memory that stays: into the
;      chain right behind NUL, so it is found before one of the same name.
;      With the console bits (0 and 1 of its attributes) it is the console
;      from now on: handles open on the old one go over to it. Carry and
;      AX = 1 if it is a block device
;   6  ES:DI = such a header: out of the chain again. If it is the console,
;      the next console in the chain takes over, open handles too. Carry and
;      AX = 5 if a handle is open on it otherwise, AX = 1 if it is not in
;      the chain
;   7  ES:DI = the list of modules: a far pointer to the first one's header
;      (0:0 = none), each header leads to the next (KMD.next)

linkdev:
        mov     ax, E_FUNC
        test    byte [es:di + 5], 0x80  ; a block device: not (yet)
        stc
        jz      .ret
        cli
        mov     ax, [dev_nul]
        mov     [es:di], ax
        mov     ax, [dev_nul + 2]
        mov     [es:di + 2], ax
        mov     [dev_nul], di
        mov     [dev_nul + 2], es
        sti
        test    byte [es:di + 4], 3
        jz      .done
        mov     ax, [lol_con]           ; the console: from the old one
        mov     dx, [lol_con + 2]
        mov     [lol_con], di
        mov     [lol_con + 2], es
        mov     bp, es
        call    movesft                 ; DX:AX's handles to BP:DI
.done:  xor     ax, ax
.ret:   ret

unlinkdev:
        mov     bp, es                  ; BP:DI = it
        mov     bx, dev_nul             ; DS:BX = the one before
.find:  mov     ax, [bx]
        mov     dx, [bx + 2]
        cmp     ax, 0xFFFF
        je      .absent
        cmp     ax, di
        jne     .next
        cmp     dx, bp
        je      .found
.next:  mov     bx, ax
        mov     ds, dx
        jmp     .find
.absent:
        mov     ds, [cs:dosds]
        mov     ax, E_FUNC
        stc
        ret
.found: push    ds                      ; DS:BX: the link to change
        push    bx
        mov     ds, [cs:dosds]
        cmp     di, [lol_con]
        jne     .notcon
        cmp     bp, [lol_con + 2]
        jne     .notcon
        mov     es, bp                  ; the console: the next one after it
        les     si, [es:di]
.con:   cmp     si, 0xFFFF
        je      .busy                   ; (there is always the kernel's)
        test    byte [es:si + 4], 3
        jnz     .take
        les     si, [es:si]
        jmp     .con
.take:  mov     [lol_con], si
        mov     [lol_con + 2], es
        push    di
        mov     ax, di                  ; its handles to ES:SI
        mov     dx, bp
        mov     di, si
        mov     bp, es
        call    movesft
        pop     di
        mov     bp, dx
        jmp     short .unlink
.notcon:
        mov     ax, di                  ; another device: not while open
        mov     dx, bp
        xor     bp, bp                  ; (only counted)
        call    movesft
        jnz     .busy
.unlink:
        mov     es, dx                  ; DX:DI = it
        pop     bx
        pop     ds
        cli
        mov     ax, [es:di]
        mov     [bx], ax
        mov     ax, [es:di + 2]
        mov     [bx + 2], ax
        sti
        mov     ds, [cs:dosds]
        xor     ax, ax
        ret
.busy:  pop     bx
        pop     bx
        mov     ax, E_ACCESS
        stc
        ret

modlist:
        mov     di, mod_head
        call    lionsfn.caller          ; ES for the caller: on its stack
        mov     word [es:bp + 2], ds
        ret

; The handles open on device DX:AX go over to BP:DI. BP = 0: none moves,
; ZF clear if one is open. Keeps AX, DX, DI, BP.
movesft:
        push    es
        push    ds
        pop     es
        mov     si, sft_table
.block: mov     cx, [es:si + 4]
        lea     bx, [si + 6]
        jcxz    .more
.entry: cmp     word [es:bx + SFT.refs], 0
        je      .skip
        test    byte [es:bx + SFT.info], 0x80
        jz      .skip
        cmp     [es:bx + SFT.dev], ax
        jne     .skip
        cmp     [es:bx + SFT.dev + 2], dx
        jne     .skip
        or      bp, bp
        jz      .seen
        mov     [es:bx + SFT.dev], di
        mov     [es:bx + SFT.dev + 2], bp
.skip:  add     bx, SFT_size
        loop    .entry
.more:  cmp     word [es:si], 0xFFFF
        je      .end
        les     si, [es:si]
        jmp     .block
.end:   cmp     ax, ax
        pop     es
        ret
.seen:  or      sp, sp                  ; ZF clear
        pop     es
        ret
