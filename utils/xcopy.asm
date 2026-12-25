; SPDX-License-Identifier: GPL-3.0-only
; XCOPY: copy files and directory trees.
;
;   XCOPY source [target] [/A | /M] [/D:date] [/P] [/S [/E]] [/V] [/W]
;
;   /A  only files with the archive bit     /M  the same, and clear it
;   /D:date  only files of that day or later
;   /P  ask for each file    /W  wait for a key first    /V  verify
;   /S  subdirectories too, but not empty ones; /E  empty ones as well
;
; As MS-DOS 5's XCOPY: a target that is not an existing directory (and does
; not end in \) is asked about, file or directory; hidden and system files
; are left out; copies get the archive bit and keep their date and time.
; Errorlevel 0, 1 when no file was found, 4 when it cannot start or stops.
        cpu     8086
        org     0x100

O_A     equ     1
O_M     equ     2
O_P     equ     4
O_S     equ     8
O_E     equ     16
O_V     equ     32
O_W     equ     64
O_D     equ     128

D_DIR   equ     0                       ; the target: a directory
D_FILE  equ     1                       ;   one file
D_WILD  equ     2                       ;   names like *.BAK
DEPTH   equ     32
OUTSIZE equ     256

        %include "help.inc"
start:
        helpopt 'XCOPY', ' source [target] [/A | /M] [/D:date] [/P] [/S [/E]] [/V] [/W]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     word [outp], outbuf
        mov     ah, 0x54                ; as it was, for every way out
        int     0x21
        mov     [verify], al
        call    bufinit
        mov     si, m_memory
        jc      die
        call    parse
        mov     al, [opts]
        and     al, O_S | O_E
        cmp     al, O_E
        jne     .src
        mov     si, m_eswitch           ; /E without /S
        call    errmsg
        mov     al, 1
        jmp     exital
.src:   cmp     byte [name1], 0
        mov     si, m_params
        je      die
        mov     si, name1
        call    drive
        mov     si, name2
        call    drive
        call    source
        call    target
        test    byte [opts], O_S        ; into itself? (a directory, or
        jz      .wait                   ; names like *.BAK in one)
        cmp     byte [dmode], D_FILE
        je      .wait
        call    cyclic
.wait:  test    byte [opts], O_W
        jz      .verify
        mov     si, m_wait
        call    puts
        call    flush
        mov     ah, 8
        int     0x21
        call    putc
        call    nl
.verify:
        test    byte [opts], O_V
        jz      .walk
        mov     ax, 0x2E01
        int     0x21
.walk:  call    scan
        call    walk
        cmp     word [found], 0
        jne     done
        mov     si, m_notfound          ; File not found - ????????.TXT
        call    puts
        mov     si, pattern
        mov     di, fcb1
        mov     ax, 0x2901
        int     0x21
        mov     si, fcb1 + 1
        mov     cx, 8
        call    .part
        mov     si, fcb1 + 9
        cmp     byte [si], ' '
        je      .nl
        mov     al, '.'
        call    putc
        mov     cl, 3
        call    .part
.nl:    call    nl
        mov     byte [level], 1
        jmp     short done
.part:  lodsb
        cmp     al, ' '
        je      .ret
        call    putc
        loop    .part
.ret:   ret

; "Access denied" and the like: the message SI to standard error, the
; count, errorlevel 4
die:    call    errmsg
stop:   mov     byte [level], 4
done:   mov     ax, [copied]            ;         1 File(s) copied
        xor     dx, dx
        mov     bx, 10
        mov     word [numpad], 0x2009
        call    number
        mov     si, m_copied
        call    puts
        call    nl
        mov     ah, 0x2E                ; verify as it was
        mov     al, [verify]
        int     0x21
        mov     al, [level]
exital: push    ax
        call    flush
        pop     ax
        mov     ah, 0x4C
        int     0x21

; The message SI, ends with 0, and a new line to standard error
errmsg: call    flush
errpart:
        call    puts
        call    nl
        mov     dx, outbuf              ; (what puts left in the buffer)
        mov     cx, [outp]
        sub     cx, dx
        mov     bx, 2
        mov     ah, 0x40
        int     0x21
        mov     word [outp], outbuf
        ret

; ---- the command line ------------------------------------------------------

parse:  mov     si, 0x81
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 13
        mov     byte [first], 1
.next:  mov     bx, si                  ; (with the blanks before it)
        call    skip
        cmp     al, 13
        je      .ret
        cmp     al, '/'
        je      .switch
        mov     di, name1               ; a name: the first free place
        cmp     byte [di], 0
        je      .name
        mov     di, name2
        cmp     byte [di], 0
        mov     si, m_params
        jne     die
        mov     si, bx
        call    skip
.name:  lodsb
        call    upper
        stosb
        call    ends
        jne     .name
        mov     byte [di], 0
        mov     byte [first], 0
        jmp     .next
.switch:
        mov     dx, si                  ; what to show of it
        cmp     byte [first], 0
        je      .shown
        mov     dx, bx
.shown: mov     byte [first], 0
        mov     di, si                  ; DI: its end
.end:   inc     di
        mov     al, [di]
        call    ends.al
        jne     .end
        mov     cx, di
        sub     cx, si
        mov     al, [si + 1]
        call    upper
        cmp     al, 'D'
        jne     .letter
        cmp     byte [si + 2], ':'
        jne     .dalone
        lea     di, [si + 3]            ; a date's own "/": its end is the
        xor     cx, cx                  ; blank or a third separator
.dend:  mov     al, [di]
        cmp     al, '/'
        je      .dsep
        cmp     al, '-'
        je      .dsep
        cmp     al, '.'
        je      .dsep
        call    ends.al
        je      .dset
        jmp     short .dnext
.dsep:  inc     cx
        cmp     cx, 3
        je      .dset
.dnext: inc     di
        jmp     .dend
.dset:  push    si
        add     si, 3
        call    date
        pop     si
        jnc     .date
        cmp     al, 1                   ; not a date at all
        jne     .baddate
        mov     dx, si
        mov     si, m_param
        jmp     short .show
.baddate:
        mov     si, m_date
        jmp     die
.date:  mov     [since], ax
        mov     al, O_D
        jmp     short .flag
.letter:
        cmp     cx, 2
        jne     .bad
        push    di
        mov     di, letters
        mov     cx, 7
        repne   scasb
        mov     al, [di + 6]
        pop     di
        jne     .bad
.flag:  or      [opts], al
        mov     si, di
        jmp     .next
.dalone:
        cmp     cx, 2                   ; /D alone
        mov     si, m_params
        je      die
.bad:   mov     si, m_switch
.show:  call    flush                   ; "message - " and DX up to DI
        mov     byte [di], 0
        call    puts
        mov     si, dx
        call    errpart
        jmp     stop
.ret:   ret

; ZF if [SI] ends an item: a blank, "/" or the end
ends:   mov     al, [si]
.al:    cmp     al, ' '
        je      .ret
        cmp     al, 9
        je      .ret
        cmp     al, '/'
        je      .ret
        cmp     al, 13
.ret:   ret

; The date at SI up to DI, as m-d-y: AX as DOS has dates; CF if wrong, AL
; 1 if it does not even begin with a digit
date:   call    .number
        mov     al, 1
        jc      .ret
        push    bx                      ; month
        call    .sep
        call    .number
        push    bx                      ; day
        jc      .bad2
        call    .sep
        call    .number
        jc      .bad2
        cmp     si, di
        jne     .bad2
        cmp     bx, 100                 ; year
        jae     .full
        add     bx, 1900
.full:  sub     bx, 1980
        cmp     bx, 2100 - 1980
        jae     .bad2
        mov     cl, 9
        shl     bx, cl
        pop     ax                      ; day
        dec     ax
        cmp     ax, 31
        jae     .bad1
        inc     ax
        or      bx, ax
        pop     ax                      ; month
        dec     ax
        cmp     ax, 12
        jae     .bad
        inc     ax
        mov     cl, 5
        shl     ax, cl
        or      ax, bx
        clc
        ret
.bad2:  pop     ax
.bad1:  pop     ax
.bad:   mov     al, 2
        stc
.ret:   ret
.sep:   cmp     si, di
        je      .nosep
        lodsb
        cmp     al, '-'
        je      .ret
        cmp     al, '/'
        je      .ret
        cmp     al, '.'
        je      .ret
.nosep: mov     si, di                  ; (then no number follows)
        ret
.number:                                ; BX; CF if no digit
        xor     bx, bx
        mov     cx, si
.digit: cmp     si, di
        je      .got
        mov     al, [si]
        sub     al, '0'
        cmp     al, 9
        ja      .got
        cbw
        xchg    ax, bx
        mov     dx, 10
        mul     dx
        add     bx, ax
        inc     si
        jmp     .digit
