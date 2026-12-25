; SPDX-License-Identifier: GPL-3.0-only
; XMS.KMD: extended memory for programs (XMS 2.00) and the HMA for DOS=HIGH,
; on a 286 or later. A kernel module (docs/MODULES.md):
;
;   MODULE=XMS.KMD          in CONFIG.SYS, before what wants extended memory
;   LOADMOD XMS             later, if nothing has the HMA yet
;
; Programs find it with INT 2Fh AX=4300h/4310h and call it far, AH = the
; function. Memory is moved with the BIOS (INT 15h AH=87h), A20 is switched
; with the BIOS (INT 15h AX=2401h), else the keyboard controller, else port
; 92h. INT 15h AH=88h says 0 KB afterwards, so that older programs leave the
; memory alone. No upper memory blocks (10h-12h): that is the kernel's UMB=.
;
; Here is what must stay below 1 MB: the entry, the interrupts and A20. The
; functions are the core (xmscore.asm). With DOS=HIGH it goes into the HMA,
; behind DOS (INT 2Fh AX=4A02h, as HIMEM does); else it stays here. A20 is
; switched as HIMEM does it: DOS holds a local enable, and the entry switches
; A20 on for the core in the HMA and off again after it, where it was off.
        cpu     286
        org     0

%include "kmd.inc"
%include "xmscore.inc"

        kmd     'XMS', init, exit, 0

old15:  dd      0
old2f:  dd      0
core:   dd      0                       ; the core's entry
high:   db      0                       ; 1: it is in the HMA
how:    db      0                       ; how A20 is switched: 1 BIOS,
                                        ; 2 keyboard controller, 3 port 92h
later:  db      0                       ; 1: A20 off once the core is done

; ---- the entry --------------------------------------------------------------

entry:  jmp     short .go               ; as the specification wants it, so
        nop                             ; that others can hook it
        nop
        nop
.go:    cmp     byte [cs:high], 0
        jne     .high
        jmp     far [cs:core]
.high:  push    ax                      ; the core in the HMA needs A20 on:
        mov     al, 1                   ; off (Windows' WIN386 counts how
        call    a20test                 ; often to disable it), then on for
        jnc     .on                     ; the call and off again after
        call    a20
        mov     [cs:later], al
.on:    pop     ax
        call    far [cs:core]
        push    ax
        xor     al, al
        xchg    al, [cs:later]
        dec     al
        jnz     .ret
        call    a20
.ret:   pop     ax
        retf

; ---- interrupts -------------------------------------------------------------

int15:  cmp     ah, 0x88                ; no extended memory but ours
        je      .none
        cmp     ah, 0x87                ; a move: A20 as it was before, for
        je      .move                   ; the core and DOS in the HMA
.old:   jmp     far [cs:old15]
.none:  xor     ax, ax
        push    bp
        mov     bp, sp
        and     byte [bp + 6], 0xFE     ; carry clear
        pop     bp
        iret
.move:  call    a20test
        jc      .old                    ; off: the BIOS leaves it so
        pushf
        call    far [cs:old15]
        pushf                           ; the BIOS's flags
        call    a20test                 ; (Award's leaves A20 off, SeaBIOS on)
        jnc     .ret
        push    ax
        mov     al, 1
        call    a20
        pop     ax
.ret:   popf
        retf    2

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

; ---- A20 --------------------------------------------------------------------

; for the core, far: AL = 0 off, 1 on (carry: it did not work), 2 test
; (carry: off). The core in the HMA cannot switch A20 off under itself: the
; entry does that on the way out, and until then it counts as off.
sa20:   cmp     al, 2
        je      .test
        cmp     byte [cs:high], 0
        je      .switch
        mov     byte [cs:later], 1
        or      al, al
        jz      .out
        mov     byte [cs:later], 0
.switch:
        call    a20
.out:   retf
.test:  cmp     byte [cs:later], 0
        stc
        jne     .out
        call    a20test
        retf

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

; AL = 1: on, 0: off, the way that worked before. Carry if it did not
a20:    pusha
        push    ds
        push    cs
        pop     ds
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
.done:  pop     ds
        popa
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

; ---- unloading --------------------------------------------------------------

exit:   mov     dx, m_inuse
        cmp     byte [high], 0
        jne     .no
        les     di, [core]              ; nothing open in the core?
        cmp     byte [es:di + CORE.hmaused], 0
        jne     .no
        cmp     byte [es:di + CORE.on], 0
        jne     .no
        cmp     word [es:di + CORE.locals], 0
        jg      .no
        mov     si, [es:di + CORE.handles]
.each:  cmp     byte [es:si + H.used], 0
        jne     .no
        add     si, H_size
        cmp     si, [es:di + CORE.hend]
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
stub_end:

; ---- the core, if it stays here ---------------------------------------------

        align   16, db 0
low:    incbin  "xmslow.bin"
low_end:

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
        mov     word [core + 2], cs     ; the core here, for now
        add     word [core + 2], (low - $$) / 16
        les     di, [core]
        mov     word [es:di + CORE.stub], sa20
        mov     [es:di + CORE.stub + 2], cs
        mov     word [es:di + CORE.poolkb], 1024
        cmp     ax, 64
        jb      .nohma
        mov     byte [es:di + CORE.hma], 1      ; its first 64 KB are the HMA
        sub     ax, 64
        mov     word [es:di + CORE.poolkb], 1024 + 64
.nohma: mov     [es:di + CORE.pool], ax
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
        mov     ax, 0x4A01              ; room behind DOS in the HMA?
        xor     bx, bx
        int     0x2F
        mov     ax, low_end             ; no: keep the core here
        cmp     bx, hcore_end - hcore
        jb      .keep
        cmp     di, HIGH_ORG            ; (its segment cannot be above FFFFh)
        ja      .keep
        test    di, 15
        jnz     .keep
        mov     ax, 0x4A02              ; (A20 on for good, through us)
        mov     bx, hcore_end - hcore
        int     0x2F
        mov     ax, low_end
        cmp     di, 0xFFFF
        je      .keep
        mov     dx, di                  ; there, its variables as here
        mov     si, hcore
        mov     cx, hcore_end - hcore
        rep     movsb
        mov     di, dx
        push    ds
        lds     si, [core]
        add     si, CORE.stub
        add     di, CORE.stub
        mov     cx, CORE.handles - CORE.stub    ; (where its handles are
                                                ; it knows itself)
        rep     movsb
        pop     ds
        mov     di, dx
        mov     byte [es:di + CORE.high], 1
        mov     byte [high], 1
        mov     ax, HIGH_ORG            ; FFFF:DX as HIGH_ORG's segment
        sub     ax, dx
        shr     ax, 4
        neg     ax
        dec     ax
        mov     word [core], HIGH_ORG
        mov     [core + 2], ax
        mov     ax, stub_end            ; and keep only what is before it
.keep:  clc
        retf
.fail:  stc
        retf

m_cpu:          db 'XMS needs a 286', 0
m_there:        db 'XMS is there already', 0
m_none:         db 'XMS: no extended memory', 0
m_a20:          db 'XMS cannot switch A20', 0
hcore:  incbin  "xmshigh.bin"           ; the core for the HMA
hcore_end:
kmd_end:
