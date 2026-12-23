; SPDX-License-Identifier: GPL-3.0-only
; Started in place of COMMAND.COM on LionsDOS and MS-DOS 5. Changes the disk
; in many ways and logs the results; the test then compares the disks as well.
        cpu     8086
        org     0x100
%include "log.inc"
%macro DOS 1
        mov     ax, %1
        int     0x21
%endmacro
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
%macro RENAME 2
        mov     dx, %%a
        mov     di, %%b
        mov     ah, 0x56
        int     0x21
        jmp     %%go
%%a:    db      %1, 0
%%b:    db      %2, 0
%%go:   LOG     'rename ', %1, ' ', %2
        SHOW    '', cf
        jnc     %%ok
        SHOW    '  error', ax
%%ok:
%endmacro
%macro CREATE 1                         ; leaves the handle in BX
        mov     dx, %%p
        mov     cx, 0
        mov     ah, 0x3C
        int     0x21
        jmp     %%go
%%p:    db      %1, 0
%%go:   SHOW    'create', cf
        mov     bx, ax
%endmacro
%macro OPEN 2
        mov     dx, %%p
        mov     ax, 0x3D00 + %1
        int     0x21
        jmp     %%go
%%p:    db      %2, 0
%%go:   SHOW    'open', cf
        mov     bx, ax
%endmacro
%macro WRITE 2                          ; offset into the pattern, length
        mov     dx, pattern + %1
        mov     cx, %2
        mov     ah, 0x40
        int     0x21
        SHOW    'write', ax, cf
%endmacro
%macro SEEK 2                           ; mode, offset
        mov     cx, (%2) >> 16
        mov     dx, (%2) & 0xFFFF
        mov     ax, 0x4200 + %1
        int     0x21
        SHOW    'seek', ax, dx, cf
%endmacro
%macro CLOSE 0
        mov     ah, 0x3E
        int     0x21
        SHOW    'close', cf
%endmacro

start:  mov     sp, stack_top
        mov     bx, (stack_top - start + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        mov     di, pattern
        xor     ax, ax
        mov     cx, PATTERN / 2
.fill:  stosw
        add     ax, 0x4D3B
        loop    .fill
        mov     cx, 1992                ; a fixed time for all files
        mov     dx, 0x0315
        mov     ah, 0x2B
        int     0x21

        CREATE  'A.DAT'
        WRITE   0, 1
        WRITE   1, 510
        WRITE   511, 2
        WRITE   513, 3000
        WRITE   5, 0x2000
        SEEK    1, 0
        SEEK    0, 1000
        WRITE   0, 100
        SEEK    0, 4096
        WRITE   7, 2048
        SEEK    0, 100
        mov     dx, readbuf
        mov     cx, 2000
        mov     ah, 0x3F
        int     0x21
        SHOW    'read back', ax, cf
        mov     ax, [readbuf + 900]
        mov     cx, [readbuf + 1998]
        SHOW    '  words', ax, cx
        SEEK    2, 0
        CLOSE
        CREATE  'CUT.DAT'
        WRITE   0, 9000
        SEEK    0, 1500
        WRITE   0, 0
        SEEK    2, 0
        CLOSE
        CREATE  'EMPTIED.DAT'
        WRITE   0, 3000
        SEEK    0, 0
        WRITE   0, 0
        CLOSE
        CREATE  'GROWN.DAT'
        SEEK    0, 5000
        WRITE   0, 0
        SEEK    0, 0
        WRITE   0, 5000
        CLOSE
        CREATE  'BIG.DAT'
        mov     si, 12                  ; past 64 KB
.big:   mov     dx, pattern
        mov     cx, 7777
        mov     ah, 0x40
        int     0x21
        dec     si
        jnz     .big
        SHOW    'big', ax, cf
        SEEK    0, 65530
        WRITE   3, 11
        mov     ah, 0x68
        int     0x21
        SHOW    'commit', cf
        CLOSE
        CREATE  'A2.DAT'                ; twice
        WRITE   0, 5000
        CLOSE
        CREATE  'A2.DAT'
        WRITE   9, 20
        CLOSE
        OPEN    1, 'A2.DAT'             ; append
        SEEK    2, 0
        WRITE   0, 600
        mov     dx, readbuf
        mov     cx, 1
        mov     ah, 0x3F
        int     0x21
        SHOW    'read from write-only', ax, cf
        CLOSE
        OPEN    2, 'A2.DAT'
        mov     cx, 0x6543
        mov     dx, 0x1234
        mov     ax, 0x5701
        int     0x21
        SHOW    'set date', cf
        CLOSE
        OPEN    0, 'A2.DAT'
        mov     ax, 0x5700
        int     0x21
        SHOW    'date', cx, dx
        CLOSE

        PATHCALL 'mkdir', 0x3900, 'ONE'
        PATHCALL 'mkdir again', 0x3900, 'ONE'
        PATHCALL 'mkdir deep', 0x3900, 'ONE\TWO'
        PATHCALL 'mkdir nowhere', 0x3900, 'NO\TWO'
        PATHCALL 'mkdir root', 0x3900, '\'
        PATHCALL 'mkdir on file', 0x3900, 'A.DAT'
        PATHCALL 'rmdir full', 0x3A00, 'ONE'
        PATHCALL 'rmdir missing', 0x3A00, 'NO'
        PATHCALL 'rmdir file', 0x3A00, 'A.DAT'
        PATHCALL 'rmdir root', 0x3A00, '\'
        PATHCALL 'chdir', 0x3B00, 'ONE\TWO'
        PATHCALL 'rmdir current', 0x3A00, '\ONE\TWO'
        mov     cx, 40                  ; make the directory grow
.many:  push    cx
        mov     al, cl
        aam
        add     ax, '00'
        mov     [f_many + 1], ah
        mov     [f_many + 2], al
        mov     dx, f_many
        mov     cx, 0
        mov     ah, 0x3C
        int     0x21
        mov     bx, ax
        mov     dx, f_many
        mov     cx, 3
        mov     ah, 0x40
        int     0x21
        mov     ah, 0x3E
        int     0x21
        pop     cx
        jc      .manyfail
        loop    .many
.manyfail:
        SHOW    'many', cx
        PATHCALL 'chdir', 0x3B00, '\'

        PATHCALL 'create in nowhere', 0x3C00, 'NO\X'
        PATHCALL 'create dir', 0x3C00, 'ONE'
        PATHCALL 'create with dir bit', 0x3C00, 'DIRBIT', 0x10
        PATHCALL 'create hidden', 0x3C00, 'HID.DAT', 2
        mov     bx, ax
        CLOSE
        PATHCALL 'create read-only', 0x3C00, 'RO.DAT', 1
        mov     bx, ax
        WRITE   0, 10
        CLOSE
        PATHCALL 'create over read-only', 0x3C00, 'RO.DAT'
        PATHCALL 'delete read-only', 0x4100, 'RO.DAT'
        PATHCALL 'attr read-only off', 0x4301, 'RO.DAT', 0
        PATHCALL 'delete', 0x4100, 'RO.DAT'
        PATHCALL 'delete missing', 0x4100, 'RO.DAT'
        PATHCALL 'delete dir', 0x4100, 'ONE'
        PATHCALL 'delete wildcard', 0x4100, 'A*.DAT'
        PATHCALL 'attr on dir', 0x4301, 'ONE', 2
        PATHCALL 'attr dir bit', 0x4301, 'A.DAT', 0x10
        PATHCALL 'attr', 0x4301, 'CUT.DAT', 0x26
        PATHCALL 'new', 0x5B00, 'NEW.DAT'
        mov     bx, ax
        CLOSE
        PATHCALL 'new again', 0x5B00, 'NEW.DAT'
        mov     dx, f_temp
        mov     cx, 0
        mov     ah, 0x5A
        int     0x21
        SHOW    'temp', cf
        mov     bx, ax
        WRITE   0, 5
        CLOSE
        mov     dx, f_temp
        mov     ah, 0x41
        int     0x21
        SHOW    'delete temp', cf

        RENAME  'NEW.DAT', 'OLD.DAT'
        RENAME  'OLD.DAT', 'A.DAT'
        RENAME  'OLD.DAT', 'ONE\MOVED.DAT'
        RENAME  'MISSING', 'X'
        RENAME  'A.DAT', 'NO\A.DAT'
        RENAME  'ONE\TWO', 'ONE\THREE'
        RENAME  'A2.DAT', 'ONE\THREE\A3.DAT'
        RENAME  'BIG.DAT', 'ONE\BIG.DAT'

        mov     si, f_ext               ; extended open
        mov     bx, 0x2002
        mov     cx, 0
        mov     dx, 1
        DOS     0x6C00
        SHOW    'ext open missing', ax, cf
        mov     dx, 0x10
        DOS     0x6C00
        SHOW    'ext create', cx, cf
        mov     bx, ax
        WRITE   0, 77
        CLOSE
        mov     cx, 0
        mov     bx, 0x2002
        mov     dx, 0x10
        DOS     0x6C00
        SHOW    'ext create again', ax, cf
        mov     cx, 0
        mov     bx, 0x2002
        mov     dx, 0x11
        DOS     0x6C00
        SHOW    'ext open', cx, cf
        mov     bx, ax
        SEEK    2, 0
        CLOSE
        mov     cx, 0
        mov     bx, 0x2002
        mov     dx, 0x12
        DOS     0x6C00
        SHOW    'ext replace', cx, cf
        mov     bx, ax
        SEEK    2, 0
        CLOSE

        ; remove many files again, then a directory
        mov     cx, 40
.del:   push    cx
        mov     al, cl
        aam
        add     ax, '00'
        mov     [f_del + 11], ah
        mov     [f_del + 12], al
        mov     dx, f_del
        mov     ah, 0x41
        int     0x21
        pop     cx
        jc      .delfail
        loop    .del
.delfail:
        SHOW    'deleted', cx
        RENAME  'ONE\THREE\A3.DAT', 'A3.DAT'
        PATHCALL 'rmdir', 0x3A00, 'ONE\THREE'

        ; fill the disk
        mov     dl, 0
        mov     ah, 0x36
        int     0x21
        mov     [free], bx
        CREATE  'FULL.DAT'
        xor     si, si
        xor     di, di
.full:  mov     dx, pattern
        mov     cx, 1024                ; a cluster; see docs/PLAN.md on why
        mov     ah, 0x40
        int     0x21
        jc      .fulldone
        add     si, ax
        adc     di, 0
        cmp     ax, cx
        je      .full
.fulldone:
        SHOW    'full', cf
        ; bytes written must be the free clusters, 1024 bytes each
        mov     cx, 10
.kb:    shr     di, 1
        rcr     si, 1
        loop    .kb
        sub     si, [free]
        SHOW    '  clusters off by', si
        CLOSE
        mov     dl, 0
        mov     ah, 0x36
        int     0x21
        SHOW    'left', bx
        PATHCALL 'mkdir on full disk', 0x3900, 'FULLDIR'
        PATHCALL 'delete full', 0x4100, 'FULL.DAT'
        mov     dl, 0
        mov     ah, 0x36
        int     0x21
        sub     bx, [free]
        SHOW    'freed', bx
        ; growing past the free space by writing nothing
        mov     dl, 0
        mov     ah, 0x36
        int     0x21
        mov     [free], bx
        CREATE  'GROW.DAT'
        SEEK    0, 4 * 1024 * 1024
        xor     cx, cx
        mov     ah, 0x40
        int     0x21
        SHOW    'grow', ax, cf
        mov     ax, 0x4202
        xor     cx, cx
        xor     dx, dx
        int     0x21
        SHOW    '  size', dx, ax
        CLOSE
        mov     dl, 0
        mov     ah, 0x36
        int     0x21
        sub     bx, [free]
        SHOW    '  taken', bx
        PATHCALL 'delete grow', 0x4100, 'GROW.DAT'
        CREATE  'PRN'                   ; a device, not a file
        CLOSE
        CREATE  'LAST.DAT'
        WRITE   0, 1234
        CLOSE
        mov     ah, 0x0D
        int     0x21
        LOG     'END', 10
.halt:  hlt
        jmp     .halt

        log_code
free:   dw      0
f_many: db      'F00.X', 0
f_del:  db      '\ONE\THREE\F00.X', 0
f_temp: db      '\', 0
        times   16 db 0
f_ext:  db      'EXT.DAT', 0
PATTERN equ     16000
bss:
        absolute bss
        alignb  2
pattern: resb   PATTERN
readbuf: resb   2048
        resb    1024
stack_top:
