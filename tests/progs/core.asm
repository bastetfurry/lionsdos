; SPDX-License-Identifier: GPL-3.0-only
; Started in place of COMMAND.COM, on LionsDOS and on MS-DOS 5. Exercises the
; system calls and logs the results, which must be the same on both.
        cpu     8086
        org     0x100
%include "log.inc"

%macro DOS 1
        mov     ax, %1
        int     0x21
%endmacro
%macro OPEN 2                           ; label, path
        mov     dx, %%p
        mov     ax, 0x3D00
        int     0x21
        jmp     short %%go
%%p:    db      %2, 0
%%go:   SHOW    %1, ax, cf
%endmacro
%macro PATHCALL 3                       ; label, AX, path -> AX CF
        mov     dx, %%p
        mov     cx, 0
        mov     ax, %2
        int     0x21
        jmp     short %%go
%%p:    db      %3, 0
%%go:   SHOW    %1, ax, cf
%endmacro
%macro TRUENAME 1
        mov     si, %%p
        call    truename
        jmp     short %%go
%%p:    db      %1, 0
%%go:
%endmacro
%macro PARSE 2                          ; flags, text
        mov     si, %%p
        mov     al, %1
        call    parse
        jmp     short %%go
%%p:    db      %2, 0
%%go:
%endmacro

start:  mov     sp, stack_top
        mov     ax, 3                   ; clear the screen
        int     0x10
        mov     bx, (stack_top - start + 0x100 + 15) / 16
        mov     ah, 0x4A
        int     0x21
        SHOW    'shrink', cf

        ; ---- identity
        DOS     0x3000
        SHOW    'version', ax
        DOS     0x3306
        SHOW    'true version', bx
        DOS     0x3700
        SHOW    'switchar', ax, dx
        call    nls
        DOS     0x1900
        SHOW    'drive', al

        ; ---- no network: the machine name and the redirector's answers
        jmp     short .names
.mname: times 16 db 0xAA
.mnew:  db      'LIONS          ', 0
.names: mov     dx, .mname
        DOS     0x5E00
        mov     bx, [.mname]
        mov     si, [.mname + 14]
        SHOW    'machine name', ax, cx, bx, si, cf
        mov     cx, 0x0107
        mov     dx, .mnew
        DOS     0x5E01
        SHOW    'set machine name', ax, cf
        mov     dx, .mname
        DOS     0x5E00
        mov     bx, [.mname]
        SHOW    'machine name', ax, cx, bx, cf
        DOS     0x5E02
        SHOW    'printer setup', ax, cf
        mov     ax, 0x1100
        int     0x2F
        SHOW    'redirector', ax
        mov     ax, 0x1130
        int     0x2F
        SHOW    'redirector 1130', ax, cf
        mov     ax, 0x1200
        int     0x2F
        xor     ah, ah
        SHOW    'dos installed', ax
        mov     ah, 0x62
        int     0x21
        mov     ax, ds
        sub     ax, bx
        SHOW    'psp', ax
        mov     ax, [0x80]
        mov     bx, [5]
        mov     cx, [0x32]
        mov     dx, [0x40]
        SHOW    'psp fields', bx, cx, dx
        mov     ax, [0]
        mov     bx, [0x34]
        mov     cx, [0x50]
        mov     dx, [0x38]
        SHOW    'psp fields', ax, bx, cx, dx
        mov     si, 0x18
        mov     cx, 10
        LOG     'handles'
.jft:   lodsw
        LOG     ' '
        cmp     al, 0xFF
        je      .ff
        mov     al, 0                   ; only open or not
.ff:    cmp     ah, 0xFF
        je      .ff2
        mov     ah, 0
.ff2:   call    log_hex
        loop    .jft
        call    log_nl
        xor     bx, bx
.ioctl: mov     ax, 0x4400
        int     0x21
        SHOW    'ioctl', dx, cf
        inc     bx
        cmp     bx, 6
        jb      .ioctl

        ; ---- opening
        OPEN    'open missing', 'NOPE.TXT'
        OPEN    'open missing dir', 'NOPE\NOPE.TXT'
        OPEN    'open bad drive', 'Q:\NOPE.TXT'
        OPEN    'open empty', ''
        OPEN    'open directory', 'SUB'
        OPEN    'open root', '\'
        OPEN    'open wildcard', 'BIG.*'
        OPEN    'open file as dir', 'BIG.DAT\X'
        OPEN    'open trailing', 'SUB\'
        OPEN    'open blanks', 'BIG    .DAT  '  ; blanks at the end fall away
        jc      .blank
        mov     bx, ax
        DOS     0x3E00
.blank: OPEN    'open blank inside', 'B IG.DAT'
        mov     ax, 0x3D07
        mov     dx, f_big
        int     0x21
        SHOW    'open bad mode', ax, cf
        mov     ax, 0x3D02
        mov     dx, f_ro
        int     0x21
        SHOW    'open read-only rw', ax, cf
        mov     bx, 19
        DOS     0x3E00
        SHOW    'close closed', ax, cf
        mov     bx, 99
        mov     cx, 1
        mov     dx, buf
        DOS     0x3F00
        SHOW    'read bad handle', ax, cf
        mov     ah, 0x59
        xor     bx, bx
        int     0x21
        SHOW    'last error', ax, bx

        ; ---- reading
        OPEN    'open big', 'a:\sub\..\.\big.dat'
        mov     bx, ax
        mov     [handle], ax
        mov     ax, 0x4400
        int     0x21
        SHOW    'ioctl file', dx, cf
        mov     ax, 0x5700
        int     0x21
        SHOW    'file date', cx, dx, cf
        mov     si, chunks
.chunk: lodsw
        or      ax, ax
        jz      .chunked
        mov     cx, ax
        mov     dx, buf + 1
        DOS     0x3F00
        pushf
        call    checksum
        popf
        SHOW    'read', ax, di, cf
        jmp     .chunk
.chunked:
        mov     si, seeks
.seek:  lodsw
        cmp     ax, -1
        je      .seeked
        mov     dx, ax
        lodsw
        mov     cx, ax
        lodsw
        mov     ah, 0x42
        int     0x21
        SHOW    'seek', ax, dx, cf
        mov     cx, 700
        mov     dx, buf
        DOS     0x3F00
        pushf
        call    checksum
        popf
        SHOW    '  read', ax, di, cf
        jmp     .seek
.seeked:
        mov     ax, 0x4203
        xor     cx, cx
        xor     dx, dx
        int     0x21
        SHOW    'seek bad mode', ax, cf
        mov     cx, 3
        mov     dx, buf
        DOS     0x4000
        SHOW    'write to read handle', ax, cf
        mov     ah, 0x45
        int     0x21
        SHOW    'dup', ax, cf
        mov     cx, ax
        xchg    bx, cx
        mov     ax, 0x4200
        push    cx
        xor     cx, cx
        mov     dx, 100
        int     0x21
        pop     bx
        mov     ax, 0x4201
        xor     dx, dx
        xor     cx, cx
        int     0x21
        SHOW    'dup shares position', ax, cf
        mov     cx, 12
        mov     ah, 0x46
        int     0x21
        SHOW    'dup2', cf
        mov     bx, 12
        DOS     0x3E00
        SHOW    'close dup2', cf
        mov     cx, 50
        mov     ah, 0x46
        mov     bx, [handle]
        int     0x21
        SHOW    'dup2 too high', ax, cf
        OPEN    'open frag', '\SUB\FRAG.DAT'
        mov     bx, ax
        mov     cx, 60000
        mov     dx, 0
        push    ds
        mov     ax, 0x4000
        mov     ds, ax
        DOS     0x3F00
        push    ds
        pop     es
        pop     ds
        pushf
        push    ax
        call    checksum_es
        pop     ax
        popf
        SHOW    'read 60000', ax, di, cf
        push    ds
        pop     es
        DOS     0x3E00
        SHOW    'close', cf
        DOS     0x3E00
        SHOW    'close again', ax, cf
        ; run out of handles, then close them again
        xor     cx, cx
.many:  mov     ax, 0x3D00
        mov     dx, f_big
        int     0x21
        jc      .full
        inc     cx
        cmp     cx, 30
        jb      .many
.full:  SHOW    'handles used up', ax, cx
        mov     bx, 7
.fewer: mov     ah, 0x3E
        int     0x21
        inc     bx
        cmp     bx, 20
        jb      .fewer

        ; ---- attributes
        PATHCALL 'attr file', 0x4300, 'BIG.DAT'
        SHOW    '  is', cx
        PATHCALL 'attr ro', 0x4300, 'SUB\RO.DAT'
        SHOW    '  is', cx
        PATHCALL 'attr dir', 0x4300, 'SUB'
        SHOW    '  is', cx
        PATHCALL 'attr missing', 0x4300, 'X'
        PATHCALL 'attr bad', 0x4305, 'BIG.DAT'

        ; ---- searching
        mov     ah, 0x1A
        mov     dx, dta
        int     0x21
        mov     cx, 0x10
        mov     dx, p_all
        call    find
        mov     cx, 0
        mov     dx, p_all
        call    find
        mov     cx, 0
        mov     dx, p_some
        call    find
        mov     cx, 0
        mov     dx, p_none
        call    find
        mov     cx, 0
        mov     dx, p_nodir
        call    find
        mov     cx, 0x10
        mov     dx, p_dir
        call    find
        mov     cx, 8
        mov     dx, p_rootall
        call    find
        PATHCALL 'find device', 0x4E00, 'CON'
        mov     cx, 0x10
        mov     dx, p_root
        call    find

        ; ---- directories
        PATHCALL 'chdir missing', 0x3B00, 'NOPE'
        PATHCALL 'chdir file', 0x3B00, 'BIG.DAT'
        PATHCALL 'chdir above root', 0x3B00, '..'
        PATHCALL 'chdir sub\deep', 0x3B00, 'sub\deep'
        call    cwd
        OPEN    'open relative', '..\RO.DAT'
        mov     bx, ax
        DOS     0x3E00
        TRUENAME 'x.y'
        TRUENAME '..\x.y'
        TRUENAME 'a:x'
        TRUENAME '/one/two\three.four'
        TRUENAME 'longfilename.text'
        TRUENAME '*.*'
        TRUENAME 'ab*.c*'
        TRUENAME 'dot.'
        TRUENAME '.'
        TRUENAME '\'
        TRUENAME '..\..\..\x'
        PATHCALL 'chdir ..', 0x3B00, '..'
        call    cwd
        PATHCALL 'chdir root', 0x3B00, 'a:\'
        call    cwd
        mov     dl, 'Q' - '@'
        mov     si, buf
        DOS     0x4700
        SHOW    'cwd bad drive', ax, cf

        ; ---- memory
        mov     bx, 0xFFFF
        DOS     0x4800
        SHOW    'alloc all', ax, cf
        mov     bx, 0x100
        DOS     0x4800
        SHOW    'alloc', cf
        mov     [seg1], ax
        mov     es, ax
        mov     bx, 0x100
        DOS     0x4800
        SHOW    'alloc', cf
        mov     [seg2], ax
        sub     ax, [seg1]
        SHOW    'distance', ax
        mov     bx, 0x200
        DOS     0x4A00                  ; ES = first: no room to grow
        SHOW    'grow', ax, bx, cf
        mov     bx, 0x40
        DOS     0x4A00
        SHOW    'shrink', cf
        mov     bx, 0x200
        DOS     0x4A00
        SHOW    'grow again', ax, bx, cf
        mov     ax, es
        dec     ax
        mov     es, ax
        mov     ax, [es:3]
        SHOW    'size after failing', ax
        mov     es, [seg1]
        DOS     0x4900
        SHOW    'free', cf
        mov     bx, 0x20
        DOS     0x5801
        SHOW    'bad strategy', cf
        mov     bx, 2
        DOS     0x5801
        mov     bx, 0x10
        DOS     0x4800
        SHOW    'last fit', cf
        mov     es, ax
        cmp     ax, [seg2]
        mov     ax, 0
        adc     ax, 0
        SHOW    '  is low', ax
        DOS     0x4900
        mov     bx, 1
        DOS     0x5801
        mov     bx, 0x10
        DOS     0x4800
        mov     es, ax
        sub     ax, [seg1]
        SHOW    'best fit', ax
        DOS     0x4900
        mov     bx, 0
        DOS     0x5801
        mov     es, [seg2]
        DOS     0x4900
        SHOW    'free', cf
        mov     ax, cs
        inc     ax
        mov     es, ax
        DOS     0x4900
        SHOW    'free nonsense', ax, cf
        push    ds
        pop     es

        ; ---- file names for FCBs
        PARSE   0, 'file.ext rest'
        PARSE   0, '  a:name'
        PARSE   1, ';  x*.?y,z'
        PARSE   0, 'longfilename.text'
        PARSE   0, 'q:x'
        PARSE   14, 'A'
        PARSE   14, ''
        PARSE   0, ''
        PARSE   0, '.ext'
        PARSE   0, 'a/b'

        ; ---- date and time
        mov     si, dates
.date:  lodsw
        or      ax, ax
        jz      .dated
        mov     cx, ax
        lodsw
        mov     dx, ax
        mov     ah, 0x2B
        int     0x21
        SHOW    'set date', al, cx, dx
        mov     ah, 0x2A
        int     0x21
        SHOW    '  get', al, cx, dx
        jmp     .date
.dated: mov     si, clocks
.time:  lodsw
        cmp     ax, -1
        je      .timed
        mov     cx, ax
        lodsw
        mov     dx, ax
        mov     ah, 0x2D
        int     0x21
        SHOW    'set time', al
        mov     ah, 0x2C
        int     0x21
        ; MS-DOS loses up to a second here, LionsDOS does not
        SHOW    '  get', cx
        jmp     .time
.timed:
        ; ---- disks
        mov     dl, 0
        mov     ah, 0x36
        int     0x21
        SHOW    'space', ax, cx, dx
        mov     dl, 17
        mov     ah, 0x36
        int     0x21
        SHOW    'space bad drive', ax
        mov     bx, 0
        mov     si, maps                ; which name the floppy drive has
.map:   lodsw
        or      ax, ax
        jz      .mapped
        mov     bl, ah
        mov     ah, 0x44
        push    si
        int     0x21
        pop     si
        push    ds
        xor     dx, dx
        mov     ds, dx
        mov     dl, [0x504]
        pop     ds
        SHOW    'drive map', ax, bx, cf, dx
        jmp     .map
.mapped:
        xor     bx, bx
        DOS     0x4408
        SHOW    'removable', ax, cf
        mov     dl, 1
        mov     ah, 0x32
        int     0x21
        LOG     'dpb'
        mov     cx, 9
        mov     si, bx
        push    ax
.dpb:   mov     ax, [si]
        LOG     ' '
        call    log_hex
        inc     si
        inc     si
        loop    .dpb
        pop     ax
        push    cs
        pop     ds
        call    log_nl
        mov     al, 0
        mov     cx, 1
        mov     dx, 0
        mov     bx, buf
        int     0x25
        pop     ax
        SHOW    'abs read', cf
        mov     ax, [buf + 510]
        SHOW    '  signature', ax

        ; ---- programs
        push    ds
        pop     es
        mov     [parm + 4], ds
        mov     [parm + 8], ds
        mov     [parm + 12], ds
        mov     ax, ds                  ; MS-DOS gives its shell none
        mov     bx, env
        mov     cl, 4
        shr     bx, cl
        add     ax, bx
        mov     [parm], ax
        mov     dx, f_missing
        mov     bx, parm
        DOS     0x4B00
        SHOW    'exec missing', ax, cf
        mov     dx, f_empty
        mov     bx, parm
        DOS     0x4B00
        SHOW    'exec empty', ax, cf
        push    cs
        pop     ds
        mov     dx, f_child
        mov     bx, parm
        DOS     0x4B00
        SHOW    'exec', cf
        push    cs
        pop     ds
        DOS     0x4D00
        SHOW    'exit code', ax, cf
        DOS     0x4D00
        SHOW    'exit code again', ax
        mov     dx, f_child2
        mov     bx, parm
        DOS     0x4B00
        SHOW    'exec by another path', cf
        mov     dx, f_comexe            ; a COM file called .EXE
        mov     bx, parm
        DOS     0x4B00
        SHOW    'exec com named exe', cf
        DOS     0x4D00
        SHOW    'exit code', ax
        mov     ax, ds
        add     ax, 0x1800
        mov     [ovl], ax
        mov     [ovl + 2], ax
        mov     dx, f_child
        mov     bx, ovl
        DOS     0x4B03
        SHOW    'overlay', cf
        mov     es, [ovl]
        mov     ax, [es:0]
        SHOW    '  code', ax
        push    ds
        pop     es
        mov     bx, 5
        DOS     0x4400
        SHOW    'handle survived', dx, cf
        DOS     0x4DFF

        ; ---- console, compared as a screen
        mov     dx, m_text
        mov     ah, 9
        int     0x21
        SHOW    'puts', al
        mov     dl, 'x'
        mov     ah, 2
        int     0x21
        SHOW    'putch', al
        mov     bx, 1
        mov     cx, 9
        mov     dx, m_raw
        DOS     0x4000
        SHOW    'write con', ax, cf
        mov     ah, 0x0B
        int     0x21
        SHOW    'key waiting', al
        mov     ah, 6
        mov     dl, 0xFF
        int     0x21
        mov     ah, 0
        SHOW    'no key', ax
        LOG     'INPUT', 10
        mov     ah, 0x0A
        mov     dx, line
        int     0x21
        LOG     'line '
        mov     ax, [line]
        call    log_hex
        mov     byte [line + 12], 0
        mov     si, line + 2
        call    log_str
        call    log_nl
        mov     bx, 0
        mov     cx, 4
        mov     dx, buf
        DOS     0x3F00
        SHOW    'read con', ax, cf
        mov     cx, 50
        mov     bx, 0
        mov     dx, buf
        DOS     0x3F00
        SHOW    'read con rest', ax, cf
        mov     ax, [buf]
        SHOW    '  text', ax
        mov     ah, 1
        int     0x21
        mov     ah, 0
        SHOW    'getche', ax
        mov     ah, 8
        int     0x21
        mov     ah, 0
        SHOW    'getch', ax
        mov     ah, 8
        int     0x21
        mov     ah, 0
        SHOW    '  scan code', ax

        ; ---- AH=55h: a copy of the current PSP (Windows 3.0 reads its
        ; tasks' environment through such), with the fields of a new one
        mov     bx, 0x20
        mov     ah, 0x48
        int     0x21
        SHOW    'alloc for psp', cf
        mov     [childseg], ax
        mov     dx, ax
        mov     si, ax
        add     si, 0x20
        mov     ah, 0x55
        int     0x21
        mov     ah, 0x51
        int     0x21
        sub     bx, [childseg]
        SHOW    '55 current', bx
        mov     bx, cs
        mov     ah, 0x50
        int     0x21
        mov     es, [childseg]
        mov     ax, [es:0x2C]
        sub     ax, [0x2C]
        mov     bx, [es:0x16]
        mov     cx, cs
        sub     bx, cx
        mov     cx, [es:0x02]
        sub     cx, [childseg]
        SHOW    '55 env parent top', ax, bx, cx
        mov     ax, [es:0x5C]
        sub     ax, [0x5C]
        mov     bx, [es:0x80]
        sub     bx, [0x80]
        mov     cx, [es:0x32]
        mov     dx, [es:0x34]
        SHOW    '55 fcb tail jft', ax, bx, cx, dx
        mov     ax, [es:0x36]
        mov     bx, es
        sub     ax, bx
        mov     bx, [es:0x38]
        mov     cx, [es:0x40]
        mov     dx, [es:0x50]
        SHOW    '55 jftseg prev version int21', ax, bx, cx, dx
        mov     bx, es                  ; its handles hold references:
        mov     ah, 0x50                ; close them through it
        int     0x21
        xor     bx, bx
.close: mov     ah, 0x3E
        int     0x21
        inc     bx
        cmp     bx, 20
        jb      .close
        mov     bx, cs
        mov     ah, 0x50
        int     0x21
        mov     es, [childseg]
        mov     ah, 0x49
        int     0x21
        SHOW    'free psp', cf

        ; ---- INT 2Fh AH=13h: DOS's INT 13h handler and the one for a
        ; reboot, set (the old ones come back) and set back
        push    ds
        mov     ax, 0x1234
        mov     ds, ax
        mov     dx, 0x5678
        mov     ax, 0x9ABC
        mov     es, ax
        mov     bx, 0xDEF0
        mov     ah, 0x13
        int     0x2F
        mov     ah, 0x13
        int     0x2F
        mov     ax, ds
        mov     cx, es
        pop     ds
        SHOW    '2f 13', ax, dx, cx, bx

        ; ---- the file tables: the first in DOS's segment, the last in
        ; one of its own (Windows 3.0's WIN386 counts on it)
        mov     ah, 0x52
        int     0x21
        mov     dx, es
        les     di, [es:bx + 4]
        mov     ax, es
        sub     ax, dx
        les     di, [es:di]
        mov     bx, es
        sub     bx, dx
        neg     bx
        sbb     bx, bx
        neg     bx
        mov     cx, [es:di]
        SHOW    'sft chain', ax, bx, cx

        ; ---- the FCB table: entries, the first one free (Windows 3.11's
        ; WIN386 loops forever over a table of none)
        mov     ah, 0x52
        int     0x21
        les     di, [es:bx + 0x1A]
        mov     ax, [es:di + 4]
        neg     ax
        sbb     ax, ax
        neg     ax
        mov     bx, [es:di + 6]
        SHOW    'fcb table', ax, bx

        ; ---- INT 2Fh AX=0803h: the drive data table list, as SMARTDRV
        ; asks for it (DS:DI = 0 in): entries, the first and the last one's
        ; BIOS drive (low) and drive (high)
        push    ds
        xor     di, di
        mov     ds, di
        mov     ax, 0x0803
        int     0x2F
        mov     ax, ds
        pop     ds
        mov     es, ax
        xor     cx, cx
        mov     bx, cx
        mov     dx, cx
        or      ax, di
        jz      .dtend
        mov     bx, [es:di + 4]
.dtnext:
        inc     cx
        mov     dx, [es:di + 4]
        cmp     word [es:di], 0xFFFF
        je      .dtend
        les     di, [es:di]
        cmp     cx, 30
        jb      .dtnext
.dtend: SHOW    'drive table', cx, bx, dx
        LOG     'END', 10
        mov     dx, m_end
        mov     ah, 9
        int     0x21
.halt:  hlt
        jmp     .halt

; ---- helpers
checksum:
        push    ds
        pop     es
        push    ax
        push    cx
        push    si
        mov     cx, ax
        mov     si, dx
        call    sum
        pop     si
        pop     cx
        pop     ax
        push    cs
        pop     es
        ret
checksum_es:
        mov     cx, ax
        xor     si, si
sum:    xor     di, di                  ; DI = checksum of CX bytes at ES:SI
        jcxz    .done
.next:  mov     al, [es:si]
        xor     ah, ah
        rol     di, 1
        add     di, ax
        inc     si
        loop    .next
.done:  ret

find:   mov     si, dx
        LOG     'find '
        call    log_str
        mov     ah, 0x4E
        int     0x21
        SHOW    '', ax, cf
        jc      .end
.more:  LOG     '  '
        mov     si, dta + 30
        call    log_str
        LOG     ' '
        mov     al, [dta + 21]
        xor     ah, ah
        call    log_hex
        LOG     ' '
        mov     ax, [dta + 26]
        call    log_hex
        call    log_nl
        mov     ah, 0x4F
        int     0x21
        jnc     .more
        SHOW    'find next', ax
.end:   ret

cwd:    mov     dl, 0
        mov     si, buf
        DOS     0x4700
        SHOW    'cwd', cf
        LOG     '  '
        mov     si, buf
        call    log_str
        call    log_nl
        ret

truename:
        LOG     'truename '
        call    log_str
        mov     di, buf
        mov     byte [buf], 0
        DOS     0x6000
        SHOW    '', cf
        jc      .ret
        LOG     '  '
        mov     si, buf
        call    log_str
        call    log_nl
.ret:   ret

parse:  LOG     'parse '
        call    log_str
        push    ax
        mov     di, buf
        mov     al, '#'
        mov     cx, 16
        rep     stosb
        mov     byte [buf + 12], 0
        mov     di, buf
        pop     ax
        push    si
        mov     ah, 0x29
        int     0x21
        pop     bx
        sub     si, bx
        SHOW    '', al, si
        LOG     '  '
        mov     al, [buf]
        call    log_hex
        mov     si, buf + 1
        call    log_str
        call    log_nl
        ret

        log_code

handle: dw      0
seg1:   dw      0
seg2:   dw      0
chunks: dw      1, 511, 512, 513, 1024, 1500, 4000, 6000, 3, 0
seeks:  dw      0, 0, 0, 1, 0, 1, 0xFFF0, 0xFFFF, 2, 30000, 0, 0
        dw      0x1234, 1, 0, 100, 0, 2, 5, 0, 0xFFFF
        dw      -1
dates:  dw      1980, 0x0101, 1999, 0x0C1F, 2000, 0x021D, 2000, 0x0301
        dw      1987, 0x0704, 2099, 0x0C1F, 1992, 0x021E, 1993, 0x021D
        dw      1979, 0x0101, 1990, 0x0D01, 1991, 0x0409, 0
clocks: dw      0x0000, 0x0000, 0x0C22, 0x3800, 0x173B, 0x0100
        dw      0x1800, 0x0000, 0x0A1E, 0x0F32, -1
f_big:  db      'BIG.DAT', 0
; ---- country tables: AH=65h, 66h
%macro NLSTAB 2                         ; label, AL
        mov     di, buf
        mov     cx, 5
        mov     bx, 0xFFFF
        mov     dx, bx
        mov     ax, 0x6500 + %2
        int     0x21
        mov     al, [buf]
        SHOW    %1, al, cx, cf
        call    tabsum
        SHOW    '  table', ax, bx, dx
%endmacro
nls:    mov     di, buf
        mov     cx, 64
        mov     bx, 0xFFFF
        mov     dx, bx
        DOS     0x6501
        SHOW    'ext info', cx, cf
        mov     ax, [buf]
        mov     bx, [buf + 3]
        mov     dx, [buf + 5]
        mov     si, [buf + 7]
        SHOW    '  head', ax, bx, dx, si
        mov     di, buf
        mov     cx, 64
        mov     bx, 437
        mov     dx, 1
        DOS     0x6501
        SHOW    'ext info 437', cx, cf
        NLSTAB  'upper', 2
        NLSTAB  'file upper', 4
        NLSTAB  'terminators', 5
        NLSTAB  'collate', 6
        NLSTAB  'dbcs', 7
        mov     di, buf
        mov     cx, 5
        mov     bx, 0xFFFF
        mov     dx, bx
        DOS     0x6503
        SHOW    'nls 3', ax, cf
        mov     di, buf
        mov     cx, 5
        mov     bx, 850
        mov     dx, 0xFFFF
        DOS     0x6502
        SHOW    'nls cp 850', ax, cf
        mov     dl, 'a'
        DOS     0x6520
        SHOW    'upper a', dx, cf
        mov     dl, 0x84
        DOS     0x6520
        SHOW    'upper 84', dx, cf
        mov     dx, nlsstr
        mov     cx, 4
        DOS     0x6521
        mov     ax, [nlsstr]
        mov     bx, [nlsstr + 2]
        mov     dx, [nlsstr + 4]
        SHOW    'upper string', ax, bx, dx, cf
        mov     dx, nlsstr + 4
        DOS     0x6522
        mov     ax, [nlsstr + 4]
        mov     bx, [nlsstr + 6]
        SHOW    'upper asciiz', ax, bx, cf
        mov     dl, 'y'
        DOS     0x6523
        SHOW    'yes', ax, cf
        mov     dl, 'N'
        DOS     0x6523
        SHOW    'no', ax, cf
        mov     dl, 'x'
        DOS     0x6523
        SHOW    'neither', ax, cf
        DOS     0x6601
        SHOW    'code page', bx, dx, cf
        mov     bx, 437
        DOS     0x6602
        SHOW    'set 437', cf
        mov     bx, 850
        DOS     0x6602
        SHOW    'set 850', ax, cf
        ret
; The table buf points to: AX its size, BX and DX sums of its bytes
tabsum: push    ds
        lds     si, [buf + 1]
        lodsw
        push    ax
        mov     cx, ax
        xor     bx, bx
        xor     dx, dx
        jcxz    .done
.byte:  lodsb
        xor     ah, ah
        add     bx, ax
        add     dx, bx
        loop    .byte
.done:  pop     ax
        pop     ds
        ret
nlsstr: db      'ab', 0x84, 'z', 'q', 0x94, 'x', 0

f_ro:   db      'SUB\RO.DAT', 0
f_child: db     'CHILD.EXE', 0
f_child2: db    '\sub\..\child.exe', 0
f_comexe: db    '\SUB\SMALL.EXE', 0
f_missing: db   'NOPE.EXE', 0
maps:   dw      0x020E, 0x020F, 0x010E, 0x000E, 0x010F, 0x000E, 0x030E, 0x090E, 0
f_empty: db     '\SUB\FEMPTY', 0
p_all:  db      'SUB\*.*', 0
p_some: db      '\SUB\F*.?A?', 0
p_none: db      'SUB\Q*.*', 0
p_nodir: db     'NOPE\*.*', 0
p_dir:  db      'SUB', 0
p_rootall: db   '\*.*', 0
p_root: db      '\', 0
tail:   db      7, ' /a b c', 13
fcb1:   db      1, 'FIRST   FCB', 0, 0, 0, 0
fcb2:   db      0, 'SECOND  FCB', 0, 0, 0, 0
parm:   dw      0, tail, 0, fcb1, 0, fcb2, 0
ovl:    dw      0, 0
m_text: db      'Tabs:', 9, 'a', 9, 'bc', 9, 'def', 8, 'X', 13, 10, '$'
m_raw:  db      'raw', 9, 'y', 13, 10, 'z', 13
m_end:  db      13, 10, 'TEST END$'
childseg: dw     0
line:   db      11, 0
        times   12 db 0
        align   16, db 0
env:    db      'PATH=A:\', 0, 'X=1', 0, 0
dta:    times   64 db 0
buf:    times   6100 db 0
        times   512 db 0
stack_top:
