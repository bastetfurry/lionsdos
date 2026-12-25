; SPDX-License-Identifier: GPL-3.0-only
; Starting and ending programs.

int20_entry:
        xor     ah, ah
        jmp     int21_entry
int27_entry:                            ; DX = bytes to keep
        push    bp                      ; CS is the PSP, as for INT 20h
        mov     bp, sp
        push    ds
        mov     ds, [cs:dosds]
        push    word [bp + 4]
        pop     word [cur_psp]
        pop     ds
        pop     bp
        add     dx, 15
        rcr     dx, 1
        shr     dx, 1
        shr     dx, 1
        shr     dx, 1
        mov     ax, 0x3100
        jmp     int21_entry

fn_exit0:                               ; 00: CS is the PSP
        mov     ax, [bp + R.cs]
        mov     [cur_psp], ax
        xor     ax, ax
        jmp     short exit
fn_exit:                                ; 4C
        xor     ah, ah
exit:   mov     [retcode], ax
        jmp     terminate

fn_keep:                                ; 31: DX = paragraphs to keep
        mov     ah, 3
        mov     [retcode], ax
        mov     bx, dx
        cmp     bx, 6
        jae     .size
        mov     bx, 6
.size:  mov     ax, [cur_psp]
        call    mem_resize
        mov     bl, 1
        jmp     endprog

; Ctrl-C: undo the running call and let INT 23h decide
ctrl_c: mov     al, 3
        cmp     byte [criterr], 0       ; inside INT 24h it is just a key:
        jne     ret_al                  ; the handler must answer
        call    echo
        call    crlf
        mov     word [line_left], 0
        mov     word [linesft], 0
        cli
        mov     bx, [user_sp]
        mov     ax, [user_ss]
        mov     dx, [bp + R_size]
        mov     [user_sp], dx
        mov     dx, [bp + R_size + 2]
        mov     [user_ss], dx
        dec     byte [indos]
        lea     cx, [bx + R.ip]
        mov     [sp23], cx
        mov     ss, ax
        mov     sp, bx
        pop     ax
        pop     bx
        pop     cx
        pop     dx
        pop     si
        pop     di
        pop     bp
        pop     ds
        pop     es
        clc
        sti
        int     0x23
        pushf
        push    ds
        push    bp
        mov     bp, sp
        mov     ds, [cs:dosds]
        lea     bp, [bp + 6]
        cmp     bp, [sp23]              ; equal: the handler used IRET
        pop     bp
        pop     ds
        je      .again
        popf                            ; it used RETF: carry means abort
        jc      .abort
        inc     sp
        inc     sp
        jmp     int21_entry
.again: popf
        jmp     int21_entry
.abort: mov     ds, [cs:dosds]
        mov     word [retcode], 0x0100
        jmp     short terminate

int23_default:
        stc
        retf

; End the current program with [retcode] and return to its parent
terminate:
        mov     bl, 0
endprog:                                ; BL = 1: stay resident
        cli
        cld
        mov     ds, [cs:dosds]
        mov     ax, ds
        mov     ss, ax
        mov     sp, disk_stack
        sti
        mov     byte [indos], 1
        mov     byte [criterr], 0
        mov     word [line_left], 0
        mov     es, [cur_psp]
        mov     ax, es
        cmp     ax, [es:PSP.parent]     ; a shell that is its own parent
        jne     .real                   ; only goes back to its INT 22h
        mov     bl, 1
.real:  push    bx
        or      bl, bl
        jnz     .keep
        mov     es, [cur_psp]           ; close its files
        mov     cx, [es:PSP.jftsize]
        xor     bx, bx
.close: push    cx
        call    closehandle
        pop     cx
        inc     bx
        loop    .close
        push    ds
        call    far [SH_PROCESS]        ; SHARE: what else it had
        pop     ds
.keep:  mov     es, [cur_psp]
        xor     ax, ax
        push    ds
        push    es
        mov     bx, es
        mov     es, ax
        mov     ds, bx
        mov     si, PSP.int22           ; INT 22h, 23h, 24h of the parent
        mov     di, 0x22 * 4
        mov     cx, 6
        cld
        rep     movsw
        pop     es
        pop     ds
        pop     bx
        push    word [es:PSP.int22 + 2]
        push    word [es:PSP.int22]
        push    word [es:PSP.parent]
        or      bl, bl
        jnz     .kept
        mov     ax, es
        call    mem_freeall
.kept:  pop     ax
        mov     [cur_psp], ax
        mov     es, ax
        pop     ax
        pop     bx
        cli
        les     di, [es:PSP.stack]      ; registers of its INT 21h call
        mov     [es:di + R.ip], ax
        mov     [es:di + R.cs], bx
        mov     word [es:di + R.fl], 0x0202
        mov     byte [indos], 0
        mov     ax, es
        mov     ss, ax
        mov     sp, di
        jmp     int21_exit

fn_wait:                                ; 4D
        xor     ax, ax
        xchg    ax, [retcode]
        jmp     ok_ax

; ---- program segment prefix --------------------------------------------

; Build a PSP at segment DX for memory ending at SI, child of [cur_psp].
; Destroys AX, BX, CX, SI, DI, ES.
makepsp:
        mov     es, dx
        xor     di, di
        xor     ax, ax
        mov     cx, 128
        rep     stosw
        mov     di, PSP.fcb1 + 1        ; blank file names
        mov     al, ' '
        mov     cx, 11
        rep     stosb
        mov     di, PSP.fcb2 + 1
        mov     cx, 11
        rep     stosb
        mov     byte [es:PSP.tail + 1], 13
; The fields every new PSP gets; ES = DX = the PSP, SI = its end.
fillpsp:
        xor     ax, ax
        mov     word [es:PSP.int20], 0x20CD
        mov     [es:PSP.top], si
        mov     byte [es:PSP.cpm], 0x9A ; CALL FAR that wraps to 0:00C0
        mov     word [es:PSP.cpm + 1], 0xFEF0
        mov     word [es:PSP.cpm + 3], 0xF01D
        push    ds
        mov     ds, ax
        mov     si, 0x22 * 4
        mov     di, PSP.int22
        mov     cx, 6
        rep     movsw
        pop     ds
        mov     ax, [cur_psp]
        mov     [es:PSP.parent], ax
        mov     word [es:PSP.jftsize], 20
        mov     word [es:PSP.jftptr], PSP.jft
        mov     [es:PSP.jftptr + 2], dx
        mov     word [es:PSP.prev], 0xFFFF
        mov     word [es:PSP.prev + 2], 0xFFFF
        mov     word [es:PSP.version], 5
        mov     word [es:PSP.int21], 0x21CD
        mov     byte [es:PSP.int21 + 2], 0xCB
        ; inherit handles
        xor     bx, bx
.handle:
        mov     cl, 0xFF
        call    getsft
        jc      .store
        test    byte [si + SFT.mode], 0x80
        jnz     .store
        inc     word [si + SFT.refs]
        mov     cl, al
        mov     al, 13
        call    devnotify
.store: mov     [es:PSP.jft + bx], cl
        inc     bx
        cmp     bx, 20
        jb      .handle
        ret

fn_mkpsp:                               ; 55: a copy of the current PSP, as
        push    dx                      ; in MS-DOS: Windows 3.0 reads the
        push    si                      ; environment and PATH of its tasks
        push    ds                      ; through the PSPs it makes so
        mov     es, dx
        mov     ds, [cur_psp]
        xor     si, si
        xor     di, di
        mov     cx, 128
        rep     movsw
        pop     ds
        pop     si
        call    fillpsp
        pop     word [cur_psp]
        ret

fn_newpsp:                              ; 26: copy the current PSP to DX
        push    ds
        mov     es, dx
        mov     ds, [cur_psp]
        xor     si, si
        xor     di, di
        mov     cx, 128
        rep     movsw
        mov     word [es:PSP.jftptr], PSP.jft   ; its own handles
        mov     [es:PSP.jftptr + 2], es
        mov     word [es:PSP.jftsize], 20
        mov     ds, cx
        mov     si, 0x22 * 4
        mov     di, PSP.int22
        mov     cx, 6
        rep     movsw
        pop     ds
        ret

; ---- EXEC --------------------------------------------------------------

fn_exec:                                ; 4B
        cmp     al, 3
        je      .mode
        cmp     al, 1
        jbe     .mode
        jmp     fn_invalid
.mode:  mov     [ex_mode], al
        mov     [ex_parm], bx
        mov     ax, [bp + R.es]
        mov     [ex_parm + 2], ax
        mov     word [ex_env], 0
        mov     word [ex_psp], 0
        mov     word [ex_fill], 0
        mov     si, dx
        mov     bl, 0
        call    openpath
        jc      .fail
        mov     [ex_sft], si
        mov     ax, E_ACCESS
        test    byte [si + SFT.info], 0x80
        jnz     .undo
        push    ds
        pop     es
        mov     di, exehdr              ; EXE or COM? The name does not matter
        mov     cx, 28
        call    file_read
        jc      .undo
        mov     byte [ex_isexe], 0
        push    ds
        pop     es
        mov     ax, E_FORMAT            ; nothing to run
        jcxz    .undo
        cmp     cx, 28
        jb      .typed
        mov     ax, [exehdr]
        cmp     ax, 'MZ'
        je      .exe
        cmp     ax, 'ZM'
        jne     .typed
.exe:   mov     ax, E_FORMAT            ; no pages: nothing, as in MS-DOS
        test    word [exehdr + 4], 0x07FF
        jz      .undo
        mov     byte [ex_isexe], 1
.typed: push    ds                      ; get the parameter block
        lds     si, [ex_parm]
        mov     di, ex_parms
        mov     cx, 7
        rep     movsw
        pop     ds
        cmp     byte [ex_mode], 3
        je      overlay

        call    ex_makeenv
        jc      .undo
        call    ex_getmem
        jc      .undo
        call    ex_loadimage
        jc      .undo
        mov     si, [ex_sft]
        call    closesft
        jmp     ex_start

.undo:  push    ax
        mov     si, [ex_sft]
        call    closesft
        mov     ax, [ex_env]
        call    .release
        mov     ax, [ex_psp]
        call    .release
        pop     ax
.fail:  jmp     fail
.release:
        or      ax, ax
        jz      .ret
        dec     ax
        mov     es, ax
        mov     word [es:1], 0
.ret:   ret

; AL=03h: load at a given segment, no new program
overlay:
        mov     ax, [ex_parms]
        mov     [ex_load], ax
        mov     ax, [ex_parms + 2]
        mov     [ex_reloc], ax
        call    ex_imagesize
        call    ex_loadraw
        jc      fn_exec.undo
        mov     si, [ex_sft]
        call    closesft
        jmp     ok

; Copy the environment and append the program's full path
ex_makeenv:
        mov     ax, [ex_parms]
        or      ax, ax
        jnz     .have
        mov     es, [cur_psp]
        mov     ax, [es:PSP.env]
.have:  mov     dx, ax                  ; DX = source, 0 = none
        xor     di, di
        or      ax, ax
        jz      .sized
        mov     es, ax
        xor     al, al
        cmp     [es:di], al
        je      .sized
.string:
        mov     cx, 0x8000              ; 32 KB at most, all strings
        sub     cx, di                  ; together
        jbe     .toolong
        repne   scasb
        jne     .toolong
        cmp     [es:di], al
        jne     .string
.sized: mov     cx, di                  ; CX = length without the last zero
        mov     es, [bp + R.ds]         ; like MS-DOS, take the program's path
        mov     si, [bp + R.dx]         ; just as the caller wrote it, and
        xor     bx, bx                  ; now: it may lie in free memory
.path:  mov     al, [es:si + bx]        ; that the new block takes
        cmp     bx, PATHMAX - 1
        jb      .keep
        xor     al, al
.keep:  mov     [pathbuf + bx], al
        inc     bx
        or      al, al
        jnz     .path                   ; BX = path length with its zero
        add     bx, cx
        add     bx, 2 + 2 + 15          ; empty string, count, rounding
        push    cx
        mov     cl, 4
        shr     bx, cl
        pop     cx
        call    mem_alloc
        jc      .ret
        mov     [ex_env], ax
        mov     es, ax
        xor     di, di
        push    ds
        mov     ds, dx
        xor     si, si
        rep     movsb
        pop     ds
        xor     ax, ax
        or      di, di                  ; an empty one still has two zeros
        jnz     .end
        stosb
.end:   stosb
        inc     ax
        stosw
        mov     si, pathbuf
.copy:  lodsb
        stosb
        or      al, al
        jnz     .copy
        clc
.ret:   ret
.toolong:
        mov     ax, 10                  ; bad environment
        stc
        ret

; [ex_image] = size of the load image in paragraphs, by the EXE header
ex_imagesize:
        mov     ax, [exehdr + 4]        ; 512-byte pages
        and     ax, 0x07FF
        mov     cl, 5
        shl     ax, cl
        sub     ax, [exehdr + 8]        ; header paragraphs
        mov     [ex_image], ax
        ret

; Allocate memory for PSP and program. Sets ex_psp, ex_size, ex_load. With
; upper memory first (strategy 80h, LH), the program goes there if it fits.
ex_getmem:
        mov     al, [memstrat]
        test    al, 0x80
        jz      .getmem
        cmp     byte [umb_link], 0
        je      .getmem
        push    ax
        xor     al, 0xC0                ; 80h becomes 40h: there only
        mov     [memstrat], al
        call    .getmem
        pop     ax
        mov     [memstrat], al
        jc      .getmem
        ret
.getmem:
        mov     bx, 0xFFFF
        call    mem_alloc               ; fails, but finds the largest block
        mov     dx, [largest]
        cmp     byte [ex_isexe], 0
        jne     .exe
        mov     bx, [ex_sft]
        mov     ax, E_MEMORY
        cmp     word [bx + SFT.size + 2], 0
        jne     .fail
        mov     bx, [bx + SFT.size]
        cmp     bx, 0xFEFE
        ja      .fail
        mov     cl, 4
        shr     bx, cl
        add     bx, 0x12                ; PSP and a little stack
        cmp     bx, dx
        ja      .fail
        mov     bx, dx
        jmp     short .alloc
.exe:   call    ex_imagesize
        add     ax, 0x10
        mov     cx, ax
        add     cx, [exehdr + 10]       ; least memory
        jc      .nomem
        cmp     cx, dx
        ja      .nomem
        call    ex_avoidlow
        mov     bx, dx
        cmp     word [exehdr + 12], 0   ; 0 = load high, take everything
        je      .alloc
        add     ax, [exehdr + 12]       ; most memory
        jc      .alloc
        cmp     ax, dx
        ja      .alloc
        mov     bx, ax
        cmp     bx, cx
        jae     .alloc
        mov     bx, cx
.alloc: mov     [ex_size], bx
        call    mem_alloc
        pushf
        push    ax
        mov     ax, [ex_fill]
        call    fn_exec.release
        mov     word [ex_fill], 0
        pop     ax
        popf
        jc      .fail
        mov     [ex_psp], ax
        add     ax, 0x10
        mov     [ex_load], ax
        cmp     byte [ex_isexe], 0
        je      .ok
        mov     bx, [exehdr + 10]
        or      bx, [exehdr + 12]
        jnz     .ok
        mov     ax, [ex_psp]            ; load high
        add     ax, [ex_size]
        sub     ax, [ex_image]
        mov     [ex_load], ax
.ok:    clc
        ret
.nomem: mov     ax, E_MEMORY
.fail:  stc
        ret

; Old EXEPACK stubs compute segments below their load address and rely on
; addresses wrapping at 1 MB. With A20 enabled they fail ("Packed file is
; corrupt") if loaded below 64 KB, so keep such programs above that line.
; CX = paragraphs needed, DX = largest block, adjusted. Keeps AX, CX.
ex_avoidlow:
        push    ax
        push    si
        push    es
        mov     si, cx                  ; SI = paragraphs needed
        push    ds
        xor     ax, ax
        mov     ds, ax
        dec     ax
        mov     es, ax
        cli
        mov     ax, [0x500]
        push    ax
        not     ax
        mov     [0x500], ax
        cmp     [es:0x510], ax          ; the same byte 1 MB up?
        pop     word [0x500]
        sti
        pop     ds
        je      .out                    ; memory wraps, as on every XT
        call    .packed
        jne     .out
        mov     bx, dx                  ; where would it go?
        call    mem_alloc
        jc      .out
        mov     bx, 0x0FF0
        sub     bx, ax                  ; paragraphs short of the line
        jbe     .release
        mov     cx, dx
        sub     cx, bx
        jbe     .release
        cmp     cx, si
        jb      .release                ; no room: try it anyway
        mov     dx, cx
        mov     [ex_fill], ax           ; keep the lower part occupied
        dec     ax
        mov     es, ax
        dec     bx
        call    mcb_split
        jmp     short .out
.release:
        call    fn_exec.release
.out:   mov     cx, si
        pop     es
        pop     si
        pop     ax
        ret
.packed:                                ; ZF set if the EXE carries "RB"
        push    dx
        push    si
        mov     ax, [exehdr + 22]       ; CS
        add     ax, [exehdr + 8]
        mov     bx, 16
        mul     bx
        add     ax, [exehdr + 20]       ; IP
        adc     dx, 0
        sub     ax, 2
        sbb     dx, 0
        mov     si, [ex_sft]
        mov     [si + SFT.pos], ax
        mov     [si + SFT.pos + 2], dx
        push    ds
        pop     es
        mov     di, exbuf
        mov     word [di], 0
        mov     cx, 2
        call    file_read
        cmp     word [exbuf], 'RB'
        pop     si
        pop     dx
        ret

ex_loadimage:
        mov     ax, [ex_load]
        mov     [ex_reloc], ax
; Read the file to segment [ex_load]; relocate an EXE by [ex_reloc].
ex_loadraw:
        mov     si, [ex_sft]
        xor     ax, ax
        mov     dx, 0xFFFF              ; COM: all there is
        cmp     byte [ex_isexe], 0
        je      .seek
        mov     dx, [ex_image]
        mov     ax, [exehdr + 8]
.seek:  mov     bx, 16
        push    dx
        mul     bx
        mov     [si + SFT.pos], ax
        mov     [si + SFT.pos + 2], dx
        pop     dx
        mov     bx, [ex_load]
.chunk: or      dx, dx
        jz      .loaded
        mov     ax, 0x0800              ; 32 KB at a time
        cmp     ax, dx
        jbe     .read
        mov     ax, dx
.read:  sub     dx, ax
        mov     es, bx
        add     bx, ax
        mov     cl, 4
        shl     ax, cl
        mov     cx, ax
        xor     di, di
        push    ax
        push    bx
        push    dx
        call    file_read
        pop     dx
        pop     bx
        pop     di
        jc      .ret
        cmp     cx, di
        je      .chunk                  ; a short read is the end
.loaded:
        cmp     byte [ex_isexe], 0
        je      .ok
        mov     ax, [exehdr + 24]
        mov     [si + SFT.pos], ax
        mov     word [si + SFT.pos + 2], 0
        mov     dx, [exehdr + 6]        ; relocation entries
.batch: or      dx, dx
        jz      .ok
        mov     cx, EXBUF / 4
        cmp     cx, dx
        jbe     .some
        mov     cx, dx
.some:  sub     dx, cx
        push    cx
        push    dx
        shl     cx, 1
        shl     cx, 1
        push    ds
        pop     es
        mov     di, exbuf
        mov     ax, cx
        push    ax
        call    file_read
        pop     ax
        pop     dx
        pop     di
        jc      .ret
        cmp     cx, ax
        jne     .bad
        mov     cx, di
        mov     bx, exbuf
        push    dx
        mov     dx, [ex_reloc]
.fix:   mov     di, [bx]
        mov     ax, [bx + 2]
        add     ax, [ex_load]
        mov     es, ax
        add     [es:di], dx
        add     bx, 4
        loop    .fix
        pop     dx
        jmp     .batch
.ok:    clc
.ret:   ret
.bad:   mov     ax, E_FORMAT
        stc
        ret

; Everything is in memory: build the PSP and go
ex_start:
        xor     ax, ax                  ; the program returns to our caller
        mov     es, ax
        mov     ax, [bp + R.ip]
        mov     [es:0x22 * 4], ax
        mov     ax, [bp + R.cs]
        mov     [es:0x22 * 4 + 2], ax
        mov     dx, [ex_psp]
        mov     si, dx
        add     si, [ex_size]
        call    makepsp                 ; ES = PSP
        mov     ax, [ex_env]
        mov     [es:PSP.env], ax
        ; both blocks belong to the program, its block carries its name
        dec     ax
        mov     es, ax
        mov     [es:1], dx
        mov     ax, dx
        dec     ax
        mov     es, ax
        mov     [es:1], dx
        mov     si, name11
        mov     di, 8
        mov     cx, 8
.name:  lodsb
        cmp     al, ' '
        jne     .char
        xor     al, al
.char:  stosb
        loop    .name
        mov     es, dx
        ; command tail and FCBs: bytes, for some programs have them at
        ; FFFF:FFFF, where a word is a protection fault from the 286 on
        push    ds
        lds     si, [ex_parms + 2]
        mov     di, PSP.tail
        mov     cx, 128
        rep     movsb
        pop     ds
        push    ds
        lds     si, [ex_parms + 6]
        mov     di, PSP.fcb1
        mov     cx, 12
        rep     movsb
        pop     ds
        push    ds
        lds     si, [ex_parms + 10]
        mov     di, PSP.fcb2
        mov     cx, 12
        rep     movsb
        pop     ds
        mov     al, [es:PSP.fcb1]
        call    .drive
        mov     bl, al
        mov     al, [es:PSP.fcb2]
        call    .drive
        mov     ah, al
        mov     al, bl
        mov     [ex_fcbax], ax
        ; entry point and stack
        cmp     byte [ex_isexe], 0
        je      .com
        mov     ax, [exehdr + 16]
        mov     [ex_entry], ax
        mov     ax, [exehdr + 14]
        add     ax, [ex_load]
        mov     [ex_entry + 2], ax
        mov     ax, [exehdr + 20]
        mov     [ex_entry + 4], ax
        mov     ax, [exehdr + 22]
        add     ax, [ex_load]
        mov     [ex_entry + 6], ax
        jmp     short .ready
.com:   mov     ax, [ex_size]
        cmp     ax, 0x1000
        jb      .small
        xor     ax, ax
.small: mov     cl, 4
        shl     ax, cl
        sub     ax, 2
        mov     di, ax
        mov     word [es:di], 0         ; RET ends the program
        mov     [ex_entry], ax
        mov     [ex_entry + 2], dx
        mov     word [ex_entry + 4], 0x100
        mov     [ex_entry + 6], dx
.ready: mov     [cur_psp], dx
        mov     word [dta], PSP.tail
        mov     [dta + 2], dx
        mov     word [line_left], 0
        cmp     byte [ex_mode], 1
        je      .loadonly
        mov     word [retcode], 0
        mov     ax, [ex_fcbax]
        cli
        mov     byte [indos], 0
        mov     ss, [ex_entry + 2]
        mov     sp, [ex_entry]
        sti
        push    word [ex_entry + 6]
        push    word [ex_entry + 4]
        mov     es, dx
        mov     ds, dx
        mov     bx, ax
        mov     cx, 0x00FF
        xor     si, si
        xor     di, di
        xor     bp, bp
        retf
.loadonly:                              ; AL=01h: report it instead
        les     di, [ex_parm]
        add     di, 14
        mov     ax, [ex_entry]
        sub     ax, 2                   ; AX at entry is on the stack
        stosw
        mov     bx, ax
        mov     ax, [ex_entry + 2]
        stosw
        push    ax
        mov     ax, [ex_entry + 4]
        stosw
        mov     ax, [ex_entry + 6]
        stosw
        pop     es
        mov     ax, [ex_fcbax]
        mov     [es:bx], ax
        jmp     ok
.drive: or      al, al                  ; AL = 0, or FF for a bad drive:
        jz      .good                   ; as the letter is used, SUBST and
        push    ax                      ; ASSIGN yes, JOIN no
        push    bx
        dec     ax
        call    logdrv
        pop     bx
        pop     ax
        mov     al, 0                   ; MOV and POP keep the carry
        jnc     .good
        mov     al, 0xFF
.good:  ret

; ---- the first program -------------------------------------------------

; Runs as an ordinary program on a small stack in its PSP's block. Behind the
; stack is the environment: PATH=, then COMSPEC=, which is also the path of the
; shell.
SHELLENV equ    0x30                    ; in paragraphs, from the PSP
SHELLNAME equ   14                      ; where in it the path starts
shell:  mov     es, [cs:dosds]
        mov     bx, shellparm
        mov     ds, [es:bx]
        mov     dx, SHELLNAME
        mov     ax, 0x4B00
        int     0x21
        mov     ds, [cs:dosds]
        jnc     .ended
        mov     dx, msg_noshell
        mov     ah, 9
        int     0x21
.ended: pushf
        mov     ds, [shellparm]
        mov     si, SHELLNAME
.name:  lodsb
        or      al, al
        jz      .named
        int     0x29
        jmp     .name
.named: mov     ds, [cs:dosds]
        mov     dx, msg_ended
        popf
        jnc     .say
        mov     dx, msg_crlf
.say:   mov     ah, 9
        int     0x21
        mov     ah, 7
        int     0x21
        jmp     shell
