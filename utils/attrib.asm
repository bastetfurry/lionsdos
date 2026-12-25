; SPDX-License-Identifier: GPL-3.0-only
; ATTRIB: show or change the attributes of files.
;
;   ATTRIB [+R|-R] [+A|-A] [+S|-S] [+H|-H] [[d:][path]name] [/S]
;
; As MS-DOS 5's ATTRIB: wildcards find files, a name without them finds a
; directory too; /S goes through the directories below, each one's own
; directories before its files. A hidden or system file is only changed if
; the command changes that attribute as well.
        cpu     8086
        org     0x100

A_R     equ     0x01
A_H     equ     0x02
A_S     equ     0x04
A_DIR   equ     0x10
A_A     equ     0x20
MAXDEPTH equ    32
DTA_size equ    43

        %include "help.inc"
start:
        helpopt 'ATTRIB', ' [+R|-R] [+A|-A] [+S|-S] [+H|-H] [[d:][path]name] [/S]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        call    parse
        call    split
        mov     word [dta], dtas
        xor     bp, bp                  ; the level
        call    walk
        cmp     word [count], 0
        jne     .done
        jmp     notfound
.done:  mov     al, [exitcode]
        mov     ah, 0x4C
        int     0x21

quit1:  mov     ax, 0x4C01
        int     0x21

; ---- the command line ----------------------------------------------------

; Words: +X and -X, /S, and the first name. A wrong word ends it all.
parse:  mov     si, 0x81
.next:  call    blanks
        cmp     al, 13
        je      .end
        mov     [wstart], si
        cmp     al, '/'
        je      .switch
        cmp     al, '+'
        je      .attr
        cmp     al, '-'
        je      .attr
        call    wordend                 ; a name: the first one counts
        cmp     byte [spec], 0
        jne     .next
        push    si
        mov     si, [wstart]
        mov     di, spec
.copy:  cmp     si, [wend]
        jae     .copied
        lodsb
        call    upper
        stosb
        jmp     .copy
.copied:
        mov     byte [di], 0
        pop     si
        jmp     .next
.switch:
        inc     si
        call    wordend
        mov     ax, si
        sub     ax, [wstart]
        cmp     ax, 2
        jne     .badswitch
        mov     bx, [wstart]
        mov     al, [bx + 1]
        call    upper
        cmp     al, 'S'
        jne     .badswitch
        mov     byte [recurse], 1
        jmp     .next
.badswitch:
        mov     byte [toerr], 1
        call    say
        db      'Invalid switch - ', 0
        jmp     .putword
.attr:  inc     si
        call    wordend
        mov     ax, si
        sub     ax, [wstart]
        cmp     ax, 2
        jne     .badattr
        mov     bx, [wstart]
        mov     al, [bx + 1]
        call    upper
        mov     ah, A_R
        cmp     al, 'R'
        je      .letter
        mov     ah, A_A
        cmp     al, 'A'
        je      .letter
        mov     ah, A_S
        cmp     al, 'S'
        je      .letter
        mov     ah, A_H
        cmp     al, 'H'
        jne     .badattr
.letter:
        cmp     byte [bx], '+'
        jne     .minus
        or      [addmask], ah
        jmp     .next
.minus: or      [remmask], ah
        jmp     .next
.badattr:
        mov     byte [toerr], 1
        call    say
        db      'Parameter format not correct - ', 0
.putword:
        mov     bx, [wstart]              ; the word as it was typed
.char:  cmp     bx, si
        jae     .said
        mov     al, [bx]
        call    putc
        inc     bx
        jmp     .char
.said:  call    nl
        jmp     quit1
.end:   mov     al, [addmask]               ; + and - of the same one
        test    al, [remmask]
        jz      .ret
        mov     byte [toerr], 1
        call    say
        db      'Parameter format not correct - ', 13, 10, 0
        jmp     quit1
.ret:   ret

blanks: lodsb                           ; to the next word: AL its first character
        cmp     al, ' '
        je      blanks
        cmp     al, 9
        je      blanks
        dec     si
        ret

; SI to the end of the word it is in (a blank, CR or the next /), and [wend]
wordend:
.next:  mov     al, [si]
        cmp     al, ' '
        je      .end
        cmp     al, 9
        je      .end
        cmp     al, 13
        je      .end
        cmp     al, '/'
        je      .end
        inc     si
        jmp     .next
.end:   mov     [wend], si
        ret

; ---- names ---------------------------------------------------------------

; spec into the path to search (dospath, as typed) and the name to look
; for; the path to show starts with the drive and the current directory
split:  cmp     byte [spec], 0
        jne     .given
        mov     word [name], '*.'       ; nothing: all files here
        mov     word [name + 2], '*'
        jmp     .drive
.given: mov     si, spec                ; the name is after the last \ or :
        mov     bx, spec
.find:  lodsb
        or      al, al
        jz      .found
        cmp     al, '\'
        je      .sep
        cmp     al, ':'
        jne     .find
.sep:   mov     bx, si
        jmp     .find
.found: mov     si, spec                ; the path, as typed
        mov     di, dospath
.path:  cmp     si, bx
        jae     .name
        movsb
        jmp     .path
.name:  mov     [dosend], di
        mov     di, name                ; 8.3 of it, as DOS would take it
        mov     cx, 8                   ; CH: in the extension
.nm:    lodsb
        or      al, al
        jz      .nmend
        cmp     al, '.'
        jne     .nmch
        or      ch, ch                  ; (a second: DOS says no to it)
        jnz     .nmch
        stosb
        mov     cx, 0x0103
        jmp     .nm
.nmch:  or      cl, cl
        jz      .nm
        stosb
        dec     cl
        jmp     .nm
.nmend: stosb
        cmp     byte [name], 0
        jne     .drive
        cmp     byte [bx - 1], ':'      ; "B:" is all of B:'s current directory
        je      .all
        mov     si, spec                ; "\" and "B:\": no file has no name
        cmp     byte [si + 1], ':'
        jne     .root
        add     si, 2
.root:  cmp     word [si], '\'
        jne     .nopath
        jmp     notfound
.all:
        mov     word [name], '*.'
        mov     word [name + 2], '*'
.drive: mov     di, [dosend]
        or      di, di
        jnz     .end
        mov     word [dosend], dospath
.end:   mov     ah, 0x19                ; which drive the path to show starts with
        int     0x21
        cmp     byte [spec + 1], ':'
        jne     .cur
        mov     al, [spec]
        sub     al, 'A'
.cur:   mov     di, disp
        add     al, 'A'
        stosb
        mov     ax, '\:'
        xchg    ah, al
        stosw                           ; "B:\"
        mov     si, dospath             ; after the drive
        cmp     byte [spec + 1], ':'
        jne     .rel
        add     si, 2
.rel:   cmp     si, [dosend]
        je      .cwd
        cmp     byte [si], '\'
        jne     .cwd
        dec     di                      ; from the root: as typed
        jmp     short .rest
.cwd:   push    si
        mov     dl, [disp]
        sub     dl, 'A' - 1
        mov     si, di
        mov     ah, 0x47
        int     0x21
        pop     si
        jc      .nopath
        cmp     byte [di], 0
        je      .rest
.end0:  cmp     byte [di], 0
        je      .slash
        inc     di
        jmp     .end0
.slash: mov     al, '\'
        stosb
.rest:  cmp     si, [dosend]
        jae     .done
        movsb
        jmp     .rest
.done:  mov     [dispend], di
        ret
.nopath:
        mov     byte [toerr], 1
        call    say
        db      'Path not found - ', 0
        call    putspec
        jmp     quit1

notfound:
        mov     byte [toerr], 1
        call    say
        db      'File not found - ', 0
        call    putspec
        jmp     quit1

putspec:
        mov     si, spec
        cmp     byte [si], 0
        jne     .put
        mov     si, star
.put:   call    puts
        jmp     nl

; Has the name a wildcard? ZF clear if so.
wild:   mov     si, name
.next:  lodsb
        or      al, al
        jz      .ret
        cmp     al, '*'
        je      .yes
        cmp     al, '?'
        jne     .next
.yes:   or      al, al
.ret:   ret

; Text SI to the end of the path being searched, DI there; and the same for
; the path shown
addsearch:
        mov     di, [dosend]
.copy:  lodsb
        stosb
        or      al, al
        jnz     .copy
        ret

; ---- the walk ------------------------------------------------------------

; Everything in [dospath] (and below with /S) that has [name]. BP = level.
walk:   push    word [dosend]
        push    word [dispend]
        cmp     byte [recurse], 0
        je      .files
        cmp     bp, MAXDEPTH - 1
        jae     .files
        call    setdta
        mov     si, star                ; the directories first
        call    addsearch
        mov     dx, dospath
        mov     cx, A_DIR | A_H | A_S
        mov     ah, 0x4E
        int     0x21
        jc      .nodirs
.dir:   mov     bx, [dta]
        test    byte [bx + 21], A_DIR
        jz      .nextdir
        cmp     byte [bx + 30], '.'
        je      .nextdir
        lea     si, [bx + 30]           ; one level down
        mov     di, [dosend]
        call    append
        mov     [dosend], di
        lea     si, [bx + 30]
        mov     di, [dispend]
        call    append
        mov     [dispend], di
        inc     bp
        add     word [dta], DTA_size
        call    walk
        sub     word [dta], DTA_size
        dec     bp
        pop     ax                      ; back to this level's paths
        pop     cx
        push    cx
        push    ax
        mov     [dispend], ax
        mov     [dosend], cx
        call    setdta
.nextdir:
        mov     ah, 0x4F
        int     0x21
        jnc     .dir
        jmp     short .files
.nodirs:
        or      bp, bp                  ; no such path at the top
        jnz     .files
        cmp     ax, 3
        je      .badpath
.files: call    setdta
        mov     si, name
        call    addsearch
        mov     dx, dospath
        mov     cx, A_DIR | A_H | A_S
        mov     ah, 0x4E
        int     0x21
        jc      .none
.file:  mov     bx, [dta]
        test    byte [bx + 21], A_DIR
        jz      .take
        call    wild                    ; directories only by their name
        jnz     .skip
        cmp     byte [bx + 30], '.'
        je      .skip
.take:  call    entry
.skip:  mov     ah, 0x4F
        int     0x21
        jnc     .file
        jmp     short .out
.none:  or      bp, bp
        jnz     .out
        cmp     ax, 3
        je      .badpath
        cmp     ax, 15
        je      .badpath
.out:   pop     word [dispend]
        pop     word [dosend]
        mov     di, [dosend]
        mov     byte [di], 0
        ret
.badpath:
        mov     byte [toerr], 1
        call    say
        db      'Path not found - ', 0
        call    putspec
        jmp     quit1

setdta: mov     dx, [dta]
        mov     ah, 0x1A
        int     0x21
        ret

; Name SI and a backslash at DI
append: lodsb
        or      al, al
        jz      .slash
        stosb
        jmp     append
.slash: mov     al, '\'
        stosb
        mov     byte [di], 0
        ret

; The entry in [dta]: show it, or change it
entry:  inc     word [count]
        mov     bx, [dta]
        mov     cl, [bx + 21]
        mov     al, [addmask]
        or      al, [remmask]
        jnz     .change
        jmp     show
.change:
        test    cl, A_H                 ; hidden or system: only if that is
        jz      .nothid                 ; changed too
        test    al, A_H
        jnz     .nothid
        call    say
        db      'Not resetting hidden file ', 0
        jmp     short .named
.nothid:
        test    cl, A_S
        jz      .set
        test    al, A_S
        jnz     .set
        call    say
        db      'Not resetting system file ', 0
.named: call    putname
        jmp     nl
.set:   and     cl, A_R | A_H | A_S | A_A
        mov     ch, cl
        mov     al, [remmask]
        not     al
        and     cl, al
        or      cl, [addmask]
        cmp     cl, ch
        je      .ret
        lea     si, [bx + 30]           ; the path as DOS takes it
        mov     di, [dosend]
.nm:    lodsb
        stosb
        or      al, al
        jnz     .nm
        xor     ch, ch
        mov     dx, dospath
        mov     ax, 0x4301
        int     0x21
        mov     di, [dosend]
        mov     byte [di], 0
        jnc     .ret
        call    say
        db      'Access denied - ', 0
        call    putname
        call    nl
        mov     byte [exitcode], 1
.ret:   ret

; "  A  SHR     B:\PATH\NAME"
show:   mov     al, ' '
        call    putc
        call    putc
        mov     ah, A_A
        mov     dl, 'A'
        call    flag
        mov     al, ' '
        call    putc
        call    putc
        mov     ah, A_S
        mov     dl, 'S'
        call    flag
        mov     ah, A_H
        mov     dl, 'H'
        call    flag
        mov     ah, A_R
        mov     dl, 'R'
        call    flag
        mov     cx, 5
        call    spaces
        call    putname
        jmp     nl

flag:   mov     al, ' '                 ; DL if CL has AH
        test    cl, ah
        jz      .put
        mov     al, dl
.put:   jmp     putc

putname:
        push    bx
        mov     si, disp
        mov     di, [dispend]
        mov     byte [di], 0
        call    puts
        mov     bx, [dta]
        lea     si, [bx + 30]
        call    puts
        pop     bx
        ret

; All output goes through here: standard output, or standard error for
; the messages that end ATTRIB
putc:   push    ax
        push    bx
        push    cx
        push    dx
        mov     [outch], al
        mov     bx, 1
        add     bl, [toerr]
        mov     cx, 1
        mov     dx, outch
        mov     ah, 0x40
        int     0x21
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

%define NO_PUTC
        %include "lib.inc"

star:   db      '*.*', 0

        align   2
bss:
        absolute bss
dta:            resw 1
wstart:         resw 1
wend:           resw 1
dosend:         resw 1
dispend:        resw 1
count:          resw 1
addmask:         resb 1
remmask:         resb 1
recurse:        resb 1
toerr:          resb 1
outch:          resb 1
exitcode:       resb 1
spec:           resb 128
name:           resb 16
dospath:        resb 160
disp:           resb 200
dtas:           resb MAXDEPTH * DTA_size
numbuf:         resb 11
numend:         resb 1
linebuf:        resb 82
bss_end:
; lib.inc's sector calls are not used
disk:           resb 1
s_cmd:          resb 1
spt:            resw 1
heads:          resw 1
dmabuf:         resw 1
dmabufs:
