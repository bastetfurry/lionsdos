; SPDX-License-Identifier: GPL-3.0-only
; Memory control blocks: 'M' or 'Z' (last), owner PSP, size in paragraphs.

; Allocate BX paragraphs for [cur_psp]. Returns AX = segment; on failure
; carry, AX = error, [largest] = biggest free block. Keeps all else. With
; upper memory linked in, strategy bit 40h takes only from it, 80h first from
; it; unlinked, as MS-DOS 5, they do nothing.
mem_alloc:
        push    cx
        push    dx
        push    es
        mov     word [largest], 0
        test    byte [memstrat], 0xC0
        jz      .low
        cmp     byte [umb_link], 0
        je      .low
        mov     es, [umb_head]          ; the blocks after it
        mov     ax, es
        add     ax, [es:3]
        inc     ax
        call    mem_search
        jnc     .out
        test    byte [memstrat], 0x40   ; (clears the carry)
        stc
        jnz     .out
.low:   mov     ax, [first_mcb]
        call    mem_search
.out:   pop     es
        pop     dx
        pop     cx
        ret

; mem_alloc from the block at AX on
mem_search:
        mov     word [best], 0
.block: mov     es, ax
        call    mcb_check
        jc      .ret
        cmp     word [es:1], 0
        jne     .next
        call    mcb_join
        mov     cx, [es:3]
        cmp     cx, [largest]
        jbe     .notbig
        mov     [largest], cx
.notbig:
        cmp     cx, bx
        jb      .next
        cmp     word [best], 0
        je      .take
        mov     dl, [memstrat]
        and     dl, 3
        jz      .next                   ; first fit: keep the first
        cmp     dl, 1
        jne     .take                   ; last fit: take every later one
        push    es
        mov     es, [best]
        cmp     cx, [es:3]
        pop     es
        jae     .next
.take:  mov     [best], es
.next:  cmp     byte [es:0], 'Z'
        je      .done
        mov     ax, es
        add     ax, [es:3]
        inc     ax
        jmp     .block
.done:  mov     ax, [best]
        or      ax, ax
        jz      .none
        mov     es, ax
        mov     dl, [memstrat]
        and     dl, 3
        cmp     dl, 2
        jb      .low
        ; last fit: use the upper end of the block
        mov     cx, [es:3]
        sub     cx, bx
        jz      .low
        dec     cx                      ; the rest keeps this many
        push    bx
        mov     bx, cx
        call    mcb_split
        pop     bx
        mov     ax, es
        add     ax, cx
        inc     ax
        mov     es, ax
        jmp     short .own
.low:   call    mcb_split
.own:   mov     ax, [cur_psp]
        mov     [es:1], ax
        mov     ax, es
        inc     ax
        clc
        ret
.none:  mov     ax, E_MEMORY
        stc
.ret:   ret

; Upper memory linked in (AL = 1) or not (0): the last block before DOS's in
; front of it ([umb_head], always 'M') is 'M' or 'Z', as in MS-DOS 5; WIN386
; counts on that. Nothing without upper memory.
umb_set:
        cmp     word [umb_head], 0xFFFF
        je      .ret
        push    dx
        push    es
        mov     [umb_link], al
        mov     dx, [first_mcb]
.next:  mov     es, dx
        add     dx, [es:3]
        inc     dx
        cmp     dx, [umb_head]
        je      .last
        cmp     byte [es:0], 'M'        ; (else damaged)
        je      .next
        jmp     short .out
.last:  mov     byte [es:0], 'Z'
        or      al, al
        jz      .out
        mov     byte [es:0], 'M'
.out:   pop     es
        pop     dx
.ret:   ret

; Carry and AX if ES is not a memory control block
mcb_check:
        cmp     byte [es:0], 'M'
        je      .ok
        cmp     byte [es:0], 'Z'
        je      .ok
        mov     ax, E_MCB
        stc
        ret
.ok:    clc
        ret

; Merge the free blocks after ES into it
mcb_join:
        push    ax
        push    cx
        push    ds
.again: cmp     byte [es:0], 'M'
        jne     .done
        mov     ax, es
        add     ax, [es:3]
        inc     ax
        mov     ds, ax
        cmp     word [1], 0
        jne     .done
        mov     al, [0]
        cmp     al, 'M'
        je      .merge
        cmp     al, 'Z'
        jne     .done
.merge: mov     [es:0], al
        mov     cx, [3]
        inc     cx
        add     [es:3], cx
        jmp     .again
.done:  pop     ds
        pop     cx
        pop     ax
        ret

; Cut block ES down to BX paragraphs, the rest becomes a free block
mcb_split:
        push    ax
        push    cx
        push    ds
        mov     cx, [es:3]
        sub     cx, bx
        jz      .done
        dec     cx
        mov     ax, es
        add     ax, bx
        inc     ax
        mov     ds, ax
        mov     al, [es:0]
        mov     [0], al
        mov     word [1], 0
        mov     [3], cx
        mov     byte [es:0], 'M'
        mov     [es:3], bx
.done:  pop     ds
        pop     cx
        pop     ax
        ret

; Free everything that belongs to PSP AX, in upper memory too
mem_freeall:
        mov     bx, ax
        mov     al, [umb_link]
        push    ax
        mov     al, 1
        call    umb_set
        call    .walk
        pop     ax
        jmp     umb_set
.walk:  mov     ax, [first_mcb]
.block: mov     es, ax
        call    mcb_check
        jc      .ret
        cmp     [es:1], bx
        jne     .next
        mov     word [es:1], 0
.next:  cmp     byte [es:0], 'Z'
        je      .ret
        mov     ax, es
        add     ax, [es:3]
        inc     ax
        jmp     .block
.ret:   ret

; Resize the block at segment AX to BX paragraphs. On failure carry, AX =
; error, BX = the most it can have. Like MS-DOS, it is grown to that anyway.
mem_resize:
        dec     ax
        mov     es, ax
        call    mcb_check
        mov     ax, E_BLOCK
        jc      .ret
        call    mcb_join
        cmp     bx, [es:3]
        ja      .toobig
        call    mcb_split
        call    mcb_rejoin
        clc
        ret
.toobig:
        mov     bx, [es:3]
        mov     ax, E_MEMORY
        stc
.ret:   ret
mcb_rejoin:                             ; merge the rest with what follows
        push    ax
        push    es
        cmp     byte [es:0], 'Z'
        je      .out
        mov     ax, es
        add     ax, [es:3]
        inc     ax
        mov     es, ax
        cmp     word [es:1], 0
        jne     .out
        call    mcb_join
.out:   pop     es
        pop     ax
        ret

fn_malloc:                              ; 48
        call    mem_alloc
        jc      .fail
        jmp     ok_ax
.fail:  mov     bx, [largest]
        mov     [bp + R.bx], bx
        jmp     fail

fn_mfree:                               ; 49
        mov     ax, [bp + R.es]
        dec     ax
        mov     es, ax
        call    mcb_check
        jc      .bad
        mov     word [es:1], 0
        jmp     ok
.bad:   mov     ax, E_BLOCK
        jmp     fail

fn_mresize:                             ; 4A
        mov     ax, [bp + R.es]
        call    mem_resize
        jc      .fail
        jmp     ok
.fail:  cmp     ax, E_MEMORY
        jne     .out
        mov     [bp + R.bx], bx
.out:   jmp     fail

fn_strategy:                            ; 58
        or      al, al
        jz      .get
        dec     al
        jz      .set
        dec     al
        jz      .getlink
        dec     al
        jz      .setlink
.bad:   jmp     fn_invalid
.get:   mov     ax, [memstrat]
        jmp     ok_ax
.set:   mov     al, bl                  ; 0-2, maybe with upper memory bits
        and     al, 0x3F
        cmp     al, 2
        ja      .bad
        mov     [memstrat], bl
        jmp     ok
.getlink:
        mov     al, [umb_link]
        mov     [bp + R.ax], al
        jmp     ok
.setlink:                               ; BX = 1: linked in, 0: not
        cmp     word [umb_head], 0xFFFF
        je      .bad
        cmp     bx, 1
        ja      .bad
        mov     al, bl
        call    umb_set
        jmp     ok
