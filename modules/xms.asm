; SPDX-License-Identifier: GPL-3.0-only
; XMS.KMD: extended memory for programs (XMS 2.00) and the HMA for DOS=HIGH,
; on a 286 or later. A kernel module (MODULES.md):
;
;   MODULE=XMS.KMD          in CONFIG.SYS, before what wants extended memory
;   LOADMOD XMS             later, if nothing has the HMA yet
;
; Programs find it with INT 2Fh AX=4300h/4310h and call it far, AH = the
; function. Memory is moved with the BIOS (INT 15h AH=87h), A20 is switched
; with the BIOS (INT 15h AX=2401h), else the keyboard controller, else port
; 92h. INT 15h AH=88h says 0 KB afterwards, so that older programs leave the
; memory alone. No upper memory blocks (10h-12h): that is the kernel's UMB=.
        cpu     286
        org     0

%include "kmd.inc"

        kmd     'XMS', init, exit, 0

HANDLES equ     32
struc H                                 ; a handle: what callers get is its
.used:  resb 1                          ; offset here
.locks: resb 1
.base:  resw 1                          ; KB from the start of the pool
.size:  resw 1                          ; KB
endstruc

old15:  dd      0
old2f:  dd      0
pool:   dw      0                       ; KB of it
poolkb: dw      0                       ; where it starts: 1024 or 1088 KB
hma:    db      0                       ; 1: there is one
hmaused: db     0
on:     db      0                       ; A20 on for good (function 3)
locals: dw      0                       ; and how often for function 5
how:    db      0                       ; how A20 is switched: 1 BIOS,
                                        ; 2 keyboard controller, 3 port 92h

; ---- the entry --------------------------------------------------------------

entry:  jmp     short .go               ; as the specification wants it, so
        nop                             ; that others can hook it
        nop
        nop
.go:    push    ds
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
        mov     bx, 0x0100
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

gdisable:                               ; 04
        mov     byte [on], 0
        cmp     word [locals], 0        ; (as HIMEM: fine while counted)
        jne     ok
still:  call    want
        jnz     .on
        call    a20off
        mov     bl, 0x82
        jc      error
        jmp     ok
.on:    mov     bl, 0x94                ; still on, for others
        jmp     error

lenable:                                ; 05
        call    a20on
        mov     bl, 0x82
        jc      error
        inc     word [locals]
        jmp     ok

ldisable:                               ; 06
        cmp     word [locals], 0
        je      still
        dec     word [locals]
        jmp     still

query:  call    a20test                 ; 07
        mov     bl, 0
        jc      error
        jmp     ok

; ZF clear: A20 is to stay on
want:   xor     ax, ax
        mov     al, [on]
        or      ax, [locals]
        ret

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
        mov     ah, 0x87
        pushf
        call    far [old15]
        pushf
        call    want                    ; the BIOS may have turned A20 off
        jz      .a20
        call    a20on
.a20:   popf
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

; ---- A20 --------------------------------------------------------------------

; Carry: A20 is off, memory wraps at 1 MB
a20test:
        push    ax
        push    bx
        push    ds
        push    es
        xor     ax, ax
        mov     ds, ax
        dec     ax
        mov     es, ax
        pushf
        cli
        mov     ax, [0]
        mov     bx, [es:0x10]
        not     word [es:0x10]
        cmp     ax, [0]
        mov     [es:0x10], bx
        je      .on
        popf
        stc
        jmp     short .out
.on:    popf
        clc
.out:   pop     es
        pop     ds
        pop     bx
        pop     ax
        ret

a20on:  mov     al, 1
        jmp     short a20
a20off: mov     al, 0
; AL = 1: on, 0: off, the way that worked before. Carry if it did not
a20:    pusha
        mov     bl, al
        mov     bh, [how]
        or      bh, bh
        jnz     .way
        inc     bh
.try:   mov     [how], bh               ; the first time: each in turn
        call    .switch
        jnc     .done
        inc     bh
        cmp     bh, 3
        jbe     .try
        mov     byte [how], 0
        stc
        jmp     short .done
.way:   call    .switch
.done:  popa
        ret
.switch:
        cmp     bh, 2
        jb      .bios
        je      .kbc
        in      al, 0x92                ; port 92h, bit 1 (bit 0 resets)
        and     al, 0xFC
        shl     bl, 1
        or      al, bl
        out     0x92, al
        shr     bl, 1
        jmp     short .check
.bios:  mov     ax, 0x2400
        add     al, bl
        pushf
        call    far [old15]
        jc      .ret
        jmp     short .check
.kbc:   call    .wait
        mov     al, 0xD1                ; write the output port
        out     0x64, al
        call    .wait
        mov     al, 0xDD
        shl     bl, 1
        or      al, bl
        shr     bl, 1
        out     0x60, al
        call    .wait
        mov     al, 0xFF                ; (some want this)
        out     0x64, al
        call    .wait
.check: mov     cx, 0x800               ; it may take a moment
.again: call    a20test
        sbb     al, al                  ; 0: on, FFh: off
        inc     al                      ; 1: on, 0: off
        cmp     al, bl
        je      .ret
        loop    .again
        stc
.ret:   ret
.wait:  xor     cx, cx
.busy:  in      al, 0x64
        test    al, 2
        loopnz  .busy
        ret

; ---- interrupts -------------------------------------------------------------

int15:  cmp     ah, 0x88                ; no extended memory but ours
        je      .none
        jmp     far [cs:old15]
.none:  xor     ax, ax
        push    bp
        mov     bp, sp
        and     byte [bp + 6], 0xFE     ; carry clear
        pop     bp
        iret

int2f:  cmp     ax, 0x4300
        jne     .entry
        mov     al, 0x80
        iret
.entry: cmp     ax, 0x4310
        jne     .other
        push    cs
        pop     es
        mov     bx, entry
        iret
.other: jmp     far [cs:old2f]

; ---- unloading --------------------------------------------------------------

exit:   mov     dx, m_inuse
        cmp     byte [hmaused], 0
        jne     .no
        call    want
        jnz     .no
        mov     si, handles
.each:  cmp     byte [si + H.used], 0
        jne     .no
        add     si, H_size
        cmp     si, handles_end
        jb      .each
        mov     dx, m_hooked
        mov     ax, 0x3515
        mov     di, int15
        call    .ours
        jne     .no
        mov     ax, 0x352F
        mov     di, int2f
        call    .ours
        jne     .no
        push    ds
        lds     dx, [old15]
        mov     ax, 0x2515
        int     0x21
        pop     ds
        push    ds
        lds     dx, [old2f]
        mov     ax, 0x252F
        int     0x21
        pop     ds
        clc
        retf
.no:    stc
        retf
.ours:  int     0x21
        cmp     bx, di
        jne     .ret
        mov     ax, es
        mov     bx, cs
        cmp     ax, bx
.ret:   ret

m_inuse:        db 'XMS is in use', 0
m_hooked:       db 'XMS: another program took its interrupts', 0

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

; ---- not kept ---------------------------------------------------------------

init:   pushf                           ; a 286 at least: on an 8086 the
        pop     ax                      ; flags' top four bits are always set
        and     ah, 0x0F
        push    ax
        popf
        pushf
        pop     ax
        mov     dx, m_cpu
        and     ah, 0xF0
        cmp     ah, 0xF0
        je      .fail
        mov     ax, 0x4300
        int     0x2F
        mov     dx, m_there
        cmp     al, 0x80
        je      .fail
        mov     ah, 0x88
        clc
        int     0x15
        mov     dx, m_none
        jc      .fail
        or      ax, ax
        jz      .fail
        mov     word [poolkb], 1024
        cmp     ax, 64
        jb      .nohma
        mov     byte [hma], 1           ; its first 64 KB are the HMA
        sub     ax, 64
        mov     word [poolkb], 1024 + 64
.nohma: mov     [pool], ax
        mov     ax, 0x3515
        int     0x21
        mov     [old15], bx
        mov     [old15 + 2], es
        mov     ax, 0x352F
        int     0x21
        mov     [old2f], bx
        mov     [old2f + 2], es
        call    a20test                 ; can A20 be switched?
        sbb     al, al
        inc     al                      ; 1: on now
        push    ax
        xor     al, 1
        call    a20
        pop     ax
        mov     dx, m_a20
        jc      .fail
        mov     al, 0                   ; and off, as HIMEM leaves it
        call    a20
        mov     dx, int15
        mov     ax, 0x2515
        int     0x21
        mov     dx, int2f
        mov     ax, 0x252F
        int     0x21
        mov     ax, init                ; keep what is before init
        clc
        retf
.fail:  stc
        retf

m_cpu:          db 'XMS needs a 286', 0
m_there:        db 'XMS is there already', 0
m_none:         db 'XMS: no extended memory', 0
m_a20:          db 'XMS cannot switch A20', 0
kmd_end:
