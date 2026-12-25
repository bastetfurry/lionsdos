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
; DISKCOPY (not DISKCOMP), also LionsDOS's: a whole hard disk, a partition
; of one or a CD to an image file, or an image file to a hard disk or a
; partition (after a question: Y overwrites it), sector by sector:
;
;   DISKCOPY #n | #n:p | d: file        DISKCOPY file #n | #n:p | d:
;
; #n is a disk as LSBLK numbers and lists them, #n:p its partition p (1 to
; 4 the primary ones, 5 on the logical drives); d: a hard disk's drive or a
; CD drive (MSCDEX, CDEX.KMD): its partition, the disc. A CD's sectors are
; its data track's 2048 bytes (an .ISO). The image file is not on the disk
; copied; a file holds 4 GB at most. Not to the disk DOS started from, nor
; to one with open files; after writing a whole disk DOS reads its
; partitions anew.
;
; Errorlevel: DISKCOPY 0 copied, 1 with write errors, 3 with read errors
; or when the source could not be read; DISKCOMP 0 the same, 1 different,
; 3 could not compare; both 2 after Ctrl-C, 4 when they cannot start.
        cpu     8086
        org     0x100

%ifndef COMP
struc BLK                               ; a whole disk's side
.on:            resb 1                  ; it is one
.name:          resw 1                  ; as given
.disk:          resw 1                  ; its dk_tab entry
.start:         resd 1                  ; the first sector copied
.size:          resd 1                  ; sectors
endstruc
%endif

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

        %include "help.inc"
start:
%ifdef COMP
        helpopt 'DISKCOMP', ' [drive1: | file [drive2: | file]] [/1] [/8]'
%else
        helpopt 'DISKCOPY', ' [drive1: | file [drive2: | file]] [/1] [/V]'
%endif
        cld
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
%ifndef COMP
        call    whole
%endif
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
%ifndef COMP
        jc      unfit
%endif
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
        je      .yes
        call    nl
        call    nl
        jmp     .ask
.yes:   call    nl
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
presskey_wait:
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
        jnc     .ret
        cmp     byte [status], 0x80     ; no diskette there: again
        stc
        jne     .ret
        call    say
        db      'Not ready - ', 0
        call    putdrive
        call    say
        db      13, 10, 'Make sure a diskette is inserted into', 13, 10
        db      'the drive and the door is closed', 13, 10, 0
%ifdef COMP
        call    presskey
%else
        call    say
        db      13, 10, 'Press CTRL+C to abort,', 13, 10
        db      'or correct this problem and press any other key to continue . . .', 13, 10, 0
        call    presskey_wait
%endif
        jmp     readboot
.ret:   ret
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
putdrive:                               ; the drive of the desc at BX
        mov     al, [bx + D_DRV]
        add     al, 'A'
        call    putc
        mov     al, ':'
        jmp     putc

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
        call    putdrive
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

; The drive cannot make this format (a 1.2 MB one 80 tracks of 9 sectors)
unfit:  mov     sp, stack_top
        cmp     byte [fmtsaid], 0
        jne     .said
        call    sayfmt
.said:  call    say
        db      13, 10, 'Drive types or diskette types', 13, 10
        db      'not compatible', 13, 10, 0
        mov     byte [level], 4
        jmp     ended

sayfmt: call    say
        db      13, 10, 'Formatting while copying', 13, 10, 0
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
        jc      unfit
.format:
        cmp     byte [fmtsaid], 0
        jne     .fmt
        mov     byte [fmtsaid], 1
        call    sayfmt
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
%ifndef COMP
; ---- whole disks (LionsDOS extension) ------------------------------------

; A hard disk, a partition of one or a CD on one side (#n, #n:p as LSBLK
; numbers them, or such a drive's letter), a file on the other: copied
; sector by sector, then exit. Returns when neither side is one; #n of a
; diskette drive becomes its letter there.
whole:  mov     ax, bss_end + 15        ; a buffer on 32 KB: no 64 KB line
        mov     cl, 4                   ; through it
        shr     ax, cl
        mov     dx, cs
        add     ax, dx
        add     ax, 0x7FF
        and     ax, 0xF800
        mov     [dk_bseg], ax
        mov     si, name1
        mov     bx, bsrc
        call    blkname
        mov     si, name2
        mov     bx, bdst
        call    blkname
        mov     al, [bsrc + BLK.on]
        or      al, [bdst + BLK.on]
        jnz     .some
        ret
.some:  mov     si, m_onefile           ; the other: a file
        mov     al, [bsrc + BLK.on]
        and     al, [bdst + BLK.on]
        jnz     .die
        mov     bx, bsrc                ; the disk's side, the file's name
        mov     di, name2
        cmp     byte [bsrc + BLK.on], 0
        jne     .other
        mov     bx, bdst
        mov     di, name1
.other: mov     [bk_blk], bx
        mov     [bk_file], di
        cmp     byte [di], 0
        je      .die
        cmp     byte [di + 1], ':'
        jne     .file
        cmp     byte [di + 2], 0
        je      .die
.file:  mov     si, [bx + BLK.disk]     ; sectors: of 512 bytes, a CD's 2048
        mov     ax, 9
        cmp     byte [si + DK.kind], K_CD
        jne     .shift
        mov     al, 11
.shift: mov     [bk_shift], al
        mov     cl, al
        mov     ax, 0x8000
        shr     ax, cl
        mov     [bk_chunk], ax          ; 32 KB
        mov     al, [di]                ; the file's drive
        sub     al, 'A'
        cmp     byte [di + 1], ':'
        je      .drive
        mov     ah, 0x19
        int     0x21
.drive: mov     [bk_fdrv], al
        call    inside
        mov     si, m_onit
        jc      .die
        cmp     bx, bsrc
        je      toimage
        jmp     fromimage
.die:   jmp     die

; The desc at BX for the name at SI: BLK.on if it is a whole disk's
blkname:
        mov     [bx + BLK.name], si
        cmp     byte [si], '#'
        je      .number
        cmp     byte [si + 1], ':'
        jne     .ret
        cmp     byte [si + 2], 0
        jne     .ret
        mov     al, [si]
        sub     al, 'A'
        cmp     al, 2                   ; A: and B: as ever
        jb      .ret
        mov     [bk_l], al
        call    scan
        mov     si, dk_tab              ; a CD drive's
        mov     cx, [dk_n]
.cd:    cmp     byte [si + DK.kind], K_CD
        jne     .cdnext
        cmp     al, [si + DK.unit]
        je      .whole
.cdnext:
        add     si, DK_size
        loop    .cd
        push    bx                      ; a hard disk's (LionsDOS knows)
        call    lionsof
        pop     bx
        jc      .ret
        cmp     al, 0x80
        jb      .ret
        call    hdisk
        jc      .ret
        mov     [bx + BLK.disk], si
        mov     ax, [bk_s]
        mov     [bx + BLK.start], ax
        mov     ax, [bk_s + 2]
        mov     [bx + BLK.start + 2], ax
        mov     ax, [bk_n]
        mov     [bx + BLK.size], ax
        mov     ax, [bk_n + 2]
        mov     [bx + BLK.size + 2], ax
        jmp     .on
.number:
        inc     si
        call    number
        jc      .nodisk
        call    scan
        cmp     ax, [dk_n]
        jae     .nodisk
        mov     cl, DK_size
        mul     cl
        add     ax, dk_tab
        xchg    ax, si                  ; SI = the disk, AX the name
        cmp     byte [si + DK.kind], K_FLOPPY
        jne     .notfd
        cmp     byte [di], 0            ; a diskette drive: its letter
        jne     .nodisk
        mov     di, [bx + BLK.name]
        mov     al, [si + DK.unit]
        add     al, 'A'
        mov     ah, ':'
        stosw
        mov     byte [di], 0
.ret:   ret
.notfd: cmp     byte [di], 0
        je      .whole
        cmp     byte [di], ':'          ; #n:p
        jne     .nodisk
        cmp     byte [si + DK.kind], K_HARD
        jne     .nodisk
        push    si
        lea     si, [di + 1]
        call    number
        pop     si
        jc      .nodisk
        cmp     byte [di], 0
        jne     .nodisk
        mov     [bk_want], al
        mov     word [bk_n], 0
        mov     word [bk_n + 2], 0
        mov     word [dk_cb], .part
        push    bx
        call    dk_parts
        pop     bx
        mov     ax, [bk_n]
        or      ax, [bk_n + 2]
        jz      .nodisk
        mov     [bx + BLK.disk], si
        mov     ax, [bk_p]
        mov     [bx + BLK.start], ax
        mov     ax, [bk_p + 2]
        mov     [bx + BLK.start + 2], ax
        mov     ax, [bk_n]
        mov     [bx + BLK.size], ax
        mov     ax, [bk_n + 2]
        mov     [bx + BLK.size + 2], ax
        jmp     short .on
.whole: mov     [bx + BLK.disk], si
        mov     ax, [si + DK.size]
        mov     [bx + BLK.size], ax
        mov     ax, [si + DK.size + 2]
        mov     [bx + BLK.size + 2], ax
        or      ax, [si + DK.size]
        mov     si, m_unknown
        jz      .die
.on:    mov     byte [bx + BLK.on], 1
        ret
.nodisk:
        mov     si, m_nodisk
.die:   jmp     die
.part:  mov     al, [dk_pnum]           ; dk_parts': the one wanted, not an
        cmp     al, [bk_want]           ; extended partition
        jne     .pret
        call    dk_parts.isext
        je      .pret
        mov     ax, [dk_psize]
        mov     [bk_n], ax
        mov     ax, [dk_psize + 2]
        mov     [bk_n + 2], ax
        mov     ax, [dk_pstart]         ; (kept from the later ones)
        mov     [bk_p], ax
        mov     ax, [dk_pstart + 2]
        mov     [bk_p + 2], ax
.pret:  ret

; dk_tab once
scan:   cmp     byte [bk_scanned], 0
        jne     .ret
        push    ax
        mov     ax, [dk_bseg]           ; the buffer in our memory
        add     ax, 0x800
        jc      .nomem
        cmp     ax, [2]
        jbe     .mem
.nomem: mov     si, m_memory
        jmp     die
.mem:
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        call    dk_scan
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        inc     byte [bk_scanned]
.ret:   ret

; Decimal number at SI to AX, DI past it. Carry if none.
number: xor     ax, ax
        mov     di, si
.digit: mov     cl, [di]
        sub     cl, '0'
        cmp     cl, 9
        ja      .end
        inc     di
        mov     ch, 10
        mul     ch
        add     al, cl
        adc     ah, 0
        cmp     ax, 256
        jb      .digit
.end:   cmp     di, si
        je      .none
        clc
        ret
.none:  stc
        ret

; LionsDOS's idea of drive [bk_l]: AL = BIOS disk, bk_s = its first sector,
; bk_n its sectors. Carry if it has none (or this is another DOS).
lionsof:  mov     ax, 0x4C44
        xor     bx, bx
        int     0x2F
        or      ax, ax
        stc
        jnz     .ret
        push    si
        push    di
        mov     ax, 0x4C44
        mov     bx, 3
        mov     dl, [bk_l]
        int     0x2F
        mov     [bk_s], cx
        mov     [bk_s + 2], dx
        mov     [bk_n], di
        mov     [bk_n + 2], si
        pop     di
        pop     si
        jc      .ret
        cmp     al, 0xFE                ; none, or a loaded driver's
        cmc
.ret:   ret

; SI = the hard disk of BIOS unit AL in dk_tab; carry if none
hdisk:  mov     si, dk_tab
        mov     cx, [dk_n]
.each:  cmp     byte [si + DK.kind], K_HARD
        jne     .next
        cmp     al, [si + DK.unit]
        je      .ret
.next:  add     si, DK_size
        loop    .each
        stc
.ret:   ret

; Is drive AL on the disk of [bk_blk] lionsof it copies? Carry if so.
inside: push    bx
        push    si
        mov     bx, [bk_blk]
        mov     si, [bx + BLK.disk]
        cmp     byte [si + DK.kind], K_CD
        jne     .hard
        cmp     al, [si + DK.unit]
        je      .yes
        jmp     short .no
.hard:  mov     [bk_l], al
        push    bx
        call    lionsof
        pop     bx
        jc      .no
        cmp     al, [si + DK.unit]
        jne     .no
        mov     ax, [bk_s]              ; start <= its start < start + size
        mov     dx, [bk_s + 2]
        sub     ax, [bx + BLK.start]
        sbb     dx, [bx + BLK.start + 2]
        jb      .no
        sub     ax, [bx + BLK.size]
        sbb     dx, [bx + BLK.size + 2]
        jnb     .no
.yes:   stc
        jmp     short .ret
.no:    clc
.ret:   pop     si
        pop     bx
        ret

; ---- a disk to an image file ----

toimage:
        mov     bx, bsrc
        mov     ax, [bx + BLK.size]     ; under 4 GB
        mov     dx, [bx + BLK.size + 2]
        mov     cl, [bk_shift]
        sub     cl, 9
        jz      .x1
        shl     ax, 1                   ; (a CD's: in 512 bytes, times 4)
        rcl     dx, 1
        shl     ax, 1
        rcl     dx, 1
.x1:    mov     [bk_s], ax              ; the 512-byte sectors
        mov     [bk_s + 2], dx
        mov     si, m_big
        cmp     dx, 0x80
        jae     .die
        mov     dl, [bk_fdrv]           ; room for it
        inc     dx
        mov     ah, 0x36
        int     0x21
        cmp     ax, 0xFFFF
        je      .room                   ; (DOS will say)
        mul     bx
.bps:   cmp     cx, 512
        jbe     .free
        shl     ax, 1
        rcl     dx, 1
        shr     cx, 1
        jmp     .bps
.free:  cmp     dx, [bk_s + 2]
        jne     .cmp
        cmp     ax, [bk_s]
.cmp:   mov     si, m_room
        jb      .die
.room:  mov     dx, [bk_file]
        mov     ah, 0x3C
        xor     cx, cx
        int     0x21
        mov     si, m_create
        jc      .die
        mov     [bk_hand], ax
        call    say
        db      13, 10, 'Copying ', 0
        mov     si, [bsrc + BLK.name]
        call    puts
        call    say
        db      ' to ', 0
        mov     si, [bk_file]
        call    puts
        call    nl
        mov     ax, [bsrc + BLK.size]
        mov     dx, [bsrc + BLK.size + 2]
        call    begin
.next:  call    chunk
        jz      .done
        mov     si, [bsrc + BLK.disk]
        mov     ax, [bsrc + BLK.start]
        mov     dx, [bsrc + BLK.start + 2]
        add     ax, [bk_done]
        adc     dx, [bk_done + 2]
        xor     bx, bx
        mov     byte [dk_op], 2
        call    dk_io
        jc      .rerr
        mov     cl, [bk_shift]
        mov     ax, [bk_this]
        shl     ax, cl
        mov     cx, ax
        mov     bx, [bk_hand]
        push    ds
        mov     ds, [dk_bseg]
        xor     dx, dx
        mov     ah, 0x40
        int     0x21
        pop     ds
        jc      .full
        cmp     ax, cx
        jne     .full
        call    advance
        jmp     .next
.done:  mov     bx, [bk_hand]
        mov     ah, 0x3E
        int     0x21
        mov     si, m_create
        jc      .die
        call    nl
        xor     al, al
        jmp     exit
.rerr:  call    sector
        db      13, 10, 'Read error at sector ', 0
        mov     al, 3
        jmp     short .drop
.full:  mov     si, m_room
        call    puts
        mov     al, 1
.drop:  push    ax                      ; no image that is not one
        mov     bx, [bk_hand]
        mov     ah, 0x3E
        int     0x21
        mov     dx, [bk_file]
        mov     ah, 0x41
        int     0x21
        pop     ax
        jmp     exit
.die:   jmp     die

; ---- an image file to a disk ----

fromimage:
        mov     si, m_cdwrite
        mov     bx, [bdst + BLK.disk]
        cmp     byte [bx + DK.kind], K_CD
        je      .die
        mov     dx, [bk_file]
        mov     ax, 0x3D00
        int     0x21
        mov     si, m_nofile
        jc      .die
        mov     [bk_hand], ax
        mov     bx, ax
        mov     ax, 0x4202              ; its size
        xor     cx, cx
        xor     dx, dx
        int     0x21
        push    ax
        push    dx
        mov     ax, 0x4200
        xor     dx, dx
        int     0x21
        pop     dx
        pop     ax
        mov     [bk_fsize], ax
        mov     [bk_fsize + 2], dx
        mov     cx, [bdst + BLK.size + 2]
        cmp     cx, 0x80
        jae     .fits                   ; 4 GB or more: any file fits
        mov     bx, [bdst + BLK.size]
        mov     ch, cl                  ; CX:BX << 9: the bytes
        mov     cl, bh
        mov     bh, bl
        mov     bl, 0
        shl     bx, 1
        rcl     cx, 1
        cmp     dx, cx
        jne     .cmp
        cmp     ax, bx
.cmp:   mov     si, m_large
        ja      .die
.fits:  mov     ax, 0x3305              ; not the disk DOS started from
        int     0x21
        mov     al, dl
        dec     ax
        call    inside
        mov     si, m_boot
        jc      .die
        call    forget                  ; nor one with open files
        call    say
        db      13, 10, 'All data on ', 0
        mov     si, [bdst + BLK.name]
        call    puts
        call    say
        db      ' will be lost!', 13, 10, 'Proceed with copy (Y/N)? ', 0
        mov     ax, 0x0C01
        int     0x21
        call    nl
        call    upper
        cmp     al, 'Y'
        mov     al, 2
        jne     .exit
        mov     ax, [bk_fsize]          ; the file's sectors, or the disk's
        mov     dx, [bk_fsize + 2]
        add     ax, 511
        adc     dx, 0
        mov     cx, 9
.secs:  shr     dx, 1
        rcr     ax, 1
        loop    .secs
        cmp     dx, [bdst + BLK.size + 2]
        jne     .less
        cmp     ax, [bdst + BLK.size]
.less:  jb      .begin
        mov     ax, [bdst + BLK.size]
        mov     dx, [bdst + BLK.size + 2]
.begin: call    begin
.next:  call    chunk
        jz      .done
        mov     cx, [bk_this]
        push    cx
        mov     cl, 9
        pop     ax
        shl     ax, cl
        mov     cx, ax
        mov     bx, [bk_hand]
        push    ds
        mov     ds, [cs:dk_bseg]
        xor     dx, dx
        mov     ah, 0x3F
        int     0x21
        pop     ds
        mov     si, m_readfile
        jc      .die
        or      ax, ax
        jz      .done
        mov     [bk_got], ax
        mov     di, ax                  ; the last sector filled up
        neg     ax
        and     ax, 511
        mov     cx, ax
        push    es
        mov     es, [dk_bseg]
        xor     al, al
        rep     stosb
        pop     es
        mov     ax, [bk_got]
        add     ax, 511
        mov     cl, 9
        shr     ax, cl
        mov     [bk_this], ax
        mov     cx, ax
        mov     si, [bdst + BLK.disk]
        mov     ax, [bdst + BLK.start]
        mov     dx, [bdst + BLK.start + 2]
        add     ax, [bk_done]
        adc     dx, [bk_done + 2]
        xor     bx, bx
        mov     byte [dk_op], 3
        call    dk_io
        jc      .werr
        call    advance
        mov     ax, [bk_this]
        mov     cl, 9
        shl     ax, cl
        cmp     ax, [bk_got]
        je      .next
.done:  mov     bx, [bk_hand]
        mov     ah, 0x3E
        int     0x21
        call    nl
        call    renew
        xor     al, al
.exit:  jmp     exit
.werr:  call    sector
        db      13, 10, 'Write error at sector ', 0
        call    renew
        mov     al, 1
        jmp     exit
.die:   jmp     die

; Each drive on the target: DOS forgets what it knows of it. A file open
; there: say so, errorlevel 4.
forget: mov     byte [bk_d], 0
.each:  mov     al, [bk_d]
        mov     [bk_l], al
        call    lionsof
        jc      .next
        mov     al, [bk_d]
        call    inside
        jnc     .next
        mov     ax, 0x4C44
        mov     bx, 2
        mov     dl, [bk_d]
        int     0x2F
        jnc     .next
        call    say
        db      13, 10, 'A file is open on ', 0
        mov     al, [bk_d]
        add     al, 'A'
        call    putc
        mov     si, m_colon
        jmp     die
.next:  inc     byte [bk_d]
        cmp     byte [bk_d], 26
        jb      .each
        ret

; After writing: a whole hard disk's partitions read anew, else its drives
; forgotten again
renew:  mov     bx, bdst
        mov     ax, [bx + BLK.start]
        or      ax, [bx + BLK.start + 2]
        jnz     forget
        mov     ax, [dk_bseg]           ; (its buffer)
        mov     [ps_ds], ax
        mov     word [ps_buf], 0
        push    ds
        pop     es
        mov     di, plist
        mov     cx, MAXP
        call    ps_find
        push    cs
        pop     ds
        push    ds
        pop     es
        mov     di, plist
        mov     ax, 0x4C44
        mov     bx, 1
        int     0x2F
        jnc     .ret
        call    say
        db      'Restart the computer to use the partitions on it', 13, 10, 0
.ret:   ret

; The text after the CALL, then the sector bk_done of the disk, then exit
; through the caller's next instruction: said and returned past the text
sector: push    bp
        mov     bp, sp
        push    si
        mov     si, [bp + 2]
        call    puts
.skip:  lodsb
        or      al, al
        jnz     .skip
        mov     [bp + 2], si
        pop     si
        pop     bp
        mov     ax, [bk_done]
        mov     dx, [bk_done + 2]
        call    putdd
        jmp     nl

putdd:  push    ax                      ; DX:AX in decimal
        push    bx
        push    dx
        mov     bx, 10
        call    dk_div
        push    bx
        mov     bx, ax
        or      bx, dx
        jz      .last
        call    putdd
.last:  pop     ax
        add     al, '0'
        call    putc
        pop     dx
        pop     bx
        pop     ax
        ret

; The copy of DX:AX sectors begins: nothing done
begin:  mov     [bk_total], ax
        mov     [bk_total + 2], dx
        xor     ax, ax
        mov     [bk_done], ax
        mov     [bk_done + 2], ax
        dec     ax
        mov     [bk_pct], ax
        ret

; bk_this = the sectors of the next chunk: ZF when none are left
chunk:  mov     bx, [bk_blk]
        mov     ax, [bx + BLK.size]
        mov     dx, [bx + BLK.size + 2]
        sub     ax, [bk_done]
        sbb     dx, [bk_done + 2]
        jnz     .full
        cmp     ax, [bk_chunk]
        jbe     .set
.full:  mov     ax, [bk_chunk]
.set:   mov     [bk_this], ax
        mov     cx, ax
        or      ax, ax
        ret

; bk_done += bk_this; how far, in percent, when that changes
advance:
        mov     ax, [bk_this]
        add     [bk_done], ax
        adc     word [bk_done + 2], 0
        mov     cx, [bk_total]
        mov     dx, [bk_total + 2]
        mov     ax, [bk_done]
        mov     bx, [bk_done + 2]
.fit:   or      dx, dx                  ; both down until the size fits
        jz      .pct                    ; a word
        shr     dx, 1
        rcr     cx, 1
        shr     bx, 1
        rcr     ax, 1
        jmp     .fit
.pct:   mov     bx, 100
        mul     bx
        div     cx
        cmp     ax, [bk_pct]
        je      .ret
        mov     [bk_pct], ax
        mov     al, 13
        call    putc
        mov     ax, [bk_pct]
        call    putdec
        call    say
        db      '% copied', 0
.ret:   ret

PENT_bios       equ 0
PENT_hidden     equ 2
PENT_size       equ 6
PENT            equ 10
MAXP            equ 24
        %include "partscan.inc"
        %include "disks.inc"

m_onefile:
        db      'One side must be an image file, the other a disk', 13, 10, 0
m_nodisk:
        db      'No such disk or partition (LSBLK lists them)', 13, 10, 0
m_unknown:
        db      'Its size is not known (no disc?)', 13, 10, 0
m_onit: db      'The image file is on the disk copied', 13, 10, 0
m_big:  db      'Too large for a file (4 GB at most)', 13, 10, 0
m_room: db      13, 10, 'Not enough room for the image file', 13, 10, 0
m_create:
        db      'Cannot write the image file', 13, 10, 0
m_nofile:
        db      'Cannot open the image file', 13, 10, 0
m_readfile:
        db      13, 10, 'Cannot read the image file', 13, 10, 0
m_large:
        db      'The image is larger than the disk', 13, 10, 0
m_cdwrite:
        db      'A CD cannot be written', 13, 10, 0
m_boot: db      'DOS started from that disk', 13, 10, 0
m_colon:
        db      ':', 13, 10, 0
%endif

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
%ifndef COMP
        DISKS_BSS
bsrc:   resb    BLK_size
bdst:   resb    BLK_size
bk_blk: resw    1                       ; the disk's side
bk_file: resw   1                       ; the file's name
bk_hand: resw   1
bk_fdrv: resb   1                       ; its drive
bk_shift: resb  1                       ; 9 or a CD's 11
bk_chunk: resw  1                       ; sectors a time
bk_this: resw   1
bk_got: resw    1
bk_done: resd   1
bk_pct: resw    1
bk_total: resd  1                       ; sectors to copy
bk_fsize: resd  1                       ; the image file's bytes
bk_s:   resd    1
bk_n:   resd    1
bk_p:   resd    1
bk_l:   resb    1
bk_d:   resb    1
bk_want: resb   1
bk_scanned: resb 1
ps_ds:  resw    1
ps_buf: resw    1
p_base: resd    1
p_this: resd    1
p_left: resw    1
p_tables: resb  1
plist:  resb    PENT * MAXP
%endif
        resb    512
stack_top:
bss_end:
