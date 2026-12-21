; SPDX-License-Identifier: GPL-3.0-only
; TRACE: a debugging TSR that logs INT 21h calls, to see what a program
; asks of DOS when it misbehaves under LionsDOS (or to compare with MS-DOS).
; Not part of the distribution: make trace builds build/trace.com.
;
;   TRACE       first run: stays resident and starts logging
;   TRACE       again: prints the log, oldest first, and goes on logging
;
; One line a call: AX BX CX DX DS ES DI before the call, 14 characters at
; DS:DX (at DS:SI for AH=60h, control characters as .), then AX and CF
; after it. The log is a ring of 384 calls (12 KB resident). AH=02h, 06h,
; 0Bh, 40h and 4Ch are not logged, so the dump does not log itself.
; Redirect the dump to a file: TRACE > LOG.TXT
;
; It marks itself installed by pointing INT 60h at its signature, so don't
; use it with programs that need INT 60h (some network and packet drivers).

        cpu     8086
        org     0x100
LOGSZ   equ     0x3000
REC     equ     32
start:  jmp     init

sig:    db      'TR'
old21:  dd      0
logp:   dw      log
on:     db      1
new21:  cmp     byte [cs:on], 0
        je      .chain
        cmp     ah, 0x02
        je      .chain
        cmp     ah, 0x06
        je      .chain
        cmp     ah, 0x0B
        je      .chain
        cmp     ah, 0x40
        je      .chain
        cmp     ah, 0x4C
        je      .chain
        push    bp
        mov     bp, sp
        push    ax                      ; [bp-2]
        push    bx
        push    cx
        push    dx                      ; [bp-8]
        push    si                      ; [bp-10]
        push    di                      ; [bp-12]
        push    ds                      ; [bp-14]
        push    es                      ; [bp-16]
        cld
        push    cs
        pop     es
        mov     di, [cs:logp]
        lea     bx, [di + REC]
        cmp     bx, log + LOGSZ
        jb      .room
        mov     bx, log
.room:  mov     [cs:logp], bx
        mov     [cs:rec], di
        mov     ax, [bp - 2]
        stosw
        mov     ax, [bp - 4]
        stosw
        mov     ax, [bp - 6]
        stosw
        mov     ax, [bp - 8]
        stosw
        mov     ax, [bp - 14]
        stosw
        mov     ax, [bp - 16]
        stosw
        mov     ax, [bp - 12]
        stosw
        mov     si, [bp - 8]
        cmp     byte [bp - 1], 0x60
        jne     .name
        mov     si, [bp - 10]
.name:  mov     cx, 14
.c:     lodsb
        cmp     al, 32
        jae     .k
        mov     al, '.'
.k:     stosb
        loop    .c
        mov     word [es:di], 0xFFFF    ; (no result yet)
        pop     es
        pop     ds
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        pop     bp
        push    word [cs:rec]           ; this record, for after
        pushf
        call    far [cs:old21]
        push    bp
        mov     bp, sp
        pushf
        push    bx
        mov     bx, [bp + 2]            ; the record
        mov     [cs:bx + 28], ax
        push    ax
        mov     ax, [bp - 2]
        mov     [cs:bx + 30], ax
        pop     ax
        pop     bx
        popf
        pop     bp
        pop     word [cs:junk]          ; the record (no flags changed)
        push    bp                      ; DOS's flags, the caller's IF
        mov     bp, sp
        push    ax
        lahf
        mov     [bp + 6], ah
        pop     ax
        pop     bp
        iret
.chain: jmp     far [cs:old21]
rec:    dw      0
junk:   dw      0
log:    times LOGSZ db 0
endres:

init:   mov     ax, 0x3560              ; installed? INT 60h points at sig
        int     0x21
        cmp     word [es:bx], 'TR'
        je      dump
        mov     ax, 0x3521
        int     0x21
        mov     [old21], bx
        mov     [old21 + 2], es
        mov     dx, sig
        mov     ax, 0x2560
        int     0x21
        mov     dx, new21
        mov     ax, 0x2521
        int     0x21
        mov     dx, endres + 15
        mov     cl, 4
        shr     dx, cl
        mov     ax, 0x3100
        int     0x21

dump:   mov     byte [es:on], 0
        push    es
        pop     ds
        mov     si, [logp]              ; oldest first
.rec:   cmp     word [si + 28], 0       ; (empty records: AX 0 after... skip
        jne     .show                   ;  only if all zero)
        cmp     word [si], 0
        je      .next
.show:  push    si
        mov     cx, 7
.w:     lodsw
        call    hex
        loop    .w
        mov     cx, 14
.n:     lodsb
        call    putc
        loop    .n
        mov     al, ' '
        call    putc
        lodsw
        call    hex
        lodsw
        and     al, 1
        add     al, '0'
        call    putc
        mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        pop     si
.next:  add     si, REC
        cmp     si, log + LOGSZ
        jb      .wrap
        mov     si, log
.wrap:  cmp     si, [logp]
        jne     .rec
        mov     byte [es:on], 1
        mov     ax, 0x4C00
        int     0x21
hex:    push    cx
        mov     cx, 4
.d:     push    cx
        mov     cl, 4
        rol     ax, cl
        push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .p
        add     al, 7
.p:     call    putc
        pop     ax
        pop     cx
        loop    .d
        mov     al, ' '
        call    putc
        pop     cx
        ret
putc:   push    dx
        push    ax
        mov     dl, al
        mov     ah, 6
        int     0x21
        pop     ax
        pop     dx
        ret
