; SPDX-License-Identifier: GPL-3.0-only
; LOADMOD: kernel modules, a LionsDOS extension (docs/MODULES.md).
;
;   LOADMOD file[.KMD] [arguments]      load a module
;   LOADMOD                             list the modules loaded
;   LOADMOD /U name                     unload one
;
; A module goes into upper memory if there is room (DOS=UMB), else as low
; in memory as it can. Not at the top: COMMAND.COM
; keeps its transient part there. LOADMOD first frees its environment and
; moves itself to the top, so that the module takes the environment's place
; or the one right behind LOADMOD's PSP: all that is left free below it is
; those 272 bytes. It links the module's device in and out itself
; (kmdlink.inc). Errorlevel 1 if something failed.
        cpu     8086
        org     0x100

%include "kmd.inc"

IMAGE   equ     (stack_top - $$ + 0x100 + 15) / 16      ; paragraphs

        %include "help.inc"
start:
        helpopt 'LOADMOD', ' [file[.KMD] [arguments] | /U name]'
        cld
        mov     sp, stack_top
        mov     bx, IMAGE
        mov     ah, 0x4A                ; give back what we do not need
        int     0x21
        mov     si, 0x81                ; the command line, ends with 0
        mov     bl, [0x80]
        xor     bh, bh
        mov     byte [si + bx], 0
        mov     ax, 0x4C44              ; where the list of modules is
        mov     bx, KM_LIST
        mov     di, 0xFFFF
        int     0x2F
        cmp     di, 0xFFFF
        jne     .kernel
        call    say
        db      'This DOS has no kernel modules', 13, 10, 0
        jmp     fail
.kernel:
        mov     [head], di
        mov     [head + 2], es
        mov     ah, 0x52                ; for kmdlink.inc
        int     0x21
        mov     [kl_lol], bx
        mov     [kl_lol + 2], es
        push    cs
        pop     es
        call    skip
        or      al, al
        jz      list
        cmp     al, '/'
        jne     load
        mov     al, [si + 1]
        and     al, 0xDF
        cmp     al, 'U'
        jne     usage
        add     si, 2
        jmp     unload

usage:  call    say
        db      'Loads, lists and unloads kernel modules.', 13, 10, 13, 10
        db      'LOADMOD file[.KMD] [arguments]', 13, 10
        db      'LOADMOD', 13, 10
        db      'LOADMOD /U name', 13, 10, 0
nomem:  call    say
        db      'Not enough memory', 13, 10, 0
fail:   mov     ax, 0x4C01
        int     0x21

; ---- listing ----------------------------------------------------------------

list:   les     di, [head]
        les     di, [es:di]
        mov     ax, es
        or      ax, ax
        jnz     .title
        call    say
        db      'No modules loaded', 13, 10, 0
        jmp     short done
.title: call    say
        db      'Module    Segment   Bytes', 13, 10, 0
.each:  mov     si, KMD.name
        mov     cx, 8
.name:  mov     al, [es:si]
        call    putc
        inc     si
        loop    .name
        call    say
        db      '  ', 0
        mov     ax, es
        call    hexw
        call    say
        db      '    ', 0
        mov     ax, [es:KMD.keep]
        mov     cl, 4
        shl     ax, cl
        call    decw
        call    crlf
        les     di, [es:KMD.next]
        mov     ax, es
        or      ax, ax
        jnz     .each
done:   mov     ax, 0x4C00
        int     0x21

; ---- loading ----------------------------------------------------------------

load:   push    si                      ; out of the way, see above
        xor     ax, ax
        xchg    ax, [0x2C]
        mov     es, ax
        mov     ah, 0x49
        int     0x21
        mov     bx, IMAGE
        mov     al, 2                   ; last fit
        call    alloc
        jc      nomem
        mov     es, ax
        xor     si, si
        xor     di, di
        mov     cx, IMAGE * 8
        rep     movsw
        mov     bx, ds
        cli
        mov     ss, ax
        sti
        push    ax
        mov     ax, .moved
        push    ax
        retf
.moved: push    cs
        pop     ds
        mov     es, bx                  ; the PSP alone stays below
        mov     bx, 0x10
        mov     ah, 0x4A
        int     0x21
        push    cs
        pop     es
        pop     si
        mov     di, fname               ; the file's name, .KMD if it has
        xor     dx, dx                  ; no extension (DX: a dot seen)
.copy:  lodsb
        cmp     al, ' '
        jbe     .named
        cmp     al, '/'
        je      .named
        cmp     al, '\'
        jne     .dot
        xor     dx, dx
.dot:   cmp     al, '.'
        jne     .put
        inc     dx
.put:   cmp     di, fname + 79
        jae     .copy
        stosb
        jmp     .copy
.named: dec     si
        mov     [args], si
        or      dx, dx
        jnz     .open
        mov     ax, '.K'
        stosw
        mov     ax, 'MD'
        stosw
.open:  mov     byte [di], 0
        mov     dx, fname
        mov     ax, 0x3D00
        int     0x21
        jnc     .opened
        call    say
        db      'Cannot open ', 0
        mov     si, fname
        call    puts
        call    crlf
        jmp     fail
.opened:
        mov     [handle], ax
        xchg    ax, bx
        mov     dx, hdr                 ; its header
        mov     cx, KMD_size
        mov     ah, 0x3F
        int     0x21
        jc      .notkmd
        cmp     ax, cx
        jne     .notkmd
        cmp     word [hdr], 'KM'
        jne     .notkmd
        cmp     word [hdr + 2], 'D' + 256 * KMD_VERSION
        je      .kmd
.notkmd:
        call    say
        db      'Not a kernel module: ', 0
        mov     si, fname
        call    puts
        call    crlf
        jmp     fail
.kmd:   mov     si, hdr + KMD.name      ; not twice
        call    find
        jc      .new
        call    say
        db      'Already loaded: ', 0
        call    putname
        jmp     fail
.new:   mov     bx, [handle]
        mov     ax, 0x4202              ; its size: within the memory asked
        xor     cx, cx                  ; for, and 64 KB
        xor     dx, dx
        int     0x21
        jc      .notkmd
        or      dx, dx
        jnz     .notkmd
        mov     [size], ax
        mov     cx, [hdr + KMD.paras]
        cmp     cx, 0x1000
        ja      .notkmd
        add     ax, 15
        rcr     ax, 1
        shr     ax, 1
        shr     ax, 1
        shr     ax, 1
        cmp     ax, cx
        ja      .notkmd
        mov     ax, 0x4200              ; back to its start
        xor     cx, cx
        xor     dx, dx
        int     0x21
        mov     bx, [hdr + KMD.paras]
        mov     al, 0x40                ; in upper memory if it fits there
        call    alloc
        jnc     .got
        mov     bx, [hdr + KMD.paras]
        mov     al, 0                   ; else low, first fit
        call    alloc
        jc      nomem
.got:
        mov     [mod + 2], ax
        mov     bx, [handle]
        mov     cx, [size]
        push    ds
        mov     ds, ax
        xor     dx, dx
        mov     ah, 0x3F
        int     0x21
        pop     ds
        pushf
        mov     ah, 0x3E
        int     0x21
        popf
        jc      .readerr
        mov     es, [mod + 2]           ; its block: its own, named
        mov     ax, es
        dec     ax
        mov     es, ax
        inc     ax
        mov     [es:1], ax
        mov     si, hdr + KMD.name
        mov     di, 8
        mov     cx, 4
        rep     movsw
        mov     ax, [hdr + KMD.init]
        call    callmod
        jnc     .keep
        call    modmsg
        call    free
        jmp     fail
.readerr:
        call    free
        jmp     .notkmd
.keep:  mov     es, [mod + 2]           ; what it keeps
        or      ax, ax
        jz      .all
        add     ax, 15
        rcr     ax, 1
        shr     ax, 1
        shr     ax, 1
        shr     ax, 1
        cmp     ax, 2                   ; (its header at least)
        jae     .shrink
        mov     ax, 2
.shrink:
        cmp     ax, [hdr + KMD.paras]
        jae     .all
        mov     bx, ax
        mov     ah, 0x4A
        int     0x21
.all:   mov     ax, es                  ; its size now, from its MCB
        dec     ax
        push    ds
        mov     ds, ax
        mov     ax, [3]
        pop     ds
        mov     [es:KMD.keep], ax
        mov     di, [es:KMD.dev]        ; its device
        or      di, di
        jz      .list
        mov     dx, es
        call    kl_link
.list:  lds     si, [head]              ; first in the list
        cli
        mov     ax, [si]
        mov     [es:KMD.next], ax
        mov     ax, [si + 2]
        mov     [es:KMD.next + 2], ax
        mov     word [si], 0
        mov     [si + 2], es
        sti
        push    cs
        pop     ds
        mov     si, hdr + KMD.name
        call    putname.s
        call    say
        db      ' loaded', 13, 10, 0
        jmp     done

; ---- unloading --------------------------------------------------------------

unload: call    skip
        or      al, al
        jz      usage
        mov     [args], si
        mov     di, hdr + KMD.name      ; the name, as in a header
        mov     cx, 8
.name:  lodsb
        cmp     al, ' '
        jbe     .pad
        cmp     al, 'a'
        jb      .store
        cmp     al, 'z'
        ja      .store
        sub     al, 0x20
.store: stosb
        loop    .name
        jmp     short .find
.pad:   mov     al, ' '
        rep     stosb
.find:  mov     si, hdr + KMD.name
        call    find                    ; ES = it, [link] = the link to it
        jnc     .found
        call    say
        db      'Not loaded: ', 0
        call    putname
        jmp     fail
.found: mov     [mod + 2], es
        cmp     word [es:KMD.exit], 0
        je      .stays
        mov     dx, es                  ; its device out first: not while
        mov     di, [es:KMD.dev]        ; it is open
        or      di, di
        jz      .exit
        call    kl_unlink
        jnc     .exit
        call    say
        db      'In use: ', 0
        jmp     short .named
.exit:  mov     es, [mod + 2]
        mov     ax, [es:KMD.exit]
        call    callmod
        jnc     .gone
        call    modmsg                  ; it stays: its device again
        mov     es, [mod + 2]
        mov     dx, es
        mov     di, [es:KMD.dev]
        or      di, di
        jz      .fail
        call    kl_link
.fail:  jmp     fail
.stays: call    say
        db      'Cannot be unloaded: ', 0
.named: call    putname
        jmp     fail
.gone:  les     di, [mod]
        lds     bx, [link]
        cli
        mov     ax, [es:KMD.next]
        mov     [bx], ax
        mov     ax, [es:KMD.next + 2]
        mov     [bx + 2], ax
        sti
        push    cs
        pop     ds
        call    free
        mov     si, hdr + KMD.name
        call    putname.s
        call    say
        db      ' unloaded', 13, 10, 0
        jmp     done

; ---- helpers ----------------------------------------------------------------

; The module named at SI (8 characters): ES = its segment, [link] = the far
; pointer that leads to it. Carry if there is none.
find:   les     bx, [head]
.next:  mov     dx, [es:bx + 2]
        or      dx, dx
        jz      .none
        mov     [link], bx
        mov     [link + 2], es
        mov     es, dx
        push    si
        mov     di, KMD.name
        mov     cx, 4
        repe    cmpsw
        pop     si
        je      .ret
        mov     bx, KMD.next
        jmp     .next
.none:  stc
.ret:   ret

; BX paragraphs with strategy AL, upper memory linked in for it: AX = the
; segment, or carry
alloc:  push    bx
        xor     ah, ah
        push    ax
        mov     ax, 0x5802
        int     0x21
        mov     cl, al                  ; CL = link state, CH = strategy
        mov     ax, 0x5800
        int     0x21
        mov     ch, al
        mov     ax, 0x5803
        mov     bx, 1
        int     0x21
        pop     bx
        mov     ax, 0x5801
        int     0x21
        pop     bx
        mov     ah, 0x48
        int     0x21
        pushf
        push    ax
        mov     bl, ch
        xor     bh, bh
        mov     ax, 0x5801
        int     0x21
        mov     bl, cl
        mov     ax, 0x5803
        int     0x21
        pop     ax
        popf
        ret

; Far call to offset AX of the module, CS = DS = its segment, ES:SI = the
; arguments. Its carry and AX, DX.
callmod:
        mov     [mod], ax
        mov     si, [args]
        mov     di, fname
        push    ds
        push    cs
        pop     es
        mov     ds, [mod + 2]
        call    far [cs:mod]
        pop     ds
        ret

; Its message, DX in its segment (0: none)
modmsg: or      dx, dx
        jz      .ret
        push    ds
        mov     ds, [cs:mod + 2]
        mov     si, dx
.char:  lodsb
        or      al, al
        jz      .end
        call    putc
        jmp     .char
.end:   pop     ds
        call    crlf
.ret:   ret

free:   mov     es, [mod + 2]
        mov     ah, 0x49
        int     0x21
        ret

; The name in hdr, without blanks, and a new line (.s: SI, no new line)
putname:
        mov     si, hdr + KMD.name
        call    .s
        jmp     crlf
.s:     mov     cx, 8
.char:  lodsb
        cmp     al, ' '
        je      .ret
        call    putc
        loop    .char
.ret:   ret

skip:   lodsb
        cmp     al, ' '
        je      skip
        cmp     al, 9
        je      skip
        dec     si
        ret

puts:   lodsb
        or      al, al
        jz      .ret
        call    putc
        jmp     puts
.ret:   ret

say:    pop     si                      ; the text after the CALL
        call    puts
        jmp     si

crlf:   mov     al, 13
        call    putc
        mov     al, 10
putc:   push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        ret

hexw:   push    ax
        mov     al, ah
        call    .byte
        pop     ax
.byte:  push    ax
        mov     cl, 4
        shr     al, cl
        call    .digit
        pop     ax
        and     al, 15
.digit: add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 7
        jmp     putc

decw:   xor     dx, dx                  ; AX, as long as it is
        mov     bx, 10
        div     bx
        push    dx
        or      ax, ax
        jz      .out
        call    decw
.out:   pop     ax
        add     al, '0'
        jmp     putc

%include "kmdlink.inc"

; ---- data -------------------------------------------------------------------

        align   2
bss:
        absolute bss
kl_lol: resd    1                       ; the List of Lists
head:   resd    1                       ; the kernel's pointer to the list
mod:    resd    1                       ; a module: offset to call, segment
link:   resd    1                       ; the pointer that leads to it
args:   resw    1
handle: resw    1
size:   resw    1
hdr:    resb    KMD_size
fname:  resb    84
        resb    256
stack_top:
