; SPDX-License-Identifier: GPL-3.0-only
; LTEMS.KMD: expanded memory (LIM EMS 4.0) on a Lo-tech 2 MB EMS board, in
; place of the board's LTEMM.EXE. A kernel module (docs/MODULES.md):
;
;   MODULE=LTEMS.KMD [/P:segment] [/I:port] [/H:handles]
;
; /P: the page frame as the board's jumpers set it, A000 to E000 in steps of
; 400 (E000). /I: its port (260). /H: handles, 2 to 255, the system's handle
; 0 among them (64). Each handle takes 13 bytes, each page of the board 2.
;
; The board: four windows of 16 KB make the page frame, the page shown in
; window n is written to port + n (FFh: none). The page registers cannot be
; read, so the module keeps what it wrote (map). The board's size is found
; at the start: from page 254 down, each page gets a mark, then from page 0
; up the first one that does not show its own is the end.
;
; Programs find the EMM as EMMXXXX0 at offset 10 of the segment of INT 67h:
; the device header is at the start of a paragraph, and INT 67h comes to
; the far jump behind it, as that paragraph's segment.
;
; All of EMS 4.0, 40h to 5Dh. There are no alternate map register sets in
; the board: 5Bh keeps a pointer to a context save area instead, as the
; specification allows. Raw pages (5Ah AL=1) are the same 16 KB pages.
        cpu     8086
        org     0

%include "kmd.inc"

        kmd     'LTEMS', init, exit, dev

HSIZE   equ     13                      ; a handle:
H_FLAGS equ     0                       ;   OPEN, SAVED
H_MAP   equ     1                       ;   the map saved by 47h
H_NAME  equ     5                       ;   its name, 8 bytes
OPEN    equ     1
SAVED   equ     2
MAXP    equ     255                     ; pages: 0 to 254, FFh is none

; the caller's registers, at BP in int67
R_BX    equ     0
R_CX    equ     2
R_DX    equ     4
R_SI    equ     6
R_DI    equ     8
R_ES    equ     12
R_IP    equ     16                      ; and the interrupt's return
R_CS    equ     18

        align   16, db 0
dev:    dd      -1                      ; EMMXXXX0, a character device
        dw      0x8000
        dw      strategy, strategy.ret
        db      'EMMXXXX0'
entry:  db      0xEA                    ; jmp far int67: INT 67h is here,
        dw      int67                   ; as dev's segment
mseg:   dw      0

port:   dw      0x260
frame:  dw      0xE000
npages: dw      0                       ; pages on the board
nhand:  dw      64                      ; handles
htab:   dw      0                       ; the handles, behind the pages
map:    db      -1, -1, -1, -1          ; the page in each window
osekey: dd      0                       ; 5Dh
ose:    db      0                       ; 1: a key was given, 2: disabled
altptr: dd      0                       ; 5Bh: the context save area
old67:  dd      0

; open, close, IOCTL, whatever comes: done
strategy:
        mov     word [es:bx + 3], 0x0100
.ret:   retf

int67:  push    ds
        push    es
        push    bp
        push    di
        push    si
        push    dx
        push    cx
        push    bx
        mov     bp, sp
        cld
        mov     bx, .done
        push    bx                      ; where the function returns to
        mov     bl, ah
        sub     bl, 0x40
        cmp     bl, 0x5D - 0x40
        ja      undef
        mov     bh, 0
        shl     bx, 1
        push    word [cs:funcs + bx]
        mov     bx, [bp + R_BX]
        ret
.done:  pop     bx
        pop     cx
        pop     dx
        pop     si
        pop     di
        pop     bp
        pop     es
        pop     ds
        iret

; Each function: AX, BX, CX, DX, SI, DI, DS, ES as the caller gave them, BP
; at the caller's registers. Returns AH (and AL), BX, CX, DX in the frame.
funcs:  dw      f40, f41, f42, f43, mapone, f45, f46, f47
        dw      f48, undef, undef, f4b, f4c, f4d, f4e, f4f
        dw      f50, f51, f52, f53, f54, f55, f56, f57
        dw      f58, f59, f5a, f5b, f40, f5d

undef:  mov     ah, 0x84
        ret
sub8f:  mov     ah, 0x8F
        ret

; ---- the tables -------------------------------------------------------------

; DX = a handle: SI = its entry
hadr:   mov     si, dx
        shl     si, 1
        add     si, dx
        shl     si, 1
        shl     si, 1
        add     si, dx
        add     si, [cs:htab]
        ret

; DX = a handle: SI = its entry; carry and AH = 83h if it is not open
hptr:   mov     ah, 0x83
        cmp     dx, [cs:nhand]
        cmc
        jc      .ret
        call    hadr
        test    byte [cs:si], OPEN
        jnz     .ret
        stc
.ret:   ret

; the next open handle after DX: DX, SI; carry if none
nexth:  inc     dx
        cmp     dx, [cs:nhand]
        cmc
        jc      .ret
        call    hadr
        test    byte [cs:si], OPEN
        jz      nexth
.ret:   ret

; AL = a handle, FFh for free pages: BX = how many pages it has. Clobbers
; SI, CX.
owned:  mov     si, tables
        mov     cx, [cs:npages]
        xor     bx, bx
.page:  cmp     al, [cs:si]
        jne     .next
        inc     bx
.next:  inc     si
        inc     si
        loop    .page
        ret

; AX = a page's entry (AL handle, AH its number there; FFFFh free): DI =
; where it is; carry if none. Clobbers CX, ES.
find:   push    cs
        pop     es
        mov     di, tables
        mov     cx, [cs:npages]
        repne   scasw
        stc
        jne     .ret
        dec     di
        dec     di
        clc
.ret:   ret

; AX = a page's entry: CL = the page; carry if none. Clobbers DI, ES.
pagenr: push    ax
        call    find
        pop     ax
        jc      .ret
        sub     di, tables
        shr     di, 1                   ; (no carry: even)
        mov     cx, di
.ret:   ret

; AL = a window, CL = the page for it (FFh none)
setwin: push    bx
        push    dx
        mov     bl, al
        mov     bh, 0
        mov     [cs:map + bx], cl
        mov     dx, [cs:port]
        add     dx, bx
        xchg    ax, cx
        out     dx, al
        xchg    ax, cx
        pop     dx
        pop     bx
        ret

alloff: mov     cx, 0x03FF              ; CL = none, CH = the last window
.win:   mov     al, ch
        call    setwin
        dec     ch
        jns     .win
        ret

; DS:SI: CX pages, each one of the board's or FFh; carry and AH = A3h if not
check:  push    si
.page:  lodsb
        cmp     al, -1
        je      .next
        cmp     al, [cs:npages]
        jae     .bad
.next:  loop    .page
        pop     si
        clc
        ret
.bad:   pop     si
        mov     ah, 0xA3
        stc
        ret

; DS:SI = the pages for the four windows -> AH
setmap: mov     cx, 4
        call    check
        jc      .ret
        xor     ax, ax
.win:   mov     cl, [si]
        inc     si
        call    setwin
        inc     ax
        cmp     al, 4
        jb      .win
        mov     ah, 0
.ret:   ret

; AL = a window, BX = a logical page (FFFFh: none), DX = the handle -> AH.
; Keeps DX, SI.
mapone: push    si
        call    hptr
        jc      .ret
        mov     ah, 0x8B
        cmp     al, 4
        cmc
        jc      .ret
        mov     cl, -1
        inc     bx
        jz      .set
        dec     bx
        mov     ah, 0x8A
        or      bh, bh
        stc
        jnz     .ret
        push    ax
        mov     al, dl
        mov     ah, bl
        call    pagenr
        pop     ax
        mov     ah, 0x8A
        jc      .ret
.set:   call    setwin
        mov     ah, 0
.ret:   pop     si
        ret

; AX = a segment in the page frame: AL = its window; carry and AH = 8Bh if
; it is none
segwin: sub     ax, [cs:frame]
        test    ax, 0x03FF
        jnz     .bad
        cmp     ax, 0x1000
        jae     .bad
        mov     al, ah
        shr     al, 1
        shr     al, 1                   ; (no carry: the bits are 0)
        ret
.bad:   mov     ah, 0x8B
        stc
        ret

; AL = 0: windows by number, 1: by segment; DX = the handle; DS:SI: CX of
; (logical page, window) -> AH. For 50h, 55h, 56h.
maplist:
        push    si
        call    hptr
        pop     si
        jc      .ret
        mov     di, ax                  ; (the kind)
        jcxz    .ok
.pair:  lodsw
        mov     bx, ax
        lodsw
        test    di, 1
        jz      .num
        call    segwin
        jc      .ret
        jmp     short .map
.num:   cmp     ax, 4
        mov     ah, 0x8B
        jae     .ret
.map:   push    cx
        push    di
        call    mapone
        pop     di
        pop     cx
        or      ah, ah
        jnz     .ret
        loop    .pair
.ok:    mov     ah, 0
.ret:   ret

; ---- the functions ----------------------------------------------------------

f40:    mov     ah, 0                   ; status, and 5Ch: prepare for a
        ret                             ; warm boot (nothing to)

f41:    mov     ax, [cs:frame]          ; the page frame
        mov     [bp + R_BX], ax
        mov     ah, 0
        ret

f42:    mov     al, -1                  ; pages free and all; also 59h 01
        call    owned
        mov     [bp + R_BX], bx
        mov     ax, [cs:npages]
        mov     [bp + R_DX], ax
        mov     ah, 0
        ret

back:   ret

f43:    mov     ah, 0x89                ; pages for a new handle
        or      bx, bx
        jz      back
alloc:  mov     ah, 0x87
        cmp     bx, [cs:npages]
        ja      back
        push    bx
        mov     al, -1
        call    owned
        pop     cx
        mov     ah, 0x88
        cmp     cx, bx
        ja      back
        xor     dx, dx                  ; a handle free?
.handle:
        inc     dx
        mov     ah, 0x85
        cmp     dx, [cs:nhand]
        jae     back
        call    hadr
        test    byte [cs:si], OPEN
        jnz     .handle
        mov     [bp + R_DX], dx
        push    cs
        pop     es
        mov     di, si
        mov     al, OPEN
        stosb
        push    cx
        mov     cx, H_NAME - 1 + 8
        mov     al, 0
        rep     stosb
        pop     cx
        xor     bx, bx
; handle DL: CX pages more, numbered from BX on -> AH = 0
grow:   jcxz    .ok
.page:  push    cx
        mov     ax, -1
        call    find
        mov     al, dl
        mov     ah, bl
        mov     [es:di], ax
        inc     bx
        pop     cx
        loop    .page
.ok:    mov     ah, 0
        ret

f45:    call    hptr                    ; give the handle back
        jc      back
        mov     ah, 0x86
        test    byte [cs:si], SAVED
        jnz     back
        or      dx, dx
        jz      .sys                    ; the system's stays open
        mov     byte [cs:si], 0
.sys:   xor     bx, bx
; handle DL: its pages from number BX on are free -> AH = 0
shrink: mov     si, tables
        mov     cx, [cs:npages]
.page:  cmp     [cs:si], dl
        jne     .next
        cmp     [cs:si + 1], bl
        jb      .next
        mov     word [cs:si], -1
.next:  inc     si
        inc     si
        loop    .page
        mov     ah, 0
        ret

f46:    mov     ax, 0x0040              ; version 4.0
        ret

f47:    call    hptr                    ; save the map, in the handle
        jc      .ret
        mov     ah, 0x8D
        test    byte [cs:si], SAVED
        jnz     .ret
        or      byte [cs:si], SAVED
        mov     ax, [cs:map]
        mov     [cs:si + H_MAP], ax
        mov     ax, [cs:map + 2]
        mov     [cs:si + H_MAP + 2], ax
        mov     ah, 0
.ret:   ret

f48:    call    hptr                    ; and back
        jc      .ret
        mov     ah, 0x8E
        test    byte [cs:si], SAVED
        jz      .ret
        and     byte [cs:si], ~SAVED
        add     si, H_MAP
        push    cs
        pop     ds
        jmp     setmap
.ret:   ret

f4b:    mov     dx, -1                  ; handles open
        xor     bx, bx
.count: call    nexth
        jc      .end
        inc     bx
        jmp     .count
.end:   mov     [bp + R_BX], bx
        mov     ah, 0
        ret

f4c:    call    hptr                    ; a handle's pages
        jc      .ret
        mov     al, dl
        call    owned
        mov     [bp + R_BX], bx
        mov     ah, 0
.ret:   ret

f4d:    mov     dx, -1                  ; all handles and their pages
        mov     word [bp + R_BX], 0
.each:  call    nexth
        jc      .end
        mov     ax, dx
        stosw
        call    owned
        xchg    ax, bx
        stosw
        inc     word [bp + R_BX]
        jmp     .each
.end:   mov     ah, 0
        ret

f4e:    cmp     al, 3                   ; the whole map
        je      .size
        ja      sub8f
        cmp     al, 1
        je      .set
        push    ax
        mov     ax, [cs:map]
        stosw
        mov     ax, [cs:map + 2]
        stosw
        pop     ax
        cmp     al, 2
        je      .set
        mov     ah, 0
        ret
.set:   jmp     setmap
.size:  mov     ax, 4
        ret

f4f:    cmp     al, 2                   ; some windows of it
        je      .size
        ja      sub8f
        cmp     al, 1
        je      .set
        lodsw                           ; how many, their segments
        mov     cx, ax
        stosw
        mov     ah, 0x8B
        cmp     cx, 4
        ja      .ret
        jcxz    .ok
.get:   lodsw
        call    segwin
        jc      .ret
        stosb
        mov     bl, al
        mov     bh, 0
        mov     al, [cs:map + bx]
        stosb
        loop    .get
.ok:    mov     ah, 0
.ret:   ret
.set:   lodsw                           ; as 00 gave it: (window, page)
        mov     cx, ax
        mov     ah, 0xA3
        cmp     cx, 4
        ja      .ret
        jcxz    .ok
.put:   lodsw                           ; AL window, AH page
        cmp     al, 4
        jae     .bad
        cmp     ah, -1
        je      .win
        cmp     ah, [cs:npages]
        jae     .bad
.win:   push    cx
        mov     cl, ah
        call    setwin
        pop     cx
        loop    .put
        jmp     .ok
.bad:   mov     ah, 0xA3
        ret
.size:  mov     ah, 0x8B
        cmp     bx, 4
        ja      .ret
        mov     al, bl
        shl     al, 1
        add     al, 2
        mov     ah, 0
        ret

f50:    cmp     al, 1                   ; map several
        ja      sub8f
        jmp     maplist

f51:    call    hptr                    ; more or fewer pages for a handle
        jc      .ret
        mov     ah, 0x87
        cmp     bx, [cs:npages]
        ja      .ret
        push    bx
        mov     al, dl
        call    owned
        mov     cx, bx                  ; it has
        pop     bx                      ; it wants (BX stays so)
        cmp     bx, cx
        jbe     shrink
        sub     bx, cx
        xchg    bx, cx                  ; BX from, CX more
        push    bx
        push    cx
        mov     al, -1
        call    owned
        pop     cx
        cmp     bx, cx
        pop     bx
        mov     ah, 0x88
        jb      .ret
        jmp     grow
.ret:   ret

f52:    cmp     al, 2                   ; attributes: all are volatile
        je      .none
        ja      sub8f
        call    hptr
        jc      .ret
        cmp     al, 1
        jb      .none
        mov     ah, 0x91                ; and cannot be set (as LTEMM)
        ret
.none:  mov     ax, 0
.ret:   ret

; DS:SI = a name: ZF if all of it is 0. Clobbers AX, CX.
isnull: push    si
        mov     cx, 4
.word:  lodsw
        or      ax, ax
        loopz   .word
        pop     si
        ret

; DS:SI = a name: DX = the open handle with it; carry if none. Clobbers
; AX, CX, DI, ES.
byname: mov     dx, -1
.each:  push    si
        call    nexth
        mov     di, si
        pop     si
        jc      .ret
        add     di, H_NAME
        push    cs
        pop     es
        push    si
        mov     cx, 4
        repe    cmpsw
        pop     si
        jne     .each
.ret:   ret

f53:    cmp     al, 1                   ; a handle's name
        ja      sub8f
        call    hptr
        jc      .ret
        cmp     al, 1
        je      .set
        add     si, H_NAME
        push    cs
        pop     ds
        mov     cx, 4
        rep     movsw
        mov     ah, 0
.ret:   ret
.set:   mov     di, si
        mov     si, [bp + R_SI]
        call    isnull
        jz      .copy
        push    di
        call    byname
        pop     di
        mov     ah, 0xA1                ; one is called so (this one too:
        jnc     .ret                    ; as LTEMM)
.copy:  push    cs
        pop     es
        add     di, H_NAME
        mov     cx, 4
        rep     movsw
        mov     ah, 0
        ret

f54:    cmp     al, 1                   ; the handles by name
        je      .find
        ja      .total
        mov     dx, -1
        xor     bx, bx
.each:  call    nexth
        jc      .end
        mov     ax, dx
        stosw
        add     si, H_NAME
        push    ds
        push    cs
        pop     ds
        mov     cx, 4
        rep     movsw
        pop     ds
        inc     bx
        jmp     .each
.end:   mov     al, bl
        mov     ah, 0
        ret
.find:  call    isnull
        mov     ah, 0xA1
        jz      .ret
        call    byname
        mov     ah, 0xA0
        jc      .ret
        mov     [bp + R_DX], dx
        mov     ah, 0
.ret:   ret
.total: cmp     al, 2
        jne     sub8f
        mov     ax, [cs:nhand]
        mov     [bp + R_BX], ax
        mov     ah, 0
        ret

f55:    cmp     al, 1                   ; map, then jump
        ja      sub8f
        push    word [si]               ; where to
        push    word [si + 2]
        mov     cl, [si + 4]
        mov     ch, 0
        lds     si, [si + 5]
        call    maplist
        pop     cx
        pop     bx
        or      ah, ah
        jnz     .ret
        mov     [bp + R_IP], bx         ; the IRET goes there
        mov     [bp + R_CS], cx
.ret:   ret

STACK56 equ     8 * 2 + 2 + 2 + 6 + 4 + 4   ; what 56h has on the stack in
                                        ; the call: the registers, .done,
                                        ; the kind, DS SI BP, the target,
                                        ; the return
f56:    cmp     al, 2                   ; map, call, map back
        je      .stack
        ja      sub8f
        push    ax
        push    ds
        push    si
        mov     cl, [si + 4]
        mov     ch, 0
        lds     si, [si + 5]
        call    maplist
        pop     si
        pop     ds
        or      ah, ah
        jnz     .fail
        push    ds
        push    si
        push    bp
        push    word [si + 2]
        push    word [si]
        mov     bp, sp
        call    far [bp]
        add     sp, 4
        pop     bp
        pop     si
        pop     ds
        pop     ax
        mov     cl, [si + 9]
        mov     ch, 0
        lds     si, [si + 10]
        jmp     maplist
.fail:  pop     cx
        ret
.stack: mov     word [bp + R_BX], STACK56
        mov     ah, 0
        ret


; 57h: move or exchange, its variables on the stack at BP
L_R     equ     0                       ; dword: bytes still to go
L_S     equ     4                       ; dword: the source's next byte
L_D     equ     8                       ; dword: the destination's
L_ST    equ     12                      ; word: the source's type, handle
L_DT    equ     14                      ; word: the destination's
L_MAP   equ     16                      ; 4 bytes: the map before
L_BACK  equ     20                      ; byte: 1 from the end down
L_XCH   equ     21                      ; byte: 1 exchange
L_STAT  equ     22                      ; byte: 0, or 92h overlapping
L_N     equ     24                      ; word: this part's bytes
L_SIZE  equ     26

; DX:AX (below 1 MB) >> 4: AX. Clobbers CL, DX.
para:   mov     cl, 4
        shr     ax, cl
        mov     cl, 12
        shl     dx, cl
        or      ax, dx
        ret

; DX:AX against CX:BX, unsigned, as cmp does it
cmp32:  cmp     dx, cx
        jne     .ret
        cmp     ax, bx
.ret:   ret

; DS:SI = one side of a move (type, handle, offset, segment or page): DX:AX
; its first byte (counted in the handle's pages for EMS), BL its type, BH
; the handle (0 below 1 MB); carry and AH if it is wrong. Keeps SI.
side:   mov     bl, [si]
        cmp     bl, 1
        je      .ems
        mov     ah, 0x98
        ja      .bad
        mov     bh, 0                   ; below 1 MB, and not in the frame
        mov     ax, [si + 5]
        mov     dx, ax
        mov     cl, 4
        shl     ax, cl
        mov     cl, 12
        shr     dx, cl
        add     ax, [si + 3]
        adc     dx, 0
        push    ax
        push    dx
        add     ax, [bp + L_R]
        adc     dx, [bp + L_R + 2]
        cmp     dx, 0x10
        jb      .in
        ja      .wrap
        or      ax, ax
        jnz     .wrap
.in:    sub     ax, 1                   ; its last paragraph
        sbb     dx, 0
        call    para
        cmp     ax, [cs:frame]
        jb      .ok
        pop     dx
        pop     ax
        push    ax
        push    dx
        call    para                    ; and its first
        mov     cx, [cs:frame]
        add     cx, 0x1000
        cmp     ax, cx
        jae     .ok
        mov     ah, 0x94
        jmp     short .badp
.wrap:  mov     ah, 0xA2
.badp:  pop     dx
        pop     dx
.bad:   stc
.ret:   ret
.ok:    pop     dx
        pop     ax
        clc
        ret
.ems:   mov     dx, [si + 1]
        push    si
        call    hptr
        pop     si
        jc      .ret
        mov     bh, dl
        mov     ah, 0x95
        cmp     word [si + 3], 0x4000
        jae     .bad
        push    bx
        mov     al, dl
        push    si
        call    owned
        pop     si
        mov     cx, bx                  ; its pages
        pop     bx
        mov     ah, 0x8A
        cmp     [si + 5], cx
        jae     .bad
        mov     ax, [si + 5]            ; page * 16 KB + offset
        mov     dx, ax
        shr     dx, 1
        shr     dx, 1
        and     ax, 3
        ror     ax, 1
        ror     ax, 1
        add     ax, [si + 3]
        push    ax
        push    dx
        add     ax, [bp + L_R]          ; its end not past its last page
        adc     dx, [bp + L_R + 2]
        push    bx
        mov     bx, cx
        and     bx, 3
        ror     bx, 1
        ror     bx, 1
        shr     cx, 1
        shr     cx, 1
        call    cmp32
        pop     bx
        pop     dx
        pop     ax
        ja      .long
        clc
        ret
.long:  mov     ah, 0x93
        stc
        ret

; bytes from AX up to the next 16 KB
room:   and     ax, 0x3FFF
        neg     ax
        add     ax, 0x4000
        ret

; bytes from AX down to the last 16 KB
broom:  dec     ax
        and     ax, 0x3FFF
        inc     ax
        ret

; DX:AX = a side's next byte: where this part starts there
start:  cmp     byte [bp + L_BACK], 0
        je      .ret
        add     ax, [bp + L_R]
        adc     dx, [bp + L_R + 2]
        sub     ax, [bp + L_N]
        sbb     dx, 0
.ret:   ret

; DX:AX = a place on a side, BL its type, BH the handle, CL a window for it:
; DX:AX = segment and offset
place:  or      bl, bl
        jnz     .ems
        mov     bx, ax
        and     bx, 15
        call    para
        xchg    ax, dx
        mov     ax, bx
        ret
.ems:   push    ax
        shl     ax, 1
        rcl     dx, 1
        shl     ax, 1
        rcl     dx, 1                   ; DL: the handle's page
        mov     ah, dl
        mov     al, bh
        push    cx
        call    pagenr                  ; (it is there: side said so)
        pop     ax
        call    setwin
        mov     dh, al
        shl     dh, 1
        shl     dh, 1
        mov     dl, 0
        add     dx, [cs:frame]
        pop     ax
        and     ax, 0x3FFF
        ret

f57:    cmp     al, 1                   ; move or exchange
        jbe     .go
        jmp     sub8f
.go:    sub     sp, L_SIZE
        mov     bp, sp
        mov     [bp + L_XCH], al
        mov     byte [bp + L_BACK], 0
        mov     byte [bp + L_STAT], 0
        mov     cx, [si]
        mov     dx, [si + 2]
        mov     [bp + L_R], cx
        mov     [bp + L_R + 2], dx
        mov     ah, 0x96                ; 1 MB at most
        cmp     dx, 0x10
        ja      .out
        jb      .len
        jcxz    .len
        jmp     .out
.len:   mov     ax, cx
        or      ax, dx
        jz      .out                    ; nothing: done (AH = 0)
        add     si, 4
        call    side
        jc      .out
        mov     [bp + L_S], ax
        mov     [bp + L_S + 2], dx
        mov     [bp + L_ST], bx
        add     si, 7
        call    side
        jc      .out
        mov     [bp + L_D], ax
        mov     [bp + L_D + 2], dx
        mov     [bp + L_DT], bx
        cmp     bx, [bp + L_ST]         ; the same memory: overlapping?
        jne     .map
        xor     di, di
        mov     bx, [bp + L_S]
        mov     cx, [bp + L_S + 2]
        call    cmp32
        jb      .below
        sub     ax, bx                  ; destination - source
        sbb     dx, cx
        inc     di                      ; (from the end down if so)
        jmp     short .apart
.below: sub     bx, ax                  ; source - destination
        sbb     cx, dx
        mov     ax, bx
        mov     dx, cx
.apart: mov     bx, [bp + L_R]
        mov     cx, [bp + L_R + 2]
        call    cmp32
        jae     .map
        mov     ah, 0x97
        cmp     byte [bp + L_XCH], 0
        jne     .out
        mov     byte [bp + L_STAT], 0x92
        mov     ax, di
        mov     [bp + L_BACK], al
.map:   mov     ax, [cs:map]            ; the map as it was, for the end
        mov     [bp + L_MAP], ax
        mov     ax, [cs:map + 2]
        mov     [bp + L_MAP + 2], ax
.part:  mov     ax, [bp + L_R]          ; in parts within 16 KB on both
        or      ax, [bp + L_R + 2]      ; sides, below 1 MB too
        jz      .done
        cmp     byte [bp + L_BACK], 0
        jne     .down
        mov     ax, [bp + L_S]
        call    room
        xchg    ax, cx
        mov     ax, [bp + L_D]
        call    room
        jmp     short .min
.down:  mov     ax, [bp + L_S]
        add     ax, [bp + L_R]
        call    broom
        xchg    ax, cx
        mov     ax, [bp + L_D]
        add     ax, [bp + L_R]
        call    broom
.min:   cmp     ax, cx
        jb      .min2
        mov     ax, cx
.min2:  cmp     word [bp + L_R + 2], 0
        jne     .n
        cmp     ax, [bp + L_R]
        jb      .n
        mov     ax, [bp + L_R]
.n:     mov     [bp + L_N], ax
        mov     ax, [bp + L_S]
        mov     dx, [bp + L_S + 2]
        call    start
        mov     bx, [bp + L_ST]
        mov     cl, 0
        call    place
        push    dx
        push    ax
        mov     ax, [bp + L_D]
        mov     dx, [bp + L_D + 2]
        call    start
        mov     bx, [bp + L_DT]
        mov     cl, 1
        call    place
        mov     es, dx
        mov     di, ax
        pop     si
        pop     ds
        mov     cx, [bp + L_N]
        sti                             ; (a megabyte takes seconds)
        cmp     byte [bp + L_XCH], 0
        jne     .xch
        cmp     byte [bp + L_BACK], 0
        jne     .back
        shr     cx, 1
        rep     movsw
        adc     cx, cx
        rep     movsb
        jmp     short .moved
.back:  add     si, cx
        dec     si
        add     di, cx
        dec     di
        std
        rep     movsb
        cld
        jmp     short .moved
.xch:   mov     al, [si]
        xchg    al, [es:di]
        mov     [si], al
        inc     si
        inc     di
        loop    .xch
.moved: cli
        mov     ax, [bp + L_N]
        sub     [bp + L_R], ax
        sbb     word [bp + L_R + 2], 0
        cmp     byte [bp + L_BACK], 0
        jne     .part
        add     [bp + L_S], ax
        adc     word [bp + L_S + 2], 0
        add     [bp + L_D], ax
        adc     word [bp + L_D + 2], 0
        jmp     .part
.done:  push    ss
        pop     ds
        lea     si, [bp + L_MAP]
        call    setmap
        mov     ah, [bp + L_STAT]
.out:   lea     sp, [bp + L_SIZE]
        ret

f58:    cmp     al, 1                   ; the windows' segments
        je      .count
        ja      .sub
        mov     ax, [cs:frame]
        xor     cx, cx
.win:   stosw
        xchg    ax, cx
        stosw
        xchg    ax, cx
        add     ax, 0x400
        inc     cx
        cmp     cl, 4
        jb      .win
.count: mov     word [bp + R_CX], 4
        mov     ah, 0
        ret
.sub:   jmp     sub8f

; 59h, 5Bh: not while the system has them disabled (5Dh)
osechk: test    byte [cs:ose], 2
        jz      .ret
        mov     ah, 0xA4
        stc
.ret:   ret

f59:    call    osechk                  ; the hardware
        jc      .ret
        cmp     al, 1
        jb      .info
        jne     f58.sub
        jmp     f42
.info:  mov     ax, 0x400               ; a raw page: 16 KB
        stosw
        xor     ax, ax                  ; no alternate register sets
        stosw
        mov     al, 4                   ; a map: 4 bytes
        stosw
        mov     al, 0                   ; no DMA register sets or channel
        stosw
        stosw
        mov     ah, 0
.ret:   ret

f5a:    cmp     al, 1                   ; pages for a new handle, none too
        ja      f58.sub
        jmp     alloc

f5b:    call    osechk                  ; alternate map register sets: none,
        jc      .ret                    ; but a context save area
        cmp     al, 8
        ja      f58.sub
        cmp     al, 1
        jb      .get
        je      .set
        cmp     al, 2
        je      .size
        cmp     al, 3
        je      .none
        cmp     al, 5
        je      .none
        mov     ah, 0x9C                ; 4, 6, 7, 8: only for set 0
        or      bl, bl
        jnz     .ret
.ok:    mov     ah, 0
.ret:   ret
.none:  mov     byte [bp + R_BX], 0
        jmp     .ok
.size:  mov     word [bp + R_DX], 4
        jmp     .ok
.get:   mov     byte [bp + R_BX], 0
        les     di, [cs:altptr]
        mov     [bp + R_ES], es
        mov     [bp + R_DI], di
        mov     ax, es
        or      ax, di
        jz      .ok
        mov     ax, [cs:map]
        stosw
        mov     ax, [cs:map + 2]
        stosw
        jmp     .ok
.set:   mov     ah, 0x9C
        or      bl, bl
        jnz     .ret
        mov     [cs:altptr], di
        mov     [cs:altptr + 2], es
        mov     ax, es
        or      ax, di
        jz      .ok
        push    es
        pop     ds
        mov     si, di
        jmp     setmap

f5d:    cmp     al, 2                   ; the system's access to 59h, 5Bh,
        ja      f58.sub                 ; 5Dh: a key on the first call
        test    byte [cs:ose], 1
        jz      .first
        mov     ah, 0xA4                ; then only with it
        cmp     bx, [cs:osekey]
        jne     .ret
        cmp     cx, [cs:osekey + 2]
        jne     .ret
        cmp     al, 2
        jne     .set
        mov     byte [cs:ose], 0        ; the key given back: as at first
        jmp     short .ok
.first: mov     ah, 0xA4
        cmp     al, 2
        je      .ret
        push    ds
        xor     bx, bx
        mov     ds, bx
        mov     bx, [0x46C]             ; the clock's ticks
        mov     cx, [0x46E]
        pop     ds
        or      bl, 1
        mov     [cs:osekey], bx
        mov     [cs:osekey + 2], cx
        mov     [bp + R_BX], bx
        mov     [bp + R_CX], cx
        mov     byte [cs:ose], 1
.set:   and     byte [cs:ose], ~2
        cmp     al, 1
        jne     .ok
        or      byte [cs:ose], 2
.ok:    mov     ah, 0
.ret:   ret

; ---- unloading --------------------------------------------------------------

exit:   xor     dx, dx                  ; only handle 0 open, without pages
        call    nexth
        mov     dx, m_inuse
        jnc     .no
        mov     al, 0
        call    owned
        or      bx, bx
        jnz     .no
        mov     ax, 0x3567
        int     0x21
        mov     dx, m_hooked
        cmp     bx, entry - dev
        jne     .no
        mov     ax, es
        mov     bx, cs
        add     bx, (dev - $$) / 16
        cmp     ax, bx
        jne     .no
        push    ds
        lds     dx, [old67]
        mov     ax, 0x2567
        int     0x21
        pop     ds
        call    alloff
        clc
        retf
.no:    stc
        retf

m_inuse:        db 'EMS is in use', 0
m_hooked:       db 'LTEMS: another program took INT 67h', 0

; init's end, here because the tables go over init
ready:  push    cs
        pop     es
        mov     di, tables
        mov     cx, [npages]
        mov     ax, -1
        rep     stosw                   ; all pages free
        mov     ax, HSIZE
        mul     word [nhand]
        xchg    ax, cx
        xor     ax, ax
        rep     stosb                   ; all handles closed
        mov     ax, di                  ; what it keeps
        mov     di, [htab]
        mov     byte [di], OPEN         ; but the system's, handle 0
        clc
        retf

; ---- not kept: the tables come here -----------------------------------------

tables:
init:   mov     al, [es:si]             ; the switches
        inc     si
        cmp     al, ' '
        je      init
        cmp     al, 9
        je      init
        or      al, al
        jz      .args
        mov     dx, m_usage
        cmp     al, '/'
        jne     .fail
        mov     al, [es:si]
        inc     si
        and     al, 0xDF
        mov     bx, frame
        mov     cx, 16
        cmp     al, 'P'
        je      .num
        mov     bx, port
        cmp     al, 'I'
        je      .num
        mov     bx, nhand
        mov     cl, 10
        cmp     al, 'H'
        jne     .fail
.num:   cmp     byte [es:si], ':'
        jne     .digits
        inc     si
.digits:
        call    number
        jc      .fail
        mov     [bx], ax
        jmp     init
.args:  mov     dx, m_usage
        mov     ax, [nhand]
        cmp     ax, 2
        jb      .fail
        cmp     ax, MAXP
        ja      .fail
        mov     ax, [frame]
        test    ax, 0x03FF
        jnz     .fail
        cmp     ax, 0xA000
        jb      .fail
        cmp     ax, 0xE000
        ja      .fail
        mov     ax, 0x3567              ; an EMM there already?
        int     0x21
        mov     di, 10
        mov     si, dev + 10
        mov     cx, 4
        repe    cmpsw
        mov     dx, m_there
        je      .fail
        mov     es, [frame]             ; the board's pages: marks from the
        mov     ax, [es:0]              ; top down, then from 0 up as long
        mov     [keep], ax              ; as each shows its own
        mov     ax, [es:2]
        mov     [keep + 2], ax
        call    alloff
        mov     bx, MAXP - 1
.mark:  call    .page
        mov     [es:0], ax
        mov     word [es:2], 'LT'
        dec     bx
        jns     .mark
        xor     bx, bx
.look:  call    .page
        cmp     [es:0], ax
        jne     .end
        cmp     word [es:2], 'LT'
        jne     .end
        inc     bx
        cmp     bx, MAXP
        jb      .look
.end:   mov     [npages], bx
        call    alloff
        mov     ax, [keep]              ; (if it is memory of another kind)
        mov     [es:0], ax
        mov     ax, [keep + 2]
        mov     [es:2], ax
        mov     dx, m_none
        cmp     bx, 4
        jb      .fail
        shl     bx, 1
        add     bx, tables
        mov     [htab], bx
        mov     ax, 0x3567
        int     0x21
        mov     [old67], bx
        mov     [old67 + 2], es
        mov     [mseg], cs
        push    ds
        mov     ax, cs
        add     ax, (dev - $$) / 16
        mov     ds, ax
        mov     dx, entry - dev
        mov     ax, 0x2567
        int     0x21
        pop     ds
        push    cs
        pop     es
        mov     dx, m_ok
        call    say
        mov     ax, [npages]
        mov     cl, 4
        shl     ax, cl
        mov     di, num
        call    udec
        call    saynum
        mov     dx, m_ok2
        call    say
        mov     ax, [frame]
        mov     di, num
        call    hex4
        call    saynum
        mov     dx, m_ok3
        call    say
        jmp     ready
.fail:  stc
        retf
.page:  mov     al, 0                   ; window 0 shows page BL: AX = its
        mov     cl, bl                  ; mark
        call    setwin
        mov     al, bl
        mov     ah, bl
        not     ah
        ret

; ES:SI = digits in base CX: AX, SI behind them; carry if none or too large
number: xor     ax, ax
        xor     di, di
.digit: mov     dl, [es:si]
        cmp     dl, 'a'
        jb      .upper
        sub     dl, 0x20
.upper: sub     dl, '0'
        cmp     dl, 10
        jb      .value
        sub     dl, 'A' - '0' - 10
        cmp     dl, 10
        jb      .end
.value: cmp     dl, cl
        jae     .end
        mov     dh, 0
        push    dx
        mul     cx
        pop     dx
        jc      .bad
        add     ax, dx
        jc      .bad
        inc     si
        inc     di
        jmp     .digit
.end:   cmp     di, 1
        ret
.bad:   stc
        ret

; AX in decimal to DI
udec:   mov     bx, 10
        xor     cx, cx
.div:   xor     dx, dx
        div     bx
        push    dx
        inc     cx
        or      ax, ax
        jnz     .div
.put:   pop     ax
        add     al, '0'
        stosb
        loop    .put
        ret

; AX in hexadecimal to DI, 4 digits
hex4:   mov     cx, 4
.digit: push    cx
        mov     cl, 4
        rol     ax, cl
        pop     cx
        push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 7
.put:   stosb
        pop     ax
        loop    .digit
        ret

saynum: mov     al, '$'
        stosb
        mov     dx, num
say:    mov     ah, 9
        int     0x21
        ret

m_usage:        db 'LTEMS: /P:segment /I:port /H:handles', 0
m_there:        db 'LTEMS: there is an EMM already', 0
m_none:         db 'LTEMS: no Lo-tech EMS board at that port and page frame', 0
m_ok:           db 'LTEMS: $'
m_ok2:          db ' KB EMS, page frame at $'
m_ok3:          db 'h', 13, 10, '$'
keep:           dw 0, 0
num:            times 6 db 0
init_end:

kmd_end equ     tables + MAXP * (2 + HSIZE)
%if init_end - tables > MAXP * (2 + HSIZE)
%error "init is longer than the tables"
%endif
