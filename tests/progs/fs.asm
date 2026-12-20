; SPDX-License-Identifier: GPL-3.0-only
; Started in place of COMMAND.COM on LionsDOS and MS-DOS 5. The edges of the
; file system: paths at the length limit, a buffer that wraps its segment,
; a broken cluster chain, directories that must not go, odd names, the
; clock at midnight. The test makes the disk (test_dos.py, fs_disk) and
; compares the logs and the disks.
        cpu     8086
        org     0x100
%include "log.inc"

%macro PATHCALL 3-4 0                   ; label, AX, path, CX
        mov     dx, %%p
        mov     cx, %4
        mov     ax, %2
        int     0x21
        jmp     %%go
%%p:    db      %3, 0
%%go:   SHOW    %1, cf
        jnc     %%ok
        SHOW    '  error', ax
%%ok:
%endmacro

%define D4 '\DIR00001.EXT\DIR00002.EXT\DIR00003.EXT\DIR00004.EXT'

start:  mov     sp, stack_top
        mov     bx, (stack_top - start + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        cld

        ; 66 characters with A:\, the longest current directory
        PATHCALL 'cd 66', 0x3B00, {D4, '\ABCDEFGH.IJ'}
        call    cwd
        mov     dx, fcb
        mov     ah, 0x0F
        int     0x21
        SHOW    'fcb open', al
        mov     ax, [fcb + 16]
        SHOW    '  size', ax
        mov     dx, fcb
        mov     ah, 0x10
        int     0x21
        PATHCALL 'open there', 0x3D00, 'FILE.TXT'
        call    close
        ; 67 characters: one too many for a current directory
        PATHCALL 'cd root', 0x3B00, '\'
        PATHCALL 'cd 67', 0x3B00, {D4, '\DIR00005.EXT'}
        call    cwd
        PATHCALL 'open 80', 0x3D00, {D4, '\DIR00005.EXT\FILE.TXT'}
        call    close
        PATHCALL 'open 93', 0x3D00, {D4, '\DIR00005.EXT\DIR00006.EXT\FILE.TXT'}
        call    close
        PATHCALL 'open 106', 0x3D00, {D4, '\DIR00005.EXT\DIR00006.EXT\DIR00007.EXT\FILE.TXT'}
        call    close
        PATHCALL 'open 119', 0x3D00, {D4, '\DIR00005.EXT\DIR00006.EXT\DIR00007.EXT\DIR00008.EXT\FILE.TXT'}
        call    close
        PATHCALL 'cd root', 0x3B00, '\'
        mov     si, longp
        mov     di, namebuf
        mov     ah, 0x60
        int     0x21
        SHOW    'truename 80', cf
        jc      .tn
        mov     si, namebuf
        LOG     '  '
        call    log_str
        call    log_nl
.tn:

        ; INT 25h into a buffer that wraps at 64 KB: the rest goes on in
        ; the next 64 KB, nothing is written at the start of the segment
        mov     bx, 0x2000
        mov     ah, 0x48
        int     0x21
        SHOW    'alloc', cf
        add     ax, 0x0FFF
        and     ax, 0xF000
        mov     [wrapseg], ax
        mov     es, ax
        xor     di, di
        mov     cx, 0x100
        mov     al, 0xA5
        rep     stosb
        mov     al, 0
        mov     cx, 1
        mov     dx, 0
        mov     bx, secbuf
        int     0x25
        pop     dx
        push    ds
        mov     ds, [wrapseg]
        mov     al, 0
        mov     cx, 1
        mov     dx, 0
        mov     bx, 0xFF00
        int     0x25
        pop     dx
        pop     ds
        SHOW    'wrapped read', cf
        mov     es, [wrapseg]
        xor     di, di
        mov     cx, 0x100
        mov     al, 0xA5
        repe    scasb
        mov     ax, cx
        SHOW    '  start of segment changed', ax
        mov     ax, es
        add     ax, 0x1000
        mov     es, ax
        xor     di, di
        mov     si, secbuf + 0x100
        mov     cx, 0x100
        repe    cmpsb
        mov     ax, cx
        SHOW    '  next 64 KB differs', ax
        push    cs
        pop     es
        mov     di, secbuf
        mov     si, 0xFF00
        mov     cx, 0x100
        mov     ds, [wrapseg]
        repe    cmpsb
        push    cs
        pop     ds
        mov     ax, cx
        SHOW    '  first part differs', ax

        ; A chain with a link to cluster 1 in the middle
        PATHCALL 'open broken', 0x3D00, 'BROKEN.TXT'
        jc      .nobroken
        mov     bx, ax
        mov     dx, secbuf
        mov     cx, 3000
        mov     ah, 0x3F
        int     0x21
        SHOW    '  read', ax, cf
        call    close
.nobroken:

        ; Writing at 64 MB and 16 bytes: past cluster 65535 of 1 KB
        PATHCALL 'create far', 0x3C00, 'FAR.DAT'
        mov     bx, ax
        mov     dx, f_ext
        mov     cx, 8
        mov     ah, 0x40
        int     0x21
        SHOW    '  write at 0', ax, cf
        mov     cx, 0x0400
        mov     dx, 0x0010
        mov     ax, 0x4200
        int     0x21
        mov     dx, f_ext
        mov     cx, 4
        mov     ah, 0x40
        int     0x21
        SHOW    '  write far', ax, cf
        xor     cx, cx
        xor     dx, dx
        mov     ax, 0x4202
        int     0x21
        SHOW    '  size', dx, ax
        xor     cx, cx
        xor     dx, dx
        mov     ax, 0x4200
        int     0x21
        mov     dx, namebuf
        mov     cx, 64
        mov     ah, 0x3F
        int     0x21
        SHOW    '  read back', ax
        mov     ax, [namebuf + 16]
        SHOW    '  bytes 16 and 17', ax
        mov     ah, 0x3E
        int     0x21

        ; What may not be deleted or renamed
        PATHCALL 'del hidden', 0x4100, 'HID.TXT'
        PATHCALL 'del system', 0x4100, 'SYS.TXT'
        PATHCALL 'rd full', 0x3A00, 'DOTDIR'
        PATHCALL 'cd sub', 0x3B00, 'SUB'
        mov     dx, f_sub
        mov     di, f_sub2
        mov     ah, 0x56
        int     0x21
        SHOW    'ren current', cf
        jnc     .renok
        SHOW    '  error', ax
.renok: call    cwd
        PATHCALL 'rd current', 0x3A00, '\SUB'
        PATHCALL 'cd root', 0x3B00, '\'

        ; Drive @: is no drive
        mov     si, f_at
        mov     di, fcb2
        mov     ax, 0x2900
        int     0x21
        mov     ah, [fcb2]
        SHOW    'parse @:', ax

        ; AH=6Ch: CX after a failure, a mode with "not inherited"
        mov     si, f_ext
        mov     bx, 0x0082
        mov     cx, 0x1234
        mov     dx, 0x0001
        mov     ax, 0x6C00
        int     0x21
        SHOW    'extopen missing', ax, cx, cf
        mov     si, f_ext
        mov     bx, 0x0082
        xor     cx, cx
        mov     dx, 0x0010
        mov     ax, 0x6C00
        int     0x21
        SHOW    'extopen create', cx, cf
        call    close

        ; AH=6Ch creating with read access only: no writing then
        mov     si, f_ext2
        xor     bx, bx
        xor     cx, cx
        mov     dx, 0x0010
        mov     ax, 0x6C00
        int     0x21
        SHOW    'extopen read only', cx, cf
        mov     bx, ax
        mov     dx, f_ext
        mov     cx, 4
        mov     ah, 0x40
        int     0x21
        SHOW    '  write', ax, cf
        mov     ah, 0x3E
        int     0x21

        ; The last moment of a day
        mov     cx, 0x173B
        mov     dx, 0x3B63
        mov     ah, 0x2D
        int     0x21
        SHOW    'set 23:59:59.99', al
        mov     ah, 0x2C
        int     0x21
        mov     ax, cx
        SHOW    '  hours minutes', ax

        mov     ah, 0x0D
        int     0x21
        LOG     'END', 10
.halt:  hlt
        jmp     .halt

close:  jc      .ret
        mov     bx, ax
        mov     ah, 0x3E
        int     0x21
.ret:   ret

cwd:    mov     si, namebuf
        mov     dl, 0
        mov     ah, 0x47
        int     0x21
        SHOW    '  getcwd', cf
        LOG     '  \'
        call    log_str
        call    log_nl
        ret

        log_code
fcb:    db      0, 'FILE    TXT'
        times   25 db 0
fcb2:   times   37 db 0
longp:  db      D4, '\DIR00005.EXT\FILE.TXT', 0
f_sub:  db      '\SUB', 0
f_sub2: db      '\SUB2', 0
f_at:   db      '@:FOO', 13
f_ext:  db      'EXT.DAT', 0
f_ext2: db      'EXT2.DAT', 0
wrapseg: dw     0
bss:
        absolute bss
        alignb  2
namebuf: resb   130
secbuf: resb    3072
        resb    1024
stack_top:
