; SPDX-License-Identifier: GPL-3.0-only
; DISKCOPY: copy a whole diskette.  DISKCOMP: compare two of them.
; DISKCOMP.COM is built from this file too (diskcomp.asm defines COMP).
;
;   DISKCOPY [drive1: | file [drive2: | file]] [/1] [/V]
;   DISKCOMP [drive1: | file [drive2: | file]] [/1] [/8]
;
;   /1  only the first side     /V  verify what was written
;   /8  only 8 sectors of each track
;
; As MS-DOS 5's: the same prompts, a diskette of another format (or none)
; formatted while copying, a new serial number on the copy. As much of the
; source as memory holds is read at once: a 360 KB diskette needs one swap
; in one drive.
;
; LionsDOS extension: either side can be a disk image file instead of a
; drive, read and written exactly as it is (no new serial number), e.g.
; DISKCOPY A: GAME.IMG, then DISKCOPY GAME.IMG A:. The file must not be on
; the diskette drive.
;
; Errorlevel: DISKCOPY 0 copied, 1 with write errors, 3 with read errors
; or when the source could not be read; DISKCOMP 0 the same, 1 different,
; 3 could not compare; both 2 after Ctrl-C, 4 when they cannot start.
        cpu     8086
        org     0x100

O_ONE   equ     1                       ; /1
O_TWO   equ     2                       ; /V or /8

D_DRV   equ     0                       ; desc: drive (0 = A:), FFh: a file
D_UNIT  equ     1                       ;   BIOS unit
D_HAND  equ     2                       ;   file handle
D_NAME  equ     4                       ;   the name as given
D_SIZE  equ     6

%ifdef COMP
%define SWITCH2 '8'
%else
%define SWITCH2 'V'
%endif

start:  cld
        mov     sp, stack_top
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     ax, bss_end + 15 + 63 * 16 ; buffers: after us, on 1 KB
        mov     cl, 4                   ; (no 64 KB line through the boot
        shr     ax, cl                  ; sector's two, nor any sector)
        mov     dx, cs
        add     ax, dx
        and     al, 0xC0
        mov     [bufseg], ax
        add     ax, 64                  ; its 1 KB for the boot sector
        cmp     ax, [2]
        jbe     .room
        mov     si, m_memory
        jmp     die
.room:  mov     dx, abort
        mov     ax, 0x2523
        int     0x21
        call    parse
        mov     bx, src
        mov     si, name1
        call    describe
        mov     bx, dst
        mov     si, name2
        call    describe
        call    sameunit

again:  mov     byte [level], 0
        mov     byte [fmt], 0
        mov     byte [newser], 0
        mov     byte [fmtsaid], 0
        mov     bx, src
        call    open
        jc      ended
        mov     bx, src                 ; the prompts
        mov     si, w_first
        call    insert
        cmp     byte [single], 0
        jne     .key
        mov     bx, dst
        mov     si, w_second
        call    insert
.key:   mov     al, [src + D_DRV]
        and     al, [dst + D_DRV]
        inc     al
        jz      .boot                   ; two files: nothing to insert
        call    presskey
.boot:  mov     bx, src
        call    readboot
        jnc     .geo
        call    say
%ifdef COMP
        db      13, 10, 'FIRST diskette bad or incompatible', 13, 10, 0
%else
        db      13, 10, 'SOURCE diskette bad or incompatible', 0
%endif
        jmp     ended
.geo:   mov     di, spt
        call    geometry
        mov     ax, [spt]
        mov     [tsec], ax
%ifdef COMP
        test    byte [opts], O_TWO
        jz      .sides
        mov     word [tsec], 8
%endif
.sides: mov     ax, [heads]
        test    byte [opts], O_ONE
        jz      .nh
        mov     al, 1
.nh:    mov     [nh], ax
        mul     word [cyls]
        mov     [total], ax
        mov     ax, [tsec]
        mov     cl, 5
        shl     ax, cl
        mov     [tparas], ax
        mov     bx, [bufseg]            ; the boot sector, the format's
        add     bx, 64                  ; fields (and DISKCOMP's track)
%ifdef COMP
        add     bx, ax
%endif
        mov     [bigseg], bx
        mov     cx, ax
        mov     ax, [2]                 ; the end of our memory
        sub     ax, bx
        jbe     .nomem
        xor     dx, dx
        div     cx
        mov     [cap], ax
        or      ax, ax
        jnz     .tell
.nomem: mov     si, m_memory
        jmp     die
.tell:  call    say
%ifdef COMP
        db      13, 10, 'Comparing ', 0
%else
        db      13, 10, 'Copying ', 0
%endif
        mov     ax, [cyls]
        call    putdec
        call    say
        db      ' tracks', 13, 10, 0
        mov     ax, [tsec]
        call    putdec
        call    say
        db      ' sectors per track, ', 0
        mov     ax, [nh]
        call    putdec
        call    say
        db      ' side(s)', 13, 10, 0
        mov     word [t], 0

pass:   mov     ax, [total]             ; the tracks of this pass
        sub     ax, [t]
        cmp     ax, [cap]
        jb      .n
        mov     ax, [cap]
.n:     mov     [n], ax
        cmp     byte [single], 0
        je      .read
        cmp     word [t], 0
        je      .read
        mov     bx, src
        mov     si, w_first
        call    insert
        call    presskey
.read:  mov     bx, src
        call    usedrive
        mov     es, [bigseg]
        mov     ax, [t]
.rtrack:
        call    where
        call    gettrack
        jnc     .rnext
        mov     byte [level], 3
        call    readerr
.rnext: call    nexttrack
        jb      .rtrack
        cmp     byte [single], 0
        je      .first
        mov     bx, dst
        mov     si, w_second
        call    insert
        call    presskey
.first: cmp     word [t], 0
        jne     .other
        mov     es, [bigseg]
        call    firstdst
        jc      ended
.other: mov     bx, dst
        call    usedrive
        mov     es, [bigseg]
        mov     ax, [t]
.wtrack:
        call    where
%ifdef COMP
        call    comparetrack
%else
        call    puttrack
%endif
        call    nexttrack
        jb      .wtrack
        mov     ax, [t]
        add     ax, [n]
        mov     [t], ax
        cmp     ax, [total]
        jb      pass

%ifdef COMP
        cmp     byte [level], 0
        jne     another
        call    say
        db      13, 10, 'Compare OK', 13, 10, 0
%else
        cmp     byte [level], 0
        je      .serial
        call    say
        db      13, 10, 'Target diskette may be unusable', 13, 10, 0
.serial:
        cmp     byte [newser], 0
        je      another
        call    say
        db      13, 10, 'Volume Serial Number is ', 0
        mov     ax, [serial + 2]
        call    puthex
        mov     al, '-'
        call    putc
        mov     ax, [serial]
        call    puthex
        call    nl
%endif
        jmp     short another

ended:  cmp     byte [level], 4
        je      .said
        mov     byte [level], 3
.said:  call    say
%ifdef COMP
        db      13, 10, 'Compare process ended', 13, 10, 0
%else
        db      13, 10, 'Copy process ended', 13, 10, 0
%endif
another:
        call    closeall
        call    restore
.ask:   call    say
%ifdef COMP
        db      13, 10, 'Compare another diskette (Y/N) ?', 0
%else
        db      13, 10, 'Copy another diskette (Y/N)? ', 0
%endif
        mov     ax, 0x0C01
        int     0x21
        and     al, 0xDF
        cmp     al, 'N'
        je      .no
        cmp     al, 'Y'
        jne     .ask
        call    nl
        jmp     again
.no:    call    nl
        mov     al, [level]
exit:   push    ax
        call    restore
        mov     ah, 0x0D                ; DOS is to read the disks anew
        int     0x21
        pop     ax
        mov     ah, 0x4C
        int     0x21

abort:  push    cs                      ; Ctrl-C
        pop     ds
        mov     al, 2
        jmp     exit

die:    call    puts                    ; SI, then errorlevel 4
        mov     al, 4
        jmp     exit

; ---- the command line ----------------------------------------------------

parse:  mov     si, 0x81
.next:  lodsb
        call    delim
        je      .next
        cmp     al, 13
        je      .ret
        cmp     al, '/'
        je      .switch
        dec     si
        mov     di, name1
        cmp     byte [nargs], 1
        jb      .copy
        mov     di, name2
        je      .copy
        mov     si, m_params
        jmp     die
.copy:  lodsb
        call    delim
        je      .end
        cmp     al, 13
        je      .end
        cmp     al, '/'
        je      .end
        call    upper
        stosb
        jmp     .copy
.end:   dec     si
        mov     byte [di], 0
        inc     byte [nargs]
        jmp     .next
.switch:
        lodsb
        mov     ah, al
        call    upper
        mov     bl, O_ONE
        cmp     al, '1'
        je      .on
        mov     bl, O_TWO
        cmp     al, SWITCH2
        je      .on
        call    say
        db      'Invalid switch - /', 0
        mov     al, ah
        call    putc
        mov     si, m_usage
        jmp     die
.on:    or      [opts], bl
        jmp     .next
.ret:   ret

delim:  cmp     al, ' '                 ; ZF for a blank between words
        je      .ret
        cmp     al, 9
        je      .ret
        cmp     al, ','
        je      .ret
        cmp     al, ';'
        je      .ret
        cmp     al, '='
.ret:   ret

upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        ja      .ret
        sub     al, 0x20
.ret:   ret

; The desc at BX for the name at SI (none: the current drive): a diskette
; drive, or a file.
describe:
        mov     [bx + D_NAME], si
        cmp     byte [si], 0
        jne     .given
        mov     ah, 0x19
        int     0x21
        add     al, 'A'
        mov     [si], al
        mov     byte [si + 1], ':'
.given: cmp     byte [si + 1], ':'
        jne     .file
        cmp     byte [si + 2], 0
        jne     .file
        mov     al, [si]
        sub     al, 'A'
        mov     [bx + D_DRV], al
        call    unitof
        mov     [bx + D_UNIT], ah
        jc      .bad
        push    bx
        mov     bl, al
        inc     bx
        mov     ax, 0x4408              ; removable?
        int     0x21
        pop     bx
        jc      .bad
        or      ax, ax
        jnz     .bad
        ret
.bad:   mov     si, m_drive
        jmp     die
.file:  mov     byte [bx + D_DRV], 0xFF
        ret

; AH = the BIOS unit of drive AL: A: and B: only, both 0 with one drive.
; Carry if it is none of them.
unitof: cmp     al, 1
        ja      .none
        push    cx
        mov     cl, al
        int     0x11
        test    al, 1
        jz      .nope
        mov     ah, cl
        test    al, 0xC0
        jnz     .two
        mov     ah, 0
.two:   mov     al, cl
        pop     cx
        clc
        ret
.nope:  pop     cx
.none:  stc
        ret

; Both on one BIOS unit: one drive, swapped. A file there is refused.
sameunit:
        mov     al, [src + D_DRV]
        mov     ah, [dst + D_DRV]
        cmp     ax, 0xFFFF
        je      .files
        mov     bx, dst
        cmp     al, 0xFF
        je      .file
        mov     bx, src
        cmp     ah, 0xFF
        je      .file
        mov     al, [src + D_UNIT]
        cmp     al, [dst + D_UNIT]
        jne     .ret
        mov     byte [single], 1
.ret:   ret
.files:
%ifdef COMP
        ret
%else
        push    ds                      ; two files: not one, made empty
        pop     es                      ; before it is read
        mov     si, [src + D_NAME]
        mov     di, full
        mov     ah, 0x60
        int     0x21
        jc      .ret
        mov     si, [dst + D_NAME]
        mov     di, full2
        mov     ah, 0x60
        int     0x21
        jc      .ret
        mov     si, full
.cmp:   lodsb
        scasb
        jne     .ret
        or      al, al
        jnz     .cmp
        mov     si, m_self
        jmp     die
%endif
.file:  push    bx                      ; BX = the drive's desc
        mov     si, [src + D_NAME]      ; the file's name
        cmp     bx, src
        jne     .name
        mov     si, [dst + D_NAME]
.name:  mov     di, full
        push    ds
        pop     es
        mov     ah, 0x60
        int     0x21
        pop     bx
        jc      .ret                    ; opening it will say
        mov     al, [full]
        sub     al, 'A'
        call    unitof
        jc      .ret
        cmp     ah, [bx + D_UNIT]
        jne     .ret
        mov     si, m_same
        jmp     die

; ---- prompts ---------------------------------------------------------------

; "Insert SOURCE diskette" for the desc at BX, if it is a drive; SI = word
insert: cmp     byte [bx + D_DRV], 0xFF
        je      .ret
        call    say
        db      13, 10, 'Insert ', 0
        call    puts
        call    say
        db      ' diskette in drive ', 0
        mov     al, [bx + D_DRV]
        add     al, 'A'
        call    putc
        call    say
        db      ':', 13, 10, 0
.ret:   ret

presskey:                               ; (the line ends before the key,
        call    say                     ; as in MS-DOS)
        db      13, 10, 'Press any key to continue . . .', 13, 10, 0
        mov     ax, 0x0C08
.key:   int     0x21
        mov     ah, 8                   ; an extended key: its second byte
        or      al, al
        jz      .key
        ret

; ---- tracks ----------------------------------------------------------------

; [cyl], [head] of track AX
where:  push    ax
        xor     dx, dx
        div     word [nh]
        mov     [cyl], ax
        mov     [head], dl
        pop     ax
        ret

; The next track, at the next buffer: below the end of the pass (CF)?
nexttrack:
        mov     dx, es
        add     dx, [tparas]
        mov     es, dx
        inc     ax
        mov     dx, [t]
        add     dx, [n]
        cmp     ax, dx
        ret

; Set the diskette parameters for the desc at BX, if a drive; for the
; target, to format it when that is to be
usedrive:
        cmp     byte [bx + D_DRV], 0xFF
        je      .ret
        mov     dl, [bx + D_UNIT]
        xor     al, al
        cmp     bx, src
        je      .set
        mov     al, [fmt]
.set:   jmp     setdpt
.ret:   ret

; Open a source file (the desc at BX); carry after saying why not
open:   cmp     byte [bx + D_DRV], 0xFF
        jne     .ok
        mov     dx, [bx + D_NAME]
        mov     ax, 0x3D00
        int     0x21
        jc      .fail
        mov     [bx + D_HAND], ax
.ok:    clc
        ret
.fail:  call    say
        db      13, 10, 'Cannot open ', 0
        mov     si, [bx + D_NAME]
        call    puts
        call    nl
        stc
        ret

closeall:
        mov     bx, [src + D_HAND]
        call    .close
        mov     bx, [dst + D_HAND]
        mov     word [src + D_HAND], 0
        mov     word [dst + D_HAND], 0
.close: or      bx, bx
        jz      .ret
        mov     ah, 0x3E
        int     0x21
.ret:   ret

; The boot sector and the sector after it, of the desc at BX, to bufseg.
; Carry on failure.
readboot:
        push    ax
        mov     es, [bufseg]
        cmp     byte [bx + D_DRV], 0xFF
        je      .file
        mov     word [cyl], 0
        mov     byte [head], 0
        mov     byte [op], 2
        mov     al, 2
        mov     cl, 1
        call    bios
        pop     ax
        ret
.file:  xor     cx, cx
        xor     dx, dx
        mov     ah, 0x3F
        mov     di, 1024
        call    fileio
        pop     ax
        ret

; Read the track [cyl], [head] of the desc at BX to ES:0. Carry on failure.
gettrack:
        push    ax
        mov     byte [op], 2
        mov     ah, 0x3F
        jmp     short trackio

; Write it from ES:0
writetrack:
        push    ax
        mov     byte [op], 3
        mov     ah, 0x40
trackio:
        cmp     byte [bx + D_DRV], 0xFF
        je      .file
        call    track
        pop     ax
        ret
.file:  push    ax
        mov     ax, [cyl]               ; the sector it starts with
        mul     word [heads]
        add     al, [head]
        adc     ah, 0
        mul     word [spt]
        mov     dx, ax                  ; its offset in the image: CX:DX
        mov     cl, 9
        shl     dx, cl
        mov     cl, 7
        shr     ax, cl
        mov     cx, ax
        mov     di, [tparas]
        shl     di, 1
        shl     di, 1
        shl     di, 1
        shl     di, 1
        pop     ax
        call    fileio
        pop     ax
        ret

; DOS call AH (3Fh, 40h) for DI bytes at ES:0, at offset CX:DX in the file
; of the desc at BX. Carry if not all of them.
fileio: push    ax
        push    bx
        mov     bx, [bx + D_HAND]
        mov     ax, 0x4200
        int     0x21
        pop     bx
        pop     ax
        jc      .ret
        push    bx
        push    ds
        mov     bx, [bx + D_HAND]
        mov     cx, di
        push    es
        pop     ds
        xor     dx, dx
        int     0x21
        pop     ds
        pop     bx
        jc      .ret
        cmp     ax, cx
        jne     .short
        ret
.short: stc
.ret:   ret

; "Unrecoverable read error on drive B:", "Side 0, track 7"
readerr:
        call    say
        db      13, 10, 'Unrecoverable read error on ', 0
        jmp     short fault
writeerr:
        call    say
        db      13, 10, 'Unrecoverable write error on ', 0
fault:  push    ax
        cmp     byte [bx + D_DRV], 0xFF
        je      .file
        call    say
        db      'drive ', 0
        mov     al, [bx + D_DRV]
        add     al, 'A'
        call    putc
        mov     al, ':'
        call    putc
        jmp     short .side
.file:  mov     si, [bx + D_NAME]
        call    puts
.side:  call    nl
        call    say
%ifdef COMP
        db      'side ', 0              ; (so in MS-DOS's DISKCOMP)
%else
        db      'Side ', 0
%endif
        mov     al, [head]
        cbw
        call    putdec
        call    say
        db      ', track ', 0
        mov     ax, [cyl]
        call    putdec
        pop     ax
        jmp     nl

%ifdef COMP

; Before the first track of the second: is it of the same format?
; Carry after saying why not.
firstdst:
        mov     bx, dst
        call    open
        jc      .ret
        push    es
        call    readboot
        jc      .bad
        mov     di, geo2
        call    geometry
        mov     si, spt
        mov     cx, 3
        push    ds
        pop     es
        repe    cmpsw
        je      .ok
        call    say
        db      13, 10, 'Drive types or diskette types', 13, 10
        db      'not compatible', 13, 10, 0
        mov     byte [level], 4
        stc
        jmp     short .ok
.bad:   call    say
        db      13, 10, 'SECOND diskette bad or incompatible', 13, 10, 0
.fail:  stc
.ok:    pop     es
.ret:   ret

; Compare track AX of the second with the one at ES:0
comparetrack:
        push    es
        push    ax
        mov     es, [bufseg]
        mov     bx, dst
        call    gettrack
        pop     ax
        pop     es
        jnc     .cmp
        mov     byte [level], 3
        jmp     readerr
.cmp:   push    ds
        push    ax
        cmp     word [cyl], 0           ; the serial number does not count
        jne     .words
        cmp     byte [head], 0
        jne     .words
        cmp     byte [es:38], 0x29
        jne     .words
        mov     ax, [es:39]
        mov     dx, [es:41]
        push    ds
        mov     ds, [bufseg]
        mov     [39], ax
        mov     [41], dx
        pop     ds
.words: mov     cx, [tsec]
        xchg    cl, ch                  ; words: 256 a sector
        mov     ds, [bufseg]
        xor     si, si
        xor     di, di
        repe    cmpsw
        pop     ax
        pop     ds
        je      .ret
        or      byte [level], 1         ; (a read error's 3 stays)
        call    say
        db      13, 10, 'Compare error on', 13, 10, 'side ', 0
        push    ax
        mov     al, [head]
        cbw
        call    putdec
        call    say
        db      ', track ', 0
        mov     ax, [cyl]
        call    putdec
        call    nl
        pop     ax
.ret:   ret

%else

; Before the first track of the target: a file is made; a diskette of
; another format (or none) is formatted; one copied from a diskette gets a
; new serial number. Carry after saying why not.
firstdst:
        mov     bx, dst
        cmp     byte [bx + D_DRV], 0xFF
        jne     .drive
        mov     dx, [bx + D_NAME]
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        mov     [bx + D_HAND], ax
        jnc     .ret
        call    say
        db      13, 10, 'Cannot make ', 0
        mov     si, [bx + D_NAME]
        call    puts
        call    nl
        stc
.ret:   ret
.drive: push    es                      ; as MS-DOS: of no known format, or
        call    readboot                ; other sectors or tracks (the sides
        jc      .format                 ; do not matter)
        mov     di, geo2
        call    geometry
        jc      .format
        mov     ax, [spt]
        cmp     ax, [geo2]
        jne     .format
        mov     ax, [cyls]
        cmp     ax, [geo2 + 4]
        je      .serial
.format:
        mov     byte [fmt], 1
.serial:
        pop     es
        cmp     byte [src + D_DRV], 0xFF
        je      .done
        cmp     byte [es:38], 0x29
        jne     .done
        mov     ah, 0x2A                ; from the date and time, as FORMAT
        int     0x21
        push    cx
        push    dx
        mov     ah, 0x2C
        int     0x21
        pop     ax
        add     ax, dx
        mov     [serial], ax
        mov     [es:39], ax
        pop     ax
        add     ax, cx
        mov     [serial + 2], ax
        mov     [es:41], ax
        mov     byte [newser], 1
.done:  clc
        ret

; Write track AX from ES:0: formatted first when it has to be, verified
; with /V. Says what went wrong.
puttrack:
        push    ax
        mov     bx, dst
        cmp     byte [bx + D_DRV], 0xFF
        jne     .drive
        call    writetrack
        jc      .bad
        jmp     short .ok
.drive: cmp     byte [fmt], 0
        jne     .format
.write: call    writetrack
        jnc     .verify
        cmp     byte [status], 3
        je      .locked
        cmp     byte [fmt], 0           ; not formatted yet: now
        jne     .bad
        mov     byte [fmt], 1
        call    usedrive
.format:
        cmp     byte [fmtsaid], 0
        jne     .fmt
        mov     byte [fmtsaid], 1
        call    say
        db      13, 10, 'Formatting while copying', 13, 10, 0
.fmt:   push    es
        mov     es, [bufseg]
        call    format
        pop     es
        jc      .fmtbad
        call    writetrack
        jc      .bad
.verify:
        test    byte [opts], O_TWO
        jz      .ok
        mov     byte [op], 4
        call    track
        jc      .bad
.ok:    pop     ax
        ret
.fmtbad:
        cmp     byte [status], 3
        jne     .bad
.locked:
        call    say
        db      'Write protect error', 13, 10, 13, 10
        db      'Press CTRL+C to abort,', 13, 10
        db      'or correct this problem and press any other key to continue . . .', 13, 10, 0
        mov     ax, 0x0C08
        int     0x21
        cmp     byte [fmt], 0
        jne     .format
        jmp     .write
.bad:   or      byte [level], 1
        pop     ax
        jmp     writeerr

%endif

; ---- output ----------------------------------------------------------------

putc:   push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret

puts:   push    ax                      ; SI, ends with 0. Keeps SI.
        push    si
.next:  lodsb
        or      al, al
        jz      .end
        call    putc
        jmp     .next
.end:   pop     si
        pop     ax
        ret

say:    push    ax                      ; the text after the CALL
        push    si
        push    bp
        mov     bp, sp
        mov     si, [bp + 6]
        call    puts
.skip:  lodsb
        or      al, al
        jnz     .skip
        mov     [bp + 6], si
        pop     bp
        pop     si
        pop     ax
        ret

nl:     push    ax
        mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        pop     ax
        ret

putdec: push    ax                      ; AX in decimal
        push    cx
        push    dx
        mov     cx, 10
        xor     dx, dx
        div     cx
        or      ax, ax
        jz      .digit
        call    putdec
.digit: mov     al, dl
        add     al, '0'
        call    putc
        pop     dx
        pop     cx
        pop     ax
        ret

puthex: push    cx                      ; AX as 4 digits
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
        pop     cx
        ret

        %include "floppy.inc"

w_first:
%ifdef COMP
        db      'FIRST', 0
w_second:
        db      'SECOND', 0
%else
        db      'SOURCE', 0
w_second:
        db      'TARGET', 0
%endif
m_usage:
%ifdef COMP
        db      13, 10, 'Command format: DISKCOMP [drive1: [drive2:]] [/1] [/8]', 13, 10, 0
%else
        db      13, 10, 'Command Format: DISKCOPY [drive1: [drive2:]] [/1] [/V]', 13, 10, 0
%endif
m_params:
        db      'Too many parameters', 13, 10, 0
m_drive:
        db      13, 10, 'Invalid drive specification', 13, 10
        db      'Specified drive does not exist', 13, 10
        db      'or is non-removable', 13, 10, 0
m_same: db      'The image file is on the diskette drive', 13, 10, 0
%ifndef COMP
m_self: db      'The source and the target are one file', 13, 10, 0
%endif
m_memory:
        db      13, 10, 'Insufficient memory', 13, 10, 0

        align   2
bss:
        absolute bss
src:    resb    D_SIZE
dst:    resb    D_SIZE
spt:    resw    1                       ; the source's geometry (in order)
heads:  resw    1
cyls:   resw    1
geo2:   resw    3                       ; the other's
nh:     resw    1                       ; sides used
tsec:   resw    1                       ; sectors of a track used
tparas: resw    1                       ; their paragraphs
total:  resw    1                       ; tracks
cap:    resw    1                       ; tracks memory holds
t:      resw    1                       ; the first track of this pass
n:      resw    1                       ; tracks in it
cyl:    resw    1
bufseg: resw    1
bigseg: resw    1
serial: resw    2
olddpt: resw    2
head:   resb    1
op:     resb    1
status: resb    1
n1:     resb    1
dptset: resb    1
opts:   resb    1
nargs:  resb    1
single: resb    1
level:  resb    1
fmt:    resb    1
fmtsaid: resb   1
newser: resb    1
dpt:    resb    12
name1:  resb    128                     ; (the command line's 127 at most)
name2:  resb    128
full:   resb    128
full2:  resb    128 + 16
        resb    512
stack_top:
bss_end:
