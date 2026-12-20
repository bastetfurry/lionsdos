; SPDX-License-Identifier: GPL-3.0-only
; Started in place of COMMAND.COM on LionsDOS and MS-DOS 5. A rude caller:
; disk errors while DOS is busy, a critical error handler that asks DOS
; things, a TSR doing file I/O on INT 28h while DOS waits for a key, CALL 5
; with registers that must survive. Logs what happens; the test compares
; the logs. Lines starting with ~ are where MS-DOS 5 loses data after a
; failed write and LionsDOS writes it once it can: checked on their own.
        cpu     8086
        org     0x100
%include "log.inc"

%macro HOOK 3                           ; vector, handler, where the old one goes
        mov     ax, 0x3500 + %1
        int     0x21
        mov     [%3], bx
        mov     [%3 + 2], es
        mov     dx, %2
        mov     ax, 0x2500 + %1
        int     0x21
%endmacro

start:  mov     sp, stack_top
        mov     bx, (stack_top - start + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        HOOK    0x13, new13, old13
        HOOK    0x1C, new1c, old1c
        HOOK    0x28, new28, old28
        HOOK    0x2F, new2f, old2f
        mov     dx, new24
        mov     ax, 0x2524
        int     0x21
        push    cs
        pop     es

        ; CALL 5, the CP/M way: BX and the other registers survive. With
        ; A20 off, as MS-DOS 5 needs it.
        in      al, 0x92
        and     al, ~2
        out     0x92, al
        mov     bx, 0xBEEF
        mov     si, 0x1234
        mov     cl, 2
        mov     dl, '*'
        mov     ax, 5
        call    ax
        SHOW    'call5', bx, si

        ; A write fails, the handler asks for the error and the version,
        ; says Fail. Then the write works: the data must not be lost.
        mov     dx, f_one
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        SHOW    'create', cf
        mov     [handle], ax
        mov     bx, ax
        mov     dx, text
        mov     cx, TEXTLEN
        mov     ah, 0x40
        int     0x21
        SHOW    'write', ax, cf
        mov     byte [ask], 1
        mov     byte [failw], 1
        mov     bx, [handle]
        mov     ah, 0x68
        int     0x21
        SHOW    '~commit', cf
        mov     byte [failw], 0
        mov     byte [ask], 0
        mov     ax, [err59]
        SHOW    '  error', ax
        mov     ax, [cls59]
        SHOW    '  class action', ax
        mov     al, [loc59 + 1]
        SHOW    '  locus', al
        mov     ax, [ver30]
        SHOW    '  version', ax
        mov     bx, [handle]
        mov     ah, 0x68
        int     0x21
        SHOW    '~commit again', cf
        mov     bx, [handle]
        mov     ah, 0x3E
        int     0x21
        SHOW    '~close', cf
        call    ourcrits

        ; INT 25h reports a bad read itself, without INT 24h
        mov     byte [failr], 1
        mov     al, 0
        mov     cx, 1
        mov     dx, 0
        mov     bx, secbuf
        int     0x25
        pop     dx                      ; the flags it leaves
        SHOW    'int25', cf
        mov     byte [failr], 0
        call    crits

        ; A file whose directory entry cannot be written: no handle stays
        mov     byte [failw], 1
        mov     dx, f_leak
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        mov     byte [failw], 0
        SHOW    'create on protected', cf
        mov     bx, 5                   ; the first free handle
        mov     ah, 0x3E
        int     0x21
        SHOW    '  close handle 5', ax, cf
        call    crits

        ; With one diskette drive, B: means changing diskettes. A shell
        ; says it has asked (INT 2Fh AX=4A00h). What A: has to write first
        ; cannot be written: Fail.
        mov     dx, f_two
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        mov     [handle], ax
        mov     bx, ax
        mov     dx, text
        mov     cx, TEXTLEN
        mov     ah, 0x40
        int     0x21
        SHOW    'write two', ax, cf
        mov     byte [failw], 1
        mov     dl, 2
        mov     ah, 0x36
        int     0x21
        mov     byte [failw], 0
        SHOW    'free on B', cf
        xor     ax, ax
        mov     es, ax
        mov     al, [es:0x504]
        push    cs
        pop     es
        SHOW    'single drive is', ax
        call    crits
        mov     dl, 1
        mov     ah, 0x36
        int     0x21
        SHOW    'free on A', cf
        mov     bx, [handle]
        mov     ah, 0x3E
        int     0x21
        SHOW    'close two', cf
        call    ourcrits

        ; A TSR reads a file on INT 28h while DOS waits for a line from CON
        ; through a handle. The keys come from the timer a second later.
        mov     byte [idle], 1
        mov     word [ticks], 18
        mov     dx, conbuf
        mov     cx, 20
        xor     bx, bx
        mov     ah, 0x3F
        int     0x21
        SHOW    'read con', ax, cf
        mov     si, conbuf
        mov     byte [si + 2], 0
        LOG     '  line '
        call    log_str
        call    log_nl

        ; Growing the handle table again and again does not lose memory
        mov     bx, 0xFFFF
        mov     ah, 0x48
        int     0x21
        mov     [before], bx
        mov     bx, 40
        call    handles
        mov     bx, 80
        call    handles
        mov     bx, 120
        call    handles
        mov     bx, 0xFFFF
        mov     ah, 0x48
        int     0x21
        sub     bx, [before]
        SHOW    'paragraphs lost', bx

        ; 0xFFFF handles: a request that cannot be met, memory stays whole
        mov     bx, 0xFFFF
        mov     ah, 0x67
        int     0x21
        SHOW    'handles', ax, cf
        mov     bx, 0xFFFF
        mov     ah, 0x48
        int     0x21
        SHOW    'largest', ax, cf

        LOG     'END', 10
.halt:  hlt
        jmp     .halt

handles:
        mov     ah, 0x67
        int     0x21
        SHOW    'handles', cf
        ret

crits:  mov     ax, [ncrit]
        SHOW    '  critical errors', ax
        mov     word [ncrit], 0
        ret
ourcrits:                               ; where MS-DOS loses data, we do not
        mov     ax, [ncrit]
        SHOW    '~  critical errors', ax
        mov     word [ncrit], 0
        ret

; Diskette writes (or reads) fail as if write-protected (or unreadable)
new13:  cmp     dl, 0x80
        jae     .chain
        cmp     ah, 3
        jne     .read
        cmp     byte [cs:failw], 0
        jne     .fail
.read:  cmp     ah, 2
        jne     .chain
        cmp     byte [cs:failr], 0
        jne     .fail
.chain: jmp     far [cs:old13]
.fail:  sub     ah, 2                   ; 1 = read: 4, not found; 0: 3, protected
        neg     ah
        add     ah, 4
        mov     al, 0
        push    bp
        mov     bp, sp
        or      byte [bp + 6], 1
        pop     bp
        iret

; Critical errors: counted, the first may ask DOS, always Fail
new24:  push    ds
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    es
        push    cs
        pop     ds
        inc     word [ncrit]
        cmp     byte [ask], 0
        je      .fail
        mov     byte [ask], 0
        xor     bx, bx
        mov     ah, 0x59
        int     0x21
        mov     [err59], ax
        mov     [cls59], bx
        mov     [loc59], cx
        mov     ah, 0x30
        int     0x21
        mov     [ver30], ax
.fail:  pop     es
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ds
        mov     al, 3
        iret

; A TSR at work while DOS idles: once, read 4 bytes of a file
new28:  cmp     byte [cs:idle], 0
        je      .chain
        mov     byte [cs:idle], 0
        push    ax
        push    bx
        push    cx
        push    dx
        push    ds
        push    cs
        pop     ds
        mov     dx, f_one
        mov     ax, 0x3D00
        int     0x21
        SHOW    'idle open', cf
        jc      .done
        mov     bx, ax
        mov     dx, idlebuf
        mov     cx, 4
        mov     ah, 0x3F
        int     0x21
        SHOW    'idle read', ax, cf
        mov     ah, 0x3E
        int     0x21
        SHOW    'idle close', cf
.done:  pop     ds
        pop     dx
        pop     cx
        pop     bx
        pop     ax
.chain: jmp     far [cs:old28]

; The timer types "hi" and Enter when the count runs out
new1c:  cmp     word [cs:ticks], 0
        je      .chain
        dec     word [cs:ticks]
        jnz     .chain
        push    ax
        push    si
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     ax, 0x2368
        call    .put
        mov     ax, 0x1769
        call    .put
        mov     ax, 0x1C0D
        call    .put
        pop     ds
        pop     si
        pop     ax
.chain: jmp     far [cs:old1c]
.put:   mov     si, [0x41C]
        mov     [0x400 + si], ax
        add     si, 2
        cmp     si, 0x3E
        jb      .in
        mov     si, 0x1E
.in:    mov     [0x41C], si
        ret

; The shell asks for the other diskette (we pretend it has)
new2f:  cmp     ax, 0x4A00
        jne     .chain
        mov     cx, 0xFFFF
        iret
.chain: jmp     far [cs:old2f]

        log_code
f_one:  db      'ONE.DAT', 0
f_two:  db      'TWO.DAT', 0
f_leak: db      'LEAK.DAT', 0
text:   db      'Written while the disk would not take it.', 13, 10
TEXTLEN equ     $ - text
failw:  db      0
failr:  db      0
ask:    db      0
idle:   db      0
ticks:  dw      0
ncrit:  dw      0
bss:
        absolute bss
        alignb  2
old13:  resd    1
old1c:  resd    1
old28:  resd    1
old2f:  resd    1
handle: resw    1
err59:  resw    1
cls59:  resw    1
loc59:  resw    1
ver30:  resw    1
before: resw    1
idlebuf: resb   4
conbuf: resb    24
secbuf: resb    512
        resb    1024
stack_top:
