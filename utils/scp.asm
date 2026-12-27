; SPDX-License-Identifier: GPL-3.0-only
; SCP: copies files to and from an SSH server. Ours, not in MS-DOS; SSH.EXE
; does it (netc/sshmain.c), so the cryptography is on the disk once: SCP
; starts SSH.EXE beside it with /SCP and its own command line, and its
; errorlevel is ours.
;
;   SCP [-qvy] [-P port] [-i key] from... to      ([user@]host:path)

        cpu     8086
        org     0x100

        %include "help.inc"
start:  helpopt 'SCP', ' [-qvy] [-P port] [-i key] from... to'
        cld
        mov     sp, stacktop
        mov     bx, (stacktop - $$ + 0x100 + 15) / 16
        mov     ah, 0x4A                ; (ES: our PSP)
        int     0x21
        mov     di, tail + 1            ; " /SCP" and what we were given
        mov     si, scpword
        mov     cx, 5
        rep     movsb
        mov     cl, [0x80]
        cmp     cl, 127 - 6
        ja      toolong_
        mov     si, 0x81
        rep     movsb
        mov     al, 13
        stosb
        mov     ax, di
        sub     ax, tail + 2
        mov     [tail], al
        mov     ax, [0x2C]              ; our path, behind the environment
        push    ds
        mov     ds, ax
        xor     si, si
.scan:  cmp     word [si], 0
        je      .found
        inc     si
        jmp     .scan
.found: add     si, 4
        mov     di, exepath
        mov     bx, di
.copy:  lodsb
        stosb
        cmp     al, '\'
        je      .part
        cmp     al, ':'
        jne     .end
.part:  mov     bx, di
.end:   or      al, al
        jnz     .copy
        pop     ds
        mov     di, bx
        mov     si, sshexe
        mov     cx, sshexe_len
        rep     movsb
        mov     [pblock + 4], cs
        mov     [pblock + 8], cs
        mov     [pblock + 12], cs
        mov     [savesp], sp
        mov     dx, exepath
        mov     bx, pblock
        mov     ax, 0x4B00
        int     0x21
        cli                             ; (DOS 2 lost them)
        mov     bx, cs
        mov     ss, bx
        mov     sp, [cs:savesp]
        sti
        mov     ds, bx
        mov     es, bx
        jc      none
        mov     ah, 0x4D
        int     0x21
        mov     ah, 0x4C
        int     0x21
none:   mov     dx, nossh
        jmp     short fail
toolong_:
        mov     dx, toolong
fail:   mov     ah, 9
        int     0x21
        mov     ax, 0x4CFF
        int     0x21

scpword:
        db      ' /SCP'
sshexe: db      'SSH.EXE', 0
sshexe_len equ  $ - sshexe
nossh:  db      'SCP needs SSH.EXE beside it', 13, 10, '$'
toolong:
        db      'SCP: the command line is too long', 13, 10, '$'
pblock: dw      0, tail, 0, 0x5C, 0, 0x6C, 0
savesp: dw      0

tail    equ     $                       ; 128 bytes
exepath equ     tail + 128
stacktop equ    exepath + 128 + 256
