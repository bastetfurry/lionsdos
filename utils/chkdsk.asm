; SPDX-License-Identifier: GPL-3.0-only
; CHKDSK: check the file system of a drive, and repair it with /F.
;
;   CHKDSK [d:] [/F] [/V]
;
; Reports as MS-DOS 5's CHKDSK does. Repairs as the better of it and Linux's
; fsck.fat would:
;   - a chain that ends in a free, bad or impossible cluster ends there, and
;     the size follows (MS-DOS 5 keeps the size)
;   - a chain longer than the size: the size grows, keeping what may have been
;     written before a crash (fsck.fat would drop it)
;   - a chain that runs past its size into another file is cut at its size
;     (MS-DOS 5 only reports such a cross-link)
;   - two files that share clusters: the second gets a copy of them, and
;     both keep their data (MS-DOS 5 only reports it, fsck.fat cuts the
;     second one off)
;   - chains that go round in circles are cut
;   - lost chains become FILEnnnn.CHK or are freed
;   - the copies of the FAT are compared, "." and ".." checked, directories
;     have no size
        cpu     8086
        org     0x100

EOF     equ     0xFFF8                  ; FAT12 values are widened to these
BAD     equ     0xFFF7
MAXCROSS equ    64
MAXTAIL equ     16                      ; files longer than their size
T_sec   equ     0                       ; a record of one: its directory sector,
T_off   equ     4                       ; the entry in it,
T_last  equ     6                       ; the last cluster its size needs,
T_count equ     8                       ; how many that are,
T_attr  equ     10
T_path  equ     12                      ; its name
T_PATHLEN equ   68
T_need  equ     T_path + T_PATHLEN      ; and the clusters its size needs
T_size  equ     T_need + 2

        %include "help.inc"
start:
        helpopt 'CHKDSK', ' [d:] [/F] [/V]'
        cld
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        call    options
        mov     ah, 0x0D                ; DOS writes what it holds
        int     0x21
        call    params
        call    memory
        call    loadfat
        call    volume
        call    comparefats
        mov     ax, 0                   ; the root and all below it
        mov     word [parent], 0
        call    walkdir
        call    tails
        cmp     word [ncross], 0        ; cross-links: all files involved
        je      .lost
        call    nl
        mov     byte [mode], 1
        mov     byte [pathlen], 3
        mov     ax, 0
        call    walkdir
        mov     byte [mode], 0
        call    copies
.lost:  call    lost
        call    writefat
        call    summary
        mov     ax, 0x4C00
        int     0x21

quit1:  mov     ax, 0x4C01
        int     0x21

usage:  call    say
        db      'CHKDSK [d:] [/F] [/V]', 13, 10
        db      '  /F  repair what is wrong   /V  name every file', 13, 10, 0
        jmp     quit1

; ---- setting out ---------------------------------------------------------

options:
        mov     ah, 0x19
        int     0x21
        mov     [drive], al
        mov     si, 0x81
.next:  lodsb
        cmp     al, ' '
        je      .next
        cmp     al, 9
        je      .next
        cmp     al, 13
        je      .end
        cmp     al, '/'
        je      .switch
        cmp     byte [si], ':'
        jne     usage
        call    upper
        sub     al, 'A'
        cmp     al, 25
        ja      usage
        mov     [drive], al
        inc     si
        jmp     .next
.switch:
        lodsb
        call    upper
        cmp     al, 'F'
        je      .f
        cmp     al, 'V'
        jne     usage
        mov     byte [verbose], 1
        jmp     .next
.f:     mov     byte [fix], 1
        jmp     .next
.end:   mov     al, [drive]             ; "B:\" starts every path
        add     al, 'A'
        mov     [path], al
        mov     word [path + 1], ':\'
        mov     byte [pathlen], 3
        ret

; The drive's layout, as DOS sees it
params: push    ds
        mov     dl, [drive]
        inc     dl
        mov     ah, 0x32
        int     0x21
        cmp     al, 0xFF
        je      .bad
        mov     ax, [bx + 2]
        mov     cl, [bx + 4]
        mov     dx, [bx + 6]
        mov     ch, [bx + 8]
        mov     si, [bx + 9]
        mov     di, [bx + 0x0B]
        mov     bp, [bx + 0x0D]
        push    word [bx + 0x0F]
        push    word [bx + 0x11]
        pop     word [cs:rootsec]
        pop     word [cs:spf]
        pop     ds
        cmp     ax, 512
        jne     .size
        inc     cl
        js      .big                    ; 128: 64 KB, more than a word holds
        mov     [spc], cl
        mov     [fatstart], dx
        mov     [nfats], ch
        mov     [rootents], si
        mov     [datasec], di
        mov     [maxclus], bp
        mov     al, cl                  ; bytes in a cluster
        xor     ah, ah
        mov     cl, 9
        shl     ax, cl
        mov     [cbytes], ax
        mov     ax, si
        mov     cl, 4
        shr     ax, cl
        mov     [rootsecs], ax
        cmp     bp, 4086                ; 4085 clusters and more: FAT16
        jb      .ret
        mov     byte [fat16], 1
.ret:   ret
.bad:   pop     ds
        call    say
        db      'Invalid drive specification', 13, 10, 0
        jmp     quit1
.size:  call    say
        db      'Only sectors of 512 bytes are known', 13, 10, 0
        jmp     quit1
.big:   call    say
        db      'Clusters of 64 KB are not known', 13, 10, 0
        jmp     quit1

; Room after our 64 KB for the FAT, two maps of a bit per cluster and a
; cluster to copy: 67 KB for a diskette, 240 KB for a 2 GB partition
memory: mov     ax, cs
        add     ax, 0x1000
        mov     [fatseg], ax
        mov     bx, [spf]               ; 32 paragraphs a sector
        mov     cl, 5
        shl     bx, cl
        add     ax, bx
        mov     [mapseg], ax
        mov     dx, [maxclus]           ; a map: maxclus / 128 + 1 paragraphs
        mov     cl, 7
        shr     dx, cl
        inc     dx
        add     ax, dx
        mov     [ptrseg], ax
        add     ax, dx
        mov     [bufseg], ax
        mov     bl, [spc]
        xor     bh, bh
        mov     cl, 5
        shl     bx, cl
        add     ax, bx
        jc      .short
        cmp     ax, [2]                 ; the top of our memory
        ja      .short
        mov     es, [mapseg]            ; both maps empty
        xor     di, di
        mov     cx, dx
        shl     cx, 1
        shl     cx, 1
        shl     cx, 1
        shl     cx, 1                   ; 2 maps of DX paragraphs, in words
        xor     ax, ax
        rep     stosw
        push    cs
        pop     es
        ret
.short: call    say
        db      'Not enough memory', 13, 10, 0
        jmp     quit1

; ---- sectors -------------------------------------------------------------

; CX sectors from DX:AX to (or, with [writing], from) ES:BX. Stops on failure.
absio:  push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        mov     [pk_sec], ax
        mov     [pk_sec + 2], dx
        mov     [pk_count], cx
        mov     [pk_buf], bx
        mov     [pk_buf + 2], es
        mov     al, [drive]
        mov     cx, 0xFFFF
        mov     bx, packet
        cmp     byte [writing], 0
        jne     .write
        int     0x25
        jmp     short .done
.write: int     0x26
.done:  pop     bx                      ; the flags it leaves
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        jc      .fail
        ret
.fail:  push    cs
        pop     ds
        call    say
        db      13, 10, 'Cannot use the disk', 13, 10, 0
        jmp     quit1

rdsec:                                ; sector DX:AX to secbuf
        push    bx
        push    cx
        mov     bx, secbuf
        mov     cx, 1
        mov     byte [writing], 0
        call    absio
        pop     cx
        pop     bx
        ret

wrsec:                               ; secbuf to sector DX:AX
        push    bx
        push    cx
        mov     bx, secbuf
        mov     cx, 1
        mov     byte [writing], 1
        call    absio
        mov     byte [writing], 0
        pop     cx
        pop     bx
        ret

; The first FAT, all of it, to fatseg
loadfat:
        mov     byte [writing], 0
        mov     ax, [fatstart]
        mov     di, [spf]
        mov     si, [fatseg]
.chunk: mov     cx, 64                  ; 32 KB at a time
        cmp     di, cx
        jae     .some
        mov     cx, di
.some:  mov     es, si
        xor     bx, bx
        xor     dx, dx
        call    absio
        add     ax, cx
        sub     di, cx
        add     si, 0x800
        or      di, di
        jnz     .chunk
        push    cs
        pop     es
        ret

; The other copies: the same as the first?
comparefats:
        mov     cl, [nfats]
        xor     ch, ch
        dec     cx
        jz      .ret
        mov     ax, [fatstart]
.copy:  add     ax, [spf]
        push    cx
        push    ax
        xor     bx, bx                  ; sector BX of this copy
.sector:
        push    ax
        add     ax, bx
        xor     dx, dx
        call    rdsec
        pop     ax
        push    ax
        mov     ax, bx                  ; against fatseg + 32 paragraphs each
        mov     cl, 5
        shl     ax, cl
        add     ax, [fatseg]
        mov     es, ax
        xor     di, di
        mov     si, secbuf
        mov     cx, 256
        repe    cmpsw
        push    cs
        pop     es
        pop     ax
        jne     .differ
        inc     bx
        cmp     bx, [spf]
        jb      .sector
        pop     ax
        pop     cx
        loop    .copy
.ret:   ret
.differ:
        pop     ax
        pop     cx
        mov     byte [fatsdiffer], 1
        mov     byte [fatdirty], 1      ; written to all copies with /F
        call    errors
        call    say
        db      '   The copies of the FAT differ, the first one is used', 13, 10, 0
        ret

; ---- the FAT -------------------------------------------------------------

; Entry of cluster AX to AX, FAT12 values widened to FAT16 ones
getfat: push    bx
        push    cx
        push    es
        cmp     byte [fat16], 0
        je      .fat12
        mov     bx, ax
        mov     cl, 3
        shr     bx, cl
        add     bx, [fatseg]
        mov     es, bx
        mov     bx, ax
        and     bx, 7
        shl     bx, 1
        mov     ax, [es:bx]
        jmp     short .out
.fat12: mov     es, [fatseg]
        mov     bx, ax
        shr     bx, 1
        add     bx, ax
        test    al, 1
        mov     ax, [es:bx]
        jz      .even
        mov     cl, 4
        shr     ax, cl
        jmp     short .wide
.even:  and     ax, 0x0FFF
.wide:  cmp     ax, 0x0FF7
        jb      .out
        or      ax, 0xF000
.out:   pop     es
        pop     cx
        pop     bx
        ret

; Entry of cluster AX = DX. Keeps all.
setfat: push    ax
        push    bx
        push    cx
        push    dx
        push    es
        mov     byte [fatdirty], 1
        cmp     byte [fat16], 0
        je      .fat12
        mov     bx, ax
        mov     cl, 3
        shr     bx, cl
        add     bx, [fatseg]
        mov     es, bx
        mov     bx, ax
        and     bx, 7
        shl     bx, 1
        mov     [es:bx], dx
        jmp     short .out
.fat12: mov     es, [fatseg]
        mov     bx, ax
        shr     bx, 1
        add     bx, ax
        and     dx, 0x0FFF
        test    al, 1
        mov     ax, [es:bx]
        jz      .even
        mov     cl, 4
        shl     dx, cl
        and     ax, 0x000F
        jmp     short .put
.even:  and     ax, 0xF000
.put:   or      ax, dx
        mov     [es:bx], ax
.out:   pop     es
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; Is AX a cluster a chain may go to? Carry if not.
valid:  cmp     ax, 2
        jb      .no
        cmp     ax, [maxclus]
        ja      .no
        clc
        ret
.no:    stc
        ret

; Bit of cluster AX in the map at segment [BX]: ES:BX and mask CL
bitof:  mov     es, [bx]
        mov     bx, ax
        mov     cl, 3
        shr     bx, cl
        mov     cl, al
        and     cl, 7
        push    ax
        mov     al, 1
        shl     al, cl
        mov     cl, al
        pop     ax
        ret

claimed:                                ; ZF clear if cluster AX is in use
        push    bx
        push    cx
        push    es
        mov     bx, mapseg
        call    bitof
        test    [es:bx], cl
        pop     es
        pop     cx
        pop     bx
        ret

claim:  push    bx
        push    cx
        push    es
        mov     bx, mapseg
        call    bitof
        or      [es:bx], cl
        pop     es
        pop     cx
        pop     bx
        ret

pointed:                                ; ZF clear if a lost cluster leads to AX
        push    bx
        push    cx
        push    es
        mov     bx, ptrseg
        call    bitof
        test    [es:bx], cl
        pop     es
        pop     cx
        pop     bx
        ret

point:  push    bx
        push    cx
        push    es
        mov     bx, ptrseg
        call    bitof
        or      [es:bx], cl
        pop     es
        pop     cx
        pop     bx
        ret

; First sector of cluster AX to DX:AX
clussec:
        push    bx
        sub     ax, 2
        mov     bl, [spc]
        xor     bh, bh
        mul     bx
        add     ax, [datasec]
        adc     dx, 0
        pop     bx
        ret

; Write the FAT to all copies, if it changed and /F is given
writefat:
        cmp     byte [fix], 0
        je      .ret
        cmp     byte [fatdirty], 0
        je      .ret
        mov     byte [writing], 1
        mov     ax, [fatstart]
        mov     cl, [nfats]
        xor     ch, ch
.copy:  push    cx
        mov     di, [spf]
        mov     si, [fatseg]
.chunk: mov     cx, 64
        cmp     di, cx
        jae     .some
        mov     cx, di
.some:  mov     es, si
        xor     bx, bx
        xor     dx, dx
        call    absio
        add     ax, cx
        sub     di, cx
        add     si, 0x800
        or      di, di
        jnz     .chunk
        pop     cx
        loop    .copy
        push    cs
        pop     es
        mov     byte [writing], 0
.ret:   ret

; ---- messages ------------------------------------------------------------

; Before the first thing that /F would repair
errors: cmp     byte [fix], 0
        jne     .ret
        cmp     byte [warned], 0
        jne     .ret
        mov     byte [warned], 1
        call    say
        db      'Errors found, F parameter not specified', 13, 10
        db      'Corrections will not be written to disk', 13, 10, 13, 10, 0
.ret:   ret

; The path of the entry in question, on a line of its own
putpath:
        push    si
        mov     si, path
        call    puts
        call    nl
        pop     si
        ret

; ---- directories ---------------------------------------------------------

; Go through the directory that starts at cluster AX (0 = the root), whose
; path is in [path]. [parent] is the cluster of the one it is in.
W_clus  equ     0
W_left  equ     2                       ; sectors left in this cluster
W_sec   equ     4                       ; sector being looked at
W_idx   equ     8                       ; entry in it
W_par   equ     10                      ; parent's cluster
W_len   equ     12                      ; length of the path
W_first equ     14                      ; its first cluster
W_size  equ     16
walkdir:
        push    bp
        sub     sp, W_size
        mov     bp, sp
        mov     [bp + W_clus], ax
        mov     [bp + W_first], ax
        mov     cx, [parent]
        mov     [bp + W_par], cx
        mov     cl, [pathlen]
        xor     ch, ch
        mov     [bp + W_len], cx
        cmp     byte [verbose], 0
        je      .quiet
        cmp     byte [mode], 0
        jne     .quiet
        call    say
        db      'Directory ', 0
        call    putdir
.quiet: or      ax, ax
        jnz     .sub
        mov     ax, [rootsec]
        mov     [bp + W_sec], ax
        mov     word [bp + W_sec + 2], 0
        mov     ax, [rootsecs]
        mov     [bp + W_left], ax
        jmp     short .sector
.sub:   call    clussec
        mov     [bp + W_sec], ax
        mov     [bp + W_sec + 2], dx
        mov     al, [spc]
        xor     ah, ah
        mov     [bp + W_left], ax
.sector:
        mov     word [bp + W_idx], 0
.reread:
        mov     ax, [bp + W_sec]
        mov     dx, [bp + W_sec + 2]
        call    rdsec
.entry: mov     di, [bp + W_idx]
        mov     cl, 5
        shl     di, cl
        add     di, secbuf
        cmp     byte [di], 0            ; the end
        je      .done
        mov     [entry], di
        mov     ax, [bp + W_sec]
        mov     [cursec], ax
        mov     ax, [bp + W_sec + 2]
        mov     [cursec + 2], ax
        mov     ax, [bp + W_first]
        mov     [thisdir], ax
        mov     ax, [bp + W_par]
        mov     [parent], ax
        mov     byte [recurse], 0
        call    checkentry
        cmp     byte [dirty], 0         ; repaired: write it back
        je      .clean
        mov     byte [dirty], 0
        cmp     byte [fix], 0
        je      .clean
        mov     ax, [bp + W_sec]
        mov     dx, [bp + W_sec + 2]
        call    wrsec
.clean: cmp     byte [recurse], 0
        je      .on
        mov     ax, [bp + W_first]      ; one level down
        mov     [parent], ax
        mov     ax, [subdir]
        call    walkdir
        mov     ax, [bp + W_len]
        mov     [pathlen], al
        inc     word [bp + W_idx]
        cmp     word [bp + W_idx], 16
        jb      .reread
        jmp     short .nextsec
.on:    mov     ax, [bp + W_len]
        mov     [pathlen], al
        inc     word [bp + W_idx]
        cmp     word [bp + W_idx], 16
        jb      .entry
.nextsec:
        add     word [bp + W_sec], 1
        adc     word [bp + W_sec + 2], 0
        dec     word [bp + W_left]
        jnz     .sector
        mov     ax, [bp + W_clus]       ; the root ends here
        or      ax, ax
        jz      .done
        call    getfat                  ; a directory goes on in its chain
        cmp     ax, EOF
        jae     .done
        call    valid
        jc      .done
        mov     [bp + W_clus], ax
        call    clussec
        mov     [bp + W_sec], ax
        mov     [bp + W_sec + 2], dx
        mov     al, [spc]
        xor     ah, ah
        mov     [bp + W_left], ax
        jmp     .sector
.done:  mov     ax, [bp + W_len]
        mov     [pathlen], al
        add     sp, W_size
        pop     bp
        ret

; "B:\" or "B:\SUB" and a new line
putdir: push    ax
        push    bx
        mov     al, [pathlen]
        xor     ah, ah
        mov     bx, ax
        cmp     bx, 3
        je      .root
        dec     bx                      ; without the last backslash
.root:  mov     al, 0
        xchg    al, [path + bx]
        mov     si, path
        call    puts
        mov     [path + bx], al
        call    nl
        pop     bx
        pop     ax
        ret

; Append the name of entry DI to [path], with a backslash for directories
addname:
        push    si
        push    di
        mov     si, di
        mov     al, [pathlen]
        xor     ah, ah
        mov     di, path
        add     di, ax
        mov     cx, 8
.base:  lodsb
        cmp     al, ' '
        je      .bskip
        stosb
.bskip: loop    .base
        cmp     byte [si], ' '
        je      .noext
        mov     al, '.'
        stosb
        mov     cx, 3
.ext:   lodsb
        cmp     al, ' '
        je      .eskip
        stosb
.eskip: loop    .ext
.noext: mov     byte [di], 0
        mov     ax, di
        sub     ax, path
        mov     [pathlen], al
        pop     di
        pop     si
        ret

; ---- one entry -----------------------------------------------------------

; Check the directory entry at [entry]. Sets [dirty] if it was changed,
; [recurse] and [subdir] to go into a directory.
checkentry:
        mov     di, [entry]
        cmp     byte [di], 0xE5         ; deleted
        je      .ret
        mov     al, [di + 11]
        cmp     al, 0x0F                ; part of a long name
        je      .ret
        test    al, 8                   ; the label
        jnz     .ret
        cmp     byte [di], '.'
        jne     .named
        jmp     dots
.named: call    addname
        cmp     byte [mode], 0
        je      .check
        jmp     crossreport
.check: mov     al, [di + 11]
        mov     [attr], al
        cmp     byte [verbose], 0
        je      .noshow
        test    al, 0x10
        jnz     .noshow
        call    putpath
.noshow:
        mov     ax, [di + 28]
        mov     [fsize], ax
        mov     ax, [di + 30]
        mov     [fsize + 2], ax
        test    byte [attr], 0x10
        jz      .file
        mov     ax, [fsize]             ; directories have no size
        or      ax, [fsize + 2]
        jz      .file
        call    errors
        call    putpath
        call    say
        db      '   Directory with a size, set to 0', 13, 10, 0
        mov     di, [entry]
        xor     ax, ax
        mov     [di + 28], ax
        mov     [di + 30], ax
        mov     [fsize], ax
        mov     [fsize + 2], ax
        mov     byte [dirty], 1
.file:  call    need                    ; clusters the size asks for
        mov     di, [entry]
        mov     ax, [di + 26]
        mov     [first], ax
        mov     word [count], 0
        mov     word [last], 0
        mov     byte [stopped], 0
        mov     byte [cut], 0
        or      ax, ax
        jz      .nostart
        call    valid
        jc      .badstart
        call    claimed
        jz      .chain
        call    crosslink               ; its first cluster is someone else's
        call    shared
        mov     byte [stopped], 1
        jmp     .tally
.nostart:
        test    byte [attr], 0x10
        jnz     .baddir
        mov     ax, [fsize]
        or      ax, [fsize + 2]
        jz      .tally                  ; an empty file
.badstart:
        call    errors
        call    putpath
        call    say
        db      '   First allocation unit is invalid, entry truncated', 13, 10, 0
        mov     di, [entry]
        xor     ax, ax
        mov     [di + 26], ax
        mov     [di + 28], ax
        mov     [di + 30], ax
        mov     byte [dirty], 1
        jmp     .tally
.baddir:
        call    putpath
        call    say
        db      '   Invalid sub-directory entry', 13, 10, 0
        jmp     .ret
.chain: mov     ax, [first]
.link:  call    claim
        inc     word [count]
        mov     [last], ax
        call    getfat
        cmp     ax, EOF
        jae     .end
        mov     bx, [count]             ; the size is used up, the chain not:
        cmp     bx, [needed]            ; decided when all files are known
        jne     .more
        call    postpone
        jnc     .tally
.more:
        cmp     ax, BAD
        je      .invalid
        call    valid
        jc      .invalid
        call    claimed
        jz      .link
        ; the chain goes on to a cluster already in use
        call    inchain
        jnc     .loop
.cross: call    crosslink
        call    shared
        mov     byte [stopped], 1
        jmp     .tally
.loop:  call    errors
        call    putpath
        call    say
        db      '   Its chain goes round in a circle, cut', 13, 10, 0
        mov     ax, [last]
        mov     dx, 0xFFFF
        call    setfat
        mov     byte [cut], 1
        jmp     short .end
.invalid:
        call    errors
        call    putpath
        call    say
        db      '   Has invalid allocation unit, file truncated', 13, 10, 0
        mov     ax, [last]
        mov     dx, 0xFFFF
        call    setfat
        mov     byte [cut], 1
.end:   test    byte [attr], 0x10       ; the size must fit the chain
        jnz     .tally
        mov     ax, [count]
        cmp     ax, [needed]
        je      .tally
        cmp     byte [cut], 0
        jne     .resize                 ; said already
        call    errors
        call    putpath
        call    say
        db      '   Allocation error, size adjusted', 13, 10, 0
.resize:
        mov     ax, [count]
        mul     word [cbytes]
        cmp     byte [cut], 0           ; a cut file keeps a smaller size
        je      .set
        cmp     dx, [fsize + 2]
        ja      .tally
        jb      .set
        cmp     ax, [fsize]
        jae     .tally
.set:   mov     di, [entry]
        mov     [di + 28], ax
        mov     [di + 30], dx
        mov     byte [dirty], 1
.tally: call    tally
        test    byte [attr], 0x10       ; into the directory
        jz      .ret
        cmp     byte [stopped], 0
        jne     .ret
        mov     ax, [first]
        or      ax, ax
        jz      .ret
        call    deep
        jc      .ret
        mov     [subdir], ax
        mov     byte [recurse], 1
        mov     al, [pathlen]
        xor     ah, ah
        mov     bx, ax
        mov     byte [path + bx], '\'
        inc     byte [pathlen]
.ret:   ret

; Note the file at [entry] whose chain goes on after [last], the last
; cluster its size needs. Carry if there is no room for one more.
postpone:
        push    ax
        mov     bx, tailrecs
        mov     si, ntails
        jmp     short record

; A file whose chain runs into another's, inside its size: noted for a copy
shared: test    byte [attr], 0x10
        jnz     .ret
        push    ax
        mov     ax, [count]             ; (past its size, as an empty file
        cmp     ax, [needed]            ; with a cluster: as MS-DOS, left)
        jae     recfull
        mov     bx, copyrecs
        mov     si, ncopies
        jmp     short record
.ret:   ret

; Note the file at [entry] in the list at BX, counted at [SI]. The pushed AX
; is taken off.
record: mov     ax, [si]
        cmp     ax, MAXTAIL
        jae     recfull
        inc     word [si]
        push    bx
        mov     bx, T_size
        mul     bx
        pop     bx
        add     bx, ax
        mov     ax, [cursec]
        mov     [bx + T_sec], ax
        mov     ax, [cursec + 2]
        mov     [bx + T_sec + 2], ax
        mov     ax, [entry]
        sub     ax, secbuf
        mov     [bx + T_off], ax
        mov     ax, [last]
        mov     [bx + T_last], ax
        mov     ax, [count]
        mov     [bx + T_count], ax
        mov     al, [attr]
        mov     [bx + T_attr], al
        mov     ax, [needed]
        mov     [bx + T_need], ax
        push    di
        lea     di, [bx + T_path]
        mov     si, path
        mov     cx, T_PATHLEN
        rep     movsb
        mov     byte [di - 1], 0        ; (a longer path cut)
        pop     di
        pop     ax
        clc
        ret
recfull:  pop     ax
        stc
        ret

; The files longer than their size: a tail no one else has makes the size
; grow, as MS-DOS does; one that runs into what is used is cut off at the
; size, as fsck.fat does.
tails:  mov     bx, tailrecs
.rec:   cmp     word [ntails], 0
        je      .ret
        dec     word [ntails]
        push    bx
        mov     ax, [bx + T_last]       ; is the rest free to have?
        call    getfat
        mov     cx, [maxclus]
.check: cmp     ax, EOF
        jae     .take
        call    valid
        jc      .cut
        call    claimed
        jnz     .cut
        call    getfat
        loop    .check
        jmp     short .cut              ; round in a circle
.take:  mov     ax, [bx + T_last]       ; yes: it is the file's
        mov     dx, [bx + T_count]
.claim: call    getfat
        cmp     ax, EOF
        jae     .grown
        call    claim
        inc     dx
        test    byte [bx + T_attr], 2
        jnz     .hid
        inc     word [fileclus]
        jmp     .claim
.hid:   inc     word [hidclus]
        jmp     .claim
.grown: call    errors
        lea     si, [bx + T_path]
        call    puts
        call    nl
        call    say
        db      '   Allocation error, size adjusted', 13, 10, 0
        mov     ax, dx
        mul     word [cbytes]
        jmp     short .size
.cut:   mov     ax, [bx + T_last]
        mov     dx, 0xFFFF
        call    setfat
        call    errors
        lea     si, [bx + T_path]
        call    puts
        call    nl
        call    say
        db      '   Goes on into used space after its size, cut there', 13, 10, 0
        pop     bx
        add     bx, T_size
        jmp     .rec
.size:  push    ax                      ; the new size into its entry
        push    dx
        mov     ax, [bx + T_sec]
        mov     dx, [bx + T_sec + 2]
        call    rdsec
        mov     di, [bx + T_off]
        pop     word [secbuf + di + 30]
        pop     word [secbuf + di + 28]
        cmp     byte [fix], 0
        je      .next
        call    wrsec
.next:  pop     bx
        add     bx, T_size
        jmp     .rec
.ret:   ret

; With /F, each file that shares clusters with another gets its own copy
; of them, as far as its size goes
copies: cmp     byte [fix], 0
        je      .ret
        mov     bx, copyrecs
.rec:   cmp     word [ncopies], 0
        je      .ret
        dec     word [ncopies]
        push    bx
        mov     ax, [bx + T_need]
        sub     ax, [bx + T_count]
        mov     [left], ax
        mov     ax, [bx + T_last]
        mov     [prev], ax
        or      ax, ax
        jz      .start
        call    getfat
        jmp     short .have
.start: call    dirent                  ; it shares from its first cluster
        mov     ax, [secbuf + di + 26]
.have:  mov     [src], ax
.loop:  cmp     word [left], 0
        je      .done
        mov     ax, [src]
        cmp     ax, EOF
        jae     .done
        call    valid
        jc      .done
        call    getfree
        jc      .full
        mov     [new], ax
        call    copyclus
        mov     dx, 0xFFFF
        call    setfat
        call    claim
        mov     ax, [prev]
        or      ax, ax
        jz      .first
        mov     dx, [new]
        call    setfat
        jmp     short .linked
.first: call    dirent
        mov     ax, [new]
        mov     [secbuf + di + 26], ax
        mov     ax, [bx + T_sec]
        mov     dx, [bx + T_sec + 2]
        call    wrsec
.linked:
        mov     ax, [new]
        mov     [prev], ax
        inc     word [bx + T_count]
        test    byte [bx + T_attr], 2
        jnz     .hid
        inc     word [fileclus]
        jmp     short .on
.hid:   inc     word [hidclus]
.on:    mov     ax, [src]
        call    getfat
        mov     [src], ax
        dec     word [left]
        jmp     .loop
.full:  lea     si, [bx + T_path]
        call    puts
        call    nl
        call    say
        db      '   No room for a copy of what it shares', 13, 10, 0
        jmp     short .next
.done:  lea     si, [bx + T_path]
        call    puts
        call    nl
        call    say
        db      '   Has its own copy now', 13, 10, 0
        mov     ax, [bx + T_count]      ; less than its size: the size follows
        cmp     ax, [bx + T_need]
        jae     .next
        mul     word [cbytes]
        push    ax
        push    dx
        call    dirent
        pop     word [secbuf + di + 30]
        pop     word [secbuf + di + 28]
        mov     ax, [bx + T_sec]
        mov     dx, [bx + T_sec + 2]
        call    wrsec
.next:  pop     bx
        add     bx, T_size
        jmp     .rec
.ret:   ret

; The directory sector of record BX to secbuf, DI the entry's offset
dirent: mov     ax, [bx + T_sec]
        mov     dx, [bx + T_sec + 2]
        call    rdsec
        mov     di, [bx + T_off]
        ret

; A free cluster to AX, carry if there is none
getfree:
        mov     ax, [hint]
        cmp     ax, 2
        jae     .scan
        mov     ax, 2
.scan:  cmp     ax, [maxclus]
        ja      .none
        push    ax
        call    getfat
        or      ax, ax
        pop     ax
        jnz     .next
        call    claimed
        jz      .found
.next:  inc     ax
        jmp     .scan
.found: mov     [hint], ax
        clc
        ret
.none:  stc
        ret

; The data of cluster [src] to cluster [new]
copyclus:
        push    ax
        push    bx
        push    cx
        push    dx
        mov     cl, [spc]
        xor     ch, ch
        mov     es, [bufseg]
        xor     bx, bx
        mov     ax, [src]
        call    clussec
        mov     byte [writing], 0
        call    absio
        mov     ax, [new]
        call    clussec
        mov     byte [writing], 1
        call    absio
        mov     byte [writing], 0
        push    cs
        pop     es
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; Clusters the size of the file asks for, to [needed]
need:   mov     ax, [fsize]
        mov     dx, [fsize + 2]
        test    byte [attr], 0x10
        jz      .file
        mov     word [needed], 0xFFFF
        ret
.file:  add     ax, [cbytes]
        adc     dx, 0
        sub     ax, 1
        sbb     dx, 0
        mov     bx, [cbytes]
        call    divw
        or      dx, dx
        jz      .ok
        mov     ax, 0xFFFF
.ok:    mov     [needed], ax
        ret

; Is AX one of the clusters from [first] to [last]? Carry clear if so.
inchain:
        push    ax
        mov     dx, ax
        mov     ax, [first]
        mov     cx, [count]
.next:  cmp     ax, dx
        je      .yes
        push    dx
        call    getfat
        pop     dx
        loop    .next
        pop     ax
        stc
        ret
.yes:   pop     ax
        clc
        ret

; Cluster AX belongs to two files: note it for the report
crosslink:
        push    di
        mov     di, crosses
        mov     cx, [ncross]
        jcxz    .add
        repne   scasw
        je      .known
.add:   cmp     word [ncross], MAXCROSS
        jae     .known
        mov     di, [ncross]
        shl     di, 1
        mov     [crosses + di], ax
        inc     word [ncross]
.known: pop     di
        ret

; The second time through: name each file that has a cross-linked cluster
crossreport:
        mov     ax, [di + 26]
        mov     byte [attr], 0
        test    byte [di + 11], 0x10
        jz      .walk
        mov     byte [attr], 0x10
.walk:  mov     cx, 0x7FFF              ; no circles to follow
.link:  call    valid
        jc      .done
        push    cx
        push    di
        mov     di, crosses
        mov     cx, [ncross]
        repne   scasw
        pop     di
        jne     .next
        push    ax
        call    putpath
        call    say
        db      '   Is cross linked on allocation unit ', 0
        call    putdecw
        call    nl
        pop     ax
.next:  pop     cx
        call    getfat
        loop    .link
.done:  test    byte [attr], 0x10
        jz      .ret
        mov     ax, [di + 26]
        or      ax, ax
        jz      .ret
        call    deep
        jc      .ret
        mov     [subdir], ax
        mov     byte [recurse], 1
        mov     al, [pathlen]
        xor     ah, ah
        mov     bx, ax
        mov     byte [path + bx], '\'
        inc     byte [pathlen]
.ret:   ret

; Carry if the directory [path] is deeper than DOS goes (64 characters
; after B:), as MS-DOS's CHKDSK stops there; [path] has room for no more.
; Also where a directory that holds itself ends.
deep:   cmp     byte [pathlen], 2 + 64 + 1
        cmc
        jnc     .ret
        call    say
        db      '   Path too long, tree past this point not processed', 13, 10, 0
        stc
.ret:   ret

; "." and "..": the directory itself and the one it is in
dots:   cmp     byte [mode], 0
        jne     .ret
        mov     ax, [thisdir]
        or      ax, ax
        jz      .ret                    ; (the root has none)
        cmp     byte [di + 1], '.'
        jne     .dot
        mov     ax, [parent]
.dot:   cmp     ax, [di + 26]
        je      .ret
        call    errors
        call    putdir                  ; the directory's own path
        call    say
        db      '   Invalid sub-directory entry', 13, 10, 0
        mov     di, [entry]
        mov     ax, [thisdir]
        cmp     byte [di + 1], '.'
        jne     .set
        mov     ax, [parent]
.set:   mov     [di + 26], ax
        mov     byte [dirty], 1
.ret:   ret

; Count the entry: [count] clusters, its kind in [attr]
tally:  mov     ax, [count]
        test    byte [attr], 0x10
        jnz     .dir
        test    byte [attr], 2          ; hidden
        jnz     .hidden
        inc     word [nfiles]
        add     [fileclus], ax
        ret
.hidden:
        inc     word [nhidden]
        add     [hidclus], ax
        ret
.dir:   inc     word [ndirs]
        add     [dirclus], ax
        ret

; ---- lost clusters -------------------------------------------------------

lost:   mov     ax, 2                   ; count them, and mark where they lead
.scan:  push    ax
        call    getfat
        mov     dx, ax
        pop     ax
        or      dx, dx
        jz      .free
        cmp     dx, BAD
        jne     .used
        inc     word [badclus]
        jmp     short .next
.used:  call    claimed
        jnz     .next
        inc     word [lostclus]
        push    ax
        mov     ax, dx
        call    valid
        jc      .nolink
        call    point
.nolink:
        pop     ax
        jmp     short .next
.free:  inc     word [freeclus]
.next:  inc     ax
        cmp     ax, [maxclus]
        jbe     .scan
        cmp     word [lostclus], 0
        jne     .chains
        ret
.chains:
        mov     ax, 2                   ; chains: lost clusters no other leads to
.head:  call    claimed
        jnz     .hnext
        push    ax
        call    getfat
        mov     dx, ax
        pop     ax
        or      dx, dx
        jz      .hnext
        cmp     dx, BAD
        je      .hnext
        call    pointed
        jnz     .hnext
        inc     word [lostchains]
.hnext: inc     ax
        cmp     ax, [maxclus]
        jbe     .head
        call    errors
        call    nl
        mov     ax, [lostclus]
        xor     dx, dx
        mov     cx, 4
        call    putdec
        call    say
        db      ' lost allocation units found in ', 0
        mov     ax, [lostchains]
        call    putdecw
        call    say
        db      ' chains.', 13, 10, 0
        cmp     byte [fix], 0
        jne     .ask
        mov     ax, [lostclus]
        mul     word [cbytes]
        mov     cx, 10
        call    putdec
        call    say
        db      ' bytes disk space would be freed', 13, 10, 0
        ret
.ask:   call    say
        db      'Convert lost chains to files (Y/N)?', 0
        call    yesno
        jz      recover
        mov     ax, 2                   ; no: free them
.free2: call    claimed
        jnz     .fnext
        push    ax
        call    getfat
        mov     dx, ax
        pop     ax
        or      dx, dx
        jz      .fnext
        cmp     dx, BAD
        je      .fnext
        xor     dx, dx
        call    setfat
        inc     word [freeclus]
.fnext: inc     ax
        cmp     ax, [maxclus]
        jbe     .free2
        mov     ax, [lostclus]
        mul     word [cbytes]
        mov     cx, 10
        call    putdec
        call    say
        db      ' bytes disk space freed', 13, 10, 0
        mov     word [lostclus], 0
        ret

; Each lost chain becomes FILEnnnn.CHK in the root directory
recover:
        mov     byte [rings], 0         ; first the chains with a head; what
.pass:  mov     ax, 2                   ; is left then goes round: a file
.head:  call    claimed                 ; from anywhere in it (newfile ends
        jnz     .next                   ; it where it meets itself)
        push    ax
        call    getfat
        mov     dx, ax
        pop     ax
        or      dx, dx
        jz      .next
        cmp     dx, BAD
        je      .next
        cmp     byte [rings], 0
        jne     .file
        call    pointed
        jnz     .next
.file:  push    ax
        call    newfile
        pop     ax
        jc      .full
.next:  inc     ax
        cmp     ax, [maxclus]
        jbe     .head
        not     byte [rings]
        cmp     byte [rings], 0
        jne     .pass
.full:  mov     word [lostclus], 0
        ret

; A file for the lost chain from cluster AX. Carry if the root is full.
newfile:
        mov     [first], ax             ; claim it and count it
        xor     cx, cx
.link:  call    claim
        inc     cx
        mov     [last], ax
        call    getfat
        cmp     ax, EOF
        jae     .counted
        call    valid
        jc      .end
        call    claimed
        jz      .link
.end:   mov     ax, [last]              ; ends nowhere or in another chain
        mov     dx, 0xFFFF
        call    setfat
.counted:
        mov     [count], cx
        inc     word [nrec]
        add     [recclus], cx
.name:  call    chkname                 ; a name not yet used
        call    rootfind
        jnc     .taken
        jmp     short .place
.taken: inc     word [chknum]
        jmp     .name
.place: mov     word [lookfor], 0       ; a free entry: 0 or E5
        call    rootfree
        jc      .rootfull
        mov     di, [entry]
        mov     si, newname
        mov     cx, 11
        rep     movsb
        mov     di, [entry]
        mov     byte [di + 11], 0
        push    di
        add     di, 12
        mov     cx, 10
        xor     al, al
        rep     stosb
        pop     di
        call    dostime
        mov     di, [entry]
        mov     [di + 22], cx
        mov     [di + 24], dx
        mov     ax, [first]
        mov     [di + 26], ax
        mov     ax, [count]
        mul     word [cbytes]
        mov     [di + 28], ax
        mov     [di + 30], dx
        mov     ax, [rootfound]
        mov     dx, 0
        call    wrsec
        inc     word [chknum]
        clc
        ret
.rootfull:
        call    say
        db      'The root directory is full', 13, 10, 0
        stc
        ret

chkname:                                ; FILEnnnn.CHK to newname
        mov     di, newname + 4
        mov     ax, [chknum]
        mov     bx, 1000
.digit: xor     dx, dx
        div     bx
        add     al, '0'
        stosb
        mov     ax, dx
        push    ax
        mov     ax, bx
        mov     bx, 10
        xor     dx, dx
        div     bx
        mov     bx, ax
        pop     ax
        or      bx, bx
        jnz     .digit
        ret

; Find newname in the root: carry clear if it is there
rootfind:
        mov     ax, [rootsec]
        mov     cx, [rootsecs]
.sector:
        xor     dx, dx
        call    rdsec
        mov     di, secbuf
.entry: cmp     byte [di], 0
        je      .no
        push    cx
        push    di
        mov     si, newname
        mov     cx, 11
        repe    cmpsb
        pop     di
        pop     cx
        je      .yes
        add     di, 32
        cmp     di, secbuf + 512
        jb      .entry
        inc     ax
        loop    .sector
.no:    stc
        ret
.yes:   clc
        ret

; A free entry in the root: [entry] in secbuf, read from [rootfound]
rootfree:
        mov     ax, [rootsec]
        mov     cx, [rootsecs]
.sector:
        xor     dx, dx
        call    rdsec
        mov     di, secbuf
.entry: cmp     byte [di], 0
        je      .yes
        cmp     byte [di], 0xE5
        je      .yes
        add     di, 32
        cmp     di, secbuf + 512
        jb      .entry
        inc     ax
        loop    .sector
        stc
        ret
.yes:   mov     [entry], di
        mov     [rootfound], ax
        clc
        ret

; The time and date now, as directory entries have them: CX and DX
dostime:
        mov     ah, 0x2C
        int     0x21
        mov     al, ch
        xor     ah, ah
        mov     bx, ax
        mov     al, cl
        mov     cl, 6
        shl     bx, cl
        or      bl, al
        mov     cl, 5
        shl     bx, cl
        mov     al, dh
        shr     al, 1
        or      bl, al
        push    bx
        mov     ah, 0x2A
        int     0x21
        sub     cx, 1980
        mov     al, dh
        mov     dh, cl
        shl     dh, 1
        xor     ah, ah
        push    cx
        mov     cl, 5
        shl     ax, cl
        pop     cx
        or      al, dl
        mov     dl, al
        or      dh, ah
        pop     cx
        ret

; ---- what is shown -------------------------------------------------------

; "Volume NAME        created 12-17-2026 3:58p" and the serial number
volume: call    nl
        mov     ax, [rootsec]           ; the label is in the root directory
        mov     cx, [rootsecs]
.sector:
        xor     dx, dx
        call    rdsec
        mov     di, secbuf
.entry: cmp     byte [di], 0
        je      .serial
        cmp     byte [di], 0xE5
        je      .next
        mov     bl, [di + 11]
        cmp     bl, 0x0F
        je      .next
        test    bl, 8
        jnz     .label
.next:  add     di, 32
        cmp     di, secbuf + 512
        jb      .entry
        inc     ax
        loop    .sector
        jmp     .serial
.label: call    say
        db      'Volume ', 0
        mov     si, di
        mov     cx, 11
.char:  lodsb
        call    putc
        loop    .char
        call    say
        db      ' created ', 0
        mov     ax, [di + 24]           ; date: month-day-year
        push    ax
        mov     cl, 5
        shr     ax, cl
        and     ax, 15
        call    two
        mov     al, '-'
        call    putc
        pop     ax
        push    ax
        and     ax, 31
        call    two
        mov     al, '-'
        call    putc
        pop     ax
        mov     cl, 9
        shr     ax, cl
        add     ax, 1980
        call    putdecw
        mov     al, ' '
        call    putc
        mov     ax, [di + 22]           ; time: 3:58p
        push    ax
        mov     cl, 11
        shr     ax, cl
        mov     bl, 'a'
        cmp     ax, 12
        jb      .am
        mov     bl, 'p'
        sub     ax, 12
.am:    or      ax, ax
        jnz     .hour
        mov     ax, 12
.hour:  call    putdecw
        mov     al, ':'
        call    putc
        pop     ax
        mov     cl, 5
        shr     ax, cl
        and     ax, 63
        call    two
        mov     al, bl
        call    putc
        call    nl
.serial:
        xor     ax, ax                  ; from the boot sector
        xor     dx, dx
        call    rdsec
        cmp     byte [secbuf + 38], 0x29
        jne     .ret
        call    say
        db      'Volume Serial Number is ', 0
        mov     ax, [secbuf + 41]
        call    hex4
        mov     al, '-'
        call    putc
        mov     ax, [secbuf + 39]
        call    hex4
        call    nl
.ret:   ret

two:    cmp     ax, 10                  ; AX with two digits
        jae     .two
        push    ax
        mov     al, '0'
        call    putc
        pop     ax
.two:   jmp     putdecw

hex4:   push    ax
        mov     al, ah
        call    puthex
        pop     ax
        jmp     puthex

; Conventional memory in KB, as MS-DOS 5 counts it: what the BIOS says,
; and its extended data area if that comes right after
memsize:
        int     0x12
        push    ds
        xor     bx, bx
        mov     ds, bx
        mov     bx, [0x40E]
        mov     cl, 6
        mov     dx, ax
        shl     dx, cl
        cmp     bx, dx
        jne     .done
        mov     ds, bx
        mov     bl, [0]
        xor     bh, bh
        add     ax, bx
.done:  pop     ds
        ret

; Clusters AX as bytes, ten places wide, and the text after the CALL
bytes:  mul     word [cbytes]
        mov     cx, 10
        call    putdec
        ret

summary:
        call    nl
        mov     ax, [maxclus]           ; all of it
        dec     ax
        mov     [total], ax
        call    bytes
        call    say
        db      ' bytes total disk space', 13, 10, 0
        mov     ax, [badclus]
        or      ax, ax
        jz      .nobad
        call    bytes
        call    say
        db      ' bytes in bad sectors', 13, 10, 0
.nobad: mov     ax, [nhidden]
        or      ax, ax
        jz      .nohid
        mov     ax, [hidclus]
        call    bytes
        call    say
        db      ' bytes in ', 0
        mov     ax, [nhidden]
        call    putdecw
        call    say
        db      ' hidden files', 13, 10, 0
.nohid: mov     ax, [ndirs]
        or      ax, ax
        jz      .nodir
        mov     ax, [dirclus]
        call    bytes
        call    say
        db      ' bytes in ', 0
        mov     ax, [ndirs]
        call    putdecw
        call    say
        db      ' directories', 13, 10, 0
.nodir: mov     ax, [nfiles]
        or      ax, ax
        jz      .nofile
        mov     ax, [fileclus]
        call    bytes
        call    say
        db      ' bytes in ', 0
        mov     ax, [nfiles]
        call    putdecw
        call    say
        db      ' user files', 13, 10, 0
.nofile:
        mov     ax, [nrec]
        or      ax, ax
        jz      .norec
        mov     ax, [recclus]
        call    bytes
        call    say
        db      ' bytes in ', 0
        mov     ax, [nrec]
        call    putdecw
        call    say
        db      ' recovered files', 13, 10, 0
.norec: mov     ax, [total]             ; the rest is free
        sub     ax, [badclus]
        sub     ax, [hidclus]
        sub     ax, [dirclus]
        sub     ax, [fileclus]
        sub     ax, [recclus]
        sub     ax, [lostclus]
        mov     [avail], ax
        call    bytes
        call    say
        db      ' bytes available on disk', 13, 10, 13, 10, 0
        mov     ax, [cbytes]
        xor     dx, dx
        mov     cx, 10
        call    putdec
        call    say
        db      ' bytes in each allocation unit', 13, 10, 0
        mov     ax, [total]
        xor     dx, dx
        call    putdec
        call    say
        db      ' total allocation units on disk', 13, 10, 0
        mov     ax, [avail]
        xor     dx, dx
        call    putdec
        call    say
        db      ' available allocation units on disk', 13, 10, 13, 10, 0
        call    memsize
        mov     cx, 1024
        mul     cx
        mov     cx, 10
        call    putdec
        call    say
        db      ' total bytes memory', 13, 10, 0
        mov     ax, [2]                 ; what a program may have
        mov     bx, cs
        sub     ax, bx
        mov     cx, 16
        mul     cx
        mov     cx, 10
        call    putdec
        call    say
        db      ' bytes free', 13, 10, 0
        ret

        %include "lib.inc"

newname:        db 'FILE0000CHK'

        align   2
bss:
        absolute bss
pk_sec:                                 ; INT 25h and 26h
packet:         resw 2
pk_count:       resw 1
pk_buf:         resw 2
spf:            resw 1
rootsec:        resw 1
rootsecs:       resw 1
rootents:       resw 1
fatstart:       resw 1
datasec:        resw 1
maxclus:        resw 1
cbytes:         resw 1
rings:          resb 1
fatseg:         resw 1
mapseg:         resw 1
ptrseg:         resw 1
parent:         resw 1
thisdir:        resw 1
subdir:         resw 1
entry:          resw 1
fsize:          resw 2
needed:         resw 1
first:          resw 1
last:           resw 1
count:          resw 1
ncross:         resw 1
ntails:         resw 1
ncopies:        resw 1
copyrecs:       resb MAXTAIL * T_size
bufseg:         resw 1
left:           resw 1
prev:           resw 1
src:            resw 1
new:            resw 1
hint:           resw 1
cursec:         resw 2
tailrecs:       resb MAXTAIL * T_size
crosses:        resw MAXCROSS
nfiles:         resw 1
fileclus:       resw 1
nhidden:        resw 1
hidclus:        resw 1
ndirs:          resw 1
dirclus:        resw 1
nrec:           resw 1
recclus:        resw 1
badclus:        resw 1
lostclus:       resw 1
lostchains:     resw 1
freeclus:       resw 1
total:          resw 1
avail:          resw 1
chknum:         resw 1
lookfor:        resw 1
rootfound:      resw 1
drive:          resb 1
spc:            resb 1
nfats:          resb 1
fat16:          resb 1
fix:            resb 1
verbose:        resb 1
mode:           resb 1                  ; 1 = naming cross-linked files
writing:        resb 1
warned:         resb 1
fatdirty:       resb 1
fatsdiffer:     resb 1
dirty:          resb 1
recurse:        resb 1
attr:           resb 1
stopped:        resb 1
cut:            resb 1
pathlen:        resb 1
path:           resb 132
                alignb 2
numbuf:         resb 11
numend:         resb 1
linebuf:        resb 82
secbuf:         resb 512
bss_end:
; lib.inc's own sector calls are not used
disk:           resb 1
s_cmd:          resb 1
spt:            resw 1
heads:          resw 1
dmabuf:         resw 1
dmabufs:
