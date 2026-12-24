; SPDX-License-Identifier: GPL-3.0-only
; FOR, as MS-DOS 5 has it and with Windows 2000's switches (an extension
; of ours):
;   FOR [/S] [/D] [/R [path]] %v IN (set) DO command
;   FOR /L %v IN (start,step,end) DO command
;   FOR /F ["options"] %v IN (files | "string" | 'command') DO command
; /S (ours, not Windows'): short names where LFN.KMD would give long ones.
; The names, or a file's lines split into tokens, are gathered first, into
; a context of type 3 behind the command; batchline puts each item into
; the command as it comes to it (forline), with the %~ modifiers, which
; batch files' %0-%9 have too (expand).

; FOR at SI
cmd_for:
        call    lfncheck                ; (not through dispatch)
        xor     ax, ax
        mov     [fflags], al
        mov     [fdir], al
        mov     [fopts], ax
        mov     byte [fn], 1
.switch:
        call    skipblank
        cmp     byte [si], '/'
        jne     .var
        inc     si
        lodsb
        call    upper
        mov     ah, [si]
        call    isblank_ah
        jne     .syntax
        mov     di, .letters
        mov     cx, 5
        repne   scasb
        jne     .syntax
        mov     al, [di + 4]
        or      [fflags], al
        cmp     al, FL_TREE
        je      .root
        cmp     al, FL_LINES
        jne     .switch
        call    skipblank
        cmp     byte [si], '"'
        jne     .switch
        inc     si
        mov     [fopts], si
.opts:  lodsb
        or      al, al
        jz      .syntax
        cmp     al, '"'
        jne     .opts
        mov     byte [si - 1], 0
        jmp     .switch
.root:  call    skipblank               ; /R's directory, if one is given
        mov     al, [si]
        cmp     al, '%'
        je      .switch
        cmp     al, '/'
        je      .switch
        mov     di, fdir
        call    getname_di
        jmp     .switch
.letters:
        db      'SDRLF', FL_SHORT, FL_DIRS, FL_TREE, FL_COUNT, FL_LINES
.syntax:
        mov     si, m_syntax
        jmp     puts
.nomem: mov     si, m_nomem
        jmp     puts
.var:   lodsb
        cmp     al, '%'
        jne     .syntax
        lodsb
        or      al, al                  ; "FOR %" and "FOR % IN": no letter
        jz      .syntax
        call    isblank
        je      .syntax
        mov     [fvar], al
        call    skipblank
        call    getword
        mov     di, w_in
        call    isword
        jne     .syntax
        call    skipblank
        lodsb
        cmp     al, '('
        jne     .syntax
        mov     [args], si              ; the set, to the first ")" that is
        xor     ah, ah                  ; in no quotes (AH: the one we are in)
.paren: lodsb
        or      al, al
        jz      .syntax
        or      ah, ah
        jnz     .inq
        cmp     al, ')'
        je      .closed
        call    fquote
        jne     .paren
        mov     ah, al
        jmp     .paren
.inq:   cmp     al, ah
        jne     .paren
        xor     ah, ah
        jmp     .paren
.closed:
        mov     byte [si - 1], 0
        call    skipblank
        call    getword
        mov     di, w_do
        call    isword
        jne     .syntax
        call    skipblank
        cmp     byte [si], 0
        je      .syntax
        mov     [srcs], si              ; the command
        mov     al, [fflags]            ; /L and /F go with no other but /S
        and     al, ~FL_SHORT
        test    al, FL_COUNT
        jz      .nocount
        cmp     al, FL_COUNT
        jne     .syntax
.nocount:
        test    al, FL_LINES
        jz      .gather
        cmp     al, FL_LINES
        jne     .syntax
        call    fparse
        jc      .syntax
        mov     si, [args]
        call    skipblank
        mov     ah, "'"
        cmp     byte [fbackq], 0
        je      .cmdq
        mov     ah, '`'
.cmdq:  cmp     [si], ah
        jne     .gather
        jmp     fcommand
.gather:
        call    memctx
        jc      .nomem
        mov     byte [es:C_TYPE], 3
        mov     al, [fvar]
        mov     [es:F_VAR], al
        mov     al, [fn]
        mov     [es:F_N], al
        mov     al, [fflags]
        mov     [es:F_FL], al
        mov     di, F_CMD
        mov     si, [srcs]
        call    strcpy
        inc     di
        mov     [es:C_POS], di
        mov     [fpos], di
        mov     byte [ffull], 0
        push    cs
        pop     es
        mov     al, [fflags]
        test    al, FL_COUNT
        jnz     .count
        test    al, FL_LINES
        jnz     .lines
        test    al, FL_TREE
        jnz     .tree
        call    fplain
        jmp     short .done
.lines: call    flines
        jmp     short .done
.tree:  call    ftree
        jmp     short .done
.count: mov     si, [args]              ; start, step, end; 0 where missing
        mov     di, F_CUR
        mov     cx, 3
.num:   call    getlong
        mov     es, [bufseg]
        mov     [es:di], ax
        mov     [es:di + 2], dx
        push    cs
        pop     es
        add     di, 4
        loop    .num
.done:  mov     es, [bufseg]
        mov     di, [fpos]
        jmp     memctx_end

; ZF if AL opens quotes in FOR's set: " with long names or a switch, ' and
; ` with /F
fquote: push    ax
        mov     ah, [fflags]
        or      ah, [lfn]
        cmp     al, '"'
        je      .dq
        test    byte [fflags], FL_LINES
        jz      .no
        cmp     al, "'"
        je      .out
        cmp     al, '`'
        jmp     short .out
.dq:    or      ah, ah
        jz      .no
        cmp     al, al
        jmp     short .out
.no:    or      al, al                  ; (never 0 here)
.out:   pop     ax
        ret

; ---- gathering ---------------------------------------------------------

; The item SI (FL_N strings) into the context, if there is room. Keeps
; BX, CX, SI moves past it.
putitem:
        cmp     byte [ffull], 0         ; full: the rest is left out, as
        jne     .ret                    ; ever
        push    es
        push    di
        push    cx
        mov     es, [bufseg]
        mov     di, [fpos]
        mov     dx, di
        mov     cx, [bufsize]
        sub     cx, 2
        mov     al, 1
        stosb
        mov     ah, [fn]
.str:   cmp     di, cx
        jae     .full
        lodsb
        stosb
        or      al, al
        jnz     .str
        dec     ah
        jnz     .str
        mov     [fpos], di
.out:   pop     cx
        pop     di
        pop     es
.ret:   ret
.full:  mov     [fpos], dx
        mov     byte [ffull], 1
        jmp     .out

; The next item of the set at SI: as typed to fraw, without its quotes to
; fitem; BL = 1 if it has wildcards. Carry at the end of the set.
fnextitem:
        call    skipdelim
        cmp     byte [si], 0
        je      .end
        mov     di, fraw
        mov     bx, fitem
        xor     ah, ah                  ; between quotes
        mov     [fwild], ah
.char:  mov     al, [si]
        or      al, al
        jz      .done
        cmp     al, '"'
        jne     .noq
        call    fquote
        jne     .noq
        xor     ah, 1
        jmp     short .raw
.noq:   or      ah, ah
        jnz     .take
        call    isdelim
        je      .done
.take:  cmp     al, '*'
        je      .wild
        cmp     al, '?'
        jne     .plain
.wild:  mov     byte [fwild], 1
.plain: cmp     bx, fitem + 259
        jae     .raw
        mov     [bx], al
        inc     bx
.raw:   inc     si
        cmp     di, fraw + 259
        jae     .char
        mov     [di], al
        inc     di
        jmp     .char
.done:  mov     byte [di], 0
        mov     byte [bx], 0
        mov     bl, [fwild]
        clc
        ret
.end:   stc
        ret

; FOR [/D] %v IN (set): what has no wildcards as it is, the rest found
fplain: mov     si, [args]
.item:  call    fnextitem
        jc      .ret
        push    si
        or      bl, bl
        jnz     .wild
        mov     si, fraw
        call    putitem
        jmp     short .next
.wild:  mov     si, fitem
        mov     di, fpat
        call    strcpy
        mov     si, fitem               ; the results have its directory
        call    filepart
        mov     cx, si
        sub     cx, fitem
        mov     si, fitem
        mov     di, wlong
        rep     movsb
        mov     byte [di], 0
        mov     si, wlong
        call    fsearch
.next:  pop     si
        jmp     .item
.ret:   ret

; The names that match fpat, behind SI: files, or with /D directories
fsearch:
        mov     [fpre], si
        mov     dx, fpat
        xor     cx, cx                  ; not hidden ones, as MS-DOS
        test    byte [fflags], FL_DIRS
        jz      .first
        mov     cl, 0x10
.first: mov     ah, 0x4E
        call    dos
.found: jc      .ret
        test    byte [fflags], FL_DIRS
        jz      .take
        test    byte [dta + 21], 0x10
        jz      .next
        cmp     byte [dta + 30], '.'
        je      .next
.take:  mov     si, [fpre]
        mov     di, fout
        call    strcpy
        mov     si, dta + 30
        test    byte [fflags], FL_SHORT
        jnz     .short
        call    longname
.short: call    strcpy
        mov     si, fout
        call    putitem
.next:  mov     ah, 0x4F
        call    dos
        jmp     .found
.ret:   ret

; FOR /R [path]: the set in that directory (the current one) and in all
; below it, by name, as DIR /S walks them; full paths
ftree:  mov     si, fdir
        cmp     byte [si], 0
        jne     .root
        mov     si, m_dot
.root:  call    fullpath
        mov     si, tfull
        mov     di, wpath
        call    strcpy
        cmp     byte [di - 1], '\'
        je      .walk
        mov     ax, '\'
        stosw
        dec     di
.walk:  push    di                      ; where its name ends
        call    fdirname
        call    fitems
        pop     di
        push    di
        mov     byte [di], 0            ; none visited yet
.sub:   pop     cx                      ; the next one by name: the least
        push    cx                      ; after the last visited
        sub     cx, wpath
        mov     si, wpath
        mov     di, fpat
        rep     movsb
        mov     si, m_all
        call    strcpy
        mov     byte [sbest], 0
        mov     dx, fpat
        mov     cx, 0x10                ; not into hidden ones, as DIR /S
        mov     ah, 0x4E
        call    dos
        jc      .picked
.cand:  cmp     byte [dta + 30], '.'
        je      .other
        test    byte [dta + 21], 0x10
        jz      .other
        pop     di
        push    di
        mov     si, dta + 30
        call    namecmp
        jbe     .other
        mov     di, sbest
        cmp     byte [di], 0
        je      .best
        mov     si, dta + 30
        call    namecmp
        jae     .other
.best:  mov     si, dta + 30
        mov     di, sbest
        call    strcpy
.other: mov     ah, 0x4F
        call    dos
        jnc     .cand
.picked:
        pop     di
        cmp     byte [sbest], 0
        je      .done
        cmp     di, wpath + 240         ; too deep: not below this one
        jae     .done
        push    di
        mov     si, sbest
        call    strcpy
        mov     ax, '\'
        stosw
        dec     di
        call    .walk
        jmp     .sub
.done:  mov     byte [di], 0
        ret

; wlong = the directory wpath, with long names unless /S
fdirname:
        mov     si, wpath
        mov     di, wlong
        call    strcpy
        cmp     byte [lfn], 0
        je      .ret
        test    byte [fflags], FL_SHORT
        jnz     .ret
        mov     si, wpath
        mov     di, ttmp
        call    strcpy
        cmp     di, ttmp + 3            ; "C:\" keeps its \
        jbe     .root
        mov     byte [di - 1], 0
.root:  mov     si, ttmp
        mov     di, wlong
        mov     cx, 2
        mov     ax, 0x7160
        stc
        int     0x21
        jc      .short
        mov     di, wlong
.end:   cmp     byte [di], 0
        je      .last
        inc     di
        jmp     .end
.last:  cmp     byte [di - 1], '\'
        je      .ret
        mov     ax, '\'
        stosw
.ret:   ret
.short: mov     si, wpath
        mov     di, wlong
        jmp     strcpy

; The set in the directory wpath (wlong for the results): what has no
; wildcards as it is, behind it
fitems: mov     si, [args]
.item:  call    fnextitem
        jc      .ret
        push    si
        or      bl, bl
        jnz     .wild
        mov     si, wlong
        mov     di, fout
        call    strcpy
        mov     si, fitem
        call    strcpy
        mov     si, fout
        call    putitem
        jmp     short .next
.wild:  mov     si, wpath
        mov     di, fpat
        call    strcpy
        mov     si, fitem
        call    filepart                ; its own directory does not count
        call    strcpy
        mov     si, wlong
        call    fsearch
.next:  pop     si
        jmp     .item
.ret:   ret

; ---- FOR /F ------------------------------------------------------------

; FOR /F's options at [fopts] (0 for none). Carry if they are wrong.
fparse: mov     byte [feol], ';'
        xor     ax, ax
        mov     [fskip], ax
        mov     [fbackq], al
        mov     [fstar], al
        mov     word [fmask], 1         ; bit n - 1 for token n
        mov     [fmask + 2], ax
        mov     byte [fmax], 1
        mov     word [fdelims], 0x0920  ; blank and tab
        mov     [fdelims + 2], al
        mov     si, [fopts]
        or      si, si
        jz      .count
.next:  call    skipblank
        cmp     byte [si], 0
        je      .count
        mov     bx, .words
.word:  mov     di, [bx]
        or      di, di
        jz      .bad
        call    kword
        je      .found
        add     bx, 4
        jmp     .word
.found: call    word [bx + 2]
        jnc     .next
.bad:   stc
        ret
.count: mov     ax, [fmask]             ; a variable for each token
        mov     dx, [fmask + 2]
        xor     cl, cl
.bit:   mov     bx, ax
        or      bx, dx
        jz      .counted
        shr     dx, 1
        rcr     ax, 1
        adc     cl, 0
        jmp     .bit
.counted:
        add     cl, [fstar]
        jz      .bad
        mov     [fn], cl
        clc
        ret
.words: dw      w_eol, .eol, w_skip, .skip, w_delims, .delims
        dw      w_tokens, .tokens, w_usebackq, .backq, 0
.eol:   lodsb                           ; "eol=" alone: none
        or      al, al
        jnz     .eolc
        dec     si
.eolc:  mov     [feol], al
        clc
        ret
.skip:  call    getlong
        mov     [fskip], ax
        clc
        ret
.backq: mov     byte [fbackq], 1
        clc
        ret
.delims:                                ; to a blank, which is one of them
        mov     di, fdelims             ; if it ends the options
.delim: lodsb
        or      al, al
        jz      .dend
        cmp     al, ' '
        jne     .dtake
        cmp     byte [si], 0
        jne     .dend
.dtake: cmp     di, fdelims + 62
        jae     .delim
        stosb
        jmp     .delim
.dend:  dec     si
        mov     byte [di], 0
        clc
        ret
.tokens:                                ; n, n-m, ..., and * at the end
        xor     ax, ax
        mov     [fmask], ax
        mov     [fmask + 2], ax
        mov     [fmax], al
.token: cmp     byte [si], '*'
        je      .star
        call    .tnum
        jc      .tbad
        mov     ah, al
        cmp     byte [si], '-'
        jne     .range
        inc     si
        push    ax
        call    .tnum
        pop     dx
        jc      .tbad
        mov     ah, al
        mov     al, dl
.range: cmp     al, ah
        ja      .tbad
.set:   call    .tset
        inc     al
        cmp     al, ah
        jbe     .set
        cmp     byte [si], ','
        jne     .tstar
        inc     si
        jmp     .token
.tstar: cmp     byte [si], '*'
        jne     .tend
.star:  inc     si
        mov     byte [fstar], 1
.tend:  mov     al, [si]
        or      al, al
        jz      .tok
        cmp     al, ' '
        jne     .tbad
.tok:   clc
        ret
.tbad:  stc
        ret
.tnum:  xor     al, al                  ; 1-31 to AL; carry for none
        mov     cl, 0
.digit: mov     dh, [si]
        sub     dh, '0'
        cmp     dh, 9
        ja      .tnend
        inc     si
        inc     cl
        mov     dl, 10
        mul     dl
        add     al, dh
        adc     ah, 0
        cmp     ax, 31
        ja      .tbad
        jmp     .digit
.tnend: or      cl, cl
        jz      .tbad
        or      al, al
        jz      .tbad
        clc
        ret
.tset:  push    ax                      ; token AL wanted
        push    cx
        push    dx
        cmp     al, [fmax]
        jbe     .notmax
        mov     [fmax], al
.notmax:
        mov     cl, al
        dec     cl
        xor     ch, ch
        mov     ax, 1
        xor     dx, dx
        jcxz    .or
.shift: shl     ax, 1
        rcl     dx, 1
        loop    .shift
.or:    or      [fmask], ax
        or      [fmask + 2], dx
        pop     dx
        pop     cx
        pop     ax
        ret

; ZF and SI behind it if the text at SI starts with DI's word (capitals),
; in any case. Keeps BX.
kword:  push    bx
        mov     bx, si
.char:  mov     ah, [di]
        or      ah, ah
        jz      .yes
        mov     al, [si]
        call    upper
        inc     si
        inc     di
        cmp     al, ah
        je      .char
        mov     si, bx
.yes:   pop     bx
        ret

; FOR /F's set: a "string", or files (with usebackq "quoted" if need be)
flines: mov     si, [args]
        call    skipblank
        mov     ah, '"'
        cmp     byte [fbackq], 0
        je      .quote
        mov     ah, "'"
.quote: cmp     [si], ah
        jne     .files
        inc     si
        mov     di, tline
.str:   lodsb
        cmp     al, ah
        je      .strend
        or      al, al
        jz      .strend
        cmp     di, tline + 259
        jae     .str
        stosb
        jmp     .str
.strend:
        mov     byte [di], 0
        jmp     fline
.files: call    skipdelim
        cmp     byte [si], 0
        je      .ret
        mov     di, path1
        xor     ah, ah
.char:  mov     al, [si]
        or      al, al
        jz      .name
        cmp     al, '"'
        jne     .noq
        inc     si
        xor     ah, 1
        jmp     .char
.noq:   or      ah, ah
        jnz     .take
        call    isdelim
        je      .name
.take:  inc     si
        cmp     di, path1 + 127
        jae     .char
        mov     [di], al
        inc     di
        jmp     .char
.name:  mov     byte [di], 0
        push    si
        call    fread
        pop     si
        jnc     .files
.ret:   ret

; The lines of the file path1, each through fline. Carry if it is not there
; (and said so).
fread:  mov     dx, path1
        mov     ax, 0x3D00
        call    dos
        jnc     .open
        jmp     notfound
.open:  mov     [fhandle], ax
        mov     di, tline
.read:  mov     bx, [fhandle]
        mov     dx, iobuf
        mov     cx, 256
        mov     ah, 0x3F
        int     0x21
        jc      .eof
        or      ax, ax
        jz      .eof
        mov     cx, ax
        mov     si, iobuf
.char:  lodsb
        cmp     al, 13
        je      .next
        cmp     al, 10
        je      .eol
        cmp     al, 0x1A
        je      .eof
        cmp     di, tline + 259         ; what does not fit is left out
        jae     .next
        mov     [di], al
        inc     di
.next:  loop    .char
        jmp     .read
.eol:   mov     byte [di], 0
        push    cx
        push    si
        call    fline
        pop     si
        pop     cx
        mov     di, tline
        jmp     .next
.eof:   cmp     di, tline
        je      .close
        mov     byte [di], 0
        call    fline
.close: mov     bx, [fhandle]
        mov     ah, 0x3E
        int     0x21
        clc
        ret

; The line tline, split into the tokens wanted, as an item. Empty lines,
; those with none of the tokens and those starting with eol are left out.
fline:  cmp     word [fskip], 0
        je      .go
        dec     word [fskip]
        ret
.go:    mov     si, tline
        call    .skip
        mov     al, [si]
        or      al, al
        jz      .ret
        cmp     al, [feol]
        je      .ret
        mov     di, ftoks
        xor     bx, bx                  ; BL = token, BH = how many there are
        xor     dl, dl                  ; DL = strings written
        cmp     byte [fmax], 0
        je      .rest
.token: inc     bl
        mov     cx, si                  ; where it starts
.end:   mov     al, [si]
        or      al, al
        jz      .ended
        call    isfdelim
        je      .ended
        inc     si
        jmp     .end
.ended: push    cx                      ; wanted?
        push    ax
        mov     ax, [fmask]
        mov     cx, [fmask + 2]
        push    bx
        xor     bh, bh
.bit:   shr     cx, 1
        rcr     ax, 1
        dec     bx
        jnz     .bit
        pop     bx
        pop     ax
        pop     cx
        jnc     .skipped
        push    si
        mov     ax, si                  ; its end
        mov     si, cx
.copy:  cmp     si, ax
        jae     .copied
        movsb
        jmp     .copy
.copied:
        pop     si
        xor     al, al
        stosb
        inc     dx
        inc     bh
.skipped:
        call    .skip
        cmp     bl, [fmax]
        jae     .rest
        cmp     byte [si], 0
        jne     .token
.rest:  cmp     byte [fstar], 0         ; the rest of the line, as it is
        je      .fill
        cmp     byte [si], 0
        je      .fill
        inc     bh
        call    strcpy
        inc     di
        inc     dx
.fill:  or      bh, bh
        jz      .ret
.pad:   cmp     dl, [fn]                ; the missing ones empty
        jae     .put
        mov     byte [di], 0
        inc     di
        inc     dx
        jmp     .pad
.put:   mov     si, ftoks
        jmp     putitem
.ret:   ret
.skip:  mov     al, [si]                ; delimiters at SI
        or      al, al
        jz      .sret
        call    isfdelim
        jne     .sret
        inc     si
        jmp     .skip
.sret:  ret

; ZF if AL is one of FOR /F's delimiters
isfdelim:
        push    di
        mov     di, fdelims
.next:  cmp     byte [di], 0
        je      .no
        cmp     al, [di]
        je      .out
        inc     di
        jmp     .next
.no:    or      di, di
.out:   pop     di
        ret

; FOR /F with a command: it runs first, into a file of its own as a pipe
; has, and FOR /F then reads that file
fcommand:
        mov     ah, [si]                ; between its quotes
        inc     si
        mov     [fcmd], si
.find:  lodsb
        or      al, al
        jz      .cut
        cmp     al, ah
        jne     .find
        mov     byte [si - 1], 0
.cut:   call    pipectx
        jc      .ret
        mov     si, [fcmd]
        call    strcpy
        mov     al, '>'
        call    makepipe.file
        call    makepipe.eol
        mov     si, w_forf
        call    strcpy
        test    byte [fflags], FL_SHORT
        jz      .opts
        mov     si, w_fors
        call    strcpy
.opts:  mov     si, [fopts]
        or      si, si
        jz      .var
        mov     ax, ' "'
        stosw
        call    strcpy
        mov     al, '"'
        stosb
.var:   mov     ax, ' %'
        stosw
        mov     al, [fvar]
        stosb
        mov     si, w_forin
        call    strcpy
        mov     si, path1
        call    strcpy
        mov     si, w_fordo
        call    strcpy
        mov     si, [srcs]
        call    strcpy
        call    makepipe.eol
        jmp     memctx_end
.ret:   ret

; ---- running -----------------------------------------------------------

; The next line of the FOR context ES to "line". Carry at its end. ES = CS.
forline:
        mov     al, [es:F_VAR]
        mov     [fvar], al
        mov     al, [es:F_N]
        mov     [fn], al
        mov     di, foritem
        test    byte [es:F_FL], FL_DONE
        jnz     .end
        test    byte [es:F_FL], FL_COUNT
        jnz     .count
        mov     si, [es:C_POS]
        cmp     byte [es:si], 1
        jne     .end
        inc     si
        mov     cl, [fn]
.str:   mov     al, [es:si]
        inc     si
        mov     [di], al
        inc     di
        or      al, al
        jnz     .str
        dec     cl
        jnz     .str
        mov     [es:C_POS], si
        jmp     short .fill
.count: mov     ax, [es:F_CUR]
        mov     dx, [es:F_CUR + 2]
        mov     bx, [es:F_END]
        mov     cx, [es:F_END + 2]
        test    byte [es:F_STEP + 3], 0x80
        jnz     .down
        cmp     dx, cx                  ; upwards (or step 0, for ever)
        jg      .end
        jl      .go
        cmp     ax, bx
        ja      .end
        jmp     short .go
.down:  cmp     dx, cx
        jl      .end
        jg      .go
        cmp     ax, bx
        jb      .end
.go:    push    ax
        push    dx
        add     ax, [es:F_STEP]
        adc     dx, [es:F_STEP + 2]
        jno     .next
        or      byte [es:F_FL], FL_DONE ; beyond what 32 bits hold
.next:  mov     [es:F_CUR], ax
        mov     [es:F_CUR + 2], dx
        pop     dx
        pop     ax
        push    es
        push    cs
        pop     es
        call    ltoa
        pop     es
.fill:  mov     si, F_CMD
        mov     di, iobuf
.cmd:   mov     al, [es:si]
        inc     si
        mov     [di], al
        inc     di
        or      al, al
        jnz     .cmd
        push    cs
        pop     es
        call    forsub
        clc
        ret
.end:   push    cs
        pop     es
        stc
        ret

; The command iobuf with FOR's variables from foritem to line, as far as
; it holds
forsub: mov     si, iobuf
        mov     word [tout], line
        mov     word [tlim], line + 254
        mov     word [tcheck], forvar
.next:  lodsb
        or      al, al
        jz      .end
        cmp     al, '%'
        jne     .put
        mov     al, [si]
        cmp     al, '~'
        jne     .plain
        inc     si
        mov     di, [tout]
        call    tilde
        mov     [tout], di
        jnc     .next
        dec     si
        jmp     short .pct
.plain: call    forvar
        jc      .pct
        inc     si
        push    si
        mov     si, dx
        call    tputs
        pop     si
        jmp     .next
.pct:   mov     al, '%'
.put:   call    tput
        jmp     .next
.end:   mov     di, [tout]
        mov     byte [di], 0
        ret

; Is AL one of FOR's variables? DX = its value then; carry if not.
; Keeps AX and the rest.
forvar: push    ax
        push    cx
        push    si
        sub     al, [fvar]
        jb      .no
        cmp     al, [fn]
        jae     .no
        mov     cl, al
        mov     si, foritem
.skip:  or      cl, cl
        jz      .got
.str:   lodsb
        or      al, al
        jnz     .str
        dec     cl
        jmp     .skip
.got:   mov     dx, si
        clc
        jmp     short .out
.no:    stc
.out:   pop     si
        pop     cx
        pop     ax
        ret

; The same for %0-%9 of the batch file running: its value to targ
argvar: push    ax
        sub     al, '0'
        cmp     al, 9
        ja      .no
        push    bx
        push    cx
        push    di
        push    es
        cbw
        mov     cx, ax
        mov     es, [rseg]
        mov     es, [es:r_ctx]
        mov     bx, C_ARGS
.arg:   jcxz    .copy
        cmp     byte [es:bx], 0         ; fewer arguments than that
        je      .copy
.skip:  inc     bx
        cmp     byte [es:bx - 1], 0
        jne     .skip
        dec     cx
        jmp     .arg
.copy:  mov     di, targ
.char:  mov     al, [es:bx]
        inc     bx
        mov     [di], al
        inc     di
        or      al, al
        jnz     .char
        pop     es
        pop     di
        pop     cx
        pop     bx
        mov     dx, targ
        pop     ax
        clc
        ret
.no:    pop     ax
        stc
        ret

; AL at [tout], if there is room
tput:   push    di
        mov     di, [tout]
        cmp     di, [tlim]
        jae     .full
        mov     [di], al
        inc     di
        mov     [tout], di
.full:  pop     di
        ret
tputs:  lodsb                           ; the string SI
        or      al, al
        jz      .ret
        call    tput
        jmp     tputs
.ret:   ret
tpart:  cmp     si, cx                  ; SI up to CX
        jae     .ret
        lodsb
        call    tput
        jmp     tpart
.ret:   ret

; ---- %~ ----------------------------------------------------------------

; The modifiers at SI (behind "%~") and the variable they end in, which
; [tcheck] knows, put in at DI (up to [tlim]) as they say. Carry, SI and DI
; kept, if there is none. As Windows': f d p n x s a t z and $NAME:, in any
; case; the variable is the last letter that can be one.
tilde:  push    es
        push    cs
        pop     es
        mov     [tout], di
        push    si
        xor     ax, ax
        mov     [tbest], ax
        mov     [tenvp], ax
.scan:  mov     al, [si]
        call    word [tcheck]
        jc      .notvar
        mov     [tbest], si
.notvar:
        call    modbit
        jc      .scanned
        inc     si
        jmp     .scan
.scanned:
        cmp     al, '$'
        jne     .pick
        lea     bx, [si + 1]
.name:  inc     si
        mov     al, [si]
        or      al, al
        jz      .pick
        cmp     al, ':'
        jne     .name
        mov     al, [si + 1]
        call    word [tcheck]
        jc      .pick
        mov     [tenvp], bx
        inc     si
        mov     [tbest], si
.pick:  pop     bx
        mov     si, [tbest]
        or      si, si
        jnz     .found
        mov     si, bx
        mov     di, [tout]
        pop     es
        stc
        ret
.found: mov     cx, si                  ; the modifiers end here
        cmp     word [tenvp], 0
        je      .mods
        mov     cx, [tenvp]
        dec     cx
.mods:  xor     dx, dx
.mod:   cmp     bx, cx
        jae     .value
        mov     al, [bx]
        inc     bx
        call    modbit
        or      dx, ax
        jmp     .mod
.value: mov     [tmods], dx
        lodsb
        call    word [tcheck]
        push    si
        call    modify
        pop     si
        mov     di, [tout]
        pop     es
        clc
        ret

; Modifier AL: AX = its bit (M_), or carry and AL kept
modbit: push    cx
        push    di
        mov     ah, al
        call    upper
        mov     di, m_mods
        mov     cx, 9
        repne   scasb
        mov     al, ah
        stc
        jne     .out
        sub     di, m_mods + 1
        mov     cx, di
        mov     ax, 1
        shl     ax, cl
        clc
.out:   pop     di
        pop     cx
        ret

; The value DX as [tmods] and [tenvp] say, to [tout]
modify: mov     si, dx                  ; without its quotes
        mov     di, tval
        cmp     byte [si], '"'
        jne     .copy
        inc     si
.copy:  lodsb
        cmp     di, tval + 259
        jae     .cut
        mov     [di], al
        inc     di
        or      al, al
        jnz     .copy
        dec     di
.cut:   mov     byte [di], 0
        cmp     di, tval
        je      .unq
        cmp     byte [di - 1], '"'
        jne     .unq
        mov     byte [di - 1], 0
.unq:   mov     ax, [tmods]
        cmp     word [tenvp], 0
        jne     .env
        or      ax, ax
        jnz     .mods
        mov     si, tval
        jmp     tputs
.env:   push    ax
        call    pathfind
        pop     ax
        jc      .ret
        or      ax, ax
        jnz     .mods
        mov     al, M_F
.mods:  test    al, M_F | M_D | M_P | M_N | M_X
        jnz     .path
        test    al, M_S                 ; s alone: the whole path, short
        jz      .path
        or      al, M_F
.path:  test    al, M_F
        jz      .full
        or      al, M_D | M_P | M_N | M_X
.full:  mov     [tmods], ax
        mov     si, tval
        call    fullpath
        test    byte [tmods], M_S
        jz      .attr
        cmp     byte [lfn], 0
        je      .attr
        mov     si, tfull
        mov     di, ttmp
        mov     cx, 1
        mov     ax, 0x7160
        stc
        int     0x21
        jc      .attr
        mov     si, ttmp
        mov     di, tfull
        call    strcpy
.attr:  xor     bl, bl                  ; BL = 1: something is out already
        test    word [tmods], M_A | M_T | M_Z
        jz      .parts
        mov     dx, tfull
        call    findone
        mov     bl, 0
        jc      .parts
        test    byte [tmods], M_A
        jz      .time
        mov     si, .attrs              ; d r a h s c o t l, as Windows'
        mov     ah, [dta + 21]
.abit:  lodsb
        or      al, al
        jz      .afill
        mov     dl, al
        lodsb
        test    ah, dl
        jnz     .aput
        mov     al, '-'
.aput:  call    tput
        jmp     .abit
.afill: mov     cx, 4
.dash:  mov     al, '-'
        call    tput
        loop    .dash
        mov     bl, 1
.time:  test    byte [tmods], M_T
        jz      .size
        call    .blank
        mov     ax, [dta + 24]          ; MM-DD-YYYY HH:MM
        push    ax
        mov     cl, 5
        shr     ax, cl
        and     al, 15
        call    .two
        mov     al, '-'
        call    tput
        pop     ax
        push    ax
        and     al, 31
        call    .two
        mov     al, '-'
        call    tput
        pop     ax
        mov     cl, 9
        shr     ax, cl
        add     ax, 1980
        xor     dx, dx
        call    todec
        call    tputs
        mov     al, ' '
        call    tput
        mov     ax, [dta + 22]
        push    ax
        mov     cl, 11
        shr     ax, cl
        call    .two
        mov     al, ':'
        call    tput
        pop     ax
        mov     cl, 5
        shr     ax, cl
        and     al, 63
        call    .two
.size:  test    word [tmods], M_Z
        jz      .parts
        call    .blank
        mov     ax, [dta + 26]
        mov     dx, [dta + 28]
        call    todec
        call    tputs
.parts: test    byte [tmods], M_D | M_P | M_N | M_X
        jz      .ret
        call    .blank
        mov     si, tfull + 2           ; its last \ to BX, last dot to DX
        mov     bx, si
        xor     dx, dx
.find:  lodsb
        or      al, al
        jz      .found
        cmp     al, '\'
        jne     .dot
        mov     bx, si
        xor     dx, dx
.dot:   cmp     al, '.'
        jne     .find
        lea     dx, [si - 1]
        jmp     .find
.found: dec     si                      ; its end
        or      dx, dx
        jnz     .split
        mov     dx, si
.split: push    si
        test    byte [tmods], M_D
        jz      .p
        mov     si, tfull
        lea     cx, [si + 2]
        call    tpart
.p:     test    byte [tmods], M_P
        jz      .n
        mov     si, tfull + 2
        mov     cx, bx
        call    tpart
.n:     test    byte [tmods], M_N
        jz      .x
        mov     si, bx
        mov     cx, dx
        call    tpart
.x:     pop     cx
        test    byte [tmods], M_X
        jz      .ret
        mov     si, dx
        call    tpart
.ret:   ret
.blank: or      bl, bl                  ; a blank between the parts
        mov     bl, 1
        jz      .ret
        mov     al, ' '
        jmp     tput
.two:   aam                             ; AL as two digits
        add     ax, '00'
        xchg    al, ah
        call    tput
        mov     al, ah
        jmp     tput
.attrs: db      0x10, 'd', 0x01, 'r', 0x20, 'a', 0x02, 'h', 0x04, 's', 0

; $NAME:: tval in the directories the variable NAME names, the first one
; that has it, to tval as a full path. Carry if none has.
pathfind:
        cmp     byte [tval], 0
        stc
        je      .ret
        mov     si, [tenvp]
        mov     di, temp
.name:  lodsb
        cmp     al, ':'
        je      .named
        call    upper
        stosb
        jmp     .name
.named: mov     byte [di], 0
        mov     di, temp
        call    getenv
        jc      .ret
.dir:   mov     si, ttmp
.char:  mov     al, [es:di]
        or      al, al
        jz      .dirend
        inc     di
        cmp     al, ';'
        je      .dirend
        cmp     si, ttmp + 250
        jae     .char
        mov     [si], al
        inc     si
        jmp     .char
.dirend:
        cmp     si, ttmp
        je      .none
        cmp     byte [si - 1], '\'
        je      .slash
        mov     byte [si], '\'
        inc     si
.slash: push    di
        push    es
        push    cs
        pop     es
        mov     di, si
        mov     si, tval
        call    strcpy
        mov     dx, ttmp
        mov     ax, 0x4300
        call    dos
        pop     es
        pop     di
        jnc     .found
.none:  cmp     byte [es:di], 0
        jne     .dir
        push    cs
        pop     es
        stc
.ret:   ret
.found: push    cs
        pop     es
        mov     si, ttmp
        mov     di, tval
        call    strcpy
        mov     si, tval
        call    fullpath
        mov     si, tfull
        mov     di, tval
        call    strcpy
        clc
        ret

; The path SI made complete, to tfull: the drive, the current directory
; (with long names where there are), . and .. gone, as Windows' FOR has it;
; nothing need be there
fullpath:
        mov     al, [si]
        cmp     byte [si + 1], ':'
        jne     .cur
        call    upper
        inc     si
        inc     si
        jmp     short .drive
.cur:   mov     ah, 0x19
        int     0x21
        add     al, 'A'
.drive: mov     [tfull], al
        mov     byte [tfull + 1], ':'
        mov     di, ttmp
        cmp     byte [si], '\'
        je      .rest
        push    si
        mov     byte [di], '\'
        mov     dl, al
        sub     dl, '@'
        lea     si, [di + 1]
        mov     ah, 0x47
        call    dos
        jnc     .cwd
        mov     byte [ttmp + 1], 0
.cwd:   pop     si
        mov     di, ttmp
.cend:  inc     di
        cmp     byte [di], 0
        jne     .cend
        mov     byte [di], '\'
        inc     di
.rest:  lodsb
        cmp     di, ttmp + 520
        jae     .over
        mov     [di], al
        inc     di
.over:  or      al, al
        jnz     .rest
        mov     byte [di - 1], 0
        mov     si, ttmp
        mov     di, tfull + 2
.part:  lodsb
        cmp     al, '\'
        je      .part
        or      al, al
        jz      .done
        dec     si
        cmp     al, '.'
        jne     .name
        mov     ah, [si + 1]
        call    .partend
        je      .dot
        cmp     ah, '.'
        jne     .name
        mov     ah, [si + 2]
        call    .partend
        jne     .name
        inc     si                      ; "..": one up
        inc     si
.up:    cmp     di, tfull + 2
        je      .part
        dec     di
        cmp     byte [di], '\'
        jne     .up
        jmp     .part
.dot:   inc     si
        jmp     .part
.name:  mov     al, '\'
.char:  cmp     di, tfull + 258
        jae     .skip
        mov     [di], al
        inc     di
.skip:  lodsb
        cmp     al, '\'
        je      .part
        or      al, al
        jnz     .char
        dec     si
        jmp     .part
.done:  cmp     di, tfull + 2
        je      .root
        cmp     byte [si - 2], '\'      ; it ended in \: so does the path
        jne     .end
.root:  mov     byte [di], '\'
        inc     di
.end:   mov     byte [di], 0
        ret
.partend:                               ; ZF if AH ends a part
        or      ah, ah
        jz      .pret
        cmp     ah, '\'
.pret:  ret

; Search DX once, for whatever it is: carry if it is not there, else the
; DTA as AH=4Eh fills it (a search with long names closed again)
findone:
        mov     cx, 0x16
        mov     ah, 0x4E
        call    dos
        jc      .ret
        push    es
        mov     ah, 0x2F
        int     0x21
        call    islfn
        jne     .old
        mov     bx, [es:bx + 4]
        mov     ax, 0x71A1
        int     0x21
.old:   pop     es
        clc
.ret:   ret

; ---- numbers -----------------------------------------------------------

; A signed number at SI, after blanks and , ; = to DX:AX; 0 if none.
; Keeps BX, CX, DI.
getlong:
        push    bx
        push    cx
        push    di
        call    skipdelim
        xor     ax, ax
        xor     dx, dx
        mov     cl, 0                   ; CL = 1: negative
        cmp     byte [si], '-'
        jne     .plus
        inc     cx
        inc     si
        jmp     short .digit
.plus:  cmp     byte [si], '+'
        jne     .digit
        inc     si
.digit: mov     ch, [si]
        sub     ch, '0'
        cmp     ch, 9
        ja      .end
        inc     si
        shl     ax, 1                   ; times 10
        rcl     dx, 1
        mov     bx, ax
        mov     di, dx
        shl     ax, 1
        rcl     dx, 1
        shl     ax, 1
        rcl     dx, 1
        add     ax, bx
        adc     dx, di
        mov     bl, ch
        xor     bh, bh
        add     ax, bx
        adc     dx, 0
        jmp     .digit
.end:   or      cl, cl
        jz      .ret
        not     dx
        neg     ax
        sbb     dx, -1
.ret:   pop     di
        pop     cx
        pop     bx
        ret

; DX:AX, signed, in decimal to DI; DI ends at its zero
ltoa:   or      dx, dx
        jns     .pos
        mov     byte [di], '-'
        inc     di
        not     dx
        neg     ax
        sbb     dx, -1
.pos:   push    si
        call    todec
        call    strcpy
        pop     si
        ret
