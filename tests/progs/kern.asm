; SPDX-License-Identifier: GPL-3.0-only
; Started in place of COMMAND.COM on LionsDOS and MS-DOS 5. Corners of the
; kernel: line input with an odd template, CON opened while standard input
; is a file, Ctrl-C during output, broken EXE headers, EXEC without FCBs,
; a PSP made by AH=26h, odd arguments. Keys are put into the BIOS buffer
; here, so nothing depends on timing. The test makes the files (test_dos.py,
; kern_disk) and compares the logs. Lines starting with ~: MS-DOS 5 takes a
; waiting Ctrl-C away silently during output, we call INT 23h.
        cpu     8086
        org     0x100
%include "log.inc"

%macro KEYS 1-*                         ; BIOS key words: scan << 8 | char
%rep %0
        mov     ax, %1
        call    putkey
%rotate 1
%endrep
%endmacro
%macro PATHCALL 3                       ; label, AX, path
        mov     dx, %%p
        xor     cx, cx
        mov     ax, %2
        int     0x21
        jmp     %%go
%%p:    db      %3, 0
%%go:   SHOW    %1, ax, cf
%endmacro

K_ENTER   equ     0x1C0D
K_ESC     equ     0x011B
K_F3      equ     0x3D00

start:  mov     sp, stack_top
        mov     bx, (stack_top - start + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        cld

        ; K_F3 with a template length that is not true
        mov     di, line
        mov     ax, 99 << 8 | 6
        stosw
        mov     si, abc
        mov     cx, 12
        rep     movsb
        KEYS    K_F3, K_ENTER
        call    getline
        ; a template edited away and recalled: the old one comes back
        mov     word [line], 5 << 8 | 20
        mov     si, hello
        mov     di, line + 2
        mov     cx, 6
        rep     movsb
        KEYS    0x2D58, K_ESC, K_F3, K_ENTER  ; X, Esc, K_F3
        call    getline

        ; CON opened while standard input is a file: keys, not the file
        xor     bx, bx
        mov     ah, 0x45
        int     0x21
        mov     [savein], ax
        PATHCALL 'open in', 0x3D00, 'IN.TXT'
        mov     bx, ax
        xor     cx, cx
        mov     ah, 0x46
        int     0x21
        mov     ah, 0x3E
        int     0x21
        PATHCALL 'open con', 0x3D02, 'CON'
        mov     [conh], ax
        KEYS    0x256B, 0x3062, K_ENTER   ; k b Enter
        mov     bx, [conh]
        mov     dx, line
        mov     cx, 10
        mov     ah, 0x3F
        int     0x21
        SHOW    '  read', ax, cf
        mov     si, line
        mov     byte [si + 2], 0
        LOG     '  got '
        call    log_str
        call    log_nl
        mov     bx, [conh]
        mov     ah, 0x3E
        int     0x21
        mov     bx, [savein]
        xor     cx, cx
        mov     ah, 0x46
        int     0x21
        mov     bx, [savein]
        mov     ah, 0x3E
        int     0x21

        ; Ctrl-C waiting while a string is written; INT 23h goes on
        mov     ax, 0x3529
        int     0x21
        mov     [old29], bx
        mov     [old29 + 2], es
        mov     dx, new29
        mov     ax, 0x2529
        int     0x21
        mov     dx, new23
        mov     ax, 0x2523
        int     0x21
        push    cs
        pop     es
        KEYS    0x2E03                  ; Ctrl-C
        mov     word [n29], 0
        mov     dx, five
        mov     ah, 0x09
        int     0x21
        lds     dx, [old29]
        mov     ax, 0x2529
        int     0x21
        push    cs
        pop     ds
        mov     ax, [n29]
        SHOW    '~chars written', ax
        mov     ax, [n23]
        SHOW    '~  INT 23h', ax
        mov     ax, 0x0C00              ; MS-DOS has taken the key, we
        int     0x21                    ; not: see the test

        ; A write to a raw device does not look for Ctrl-C
        mov     word [n23], 0
        KEYS    0x2E03
        mov     dx, f_con
        mov     ax, 0x3D01
        int     0x21
        mov     bx, ax
        mov     ax, 0x4400
        int     0x21
        mov     dh, 0
        or      dl, 0x20
        mov     ax, 0x4401
        int     0x21
        mov     dx, f_con + 4           ; one byte
        mov     cx, 1
        mov     ah, 0x40
        int     0x21
        mov     ah, 0x3E
        int     0x21
        mov     ax, [n23]
        SHOW    'raw write INT 23h', ax
        mov     ah, 6
        mov     dl, 0xFF
        int     0x21
        mov     ah, 0
        SHOW    'raw write key left', ax

        ; Broken EXE headers, and one with data behind its image
        mov     dx, f_short
        call    exec
        mov     dx, f_nopages
        call    exec
        mov     dx, f_bighdr
        call    exec
        ; FCBs at FFFF:FFFF, as some programs pass them
        mov     word [pb_fcb1], 0xFFFF
        mov     word [pb_fcb1 + 2], 0xFFFF
        mov     word [pb_fcb2], 0xFFFF
        mov     word [pb_fcb2 + 2], 0xFFFF
        mov     dx, f_al
        call    exec

        ; A PSP made by AH=26h has its own handles
        mov     bx, 0x20
        mov     ah, 0x48
        int     0x21
        mov     [newpsp], ax
        mov     dx, ax
        mov     ah, 0x26
        int     0x21
        mov     bx, [newpsp]
        mov     ah, 0x50
        int     0x21
        PATHCALL 'open as new', 0x3D00, 'IN.TXT'
        mov     [conh], ax
        mov     bx, cs                  ; our PSP again
        mov     ah, 0x50
        int     0x21
        mov     es, [newpsp]
        mov     si, [conh]
        mov     al, [es:si + 0x18]
        mov     ah, [si + 0x18]
        push    cs
        pop     es
        SHOW    '  new old', ax
        mov     ah, 0x62
        int     0x21
        mov     ax, cs
        sub     bx, ax
        SHOW    '  back to ours unless not 0', bx

        ; An allocation strategy that is none
        mov     bx, 0x00C0
        mov     ax, 0x5801
        int     0x21
        SHOW    'strategy C0', ax, cf
        xor     bx, bx
        mov     ax, 0x5801
        int     0x21

        ; TRUENAME leaves its argument alone
        mov     si, f_slash
        mov     di, line
        mov     ah, 0x60
        int     0x21
        SHOW    'truename', cf
        mov     si, f_slash
        LOG     '  argument '
        call    log_str
        call    log_nl

        ; A temporary file on "A:" goes to A:'s current directory
        PATHCALL 'cd sub', 0x3B00, 'SUB'
        mov     di, line
        mov     ax, 'A:'
        stosw
        mov     cx, 14
        xor     al, al
        rep     stosb
        mov     dx, line
        xor     cx, cx
        mov     ah, 0x5A
        int     0x21
        SHOW    'temp', cf
        mov     bx, ax
        mov     ah, 0x3E
        int     0x21
        mov     dx, line
        mov     ah, 0x41
        int     0x21
        xor     ax, ax
        cmp     word [line + 3], 'SU'
        jne     .root
        inc     ax
.root:  SHOW    '  in SUB', ax
        PATHCALL 'cd root', 0x3B00, '\'

        ; Long file names: their entries are no files, nor labels
        mov     dx, dta
        mov     ah, 0x1A
        int     0x21
        mov     dx, f_all
        mov     cx, 0x08
        mov     ah, 0x4E
        int     0x21
        SHOW    'label search', cf
        jc      .nolabel
        mov     si, dta + 30
        LOG     '  '
        call    log_str
        call    log_nl
.nolabel:
        mov     dx, f_txt
        mov     cx, 0x16
        mov     ah, 0x4E
        int     0x21
.list:  jc      .listed
        mov     si, dta + 30
        LOG     'found '
        call    log_str
        call    log_nl
        mov     ah, 0x4F
        int     0x21
        jmp     .list
.listed:

        ; Names that FAT does not allow
        mov     si, badnames
.bad:   cmp     byte [si], 0
        je      .badend
        mov     dx, si
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        SHOW    'create', ax, cf
        LOG     '  '
        call    log_str
        call    log_nl
        jc      .nofile
        mov     bx, ax
        mov     ah, 0x3E
        int     0x21
        mov     dx, si
        mov     ah, 0x41
        int     0x21
.nofile:
.skip:  lodsb
        or      al, al
        jnz     .skip
        jmp     .bad
.badend:

        ; A file where a directory should be
        PATHCALL 'make F.TXT', 0x3C00, 'F.TXT'
        mov     bx, ax
        mov     ah, 0x3E
        int     0x21
        PATHCALL 'find F.TXT\X', 0x4E00, 'F.TXT\X'
        PATHCALL 'find F.TXT\*.*', 0x4E00, 'F.TXT\*.*'
        PATHCALL 'open F.TXT\X', 0x3D00, 'F.TXT\X'
        PATHCALL 'cd F.TXT', 0x3B00, 'F.TXT'
        mov     dx, f_ftxt              ; AX after success differs: not told
        mov     ah, 0x41
        int     0x21
        SHOW    'del F.TXT', cf

        ; A wildcard after the eighth character
        mov     si, f_wild
        mov     di, fcb
        mov     ax, 0x2900
        int     0x21
        SHOW    'parse wild', al

        ; AH=05h goes where handle 4 goes
        mov     dx, f_prn
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        mov     bx, ax
        mov     cx, 4
        mov     ah, 0x46
        int     0x21
        SHOW    'dup to 4', cf
        mov     dl, 'P'
        mov     ah, 0x05
        int     0x21
        mov     dl, 'Q'
        mov     ah, 0x05
        int     0x21
        mov     ax, 0x4202
        xor     cx, cx
        xor     dx, dx
        int     0x21
        SHOW    'printed', ax
        mov     ah, 0x3E
        int     0x21

        mov     ah, 0x0D
        int     0x21
        LOG     'END', 10
.halt:  hlt
        jmp     .halt

; AH=0Ah into line, then the result
getline:
        mov     dx, line
        mov     ah, 0x0A
        int     0x21
        mov     al, [line + 1]
        SHOW    'line length', al
        mov     bl, [line + 1]
        xor     bh, bh
        mov     byte [line + 2 + bx], 0
        mov     si, line + 2
        LOG     '  '
        call    log_str
        call    log_nl
        ret

; EXEC DX with an empty tail, log what came back
exec:   mov     [pb_cmd + 2], cs
        mov     [pb_fcb1 + 2], cs
        mov     [pb_fcb2 + 2], cs
        mov     bx, pblock
        push    ds
        pop     es
        mov     ax, 0x4B00
        int     0x21
        SHOW    'exec', cf
        jnc     .ran
        SHOW    '  error', ax
        jmp     short .ret
.ran:
        mov     ah, 0x4D
        int     0x21
        SHOW    '  returned', ax
.ret:   mov     word [pb_fcb1], fcb
        mov     word [pb_fcb2], fcb
        ret

putkey: push    ds
        push    si
        push    bx
        xor     bx, bx
        mov     ds, bx
        cli
        mov     si, [0x41C]
        mov     [0x400 + si], ax
        add     si, 2
        cmp     si, 0x3E
        jb      .in
        mov     si, 0x1E
.in:    mov     [0x41C], si
        sti
        pop     bx
        pop     si
        pop     ds
        ret

new29:  inc     word [cs:n29]
        jmp     far [cs:old29]
new23:  inc     word [cs:n23]
        iret

        log_code
abc:    db      'abcdefghijk', 13
hello:  db      'hello', 13
five:   db      '12345$'
f_short: db     'SHORT.EXE', 0
f_nopages: db   'NOPAGES.EXE', 0
f_bighdr: db    'BIGHDR.EXE', 0
f_al:   db      'AL.EXE', 0
f_slash: db     'a:x/', 0
f_all:  db      '*.*', 0
f_prn:  db      'PRN.TXT', 0
badnames: db    'A+B.TXT', 0, 'A|B.TXT', 0, 'A=B', 0, 'A;B', 0, 'A,B', 0, 'A[B]', 0
        db      '.A', 0, 'SUB\\', 0, 'A"B', 0, 'NUL:', 0, 'NUL.X', 0, 'A:NUL:', 0, 0
f_wild: db      'ABCDEFGHI*.T', 13
f_txt:  db      '*.TXT', 0
f_ftxt: db      'F.TXT', 0
f_con:  db      'CON', 0, '.'
tail:   db      0, 13
fcb:    db      0, '           '
        times   25 db 0
pblock: dw      0
pb_cmd: dw      tail, 0
pb_fcb1: dw     fcb, 0
pb_fcb2: dw     fcb, 0
n29:    dw      0
n23:    dw      0
bss:
        absolute bss
        alignb  2
old29:  resd    1
savein: resw    1
conh:   resw    1
newpsp: resw    1
line:   resb    40
dta:    resb    64
        resb    1024
stack_top:
