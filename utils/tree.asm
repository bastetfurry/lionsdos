; SPDX-License-Identifier: GPL-3.0-only
; TREE: the directories of a disk, as a tree.
;
;   TREE [d:][path] [/F] [/A]
;
;   /F  the files too       /A  drawn with + - | \ instead of line characters
;
; As MS-DOS 5's TREE: directory order, hidden and system entries left out,
; the label and serial number on top. Errors go to standard error and give
; errorlevel 1.
        cpu     8086
        org     0x100

MAXDEPTH equ    32
DTASIZE  equ    43

        %include "help.inc"
start:
        helpopt 'TREE', ' [d:][path] [/F] [/A]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     word [outp], outbuf
        mov     si, 0x81
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 13

; ---- the command line ----------------------------------------------------
.next:  mov     bx, si                  ; where this item's text begins
        call    skip
        cmp     al, 13
        je      .parsed
        mov     dx, si                  ; the item
        call    word_end
        cmp     byte [started], 0       ; the first one: with what was before
        jne     .later
        mov     dx, bx
.later: mov     byte [started], 1
        cmp     al, '/'
        jne     .path
        mov     ax, si                  ; a switch: two characters
        sub     ax, [item]
        cmp     ax, 2
        jne     .badsw
        mov     bx, [item]
        mov     al, [bx + 1]
        and     al, 0xDF
        mov     ah, 1
        cmp     al, 'F'
        je      .sw
        mov     ah, 2
        cmp     al, 'A'
        jne     .badsw
.sw:    test    [opts], ah              ; only once each
        jnz     .badsw
        or      [opts], ah
        jmp     .next
.badsw: mov     ax, m_switch
        jmp     short .bad
.path:  cmp     word [arg], 0
        jne     .many
        mov     bx, [item]
        mov     [arg], bx
        mov     [argend], si
        jmp     .next
.many:  mov     dx, [item]
        mov     ax, m_many
.bad:   push    dx
        call    errmsg                  ; AX, then DX up to SI
        pop     dx
        mov     cx, si
        sub     cx, dx
        call    errout
        call    errnl
        jmp     fail

.parsed:
        mov     ah, 0x19                ; the drive
        int     0x21
        mov     dl, al
        mov     si, [arg]
        or      si, si
        jz      .drive
        cmp     byte [si + 1], ':'
        jne     .drive
        mov     al, [si]
        and     al, 0xDF
        sub     al, 'A'
        mov     dl, al
        inc     si
        inc     si
        mov     [arg], si
.drive: mov     [drive], dl
        add     dl, 'A'
        mov     [path], dl
        mov     byte [path + 1], ':'
        mov     di, path + 2            ; the path, in upper case
        mov     si, [arg]
        or      si, si
        jz      .copied
.copy:  cmp     si, [argend]
        je      .copied
        lodsb
        cmp     al, 'a'
        jb      .keep
        cmp     al, 'z'
        ja      .keep
        sub     al, 0x20
.keep:  stosb
        jmp     .copy
.copied:
        cmp     di, path + 3            ; "\" at the end: left out
        jbe     .shown
        cmp     byte [di - 1], '\'
        jne     .shown
        dec     di
.shown: mov     byte [di], 0
        mov     [plen], di
        call    truename                ; what the current directory adds
        jc      .typed                  ; to it (as given: from the root)
        sub     di, [plen]
        mov     [extra], di
.typed:
        mov     ax, 0x4409              ; is there such a drive?
        mov     bl, [drive]
        inc     bx
        int     0x21
        jnc     .valid
        cmp     ax, 15
        jne     .valid
        mov     ax, m_drive
        call    errmsg
        call    errnl
        jmp     fail

; ---- the heading -----------------------------------------------------------
.valid: mov     dx, dta                 ; the label
        mov     ah, 0x1A
        int     0x21
        mov     al, [drive]
        inc     ax
        mov     [xfcb + 7], al
        mov     dx, xfcb
        mov     ah, 0x11
        int     0x21
        mov     si, m_listing
        push    ax
        call    puts
        pop     ax
        or      al, al
        jnz     .nolabel
        mov     si, m_volume
        call    puts
        mov     si, dta + 8
        mov     cx, 11
        call    putn
.nolabel:
        call    nl
        mov     ax, 0x6900              ; the serial number
        mov     bl, [drive]
        inc     bx
        mov     dx, dta
        int     0x21
        jc      .noserial
        mov     si, m_serial
        call    puts
        mov     ax, [dta + 4]
        call    hexword
        mov     al, '-'
        call    putc
        mov     ax, [dta + 2]
        call    hexword
        call    nl
.noserial:
        mov     si, path                ; where it starts
        call    puts
        cmp     byte [path + 2], 0
        jne     .named
        mov     al, '.'
        call    putc
.named: call    nl
        mov     si, gfx                 ; line characters, or /A's
        test    byte [opts], 2
        jz      .gfx
        mov     si, gfx_a
.gfx:   mov     [glyphs], si

        xor     bp, bp                  ; the tree
        call    walk
        jnc     .some
        mov     si, path + 2            ; no such directory
        cmp     byte [si], 0
        jne     .invalid
        mov     si, m_dot
.invalid:
        push    si
        mov     ax, m_path
        call    errmsg
        pop     si
        call    errsz
        call    errnl
        mov     byte [code], 1
.some:  cmp     word [topdirs], 0
        jne     exit
        mov     si, m_none
        call    puts
exit:   call    flush
        mov     ah, 0x4C
        mov     al, [code]
        int     0x21
fail:   mov     byte [code], 1
        jmp     exit

; [path] from the root to [full], DI at its end; carry if DOS cannot
truename:
        mov     si, path
        mov     di, full
        mov     ah, 0x60
        int     0x21
        jc      .ret
        xor     al, al
        mov     cx, 128
        repne   scasb
        dec     di
        sub     di, full - path         ; (as if in path)
.ret:   ret

; ---- the tree ------------------------------------------------------------

; The directory at path, BP its depth. CF if it cannot be searched.
; [subdirs]: how many directories it has.
walk:   mov     ax, [plen]              ; deeper than DOS's 64 characters:
        sub     ax, path + 2            ; the end, as MS-DOS's TREE
        add     ax, [extra]
        cmp     ax, 64
        jbe     .short
        call    flush
        call    truename
        mov     si, full + 2
        jmp     start.invalid
.short: mov     ax, bp                  ; its own DTA
        mov     cl, DTASIZE
        mul     cl
        add     ax, dtas
        mov     [mydta], ax
        call    first                   ; how many directories?
        jc      .ret
        mov     cx, 0                   ; (keeps ZF)
.count: jnz     .counted
        call    isdir
        jne     .nodir
        inc     cx
.nodir: call    next
        jmp     .count
.counted:
        mov     [subdirs], cx
        or      bp, bp
        jnz     .inner
        mov     [topdirs], cx
.inner: push    cx
        test    byte [opts], 1          ; the files
        jz      .dirs
        call    first
        mov     dx, 0                   ; (keeps ZF)
.file:  jnz     .files
        call    isdir
        je      .notfile
        test    byte [di + 0x15], 0x10
        jnz     .notfile
        call    column
        lea     si, [di + 0x1E]
        call    puts
        call    nl
        inc     dx
.notfile:
        call    next
        jmp     .file
.files: or      dx, dx                  ; a line after them
        jz      .dirs
        call    column
        call    nl
.dirs:  call    first                   ; the directories
        pop     cx
.dir:   jnz     .done
        call    isdir
        jne     .skip
        push    cx
        call    prefix
        mov     si, [glyphs]            ; ├─── or └───
        add     si, 4
        cmp     cx, 1
        jne     .tee
        add     si, 4
.tee:   push    si
        mov     cx, 4
        call    putn
        mov     si, [mydta]
        add     si, 0x1E
        call    puts
        call    nl
        pop     si
        mov     di, prefixes            ; below it: │, or blank after the last
        add     di, bp
        mov     al, 1
        pop     cx
        push    cx
        cmp     cx, 1
        jne     .bar
        xor     al, al
.bar:   mov     [di], al
        mov     di, [plen]              ; down into it
        push    di
        cmp     byte [di - 1], '\'
        je      .slash
        cmp     byte [di - 1], ':'
        je      .slash
        mov     al, '\'
        stosb
.slash: mov     si, [mydta]
        add     si, 0x1E
.name:  lodsb
        stosb
        or      al, al
        jnz     .name
        dec     di
        mov     [plen], di
        push    word [mydta]
        inc     bp
        call    walk
        dec     bp
        pop     word [mydta]
        pop     di
        mov     [plen], di
        mov     byte [di], 0
        mov     dx, [mydta]             ; its search goes on
        mov     ah, 0x1A
        int     0x21
        pop     cx
        dec     cx
.skip:  call    next
        jmp     .dir
.done:  clc
.ret:   ret

; The prefix of this depth, then │ or blank for the files: │ if there are
; directories below them
column: call    prefix
        mov     si, [glyphs]
        cmp     word [subdirs], 0
        jne     .bar
        mov     si, m_blank
.bar:   mov     cx, 4
        jmp     putn

prefix: push    cx                      ; │ or blank for each depth above
        xor     bx, bx
.depth: cmp     bx, bp
        jae     .done
        mov     si, [glyphs]
        cmp     byte [prefixes + bx], 0
        jne     .bar
        mov     si, m_blank
.bar:   mov     cx, 4
        call    putn
        inc     bx
        jmp     .depth
.done:  pop     cx
        ret

