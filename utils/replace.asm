; SPDX-License-Identifier: GPL-3.0-only
; REPLACE: replace files in a directory (and with /S in the directories in
; it) with the files of the same names from elsewhere, or with /A add those
; it does not have.
;
;   REPLACE source [target] [/A] [/P] [/R] [/W]
;   REPLACE source [target] [/P] [/R] [/S] [/W] [/U]
;
;   /A  add the files the target lacks    /P  ask for each file
;   /R  read-only files too               /S  the directories in it too
;   /U  only files older than the source  /W  wait for a key first
;
; As MS-DOS 5's REPLACE. Errorlevel 0, 2 no source file, 3 a path not
; found, 5 access denied, 11 a wrong command line.
        cpu     8086
        org     0x100

O_A     equ     1
O_P     equ     2
O_R     equ     4
O_S     equ     8
O_U     equ     16
O_W     equ     32
DEPTH   equ     32
OUTSIZE equ     256
ENTRY   equ     18                      ; a source file: its name (13),
E_ATTR  equ     13                      ;   attributes,
E_TIME  equ     14                      ;   time and date
LISTEND equ     0xE000

        %include "help.inc"
start:
        helpopt 'REPLACE', ' source [target] [/A] [/P] [/R] [/S] [/W] [/U]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     word [outp], outbuf
        call    bufinit
        mov     si, m_memory
        mov     dx, 0
        mov     al, 8
        jc      fatal
        call    parse
        xor     dx, dx
        mov     si, m_source
        cmp     byte [name1], 0
        je      bad
        mov     al, [opts]              ; /A with /S or /U
        test    al, O_A
        jz      .names
        test    al, O_S | O_U
        mov     si, m_combine
        jnz     bad
.names: mov     si, name1               ; the source files: B:\SUB\*.TXT
        call    filepart
        push    si
        mov     cx, si
        sub     cx, name1
        mov     si, name1
        mov     di, sfile
        rep     movsb
        mov     word [di], 0
        cmp     di, sfile
        jne     .dir
        mov     byte [di], '.'
.dir:   mov     si, sfile
        mov     di, true1
        call    truename
        mov     di, sdir
        pop     si
.upper: lodsb
        call    upper
        stosb
        or      al, al
        jnz     .upper
        mov     si, sdir
        mov     di, true1
        call    addname
        call    gather
        mov     si, name2               ; the target directory
        cmp     byte [si], 0
        jne     .target
        mov     word [si], '.'
.target:
        mov     di, dpath
        call    truename
        call    isdir
        je      .wait
        mov     si, m_nopath            ; Path not found - B:\NODIR
        call    puts
        mov     si, dpath
        call    puts
        call    nl
        mov     byte [level], 3
        jmp     short done
.wait:  test    byte [opts], O_W
        jz      .walk
        mov     si, m_wait
        call    puts
        call    nl
        call    errout
        mov     ah, 8
        int     0x21
.walk:  call    walk
done:   call    nl                      ; 3 file(s) replaced
        mov     ax, [count]
        or      ax, ax
        jz      .none
        xor     dx, dx
        mov     bx, 10
        call    number
        mov     si, m_files
        jmp     short .what
.none:  mov     si, m_nofiles
.what:  call    puts
        mov     si, m_replaced
        test    byte [opts], O_A
        jz      .end
        mov     si, m_added
.end:   call    puts
        call    nl
        mov     al, [level]
exit:   push    ax
        call    flush
        pop     ax
        mov     ah, 0x4C
        int     0x21

; The message SI and the item DX to standard error, errorlevel 11 (or AL)
bad:    mov     al, 11
fatal:  push    ax
        call    puts
        mov     si, dx
        or      si, si
        jz      .nl
        call    puts
.nl:    call    nl
        call    errout
        pop     ax
        jmp     exit

; What is in the buffer, to standard error
errout: mov     dx, outbuf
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
.next:  call    skip
        cmp     al, 13
        je      .ret
        mov     dx, si                  ; (for the message)
        cmp     al, '/'
        je      .switch
        mov     di, name1
        cmp     byte [di], 0
        je      .name
        mov     di, name2
        cmp     byte [di], 0
        je      .name
        call    .end                    ; Too many parameters - c.txt
        mov     si, m_many
        jmp     bad
.name:  lodsb
        stosb
        call    ends
        jne     .name
        mov     byte [di], 0
        jmp     .next
.switch:
        inc     si
        lodsb
        call    upper
        mov     di, letters
        mov     cx, 6
        repne   scasb
        jne     .bad
        call    ends
        jne     .bad
        mov     al, [di + 5]
        or      [opts], al
        jmp     .next
.bad:   call    .end                    ; Invalid switch - /x
        mov     si, m_switch
        jmp     bad
.end:   mov     si, dx                  ; the item at DX, ends with 0
.char:  inc     si
        call    ends
        jne     .char
        mov     byte [si], 0
.ret:   ret

; ZF if [SI] ends an item: a blank, "/" or the end
ends:   mov     al, [si]
        cmp     al, ' '
        je      .ret
        cmp     al, 9
        je      .ret
        cmp     al, '/'
        je      .ret
        cmp     al, 13
.ret:   ret

; ---- names -----------------------------------------------------------------

; The full name of SI at DI, as DOS has it: Q:\A.TXT even for a drive that
; does not exist. Without a \ at the end, but for a root
truename:
        push    di
        mov     di, tmp
        call    copysz
        dec     di
        cmp     di, tmp + 1             ; DIR\: DIR
        jbe     .full
        cmp     byte [di - 1], '\'
        jne     .full
        cmp     byte [di - 2], ':'
        je      .full
        mov     byte [di - 1], 0
.full:  pop     di
        mov     si, tmp
        mov     ah, 0x60
        int     0x21
        jnc     .ret
        push    di                      ; no such drive: as given
.copy:  lodsb
        call    upper
        stosb
        cmp     al, ':'
        jne     .more
        cmp     byte [si], '\'
        je      .more
        mov     al, '\'
        stosb
.more:  or      al, al
        jnz     .copy
        pop     di
.ret:   ret

; ZF if the name at DI is a directory (or a root)
isdir:  push    di
        mov     si, di
        call    last
        pop     si
        cmp     al, '\'
        je      .root
        mov     dx, dtatmp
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
.ret:   ret
.no:    or      sp, sp
        ret
.root:  cmp     byte [si + 1], ':'      ; X:\ : is there an X?
        jne     .ret
        mov     bl, [si]
        sub     bl, 'A' - 1
        mov     ax, 0x4409
        int     0x21
        jnc     .yes
        cmp     ax, 15
        je      .no
.yes:   cmp     al, al
        ret

; AL: the last character of the name at SI
last:   xor     al, al
.char:  mov     ah, al
        lodsb
        or      al, al
        jnz     .char
        mov     al, ah
        ret

; The name at SI after the directory at DI (a \ between them unless it is
; a root); DI: where it went
addname:
        push    si
        mov     si, di
        call    last
        dec     si
        mov     di, si
        pop     si
        push    di
        cmp     al, '\'
        je      .copy
        mov     byte [di], '\'
        inc     di
.copy:  call    copysz
        pop     di
        ret

; ---- the source files ------------------------------------------------------

; The source files, a list of ENTRY bytes each from list up to [lend]; or
; stop: No files found, Path not found
gather: mov     dx, dta1
        mov     ah, 0x1A
        int     0x21
        mov     dx, name1
        xor     cx, cx
        mov     ah, 0x4E
        int     0x21
        mov     di, list
        jc      .none
.file:  mov     si, dta1 + 0x1E
        mov     cx, 13
        rep     movsb
        mov     al, [dta1 + 0x15]
        stosb
        mov     si, dta1 + 0x16
        movsw
        movsw
        cmp     di, LISTEND
        jae     .done
        mov     ah, 0x4F
        int     0x21
        jnc     .file
.done:  mov     [lend], di
        mov     si, true1               ; sdir: where they are
        call    filepart
        mov     cx, si
        sub     cx, true1
        mov     si, true1
        mov     di, sdir
        rep     movsb
        mov     byte [di], 0
        ret
.none:  cmp     ax, 3
        je      .path
        cmp     ax, 15
        je      .path
        call    nl                      ; No files found - B:\NOFILE
        mov     si, m_nofile
        call    puts
        mov     si, true1
        call    puts
        call    nl
        mov     al, 2
        jmp     exit
.path:  pop     ax                      ; Path not found - Q:\A.TXT
        mov     si, m_nopath
        call    puts
        mov     si, true1
        call    puts
        call    nl
        mov     byte [level], 3
        jmp     done

; ---- the target files ------------------------------------------------------

; The directory dpath, with /S first those in it; depth: how deep
walk:   test    byte [opts], O_S
        jz      .files
        cmp     byte [depth], DEPTH - 1
        jae     .files
        call    setdta
        mov     di, dpath
        mov     si, m_all
        call    addname
        push    di
        mov     dx, dpath
        mov     cx, 0x16
        mov     ah, 0x4E
        int     0x21
        pop     di
        mov     byte [di], 0
        jc      .files
.dir:   call    dta
        test    byte [bx + 0x15], 0x10
        jz      .next
        cmp     byte [bx + 0x1E], '.'
        je      .next
        lea     si, [bx + 0x1E]
        mov     di, dpath
        call    addname
        push    di
        inc     byte [depth]
        call    walk
        dec     byte [depth]
        pop     di
        mov     byte [di], 0
.next:  call    setdta
        mov     ah, 0x4F
        int     0x21
        jnc     .dir
.files: mov     si, list
.each:  cmp     si, [lend]
        jae     .ret
        push    si
        call    one
        pop     si
        add     si, ENTRY
        jmp     .each
.ret:   ret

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

; The source file SI for the directory dpath
one:    mov     [cur], si
        mov     di, dfile               ; dfile: the target
        push    si
        mov     si, dpath
        call    copysz
        pop     si
        mov     di, dfile
        call    addname
        mov     dx, dtatmp              ; is it there?
        mov     ah, 0x1A
        int     0x21
        mov     dx, dfile
        xor     cx, cx
        mov     ah, 0x4E
        int     0x21
        mov     al, [opts]
        jc      .absent
        test    al, O_A
        jnz     .ret
        test    al, O_U                 ; /U: only if the source is newer
        jz      .self
        mov     bx, [cur]
        mov     ax, [bx + E_TIME + 2]
        cmp     ax, [dtatmp + 0x18]
        jne     .newer
        mov     ax, [bx + E_TIME]
        cmp     ax, [dtatmp + 0x16]
.newer: jbe     .ret
        jmp     short .self
.absent:
        test    al, O_A
        jz      .ret
.self:  mov     di, sfile               ; sfile: the source
        mov     si, sdir
        call    copysz
        dec     di
        mov     si, [cur]
        call    copysz
        mov     si, sfile               ; the same file?
        mov     di, dfile
.same:  lodsb
        scasb
        jne     .ask
        or      al, al
        jnz     .same
        call    flush
        mov     si, m_itself
        call    puts
        mov     si, dfile
        call    puts
        call    nl
        jmp     errout
.ask:   test    byte [opts], O_P
        jz      .doing
        call    flush                   ; Replace B:\SUB\A.TXT? (Y/N)
        call    nl
        mov     si, m_replace
        test    byte [opts], O_A
        jz      .prompt
        mov     si, m_add
.prompt:
        call    puts
        mov     si, dfile
        call    puts
        mov     si, m_yn
        call    puts
        call    errout
        mov     ah, 8
        int     0x21
        call    putc
        call    flush
        and     al, 0xDF
        cmp     al, 'N'
        je      .ret
        cmp     al, 'Y'
        jne     .ask
.doing: call    nl                      ; Replacing B:\SUB\A.TXT
        mov     si, m_replacing
        test    byte [opts], O_A
        jz      .say
        mov     si, m_adding
.say:   call    puts
        mov     si, dfile
        call    puts
        call    nl
        test    byte [opts], O_A
        jnz     .copy
        test    byte [opts], O_R        ; /R: not read-only any more
        jz      .copy
        test    byte [dtatmp + 0x15], 1
        jz      .copy
        mov     dx, dfile
        xor     cx, cx
        mov     ax, 0x4301
        int     0x21
.copy:  mov     si, sfile
        mov     di, dfile
        call    copyfile
        jc      .fail
        inc     word [count]
        test    byte [opts], O_A
        jnz     .ret
        mov     cl, [dtatmp + 0x15]     ; read-only as it was
        test    cl, 1
        jz      .ret
        or      cl, 0x20
        xor     ch, ch
        mov     dx, dfile
        mov     ax, 0x4301
        int     0x21
.ret:   ret
.fail:  mov     si, m_denied            ; Access denied  - B:\SUB\RO.TXT
        cmp     ax, 3
        jne     .why
        mov     si, m_full
.why:   call    puts
        mov     si, dfile
        call    puts
        call    nl
        mov     byte [level], 5
        jmp     done

%include "pairs.inc"
%include "copy.inc"

letters:    db 'APRSUW'
            db O_A, O_P, O_R, O_S, O_U, O_W
m_all:      db '*.*', 0
m_files:    db ' file(s) ', 0
m_nofiles:  db 'No files ', 0
m_replaced: db 'replaced', 0
m_added:    db 'added', 0
m_replacing: db 'Replacing ', 0
m_adding:   db 'Adding ', 0
m_replace:  db 'Replace ', 0
m_add:      db 'Add ', 0
m_yn:       db '? (Y/N)', 0
m_wait:     db 'Press any key to continue . . .', 0
m_nofile:   db 'No files found - ', 0
m_nopath:   db 'Path not found - ', 0
m_itself:   db 'File cannot be copied onto itself - ', 0
m_denied:   db 'Access denied  - ', 0
m_full:     db 'Insufficient disk space - ', 0
m_source:   db 'Source path required', 0
m_combine:  db 'Invalid parameter combination', 0
m_switch:   db 'Invalid switch - ', 0
m_many:     db 'Too many parameters - ', 0
m_memory:   db 'Insufficient memory', 0

        align   2
bss:
        absolute bss
opts:           resb 1
depth:          resb 1
level:          resb 1
                resb 1
count:          resw 1
cur:            resw 1
lend:           resw 1
outp:           resw 1
numpad:         resw 1
bufseg:         resw 1
bufsize:        resw 1
hsrc:           resw 1
hdst:           resw 1
name1:          resb 128
name2:          resb 128
bss_end:
true1:          resb 128
sdir:           resb 128
sfile:          resb 160
dpath:          resb 160
dfile:          resb 160
tmp:            resb 160
full1:          resb 128
full2:          resb 128
numbuf:         resb 11
numend:         resb 1
dta1:           resb 43
dtatmp:         resb 43
fcb1:           resb 37
fcb2:           resb 37
outbuf:         resb OUTSIZE
dtas:           resb 43 * DEPTH
list:
