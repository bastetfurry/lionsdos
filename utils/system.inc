; SPDX-License-Identifier: GPL-3.0-only
; Putting the system on a disk, for FORMAT /S and SYS: LIONSDOS.SYS from the
; root of the drive DOS started from, COMMAND.COM from COMSPEC, both to the
; root of drive [drive] (0 = A:); with SRCDIR both from the directory
; srcdir, if it is not empty. The includer has a 128-byte "src" and "dst"
; (and with SRCDIR "srcdir", "truesrc" and "truedst").

COPYBUF equ     0xF000                  ; bytes read at a time

; Carry if it failed; the message has been shown
transfer:
%ifdef SRCDIR
        cmp     byte [srcdir], 0
        je      .boot
        mov     si, n_kernel + 2        ; "\LIONSDOS.SYS"
        call    .fromdir
        mov     si, n_kernel + 2
        call    .dest
        call    copyfile
        jc      .ret
        mov     si, n_command + 2
        call    .fromdir
        jmp     .command
.fromdir:
        push    si
        mov     si, srcdir
        mov     di, src
        call    .copyname
        dec     di
        pop     si
        jmp     .copyname
.boot:
%endif
        mov     ax, 0x3305              ; the drive DOS started from
        int     0x21
        mov     al, dl
        add     al, 'A' - 1
        mov     di, src
        stosb
        mov     si, n_kernel + 1        ; ":\LIONSDOS.SYS"
        call    .copyname
        mov     si, n_kernel + 2        ; "\LIONSDOS.SYS"
        call    .dest
        call    copyfile
        jc      .ret
        push    ds                      ; COMSPEC from the environment
        mov     ds, [0x2C]
        xor     si, si
.var:   cmp     byte [si], 0
        je      .nospec
        push    si
        mov     di, n_comspec
        push    es
        push    cs
        pop     es
        mov     cx, 8
        repe    cmpsb
        pop     es
        pop     ax
        je      .spec
        mov     si, ax
.skip:  lodsb
        or      al, al
        jnz     .skip
        jmp     .var
.nospec:
        pop     ds
        mov     di, src + 1             ; then next to the kernel
        mov     si, n_command + 1
        call    .copyname
        jmp     short .command
.spec:  mov     di, src
.spec2: lodsb
        mov     [es:di], al
        inc     di
        or      al, al
        jnz     .spec2
        pop     ds
.command:
        mov     si, n_command + 2
        call    .dest
        call    copyfile
        jc      .ret
        call    say
        db      'System transferred', 13, 10, 0
        clc
.ret:   ret
.copyname:
        lodsb
        stosb
        or      al, al
        jnz     .copyname
        ret
.dest:  mov     di, dst                 ; "X:" and the name at SI
        mov     al, [drive]
        add     al, 'A'
        stosb
        mov     al, ':'
        stosb
        jmp     .copyname

; Copy the file named at src to dst, with its date. Carry if it failed.
copyfile:
%ifdef SRCDIR
        mov     si, src                 ; the same file: it stays
        mov     di, truesrc
        mov     ah, 0x60
        int     0x21
        jc      .other
        mov     si, dst
        mov     di, truedst
        mov     ah, 0x60
        int     0x21
        jc      .other
        mov     si, truesrc
        mov     di, truedst
.same:  lodsb
        cmp     al, [di]
        jne     .other
        inc     di
        or      al, al
        jnz     .same
        clc
        ret
.other:
%endif
        mov     ax, [2]                 ; what memory there is above the
        mov     dx, cs                  ; 64 KB of this program: up to
        add     dx, 0x1000              ; COPYBUF at a time
        sub     ax, dx
        jbe     .nomem
        cmp     ax, COPYBUF >> 4
        jb      .room
        mov     ax, COPYBUF >> 4
.room:  mov     cl, 4
        shl     ax, cl
        mov     [chunk], ax
        mov     dx, src
        mov     ax, 0x3D00
        int     0x21
        jc      .nosrc
        mov     [hsrc], ax
        mov     word [hdst], 0
.chunk: mov     bx, [hsrc]
        mov     cx, [chunk]
        push    ds
        mov     ax, cs
        add     ax, 0x1000              ; the 64 KB above this program
        mov     ds, ax
        xor     dx, dx
        mov     ah, 0x3F
        int     0x21
        pop     ds
        jc      .nosrc2
        mov     [got], ax
        cmp     word [hdst], 0          ; made once something was read: with
        jne     .write                  ; one drive for A: and B: that means
        mov     dx, dst                 ; fewer diskette changes
        xor     cx, cx                  ; (an old one: not read-only)
        mov     ax, 0x4301
        int     0x21
        mov     ah, 0x3C
        int     0x21
        jc      .nodst
        mov     [hdst], ax
.write: mov     cx, [got]
        jcxz    .end
        mov     bx, [hdst]
        push    ds
        mov     ax, cs
        add     ax, 0x1000
        mov     ds, ax
        xor     dx, dx
        mov     ah, 0x40
        int     0x21
        pop     ds
        jc      .full
        cmp     ax, [got]
        jb      .full
        cmp     ax, [chunk]
        je      .chunk
.end:   mov     bx, [hsrc]              ; the same date
        mov     ax, 0x5700
        int     0x21
        mov     bx, [hdst]
        mov     ax, 0x5701
        int     0x21
        mov     ah, 0x3E
        int     0x21
        mov     bx, [hsrc]
        mov     ah, 0x3E
        int     0x21
        clc
        ret
.nomem: call    say
        db      'Not enough memory', 13, 10, 0
        stc
        ret
.full:  call    say
        db      'Not enough room on the disk for ', 0
        mov     si, dst
        jmp     short .fail
.nodst: call    say
        db      'Cannot create ', 0
        mov     si, dst
        jmp     short .fail
.nosrc2:
        mov     bx, [hsrc]
        mov     ah, 0x3E
        int     0x21
.nosrc: call    say
        db      'Cannot read ', 0
        mov     si, src
.fail:  call    puts
        call    nl
        stc
        ret

n_kernel:       db 'A:\LIONSDOS.SYS', 0
n_command:      db 'A:\COMMAND.COM', 0
n_comspec:      db 'COMSPEC='
