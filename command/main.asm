; SPDX-License-Identifier: GPL-3.0-only
; Main loop, redirection, running programs.
; DS = ES = SS = CS here, unless a routine says otherwise.

t_entry:                                ; BX = segment of RES
        cli
        mov     ax, cs
        mov     ss, ax
        mov     sp, t_stack
        sti
        mov     ds, ax
        mov     es, ax
        cld
        mov     di, bss_begin
        mov     cx, bss_end
        sub     cx, di
        xor     al, al
        rep     stosb
        mov     [rseg], bx
        mov     es, bx
        test    byte [es:r_flags], F_2ENEW
        jz      .old2e
        call    int2e_begin
.old2e: mov     es, [rseg]
        test    byte [es:r_flags], F_2E
        jz      .no2e
        les     di, [es:r_2esp]
        mov     ax, [es:di + S_CTX]
        mov     [floor], ax
.no2e:  push    cs
        pop     es
        mov     bx, [rseg]
        push    ds
        mov     ds, bx
        xor     ax, ax
        xchg    ax, [r_buf]             ; a buffer Ctrl-C left behind
        or      ax, ax
        jz      .nobuf
        mov     es, ax
        mov     ah, 0x49
        int     0x21
        push    cs
        pop     es
.nobuf: pop     ds
        push    bx
        mov     bx, 19                  ; and files it left open: between
.close: mov     ah, 0x3E                ; commands we have none past 4
        int     0x21
        dec     bx
        cmp     bx, 5
        jae     .close
        pop     bx
        mov     dx, dta
        mov     ah, 0x1A
        int     0x21
        push    ds                      ; every time: Abort resets them
        mov     ds, bx
        mov     dx, r_int23
        mov     ax, 0x2523
        int     0x21
        mov     dx, r_int24
        mov     ax, 0x2524
        int     0x21
        pop     ds
        call    endredir
        call    lhend
        mov     es, [rseg]
        cmp     byte [es:r_break], 0
        je      .nobreak
        mov     byte [es:r_break], 0
        cmp     word [es:r_ctx], 0
        je      .nobreak
.ask:   mov     si, m_terminate
        call    yesno
        jc      .nobreak
        call    popall
.nobreak:
        mov     es, [rseg]
        mov     ax, [es:r_error]
        mov     word [es:r_error], 0
        or      ax, ax
        jz      .noerror
        mov     si, m_toobig
        cmp     ax, 8
        je      .error
        mov     si, m_cannotrun
.error: call    puts
.noerror:
        cmp     byte [es:r_first], 0
        je      mainloop
        mov     byte [es:r_first], 0
        call    startup

mainloop:
        mov     sp, t_stack
        mov     byte [withonce], 0
        push    cs
        pop     es
        call    endredir
        mov     es, [rseg]
        test    byte [es:r_flags], F_2E
        jz      .no2e
        mov     ax, [floor]             ; a batch file its line started
        cmp     ax, [es:r_ctx]          ; runs to its end first
        jne     .batch
        test    byte [es:r_flags], F_2ERUN
        jnz     .line
        jmp     int2e_end
.line:  and     byte [es:r_flags], ~F_2ERUN
        push    cs
        pop     es
        jmp     .run
.no2e:  cmp     word [es:r_ctx], 0
        jne     .batch
        test    byte [es:r_flags], F_ONCE
        jz      .keyboard
        jmp     leave
.keyboard:
        mov     al, [es:r_flags]
        and     byte [es:r_flags], ~F_EMPTY
        cmp     byte [es:r_echo], 0
        push    cs
        pop     es
        je      .read                   ; ECHO OFF hides the prompt, too
        test    al, F_EMPTY             ; after an empty line no blank one
        jnz     .prompt
        call    crlf
.prompt:
        call    prompt
.read:
        mov     byte [inbuf], 128       ; (DOSKEY wants 128)
        push    es
        mov     ax, 0x4800              ; DOSKEY there? It reads the line
        int     0x2F                    ; (ES = its segment)
        pop     es
        or      al, al
        jz      .dos
        mov     dx, inbuf
        mov     ax, 0x4810
        int     0x2F
        or      ax, ax
        jz      .typed
.dos:   mov     dx, inbuf
        mov     ah, 0x0A
        int     0x21
.typed:
        call    crlf
        mov     si, inbuf + 2
        mov     bl, [inbuf + 1]
        xor     bh, bh
        or      bl, bl
        jnz     .some
        mov     es, [rseg]
        or      byte [es:r_flags], F_EMPTY
        push    cs
        pop     es
.some:  mov     byte [si + bx], 0
        mov     di, line
        call    strcpy
        jmp     short .run
.batch: push    cs
        pop     es
        call    batchline               ; next line to "line", echoed
        jc      mainloop                ; the batch file has ended
.run:   mov     si, line
        call    execute
        jmp     mainloop

; First start: keep only RES and make an environment with room to grow. This
; runs at the top of memory, so the new block cannot hit running code.
ENVSIZE equ     512                     ; unless told otherwise by /E:
startup:
        call    envoption
        mov     es, [rseg]
        mov     bx, R_PARAS
        mov     ah, 0x4A
        int     0x21
        mov     bx, [envparas]
        call    alloc
        jc      .noenv
        push    ds
        mov     ds, [rseg]
        mov     bx, [0x2C]
        mov     [0x2C], ax
        mov     es, ax
        xor     di, di
        mov     cl, 4
        mov     dx, [cs:envparas]
        shl     dx, cl
        mov     cx, dx
        dec     dx                      ; DX = where the last zero goes
        xor     al, al
        rep     stosb
        or      bx, bx
        jz      .noold
        mov     ds, bx
        xor     si, si
        xor     di, di
.env:   cmp     byte [si], 0
        je      .envend
        mov     cx, di                  ; where this one starts
.char:  cmp     di, dx
        jae     .cut
        lodsb
        stosb
        or      al, al
        jnz     .char
        jmp     .env
.cut:   xchg    cx, di                  ; one that does not fit goes, so
        sub     cx, di                  ; that two zeros end the rest
        xor     al, al
        rep     stosb
.envend:
        mov     es, bx                  ; the old copy is ours to free
        mov     ah, 0x49
        int     0x21
.noold: pop     ds
.noenv:                                 ; now our own command line
        push    cs
        pop     es
        push    ds
        mov     ds, [rseg]
        mov     si, 0x81
        mov     di, line
        mov     bl, [0x80]
        xor     bh, bh
        mov     cx, bx
        rep     movsb
        pop     ds
        mov     byte [di], 0
        mov     si, line
.next:  lodsb
        or      al, al
        jz      .interactive
        cmp     al, '/'
        jne     .next
        lodsb
        call    upper
        mov     es, [rseg]
        cmp     al, 'P'
        jne     .notp
        or      byte [es:r_flags], F_PERM
.notp:  cmp     al, '?'
        jne     .notq
        or      byte [es:r_flags], F_ONCE
        push    cs
        pop     es
        mov     si, w_command
        mov     di, word11
        call    strcpy
        mov     ax, startup
        jmp     helpfor
.notq:  cmp     al, 'C'
        jne     .next
        or      byte [es:r_flags], F_ONCE
        push    cs
        pop     es
        mov     di, temp                ; execute wants it in "line"
        call    strcpy
        mov     si, temp
        mov     di, line
        call    strcpy
        mov     si, line
        call    execute
        jmp     mainloop
.interactive:
        mov     es, [rseg]
        test    byte [es:r_flags], F_PERM
        push    cs
        pop     es
        jz      .hello
        push    ds                      ; the primary shell takes INT 2Eh
        mov     ds, [rseg]
        mov     dx, r_int2e
        mov     ax, 0x252E
        int     0x21
        pop     ds
        mov     si, m_autoexec
        mov     di, pname
        call    strcpy
        mov     si, m_autoexec
        mov     di, fname
        call    strcpy
        mov     dx, fname
        call    isfile
        jc      .hello
        mov     si, m_nothing
        jmp     startbatch
.hello: ret

; [envparas] from /E:bytes on our command line, which ends at /C
envoption:
        mov     word [envparas], ENVSIZE / 16
        mov     es, [rseg]
        mov     si, 0x81
        mov     cl, [es:0x80]           ; a tail need not end in CR
        xor     ch, ch
        add     cx, si
.next:  cmp     si, cx
        jae     .ret
        mov     al, [es:si]
        inc     si
        cmp     al, 13
        je      .ret
        cmp     al, '/'
        jne     .next
        mov     al, [es:si]
        call    upper
        cmp     al, 'C'
        je      .ret
        cmp     al, 'E'
        jne     .next
        cmp     byte [es:si + 1], ':'
        jne     .next
        inc     si
        inc     si
        xor     ax, ax
        xor     bx, bx
.digit: mov     bl, [es:si]
        sub     bl, '0'
        cmp     bl, 9
        ja      .end
        inc     si
        cmp     ax, 3276
        ja      .ret
        mov     dx, 10
        mul     dx
        add     ax, bx
        jmp     .digit
.end:   cmp     ax, 160                 ; the limits of MS-DOS
        jb      .ret
        cmp     ax, 32768 - 16
        ja      .ret
        add     ax, 15
        mov     cl, 4
        shr     ax, cl
        mov     [envparas], ax
.ret:   ret

; EXIT, and the end of COMMAND /C
cmd_exit:
        mov     es, [rseg]
        test    byte [es:r_flags], F_PERM | F_2E
        jz      leave
        ret
leave:  call    endredir                ; "EXIT > FILE" leaves nothing open
        call    popall
        mov     es, [rseg]
        mov     ax, [es:r_parent]
        mov     [es:0x16], ax
        mov     ax, [es:r_int22]
        mov     [es:0x0A], ax
        mov     ax, [es:r_int22 + 2]
        mov     [es:0x0C], ax
        mov     al, [es:r_level]
        mov     ah, 0x4C
        int     0x21

; ---- INT 2Eh ------------------------------------------------------------

; A program called INT 2Eh: become the shell again, its line in "line". Its
; DTA, PSP, INT 22h-24h and our PSP's saved stack go on its stack, to come
; back when the line (and a batch file it started) has run.
int2e_begin:
        mov     ah, 0x2F
        int     0x21
        mov     dx, es                  ; DX:CX = its DTA
        mov     cx, bx
        mov     ah, 0x51
        int     0x21                    ; BX = its PSP
        push    ds
        mov     ds, [rseg]
        and     byte [r_flags], ~F_2ENEW
        or      byte [r_flags], F_2ERUN
        sub     word [r_2esp], S_SIZE
        les     di, [r_2esp]
        xchg    ax, cx
        stosw
        xchg    ax, dx
        stosw
        xchg    ax, bx
        stosw
        mov     si, 0x2E
        movsw
        movsw
        mov     ax, [r_ctx]
        stosw
        xor     ax, ax
        mov     [r_level], ax           ; BX: what the line ran, or 0
        xchg    al, [r_child]           ; Ctrl-C is ours until it returns
        stosw
        xor     ax, ax
        mov     ds, ax
        mov     si, 0x22 * 4
        mov     cx, 6
        rep     movsw
        lds     si, [es:di]             ; its line
        push    cs
        pop     es
        mov     di, line
        lodsb
        mov     cl, al
.copy:  jcxz    .end
        lodsb
        cmp     al, 13
        je      .end
        stosb
        dec     cx
        jmp     .copy
.end:   mov     byte [es:di], 0
        pop     ds
        mov     bx, [rseg]              ; handles and children are ours
        mov     ah, 0x50
        int     0x21
        ret

; The line has run: back to the program, as it was
int2e_end:
        mov     ds, [rseg]
        les     di, [r_2esp]
        push    ds
        lds     dx, [es:di + S_DTA]
        mov     ah, 0x1A
        int     0x21
        pop     ds
        mov     bx, [es:di + S_PSP]
        mov     ah, 0x50
        int     0x21
        mov     ax, [es:di + S_STACK]   ; after the last INT 21h of ours
        mov     [0x2E], ax
        mov     ax, [es:di + S_STACK + 2]
        mov     [0x30], ax
        mov     al, [es:di + S_CHILD]
        mov     [r_child], al
        and     byte [r_flags], ~F_2E
        mov     word [r_top], r_stack
        cli
        push    es
        pop     ds
        lea     si, [di + S_VECS]
        xor     ax, ax
        mov     es, ax
        mov     di, 0x22 * 4
        mov     cx, 6
        rep     movsw
        mov     ax, ds
        mov     ss, ax
        lea     sp, [si + 4]            ; past its DS:SI
        mov     ds, [cs:rseg]
        mov     bl, [r_level]
        xor     bh, bh
        xor     ax, ax
        iret

; ---- running one line --------------------------------------------------

; Execute the command at SI, which lies in "line"
execute:
        call    skipblank
        cmp     byte [si], '@'
        jne     .at
        inc     si
        call    skipblank
.at:    cmp     byte [si], 0
        je      .ret
        cmp     byte [si], ':'
        je      .ret
        mov     bx, si                  ; REM too: its pipes and redirections
        call    getword                 ; work, "REM > X" empties X (MS-DOS 5)
        mov     di, w_for               ; takes the rest of the line as it is
        call    isword
        jne     .notfor
        call    skipblank
        cmp     word [si], '/?'         ; (that one is for the dispatcher)
        je      .notfor
        jmp     cmd_for
.notfor:
        mov     si, bx
        call    findpipe
        jc      .nopipe
        jmp     makepipe
.nopipe:
        call    redirect
        jc      .ret
        jmp     dispatch
.ret:   ret

; LH, LOADHIGH: the command at SI with upper memory linked in and taken
; first, as MS-DOS 5 does it. Set back here, or when TRANS starts again
; after a program.
cmd_lh: mov     es, [rseg]
        mov     ax, 0x5800
        int     0x21
        mov     [es:r_lhstrat], al
        mov     ax, 0x5802
        int     0x21
        mov     [es:r_lhlink], al
        mov     byte [es:r_lh], 1
        mov     ax, 0x5803              ; (none: only the strategy)
        mov     bx, 1
        int     0x21
        mov     ax, 0x5801
        mov     bx, 0x80
        int     0x21
        push    ds
        pop     es
        call    dispatch
lhend:  push    es
        mov     es, [rseg]
        cmp     byte [es:r_lh], 0
        je      .ret
        mov     byte [es:r_lh], 0
        mov     bl, [es:r_lhstrat]
        xor     bh, bh
        mov     ax, 0x5801
        int     0x21
        mov     bl, [es:r_lhlink]
        mov     ax, 0x5803
        int     0x21
.ret:   pop     es
        ret

; Run the command at SI; pipes and redirection have been dealt with
dispatch:
%ifndef LITE
        call    lfncheck
%endif
        call    skipblank
        cmp     byte [si], '@'
        jne     .at
        inc     si
        jmp     dispatch
.at:    mov     al, [si]
        or      al, al
        jz      .ret
        cmp     byte [si + 1], ':'
        jne     .nodrive
        mov     ah, [si + 2]
        call    isblank_ah
        jne     .nodrive
        call    upper
        sub     al, 'A'
        mov     dl, al
        mov     bl, al
        mov     ah, 0x0E
        int     0x21
        mov     ah, 0x19
        int     0x21
        cmp     al, bl
        je      .ret
        mov     si, m_baddrive
        jmp     puts
.ret:   ret
.nodrive:
        mov     bx, si
        call    getword                 ; SI = what follows it
        cmp     byte [word11], 0
        je      .external
        cmp     byte [si], '.'          ; "CD.." and "ECHO." but not "DIR.COM"
        jne     .internal
        mov     di, w_echo              ; and "ECHO.ON" too (MS-DOS)
        call    isword
        je      .internal
        mov     al, [si + 1]
        call    isletter
        je      .external
.internal:
        mov     di, commands
.next:  cmp     byte [di], 0
        je      .external
        call    isword
        je      .found
.skip:  inc     di
        cmp     byte [di - 1], 0
        jne     .skip
        inc     di
        inc     di
        jmp     .next
.found: cmp     byte [di], 0
        lea     di, [di + 1]
        jne     .found
        call    wantshelp               ; "/?"
        jne     .run
        mov     ax, [di]
        jmp     helpfor
.run:
        cmp     di, files_end           ; the drives they name must exist,
        jb      .files                  ; as MS-DOS checks first
        cmp     word [di], cmd_vol
        jne     .go
.files: call    drives
        jnc     .go
        mov     si, m_baddrive          ; to standard error, as MS-DOS does
        jmp     errputs
.go:    jmp     [di]
.external:
        mov     si, bx

; Start the program or batch file named at SI
run:    mov     di, pname
%ifndef LITE
        xor     ah, ah                  ; with long names "A B" is one
%endif
.copy:  mov     al, [si]
%ifndef LITE
        or      al, al
        jz      .end
        cmp     byte [lfn], 0
        je      .delim
        cmp     al, '"'
        jne     .inq
        inc     si
        xor     ah, 1
        jmp     .copy
.inq:   or      ah, ah
        jnz     .take
%endif
.delim: call    isdelim
        je      .end
        cmp     al, '/'
        je      .end
.take:  inc     si
        cmp     di, pname + 127
        jae     .copy
        stosb
        jmp     .copy
.end:   mov     byte [di], 0
        cmp     byte [pname], 0
        je      .bad
        mov     [args], si
        call    resolve
        jnc     .found
.bad:   mov     si, m_badcommand
        jmp     puts
.found: cmp     al, 'X'
        je      runwith
        cmp     al, 'B'
        jne     .program
        mov     si, [args]
        jmp     startbatch
.program:
        mov     byte [callflag], 0
        ; command tail and the two old file control blocks, in our PSP
        mov     es, [rseg]
        mov     si, [args]
        mov     di, 0x81
        xor     cx, cx
.tail:  lodsb
        or      al, al
        jz      .tailend
        stosb
        inc     cx
        cmp     cl, 126
        jb      .tail
.tailend:
        mov     byte [es:di], 13
        mov     [es:0x80], cl
        mov     di, 0x5C
        mov     cx, 18
        xor     ax, ax
        rep     stosw
        mov     si, [args]
        mov     di, 0x5C
        call    .fcb                    ; the second: where that one ends
        mov     di, 0x6C
        call    .fcb
        mov     ax, r_exec
        push    es
        push    ax
        mov     dx, fname
        retf
.fcb:   lodsb                           ; blanks and , ; = before it
        cmp     al, ' '
        je      .fcb
        cmp     al, 9
        je      .fcb
        cmp     al, ','
        je      .fcb
        cmp     al, ';'
        je      .fcb
        cmp     al, '='
        je      .fcb
        dec     si
        cmp     al, '/'                 ; a switch: its letter is the name
        jne     .parse
        inc     si
        lodsb
        or      al, al
        jnz     .letter
        dec     si
        mov     al, ' '
.letter:
        call    upper
        mov     byte [es:di], 0
        inc     di
        stosb
        mov     al, ' '
        mov     cx, 10
        rep     stosb
        ret
.parse: mov     ax, 0x2901
        int     0x21
        ret

; Find the program [pname]: full path to fname, AL = first letter of its
; extension, or X for one of EXECUTEWITH (program at [withptr] in the
; environment). Carry if there is none.
resolve:
        mov     si, pname
        xor     bx, bx                  ; BL = path given, BH = extension
.scan:  lodsb
        or      al, al
        jz      .scanned
        cmp     al, '.'
        jne     .notdot
        mov     bh, 1
        cmp     byte [si], '.'          ; ".."
        jne     .scan
        inc     si
        mov     bh, 0
        jmp     .scan
.notdot:
        cmp     al, '*'
        je      .fail
        cmp     al, '?'
        je      .fail
        cmp     al, ':'
        je      .path
        cmp     al, '\'
        jne     .scan
.path:  mov     bl, 1
        mov     bh, 0
        jmp     .scan
.scanned:
        mov     byte [path1], 0         ; first: as it was typed
        call    .try
        jnc     .ret
        or      bl, bl
        jnz     .fail
        mov     di, e_path
        call    getenv                  ; ES:DI = value of PATH
        jc      .fail
.dir:   call    nextdir
        jz      .nodir
        push    es
        push    di
        push    cs
        pop     es
        call    .try
        pop     di
        pop     es
        jnc     .found
.nodir: cmp     byte [es:di], 0
        jne     .dir
.fail:  push    cs
        pop     es
        stc
.ret:   ret
.found: push    cs
        pop     es
        ret

.try:   ; path1 + pname, with extension or with the three usual ones
        mov     si, path1
        mov     di, path2
        call    strcpy
        mov     si, pname
        call    strcpy                  ; DI = the final zero
        cmp     di, path2 + 124         ; no room for ".COM": no such file
        jae     .no
        or      bh, bh
        jz      .noext
        mov     si, di                  ; given: which one is it?
.dot:   dec     si
        cmp     byte [si], '.'
        jne     .dot
        inc     si
        push    di
        mov     di, w_exts
.known: inc     di
        call    sameext
        je      .isknown
        add     di, 4
        cmp     byte [di], 0
        jne     .known
        mov     word [withpos], 0
.with:  call    withnext
        jc      .notwith
        mov     di, withext
        call    sameext
        jne     .with
        pop     di
        mov     al, 'X'
        jmp     short .exists
.isknown:
        mov     al, [di]
        pop     di
        jmp     short .exists
.notwith:
        pop     di
        jmp     short .no
.exists:
        push    ax
        mov     dx, path2
        call    isfile
        jc      .nofile
%ifndef LITE
        mov     si, path2               ; a long name: the program gets the
        cmp     byte [lfn], 0           ; short one, which old programs
        je      .seen                   ; know what to do with
        call    is83
        je      .seen
        push    cx
        mov     di, fname
        mov     cx, 1
        mov     ax, 0x7160
        stc
        int     0x21
        pop     cx
        jc      .seen
        pop     ax
        ret
%endif
.seen:  mov     si, path2               ; programs expect their full path,
        mov     di, fname               ; as seen: the true one (AH=60h)
        push    bx                      ; would be ASSIGNed again
        mov     ax, 0x4C44
        mov     bx, 4
        int     0x2F
        pop     bx
        pop     ax
        ret
.nofile:
        pop     ax
.no:    stc
        ret
.noext: mov     si, w_exts
.ext:   push    di
        push    si
        mov     cx, 5
        rep     movsb
        pop     si
        mov     al, [si + 1]
        push    si
        call    .exists
        pop     si
        pop     di
        jnc     .ret
        add     si, 5
        cmp     byte [si], 0
        jne     .ext
        mov     word [withpos], 0       ; then those of EXECUTEWITH
.wnext: push    di
        call    withnext
        pop     di
        jc      .ret
        push    di
        mov     al, '.'
        stosb
        mov     si, withext
        call    strcpy
        pop     di
        push    di
        mov     al, 'X'
        call    .exists
        pop     di
        jc      .wnext
        ret

; The next directory of the list at ES:DI (PATH's) to path1, with its
; backslash. ZF if it is an empty one.
nextdir:
        mov     si, path1
.char:  mov     al, [es:di]
        or      al, al
        jz      .end
        inc     di
        cmp     al, ';'
        je      .end
        mov     [si], al
        inc     si
        cmp     si, path1 + 70
        jb      .char
.end:   mov     byte [si], 0
        cmp     si, path1
        je      .ret
        cmp     byte [si - 1], '\'
        je      .some
        mov     word [si], '\'
.some:  or      si, si
.ret:   ret

; EXECUTEWITH=EXT,PROGRAM [ARGS];EXT,... (an extension of ours): the next
; entry from [withpos], 0 for the first. Its extension to withext, where
; its program begins to [withptr]. Carry when none is left, or for the
; program of such a file. ES = CS afterwards; keeps BX, SI, DI.
withnext:
        push    si
        push    di
        cmp     byte [withonce], 0
        jne     .none
        mov     di, [withpos]
        or      di, di
        jnz     .env
        mov     di, e_with
        call    getenv
        jc      .none
        jmp     short .entry
.env:   mov     es, [rseg]
        mov     es, [es:0x2C]
.entry: mov     al, [es:di]
        or      al, al
        jz      .none
        cmp     al, ';'
        je      .next
        cmp     al, ' '
        je      .next
        mov     si, withext
        mov     cx, 4                   ; at most 3 letters
.ext:   mov     al, [es:di]
        cmp     al, ','
        je      .prog
        or      al, al
        jz      .none
        cmp     al, ';'
        je      .entry                  ; no program: the next one
        mov     [si], al
        inc     si
        inc     di
        loop    .ext
.bad:   mov     al, [es:di]             ; too long: the next one
        or      al, al
        jz      .none
        inc     di
        cmp     al, ';'
        jne     .bad
        jmp     .entry
.next:  inc     di
        jmp     .entry
.prog:  mov     byte [si], 0
        inc     di
        mov     [withptr], di
.end:   mov     al, [es:di]             ; and where the next one begins
        or      al, al
        jz      .found
        inc     di
        cmp     al, ';'
        jne     .end
.found: mov     [withpos], di
        push    cs
        pop     es
        pop     di
        pop     si
        clc
        ret
.none:  push    cs
        pop     es
        pop     di
        pop     si
        stc
        ret

; ZF if the extension SI (ending in 0) is the one at ES:DI (ending in 0, ","
; or ";"), in any case. Keeps SI, DI.
sameext:
        push    si
        push    di
.char:  mov     al, [es:di]
        cmp     al, ','
        je      .end
        cmp     al, ';'
        je      .end
        call    upper
        mov     ah, al
        lodsb
        call    upper
        cmp     al, ah
        jne     .out
        inc     di
        or      al, al
        jnz     .char
        jmp     short .out
.end:   cmp     byte [si], 0
.out:   pop     di
        pop     si
        ret

; Run the program EXECUTEWITH names for the file fname: "PROGRAM [ARGS]
; FNAME" and the arguments given to the file
runwith:
        mov     es, [rseg]
        mov     es, [es:0x2C]
        mov     si, [withptr]
        mov     di, temp
.prog:  mov     al, [es:si]
        or      al, al
        jz      .name
        cmp     al, ';'
        je      .name
        mov     [di], al
        inc     si
        inc     di
        cmp     di, temp + 126
        jb      .prog
.name:  push    cs
        pop     es
        mov     al, ' '
        stosb
        mov     si, fname
        call    strcpy
        mov     si, [args]
.args:  cmp     di, temp + 258          ; the tail takes 126 of it anyway
        jae     .cut
        lodsb
        stosb
        or      al, al
        jnz     .args
.cut:   mov     byte [di], 0
        mov     si, temp
        mov     di, line
        call    strcpy
        mov     byte [withonce], 1
        mov     si, line
        jmp     run

; ---- redirection -------------------------------------------------------

; Take <, > and >> out of the line at SI and apply them. Carry on failure.
redirect:
        push    si                      ; no command, only "> file": MS-DOS
.scan:  lodsb                           ; opens nothing
        or      al, al
        jz      .bare
        call    isblank
        je      .scan
        cmp     al, '<'
        je      .skip
        cmp     al, '>'
        jne     .command
        cmp     byte [si], '>'
        jne     .skip
        inc     si
.skip:  call    .name
        jmp     .scan
.bare:  pop     si
        stc
        ret
.command:
        pop     si
        push    si
        mov     di, si                  ; what remains
        xor     ah, ah                  ; inside quotes?
.next:  lodsb
        cmp     al, '"'
        jne     .noquote
        xor     ah, 1
.noquote:
        or      ah, ah
        jnz     .keep
        cmp     al, '<'
        je      .input
        cmp     al, '>'
        je      .output
.keep:  stosb
        or      al, al
        jnz     .next
        pop     si
        clc
        ret
.input: call    .name
        mov     dx, temp
        mov     ax, 0x3D00
        DOSCALL
        jc      .nofile
        mov     bx, r_in
        mov     cx, 0x18
        jmp     short .set
.output:
        xor     cx, cx                  ; CL = 1: append
        cmp     byte [si], '>'
        jne     .single
        inc     si
        inc     cx
.single:
        call    .name
        mov     dx, temp
        jcxz    .create
        mov     ax, 0x3D01
        DOSCALL
        jc      .create
        mov     bx, ax
        push    ax
        mov     ax, 0x4202
        xor     cx, cx
        xor     dx, dx
        int     0x21
        pop     ax
        jmp     short .opened
.create:
        mov     dx, temp
        xor     cx, cx
        mov     ah, 0x3C
        DOSCALL
        jc      .cannot
.opened:
        mov     bx, r_out
        mov     cx, 0x19
        ; AX = new handle, BX = where to save, CX = standard entry in the PSP
.set:   push    es
        push    si
        push    di
        mov     es, [rseg]
        mov     si, ax
        mov     di, cx
        mov     al, 0xFF
        xchg    al, [es:si + 0x18]      ; the file moves to the standard
        xchg    al, [es:di]             ; handle, its old entry is saved
        cmp     byte [es:bx], 0xFF
        jne     .twice
        mov     [es:bx], al
        jmp     short .done
.twice: xchg    al, [es:di]             ; "> a > b": close the first file
        push    ax
        mov     bx, di
        sub     bx, 0x18
        mov     ah, 0x3E
        int     0x21
        pop     ax
        mov     [es:di], al
.done:  pop     di
        pop     si
        pop     es
        xor     ah, ah
        jmp     .next
.nofile:
        mov     dx, m_notfound
        jmp     short .say
.cannot:
        mov     dx, m_cannotcreate
.say:   call    endredir
        mov     si, dx
        call    puts
        pop     si
        stc
        ret
.name:  push    di                      ; file name at SI to "temp"
        call    skipblank
        mov     di, temp
.char:  mov     al, [si]
        call    isdelim
        je      .nameend
        cmp     al, '<'
        je      .nameend
        cmp     al, '>'
        je      .nameend
        movsb
        jmp     .char
.nameend:
        mov     byte [di], 0
        pop     di
        ret

; Back to the normal standard handles. Keeps DX.
endredir:
        push    es
        mov     es, [rseg]
        xor     bx, bx
        mov     si, r_in
        call    .one
        inc     bx
        mov     si, r_out
        call    .one
        pop     es
        ret
.one:   cmp     byte [es:si], 0xFF
        je      .ret
        mov     ah, 0x3E
        int     0x21
        mov     al, 0xFF
        xchg    al, [es:si]
        mov     [es:bx + 0x18], al
.ret:   ret
