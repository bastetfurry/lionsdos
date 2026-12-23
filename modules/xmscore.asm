; SPDX-License-Identifier: GPL-3.0-only
; XMS.KMD's core, the XMS functions: assembled twice (Makefile), at ORG 0 to
; run in the module below 1 MB and with HIGH at F000h to run in the HMA, where
; xms.asm puts it with DOS=HIGH. Its header (xmscore.inc) carries what
; xms.asm sets up. A20 is switched by xms.asm, which stays below 1 MB.
        cpu     286
%include "xmscore.inc"
%ifdef HIGH
        org     HIGH_ORG
%else
        org     0
%endif

        jmp     near dispatch           ; CORE.entry
        db      0
stub:   dd      0                       ; xms.asm's A20 routine
pool:   dw      0                       ; KB of it
poolkb: dw      0                       ; where it starts: 1024 or 1088 KB
hma:    db      0                       ; 1: there is one
high:   db      0                       ; 1: this is in the HMA
hmaused: db     0
on:     db      0                       ; A20 on for good (function 3)
locals: dw      0                       ; and how often for function 5
        dw      handles, handles_end
%if $ - $$ != CORE_size
%error "the core's header does not match xmscore.inc"
%endif

; ---- the entry (xms.asm's jumps here) ----------------------------------------

dispatch:
        push    ds
        push    es
        push    si
        push    di
        push    cx
        push    cs
        pop     es
        mov     [cs:cds], ds
        push    cs
        pop     ds
        cld
        cmp     ah, 0x0F
        ja      .none
        push    bx
        mov     bl, ah
        xor     bh, bh
        add     bx, bx
        mov     di, [funcs + bx]
        pop     bx
        call    di
.out:   pop     cx
        pop     di
        pop     si
        pop     es
        pop     ds
        retf
.none:  mov     bl, 0x80                ; not implemented
        xor     ax, ax
        jmp     .out

funcs:  dw      version, hmaget, hmafree, genable, gdisable, lenable, ldisable
        dw      query, free, alloc, release, move, xlock, unlock, info, realloc

error:  xor     ax, ax                  ; BL = why
        ret
ok:     mov     ax, 1
        ret

version:                                ; 00
        mov     ax, 0x0200
        mov     bx, 0x0310              ; the revision: Windows 3.1's Setup
                                        ; wants 3.00 or later, HIMEM's own,
                                        ; and replaces any older than 3.10
        mov     dl, [hma]
        xor     dh, dh
        ret

hmaget: mov     bl, 0x90                ; 01: there is none
        cmp     byte [hma], 0
        je      error
        mov     bl, 0x91                ; in use
        cmp     byte [hmaused], 0
        jne     error
        inc     byte [hmaused]
        jmp     ok

hmafree:                                ; 02
        mov     bl, 0x93
        cmp     byte [hmaused], 0
        je      error
        dec     byte [hmaused]
        jmp     ok

genable:                                ; 03
        call    a20on
        mov     bl, 0x82
        jc      error
        mov     byte [on], 1
        jmp     ok

; As HIMEM 2.77 does it: the count goes below 0 too, and A20 goes off
; while it is not above 0, whether on for good or not; off already: 82h.
; With DOS=HIGH DOS holds one local enable, as with HIMEM.
gdisable:                               ; 04
        mov     byte [on], 0
still:  cmp     word [locals], 0
        jg      ok
        mov     bl, 0x82
        call    a20test
        jc      error
        call    a20off
        jc      error
        jmp     ok

lenable:                                ; 05
        call    a20on
        mov     bl, 0x82
        jc      error
        inc     word [locals]
        jmp     ok

ldisable:                               ; 06
        dec     word [locals]
        jmp     still

query:  call    a20test                 ; 07
        mov     bl, 0
        jc      error
        jmp     ok

; 08: AX = the largest free block, DX = all that is free, KB
free:   call    largest
        mov     dx, [pool]
        mov     si, handles
.used:  cmp     byte [si + H.used], 0
        je      .next
        sub     dx, [si + H.size]
.next:  add     si, H_size
        cmp     si, handles_end
        jb      .used
        mov     bl, 0
        or      dx, dx
        jnz     .ret
        mov     bl, 0xA0
.ret:   ret

; 09: DX KB, DX = its handle
alloc:  mov     cx, dx
        mov     bl, 0xA1                ; no handle left
        mov     di, handles
.find:  cmp     byte [di + H.used], 0
        je      .got
        add     di, H_size
        cmp     di, handles_end
        jb      .find
        jmp     error
.got:   xor     si, si                  ; none to leave out
        call    gap
        mov     bl, 0xA0                ; no room
        jc      error
        mov     byte [di + H.used], 1
        mov     byte [di + H.locks], 0
        mov     [di + H.base], ax
        mov     [di + H.size], cx
        mov     dx, di
        jmp     ok

; 0A: handle DX
release:
        call    handle
        jc      error
        mov     bl, 0xAB                ; locked
        cmp     byte [di + H.locks], 0
        jne     error
        mov     byte [di + H.used], 0
        jmp     ok

; 0C: handle DX, DX:BX = where it is
xlock:  call    handle
        jc      error
        mov     bl, 0xAC
        cmp     byte [di + H.locks], 0xFF
        je      error
        inc     byte [di + H.locks]
        call    linear
        mov     bx, ax
        jmp     ok

; 0D
unlock: call    handle
        jc      error
        mov     bl, 0xAA                ; not locked
        cmp     byte [di + H.locks], 0
        je      error
        dec     byte [di + H.locks]
        jmp     ok

; 0E: handle DX: BH = its locks, BL = handles free, DX = its size
info:   call    handle
        jc      error
        mov     bh, [di + H.locks]
        mov     dx, [di + H.size]
        xor     bl, bl
        mov     si, handles
.count: cmp     byte [si + H.used], 0
        jne     .next
        inc     bl
.next:  add     si, H_size
        cmp     si, handles_end
        jb      .count
        jmp     ok

; 0F: handle DX to BX KB. Where it is if there is room behind it, else
; elsewhere, moved
realloc:
        mov     cx, bx
        call    handle
        jc      error
        mov     bl, 0xAB
        cmp     byte [di + H.locks], 0
        jne     error
        mov     si, di                  ; itself left out
        mov     ax, [di + H.base]
        call    room
        jnc     .here
        call    gap
        mov     bl, 0xA0
        jc      error
        push    cx
        push    ax                      ; the new place
        call    linear
        mov     [msrc], ax
        mov     [msrc + 2], dx
        pop     ax
        push    ax
        push    word [di + H.base]
        mov     [di + H.base], ax
        call    linear
        pop     word [di + H.base]
        mov     [mdst], ax
        mov     [mdst + 2], dx
        mov     ax, [di + H.size]       ; its old size, bytes
        mov     dx, ax
        shl     ax, 10
        shr     dx, 6
        mov     [mlen], ax
        mov     [mlen + 2], dx
        push    di
        call    copy
        pop     di
        pop     ax
        pop     cx
        mov     bl, 0xA9
        jc      error
.here:  mov     [di + H.base], ax
        mov     [di + H.size], cx
        jmp     ok

; 0B: DS:SI = length (dword, even), source handle, offset, destination
; handle, offset; handle 0: the offset is segment:offset below 1 MB
move:   push    ds
        mov     ds, [cds]
        mov     di, mlen
        mov     cx, 8
        rep     movsw
        pop     ds
        mov     bl, 0xA7                ; length
        test    byte [mlen], 1
        jnz     .err
        mov     si, msrc - 2
        mov     bl, 0xA3
        call    .end
        jc      .err
        mov     si, mdst - 2
        mov     bl, 0xA5
        call    .end
        jc      .err
        call    copy
        mov     bl, 0xA9
        jc      .err
        jmp     ok
.err:   jmp     error

; SI = handle, then the offset: make that a linear address. BL = the error
; for the handle, BL + 1 for the offset
.end:   mov     dx, [si]
        or      dx, dx
        jnz     .xms
        mov     ax, [si + 4]            ; segment:offset
        mov     dx, ax
        shl     ax, 4
        shr     dx, 12
        add     ax, [si + 2]
        adc     dx, 0
        jmp     short .put
.xms:   push    bx
        call    handle
        pop     bx
        jc      .ret
        inc     bx                      ; the offset now
        mov     ax, [si + 2]            ; within it
        mov     dx, [si + 4]
        call    .within
        ja      .bad
        mov     bl, 0xA7                ; then the length, as HIMEM
        add     ax, [mlen]
        adc     dx, [mlen + 2]
        jc      .bad
        call    .within
        ja      .bad
        call    linear
        add     ax, [si + 2]
        adc     dx, [si + 4]
.put:   mov     [si + 2], ax
        mov     [si + 4], dx
        clc
.ret:   ret
.bad:   stc
        ret
; DX:AX against the size of block DI: "above" if past its end
.within:
        mov     cx, [di + H.size]
        push    bx
        mov     bx, cx
        shl     bx, 10
        shr     cx, 6
        cmp     dx, cx
        jne     .cmp
        cmp     ax, bx
.cmp:   pop     bx
        ret

; ---- helpers ----------------------------------------------------------------

; DX = a handle: DI = it, else carry, BL = A2h
handle: mov     di, dx
        sub     dx, handles
        jb      .bad
        cmp     di, handles_end
        jae     .bad
        mov     ax, dx
        mov     dx, di
        push    bx
        mov     bl, H_size
        div     bl
        pop     bx
        or      ah, ah
        jnz     .bad
        cmp     byte [di + H.used], 0
        je      .bad
        clc
        ret
.bad:   mov     dx, di
        mov     bl, 0xA2
        stc
        ret

; DX:AX = where the block DI starts
linear: mov     ax, [di + H.base]
        add     ax, [poolkb]
        mov     dx, ax
        shl     ax, 10
        shr     dx, 6
        ret

; Carry if the CX KB from AX are not free; SI = a handle to leave out
room:   push    bx
        push    dx
        mov     bx, ax
        add     bx, cx                  ; BX = its end
        jc      .no
        cmp     bx, [pool]
        ja      .no
        push    di
        mov     di, handles
.each:  cmp     byte [di + H.used], 0
        je      .next
        cmp     di, si
        je      .next
        cmp     word [di + H.size], 0
        je      .next
        cmp     bx, [di + H.base]       ; ends before it?
        jbe     .next
        mov     dx, [di + H.base]       ; starts after it?
        add     dx, [di + H.size]
        cmp     dx, ax
        ja      .no2
.next:  add     di, H_size
        cmp     di, handles_end
        jb      .each
        pop     di
        pop     dx
        pop     bx
        clc
        ret
.no2:   pop     di
.no:    pop     dx
        pop     bx
        stc
        ret

; AX = the lowest place with CX KB free (SI left out), else carry
gap:    xor     ax, ax
        call    room
        jnc     .ret
        push    di
        mov     di, handles
        mov     dx, 0xFFFF              ; DX = the lowest found
.each:  cmp     byte [di + H.used], 0
        je      .next
        cmp     di, si
        je      .next
        mov     ax, [di + H.base]       ; right behind a block
        add     ax, [di + H.size]
        cmp     ax, dx
        jae     .next
        call    room
        jc      .next
        mov     dx, ax
.next:  add     di, H_size
        cmp     di, handles_end
        jb      .each
        mov     ax, dx
        pop     di
        cmp     ax, 0xFFFF              ; (a block cannot start there)
        cmc
.ret:   ret

; AX = the largest free block, KB
largest:
        push    di
        xor     si, si
        xor     bx, bx                  ; the largest so far
        xor     ax, ax
        mov     di, handles - H_size    ; the start of the pool, then
.each:  call    .free                   ; behind each block
.next:  add     di, H_size
        cmp     di, handles_end
        jae     .done
        cmp     byte [di + H.used], 0
        je      .next
        mov     ax, [di + H.base]
        add     ax, [di + H.size]
        jmp     .each
.done:  mov     ax, bx
        pop     di
        ret
; how much is free from AX on: up to the next block or the end, 0 if a
; block covers AX
.free:  push    di
        mov     cx, [pool]              ; CX = where the next one starts
        mov     di, handles
.block: cmp     byte [di + H.used], 0
        je      .on
        cmp     word [di + H.size], 0
        je      .on
        mov     dx, [di + H.base]
        cmp     dx, ax
        ja      .after
        add     dx, [di + H.size]
        cmp     dx, ax
        ja      .covered
        jmp     short .on
.after: cmp     dx, cx
        jae     .on
        mov     cx, dx
.on:    add     di, H_size
        cmp     di, handles_end
        jb      .block
        sub     cx, ax
        jb      .covered
        cmp     cx, bx
        jbe     .covered
        mov     bx, cx
.covered:
        pop     di
        ret

; Copy [mlen] bytes from [msrc] to [mdst], linear; with the BIOS, at most
; 64 KB at a time. A target above an overlapping source: from the end
copy:   mov     ax, 0                   ; step: 64 KB
        mov     dx, 1
        mov     byte [back], 0
        mov     bx, [mdst]              ; source < target < source + length?
        mov     cx, [mdst + 2]
        sub     bx, [msrc]
        sbb     cx, [msrc + 2]
        jb      .loop
        mov     si, bx
        or      si, cx
        jz      .loop
        cmp     cx, [mlen + 2]
        jne     .cmp
        cmp     bx, [mlen]
.cmp:   jae     .loop
        inc     byte [back]
        or      cx, cx                  ; less than 64 KB apart: that
        jnz     .loop                   ; at a time
        and     bl, 0xFE
        jz      .loop
        mov     ax, bx
        xor     dx, dx
.loop:  mov     [step], ax
        mov     [step + 2], dx
.chunk: mov     ax, [mlen]
        mov     dx, [mlen + 2]
        mov     cx, ax
        or      cx, dx
        jz      .done
        cmp     dx, [step + 2]          ; this time: the rest or a step
        jne     .less
        cmp     ax, [step]
.less:  jbe     .size
        mov     ax, [step]
        mov     dx, [step + 2]
.size:  sub     [mlen], ax
        sbb     [mlen + 2], dx
        mov     cx, ax                  ; bytes, 0 for 64 KB
        mov     si, msrc
        call    .addr
        mov     di, gdt + 0x12
        call    .desc
        mov     si, mdst
        call    .addr
        mov     di, gdt + 0x1A
        call    .desc
        cmp     byte [back], 0
        jne     .bios
        add     [msrc], cx
        adc     word [msrc + 2], 0
        add     [mdst], cx
        adc     word [mdst + 2], 0
        or      cx, cx
        jnz     .bios
        inc     word [msrc + 2]
        inc     word [mdst + 2]
.bios:  shr     cx, 1
        jnz     .words
        mov     ch, 0x80
.words: mov     si, gdt
        mov     ah, 0x87                ; (xms.asm keeps A20 as it was)
        int     0x15
        jnc     .chunk
        ret
.done:  clc
        ret
; DX:AX = the address at [SI] for this chunk: from the end, the rest after it
.addr:  mov     ax, [si]
        mov     dx, [si + 2]
        cmp     byte [back], 0
        je      .ret
        add     ax, [mlen]
        adc     dx, [mlen + 2]
.ret:   ret
.desc:  mov     [di], ax                ; base 0-15, 16-23, 24-31
        mov     [di + 2], dl
        mov     [di + 5], dh
        ret

; ---- A20, through xms.asm ----------------------------------------------------

a20test:                                ; carry: off
        mov     al, 2
        jmp     short a20
a20on:  mov     al, 1
        jmp     short a20
a20off: mov     al, 0
a20:    call    far [stub]              ; carry: it did not work
        ret

; ---- data -------------------------------------------------------------------

cds:    dw      0                       ; the caller's DS
back:   db      0
step:   dd      0
mlen:   dd      0                       ; function 0Bh's structure
        dw      0
msrc:   dd      0
        dw      0
mdst:   dd      0
gdt:    times 0x10 db 0                 ; for INT 15h AH=87h
        dw      0xFFFF, 0
        db      0, 0x93, 0, 0
        dw      0xFFFF, 0
        db      0, 0x93, 0, 0
        times 0x10 db 0

handles:
        times HANDLES * H_size db 0
handles_end:
