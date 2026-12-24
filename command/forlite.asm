; SPDX-License-Identifier: GPL-3.0-only
; FOR for CMDLITE.COM, as MS-DOS 5's: FOR %x IN (set) DO command, one line
; for each item, wildcards matched against the files. FOR inside FOR, with
; another letter, works too (an extension of ours). COMMAND.COM has
; Windows 2000's, in for.asm.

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
        DOSCALL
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
        DOSCALL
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
