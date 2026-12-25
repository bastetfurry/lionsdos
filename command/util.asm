; SPDX-License-Identifier: GPL-3.0-only
; Strings, names, output.

; AL to standard output. Keeps all registers.
putc:   push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret
crlf:   mov     al, 13
        call    putc
        mov     al, 10
        jmp     putc
; String DS:SI to standard output
errputs:                                ; the same to standard error
        push    ax
        push    bx
        push    cx
        push    dx
        mov     bx, 2
        jmp     short puts.go
putline:                                ; the same, then a new line
        call    puts
        jmp     crlf
puts:   push    ax
        push    bx
        push    cx
        push    dx
        mov     bx, 1
.go:    mov     dx, si
        mov     cx, -1
.len:   inc     cx
        cmp     byte [si], 0
        lea     si, [si + 1]
        jne     .len
        jcxz    .empty
        mov     ah, 0x40
        int     0x21
.empty: pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; DX:AX in decimal, right-aligned in CL columns
putnum: push    si
        push    di
        call    todec
.pad:   cmp     ch, cl
        jae     .print
        mov     al, ' '
        call    putc
        inc     ch
        jmp     .pad
.print: call    puts
        pop     di
        pop     si
        ret
; DX:AX in decimal to "number": SI = its first digit, CH = how many.
; Keeps BX, CL, DI.
todec:  push    bx
        push    di
        mov     di, number + 11
        mov     byte [di], 0
        mov     bx, 10
        mov     ch, 0
.digit: push    ax
        mov     ax, dx
        xor     dx, dx
        div     bx
        mov     si, ax                  ; high word of the quotient
        pop     ax
        div     bx
        add     dl, '0'
        dec     di
        mov     [di], dl
        inc     ch
        mov     dx, si
        mov     si, ax
        or      si, dx
        jnz     .digit
        mov     si, di
        pop     di
        pop     bx
        ret
put2:   aam                             ; AL as two digits
        add     ax, '00'
        xchg    al, ah
        call    putc
        mov     al, ah
        jmp     putc

; Ask the question SI. Carry clear for yes.
yesno:  push    si
        call    puts
        pop     si
        mov     ax, 0x0C01
        int     0x21
        push    ax
        call    crlf
        pop     ax
        call    upper
        cmp     al, 'Y'
        je      .yes
        cmp     al, 'N'
        jne     yesno
        stc
        ret
.yes:   clc
        ret

; Copy the string DS:SI to ES:DI, DI ends at the zero. Destroys AL.
strcpy: lodsb
        stosb
        or      al, al
        jnz     strcpy
        dec     di
        ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 0x20
.ret:   ret
isletter:                               ; ZF set for a letter or digit
        push    ax
        call    upper
        cmp     al, '0'
        jb      .no
        cmp     al, '9'
        jbe     .yes
        cmp     al, 'A'
        jb      .no
        cmp     al, 'Z'
        ja      .no
.yes:   cmp     al, al
.no:    pop     ax
        ret
isblank_ah:
        or      ah, ah
        je      isblank.ret
        cmp     ah, ' '
        ret
isblank:
        cmp     al, ' '
        je      .ret
        cmp     al, 9
.ret:   ret
; Does every drive named in the words at SI exist? Carry if not. Keeps SI, DI.
drives: push    si
        mov     ah, ' '                 ; the character before
.next:  lodsb
        or      al, al
        jz      .ok
        cmp     al, 13
        je      .ok
        xchg    al, ah
        cmp     al, '+'
        je      .word
        call    isdelim
        xchg    al, ah
        jne     .next
        jmp     short .word2
.word:  xchg    al, ah
.word2: cmp     byte [si], ':'
        jne     .next
        call    upper
        sub     al, 'A'
        cmp     al, 'Z' - 'A'
        ja      .next
        push    si
        mov     dl, al
        inc     dl
        mov     si, temp
        mov     ah, 0x47                ; asks the tables only
        int     0x21
        pop     si
        jc      .bad
        mov     ah, ':'
        jmp     .next
.ok:    clc
.bad:   pop     si
        ret

isdelim:                                ; ZF set for blanks , ; = and the end
        or      al, al
        je      .ret
        cmp     al, ','
        je      .ret
        cmp     al, ';'
        je      .ret
        cmp     al, '='
        je      .ret
        cmp     al, 13
        je      .ret
        jmp     isblank
.ret:   ret
skipblank:
        lodsb
        call    isblank
        je      skipblank
        dec     si
        ret
skipdelim:
        lodsb
        or      al, al
        jz      .end
        call    isdelim
        je      skipdelim
.end:   dec     si
        ret

; Letters at SI in upper case to word11, at most 11; SI moves behind them.
; Keeps BX.
getword:
        push    di
        mov     di, word11
        mov     byte [di], 0
        mov     cx, 11                  ; one more than any command has:
.next:  mov     al, [si]
        call    upper
        cmp     al, 'A'
        jb      .end
        cmp     al, 'Z'
        ja      .more
        jcxz    .long
        dec     cx
        stosb
.long:  inc     si
        jmp     .next
.more:  jmp     short .notword
.end:   cmp     al, '0'                 ; "FOR2" or "A_B" are no commands
        jb      .ok
        cmp     al, '9'
        jbe     .notword
.ok:    mov     byte [di], 0            ; a longer word is no command
        pop     di
        ret
.notword:
        cmp     al, '['
        je      .ok
        cmp     al, '\'
        je      .ok
        cmp     al, ']'
        je      .ok
        mov     byte [word11], 0
        pop     di
        ret

; ZF set if word11 is the string DI. Keeps all registers.
isword: push    si
        push    di
        push    ax
        mov     si, word11
.next:  mov     al, [si]
        cmp     al, [di]
        jne     .ret
        inc     si
        inc     di
        or      al, al
        jnz     .next
.ret:   pop     ax
        pop     di
        pop     si
        ret

; Next name in the arguments at SI to path1; switches end it
getname:
        mov     di, path1
getname_di:                             ; at most 127 characters
%ifdef LITE
        call    skipdelim
        push    dx
        lea     dx, [di + 127]
.next:  mov     al, [si]
        call    isdelim
        je      .end
        cmp     al, '/'
        je      .end
        inc     si
        cmp     di, dx
        jae     .next
        call    upper
        stosb
        jmp     .next
.end:   mov     byte [di], 0
        pop     dx
        ret

%else
        call    skipdelim
        push    dx
        push    bx
        mov     bx, di
        lea     dx, [di + 127]
        xor     ah, ah                  ; AH = 1 between quotes
.next:  mov     al, [si]
        or      al, al
        jz      .end
        cmp     byte [lfn], 0           ; with long names: as typed, and
        je      .plain                  ; "A B" is one name
        cmp     al, '"'
        jne     .quoted
        inc     si
        xor     ah, 1
        jmp     .next
.quoted:
        or      ah, ah
        jnz     .take
.plain: call    isdelim
        je      .end
        cmp     al, '/'
        je      .end
.take:  inc     si
        cmp     di, dx
        jae     .next
        cmp     byte [lfn], 0
        jne     .case
        call    upper
.case:  stosb
        jmp     .next
.end:   mov     byte [di], 0
        cmp     byte [bx + 1], ':'      ; the drive in capitals all the same
        jne     .out
        mov     al, [bx]
        call    upper
        mov     [bx], al
.out:   pop     bx
        pop     dx
        ret

%endif
%ifndef LITE
; The rest of the line at SI to path1, as CD takes it with long names:
; blanks and all, without quotes and the blanks at its end
getrest:
        call    skipblank
        mov     di, path1
.next:  lodsb
        or      al, al
        jz      .end
        cmp     al, '"'
        je      .next
        cmp     di, path1 + 127
        jae     .next
        stosb
        jmp     .next
.end:   dec     si
.trim:  cmp     di, path1
        je      .done
        mov     al, [di - 1]
        call    isblank
        jne     .done
        dec     di
        jmp     .trim
.done:  mov     byte [di], 0
        cmp     byte [path1 + 1], ':'
        jne     .ret
        mov     al, [path1]
        call    upper
        mov     [path1], al
.ret:   ret

; ZF if each part of the path SI is a name DOS takes as it is: 8.3, no
; blanks or other characters only long names have
is83:   push    si
        push    ax
        push    cx
.part:  xor     cx, cx                  ; CL = characters, CH = 1 after a dot
.next:  lodsb
        or      al, al
        jz      .yes
        cmp     al, '\'
        je      .part
        cmp     al, ':'
        je      .part
        cmp     al, '.'
        jne     .char
        or      cx, cx                  ; "." and ".."
        jz      .next
        or      ch, ch
        jnz     .no
        mov     cx, 0x0100
        jmp     .next
.char:  push    di
        push    cx
        mov     di, .long
        mov     cx, 7
        repne   scasb
        pop     cx
        pop     di
        je      .no
        inc     cx
        cmp     cl, 3
        jbe     .next
        or      ch, ch
        jnz     .no
        cmp     cl, 8
        jbe     .next
.no:    or      sp, sp                  ; (ZF clear)
        jmp     short .out
.yes:   cmp     al, al
.out:   pop     cx
        pop     ax
        pop     si
        ret
.long:  db      ' +,;=[]'

%endif

; SI = path: move SI to its last part. ZF is not meaningful.
filepart:
        push    ax
        push    bx
        mov     bx, si
.next:  lodsb
        or      al, al
        jz      .end
        cmp     al, '\'
        je      .mark
        cmp     al, ':'
        jne     .next
.mark:  mov     bx, si
        jmp     .next
.end:   mov     si, bx
        pop     bx
        pop     ax
        ret

iswild: push    si                      ; ZF set if path SI has * or ?
.next:  lodsb
        cmp     al, '*'
        je      .ret
        cmp     al, '?'
        je      .ret
        or      al, al
        jnz     .next
        inc     ax                      ; clears ZF
.ret:   pop     si
        ret

isfile: mov     ax, 0x4300              ; carry if DX is no existing file
        DOSCALL
        jc      .ret
        test    cl, 0x10
        jz      .ret
        stc
.ret:   ret

; Compare the names SI and DI, each ending in 0 or "\": flags as for
; CMP SI's, DI's
namecmp:
.next:  lodsb
        mov     ah, [di]
        inc     di
        cmp     ah, '\'
        jne     .cmp
        xor     ah, ah
.cmp:   cmp     al, ah
        jne     .ret
        or      al, al
        jnz     .next
.ret:   ret

; Carry if path1 is no existing directory, on a disk that can be read: that
; is tried, as a root is one anyway, and nobody is asked "Abort, Retry" (an
; extension, for IF DIREXIST A:\).
quietdir:
        mov     byte [failed], 0
        mov     dx, .int24
        mov     ax, 0x2524
        int     0x21
        mov     si, path1
        call    isdir
        jc      .back
        call    dirtoall                ; (path1 has no wildcards: isdir)
        mov     dx, path1
        mov     cx, 0x37
        mov     ah, 0x4E
        DOSCALL
        jnc     .back
        cmp     al, 18                  ; an empty one
        je      .back
        cmp     al, 2
        je      .back
        stc
.back:  rcr     byte [failed], 1        ; either is a no
        push    ds
        mov     ds, [rseg]
        mov     dx, r_int24
        mov     ax, 0x2524
        int     0x21
        pop     ds
        cmp     byte [failed], 1        ; (carry if 0)
        cmc
        ret
.int24: mov     byte [cs:failed], 2     ; fail
        mov     al, 3
        iret

; Carry if the path SI is no existing directory. Asks for the device NUL in
; it, which also works for "A:" and "\"; on a network's drive, where that
; does not work, for its attributes (a root and "" being one). Keeps DI.
isdir:  push    di
        push    si
        mov     di, temp
        call    strcpy
        cmp     di, temp
        je      .name
        mov     al, [di - 1]
        cmp     al, '\'
        je      .name
        cmp     al, ':'
        je      .name
        mov     al, '\'
        stosb
.name:  mov     si, m_nul
        call    strcpy
        pop     si
        mov     dx, temp
        mov     ax, 0x3D00
        DOSCALL
        jc      .attr
        mov     bx, ax
        mov     ah, 0x3E
        int     0x21
        jmp     short .yes
.attr:  mov     di, temp
        call    strcpy
        cmp     di, temp
        je      .yes
        mov     al, [di - 1]
        cmp     al, '\'
        je      .yes
        cmp     al, ':'
        je      .yes
        mov     ax, 0x4300
        DOSCALL
        jc      .ret
        test    cl, 0x10
        jnz     .yes
        stc
        jmp     short .ret
.yes:   clc
.ret:   pop     di
        ret

; Value of the environment variable DS:DI (upper case) at ES:DI. Carry and
; ES = DS if there is none. Keeps BX, SI.
getenv: push    si
        push    ax
        mov     es, [rseg]
        mov     es, [es:0x2C]
        mov     si, di
        call    findenv
        jc      .none
        pop     ax
        pop     si
        ret
.none:  push    cs
        pop     es
        pop     ax
        pop     si
        stc
        ret
; In environment ES find name DS:SI. ES:DI = value and AX = start of the
; entry; or carry and DI = the final zero.
findenv:
        xor     di, di
.entry: mov     ax, di
        cmp     byte [es:di], 0
        je      .none
        push    si
.cmp:   cmp     byte [si], 0
        je      .name
        push    ax
        mov     al, [si]
        cmp     al, [es:di]
        pop     ax
        jne     .differ
        inc     si
        inc     di
        jmp     .cmp
.name:  cmp     byte [es:di], '='
        jne     .differ
        inc     di
        pop     si
        clc
        ret
.differ:
        pop     si
.skip:  inc     di
        cmp     byte [es:di - 1], 0
        jne     .skip
        jmp     .entry
.none:  stc
        ret

; Claim the largest free block, as far as it lies below TRANS: [bufseg],
; [bufsize] bytes. Carry if there is none. Keeps SI, DI.
; BX paragraphs, first fit whatever the strategy, and below TRANS, which
; lies in free memory. AX = segment; carry if there is no such block.
alloc:  push    cx
        push    dx
        push    bx
        mov     ax, 0x5800
        int     0x21
        mov     dx, ax                  ; the strategy we were given
        xor     bx, bx
        mov     ax, 0x5801
        int     0x21
        pop     bx
        push    bx
        mov     ah, 0x48
        int     0x21
        pushf
        push    ax
        mov     bx, dx
        mov     ax, 0x5801
        int     0x21
        pop     ax
        popf
        pop     bx
        jc      .out
        mov     cx, ax
        add     cx, bx
        mov     dx, cs
        cmp     dx, cx
        jae     .out
        push    es
        mov     es, ax
        mov     ah, 0x49
        int     0x21
        pop     es
        mov     ax, 8
        stc
.out:   pop     dx
        pop     cx
        ret

bigalloc:
        mov     bx, 0xFFFF
        mov     ah, 0x48
        int     0x21
        mov     ah, 0x48
        int     0x21
        jc      .ret
        mov     [bufseg], ax
        push    es                      ; Ctrl-C may leave it behind: RES
        mov     es, [rseg]              ; knows it
        mov     [es:r_buf], ax
        pop     es
        mov     cx, cs
        sub     cx, ax
        jbe     .none
        dec     cx
        cmp     cx, bx
        jbe     .fits
        mov     cx, bx
.fits:  cmp     cx, 0x0FE0
        jbe     .small
        mov     cx, 0x0FE0
.small: cmp     cx, 0x40
        jb      .none
        mov     ax, cx
        mov     cl, 4
        shl     ax, cl
        mov     [bufsize], ax
        clc
        ret
.none:  call    bigfree
        stc
.ret:   ret
bigfree:
        push    es
        mov     es, [bufseg]
        mov     ah, 0x49
        int     0x21
        pop     es
bigkept:                                ; done with it either way
        push    es
        mov     es, [rseg]
        mov     word [es:r_buf], 0
        pop     es
        ret

; ---- prompt ------------------------------------------------------------
prompt: mov     di, e_prompt
        call    getenv
        jnc     .have
        mov     di, m_prompt
.have:  ; ES:DI = format
.next:  mov     al, [es:di]
        or      al, al
        jz      .end
        inc     di
        cmp     al, '$'
        je      .code
.char:  call    putc
        jmp     .next
.end:   push    cs
        pop     es
        ret
.code:  mov     al, [es:di]
        or      al, al
        jz      .end
        inc     di
        call    upper
        mov     bx, .codes
.find:  mov     ah, [bx]
        or      ah, ah
        jz      .next
        cmp     ah, al
        je      .simple
        add     bx, 2
        jmp     .find
.simple:
        mov     al, [bx + 1]
        cmp     al, 16
        jae     .char
        cmp     al, 8
        je      .back
        push    es                      ; small numbers are routines
        push    di
        push    cs
        pop     es
        cbw
        mov     bx, ax
        call    [bx + .routines]
        pop     di
        pop     es
        jmp     .next
.back:  mov     al, 8
        call    putc
        mov     al, ' '
        call    putc
        mov     al, 8
        jmp     .char
.codes: db      '$$', 'Q=', 'G>', 'L<', 'B|', 'E', 27, 'H', 8
        db      'P', 0, 'N', 2, 'D', 4, 'T', 6, '_', 10, 'V', 12, 0
.routines:
        dw      showcwd, showdrive, showdate, showtime, 0, crlf, showver
showdrive:
        mov     ah, 0x19
        int     0x21
        add     al, 'A'
        jmp     putc
showver:
        mov     si, m_version
        jmp     puts
showcwd:
        call    showdrive
        mov     al, ':'
        call    putc
        mov     al, '\'
        call    putc
        mov     dl, 0
        mov     si, path2
        mov     ah, 0x47
        DOSCALL
        jc      .ret
        mov     si, path2
        call    puts
.ret:   ret
showdate:
        mov     ah, 0x2A
        int     0x21
        push    cx
        push    dx
        cbw
        mov     si, ax
        shl     si, 1
        shl     si, 1
        add     si, m_days
        call    puts
        mov     al, ' '
        call    putc
        pop     dx
        mov     al, dh
        call    put2
        mov     al, '-'
        call    putc
        mov     al, dl
        call    put2
        mov     al, '-'
        call    putc
        pop     ax
        xor     dx, dx
        mov     cl, 4
        jmp     putnum
showtime:
        mov     ah, 0x2C
        int     0x21
        mov     al, ch
        call    put2
        mov     al, ':'
        call    putc
        mov     al, cl
        call    put2
        mov     al, ':'
        call    putc
        mov     al, dh
        call    put2
        mov     al, '.'
        call    putc
        mov     al, dl
        jmp     put2

%ifndef LITE
; ---- long names ----------------------------------------------------------
; With LFN.KMD (or Windows 95) the file calls go to those of AH=71h, which
; know long names; on a drive without them (7100h) to the old ones. A
; search fills the DTA as AH=4Eh does, with the short name, and lname with
; the long one; its handle is kept in the DTA's first bytes, after 0, FFh,
; "L" (which no pattern the old call keeps there has).

; [lfn] = 1 if there are long names, for the next command
lfncheck:
        push    si
        push    di
        mov     byte [lfn], 0
        mov     si, m_lfnx
        mov     di, lfind
        push    ds
        pop     es
        xor     dx, dx
        mov     ax, 0x71A8              ; asks no disk
        stc
        int     0x21
        jc      .none
        inc     byte [lfn]
.none:  pop     di
        pop     si
        ret

; INT 21h for AH = 39h-3Dh, 41h, 43h, 47h, 4Eh, 4Fh, 56h, 5Bh, 60h:
; the same registers and results, long names where there are
dos:    cmp     byte [lfn], 0
        je      .old
        mov     [lold], ax
        cmp     ah, 0x4E
        je      lfirst
        cmp     ah, 0x4F
        je      lnext
        cmp     ah, 0x3D
        je      lopen
        cmp     ah, 0x3C
        je      lcreate
        cmp     ah, 0x5B
        je      lnew
        cmp     ah, 0x41
        je      ldel
        cmp     ah, 0x43
        je      lattr
        cmp     ah, 0x60
        je      ltrue
        cmp     ah, 0x47
        je      .same
        cmp     ah, 0x56
        je      .same
        cmp     ah, 0x39
        jb      .old
        cmp     ah, 0x3B
        jbe     .same
.old:   int     0x21
        ret
.same:  mov     al, ah                  ; 39h-3Bh, 47h, 56h: the same
        mov     ah, 0x71                ; registers
        stc
        int     0x21
; After the call of AH=71h: done, unless it was 7100h; then the old call
lback:  jnc     .ret
        cmp     ax, 0x7100
        je      .old
        stc
.ret:   ret
.old:   mov     ax, [lold]
        int     0x21
        ret

ldel:   push    si                      ; no wildcards
        xor     si, si
        mov     ax, 0x7141
        stc
        int     0x21
        pop     si
        jmp     lback

lattr:  push    bx                      ; AL to BL
        mov     bl, al
        mov     ax, 0x7143
        stc
        int     0x21
        pop     bx
        jmp     lback

ltrue:  push    cx                      ; as it is, long
        xor     cx, cx
        mov     ax, 0x7160
        stc
        int     0x21
        pop     cx
        jmp     lback

lopen:  push    bx                      ; AL = mode, open only
        push    cx
        push    dx
        push    si
        mov     bl, al
        xor     bh, bh
        xor     cx, cx
        mov     al, 1
        jmp     short lmake
lcreate:
        mov     al, 0x12                ; create, or empty
        jmp     short lnew2
lnew:   mov     al, 0x10                ; create only
lnew2:  push    bx
        push    cx
        push    dx
        push    si
        mov     bx, 2
lmake:  mov     si, dx
        xor     ah, ah
        mov     dx, ax
        mov     ax, 0x716C
        stc
        int     0x21
        pop     si
        pop     dx
        pop     cx
        pop     bx
        jmp     lback

lfirst: test    cl, 8                   ; labels: only the old call
        jnz     dos.old
        push    bx
        push    cx
        push    si
        push    di
        push    es
        mov     si, 1                   ; DOS's times
        push    ds
        pop     es
        mov     di, lfind
        xor     ch, ch
        mov     ax, 0x714E
        stc
        int     0x21
        jc      lfound
        call    lfill
lfound: pop     es
        pop     di
        pop     si
        pop     cx
        pop     bx
        jmp     lback

lnext:  push    bx
        push    cx
        push    si
        push    di
        push    es
        mov     ah, 0x2F
        int     0x21
        call    islfn
        jne     .old
        mov     bx, [es:bx + 4]
        mov     si, 1
        push    ds
        pop     es
        mov     di, lfind
        mov     ax, 0x714F
        stc
        int     0x21
        jnc     .fill
        push    ax                      ; no more: the search is done
        mov     ax, 0x71A1
        int     0x21
        mov     ah, 0x2F
        int     0x21
        mov     byte [es:bx + 1], 0
        pop     ax
        stc
        jmp     lfound
.fill:  mov     ax, bx                  ; the handle again
        call    lfill
        jmp     lfound
.old:   pop     es
        pop     di
        pop     si
        pop     cx
        pop     bx
        jmp     lback.old

; SI = lname if the search in dta found it with long names. Keeps the rest
longname:
        push    es
        push    bx
        push    ds
        pop     es
        mov     bx, dta
        call    islfn
        jne     .short
        mov     si, lname
.short: pop     bx
        pop     es
        ret

; Is DTA ES:BX one of a search with long names? ZF if so
islfn:  cmp     word [es:bx + 1], 0xFF00
        jne     .ret
        cmp     byte [es:bx + 3], 'L'
.ret:   ret

; lfind to the DTA, as AH=4Eh fills it; handle AX. Clears carry
lfill:  push    ax
        mov     ah, 0x2F
        int     0x21
        pop     ax
        mov     word [es:bx + 1], 0xFF00
        mov     byte [es:bx + 3], 'L'
        mov     [es:bx + 4], ax
        mov     al, [lfind]
        mov     [es:bx + 21], al
        mov     ax, [lfind + 20]        ; time and date
        mov     [es:bx + 22], ax
        mov     ax, [lfind + 22]
        mov     [es:bx + 24], ax
        mov     ax, [lfind + 32]        ; size
        mov     [es:bx + 26], ax
        mov     ax, [lfind + 34]
        mov     [es:bx + 28], ax
        mov     si, lfind + 304         ; the short name, if it has
        cmp     byte [si], 0            ; another
        jne     .short
        mov     si, lfind + 44
.short: lea     di, [bx + 30]
        mov     cx, 13
.copy:  lodsb
        call    upper
        stosb
        or      al, al
        loopnz  .copy
        mov     si, lfind + 44
        mov     di, lname
        push    ds
        pop     es
        call    strcpy
        xor     ax, ax
        ret
%endif
