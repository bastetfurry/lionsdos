; SPDX-License-Identifier: GPL-3.0-only
; File sharing and locking as SHARE (MS-DOS 5's SHARE.EXE, Windows for
; Workgroups' VSHARE.386) makes DOS do them: one line a step, the result
; (AX and "c" for carry) and the critical errors it caused (AH and DI of
; each INT 24h, answered with Fail). Works in the current directory on
; SHARE.TST and SHARE2.TST. Without SHARE, sharing modes are not enforced
; and locking is an invalid function. "sharetst h" keeps SHARE.TST open,
; denying all, until a key: for another program meanwhile (a DOS box).
        cpu     8086
        org     0x100

%macro STEP 1                           ; the step's name, then a line
        mov     si, %%t
        call    step
        jmp     short %%go
%%t:    db      %1, 0
%%go:
%endmacro

start:  cmp     byte [0x82], 'h'        ; "sharetst h": hold SHARE.TST open,
        jne     .test                   ; denying all, until a key
        mov     ah, 0x3C
        xor     cx, cx
        mov     dx, fname
        int     0x21
        mov     bx, ax
        mov     ah, 0x3E
        int     0x21
        mov     ax, 0x3D12
        mov     dx, fname
        int     0x21
        call    hex
        mov     ah, 8
        int     0x21
        mov     ax, 0x4C00
        int     0x21
.test:  mov     dx, childbuf + 15       ; a PSP for a child
        mov     cl, 4
        shr     dx, cl
        mov     ax, cs
        add     dx, ax
        mov     [child], dx
        mov     ah, 0x26
        int     0x21
        mov     ax, 0x3524
        int     0x21
        mov     [old24], bx
        mov     [old24 + 2], es
        mov     dx, int24
        mov     ax, 0x2524
        int     0x21

        STEP    'create'
        mov     ah, 0x3C
        xor     cx, cx
        mov     dx, fname
        int     0x21
        call    result
        jc      .nofile
        mov     bx, ax
        mov     ah, 0x40
        mov     cx, 16
        mov     dx, data
        int     0x21
        mov     ah, 0x3E
        int     0x21
.nofile:
        STEP    'deny all'
        mov     al, 0x12
        call    open
        mov     [h1], ax
        STEP    'again, deny none'
        mov     al, 0x40
        call    open
        STEP    'again, compat'
        mov     al, 0x00
        call    open
        STEP    'delete'
        call    delete
        STEP    'rename'
        mov     ah, 0x56
        mov     dx, fname
        mov     di, fname2
        push    ds
        pop     es
        int     0x21
        call    result
        STEP    'attributes'
        mov     ax, 0x4301
        xor     cx, cx
        mov     dx, fname
        int     0x21
        call    result
        mov     bx, [h1]
        mov     ah, 0x3E
        int     0x21

        STEP    'deny write'
        mov     al, 0x20
        call    open
        mov     [h1], ax
        STEP    'again, read deny write'
        mov     al, 0x20
        call    open
        mov     [h2], ax
        STEP    'again, write'
        mov     al, 0x41
        call    open
        mov     bx, [h2]
        mov     ah, 0x3E
        int     0x21
        mov     bx, [h1]
        mov     ah, 0x3E
        int     0x21

        STEP    'compat'
        mov     al, 0x02
        call    open
        mov     [h1], ax
        STEP    'again, compat'
        mov     al, 0x02
        call    open
        mov     [h2], ax
        STEP    'again, deny none'
        mov     al, 0x40
        call    open
        mov     bx, [h2]
        mov     ah, 0x3E
        int     0x21
        mov     bx, [h1]
        mov     ah, 0x3E
        int     0x21

        STEP    'deny none'
        mov     al, 0x42
        call    open
        mov     [h1], ax
        STEP    'again, deny none'
        mov     al, 0x42
        call    open
        mov     [h2], ax
        STEP    'lock 4,4'
        mov     ax, 0x5C00
        mov     bx, [h1]
        xor     cx, cx
        mov     dx, 4
        xor     si, si
        mov     di, 4
        int     0x21
        call    result
        STEP    'lock 6,4'
        mov     ax, 0x5C00
        mov     bx, [h2]
        xor     cx, cx
        mov     dx, 6
        xor     si, si
        mov     di, 4
        int     0x21
        call    result
        STEP    'lock, AL=2'
        mov     ax, 0x5C02
        mov     bx, [h1]
        int     0x21
        call    result
        STEP    'read 0,4 other'
        xor     dx, dx
        mov     cx, 4
        mov     bx, [h2]
        call    readat
        STEP    'read 0,8 other'
        xor     dx, dx
        mov     cx, 8
        mov     bx, [h2]
        call    readat
        STEP    'read 0,8 owner'
        xor     dx, dx
        mov     cx, 8
        mov     bx, [h1]
        call    readat
        STEP    'write 6,1 other'
        mov     dx, 6
        mov     bx, [h2]
        call    seek
        mov     ah, 0x40
        mov     cx, 1
        mov     dx, data
        int     0x21
        call    result
        STEP    'read 8,0 other'
        mov     dx, 8
        xor     cx, cx
        mov     bx, [h2]
        call    readat
        STEP    'unlock 4,2'
        mov     ax, 0x5C01
        mov     bx, [h1]
        xor     cx, cx
        mov     dx, 4
        xor     si, si
        mov     di, 2
        int     0x21
        call    result
        STEP    'unlock 4,4 other'
        mov     ax, 0x5C01
        mov     bx, [h2]
        xor     cx, cx
        mov     dx, 4
        xor     si, si
        mov     di, 4
        int     0x21
        call    result
        STEP    'unlock 4,4'
        mov     ax, 0x5C01
        mov     bx, [h1]
        xor     cx, cx
        mov     dx, 4
        xor     si, si
        mov     di, 4
        int     0x21
        call    result
        STEP    'read 0,8 other'
        xor     dx, dx
        mov     cx, 8
        mov     bx, [h2]
        call    readat
        STEP    'lock, then close'
        mov     ax, 0x5C00
        mov     bx, [h1]
        xor     cx, cx
        xor     dx, dx
        xor     si, si
        mov     di, 16
        int     0x21
        call    result
        mov     bx, [h1]
        mov     ah, 0x3E
        int     0x21
        STEP    'read 0,8 other'
        xor     dx, dx
        mov     cx, 8
        mov     bx, [h2]
        call    readat
        STEP    'dup, close one'
        mov     bx, [h2]
        mov     ah, 0x45
        int     0x21
        mov     bx, ax                  ; the copy
        mov     ah, 0x3E
        int     0x21
        mov     al, 0x12
        call    open
        mov     bx, [h2]
        mov     ah, 0x3E
        int     0x21
        STEP    'closed: deny all'
        mov     al, 0x12
        call    open
        jc      .gone
        xchg    ax, bx
        mov     ah, 0x3E
        int     0x21

.gone:  STEP    'compat'                ; locks on files in compatibility mode
        mov     al, 0x02
        call    open
        mov     [h1], ax
        STEP    'again, compat'
        mov     al, 0x02
        call    open
        mov     [h2], ax
        STEP    'lock 4,4'
        mov     ax, 0x5C00
        mov     bx, [h1]
        xor     cx, cx
        mov     dx, 4
        xor     si, si
        mov     di, 4
        int     0x21
        call    result
        STEP    'read 0,8 other'
        xor     dx, dx
        mov     cx, 8
        mov     bx, [h2]
        call    readat
        STEP    'write 6,1 other'
        mov     dx, 6
        mov     bx, [h2]
        call    seek
        mov     ah, 0x40
        mov     cx, 1
        mov     dx, data
        int     0x21
        call    result
        mov     bx, [h2]
        mov     ah, 0x3E
        int     0x21
        mov     bx, [h1]
        mov     ah, 0x3E
        int     0x21
        STEP    'deny none'             ; a child locks, ends without
        mov     al, 0x42                ; unlocking
        call    open
        mov     [h1], ax
        mov     ah, 0x51
        int     0x21
        mov     [me], bx
        mov     dx, back                ; where the child returns to
        mov     ax, 0x2522
        int     0x21
        mov     ah, 0x55                ; with our handles
        mov     dx, [child]
        mov     si, [2]
        int     0x21
        mov     bx, [child]
        mov     ah, 0x50
        int     0x21
        STEP    'child: lock 0,16'
        mov     ax, 0x5C00
        mov     bx, [h1]
        xor     cx, cx
        xor     dx, dx
        xor     si, si
        mov     di, 16
        int     0x21
        call    result
        mov     bx, [me]
        mov     ah, 0x50
        int     0x21
        STEP    'parent: read 0,8'
        xor     dx, dx
        mov     cx, 8
        mov     bx, [h1]
        call    readat
        mov     bx, [child]
        mov     ah, 0x50
        int     0x21
        mov     [savesp], sp
        mov     ax, 0x4C00              ; the child ends
        int     0x21
back:   cli
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, [savesp]
        sti
        STEP    'child gone: read 0,8'
        xor     dx, dx
        mov     cx, 8
        mov     bx, [h1]
        call    readat
        mov     bx, [h1]
        mov     ah, 0x3E
        int     0x21
        STEP    'delete'
        call    delete

        push    ds
        lds     dx, [old24]
        mov     ax, 0x2524
        int     0x21
        pop     ds
        mov     ax, 0x4C00
        int     0x21

; Delete SHARE.TST. AX is not defined then (MS-DOS: the drive in AL): 0
delete: mov     ah, 0x41
        mov     dx, fname
        int     0x21
        jc      result
        xor     ax, ax
        jmp     result

; Open SHARE.TST with mode AL; AX = handle
open:   mov     ah, 0x3D
        mov     dx, fname
        int     0x21
        jmp     result

; Read CX bytes at DX with handle BX
readat: push    cx
        call    seek
        pop     cx
        mov     ah, 0x3F
        mov     dx, buf
        int     0x21
        jmp     result

seek:   mov     ax, 0x4200
        xor     cx, cx
        int     0x21
        ret

; Start a line: SI = name
step:   mov     byte [crits], 0
        mov     byte [col], 0
.out:   lodsb
        or      al, al
        jz      .tab
        call    putc
        jmp     .out
.tab:   mov     al, ':'
        jmp     putc

; End the line: AX, carry, the critical errors. Keeps AX and the carry.
result: pushf
        push    ax
        mov     al, ' '
        call    putc
        pop     ax
        push    ax
        call    hex
        pop     ax
        popf
        pushf
        push    ax
        mov     al, ' '
        jnc     .nc
        mov     al, 'c'
.nc:    call    putc
        mov     bl, [crits]
        mov     si, critlog
.crit:  or      bl, bl
        jz      .eol
        mov     al, ' '
        call    putc
        lodsw
        call    hex
        mov     al, '/'
        call    putc
        lodsw
        call    hex
        dec     bl
        jmp     .crit
.eol:   xor     byte [half], 1
        jz      .nl
.pad:   mov     al, ' '
        call    putc
        cmp     byte [col], 40
        jb      .pad
        jmp     short .done
.nl:    mov     al, 13
        call    putc
        mov     al, 10
        call    putc
.done:  pop     ax
        popf
        ret

hex:    mov     cx, 4
.dig:   push    cx
        mov     cl, 4
        rol     ax, cl
        pop     cx
        push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 7
.put:   call    putc
        pop     ax
        loop    .dig
        ret

putc:   push    ax
        push    dx
        inc     byte [col]
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret

; Note AH and DI (up to 4), fail. Only DOS calls 01h-0Ch, 30h, 59h here.
int24:  push    bx
        push    ds
        push    cs
        pop     ds
        mov     bl, [crits]
        cmp     bl, 4
        jae     .fail
        inc     byte [crits]
        xor     bh, bh
        shl     bx, 1
        shl     bx, 1
        mov     [critlog + bx], ax
        mov     [critlog + bx + 2], di
.fail:  pop     ds
        pop     bx
        mov     al, 3
        iret

fname:  db      'SHARE.TST', 0
fname2: db      'SHARE2.TST', 0
data:   db      '0123456789ABCDEF'
crits:  db      0
col:    db      0                       ; on the line, and which half
half:   db      0
old24:  dd      0
h1:     dw      0
h2:     dw      0
me:     dw      0
child:  dw      0
savesp: dw      0
critlog: times 8 dw 0
buf:    times 16 db 0
childbuf:
