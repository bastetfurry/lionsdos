; SPDX-License-Identifier: GPL-3.0-only
; DMATEST.COM file: reads the file's first 20000 bytes from a diskette into
; low memory, then into an upper memory block and into the EMS page frame,
; there across windows 0 and 1 (a sector across their border), which show pages 3 and 0 of a handle: what
; the BIOS's DMA writes must land where the program sees it. Then from the
; frame (the file inverted, by the CPU) into DMA.OUT, which is read back. Each line: "umb ok" or "umb
; differs" (or "umb none" without one), the same for "ems" and "write".
; First "ports": a transfer into memory across a 64 KB line set up at the
; controller (channel 1), which nothing starts, and a new address for it
; without masking the channel: memory stays as it is.
        cpu     386
        org     0x100

LEN     equ     20000

start:  mov     si, 0x81                ; the file's name
.blank: lodsb
        cmp     al, ' '
        je      .blank
        dec     si
        mov     [name], si
.end:   lodsb
        cmp     al, ' '
        ja      .end
        mov     byte [si - 1], 0
        mov     ah, 0x4A                ; this program: 64 KB
        mov     bx, 0x1000
        int     0x21
        call    ports
        mov     ah, 0x48                ; the reference, low
        mov     bx, (LEN + 15) / 16
        int     0x21
        jc      .fail
        mov     [low], ax
        mov     [ref], ax
        mov     es, ax
        call    load
        jc      .fail

        mov     ax, 0x5803              ; an upper block: linked, high only
        mov     bx, 1
        int     0x21
        mov     ax, 0x5801
        mov     bx, 0x40
        int     0x21
        mov     ah, 0x48
        mov     bx, (LEN + 15) / 16
        int     0x21
        mov     dx, m_umbnone
        jc      .umbsay
        cmp     ax, 0xA000
        jb      .umbsay
        mov     es, ax
        call    fill
        call    load
        mov     dx, m_umb
        call    same
.umbsay:
        call    say
        mov     ax, 0x5801
        xor     bx, bx
        int     0x21
        mov     ax, 0x5803
        xor     bx, bx
        int     0x21

        mov     ax, 0x3567              ; EMS
        int     0x21
        mov     dx, m_emsnone
        cmp     dword [es:10], 'EMMX'
        jne     .emssay
        mov     ah, 0x41
        int     0x67
        mov     [frame], bx
        mov     ah, 0x43
        mov     bx, 4
        int     0x67
        or      ah, ah
        jnz     .emssay
        mov     [handle], dx
        mov     ax, 0x4400              ; window 0: page 3, window 1: page 0
        mov     bx, 3
        int     0x67
        mov     ax, 0x4401
        xor     bx, bx
        int     0x67
        mov     ax, [frame]             ; 4352 bytes before the windows'
        add     ax, 0x2F0               ; border: a sector across it
        mov     es, ax
        call    fill
        call    load
        mov     dx, m_ems
        call    same
        call    say
        push    ds                      ; the frame by the CPU: the file
        mov     ds, [low]               ; inverted, so that only DMA from
        xor     si, si                  ; the frame gives it
        xor     di, di
        mov     cx, LEN
.inv:   lodsb
        not     al
        stosb
        loop    .inv
        pop     ds
        mov     [ref], es               ; compared with the frame now
        mov     ah, 0x3C                ; and out of it into a file
        xor     cx, cx
        mov     dx, f_out
        int     0x21
        jc      .fail
        mov     bx, ax
        push    ds
        push    es
        pop     ds
        xor     dx, dx
        mov     cx, LEN
        mov     ah, 0x40
        int     0x21
        pop     ds
        mov     ah, 0x3E
        int     0x21
        mov     ah, 0x48                ; read back, low
        mov     bx, (LEN + 15) / 16
        int     0x21
        jc      .fail
        mov     es, ax
        call    fill
        mov     si, [name]
        push    si
        mov     word [name], f_out
        call    load
        pop     word [name]
        mov     dx, m_write
        call    same
        call    say
        mov     ah, 0x45
        mov     dx, [handle]
        int     0x67
        jmp     short .out
.emssay:
        call    say
.out:   mov     ax, 0x4C00
        int     0x21
.fail:  mov     dx, m_fail
        call    say
        mov     ax, 0x4C01
        int     0x21

; 512 bytes across the 64 KB line in this program's block
ports:  mov     bx, cs
        shl     bx, 4
        neg     bx
        sub     bx, 256                 ; there
        mov     di, bx
        mov     cx, 512
        mov     al, 0x77
        rep     stosb
        mov     ax, cs
        mov     cx, 16
        mul     cx
        add     ax, bx
        adc     dx, 0
        mov     cx, ax                  ; DL:CX = its address
        mov     al, 5                   ; channel 1 masked
        out     0x0A, al
        mov     al, 0x45                ; single, into memory
        out     0x0B, al
        call    .addr
        mov     al, dl
        out     0x83, al
        mov     al, 0xFF
        out     0x03, al
        mov     al, 1
        out     0x03, al
        out     0x0A, al                ; unmasked
        call    .addr                   ; and again
        mov     al, 5
        out     0x0A, al
        mov     di, bx
        mov     cx, 512
        mov     al, 0x77
        repe    scasb
        mov     dx, m_ports
        je      say
        add     dx, 16
        jmp     say
.addr:  out     0x0C, al
        mov     al, cl
        out     0x02, al
        mov     al, ch
        out     0x02, al
        ret

; ES:0: LEN bytes of 55h, so that what did not arrive shows
fill:   xor     di, di
        mov     cx, LEN
        mov     al, 0x55
        rep     stosb
        ret

; The file's first LEN bytes to ES:0; carry if not
load:   mov     ax, 0x3D00
        mov     dx, [name]
        int     0x21
        jc      .ret
        mov     bx, ax
        push    ds
        push    es
        pop     ds
        xor     dx, dx
        mov     cx, LEN
        mov     ah, 0x3F
        int     0x21
        pop     ds
        pushf
        mov     ah, 0x3E
        int     0x21
        popf
.ret:   ret

; DX = a name: DX = the line, ES:0 against the reference
same:   push    ds
        push    es
        mov     di, dx
        xor     si, si
        mov     ds, [ref]
        push    di
        xor     di, di
        mov     cx, LEN
        repe    cmpsb
        pop     dx
        pop     es
        pop     ds
        je      .ok
        add     dx, 16
.ok:    ret

say:    mov     ah, 9
        int     0x21
        ret

; each message 16 bytes, its "differs" 16 after it
m_ports: db     'ports ok', 13, 10, '$'
        times   m_ports + 16 - $ db 0
        db      'ports differ', 13, 10, '$'
        times   m_ports + 32 - $ db 0
m_umb:  db      'umb ok', 13, 10, '$'
        times   m_umb + 16 - $ db 0
        db      'umb differs', 13, 10, '$'
        times   m_umb + 32 - $ db 0
m_ems:  db      'ems ok', 13, 10, '$'
        times   m_ems + 16 - $ db 0
        db      'ems differs', 13, 10, '$'
        times   m_ems + 32 - $ db 0
m_write: db     'write ok', 13, 10, '$'
        times   m_write + 16 - $ db 0
        db      'write differs', 13, 10, '$'
        times   m_write + 32 - $ db 0
m_umbnone: db   'umb none', 13, 10, '$'
m_emsnone: db   'ems none', 13, 10, '$'
m_fail: db      'failed', 13, 10, '$'
f_out:  db      'DMA.OUT', 0
name:   dw      0
low:    dw      0
ref:    dw      0                       ; what is compared with
frame:  dw      0
handle: dw      0
