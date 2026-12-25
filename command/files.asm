; SPDX-License-Identifier: GPL-3.0-only
; The other commands. SI = text behind the command's name.

cmd_rem:
        ret

; ---- directories -------------------------------------------------------
cmd_cd:
%ifndef LITE
        cmp     byte [lfn], 0           ; with long names "CD A B" too,
        je      .short                  ; as Windows'
        call    getrest
        jmp     short .named
%endif
.short: call    getname
.named:
        cmp     byte [path1], 0
        je      .show
        cmp     word [path1 + 1], ':'   ; "CD A:" shows that drive's
        je      .drive
        mov     dx, path1
        mov     ah, 0x3B
        DOSCALL
        jnc     .ret
        mov     si, m_baddir
        jmp     puts
.ret:   ret
.show:  call    showcwd
        jmp     crlf
.drive: mov     al, [path1]
        call    putc
        mov     al, ':'
        call    putc
        mov     al, '\'
        call    putc
        mov     dl, [path1]
        sub     dl, '@'
        mov     si, path2
        mov     ah, 0x47
        DOSCALL
        mov     si, m_baddrive
        jc      .say
        mov     si, path2
        call    puts
        jmp     crlf
.say:   call    crlf
        jmp     puts

cmd_md: mov     ah, 0x39
        mov     bx, m_cannotmkdir
        jmp     short dircall
cmd_rd: mov     ah, 0x3A
        mov     bx, m_cannotrmdir
dircall:
        push    ax
        call    getname
        pop     ax
        cmp     byte [path1], 0
        je      needparam
        mov     dx, path1
        DOSCALL
        jnc     .ret
        mov     si, path1               ; MD: say so if it is there already
        cmp     bx, m_cannotmkdir
        jne     .say
        call    isdir
        jc      .say
        mov     bx, m_direxists
.say:   mov     si, bx
        jmp     puts
.ret:   ret
needparam:
        mov     si, m_needparam
        jmp     puts

; ---- TYPE, DEL, REN ----------------------------------------------------
cmd_type:
        call    getname
        cmp     byte [path1], 0
        je      needparam
        mov     dx, path1
        mov     ax, 0x3D00
        DOSCALL
        jc      .none
        mov     bx, ax
.next:  mov     dx, iobuf
        mov     cx, 256
        mov     ah, 0x3F
        int     0x21
        jc      .end
        or      ax, ax
        jz      .end
        mov     cx, ax
        mov     di, iobuf               ; text ends at Ctrl-Z
        mov     dx, cx
        mov     al, 0x1A
        repne   scasb
        jne     .all
        inc     cx
        sub     dx, cx
        mov     cx, dx
        push    bx
        call    .write
        pop     bx
        jmp     short .end
.all:   mov     cx, dx
        push    bx
        call    .write
        pop     bx
        jmp     .next
.end:   mov     ah, 0x3E
        int     0x21
        ret
.none:  cmp     ax, 3                   ; no such directory
        jne     notfound
        mov     si, m_nopath_
        jmp     short notfound.say
.write: jcxz    .ret
        mov     dx, iobuf
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
.ret:   ret

notfound:                               ; "File not found - NAME", or
        push    ds                      ; what SHARE said
        push    es
        mov     ah, 0x59
        xor     bx, bx
        int     0x21
        pop     es
        pop     ds
        mov     si, m_sharing_
        cmp     al, 0x20
        je      .say
        mov     si, m_denied_           ; a directory, a CD's
        cmp     al, 5
        je      .say
        mov     si, m_notfound_
.say:   call    puts
        mov     si, path1
        call    puts
        call    crlf
        stc
        ret

; A directory in path1 means everything in it
dirtoall:
        mov     si, path1
        call    iswild
        je      .ret
        mov     si, path1
        call    isdir
        jc      .ret
        mov     si, path1
        mov     di, path1
        call    strcpy
        mov     al, [di - 1]
        cmp     al, '\'
        je      .add
        cmp     al, ':'
        je      .add
        mov     al, '\'
        stosb
.add:   mov     si, m_all
        call    strcpy
.ret:   ret

; One name to path1, for commands that take no more (path1 empty: none), and
; the switch AH, 0 for none: [sw] = 1 if it is there. Anything else is said
; to be wrong: carry.
onename:
        mov     byte [path1], 0
        mov     byte [sw], 0
.next:  call    skipdelim
        mov     bx, si
        mov     al, [si]
        or      al, al
        jz      .ret                    ; (no carry)
        cmp     al, '/'
        je      .switch
        cmp     byte [path1], 0
        jne     .many
        push    ax
        call    getname
        pop     ax
        jmp     .next
.switch:
        inc     si
        lodsb
        call    upper
        cmp     al, ah
        jne     .bad
        mov     al, [si]
        cmp     al, '/'
        je      .good
        or      al, al
        jz      .good
        call    isdelim
        jne     .bad
.good:  inc     byte [sw]
        cmp     byte [sw], 1
        je      .next
.many:  mov     si, m_many
        jmp     short .say
.bad:   mov     si, m_badswitch
        inc     bx
.say:   call    puts
        mov     si, bx                  ; and what it is
.end:   inc     si
        mov     al, [si]
        cmp     al, '/'
        je      .cut
        or      al, al
        jz      .cut
        call    isdelim
        jne     .end
.cut:   mov     byte [si], 0
        mov     si, bx
        call    putline
        stc
.ret:   ret

; TRUENAME: the full name behind SUBST, JOIN and ASSIGN, as DOS sees it
cmd_truename:
        xor     ah, ah
        call    onename
        jc      onename.ret
        mov     si, path1
        cmp     byte [si], 0
        jne     .name
        mov     word [si], '.'
.name:  mov     di, path2
        mov     ah, 0x60
        DOSCALL
        jc      .none
        call    crlf
        mov     si, path2
        jmp     putline
.none:  mov     si, m_nopath_
        cmp     al, 3
        je      .say
        mov     si, m_notfound_
.say:   jmp     notfound.say

cmd_del:
        mov     ah, 'P'
        call    onename
        jc      onename.ret
        cmp     byte [path1], 0
        jne     .name
        jmp     needparam
.name:  call    dirtoall
        cmp     byte [sw], 0            ; /P asks for each instead
        jne     .go
        mov     si, path1               ; *.* wants to be confirmed
        call    filepart
        mov     di, m_all
        mov     cx, 4
        repe    cmpsb
        jne     .go
        mov     si, m_sure
        call    yesno
        jc      .ret
.go:    mov     dx, path1
        xor     cx, cx
        mov     ah, 0x4E
        DOSCALL
        jc      .none
        cmp     byte [sw], 0
        je      .next
        call    crlf
.next:  call    foundname               ; to path2
        cmp     byte [sw], 0
        je      .delete
        mov     si, path2               ; "B:\X.TXT,    Delete (Y/N)?"
        mov     di, temp
        mov     ah, 0x60
        DOSCALL
        mov     si, temp - 1
.end:   inc     si
        cmp     byte [si], 0
        jne     .end
        mov     di, si
        mov     si, m_delete
        call    strcpy
        mov     si, temp
        call    yesno
        jc      .deleted
.delete:
        mov     dx, path2
        mov     ah, 0x41
        DOSCALL
        jnc     .deleted
        cmp     byte [sw], 0            ; (/P has named it)
        jne     .denied
        mov     si, path2
        call    putline
.denied:
        mov     si, m_denied
        call    puts
.deleted:
        mov     ah, 0x4F
        DOSCALL
        jnc     .next
.ret:   ret
.none:  mov     si, m_notfound
        jmp     puts

; Directory of path1 + name in the DTA to path2
foundname:
        mov     si, path1
        mov     di, path2
        call    strcpy
        mov     si, path2
        call    filepart
        mov     di, si
        mov     si, dta + 30
        LONGNAME
        jmp     strcpy

cmd_ren:
        call    getname
        mov     di, fname
        call    getname_di
        cmp     byte [fname], 0
        je      needparam
        mov     si, fname               ; the new name has no directory
        call    filepart
        cmp     si, fname
        mov     dx, m_syntax
        jne     .fail
        mov     dx, path1
        mov     cx, 0x10
        mov     ah, 0x4E
        DOSCALL
        mov     dx, m_dupname
        jc      .fail
.next:  cmp     byte [dta + 30], '.'
        je      .skip
        call    foundname
        mov     si, path2               ; new path to pname
        mov     di, pname
        call    strcpy
        mov     si, pname
        call    filepart
        mov     di, si
        mov     si, fname
%ifndef LITE
        cmp     byte [lfn], 0           ; a long name without wildcards:
        je      .merge                  ; as it is
        call    iswild
        je      .merge
        call    strcpy
        jmp     short .named
%endif
.merge: call    merge
.named: mov     dx, path2
        mov     di, pname
        mov     ah, 0x56
        DOSCALL
        mov     dx, m_dupname
        jc      .fail
        mov     si, path1               ; without wildcards that is all
        call    iswild
        jne     .ret
.skip:  mov     ah, 0x4F
        DOSCALL
        jnc     .next
.ret:   ret
.fail:  mov     si, dx
        jmp     puts

; Name pattern SI applied to the name in the DTA, result to DI; to its long
; name if it has one, as Windows 95: * up to its last dot, ? one character
merge:
%ifndef LITE
        push    si
        mov     si, dta + 30
        LONGNAME
        mov     bx, si
        pop     si
        cmp     bx, lname
        jne     .short
.long:  lodsb
        or      al, al
        jz      .lend
        cmp     al, '*'
        je      .star
        cmp     al, '?'
        je      .one
        cmp     al, '.'
        je      .dot
        stosb                           ; as it is, in place of one
        mov     al, [bx]
        or      al, al
        jz      .long
        cmp     al, '.'
        je      .long
        inc     bx
        jmp     .long
.one:   mov     al, [bx]
        or      al, al
        jz      .long
        cmp     al, '.'
        je      .long
        stosb
        inc     bx
        jmp     .long
.star:  call    .lastdot
        cmp     byte [si], 0            ; at the end: all of the rest
        jne     .copy
.all:   cmp     byte [bx], 0
        je      .long
        mov     dx, bx
        inc     dx
.copy:  cmp     bx, dx
        jae     .long
        mov     al, [bx]
        stosb
        inc     bx
        jmp     .copy
.dot:   stosb
        call    .lastdot
        mov     bx, dx
        cmp     byte [bx], '.'
        jne     .long
        inc     bx
        jmp     .long
.lend:  cmp     byte [di - 1], '.'      ; "NAME." is NAME
        jne     .lz
        dec     di
.lz:    mov     [di], al
        ret
.lastdot:                               ; DX = the last dot from BX on, or
        push    bx                      ; the end
        xor     dx, dx
.ld:    mov     al, [bx]
        or      al, al
        jz      .lde
        cmp     al, '.'
        jne     .ldn
        mov     dx, bx
.ldn:   inc     bx
        jmp     .ld
.lde:   or      dx, dx
        jnz     .ldr
        mov     dx, bx
.ldr:   pop     bx
        ret
%endif
.short: push    di
        mov     di, fcb1
        mov     ax, 0x2900
        int     0x21
        mov     si, dta + 30
        mov     di, fcb2
        mov     ax, 0x2900
        int     0x21
        mov     si, fcb1 + 1
        mov     bx, fcb2 + 1
        mov     cx, 11
.next:  cmp     byte [si], '?'
        jne     .keep
        mov     al, [bx]
        mov     [si], al
.keep:  inc     si
        inc     bx
        loop    .next
        pop     di
        mov     si, fcb1 + 1
        mov     cx, 8
        call    .part
        mov     si, fcb1 + 9
        cmp     byte [si], ' '
        je      .end
        mov     al, '.'
        stosb
        mov     cx, 3
        call    .part
.end:   mov     byte [di], 0
        ret
.part:  lodsb
        cmp     al, ' '
        je      .pret
        stosb
        loop    .part
.pret:  ret

; ---- COPY --------------------------------------------------------------
cmd_copy:
        mov     byte [concat], 0
        mov     byte [mode], 0
        mov     di, pname               ; sources, each ending in 0, then 0
.source:
        mov     dx, pname + 126         ; all of them fit there
        call    .token
        inc     di
.more:  call    skipblank
        call    .switch
        je      .more
        cmp     byte [si], '+'
        jne     .last
        inc     si
        mov     byte [concat], 1
        jmp     .source
.last:  mov     byte [di], 0
        cmp     byte [pname], 0
        jne     .given
        jmp     needparam
.given: mov     di, fname               ; destination, may be missing
        mov     dx, fname + 127
        call    .token
        push    si                      ; "*.TXT ALL.TXT" joins them too
        cmp     byte [concat], 0
        jne     .notone
        cmp     byte [fname], 0
        je      .notone
        mov     si, fname
        call    iswild
        je      .notone
        mov     si, pname
        call    iswild
        jne     .notone
        mov     si, fname
        call    isdir
        jnc     .notone
        mov     byte [concat], 1
.notone:
        pop     si
        cmp     byte [mode], 0
        jne     .mode
        cmp     byte [concat], 0        ; joined files are taken as text
        je      .mode
        mov     byte [mode], 'A'
.mode:  mov     al, [mode]
        push    ax
.after: call    skipblank               ; a switch at the end is only for
        call    .switch                 ; the destination
        je      .after
        mov     al, [mode]
        mov     [destmode], al
        pop     ax
        mov     [mode], al
        mov     word [count], 0
        call    bigalloc
        mov     si, m_nomem
        jc      .say
        mov     word [hout], 0
        cmp     byte [concat], 0
        je      .each
        ; a + b + c to one file, the first one if there is no other
        cmp     byte [fname], 0
        jne     .havedest
        mov     si, pname
        mov     di, fname
        call    strcpy
.havedest:
        call    copyjoin
        jmp     short .sum
.each:  mov     si, pname
        call    copyeach
.sum:   call    bigfree
        mov     ax, [count]
        xor     dx, dx
        mov     cl, 9
        call    putnum
        mov     si, m_copied
.say:   call    puts
.ret:   ret
.switch:                                ; skip /A /B /V; ZF set if one
        cmp     byte [si], '/'
        jne     .swret
        inc     si
        mov     al, [si]
        or      al, al
        jz      .swret
        inc     si
        call    upper
        cmp     al, 'V'
        je      .swret
        cmp     al, 'A'
        je      .ab
        cmp     al, 'B'
        jne     .badsw
.ab:    mov     [mode], al
        cmp     al, al
.swret: ret
.badsw: mov     al, [si - 1]            ; anything else: nothing is
        push    ax                      ; copied; the switch as typed
        mov     si, m_badswitch
        call    puts
        pop     ax
        call    putc
        call    crlf
        jmp     mainloop
.token: call    skipdelim
        call    .switch
        je      .token
        push    di
%ifndef LITE
        xor     ah, ah                  ; AH = 1 between quotes
%endif
.char:  mov     al, [si]              ; DX = end of the room for it
        or      al, al
        jz      .tokend
%ifndef LITE
        cmp     byte [lfn], 0           ; with long names as getname
        je      .plain
        cmp     al, '"'
        jne     .quoted
        inc     si
        xor     ah, 1
        jmp     .char
.quoted:
        or      ah, ah
        jnz     .take
%endif
.plain: call    isdelim
        je      .tokend
        cmp     al, '/'
        je      .tokend
        cmp     al, '+'
        je      .tokend
.take:  inc     si
        cmp     di, dx
        jae     .char
%ifndef LITE
        cmp     byte [lfn], 0
        jne     .case
%endif
        call    upper
.case:  stosb
        jmp     .char
.tokend:
        pop     ax                      ; "CON:" is CON, as MS-DOS's COPY
        inc     ax                      ; has it, but "A:" a drive
        inc     ax
        cmp     di, ax
        jbe     .tokout
        cmp     byte [di - 1], ':'
        jne     .tokout
        dec     di
.tokout:
        mov     byte [di], 0
        ret

; Copy the file or files SI to [fname]. Carry if a message was shown.
copyeach:
        mov     di, path1
        call    strcpy
        call    dirtoall
        mov     si, path1
        call    iswild
        mov     byte [wild], 0
        jne     .single
        mov     byte [wild], 1
        mov     dx, path1
        mov     cx, 0
        mov     ah, 0x4E
        DOSCALL
        jc      .none
.next:  call    foundname
        mov     si, path2
        call    puts
        call    crlf
        call    copyone
        jc      .ret
        mov     ah, 0x4F
        DOSCALL
        jnc     .next
        clc
.ret:   ret
.none:  jmp     notfound
.single:
        mov     dx, path1               ; found first, as by MS-DOS's (and
        xor     cx, cx                  ; by APPEND only with /X); devices
        mov     ah, 0x4E                ; too
        DOSCALL
        jc      .none
        mov     si, path1
        mov     di, path2
        call    strcpy
        mov     si, path1
        call    filepart
        mov     di, dta + 30
        call    strcpy
        jmp     copyone

; Copy path2, whose name is in the DTA, to its place by [fname]
copyone:
        call    makedest                ; to iobuf
        call    opensource
        jc      .fail
        test    dl, 0x80
        jnz     .device
        call    truedest                ; onto itself?
        jc      .device
        mov     si, path2
        call    samefile
        jne     .device
        mov     bx, [hin]
        mov     ah, 0x3E
        int     0x21
        mov     si, m_itself
        jmp     short .say
.device:
        call    copyfirst               ; with one floppy drive for both,
        pushf                           ; read before the diskettes change
        push    ax
        mov     dx, iobuf
        xor     cx, cx
        mov     ah, 0x3C
        DOSCALL
        pop     cx
        jc      .cannotpop
        mov     [hout], ax
        mov     ax, cx
        popf
        call    copydata.have
        pushf
        jc      .nodate
        mov     bx, [hin]               ; a copy keeps the date
        mov     ax, 0x4400
        int     0x21
        test    dl, 0x80
        jnz     .nodate
        mov     ax, 0x5700
        int     0x21
        mov     bx, [hout]
        mov     ax, 0x5701
        int     0x21
.nodate:
        mov     bx, [hin]
        mov     ah, 0x3E
        int     0x21
        mov     bx, [hout]
        mov     ah, 0x3E
        int     0x21
        popf
        jc      .full
        inc     word [count]
        clc
        ret
.full:  mov     dx, iobuf               ; SI = why
        mov     ah, 0x41
        DOSCALL
        jmp     short .say
.cannotpop:
        popf
.cannot:
        mov     bx, [hin]
        mov     ah, 0x3E
        int     0x21
        mov     si, m_cannotcreate
        jmp     short .say
.fail:  jmp     notfound
.say:   call    puts
        stc
        ret

opensource:                             ; path2; DL = device information
        mov     dx, path2
        mov     ax, 0x3D00
        DOSCALL
        jc      .ret
        mov     [hin], ax
        mov     bx, ax
        mov     ax, 0x4400
        int     0x21
.ret:   ret

; Where does the file named in the DTA go? [fname] may be empty, a directory,
; a name or a pattern. Result to iobuf.
makedest:
        mov     si, fname
        mov     di, iobuf
        call    strcpy
        cmp     di, iobuf
        je      .all
        mov     si, fname
        call    isdir
        mov     di, iobuf               ; DI = end of the string again
        mov     si, iobuf
        pushf
        call    strcpy
        popf
        jc      .name
        mov     al, [di - 1]
        cmp     al, '\'
        je      .all
        cmp     al, ':'
        je      .all
        mov     al, '\'
        stosb
.all:   mov     si, dta + 30            ; the name found, long if it is
        LONGNAME
        jmp     strcpy
.name:  mov     si, fname
        call    iswild
        jne     .ret
        mov     si, iobuf
        call    filepart
        mov     di, si
        mov     si, fname
        call    filepart
        jmp     merge
.ret:   ret

; First part of [hin] to the buffer, before the destination is made
copyfirst:
        mov     bx, [hin]
        mov     ax, 0x4400
        int     0x21
        mov     [destmode + 1], dl      ; bit 7: a device
        and     dl, 0x80
        cmp     byte [mode], 'A'
        jne     .mode
        or      dl, 0x80
.mode:  mov     [cols], dl
        jmp     short copydata.read

; All of [hin] to [hout]. Carry and SI = the message if the disk is full or
; the source cannot be read.
copydata:
        call    copyfirst
.have:  jc      .rderr
        or      ax, ax
        jz      .end
        jmp     short .got
.next:  test    byte [destmode + 1], 0x80
        jnz     .more                   ; a short part ends a file
        cmp     ax, [bufsize]
        jb      .end
.more:  call    .read
        jc      .rderr
        or      ax, ax
        jz      .end
.got:   mov     [got], ax
        mov     cx, ax
        mov     dx, ax
        mov     ah, 0                   ; AH = 1: this was the last part
        test    byte [cols], 0x80       ; devices and text end at Ctrl-Z
        jz      .write
        push    es
        mov     es, [bufseg]
        xor     di, di
        mov     al, 0x1A
        repne   scasb
        pop     es
        mov     cx, dx
        jne     .write
        lea     cx, [di - 1]
        mov     ah, 1
.write: push    ax
        jcxz    .wrote
        mov     bx, [hout]
        push    ds
        mov     ds, [bufseg]
        xor     dx, dx
        mov     ah, 0x40
        int     0x21
        pop     ds
        jc      .fail
        cmp     ax, cx
        jb      .short
.wrote: pop     ax
        or      ah, ah
        mov     ax, [got]               ; how much was read
        jz      .next
.end:   clc
        ret
.read:  mov     bx, [hin]               ; AX = bytes read to the buffer
        mov     cx, [bufsize]
        push    ds
        mov     ds, [bufseg]
        xor     dx, dx
        mov     ah, 0x3F
        int     0x21
        pop     ds
        ret
.short: mov     bx, [hout]              ; devices may take less
        mov     ax, 0x4400
        int     0x21
        test    dl, 0x80
        jnz     .wrote
.fail:  pop     ax
        mov     si, m_full
        stc
        ret
.rderr: mov     si, m_readerror         ; not a short copy that looks fine
        ret

; Join the sources at pname to fname
copyjoin:
        mov     si, fname               ; in a directory: the first name
        call    isdir
        jc      .file
        mov     si, pname
        call    filepart
        mov     di, dta + 30
        call    strcpy
        call    makedest
        jmp     short .open
.file:  mov     si, fname
        mov     di, iobuf
        call    strcpy
.open:  mov     byte [appending], 0
        call    truedest
        mov     si, pname               ; "copy a+b" appends to a
        mov     [srcs], si
        call    samefile
        jne     .create
        mov     dx, iobuf
        mov     ax, 0x3D01
        DOSCALL
        jc      .create
        mov     [hout], ax
        mov     si, pname
        call    putline
        mov     [srcs], si              ; behind it
        mov     byte [appending], 1
        mov     ax, [hout]
        mov     bx, ax
        xor     cx, cx
        xor     dx, dx
        mov     ax, 0x4202
        int     0x21
        jmp     short .sources
.create:
        mov     dx, iobuf
        xor     cx, cx
        mov     ah, 0x3C
        DOSCALL
        mov     si, m_cannotcreate
        jc      .say
        mov     [hout], ax
.sources:
        mov     si, [srcs]
.source:
        cmp     byte [si], 0
        je      .done
        mov     di, path1
        call    strcpy
        mov     [srcs], si
        mov     si, path1
        call    iswild
        je      .wild
        mov     si, path1
        mov     di, path2
        call    strcpy
        call    .one
        jc      .full
        jmp     .sources
.wild:  mov     dx, path1
        xor     cx, cx
        mov     ah, 0x4E
        DOSCALL
.found: jc      .sources
        call    foundname
        call    .one
        jc      .full
        mov     ah, 0x4F
        DOSCALL
        jmp     .found
.done:  mov     bx, [hout]
        cmp     byte [destmode], 'A'
        jne     .close
        cmp     byte [appending], 0
        jne     .close
        mov     dx, m_ctrlz
        mov     cx, 1
        mov     ah, 0x40
        int     0x21
.close: mov     ah, 0x3E
        int     0x21
        mov     word [count], 1
        clc
        ret
.full:  mov     bx, [hout]              ; SI = why
        mov     ah, 0x3E
        int     0x21
.say:   call    puts
        stc
        ret
.one:   mov     si, path2
        call    putline
        mov     si, path2
        call    samefile                ; the destination, emptied already
        jne     .open1
        mov     si, m_lost
        jmp     short .lost
.open1: call    opensource
        jc      .skip                   ; missing parts are left out
        call    copydata
        pushf
        mov     bx, [hin]
        mov     ah, 0x3E
        int     0x21
        popf
        ret
.lost:  call    puts
.skip:  clc
        ret

; The true name of the destination iobuf to line; carry if it has none
truedest:
        mov     si, iobuf
        mov     di, line
        mov     byte [di], 0
        mov     ah, 0x60
        DOSCALL
        ret

; ZF set if file SI is the destination, whose true name is in line
samefile:
        mov     di, temp
        mov     ah, 0x60
        DOSCALL
        jc      .no
        mov     si, temp
        mov     di, line
.cmp:   lodsb
        cmp     al, [di]
        lea     di, [di + 1]
        jne     .ret
        or      al, al
        jnz     .cmp
.ret:   ret
.no:    or      sp, sp                  ; not the same
        ret

; ---- DIR ---------------------------------------------------------------
S_WIDE  equ     1
S_PAGE  equ     2
S_BARE  equ     4
S_ALL   equ     8
S_SUB   equ     16

cmd_dir:
        mov     byte [sw], 0
        mov     byte [dirhead], 0
        mov     word [amask], 0
        mov     byte [path1], 0
.arg:   call    skipdelim
        mov     al, [si]
        or      al, al
        jz      .parsed
        cmp     al, '/'
        je      .switch
        call    getname
        jmp     .arg
.switch:
        inc     si
        lodsb
        or      al, al
        jz      .parsed
        call    upper
        mov     ah, S_WIDE
        cmp     al, 'W'
        je      .set
        mov     ah, S_PAGE
        cmp     al, 'P'
        je      .set
        mov     ah, S_BARE
        cmp     al, 'B'
        je      .set
        mov     ah, S_SUB
        cmp     al, 'S'
        je      .set
        mov     ah, S_ALL
        cmp     al, 'A'
        je      .attrs
        mov     si, m_syntax
        jmp     puts
.attrs: cmp     byte [si], ':'          ; /A:H, /A-D, /AHS
        jne     .attr
        inc     si
.attr:  xor     dx, dx                  ; DH = 0FFh after "-"
.anext: lodsb
        cmp     al, '-'
        jne     .letter
        not     dh
        jmp     .anext
.letter:
        call    upper
        mov     bx, .letters
.look:  mov     dl, [bx + 1]
        cmp     al, [bx]
        je      .found_a
        add     bx, 2
        cmp     bx, .letters + 10
        jb      .look
        dec     si
        call    isdelim
        je      .set
        cmp     al, '/'
        je      .set
        mov     si, m_syntax
        jmp     puts
.found_a:
        or      [amask], dl
        not     dh
        and     dl, dh
        or      [awant], dl
        jmp     .attr
.set:   or      [sw], ah
        jmp     .arg
.letters:
        db      'H', 2, 'S', 4, 'D', 0x10, 'A', 0x20, 'R', 1
.parsed:
        mov     byte [lines], 0
        mov     byte [cols], 0
        mov     word [count], 0
        mov     word [total], 0
        mov     word [total + 2], 0
        cmp     byte [path1], 0
        jne     .given
        mov     si, m_all
        mov     di, path1
        call    strcpy
.given: cmp     word [path1 + 1], ':'   ; "DIR A:" is its current directory
        jne     .notdrive
        mov     si, m_all
        mov     di, path1 + 2
        call    strcpy
.notdrive:
        call    dirtoall
        mov     si, path1               ; NAME means NAME.*
        call    filepart
        mov     di, si
.dot:   lodsb
        cmp     al, '.'
        je      .hasdot
        or      al, al
        jnz     .dot
        dec     si
        mov     di, si
        mov     si, m_all + 1
        call    strcpy
.hasdot:
        cmp     byte [path1 + 1], ':'
        mov     dl, 0
        jne     .current
        mov     dl, [path1]
        sub     dl, '@'
.current:
        push    dx
        test    byte [sw], S_BARE
        jnz     .bare
        call    showlabel               ; then the search, as MS-DOS: a path
.bare:  test    byte [sw], S_SUB        ; that is not there gets no header
        jz      .one
        jmp     .tree
.one:   call    .find
        jnc     .found
        mov     si, m_pathnf
        cmp     ax, 3
        je      .fail
        mov     si, m_denied
        cmp     ax, 5
        je      .fail
        stc
.found: pushf
        call    .head
        popf
        jc      .none
        call    .entries
.summary:
        cmp     word [count], 0         ; /A let none through
        je      .none
        pop     dx
        test    byte [sw], S_BARE
        jnz     .ret
        push    dx
        call    .counts
        pop     dx
        mov     ah, 0x36
        int     0x21
        cmp     ax, 0xFFFF
        je      .ret
        mul     bx                      ; free sectors, then their bytes:
        mov     si, dx                  ; 64 KB clusters go past 16 bits
        mul     cx
        xchg    ax, si
        mov     di, dx
        mul     cx
        add     ax, di
        mov     dx, ax
        mov     ax, si
        mov     cl, 28
        call    putnum
        mov     si, m_free
        jmp     puts
.none:  pop     dx
        test    byte [sw], S_BARE       ; bare: not a word, as MS-DOS 5
        jnz     .ret
        mov     si, m_notfound
        jmp     puts
.ret:   ret

.fail:  pop     dx
        jmp     puts

; /S: each directory with something found, from path1's on, the
; subdirectories by name (as MS-DOS 5), then the sum of all
.tree:  mov     si, path1               ; the pattern apart, path1 the
        call    filepart                ; directory
        push    si
        mov     di, spat
        call    strcpy
        pop     si
        mov     byte [si], 0
        xor     ax, ax
        mov     [gcount], ax
        mov     [gtotal], ax
        mov     [gtotal + 2], ax
        call    .walk
        cmp     word [gcount], 0        ; nothing anywhere: as without /S,
        jne     .total                  ; the first one's header and "not
        mov     si, path1               ; found"
        mov     di, path1
        call    strcpy
        mov     si, spat
        call    strcpy
        jmp     .one
.total: mov     si, gcount
        mov     di, count
        movsw
        movsw
        movsw
        test    byte [sw], S_BARE
        jnz     .summary
        mov     si, m_listed
        call    puts
        jmp     .summary

; path1 = a directory ("B:\SUB\", "B:", ""): it with spat, then those in it
.walk:  mov     si, path1
        mov     di, path1
        call    strcpy
        push    di                      ; where its name ends
        mov     si, spat
        call    strcpy
        xor     ax, ax
        mov     [count], ax
        mov     [total], ax
        mov     [total + 2], ax
        mov     [cols], al
        call    .find
        jc      .subs
        mov     byte [dirhead], 1       ; the header with the first entry
        call    .entries                ; /A lets through
        mov     byte [dirhead], 0
        cmp     word [count], 0
        je      .subs
        mov     si, count
        mov     di, gcount
        lodsw
        add     [di], ax
        lodsw
        add     [di + 2], ax
        lodsw
        adc     [di + 4], ax
        test    byte [sw], S_BARE
        jnz     .subs
        call    .counts
.subs:  pop     di
        push    di
        mov     byte [di], 0            ; none visited yet
.sub:   pop     cx                      ; the next one by name: the least
        push    cx                      ; after the last visited (behind
        sub     cx, path1               ; this one's name in path1)
        mov     si, path1
        mov     di, path2
        rep     movsb
        mov     si, m_all
        call    strcpy
        mov     byte [sbest], 0
        mov     dx, path2
        mov     cx, 0x10                ; not into hidden ones, as MS-DOS
        call    dirfind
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
        je      .take
        mov     si, dta + 30
        call    namecmp
        jae     .other
.take:  mov     si, dta + 30
        mov     di, sbest
        call    strcpy
.other: mov     ah, 0x4F
        DOSCALL
        jnc     .cand
.picked:
        pop     di
        cmp     byte [sbest], 0
        je      .wdone
        push    di
        mov     si, sbest
        call    strcpy
        mov     ax, '\'
        stosw
        call    .walk
        jmp     .sub
.wdone: mov     byte [di], 0
        ret

.counts:
        mov     ax, [count]
        xor     dx, dx
        mov     cl, 9
        call    putnum
        mov     si, m_files
        call    puts
        mov     ax, [total]
        mov     dx, [total + 2]
        mov     cl, 10
        call    putnum
        mov     si, m_bytes
        jmp     puts

.entries:
        call    .entry
        mov     ah, 0x4F
        DOSCALL
        jnc     .entries
        cmp     byte [cols], 0
        je      .ret
        mov     byte [cols], 0
        jmp     .newline

.head:  mov     si, path1               ; directory part, made complete
        mov     di, path2
        call    strcpy
        mov     si, path2
        call    filepart
        mov     word [si], 'X'
        mov     si, path2               ; as seen, not resolved as AH=60h
        mov     di, temp                ; would do SUBST and JOIN
        mov     ax, 0x4C44
        mov     bx, 4
        int     0x2F
        mov     si, temp
        call    filepart
        mov     byte [si], 0
        cmp     si, temp + 3
        jbe     .root
        mov     byte [si - 1], 0
.root:
%ifndef LITE
        cmp     byte [lfn], 0           ; its long names, but not where
        je      .short1                 ; that would undo a SUBST
        mov     si, path2
        mov     di, iobuf
        xor     cx, cx
        mov     ax, 0x7160
        stc
        int     0x21
        jc      .short1
        mov     al, [iobuf]
        cmp     al, [temp]
        jne     .short1
        mov     si, iobuf
        call    filepart
        mov     byte [si], 0
        cmp     si, iobuf + 3
        jbe     .lroot
        mov     byte [si - 1], 0
.lroot: mov     si, iobuf
        mov     di, temp
        call    strcpy
%endif
.short1:
        mov     byte [lines], 1         ; bare: one less, as MS-DOS
        test    byte [sw], S_BARE
        jnz     .nohead
        mov     si, m_dirof
        test    byte [sw], S_SUB        ; /S: a line before, no blank, as
        jz      .head1                  ; MS-DOS 5
        call    .newline
        inc     si
.head1: call    puts
        mov     si, temp
        call    puts
        call    .newline
        call    .newline
        mov     byte [lines], 5         ; with the label and serial number
.nohead:
        ret

.find:  mov     cx, 0x10
        test    byte [sw], S_ALL
        jz      .normal
        mov     cl, 0x16
.normal:
        mov     dx, path1
        call    dirfind
        jc      .nodir
        test    byte [dta + 21], 0x40   ; NUL is no file
        jz      .nodir
        mov     al, 18
        stc
.nodir: ret

.entry: mov     al, [dta + 21]          ; /A with attributes
        and     al, [amask]
        cmp     al, [awant]
        jne     .ret
        cmp     byte [dirhead], 0
        je      .headed
        mov     byte [dirhead], 0
        call    .head
.headed:
        inc     word [count]
        test    byte [dta + 21], 0x10   ; a directory's size is not counted:
        jnz     .counted                ; a CD's have one (MSCDEX)
        mov     ax, [dta + 26]
        add     [total], ax
        mov     ax, [dta + 28]
        adc     [total + 2], ax
.counted:
        test    byte [sw], S_WIDE
        jnz     .wide
        test    byte [sw], S_BARE
        jz      .full
        mov     si, dta + 30
        cmp     byte [si], '.'
        je      .ret
        test    byte [sw], S_SUB        ; /S: with the directory, as MS-DOS
        jz      .bname
        mov     si, temp
        call    puts
        mov     al, '\'
        cmp     byte [temp + 3], 0      ; "B:\" has its backslash
        je      .broot
        call    putc
.broot: mov     si, dta + 30
.bname: LONGNAME                ; the long name, if there is one
        call    puts
        jmp     .newline
.full:  mov     si, dta + 30
        mov     cx, 9
        cmp     byte [si], '.'
        je      .dots
        call    .field
        mov     cx, 4
        call    .field
        jmp     short .size
.dots:  mov     cx, 13
        call    .raw
.size:  test    byte [dta + 21], 0x10
        jz      .number
        mov     si, m_dir
        call    puts
        jmp     short .date
.number:
        mov     ax, [dta + 26]
        mov     dx, [dta + 28]
        mov     cl, 9
        call    putnum
.date:  mov     al, ' '
        call    putc
        mov     bx, [dta + 24]
        mov     ax, bx
        mov     cl, 5
        shr     ax, cl
        and     al, 15
        call    put2
        mov     al, '-'
        call    putc
        mov     al, bl
        and     al, 31
        call    put2
        mov     al, '-'
        call    putc
        mov     al, bh
        shr     al, 1
        add     al, 80
        cmp     al, 100
        jb      .year
        sub     al, 100
.year:  call    put2
        mov     al, ' '
        call    putc
        call    putc
        mov     bx, [dta + 22]
        mov     al, bh
        mov     cl, 3
        shr     al, cl
        mov     dl, 'a'
        cmp     al, 12
        jb      .am
        mov     dl, 'p'
        sub     al, 12
.am:    or      al, al
        jnz     .hour
        mov     al, 12
.hour:  push    dx
        push    bx
        xor     ah, ah
        xor     dx, dx
        mov     cl, 2
        call    putnum
        pop     bx
        mov     al, ':'
        call    putc
        mov     ax, bx
        mov     cl, 5
        shr     ax, cl
        and     al, 63
        call    put2
        pop     ax
        call    putc
%ifndef LITE
        LONGNAME                ; and the long name behind it, as
        cmp     si, lname               ; Windows 95's DIR
        jne     .newline
        mov     di, dta + 30
.differ:
        mov     al, [si]
        cmp     al, [di]
        jne     .other1
        inc     si
        inc     di
        or      al, al
        jnz     .differ
        jmp     short .newline
.other1:
        mov     al, ' '
        call    putc
        mov     si, lname
        call    puts
%endif
.newline:
        call    crlf
        test    byte [sw], S_PAGE
        jz      .nret
        inc     byte [lines]
        call    lastrow                 ; a screen full, the header counts:
        cmp     [lines], al             ; as MS-DOS
        jb      .nret
        call    cmd_pause
        call    crlf
        mov     si, m_continuing
        call    puts
        mov     si, temp
        call    puts
        mov     al, ')'
        call    putc
        call    crlf
        mov     byte [lines], 2
.nret:  ret
.field: ; name part at SI up to a dot, padded to CX columns
        lodsb
        or      al, al
        jz      .endstr
        cmp     al, '.'
        je      .blanks
        call    putc
        loop    .field
        ret
.endstr:
        dec     si
.blanks:
        mov     al, ' '
        call    putc
        loop    .blanks
        ret
.raw:   lodsb
        or      al, al
        jz      .endstr
        call    putc
        loop    .raw
        ret
.wide:  mov     si, dta + 30            ; five columns of 16
        mov     cx, 16
        test    byte [dta + 21], 0x10
        jz      .wname
        mov     al, '['
        call    putc
        dec     cx
.wname: lodsb
        or      al, al
        jz      .wend
        call    putc
        dec     cx
        jmp     .wname
.wend:  test    byte [dta + 21], 0x10
        jz      .wpad
        mov     al, ']'
        call    putc
        dec     cx
.wpad:  inc     byte [cols]
        cmp     byte [cols], 5
        jb      .blanks
        mov     byte [cols], 0
        jmp     .newline

; AH=4Eh for DX, CX, without APPEND /X: as in MS-DOS, DIR lists only what
; it is told to
dirfind:
        mov     ax, 0xB700
        int     0x2F
        cmp     al, 0xFF
        jne     .plain
        mov     ax, 0xB706
        int     0x2F
        push    bx
        and     bh, 0x7F
        mov     ax, 0xB707
        int     0x2F
        pop     bx
        mov     ah, 0x4E
        DOSCALL
        pushf
        push    ax
        mov     ax, 0xB707
        int     0x2F
        pop     ax
        popf
        ret
.plain: mov     ah, 0x4E
        DOSCALL
        ret

; Volume label of drive DL (0 = current)
cmd_vol:
        call    getname
        mov     dl, 0
        cmp     byte [path1 + 1], ':'
        jne     showlabel
        mov     dl, [path1]
        sub     dl, '@'
showlabel:
        call    crlf
        or      dl, dl
        jnz     .given
        mov     ah, 0x19
        int     0x21
        inc     ax
        mov     dl, al
.given: mov     di, temp                ; by an FCB with the drive's
        mov     ax, 0x00FF              ; number: in the root of its disk,
        stosw                           ; also for a SUBST, ASSIGNed once
        xor     ax, ax
        stosw
        stosw
        mov     al, 8
        mov     ah, dl
        stosw
        mov     al, '?'
        mov     cx, 11
        rep     stosb
        add     dl, '@'
        push    dx
        mov     dx, temp                ; the disk first: a disk error comes
        mov     ah, 0x11                ; before the heading, as in MS-DOS
        int     0x21
        pop     dx
        push    ax
        mov     si, m_volume
        call    puts
        mov     al, dl
        call    putc
        pop     ax
        mov     si, m_nolabelled
        or      al, al
        jnz     .say
        mov     si, m_is
        call    puts
        mov     si, dta + 8             ; without the blanks behind it
        mov     di, dta + 8 + 11
.trim:  mov     byte [di], 0
        dec     di
        cmp     byte [di], ' '
        je      .trim
.say:   call    puts
        call    crlf
        mov     bl, dl                  ; the serial number, if the disk has one
        sub     bl, '@'
        mov     dx, temp
        mov     ax, 0x6900
        int     0x21
        jc      .ret
        mov     si, m_serial
        call    puts
        mov     ax, [temp + 4]
        call    hexword
        mov     al, '-'
        call    putc
        mov     ax, [temp + 2]
        call    hexword
        jmp     crlf
.ret:   ret

hexword:                                ; AX as four hex digits
        mov     cx, 4
.digit: push    cx
        mov     cl, 4
        rol     ax, cl
        push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 7
.put:   call    putc
        pop     ax
        pop     cx
        loop    .digit
        ret

; ---- environment -------------------------------------------------------
cmd_set:
        call    skipblank
        cmp     byte [si], 0
        je      .list
        mov     di, temp                ; name in upper case, value as it is
.name:  lodsb
        or      al, al
        jz      .syntax
        cmp     al, '='
        je      .value
        call    upper
        stosb
        jmp     .name
.value: mov     byte [di], 0
        cmp     di, temp
        je      .syntax
        mov     bx, si
        mov     si, temp
        jmp     setenv
.syntax:
        mov     si, m_syntax
        jmp     puts
.list:  push    ds
        mov     es, [rseg]
        mov     es, [es:0x2C]
        xor     di, di
.entry: cmp     byte [es:di], 0
        je      .done
.char:  mov     al, [es:di]
        inc     di
        or      al, al
        jz      .eol
        call    putc
        jmp     .char
.eol:   call    crlf
        jmp     .entry
.done:  pop     ds
        push    cs
        pop     es
        ret

; Set variable DS:SI to the string DS:BX; an empty one removes it
setenv: mov     es, [rseg]
        mov     es, [es:0x2C]
        call    findenv
        jc      .new
        push    si                      ; remove the old entry: AX = its
        push    ds                      ; start, ES:DI = its value
        push    es
        pop     ds
        mov     si, di
        mov     di, ax
.skip:  lodsb
        or      al, al
        jnz     .skip
.move:  cmp     byte [si], 0            ; shift the rest down
        je      .moved
.mchar: lodsb
        stosb
        or      al, al
        jnz     .mchar
        jmp     .move
.moved: mov     word [di], 0            ; two: also when none are left
        pop     ds
        pop     si
.new:   cmp     byte [bx], 0            ; SET X= removes X, but PATH ; leaves
        jne     .add                    ; PATH= as in MS-DOS: DESQview 1.03
        cmp     si, e_path              ; needs one
        jne     .ret
.add:   push    si
        push    bx
        xor     cx, cx                  ; length of "name=value", 0
.len1:  lodsb
        inc     cx
        or      al, al
        jnz     .len1
        mov     si, bx
.len2:  lodsb
        inc     cx
        or      al, al
        jnz     .len2
        call    endenv                  ; DI = the final zero
        mov     ax, es                  ; size of the block
        dec     ax
        push    ds
        mov     ds, ax
        mov     ax, [3]
        pop     ds
        push    cx
        mov     cl, 4
        shl     ax, cl
        pop     cx
        sub     ax, di
        dec     ax
        cmp     ax, cx
        pop     bx
        pop     si
        jb      .full
        call    strcpy
        mov     al, '='
        stosb
        mov     si, bx
        call    strcpy
        inc     di
        mov     byte [es:di], 0
.ret:   push    cs
        pop     es
        ret
.full:  push    cs
        pop     es
        mov     si, m_noenv
        jmp     puts
endenv: xor     di, di
.next:  cmp     byte [es:di], 0
        je      .ret
.skip:  inc     di
        cmp     byte [es:di - 1], 0
        jne     .skip
        jmp     .next
.ret:   ret

cmd_path:
        call    skipdelim_path
        cmp     byte [si], 0
        je      .show
        cmp     byte [si], ';'
        jne     .set
        inc     si
.set:   push    si
.up:    mov     al, [si]
        call    upper
        mov     [si], al
        inc     si
        or      al, al
        jnz     .up
        pop     bx
        mov     si, e_path
        jmp     setenv
.show:  mov     di, e_path
        call    getenv
        mov     si, m_nopath
        jc      puts_
        cmp     byte [es:di], 0         ; PATH= is no path either
        je      puts_
        mov     si, e_path
        call    puts
        mov     al, '='
        call    putc
.char:  mov     al, [es:di]
        inc     di
        or      al, al
        jz      .end
        call    putc
        jmp     .char
.end:   push    cs
        pop     es
        jmp     crlf
puts_:  jmp     puts
skipdelim_path:                         ; blanks and =, but not ;
        lodsb
        cmp     al, '='
        je      skipdelim_path
        call    isblank
        je      skipdelim_path
        dec     si
        ret

cmd_prompt:
        call    skipdelim_path
        mov     bx, si
        mov     si, e_prompt
        jmp     setenv

; ---- small ones --------------------------------------------------------
cmd_ver:
        call    crlf
        mov     si, m_version
        call    puts
        jmp     crlf

; AL = the last row of the screen: 24, or more on EGA and later
lastrow:
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     al, [0x484]
        pop     ds
        cmp     al, 24
        jae     .ret
        mov     al, 24
.ret:   ret

cmd_cls:
        mov     ax, 0x4400              ; only if this is the screen
        mov     bx, 1
        int     0x21
        test    dl, 0x80
        jz      .file
        mov     ah, 0x0F
        int     0x10
        push    bx
        mov     dl, ah
        dec     dx
        call    lastrow
        mov     dh, al
        xor     cx, cx
        mov     bh, 7
        mov     ax, 0x0600
        int     0x10
        pop     bx
        xor     dx, dx
        mov     ah, 2
        int     0x10
        ret
.file:  mov     al, 12
        jmp     putc

; ON and OFF at SI: AL = 1 or 0, ZF clear if neither, CF set if nothing
getonoff:
        call    skipdelim
        cmp     byte [si], 0
        stc
        je      .ret
        call    getword
        mov     di, w_on
        call    isword
        mov     al, 1
        je      .ok
        mov     di, w_off
        call    isword
        mov     al, 0
.ok:    clc
.ret:   ret

cmd_break:
        call    getonoff
        jc      .show
        jne     badsyntax
        mov     dl, al
        mov     ax, 0x3301
        int     0x21
        ret
.show:  mov     si, m_breakis
        call    puts
        mov     ax, 0x3300
        int     0x21
        mov     al, dl
        jmp     onoff
badsyntax:
        mov     si, m_syntax
        jmp     puts

cmd_verify:
        call    getonoff
        jc      .show
        jne     badsyntax
        xor     dl, dl
        mov     ah, 0x2E
        int     0x21
        ret
.show:  mov     si, m_verifyis
        call    puts
        mov     ah, 0x54
        int     0x21
        jmp     onoff

cmd_ctty:
        call    getname
        mov     dx, path1
        mov     ax, 0x3D02
        int     0x21
        mov     si, m_syntax
        jc      .say
        mov     bx, ax
        mov     ax, 0x4400
        int     0x21
        test    dl, 0x80
        jz      .close
        or      dl, 3                   ; now the standard input and output
        xor     dh, dh
        mov     ax, 0x4401
        int     0x21
        push    bx                      ; "CTTY COM1 > NUL": no old handle
        call    endredir                ; may come back over it later
        pop     bx
        xor     cx, cx
.dup:   mov     ah, 0x46
        int     0x21
        inc     cx
        cmp     cx, 3
        jb      .dup
.close: mov     ah, 0x3E
        int     0x21
        ret
.say:   jmp     puts

; Numbers separated by anything, from SI: up to four to "number". CX = count
getnumbers:
        mov     di, number
        xor     cx, cx
.next:  mov     al, [si]
        or      al, al
        jz      .ret
        cmp     al, 13
        je      .ret
        sub     al, '0'
        cmp     al, 9
        jbe     .digits
        inc     si
        jmp     .next
.digits:
        xor     bx, bx
.digit: mov     al, [si]
        sub     al, '0'
        cmp     al, 9
        ja      .store
        inc     si
        cbw
        push    ax
        mov     ax, 10
        mul     bx
        mov     bx, ax
        pop     ax
        add     bx, ax
        jmp     .digit
.store: mov     [di], bx
        inc     di
        inc     di
        inc     cx
        cmp     cx, 4
        jb      .next
.ret:   ret

; Ask with prompt BX, answer to SI
ask:    mov     si, bx
        call    puts
        mov     byte [inbuf], 30
        mov     dx, inbuf
        mov     ah, 0x0A
        int     0x21
        mov     bl, [inbuf + 1]
        xor     bh, bh
        mov     byte [inbuf + 2 + bx], 0
        mov     si, inbuf + 2
        ret

cmd_date:
        call    skipdelim
        cmp     byte [si], 0
        jne     .parse
        push    si
        mov     si, m_curdate
        call    puts
        call    showdate
        pop     si
.ask:   mov     bx, m_newdate
        call    ask
        cmp     byte [si], 0
        je      crlf_
.parse: call    getnumbers
        cmp     cx, 3
        jne     .bad
        mov     ax, [number + 1]        ; month and day below 256
        or      al, [number + 3]
        jnz     .bad
        mov     dh, [number]
        mov     dl, [number + 2]
        mov     cx, [number + 4]
        cmp     cx, 100
        jae     .full
        add     cx, 1900
        cmp     cx, 1980
        jae     .full
        add     cx, 100
.full:  mov     ah, 0x2B
        int     0x21
        or      al, al
        jz      .ret
.bad:   mov     si, m_invdate
        call    puts
        jmp     .ask
.ret:   ret
crlf_:  jmp     crlf

cmd_time:
        call    skipdelim
        cmp     byte [si], 0
        jne     .parse
        push    si
        mov     si, m_curtime
        call    puts
        call    showtime
        pop     si
.ask:   mov     bx, m_newtime
        call    ask
        cmp     byte [si], 0
        je      crlf_
.parse: mov     word [number + 2], 0
        mov     word [number + 4], 0
        mov     word [number + 6], 0
        push    si
        call    getnumbers
        pop     si
        jcxz    .bad
.pm:    lodsb                           ; "3:15p", "12:30a"
        or      al, al
        jz      .set
        call    upper
        cmp     al, 'A'
        je      .am
        cmp     al, 'P'
        jne     .pm
        cmp     byte [number], 12
        jae     .set
        add     byte [number], 12
        jmp     short .set
.am:    cmp     byte [number], 12
        jne     .set
        mov     byte [number], 0
.set:   mov     al, [number + 1]        ; nothing above 255
        or      al, [number + 3]
        or      al, [number + 5]
        or      al, [number + 7]
        jnz     .bad
        mov     ch, [number]
        mov     cl, [number + 2]
        mov     dh, [number + 4]
        mov     dl, [number + 6]
        mov     ah, 0x2D
        int     0x21
        or      al, al
        jz      .ret
.bad:   mov     si, m_invtime
        call    puts
        jmp     .ask
.ret:   ret