; Search path\*.* with [mydta]: ZF and DI = the DTA if something was found,
; CF if the path is not there
first:  mov     dx, [mydta]
        mov     ah, 0x1A
        int     0x21
        mov     di, [plen]
        push    di
        cmp     byte [di - 1], '\'
        je      .any
        cmp     byte [di - 1], ':'
        je      .any
        mov     al, '\'
        stosb
.any:   mov     si, m_any
        mov     cx, 4
        rep     movsb
        mov     dx, path
        mov     cx, 0x10
        mov     ah, 0x4E
        int     0x21
        pop     di
        mov     byte [di], 0
        jnc     found
        cmp     ax, 3                   ; no such path
        je      .bad
        cmp     ax, 2
        je      .bad
        or      sp, sp                  ; nothing in it
        clc
        ret
.bad:   stc
        ret
next:   mov     ah, 0x4F
        int     0x21
        jnc     found
        or      sp, sp                  ; NZ, NC
        ret
found:  mov     di, [mydta]
        cmp     al, al
        ret

; ZF if the entry at DI is a directory other than . and ..
isdir:  test    byte [di + 0x15], 0x10
        jz      .no
        cmp     byte [di + 0x1E], '.'
        je      .no
        cmp     al, al
        ret
.no:    or      sp, sp
        ret

; ---- output --------------------------------------------------------------

puts:   lodsb                           ; SI, ends with 0
        or      al, al
        jz      .ret
        call    putc
        jmp     puts
.ret:   ret

putn:   lodsb                           ; CX characters at SI
        call    putc
        loop    putn
        ret

nl:     mov     al, 13
        call    putc
        mov     al, 10
putc:   push    di
        mov     di, [outp]
        mov     [di], al
        inc     di
        mov     [outp], di
        cmp     di, outbuf + 128
        pop     di
        jb      flush.ret
flush:  push    ax
        push    bx
        push    cx
        push    dx
        mov     dx, outbuf
        mov     cx, [outp]
        sub     cx, dx
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        mov     word [outp], outbuf
        pop     dx
        pop     cx
        pop     bx
        pop     ax
.ret:   ret

hexword:
        push    ax
        mov     al, ah
        call    hexbyte
        pop     ax
hexbyte:
        push    ax
        mov     cl, 4
        shr     al, cl
        call    .digit
        pop     ax
        and     al, 15
.digit: add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 7
        jmp     putc

; To standard error, after what waits for standard output
errmsg: push    si                      ; the message at AX
        mov     si, ax
        call    errsz
        pop     si
        ret
errnl:  mov     si, m_crlf
errsz:  mov     dx, si                  ; SI, ends with 0
        mov     cx, -1
.end:   lodsb
        inc     cx
        or      al, al
        jnz     .end
errout: call    flush                   ; DX, CX
        mov     bx, 2
        mov     ah, 0x40
        int     0x21
        ret

; SI past blanks; AL = the character there
skip:   lodsb
        cmp     al, ' '
        je      skip
        cmp     al, 9
        je      skip
        dec     si
        ret

; SI past one item: a switch ends before the next "/"; AL = its first
; character, [item] where it begins
word_end:
        mov     [item], si
        lodsb
        push    ax
.char:  lodsb
        cmp     al, ' '
        je      .end
        cmp     al, 9
        je      .end
        cmp     al, 13
        je      .end
        cmp     al, '/'
        jne     .char
.end:   dec     si
        pop     ax
        ret

m_listing:  db 'Directory PATH listing', 0
m_volume:   db ' for Volume ', 0
m_serial:   db 'Volume Serial Number is ', 0
m_none:     db 'No sub-directories exist', 13, 10, 10, 0
m_switch:   db 'Invalid switch - ', 0
m_many:     db 'Too many parameters - ', 0
m_drive:    db 'Invalid drive specification', 0
m_path:     db 'Invalid path - ', 0
m_crlf:     db 13, 10, 0
m_dot:      db '.', 0
m_any:      db '*.*', 0
m_blank:    db '    '
gfx:        db 0xB3, '   ', 0xC3, 0xC4, 0xC4, 0xC4, 0xC0, 0xC4, 0xC4, 0xC4
gfx_a:      db '|   +---\---'
xfcb:       db 0xFF, 0, 0, 0, 0, 0, 8, 0, '???????????'
            times 25 db 0

        align   2
bss:
        absolute bss
opts:           resb 1
started:        resb 1
drive:          resb 1
code:           resb 1
arg:            resw 1
argend:         resw 1
item:           resw 1
outp:           resw 1
plen:           resw 1
glyphs:         resw 1
mydta:          resw 1
subdirs:        resw 1
topdirs:        resw 1
prefixes:       resb MAXDEPTH + 1
full:           resb 128
extra:          resw 1
bss_end:
path:           resb 160
dta:            resb 64
outbuf:         resb 128
dtas:           resb DTASIZE * (MAXDEPTH + 1)
