; SPDX-License-Identifier: GPL-3.0-only
; /? for the tools: "/?" on the command line prints the tool's page of
; HELP.DAT, which lies next to it (made by tools/mkhelp.py from
; help/help.txt), or one line of what it takes without that file; and ends
; it, errorlevel 0. Placed where the tool starts:
;
;       helpopt 'TREE', ' [d:][path] [/F] [/A]'
;       helpopt 'DEBUG', ' [...]', 1    ; only as the first word: what comes
;                                       ; after another is not the tool's
;
; Not between quotes, nor with something right behind it. Keeps AX only.
%macro helpopt 2-3
        push    ax
        cld
        mov     si, 0x81
%if %0 = 3
%%blank:
        lodsb
        cmp     al, ' '
        je      %%blank
        cmp     al, 9
        je      %%blank
        cmp     al, '/'
        jne     %%no
        cmp     byte [si], '?'
        jne     %%no
        cmp     byte [si + 1], ' '
        jbe     %%yes
%%no:   jmp     %%none
%else
        mov     cl, [0x80]              ; (a tail need not end in CR)
        xor     ch, ch
        xor     ah, ah                  ; 1: between quotes
        jcxz    %%no
%%next: lodsb
        cmp     al, '"'
        jne     %%char
        xor     ah, 1
%%char: or      ah, ah
        jnz     %%on
        cmp     al, '/'
        jne     %%on
        cmp     byte [si], '?'
        jne     %%on
        dec     cx                      ; the end?
        cmp     cx, 1
        jbe     %%yes
        inc     cx
        cmp     byte [si + 1], ' '
        jbe     %%yes
%%on:   loop    %%next
%%no:   jmp     %%none
%endif
%%yes:  mov     es, [0x2C]              ; our path is behind the environment
        xor     di, di
        xor     ax, ax
        mov     cx, -1
%%var:  repne   scasb
        scasb
        jne     %%var
        lea     si, [di + 2]
        push    es
        pop     ds
        push    cs
        pop     es
        mov     di, 0x80
%%path: lodsb
        stosb
        cmp     al, '\'
        jne     %%name
        mov     bx, di
%%name: or      al, al
        jnz     %%path
        push    cs
        pop     ds
        mov     di, bx
        mov     si, %%file
        mov     cx, 9
        rep     movsb
        mov     dx, 0x80
        mov     ax, 0x3D00
        int     0x21
        jc      %%line
        xchg    bx, ax
%%entry:                                ; the index
        mov     dx, 0x80
        mov     cx, 13
        mov     ah, 0x3F
        int     0x21
        cmp     ax, cx
        jne     %%line
        mov     si, dx
        mov     di, %%tool
        mov     cx, %%toolend - %%tool
        repe    cmpsb
        jne     %%entry
        mov     dx, [0x80 + 9]          ; the page
        mov     ax, 0x4200
        int     0x21
        mov     si, [0x80 + 11]
%%part: mov     cx, 128
        cmp     cx, si
        jbe     %%read
        mov     cx, si
%%read: mov     dx, 0x80
        mov     ah, 0x3F
        int     0x21
        jc      %%end
        xchg    cx, ax
        jcxz    %%end
        sub     si, cx
        push    bx
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        pop     bx
        jmp     %%part
%%line: mov     dx, %%usage
        mov     cx, %%usageend - %%usage
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
%%end:  mov     ax, 0x4C00
        int     0x21
%%file: db      'HELP.DAT', 0
%%tool: db      %1, 0
%%toolend:
%%usage: db     %1, %2, 13, 10
%%usageend:
%%none: pop     ax
%endmacro
