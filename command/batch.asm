; SPDX-License-Identifier: GPL-3.0-only
; Batch files, FOR, pipes and the commands that belong to them.

; Remove the topmost context
popctx: push    es
        push    bx
        push    cx
        mov     es, [rseg]
        mov     bx, [es:r_ctx]
        or      bx, bx
        jz      .none
        push    es
        mov     es, bx
        mov     bx, [es:C_PREV]
        mov     cx, [es:C_TYPE]
        mov     ch, [es:C_ECHO]
        cmp     cl, 2                   ; a pipe: its file goes with it,
        jne     .free                   ; however it ends
        push    ax
        push    dx
        push    si
        push    bx
        push    es
        push    cs
        pop     es
        call    endredir                ; never delete an open file
        pop     ds
        mov     dx, C_TEXT
        mov     ah, 0x41
        int     0x21
        push    ds
        pop     es
        push    cs
        pop     ds
        pop     bx
        pop     si
        pop     dx
        pop     ax
.free:  mov     ah, 0x49
        int     0x21
        pop     es
        mov     [es:r_ctx], bx
        or      cl, cl
        jnz     .none
        mov     [es:r_echo], ch         ; as it was before the batch file
.none:  pop     cx
        pop     bx
        pop     es
        ret
; Remove all contexts: all of this shell's, or those INT 2Eh's line started
popall: push    es
        mov     es, [rseg]
.next:  mov     ax, [floor]
        cmp     [es:r_ctx], ax
        je      .done
        call    popctx
        jmp     .next
.done:  pop     es
        ret
; Remove contexts down to and, if CF is set, including a batch file
popfile:
        push    es
        pushf
.next:  mov     es, [rseg]
        mov     ax, [es:r_ctx]
        cmp     ax, [floor]             ; not below INT 2Eh's caller
        je      .done
        mov     es, ax
        cmp     byte [es:C_TYPE], 0
        je      .file
        call    popctx
        jmp     .next
.file:  popf
        pushf
        jnc     .done
        call    popctx
.done:  popf
        pop     es
        ret

; Run batch file fname, called pname by the user, arguments at SI
startbatch:
        mov     es, [rseg]
        mov     al, [es:r_echo]
        push    ax
        push    cs
        pop     es
        cmp     byte [callflag], 0
        jne     .call
        push    si
        stc                             ; without CALL it replaces this one
        call    popfile
        pop     si
.call:  mov     byte [callflag], 0
        mov     bx, C_SIZE / 16
        call    alloc
        pop     cx
        jc      .nomem
        mov     es, [rseg]
        mov     bx, ax
        xchg    bx, [es:r_ctx]
        xchg    cl, [es:r_echo]         ; the new one goes on with it
        mov     es, ax
        mov     [es:C_ECHO], cl
        mov     [es:C_PREV], bx
        mov     word [es:C_TYPE], 0
        mov     word [es:C_POS], 0
        mov     word [es:C_POS + 2], 0
        mov     byte [es:C_SKIP], 0
        push    si
        mov     si, fname
        mov     di, C_PATH
.path:  lodsb                           ; a path longer than its room will
        cmp     di, C_ARGS - 1          ; not be found
        jae     .pathend
        stosb
        or      al, al
        jnz     .path
.pathend:
        mov     byte [es:di], 0
        mov     si, pname
        mov     di, C_ARGS
        call    strcpy
        inc     di
        pop     si
.arg:   call    skipdelim
        cmp     byte [si], 0
        je      .end
.char:  mov     al, [si]
        call    isdelim
        je      .argend
        stosb
        inc     si
        cmp     di, C_ECHO - 2
        jb      .char
.argend:
        xor     al, al
        stosb
        cmp     di, C_ECHO - 2
        jb      .arg
.end:   xor     al, al
        stosb
        push    cs
        pop     es
        ret
.nomem: mov     si, m_nomem
        jmp     puts

; Next line of the current context to "line", with parameters filled in and
; echoed. Carry if there is none left; the context is gone then.
batchline:
        mov     es, [rseg]
        mov     al, [es:r_echo]
        mov     [cols], al              ; borrowed: echo this line?
        mov     bx, [es:r_ctx]
        mov     es, bx
        cmp     byte [es:C_QUIET], 0
        je      .loud
        mov     byte [cols], 0
.loud:  cmp     byte [es:C_TYPE], 0
        je      .file
        mov     di, [es:C_POS]
        mov     si, line
.mem:   mov     al, [es:di]
        or      al, al
        jz      .memend
        inc     di
        cmp     al, 10
        je      .memend
        cmp     si, line + 254          ; what does not fit is left out
        jae     .mem
        mov     [si], al
        inc     si
        jmp     .mem
.memend:
        mov     byte [si], 0
        mov     [es:C_POS], di
        push    cs
        pop     es
        cmp     si, line
        jne     .have
        jmp     .over
.file:  push    cs
        pop     es
        call    readline                ; to iobuf
        jc      .end
        call    expand                  ; to line
.have:  mov     si, line
        call    skipblank
        mov     al, [si]
        cmp     al, '@'
        je      .silent
        or      al, al
        jz      .silent
        cmp     al, ':'
        je      .silent
        cmp     byte [cols], 0
        je      .silent
        push    si
        call    crlf
        call    prompt
        pop     si
        call    puts
        call    crlf
.silent:
        mov     byte [cols], 0
        clc
        ret
.end:   cmp     byte [cols], 0          ; echo on: the prompt is out
        je      .over                   ; before the end is seen, as
        call    crlf                    ; MS-DOS's shows it
        call    prompt
.over:  call    popctx
        stc
        ret

; Read a line of the batch file to iobuf. Carry at its end.
readline:
        mov     es, [rseg]
        mov     es, [es:r_ctx]
        push    ds
        push    es
        pop     ds
        mov     dx, C_PATH
        mov     ax, 0x3D00
        int     0x21
        pop     ds
        jc      .missing
        mov     bx, ax
        mov     dx, [es:C_POS]
        mov     cx, [es:C_POS + 2]
        mov     ax, 0x4200
        int     0x21
        mov     dx, iobuf
        mov     cx, 256
        mov     ah, 0x3F
        int     0x21
        jnc     .read
        xor     ax, ax                  ; unreadable: the end
.read:  push    ax
        mov     ah, 0x3E
        int     0x21
        pop     cx
        mov     si, iobuf
        mov     di, si
        jcxz    .end
        cmp     byte [es:C_SKIP], 0
        je      .line
.rest:  lodsb                           ; the rest of an overlong line is
        cmp     al, 10                  ; no line of its own (MS-DOS)
        loopne  .rest
        pushf
        mov     ax, si
        sub     ax, iobuf
        add     [es:C_POS], ax
        adc     word [es:C_POS + 2], 0
        popf
        jne     readline
        mov     byte [es:C_SKIP], 0
        jmp     readline
.line:  cmp     byte [si], 0x1A
        je      .end
.next:  lodsb
        cmp     al, 10
        je      .done
        cmp     al, 0x1A
        je      .eof
        cmp     al, 13
        je      .skip
        mov     [di], al
        inc     di
.skip:  loop    .next
        mov     byte [es:C_SKIP], 1     ; no end in sight
        jmp     short .done
.eof:   dec     si
.done:  mov     byte [di], 0
        mov     ax, si
        sub     ax, iobuf
        add     [es:C_POS], ax
        adc     word [es:C_POS + 2], 0
        push    cs
        pop     es
        clc
        ret
.missing:
        push    cs
        pop     es
        mov     si, m_nobatch
        call    puts
.end:   push    cs
        pop     es
        stc
        ret

; iobuf to line: %1, %name%, %%
expand: mov     si, iobuf
        mov     di, line
.next:  lodsb
.have:  cmp     al, '%'
        je      .percent
.store: cmp     di, line + 127          ; MS-DOS's limit for a batch line
        jae     .end
        stosb
        or      al, al
        jnz     .next
        ret
.end:   mov     byte [di], 0
        ret
.percent:
        lodsb
        cmp     al, '%'
        je      .store
        or      al, al
        jz      .store
        cmp     al, '0'
        jb      .name
        cmp     al, '9'
        ja      .name
        sub     al, '0'
        cbw
        mov     cx, ax
        push    si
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
.copy:  mov     al, [es:bx]
        inc     bx
        or      al, al
        jz      .copied
        cmp     di, line + 127
        jae     .copied
        mov     [di], al
        inc     di
        jmp     .copy
.copied:
        push    cs
        pop     es
        pop     si
        jmp     .next
.name:  dec     si                      ; a variable, if there is a second %
        mov     bx, si
        push    di
        mov     di, temp
.char:  lodsb
        or      al, al
        jz      .notvar
        cmp     al, '%'
        je      .var
        call    upper
        stosb
        jmp     .char
.notvar:
        pop     di
        mov     si, bx
        jmp     .next
.var:   mov     byte [di], 0
        mov     di, temp
        call    getenv
        mov     bx, di
        pop     di
        push    si
        jc      .copied
        jmp     .copy

; ---- commands ----------------------------------------------------------

cmd_call:
        call    skipdelim
        mov     byte [callflag], 1
        call    dispatch
        mov     byte [callflag], 0
        ret

cmd_shift:
        mov     es, [rseg]
        mov     ax, [es:r_ctx]
.find:  or      ax, ax
        jz      .ret
        mov     es, ax
        mov     ax, [es:C_PREV]
        cmp     byte [es:C_TYPE], 0
        jne     .find
        push    ds
        push    es
        pop     ds
        mov     si, C_ARGS
        mov     di, si
        cmp     byte [si], 0
        je      .done
.skip:  lodsb
        or      al, al
        jnz     .skip
        mov     cx, C_ECHO
        sub     cx, si
        rep     movsb
.done:  pop     ds
.ret:   push    cs
        pop     es
        ret

cmd_goto:
        call    skipdelim
        cmp     byte [si], ':'
        jne     .name
        inc     si
.name:  mov     di, pname
        call    label8
        clc                             ; a FOR or pipe ends here
        call    popfile
        mov     es, [rseg]
        mov     ax, [es:r_ctx]
        or      ax, ax
        jz      .ret
        mov     es, ax
        mov     word [es:C_POS], 0
        mov     word [es:C_POS + 2], 0
        push    cs
        pop     es
.next:  call    readline
        jc      .none
        mov     si, iobuf
        call    skipblank
        cmp     byte [si], ':'
        jne     .next
        inc     si
        mov     di, temp
        call    label8
        mov     si, temp
        mov     di, pname
        mov     cx, 8
        repe    cmpsb
        jne     .next
.ret:   push    cs
        pop     es
        ret
.none:  call    popctx
        mov     si, m_nolabel
        jmp     puts

label8: call    skipdelim               ; label at SI, 8 characters, to DI
        mov     cx, 8
.next:  mov     al, [si]
        call    isdelim
        je      .pad
        inc     si
        call    upper
        stosb
        loop    .next
        ret
.pad:   xor     al, al
        rep     stosb
        ret

cmd_if: mov     byte [negate], 0
.again: call    skipdelim
        mov     bx, si
        call    getword
        mov     di, w_not
        call    isword
        jne     .cond
        xor     byte [negate], 1
        jmp     .again
.cond:  mov     di, w_errorlevel
        call    isword
        je      .errorlevel
        mov     di, w_exist
        call    isword
        je      .exist
        mov     di, w_direxist
        call    isword
        je      .direxist
        mov     si, bx                  ; two strings
        mov     di, temp
.left:  lodsb
        or      al, al
        jz      .syntax
        cmp     al, '='
        je      .equal
        call    isblank
        je      .lblank
        stosb
        jmp     .left
.lblank:
        call    skipblank
        cmp     byte [si], '='
        jne     .syntax
        inc     si
.equal: cmp     byte [si], '='
        jne     .syntax
        inc     si
        mov     byte [di], 0
        call    skipblank
        mov     di, temp
        xor     bl, bl                  ; different?
.right: mov     al, [si]
        or      al, al
        jz      .rend
        call    isblank
        je      .rend
        inc     si
        cmp     al, [di]
        je      .same
        mov     bl, 1
.same:  cmp     byte [di], 0
        je      .right
        inc     di
        jmp     .right
.rend:  or      bl, [di]
        jmp     short .test             ; ZF set if equal
.syntax:
        mov     si, m_syntax
        jmp     puts
.errorlevel:
        call    skipdelim
        mov     al, [si]                ; no number: false, quietly (MS-DOS)
        sub     al, '0'
        cmp     al, 9
        ja      .no
        xor     bx, bx
.digit: mov     al, [si]
        sub     al, '0'
        cmp     al, 9
        ja      .number
        inc     si
        mov     cl, al
        mov     al, 10
        mul     bl
        add     al, cl
        mov     bl, al
        jmp     .digit
.number:
        mov     es, [rseg]
        cmp     [es:r_level], bl
        push    cs
        pop     es
        mov     al, 0
        jae     .result
        inc     ax
        jmp     short .result
.exist: call    getname
        push    si
        mov     dx, path1
        mov     cx, 0
        mov     ah, 0x4E
        int     0x21
        pop     si
        mov     al, 0
        jnc     .result
        inc     ax
        jmp     short .result
.direxist:
        call    getname
        push    si
        mov     si, path1
        call    isdir
        pop     si
        mov     al, 0
        jnc     .result
        inc     ax
.result:
        or      al, al
.test:  mov     al, 0
        jz      .true
        inc     ax
.true:  cmp     al, [negate]
        jne     .no
        call    skipdelim
        jmp     dispatch
.no:    ret

cmd_echo:
        mov     al, [si]
        or      al, al
        jz      .state
        call    skipblank_echo
        jc      .text
        cmp     byte [si], 0
        je      .state
        push    si
        call    skipblank
        call    getword
        call    skipblank               ; "ECHO OFF " is OFF too
        cmp     byte [si], 0
        pop     si
        jne     .text
        mov     di, w_on
        call    isword
        mov     al, 1
        je      .set
        mov     di, w_off
        call    isword
        mov     al, 0
        je      .set
.text:  call    puts
        jmp     crlf
.set:   mov     es, [rseg]
        mov     [es:r_echo], al
        push    cs
        pop     es
        ret
.state: mov     si, m_echois
        call    puts
        mov     es, [rseg]
        mov     al, [es:r_echo]
        push    cs
        pop     es
onoff:  mov     si, m_on                ; AL = 1 or 0
        or      al, al
        jnz     .say
        mov     si, m_off
.say:   call    puts
        jmp     crlf
skipblank_echo:                         ; one separator after ECHO is dropped;
                                        ; carry after a dot
        mov     al, [si]
        cmp     al, '.'
        je      .text
        inc     si
        cmp     byte [si], 0
        je      .ret
        push    si                      ; only blanks: same as nothing
        call    skipblank
        cmp     byte [si], 0
        pop     si
        jne     .ret
        mov     si, m_nothing
.ret:   ret
.text:  inc     si                      ; "ECHO." always prints a line,
        cmp     byte [si], 0            ; even "ECHO.ON" (carry: text)
        stc
        jne     .ret
        add     sp, 2
        jmp     crlf

cmd_pause:
        mov     si, m_pause
        call    puts
        mov     ax, 0x0C08
        int     0x21
        or      al, al
        jnz     .done
        mov     ah, 8
        int     0x21
.done:  jmp     crlf

; ---- lines in memory ---------------------------------------------------

; Start a memory context in the largest free block. ES:DI = room for text.
; Carry if there is no memory.
memctx: call    bigalloc
        jc      .ret
        mov     es, [bufseg]
        mov     di, C_TEXT
        mov     word [es:C_TYPE], 1
        mov     word [es:C_POS], C_TEXT
.ret:   ret
; Finish it at ES:DI and make it the current one
memctx_end:
        call    bigkept                 ; it lives on as the context
        xor     al, al
        stosb
        mov     bx, di
        add     bx, 15
        mov     cl, 4
        shr     bx, cl
        mov     ah, 0x4A
        int     0x21
        mov     ax, es
        mov     es, [rseg]
        mov     bx, ax
        xchg    bx, [es:r_ctx]
        mov     es, ax
        mov     [es:C_PREV], bx
        push    cs
        pop     es
        ret

; Look for a | in the line at SI. DI = its place; carry if there is none.
findpipe:
        mov     di, si
        xor     ah, ah
.next:  mov     al, [di]
        or      al, al
        jz      .none
        cmp     al, '"'
        jne     .noquote
        xor     ah, 1
.noquote:
        cmp     al, '|'
        jne     .no
        or      ah, ah
        jz      .found
.no:    inc     di
        jmp     .next
.none:  stc
        ret
.found: clc
        ret

; "a | b" becomes two lines, a>file and <file b; the file goes with them
makepipe:
        mov     byte [di], 0
        inc     di
        mov     [args], di
        push    si
        mov     bl, 0                   ; BL = 1: the root of this drive
        mov     di, e_temp              ; %TEMP%, or the root directory
        call    getenv
        mov     si, path1
        jc      .nodir
.dir:   mov     al, [es:di]
        mov     [si], al
        or      al, al
        jz      .dirend
        inc     di
        inc     si
        cmp     si, path1 + 60
        jb      .dir
.dirend:
        cmp     si, path1
        je      .nodir
        cmp     byte [si - 1], '\'
        je      .name
        mov     byte [si], '\'
        inc     si
        jmp     short .name
.nodir: mov     bl, 1                   ; with its letter: the command may
        mov     ah, 0x19                ; change drives
        int     0x21
        add     al, 'A'
        mov     si, path1
        mov     [si], al
        mov     word [si + 1], ':\'
        add     si, 3
.name:  mov     byte [si], 0
        push    cs
        pop     es
        push    bx                      ; a name of its own: a COMMAND /C
        mov     dx, path1               ; inside a pipe makes pipes too
        xor     cx, cx
        mov     ah, 0x5A
        int     0x21
        pop     bx
        jnc     .made
        or      bl, bl
        jz      .nodir                  ; no use of %TEMP%: the root
        pop     si
        mov     si, m_cannotcreate
        jmp     puts
.made:  mov     bx, ax
        mov     ah, 0x3E
        int     0x21
        call    memctx
        pop     si
        jc      .nomem
        mov     word [es:C_TYPE], 0x0102 ; a pipe, quiet
        push    si
        mov     si, path1               ; its file comes first
        call    strcpy
        inc     di
        mov     [es:C_POS], di
        pop     si
        call    strcpy
        mov     al, '>'
        call    .file
        call    .eol
        mov     al, '<'                 ; in front, as b may have a | too
        call    .file
        mov     al, ' '
        stosb
        mov     si, [args]
        call    strcpy
        call    .eol
        jmp     memctx_end
.nomem: mov     si, m_nomem
        jmp     puts
.file:  stosb
        mov     si, path1
        jmp     strcpy
.eol:   mov     al, 10
        stosb
        ret

; FOR %x IN (list) DO command: one line for each item
cmd_for:
        call    skipblank
        lodsb
        cmp     al, '%'
        jne     .syntax
        lodsb
        or      al, al                  ; "FOR %" and "FOR % IN": no letter
        jz      .syntax
        call    isblank
        je      .syntax
        mov     [cols], al              ; the variable's letter
        call    skipblank
        call    getword
        mov     di, w_in
        call    isword
        jne     .syntax
        call    skipblank
        lodsb
        cmp     al, '('
        jne     .syntax
        mov     [args], si              ; the list
.paren: lodsb
        or      al, al
        jz      .syntax
        cmp     al, ')'
        jne     .paren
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
        call    memctx
        jc      .nomem
.item:  mov     si, [args]
        call    skipdelim
        cmp     byte [si], 0
        je      .end
        mov     bx, path2               ; next item to path2
        mov     byte [wild], 0
.char:  mov     al, [si]
        call    isdelim
        je      .itemend
        cmp     al, '*'
        je      .wild
        cmp     al, '?'
        jne     .plain
.wild:  mov     byte [wild], 1
.plain: mov     [bx], al
        inc     bx
        inc     si
        jmp     .char
.itemend:
        mov     byte [bx], 0
        mov     [args], si
        cmp     byte [wild], 0
        jne     .files
        mov     si, path2
        call    .line
        jmp     .item
.files: mov     dx, path2
        xor     cx, cx
        mov     ah, 0x4E
        int     0x21
.found: jc      .item
        push    es
        push    di
        push    cs
        pop     es
        mov     si, path2               ; its directory and the name found
        mov     di, path1
        call    strcpy
        mov     si, path1
        call    filepart
        mov     di, si
        mov     si, dta + 30
        call    strcpy
        pop     di
        pop     es
        mov     si, path1
        call    .line
        mov     ah, 0x4F
        int     0x21
        jmp     .found
.end:   jmp     memctx_end
.syntax:
        mov     si, m_syntax
        jmp     puts
.nomem: mov     si, m_nomem
        jmp     puts
.line:  mov     ax, [bufsize]           ; the command with SI for %x
        sub     ax, 600
        cmp     di, ax
        jae     .full
        lea     bx, [di + 254]          ; no line longer than "line" holds
        mov     dx, si
        mov     si, [srcs]
.copy:  lodsb
        or      al, al
        jz      .eol
        cmp     al, '%'
        jne     .store
        mov     ah, [si]
        cmp     ah, [cols]
        jne     .store
        inc     si
        push    si
        mov     si, dx
.item1: lodsb                           ; the item, as far as it fits
        or      al, al
        jz      .itemok
        call    .put
        jmp     .item1
.itemok:
        pop     si
        jmp     .copy
.store: call    .put
        jmp     .copy
.put:   cmp     di, bx
        jae     .putret
        stosb
.putret:
        ret
.eol:   mov     al, 10
        stosb
.full:  ret