.got:   cmp     cx, si
        cmc
        ret

; A drive at the start of the name SI that does not exist: stop
drive:  cmp     byte [si + 1], ':'
        jne     .ret
        mov     bl, [si]
        sub     bl, 'A' - 1
        mov     ax, 0x4409
        int     0x21
        jnc     .ret
        cmp     ax, 15
        mov     si, m_drive
        je      die
.ret:   ret

; ---- source and target -----------------------------------------------------

; spath: where the files are (as typed, ends with \ or : or is empty);
; pattern: which
source: mov     si, name1
        call    wild
        je      .split
        call    root
        je      .dir
        call    last                    ; a \ at the end: not a directory
        cmp     al, '\'
        mov     si, m_path
        je      die
        mov     si, name1
        call    isdir
        jne     .split
.dir:   mov     si, name1               ; a directory: all in it
        mov     di, spath
        call    dirpath
        mov     si, m_all
        mov     di, pattern
        jmp     copysz
.split: mov     si, name1
        call    filepart
        push    si
        mov     cx, si
        sub     cx, name1
        mov     si, name1
        mov     di, spath
        rep     movsb
        mov     byte [di], 0
        pop     si
        mov     di, pattern
        jmp     copysz

; ZF if the name at SI is X: or \ or X:\ (no need to look)
root:   push    si
        cmp     byte [si + 1], ':'
        jne     .slash
        inc     si
        inc     si
        cmp     byte [si], 0
        je      .ret
.slash: cmp     word [si], '\'
.ret:   pop     si
        ret

; AL: the last character of the name at SI
last:   xor     al, al
.char:  mov     ah, al
        lodsb
        or      al, al
        jnz     .char
        mov     al, ah
        ret

; The name SI to DI as a directory to put names after: a \ added unless
; it is empty or ends in \ or :
dirpath:
        push    di
        call    copysz
        dec     di
        pop     bx
        cmp     di, bx
        je      .ret
        mov     al, [di - 1]
        cmp     al, '\'
        je      .ret
        cmp     al, ':'
        je      .ret
        mov     ax, '\'
        stosw
.ret:   ret

; dmode, and dpath (a directory) or name2 (a file, or names like *.BAK)
target: mov     si, name2
        mov     di, dpath
        mov     byte [di], 0
        cmp     byte [si], 0
        je      .ret                    ; none: here
        call    wild
        jne     .one
        mov     byte [dmode], D_WILD
        call    filepart
        mov     cx, si
        sub     cx, name2
        mov     si, name2
        rep     movsb
        mov     byte [di], 0
.ret:   ret
.one:   call    root
        je      .dir
        call    last
        cmp     al, '\'
        je      .dir
        mov     si, name2
        call    isdir
        je      .dir
.ask:   mov     si, m_does              ; Does X specify ...?
        call    puts
        mov     si, name2
        call    filepart
        call    puts
        mov     si, m_fd
        call    puts
        call    flush
        mov     ah, 8
        int     0x21
        mov     ah, al
        call    putc
        call    nl
        mov     al, ah
        and     al, 0xDF
        cmp     al, 'D'
        je      .dir
        cmp     al, 'F'
        jne     .ask
        mov     byte [dmode], D_FILE
        ret
.dir:   mov     si, name2
        mov     di, dpath
        jmp     dirpath

; Stop if the target directory is in the source directory
cyclic: mov     si, spath
        mov     di, true1
        call    truename
        mov     si, dpath
        mov     di, true2
        call    truename
        mov     si, true1
        mov     di, true2
.char:  lodsb
        or      al, al
        jz      .end
        scasb
        je      .char
        ret
.end:   cmp     byte [si - 2], '\'      ; (a root: C:\)
        je      .cyclic
        mov     al, [di]
        or      al, al
        jz      .cyclic
        cmp     al, '\'
        jne     .ret
.cyclic:
        mov     si, m_cyclic
        jmp     die
.ret:   ret

; The full name of directory SI (as in spath) at DI
truename:
        push    di
        mov     di, tmp
        call    copysz
        dec     di
        cmp     di, tmp + 1
        jb      .dot
        cmp     byte [di - 1], ':'
        je      .dot
        cmp     byte [di - 1], '\'
        jne     .name
        cmp     di, tmp + 1             ; \ alone, or X:\ (root)
        je      .name
        cmp     byte [di - 2], ':'
        je      .name
        dec     di                      ; DIR\: DIR
        mov     byte [di], 0
        jmp     short .name
.dot:   mov     ax, '.'
        stosw
.name:  pop     di
        mov     si, tmp
        mov     ah, 0x60
        int     0x21
        ret

; ZF if the name at SI is a directory. Changes the DTA
isdir:  mov     dx, dtatmp
        mov     ah, 0x1A
        int     0x21
        mov     dx, si
        mov     cx, 0x16
        mov     ah, 0x4E
        int     0x21
        jc      .no
        test    byte [dtatmp + 0x15], 0x10
        jz      .no
        cmp     al, al
        ret
.no:    or      sp, sp
        ret

; ---- copying ---------------------------------------------------------------

; The files of spath matching pattern, and with /S those of the
; directories in it; level: how deep
walk:   mov     word [made], 0
        test    byte [opts], O_E        ; /E: the directory, even empty
        jz      .files
        call    ensure
.files: call    setdta
        mov     si, spath               ; spath and the pattern
        call    pathend
        push    di
        mov     si, pattern
        call    copysz
        mov     dx, spath
        xor     cx, cx
        mov     ah, 0x4E
        int     0x21
        pop     di
        mov     byte [di], 0
        jc      .dirs
.batch: mov     di, list                ; the names first, as MS-DOS's does:
.found: inc     word [found]            ; what it makes is not copied again
        cmp     byte [depth], 0         ; the target, once one is found
        jne     .filter
        push    di
        call    ensure
        pop     di
.filter:
        call    dta
        mov     al, [bx + 0x15]
        test    byte [opts], O_A | O_M
        jz      .date
        test    al, 0x20
        jz      .skip
.date:  test    byte [opts], O_D
        jz      .take
        mov     dx, [bx + 0x18]
        cmp     dx, [since]
        jb      .skip
.take:  lea     si, [bx + 0x1E]
        mov     cx, 13
        rep     movsb
        stosb
.skip:  push    di
        call    setdta
        mov     ah, 0x4F
        int     0x21
        pop     di
        sbb     ax, ax                  ; AX: -1 at the end
        cmp     di, LISTEND
        jae     .copy
        or      ax, ax
        jz      .found
.copy:  push    ax
        mov     si, list
.each:  cmp     si, di
        jae     .more
        push    di
        push    si
        call    one
        pop     si
        pop     di
        add     si, 14
        jmp     .each
.more:  pop     ax
        or      ax, ax
        jz      .batch
.dirs:  test    byte [opts], O_S
        jz      .ret
        cmp     byte [depth], DEPTH - 1
        jae     .ret
        call    setdta
        mov     si, spath               ; the directories in it
        call    pathend
        push    di
        mov     si, m_all
        call    copysz
        mov     dx, spath
        mov     cx, 0x10
        mov     ah, 0x4E
        int     0x21
        pop     di
        mov     byte [di], 0
        jc      .ret
.dir:   call    dta
        test    byte [bx + 0x15], 0x10
        jz      .next
        cmp     byte [bx + 0x1E], '.'
        je      .next
        mov     si, spath               ; spath and dpath one deeper
        call    pathend
        push    di
        lea     si, [bx + 0x1E]
        call    copysz
        mov     word [di - 1], '\'
        mov     si, dpath
        call    pathend
        push    di
        lea     si, [bx + 0x1E]
        call    copysz
        mov     word [di - 1], '\'
        inc     byte [depth]
        call    walk
        dec     byte [depth]
        pop     di
        mov     byte [di], 0
        pop     di
        mov     byte [di], 0
        mov     word [made], 1          ; (it was there, or made)
.next:  call    setdta
        mov     ah, 0x4F
        int     0x21
        jnc     .dir
.ret:   ret

; With /S, the directories below spath first: one past DOS's 64
; characters is the end, before anything is copied (MS-DOS's XCOPY reads
; the whole tree before it writes)
scan:   test    byte [opts], O_S
        jz      .ret
        mov     si, spath
        mov     di, true1
        call    truename
        jc      .ret
        mov     si, true1
        call    pathend
        sub     di, true1 + 2           ; (the drive not counted)
        cmp     di, 64
        ja      .long
        cmp     byte [depth], DEPTH - 1
        jae     .ret
        call    setdta
        mov     si, spath
        call    pathend
        push    di
        mov     si, m_all
        call    copysz
        mov     dx, spath
        mov     cx, 0x10
        mov     ah, 0x4E
        int     0x21
        pop     di
        mov     byte [di], 0
        jc      .ret
.dir:   call    dta
        test    byte [bx + 0x15], 0x10
        jz      .next
        cmp     byte [bx + 0x1E], '.'
        je      .next
        mov     si, spath
        call    pathend
        push    di
        lea     si, [bx + 0x1E]
        call    copysz
        mov     word [di - 1], '\'
        inc     byte [depth]
        call    scan
        dec     byte [depth]
        pop     di
        mov     byte [di], 0
.next:  call    setdta
        mov     ah, 0x4F
        int     0x21
        jnc     .dir
.ret:   ret
.long:  mov     si, m_reading           ; Reading source file(s)...
        call    puts                    ; B:\AAAAAAAA\...\HHHHHHHH
        call    nl                      ; Path not found
        mov     si, true1
        call    puts
        call    nl
        mov     si, m_nopath
        jmp     die

; BX: the DTA of this depth
dta:    mov     al, 43
        mul     byte [depth]
        add     ax, dtas
        xchg    ax, bx
        ret

setdta: call    dta
        mov     dx, bx
        mov     ah, 0x1A
        int     0x21
        ret

; DI: the end (the 0) of the name at SI
pathend:
        mov     di, si
        xor     al, al
        mov     cx, -1
        repne   scasb
        dec     di
        ret

; The file in the list at SI: its name, then its attributes
one:    mov     [cur], si
        push    si
        mov     si, spath               ; its name: in spath
        call    pathend
        pop     si
        push    di
        call    copysz
        call    ensure
        test    byte [opts], O_P
        jz      .read
.ask:   mov     si, spath               ; NAME (Y/N)?
        call    puts
        mov     si, m_yn
        call    puts
        call    flush
        mov     ah, 8
        int     0x21
        mov     ah, al
        call    putc
        call    nl
        mov     al, ah
        and     al, 0xDF
        cmp     al, 'N'
        je      .done
        cmp     al, 'Y'
        jne     .ask
        jmp     short .copy
.read:  cmp     byte [reading], 0
        jne     .name
        mov     byte [reading], 1
        mov     si, m_reading
        call    puts
        call    nl
.name:  mov     si, spath
        call    puts
        call    nl
.copy:  call    dest
        mov     si, spath               ; not onto itself
        mov     di, true1
        mov     ah, 0x60
        int     0x21
        mov     si, dfile
        mov     di, true2
        mov     ah, 0x60
        int     0x21
        mov     si, true1
        mov     di, true2
.same:  lodsb
        scasb
        jne     .differ
        or      al, al
        jnz     .same
        mov     si, m_itself
        call    errmsg
        jmp     done
.differ:
        mov     si, spath
        mov     di, dfile
        call    copyfile
        jnc     .copied
        mov     si, m_denied
        dec     ax
        jz      .stop
        mov     si, m_device
        dec     ax
        jz      .device
        mov     si, m_full
        dec     ax
        jz      .stop
        mov     si, m_denied
.stop:  jmp     die
.device:
        call    errmsg
        jmp     done
.copied:
        inc     word [copied]
        test    byte [opts], O_M        ; /M: the source's archive bit off
        jz      .done
        mov     bx, [cur]
        mov     cl, [bx + 13]
        and     cx, 0x07
        mov     dx, spath
        mov     ax, 0x4301
        int     0x21
.done:  pop     di
        mov     byte [di], 0
.ret:   ret

; dfile: where the file in the list goes
dest:   mov     si, [cur]
        mov     al, [dmode]
        cmp     al, D_FILE
        je      .file
        cmp     al, D_WILD
        je      .wild
        mov     di, dfile               ; dpath and its name
        push    si
        mov     si, dpath
        call    copysz
        dec     di
        pop     si
        jmp     copysz
.file:  mov     si, name2
        mov     di, dfile
        jmp     copysz
.wild:  mov     di, dta1 + 0x1E         ; its name in name2's pattern,
        call    copysz                  ; in dpath (its directory, and as
        call    fulltwo                 ; deep as the file: MS-DOS's keeps
        mov     si, full2               ; the tree)
        call    filepart
        push    si
        mov     si, dpath
        mov     di, dfile
        call    copysz
        dec     di
        pop     si
        jmp     copysz

; The target directory there, made as needed (once for each); stop if it
; cannot be made
ensure: cmp     byte [dmode], D_FILE   ; (names like *.BAK: in dpath)
        je      .file
        cmp     word [made], 0
        jne     .ret
        mov     word [made], 1
        mov     si, dpath
        jmp     short mkpath
.file:  cmp     word [made], 0
        jne     .ret
        mov     word [made], 1
        mov     si, name2               ; a file: the directories before it
        call    filepart
        mov     cx, si
        sub     cx, name2
        mov     si, name2
        mov     di, tmp2
        rep     movsb
        mov     byte [di], 0
        mov     si, tmp2
        jmp     short mkpath
.ret:   ret

; Make directory SI (as in dpath) and those it is in
mkpath: mov     di, tmp
        call    copysz
        dec     di
        cmp     di, tmp
        je      .ret                    ; here
        dec     di
        cmp     byte [di], ':'
        je      .ret                    ; X:
        cmp     byte [di], '\'
        jne     .name
        cmp     di, tmp                 ; \ or X:\ (root)
        je      .ret
        cmp     byte [di - 1], ':'
        je      .ret
        mov     byte [di], 0
.name:  mov     si, tmp
        call    isdir
        je      .ret
        mov     si, tmp + 1             ; each directory on the way
.part:  lodsb
        or      al, al
        jz      .last
        cmp     al, '\'
        jne     .part
        cmp     byte [si - 2], ':'
        je      .part
        mov     byte [si - 1], 0
        mov     dx, tmp
        mov     ah, 0x39
        int     0x21
        mov     byte [si - 1], '\'
        jmp     .part
.last:  mov     dx, tmp
        mov     ah, 0x39
        int     0x21
        mov     si, tmp
        call    isdir
        mov     si, m_mkdir
        jne     die
.ret:   ret

%include "pairs.inc"
%include "copy.inc"

letters:    db 'AMPSEVW'
            db O_A, O_M, O_P, O_S, O_E, O_V, O_W
m_all:      db '*.*', 0
m_nopath:   db 'Path not found', 0
m_reading:  db 'Reading source file(s)...', 0
m_copied:   db ' File(s) copied', 0
m_notfound: db 'File not found - ', 0
m_does:     db 'Does ', 0
m_fd:       db ' specify a file name', 13, 10
            db 'or directory name on the target', 13, 10
            db '(F = file, D = directory)?', 0
m_yn:       db ' (Y/N)?', 0
m_wait:     db 'Press any key to begin copying file(s)', 0
m_params:   db 'Invalid number of parameters', 0
m_switch:   db 'Invalid switch - ', 0
m_eswitch:  db 'Invalid switch', 13, 10, 0
m_param:    db 'Invalid parameter - ', 0
m_date:     db 'Invalid date', 0
m_drive:    db 'Invalid drive specification', 0
m_path:     db 'Invalid path', 0
m_cyclic:   db 'Cannot perform a cyclic copy', 0
m_itself:   db 'File cannot be copied onto itself', 0
m_denied:   db 'Access denied', 0
m_device:   db 'Cannot XCOPY to a reserved device', 0
m_full:     db 'Insufficient disk space', 0
m_mkdir:    db 'Unable to create directory', 0
m_memory:   db 'Insufficient memory', 0

        align   2
bss:
        absolute bss
opts:           resb 1
first:          resb 1
dmode:          resb 1
depth:          resb 1
reading:        resb 1
level:          resb 1
verify:         resb 1
                resb 1
since:          resw 1
found:          resw 1
copied:         resw 1
made:           resw 1
outp:           resw 1
cur:            resw 1
numpad:         resw 1
bufseg:         resw 1
bufsize:        resw 1
hsrc:           resw 1
hdst:           resw 1
name1:          resb 128
name2:          resb 128
bss_end:
PATHS   equ     128 + 66 + 16           ; an argument, what scan allows
spath:          resb PATHS              ; below it, a name
dpath:          resb PATHS
dfile:          resb PATHS
pattern:        resb 128
tmp:            resb PATHS
tmp2:           resb 160
true1:          resb 128
true2:          resb 128
full1:          resb 128 + 16          ; a directory and a name
full2:          resb 128 + 16
numbuf:         resb 11
numend:         resb 1
dta1:           resb 43
dtatmp:         resb 43
fcb1:           resb 37
fcb2:           resb 37
outbuf:         resb OUTSIZE
dtas:           resb 43 * DEPTH
list:                                   ; names to copy, 13 bytes and
LISTEND equ     0xE000                  ;   the attributes each
