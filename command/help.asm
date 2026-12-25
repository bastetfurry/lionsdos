; SPDX-License-Identifier: GPL-3.0-only
; /? on the shell's own commands (and COMMAND /?): the command's page of
; HELP.DAT, in the current directory or along PATH, or without that file a
; line of what it takes (CMDLITE.COM: that the file is missing). The file:
; tools/mkhelp.py.

; Is there a "/?" for the command whose place in the table is DI, in its
; arguments SI? ZF if so. As MS-DOS 5: anywhere, between quotes too, but
; those behind own_args want it first, the rest is theirs. Keeps SI and DI.
wantshelp:
        push    si
        cmp     di, own_args
        jb      .any
        call    skipblank
        cmp     word [si], '/?'
        pop     si
        ret
.any:   cmp     word [si], '/?'
        je      .ret
        inc     si
        cmp     byte [si - 1], 0
        jne     .any
        or      sp, sp                  ; no
.ret:   pop     si
        ret

; Help for the command word11, whose routine is AX
helpfor:
        push    ax
        mov     byte [path1], 0
        call    .try
        jnc     .shown
        mov     di, e_path
        call    getenv
        jc      .none
.dir:   call    nextdir
        push    es
        push    di
        push    cs
        pop     es
        jz      .skip                   ; an empty one
        call    .try
        jnc     .found
.skip:  pop     di
        pop     es
        cmp     byte [es:di], 0
        jne     .dir
        push    cs
        pop     es
.none:  mov     si, word11
        call    puts
        pop     dx
%ifdef LITE
        mov     si, m_nohelp
%else
        mov     si, usages              ; the line for this routine
.next:  lodsw
        cmp     ax, dx
        je      .line
        or      ax, ax
        jz      .line                   ; none: its name alone
.over:  lodsb
        or      al, al
        jnz     .over
        jmp     .next
.line:
%endif
        jmp     putline
.found: pop     di
        pop     es
        push    cs
        pop     es
.shown: pop     ax
.ret:   ret

.try:   mov     si, path1
        mov     di, path2
        call    strcpy
        mov     si, m_helpdat
        call    strcpy
        mov     dx, path2
        mov     ax, 0x3D00
        int     0x21
        jc      .ret
        xchg    bx, ax
.entry: mov     dx, iobuf
        mov     cx, 13
        mov     ah, 0x3F
        int     0x21
        cmp     ax, cx
        jne     .close                  ; not in it
        mov     di, dx
        call    isword
        jne     .entry
        mov     dx, [iobuf + 9]
        xor     cx, cx
        mov     ax, 0x4200
        int     0x21
        mov     si, [iobuf + 11]
.part:  mov     cx, 256
        cmp     cx, si
        jbe     .read
        mov     cx, si
.read:  mov     dx, iobuf
        mov     ah, 0x3F
        int     0x21
        jc      .close
        xchg    cx, ax
        jcxz    .close
        sub     si, cx
        push    bx
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        pop     bx
        jmp     .part
.close: mov     ah, 0x3E                ; SI = 0 if all of the page was shown
        int     0x21
        neg     si
        ret

m_helpdat:      db 'HELP.DAT', 0
%ifdef LITE
m_nohelp:       db ': no HELP.DAT along PATH', 0
%else
%macro usage 2
                dw %1
                db %2, 0
%endmacro
usages:
        usage   cmd_dir, ' [d:][path][name] [/P] [/W] [/B] [/S] [/A:attributes]'
        usage   cmd_copy, ' [/A | /B] source [+ source ...] [target]'
        usage   cmd_del, ' [d:][path]name [/P]'
        usage   cmd_truename, ' [d:][path][name]'
        usage   cmd_ren, ' [d:][path]old new'
        usage   cmd_type, ' [d:][path]name'
        usage   cmd_cd, ' [d:][path]'
        usage   cmd_md, ' [d:]path'
        usage   cmd_rd, ' [d:]path'
        usage   cmd_if, ' [NOT] EXIST file | DIREXIST dir | ERRORLEVEL n | a==b command'
        usage   cmd_goto, ' label'
        usage   cmd_call, ' [d:][path]name [arguments]'
        usage   cmd_for, ' [/D | /R [path] | /L | /F ["options"]] %x IN (set) DO command'
        usage   cmd_echo, ' [ON | OFF | text]'
        usage   cmd_rem, ' [text]'
        usage   cmd_set, ' [name=[text]]'
        usage   cmd_path, ' [[d:]directory[;...]]'
        usage   cmd_prompt, ' [text]'
        usage   cmd_vol, ' [d:]'
        usage   cmd_date, ' [mm-dd-yy]'
        usage   cmd_time, ' [hh:mm[:ss]]'
        usage   cmd_break, ' [ON | OFF]'
        usage   cmd_verify, ' [ON | OFF]'
        usage   cmd_ctty, ' device'
        usage   cmd_lh, ' [d:][path]program [arguments]'
        usage   startup, ' [/E:bytes] [/P] [/C command]'
        dw      0
        db      0
%endif
