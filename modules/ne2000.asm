; SPDX-License-Identifier: GPL-3.0-only
; NE2000.KMD: a packet driver for NE2000 and NE1000 cards (docs/NETWORK.md),
; a LionsDOS extension.
;
;   MODULE=NE2000.KMD [INT=60] [IO=300] [IRQ=3] [/8]
;
; INT: where programs find it, 60h to 80h (hex). IO: the card's ports (hex);
; without it 300h, 280h, 320h, 340h and 360h are tried. IRQ: 3 if not given;
; 2 is 9 on an AT. /8: bytes, not words, through the card's data port, as
; on an 8088 or 8086 always (the card sits in an 8-bit slot there).
;
; The interface is FTP Software's packet driver specification, version
; 1.11: the basic functions and of the extended ones the receive modes (20,
; 21), the statistics (24) and a new address (25); no multicast lists (22,
; 23 answer NO_MULTICAST). Class 1 (Ethernet II), type 54. Function 5
; (terminate) answers CANT_TERMINATE: LOADMOD /U NE2000 unloads it while no
; handle is open.
;
; The card: a DP8390 whose memory is reached through remote DMA. The
; NE2000 has 16 KB at 4000h, the NE1000 8 KB at 2000h; the first six pages
; are for sending, the rest is the receive ring. Its address PROM holds
; every byte twice on an NE2000.
;
; Receivers are called on a stack of the driver's own, with interrupts on
; and the card's IRQ masked, as the specification allows.

        cpu     8086
        %include "kmd.inc"

        kmd     'NE2000', init, exit, 0

; the DP8390's registers, page 0 (CR's bits 6 and 7 = 0)
CR      equ     0x00
PSTART  equ     0x01
PSTOP   equ     0x02
BNRY    equ     0x03
TPSR    equ     0x04
TBCR0   equ     0x05
TBCR1   equ     0x06
ISR     equ     0x07
RSAR0   equ     0x08
RSAR1   equ     0x09
RBCR0   equ     0x0A
RBCR1   equ     0x0B
RXCR     equ     0x0C
TXCR     equ     0x0D
DCR     equ     0x0E
IMR     equ     0x0F
CURR    equ     0x07                    ; page 1; PAR0 to 5 at 1, MAR at 8
DATA    equ     0x10                    ; the NE2000's data port
RESET   equ     0x1F                    ; reading it resets the card

; CR: page 0 or 1 (40h), abort remote DMA (20h), read (08h), write (10h),
; transmit (04h), start (02h), stop (01h)
CR_STOP equ     0x21
CR_RUN  equ     0x22
CR_P1   equ     0x62                    ; page 1, running
CR_READ equ     0x0A
CR_WRITE equ    0x12
CR_SEND equ     0x26

; ISR's bits
I_PRX   equ     0x01                    ; received
I_PTX   equ     0x02                    ; sent
I_RXE   equ     0x04                    ; receive error
I_TXE   equ     0x08                    ; send error
I_OVW   equ     0x10                    ; the ring is full
I_RDC   equ     0x40                    ; remote DMA done
I_RST   equ     0x80                    ; reset

PD_CLASS equ    1                       ; Ethernet II
PD_TYPE equ     54                      ; NE2000

; errors, in DH with carry
E_HANDLE equ    1
E_CLASS equ     2
E_TYPE  equ     3
E_NUMBER equ    4
E_BADTYPE equ   5
E_MULTI equ     6
E_TERM  equ     7
E_MODE  equ     8
E_SPACE equ     9
E_INUSE equ     10
E_CMD   equ     11
E_SEND  equ     12
E_ADDR  equ     14

NSLOTS  equ     6                       ; handles
STACK   equ     512                     ; for the receivers

struc S                                 ; a handle is the offset of its slot
.used:  resb 1
.len:   resb 1                          ; of the type, 0 to 8
.type:  resb 8                          ; what bytes 12 on of a frame are
.recv:  resd 1                          ; the receiver
        resb 2
endstruc

struc F                                 ; the caller's registers, at BP
.ax:    resw 1
.bx:    resw 1
.cx:    resw 1
.dx:    resw 1
.si:    resw 1
.di:    resw 1
.bp:    resw 1
.es:    resw 1
.ds:    resw 1
.ip:    resw 1
.cs:    resw 1
.flags: resw 1
endstruc

; ---- the interface ----------------------------------------------------------

entry:  jmp     strict near dispatch    ; the signature at entry + 3
        db      'PKT DRVR', 0

dispatch:
        push    ds
        push    es
        push    bp
        push    di
        push    si
        push    dx
        push    cx
        push    bx
        push    ax
        mov     bp, sp
        cld
        push    cs
        pop     ds
        and     byte [bp + F.flags], 0xFE
        mov     bl, ah
        cmp     bl, 7
        jbe     .known
        sub     bl, 20 - 8              ; 20 to 25 after 1 to 7
        cmp     bl, 8
        jb      .bad
        cmp     bl, 13
        ja      .bad
.known: mov     bh, 0
        shl     bx, 1
        mov     bx, [funcs + bx]
        push    bx
        mov     bx, [bp + F.bx]
        ret                             ; to the function, which returns here
.bad:   mov     dh, E_CMD
        stc
done:   jnc     .ok
        mov     [bp + F.dx + 1], dh
        or      byte [bp + F.flags], 1
.ok:    pop     ax
        pop     bx
        pop     cx
        pop     dx
        pop     si
        pop     di
        pop     bp
        pop     es
        pop     ds
        iret

funcs:  dw      dispatch.bad, info, access, release, send, terminate
        dw      address, reset, rcvmode, getmode, nomulti, nomulti, stats
        dw      setaddr

; The functions: AX to ES as the caller's, but DS = ours and BP = the frame.
; They return to done: carry and DH = the error, or not

; 1: AL = functionality (2: basic and extended), BX = version, CH = class,
; DX = type, CL = number, DS:SI = name
info:   mov     word [bp + F.bx], 1
        mov     word [bp + F.cx], PD_CLASS * 256
        mov     word [bp + F.dx], PD_TYPE
        mov     word [bp + F.si], name
        mov     [bp + F.ds], cs
        mov     byte [bp + F.ax], 2
        jmp     short ok

; 2: AL = class, BX = type, DL = number, DS:SI = the frame type, CX its
; length, ES:DI = the receiver; AX = the handle
access: mov     dh, E_CLASS
        cmp     al, PD_CLASS
        jne     fail
        mov     dh, E_TYPE
        cmp     bx, -1
        je      .type
        cmp     bx, PD_TYPE
        jne     fail
.type:  mov     dh, E_NUMBER
        cmp     dl, 0
        jne     fail
        mov     dh, E_BADTYPE
        cmp     cx, 8
        ja      fail
        mov     bx, slots               ; the same type taken?
        xor     ax, ax                  ; a free slot
.slot:  cmp     byte [bx + S.used], 0
        jne     .same
        or      ax, ax
        jnz     .next
        mov     ax, bx
        jmp     short .next
.same:  cmp     [bx + S.len], cl
        jne     .next
        push    cx
        push    si
        push    es
        push    di
        mov     es, [bp + F.ds]
        mov     di, si
        lea     si, [bx + S.type]
        repe    cmpsb
        pop     di
        pop     es
        pop     si
        pop     cx
        mov     dh, E_INUSE
        je      fail
.next:  add     bx, S_size
        cmp     bx, slots + NSLOTS * S_size
        jb      .slot
        mov     dh, E_SPACE
        or      ax, ax
        jz      fail
        xchg    ax, bx
        mov     [bx + S.len], cl
        mov     [bx + S.recv], di
        mov     [bx + S.recv + 2], es
        push    cs
        pop     es
        lea     di, [bx + S.type]
        mov     ds, [bp + F.ds]
        rep     movsb
        push    cs
        pop     ds
        mov     byte [bx + S.used], 1
        mov     [bp + F.ax], bx
ok:     clc
        jmp     done

; 3: BX = the handle
release:
        call    handle
        mov     byte [bx + S.used], 0
        jmp     ok

; 5: BX = the handle
terminate:
        call    handle
        mov     dh, E_TERM
fail:   stc
        jmp     done

; 22, 23
nomulti:
        mov     dh, E_MULTI
        jmp     fail

; 6: BX = the handle, ES:DI = where, CX = room; CX = 6
address:
        call    handle
        mov     dh, E_SPACE
        cmp     cx, 6
        jb      fail
        mov     word [bp + F.cx], 6
        mov     si, t_par
        mov     cx, 6
.copy:  lodsw
        mov     al, ah
        stosb
        loop    .copy
        jmp     ok

; 25: ES:DI = the address, CX = 6
setaddr:
        mov     dh, E_ADDR
        cmp     cx, 6
        jne     fail
        mov     si, t_par
.copy:  mov     al, [es:di]
        inc     di
        mov     [si + 1], al
        lodsw
        loop    .copy
        ; and on: the card takes it
; 7: BX = the handle
reset:  call    mask
        call    hwinit
        call    restore
        jmp     ok

; 20: BX = the handle, CX = the mode, 1 to 6
rcvmode:
        call    handle
        mov     dh, E_MODE
        mov     bx, cx
        dec     bx
        cmp     bx, 6
        jae     fail
        mov     [mode], cl
        mov     al, [rcrs + bx]
        mov     [t_rcr + 1], al
        mov     ah, RXCR
        call    wreg
        jmp     ok

; 21: BX = the handle; AX = the mode
getmode:
        call    handle
        mov     al, [mode]
        mov     ah, 0
        mov     [bp + F.ax], ax
        jmp     ok

; 24: DS:SI = the statistics
stats:  mov     word [bp + F.si], st_in
        mov     [bp + F.ds], cs
        jmp     ok

; 4: DS:SI = the frame, CX = its length
send:   mov     dh, E_SEND
        cmp     cx, 1514
        ja      fail
        cmp     cx, 60                  ; the shortest the wire takes; the
        jae     .long                   ; caller's bytes behind it fill it
        mov     cx, 60
.long:  call    mask
        push    ax
        push    cx
        xor     cx, cx
.idle:  mov     ah, CR                  ; the last frame gone?
        call    rreg
        test    al, 0x04
        loopnz  .idle
        pop     cx
        push    cx
        mov     ds, [bp + F.ds]
        mov     ax, [cs:t_tpsr]         ; AH = the page to send from
        mov     al, 0
        call    rdmaw
        push    cs
        pop     ds
        pop     cx
        mov     al, cl
        mov     ah, TBCR0
        call    wreg
        mov     al, ch
        mov     ah, TBCR1
        call    wreg
        mov     ax, CR * 256 + CR_SEND
        call    wreg
        mov     ax, cx
        mov     bx, st_out
        call    count
        pop     ax
        call    restore
        jmp     ok

; BX = a handle in use, else back to the caller's caller with BAD_HANDLE
handle: cmp     bx, slots
        jb      .bad
        cmp     bx, slots + NSLOTS * S_size
        jae     .bad
        test    bl, S_size - 1
        jnz     .bad
        cmp     byte [bx + S.used], 0
        je      .bad
        ret
.bad:   pop     dx
        mov     dh, E_HANDLE
        jmp     fail

; ---- the card ---------------------------------------------------------------

; AL to the register in AH
wreg:   mov     dx, [cs:base]
        or      dl, ah
        out     dx, al
        ret

; AL = the register in AH
rreg:   mov     dx, [cs:base]
        or      dl, ah
        in      al, dx
        ret

; Remote DMA from the card's AX to ES:DI, CX bytes; DI behind them
rdmar:  push    cx
        mov     bl, CR_READ
        call    rdma
        pop     cx
        test    byte [cs:wide], 1
        jz      .bytes
        shr     cx, 1
        cpu     286
        rep     insw
        cpu     8086
        jnc     rdc
        in      ax, dx
        stosb
        jmp     short rdc
.bytes: jcxz    rdc
.byte:  in      al, dx
        stosb
        loop    .byte
        jmp     short rdc

; Remote DMA from DS:SI to the card's AX, CX bytes
rdmaw:  push    cx
        mov     bl, CR_WRITE
        call    rdma
        pop     cx
        test    byte [cs:wide], 1
        jz      .bytes
        inc     cx
        shr     cx, 1
        cpu     286
        rep     outsw
        cpu     8086
        jmp     short rdc
.bytes: jcxz    rdc
.byte:  lodsb
        out     dx, al
        loop    .byte
; until the card says it is done
rdc:    xor     cx, cx
.wait:  mov     ah, ISR
        call    rreg
        test    al, I_RDC
        loopz   .wait
        mov     ax, ISR * 256 + I_RDC
        jmp     short wreg

; Start remote DMA BL at AX, CX bytes (even with words); DX = the data port
rdma:   test    byte [cs:wide], 1
        jz      .even
        inc     cx
        and     cl, 0xFE
.even:  push    ax
        mov     al, cl
        mov     ah, RBCR0
        call    wreg
        mov     al, ch
        mov     ah, RBCR1
        call    wreg
        pop     cx
        mov     al, cl
        mov     ah, RSAR0
        call    wreg
        mov     al, ch
        mov     ah, RSAR1
        call    wreg
        mov     al, bl
        mov     ah, CR
        call    wreg
        mov     dx, [cs:base]
        or      dl, DATA
        ret

; Mask the card's IRQ; AH = its bit as it was, for restore
mask:   mov     dx, [cs:picport]
        in      al, dx
        mov     ah, al
        or      al, [cs:irqbit]
        out     dx, al
        and     ah, [cs:irqbit]
        ret

; The card's IRQ's bit = AH
restore:
        mov     dx, [cs:picport]
        in      al, dx
        or      al, [cs:irqbit]
        xor     al, [cs:irqbit]
        or      al, ah
        out     dx, al
        ret

; The card as after a reset: stopped, the ring empty, then running
hwinit: push    si
        mov     si, inittab
.reg:   lodsw
        xchg    al, ah
        call    wreg
        cmp     si, inittab_end
        jb      .reg
        pop     si
        ret

; ---- receiving --------------------------------------------------------------

irq:    push    ax
        push    ds
        push    cs
        pop     ds
        mov     [savess], ss
        mov     [savesp], sp
        mov     ax, cs
        mov     ss, ax
        mov     sp, stack + STACK
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        push    es
        call    mask
        mov     al, 0x20
        cmp     byte [picport], 0x21
        je      .master
        out     0xA0, al
.master:
        out     0x20, al
        sti
        cld
.more:  mov     ah, ISR
        call    rreg
        and     al, I_PRX | I_PTX | I_RXE | I_TXE | I_OVW
        jz      .done
        call    wreg                    ; (AH = ISR) these are seen to
        test    al, I_OVW
        jz      .rx
        call    hwinit                  ; what is in the ring is lost
        mov     bx, st_lost
        call    one
        jmp     .more
.rx:    push    ax
        test    al, I_RXE
        jz      .rxok
        mov     bx, st_ein
        call    one
.rxok:  pop     ax
        push    ax
        test    al, I_PRX | I_RXE
        jz      .tx
        call    drain
.tx:    pop     ax
        test    al, I_TXE
        jz      .more
        mov     bx, st_eout
        call    one
        jmp     .more
.done:  cli
        mov     ah, 0
        call    restore
        pop     es
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        mov     ss, [savess]
        mov     sp, [savesp]
        pop     ds
        pop     ax
        iret

; The frames in the ring to their receivers
drain:  mov     ah, BNRY
        call    rreg
        inc     ax
        cmp     al, [t_pstop + 1]
        jb      .page
        mov     al, [t_pstart + 1]
.page:  mov     [page], al
        mov     ax, CR * 256 + CR_P1
        call    wreg
        mov     ah, CURR
        call    rreg
        mov     [curr], al
        mov     ax, CR * 256 + CR_RUN
        call    wreg
        mov     al, [curr]
        cmp     al, [page]
        je      .ret
        push    cs
        pop     es
        mov     di, hdr
        mov     ah, [page]
        mov     al, 0
        mov     cx, HDR
        call    rdmar
        mov     al, [hdr + 1]           ; the next frame's page
        cmp     al, [t_pstart + 1]
        jb      .lost
        cmp     al, [t_pstop + 1]
        jae     .lost
        mov     ax, [hdr + 2]
        sub     ax, 4                   ; its length counts the 4 bytes
        mov     [len], ax
        cmp     ax, 14
        jb      .lost
        cmp     ax, 1518
        ja      .lost
        test    byte [hdr], 1           ; received well
        jz      .next
        call    deliver
.next:  mov     al, [hdr + 1]
.bnry:  dec     ax                      ; BNRY: the page before the next
        cmp     al, [t_pstart + 1]
        jae     .set
        mov     al, [t_pstop + 1]
        dec     ax
.set:   mov     ah, BNRY
        call    wreg
        jmp     drain
.lost:  mov     bx, st_ein              ; the ring makes no sense: drop all
        call    one
        mov     al, [curr]
        jmp     .bnry
.ret:   ret

; The frame at [page] to the receiver of its type, if there is one
deliver:
        mov     si, slots
.slot:  cmp     byte [si + S.used], 0
        je      .next
        mov     cl, [si + S.len]
        mov     ch, 0
        push    si
        mov     di, hdr + 4 + 12        ; behind the two addresses
        add     si, S.type
        cmp     cx, cx                  ; (length 0: every frame)
        repe    cmpsb
        pop     si
        je      .found
.next:  add     si, S_size
        cmp     si, slots + NSLOTS * S_size
        jb      .slot
.lost:  mov     bx, st_lost
        jmp     one
.found: mov     [slot], si
        mov     bx, si
        mov     cx, [len]
        xor     ax, ax
        call    far [si + S.recv]       ; a buffer, please
        push    cs
        pop     ds
        mov     ax, es
        or      ax, di
        jz      .lost
        push    es
        push    di
        mov     ah, [page]
        mov     al, 4
        mov     cx, [len]
        mov     bh, [t_pstop + 1]       ; does it go round the ring's end?
        mov     bl, 0
        sub     bx, ax
        cmp     cx, bx
        jbe     .whole
        sub     cx, bx
        push    cx
        mov     cx, bx
        call    rdmar
        pop     cx
        mov     ah, [t_pstart + 1]
        mov     al, 0
.whole: call    rdmar
        pop     si
        pop     ds
        mov     ax, 1                   ; there it is
        mov     bx, [cs:slot]
        mov     cx, [cs:len]
        call    far [cs:bx + S.recv]
        push    cs
        pop     ds
        mov     ax, [len]
        mov     bx, st_in
        jmp     short count

; The counter at BX: one more
one:    mov     ax, 1
; The counter at BX: one more frame, AX bytes more (st_in and st_out), or
; just one more (the others, AX = 1)
count:  add     word [bx], 1
        adc     word [bx + 2], 0
        cmp     bx, st_ein
        jae     .ret
        add     [bx + 8], ax
        adc     word [bx + 10], 0
.ret:   ret

; ---- unloading -------------------------------------------------------------

; Back to LOADMOD /U: not while a handle is open or another took the
; interrupts after us
exit:   mov     dx, m_open
        mov     si, slots
.open:  cmp     byte [si + S.used], 0
        jne     .no
        add     si, S_size
        cmp     si, slots + NSLOTS * S_size
        jb      .open
        xor     ax, ax
        mov     es, ax
        mov     dx, m_taken
        mov     ax, cs
        mov     bx, [vint]
        cmp     ax, [es:bx + 2]
        jne     .no
        mov     bx, [virq]
        cmp     ax, [es:bx + 2]
        jne     .no
        call    mask
        mov     ax, IMR * 256 + 0
        call    wreg
        mov     ax, CR * 256 + CR_STOP
        call    wreg
        cli
        mov     di, [vint]
        mov     si, oldint
        movsw
        movsw
        mov     di, [virq]
        movsw
        movsw
        sti
        clc
        retf
.no:    stc
        retf

oldint: dd      0
oldirq: dd      0
vint:   dw      0x60                    ; INT=, then where the vectors are
virq:   dw      0x0B * 4

; ---- data -------------------------------------------------------------------

name:   db      'NE2000', 0

; what hwinit writes, register and value; the values marked are set by
; init and by the functions
inittab:
        db      CR, CR_STOP
t_dcr:  db      DCR, 0x48               ; bytes; 49h words
        db      RBCR0, 0, RBCR1, 0
        db      RXCR, 0x20               ; nothing comes in yet
        db      TXCR, 0x02               ; and nothing goes out
t_tpsr: db      TPSR, 0x40
t_pstart:
        db      PSTART, 0x46
t_pstop:
        db      PSTOP, 0x80
t_bnry: db      BNRY, 0x46
        db      ISR, 0xFF, IMR, 0
        db      CR, 0x61                ; page 1, stopped
t_par:  db      1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0
        db      8, 0xFF, 9, 0xFF, 10, 0xFF, 11, 0xFF
        db      12, 0xFF, 13, 0xFF, 14, 0xFF, 15, 0xFF
t_curr: db      CURR, 0x47
        db      CR, CR_STOP, CR, CR_RUN, ISR, 0xFF
        db      IMR, I_PRX | I_PTX | I_RXE | I_TXE | I_OVW
        db      TXCR, 0
t_rcr:  db      RXCR, 0x04               ; for us and broadcasts
inittab_end:

rcrs:   db      0x20, 0x00, 0x04, 0x0C, 0x0C, 0x1C
mode:   db      3

base:   dw      0x300
picport:
        dw      0x21
irqbit: db      0x08
wide:   db      0                       ; 1: words through the data port

; get_statistics: frames in, out; bytes in, out; errors in, out; lost
st_in:  dd      0
st_out: dd      0
        dd      0, 0
st_ein: dd      0
st_eout: dd     0
st_lost: dd     0

HDR     equ     4 + 12 + 8              ; the ring's header, then up to the type
savess: dw      0
savesp: dw      0
page:   db      0
curr:   db      0
slot:   dw      0
len:    dw      0
hdr:    times HDR db 0
        align   16, db 0
slots:  times NSLOTS * S_size db 0
stack:  times STACK db 0
resident:

; ---- start ------------------------------------------------------------------

init:   push    cs
        pop     ds
        call    args
        mov     dx, m_usage
        jc      .fail
        mov     ax, [vint]              ; INT = 60h to 80h, free
        cmp     ax, 0x60
        jb      .fail
        cmp     ax, 0x80
        ja      .fail
        shl     ax, 1
        shl     ax, 1
        mov     [vint], ax
        xchg    ax, bx
        xor     ax, ax
        mov     es, ax
        les     di, [es:bx]
        mov     ax, es
        or      ax, di
        jz      .free
        mov     dx, m_there
        cmp     word [es:di + 3], 'PK'
        jne     .iret
        cmp     word [es:di + 5], 'T '
        je      .fail
.iret:  mov     dx, m_int
        cmp     byte [es:di], 0xCF
        jne     .fail
.free:  call    irqset
        mov     dx, m_irq
        jc      .fail
        pushf                           ; an 8086 or 8088: bytes
        pop     ax
        and     ah, 0x0F
        push    ax
        popf
        pushf
        pop     ax
        and     ah, 0xF0
        cmp     ah, 0xF0
        jne     .cpu
        mov     byte [eight], 1
.cpu:   mov     si, given
        cmp     word [si], 0
        jne     .probe
        mov     si, bases
.probe: lodsw
        or      ax, ax
        mov     dx, m_none
        jz      .fail
        mov     [base], ax
        push    si
        call    probe
        pop     si
        jc      .probe
        call    mask
        call    hwinit
        mov     dx, m_ok
        call    say
        call    hook
        mov     ax, resident
        clc
        retf
.fail:  stc
        retf

; The vectors ours, the IRQ unmasked
hook:   xor     ax, ax
        mov     es, ax
        cli
        mov     si, [vint]
        mov     di, oldint
        mov     ax, entry
        call    .swap
        mov     si, [virq]
        mov     ax, irq
        call    .swap
        sti
        cmp     byte [picport], 0x21
        je      .unmask
        in      al, 0x21                ; the cascade
        and     al, ~4
        out     0x21, al
.unmask:
        mov     ah, 0
        jmp     restore
.swap:  push    ax
        mov     ax, [es:si]
        mov     [di], ax
        mov     ax, [es:si + 2]
        mov     [di + 2], ax
        pop     word [es:si]
        mov     [es:si + 2], cs
        add     di, 4
        ret

; The IRQ in [irqn]: its vector, port and bit; carry if there is none
irqset: mov     ax, [irqn]
        cmp     ax, 16
        jae     .no
        mov     dx, 0xFFFF              ; an AT has a second PIC
        mov     es, dx
        mov     ah, [es:0x0E]
        cmp     ah, 0xFC
        je      .at
        cmp     ah, 0xF8
        je      .at
        cmp     al, 8
        jae     .no
        jmp     short .one
.at:    cmp     al, 2
        jne     .two
        mov     al, 9
.two:   cmp     al, 8
        jb      .one
        mov     word [picport], 0xA1
        add     al, 0x70 - 8 - 8        ; INT 70h on
.one:   mov     cl, al
        and     cl, 7
        mov     ah, 1
        shl     ah, cl
        mov     [irqbit], ah
        add     al, 8
        mov     ah, 0
        shl     ax, 1
        shl     ax, 1
        mov     [virq], ax
        clc
        ret
.no:    stc
        ret

; Carry unless a card answers at [base]: then its address is in t_par and
; the layout of its memory in inittab
probe:  mov     ah, CR
        call    rreg
        cmp     al, 0xFF
        je      .no
        mov     ah, RESET
        call    rreg
        out     dx, al
        xor     cx, cx
.reset: mov     ah, ISR
        call    rreg
        test    al, I_RST
        loopz   .reset
        jz      .no
        mov     si, prominit
.reg:   lodsw
        xchg    al, ah
        call    wreg
        cmp     si, prominit_end
        jb      .reg
        push    cs
        pop     es
        mov     di, prom
        mov     cx, 32
        xor     ax, ax
        call    rdmar
        mov     si, prom                ; every byte twice: an NE2000
        mov     cx, 16
.pair:  lodsw
        cmp     al, ah
        loope   .pair
        mov     di, t_par + 1
        mov     si, prom
        jne     .ne1000
        mov     cx, 6
.mac:   lodsw
        mov     [di], al
        inc     di
        inc     di
        loop    .mac
        cmp     byte [eight], 0
        jne     .ret
        mov     byte [wide], 1
        or      byte [t_dcr + 1], 1
.ret:   clc
        ret
.ne1000:
        mov     cx, 6
.mac1:  lodsb
        mov     [di], al
        inc     di
        inc     di
        loop    .mac1
        mov     byte [name + 3], '1'
        mov     byte [t_tpsr + 1], 0x20
        mov     byte [t_pstart + 1], 0x26
        mov     byte [t_bnry + 1], 0x26
        mov     byte [t_curr + 1], 0x27
        mov     byte [t_pstop + 1], 0x40
        clc
        ret
.no:    stc
        ret

; To read the address PROM: stopped, bytes, nothing in or out
prominit:
        db      CR, CR_STOP, DCR, 0x48, RBCR0, 0, RBCR1, 0, IMR, 0
        db      ISR, 0xFF, RXCR, 0x20, TXCR, 0x02
prominit_end:

; The arguments at ES:SI; carry if one is wrong
args:   mov     al, [es:si]
        inc     si
        cmp     al, ' '
        je      args
        cmp     al, 9
        je      args
        cmp     al, 0
        je      .ret
        cmp     al, '/'
        jne     .key
        mov     al, [es:si]
        inc     si
        cmp     al, '8'
        jne     .bad
        mov     byte [eight], 1
        jmp     args
.key:   dec     si
        mov     bx, keys
.try:   mov     di, si
        mov     dx, [bx]                ; where the number goes, and base
        or      dx, dx
        jz      .bad
        lea     bp, [bx + 3]
.cmp:   mov     al, [es:di]
        inc     di
        cmp     al, 'a'
        jb      .up
        sub     al, 'a' - 'A'
.up:    cmp     al, [ds:bp]
        jne     .other
        inc     bp
        cmp     al, '='
        jne     .cmp
        mov     si, di
        call    number
        jc      .bad
        mov     di, [bx]
        mov     [di], ax
        jmp     args
.other: mov     bx, bp                  ; the next key: behind its '='
.skip:  inc     bx
        cmp     byte [bx - 1], '='
        jne     .skip
        jmp     .try
.bad:   stc
.ret:   ret

; A number at ES:SI in base [BX + 2]: AX; carry if there is none
number: xor     ax, ax
        xor     cx, cx                  ; digits
.digit: mov     dl, [es:si]
        cmp     dl, 'a'
        jb      .up
        sub     dl, 'a' - 'A'
.up:    sub     dl, '0'
        cmp     dl, 9
        jbe     .dig
        sub     dl, 'A' - '0' - 10
        cmp     dl, 10
        jb      .end
.dig:   cmp     dl, [bx + 2]
        jae     .end
        mov     dh, 0
        push    dx
        mov     dl, [bx + 2]
        mul     dx
        pop     dx
        jc      .bad
        add     ax, dx
        jc      .bad
        inc     si
        inc     cx
        jmp     .digit
.end:   cmp     dl, 'H' - 'A' + 10      ; a hex number may end with H
        jne     .ret
        inc     si
.ret:   jcxz    .bad
        clc
        ret
.bad:   stc
        ret

; keys: where the number goes, its base, the name
keys:   dw      vint
        db      16, 'INT='
        dw      given
        db      16, 'IO='
        dw      irqn
        db      10, 'IRQ='
        dw      0

; The message at DX; for m_ok what it found
say:    mov     si, dx
.char:  lodsb
        cmp     al, 0
        je      .ret
        cmp     al, '%'
        je      .what
        call    putc
        jmp     .char
.ret:   ret
.what:  lodsb
        push    si
        cmp     al, 'n'
        jne     .io
        mov     dx, name
        call    say
.io:    cmp     al, 'p'
        jne     .irq
        mov     ax, [base]
        xchg    al, ah
        call    digit
        xchg    al, ah
        call    hex2
.irq:   cmp     al, 'q'
        jne     .int
        mov     al, [irqn]
        cmp     al, 2
        jne     .dec
        cmp     word [virq], 0x71 * 4
        jne     .dec
        mov     al, 9
.dec:   aam
        or      ah, ah
        jz      .units
        push    ax
        mov     al, ah
        call    digit
        pop     ax
.units: call    digit
.int:   cmp     al, 'i'
        jne     .mac
        mov     ax, [vint]
        shr     ax, 1
        shr     ax, 1
        call    hex2
.mac:   cmp     al, 'm'
        jne     .done
        mov     si, t_par + 1
        mov     cx, 6
        jmp     short .first
.byte:  mov     al, ':'
        call    putc
.first: lodsw
        call    hex2
        loop    .byte
.done:  pop     si
        jmp     .char

hex2:   push    ax
        push    cx
        mov     cl, 4
        shr     al, cl
        call    digit
        pop     cx
        pop     ax
        and     al, 15
digit:  add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 'A' - '9' - 1
putc:   push    dx
        push    ax
        xchg    ax, dx
        mov     ah, 2
        int     0x21
        pop     ax
        pop     dx
        ret

bases:  dw      0x300, 0x280, 0x320, 0x340, 0x360, 0
given:  dw      0, 0
irqn:   dw      3
eight:  db      0                       ; bytes only

m_ok:   db      '%n at %ph, IRQ %q, INT %ih: %m', 13, 10, 0
m_usage:
        db      'NE2000: INT=60 to 80, IO=port, IRQ=n, /8', 0
m_there:
        db      'NE2000: there is a packet driver at that INT', 0
m_int:  db      'NE2000: that INT is in use', 0
m_irq:  db      'NE2000: no such IRQ', 0
m_none: db      'NE2000: no card found', 0
m_open: db      'A program uses it', 0
m_taken:
        db      'Its interrupts are taken', 0

prom:   times 32 db 0
kmd_end:
