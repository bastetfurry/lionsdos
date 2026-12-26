; SPDX-License-Identifier: GPL-3.0-only
; CDEX.KMD: CD-ROM drives as DOS drives, in place of Microsoft's MSCDEX. A
; kernel module (docs/MODULES.md), loaded after the CD-ROM driver:
;
;   LOADMOD CDEX [/D:name ...] [/L:letter]   (in AUTOEXEC.BAT)
;
; /D: a CD-ROM driver's device (a vendor's driver's /D:), up to four;
; without it ATAPI.KMD's, LDCDEX, and IMGCD.KMD's, LDIMAGE. /L: the first drive letter; without it the first free
; one. Each unit of each device gets a letter, in that order. MSCDEX's
; other switches (/E /K /S /V /M:) are taken and do nothing.
;
; The drives are a redirector's (INT 2Fh AH=11h, kernel/net.asm), as
; MSCDEX's: their CDS has "\\D.\A." as its root. The disc is read as ISO
; 9660 or as High Sierra, the draft before it (1986: the volume descriptor
; "CDROM" at 9, its fields 8 bytes on, the root's record 24; a record's
; flags at 24, not 25), its primary volume descriptor, 8.3 names (";1" and what is longer
; cut off), files read-only. Programs get the calls of INT 2Fh AH=15h that
; MSCDEX has for them: the drives, the volume descriptors, absolute
; sectors, the driver's requests.
;
; Joliet's long names (the supplementary volume descriptor with UCS-2 names,
; a second tree of directories whose files are those of the first) go to
; LFN.KMD on its request (INT 2Fh AX=KM_FS, utils/kmd.inc): the entries of
; the first tree, as DOS has them, each with its name in the second. A
; file's is the one with the same extent and size; a directory's the one
; whose name, made short as mkisofs makes it, is its own, else the one that
; holds its first file. Rock Ridge's names (rockridge.inc) come before
; Joliet's where a disc has both, as on Linux.
;
; The redirector runs on a stack of its own; the module keeps one sector of
; the disc (2048 bytes) for directories and the parts of sectors files
; read, another for Joliet's directories. It cannot be unloaded.
        cpu     8086
        org     0

%include "kmd.inc"

        kmd     'CDEX', init, 0, 0

MAXD            equ 8                   ; drives at most

; the swappable data area, MS-DOS 4 to 6 (kernel/data.asm)
SDA_PSP         equ 0x10
SDA_DTA         equ 0x0C
SDA_FN1         equ 0x9E
SDA_DENTRY      equ 0x1B3
SDA_SATTR       equ 0x24D
SDA_CDS         equ 0x282
SDA_ACTION      equ 0x2DD               ; of AH=6Ch
ROOT            equ 7                   ; "\\D.\A." before the path

; the SFT, DOS 4 and later
S_REFS          equ 0x00
S_MODE          equ 0x02
S_ATTR          equ 0x04
S_INFO          equ 0x05
S_DEV           equ 0x07                ; the redirector's: the first sector
S_START         equ 0x0B
S_TIME          equ 0x0D
S_DATE          equ 0x0F
S_SIZE          equ 0x11
S_POS           equ 0x15
S_RELCLUS       equ 0x19
S_DIRSEC        equ 0x1B
S_DIRIDX        equ 0x1F
S_NAME          equ 0x20
S_PSP           equ 0x31
S_ABSCLUS       equ 0x35

; a directory entry as in FAT, which DOS gets
E_ATTR          equ 11
E_TIME          equ 22
E_DATE          equ 24
E_CLUS          equ 26
E_SIZE          equ 28

struc D                                 ; a drive
.letter:        resb 1                  ; 0 = A
.unit:          resb 1
.valid:         resb 1                  ; its disc read
.hs:            resb 1                  ; it is High Sierra
.cds:           resw 1
.root:          resd 1                  ; the root directory: first sector,
.rsize:         resd 1                  ; bytes
.vsize:         resd 1                  ; sectors on the disc
.label:         resb 11
.jroot:         resd 1                  ; Joliet's root: first sector, 0 =
.jrsize:        resd 1                  ; none; bytes
.rr:            resb 1                  ; it has Rock Ridge's names,
.rrskip:        resb 1                  ; the bytes each area skips
.devi:          resb 1                  ; which /D:
.dev:           resd 1                  ; its device: the header,
.strat:         resd 1                  ; strategy and interrupt
.intr:          resd 1
endstruc

; the registers on our stack, as the caller gave them and gets them back
F_AX            equ 0
F_DX            equ 2
F_CX            equ 4
F_BX            equ 6
F_DI            equ 10
F_SI            equ 12
F_ES            equ 14

old2f:  dd      0
sdaptr: dd      0
cdsseg: dw      0
ndrv:   dw      0
drv:    dw      0                       ; the drive of the call
oldsp:  dw      0
oldss:  dw      0
busy:   db      0
bufsec: dd      0                       ; buf's sector
bufdrv: dw      0                       ; of drive, 0: none
dext:   dd      0                       ; a directory's first sector, its
dsize:  dd      0                       ; bytes, the next record's offset
doff:   dd      0
entext: dd      0                       ; the entry's first sector, size
entlen: dd      0
sattr:  db      0
pat:    times 11 db ' '
ent:    times 32 db 0
sftp:   dd      0                       ; read: the file
dst:    dd      0                       ; where to
left:   dw      0
req:    times 28 db 0
ctl:    dw      0
rqp:    dd      0                       ; LFN.KMD's request
jbufsec: dd     0                       ; jbuf's sector
jbufdrv: dw     0                       ; of drive, 0: none
jext:   dd      0                       ; a Joliet directory: first sector,
jsize:  dd      0                       ; bytes, the next record's offset
joff:   dd      0
jhint:  dd      0                       ; where to look first
jstart: dd      0
jwrap:  db      0
entryhow: db    0                       ; m_entry: the caller's CH
c_sec:  dd      0                       ; jcontent: a directory's sector,
c_left: dd      0                       ; bytes left in it
c_ext:  dd      0                       ; the file looked for
c_size: dd      0
drives: times MAXD * D_size db 0

; ---- INT 2Fh ---------------------------------------------------------------

int2f:  cmp     ah, 0x11
        je      .ours
        cmp     ah, 0x15
        je      .ours
        cmp     ax, KM_FS
        je      .ours
.chain: jmp     far [cs:old2f]
.ours:  cmp     byte [cs:busy], 0
        jne     .chain
        mov     byte [cs:busy], 1
        mov     [cs:oldss], ss
        mov     [cs:oldsp], sp
        cli
        push    cs
        pop     ss
        mov     sp, stacktop
        sti
        push    ds
        push    es
        push    si
        push    di
        push    bp
        push    bx
        push    cx
        push    dx
        push    ax
        mov     bp, sp
        push    cs
        pop     ds
        cld
        mov     si, rcalls - 3
        cmp     ah, 0x11
        je      .look
        cmp     ah, 0x15
        je      .mscdex
        call    fsq
        jmp     short .back
.mscdex:
        mov     si, mcalls - 3
.look:  add     si, 3
        cmp     byte [si], 0xFF
        je      .none
        cmp     al, [si]
        jne     .look
        call    [si + 1]                ; carry: an error, AL
.back:  pop     ax
        pop     dx
        pop     cx
        pop     bx
        pop     bp
        pop     di
        pop     si
        pop     es
        pop     ds
        cli
        mov     ss, [cs:oldss]
        mov     sp, [cs:oldsp]
        sti
        mov     byte [cs:busy], 0
        retf    2

int2f.none:                             ; MSCDEX refuses what it does not have
        cmp     ah, 0x15                ; (1509h, writing, among it)
        jne     chain
        mov     al, 1
        call    fail
        jmp     int2f.back

; Not ours: on to the one before, from any depth
chain:  mov     sp, bp
        pop     ax
        pop     dx
        pop     cx
        pop     bx
        pop     bp
        pop     di
        pop     si
        pop     es
        pop     ds
        cli
        mov     ss, [cs:oldss]
        mov     sp, [cs:oldsp]
        sti
        mov     byte [cs:busy], 0
        jmp     far [cs:old2f]

rcalls: db      0x01
        dw      deny                    ; RMDIR
        db      0x03
        dw      deny                    ; MKDIR
        db      0x05
        dw      r_chdir
        db      0x06
        dw      r_close
        db      0x07
        dw      r_nothing               ; commit
        db      0x08
        dw      r_read
        db      0x09
        dw      r_write
        db      0x0A
        dw      r_nothing               ; lock
        db      0x0B
        dw      r_nothing               ; unlock
        db      0x0C
        dw      r_space
        db      0x0E
        dw      deny                    ; set attributes
        db      0x0F
        dw      r_attr
        db      0x11
        dw      deny                    ; rename
        db      0x13
        dw      deny                    ; delete
        db      0x16
        dw      r_open
        db      0x17
        dw      deny                    ; create
        db      0x1B
        dw      r_first
        db      0x1C
        dw      r_next
        db      0x21
        dw      r_seek
        db      0x2E
        dw      r_xopen
        db      0xFF

mcalls: db      0x00
        dw      m_count
        db      0x01
        dw      m_list
        db      0x02
        dw      m_name
        db      0x03
        dw      m_name
        db      0x04
        dw      m_name
        db      0x05
        dw      m_vtoc
        db      0x06                    ; debugging on and off: MSCDEX as
        dw      okay                    ; sold does nothing either
        db      0x07
        dw      okay
        db      0x08
        dw      m_read
        db      0x0B
        dw      m_check
        db      0x0C
        dw      m_version
        db      0x0D
        dw      m_letters
        db      0x0E
        dw      m_pref
        db      0x0F
        dw      m_entry
        db      0x10
        dw      m_request
        db      0xFF

fail:   xor     ah, ah
        mov     [bp + F_AX], ax
        stc
        ret
okay:   clc
        ret

; ---- which drive ------------------------------------------------------------

; drv = the drive of the current CDS, or the call is not ours
namedrive:
        les     bx, [sdaptr]
        les     bx, [es:bx + SDA_CDS]
        mov     ax, es
        cmp     ax, [cdsseg]
        jne     chain
        mov     si, drives
        mov     cx, [ndrv]
.look:  cmp     [si + D.cds], bx
        je      found
        add     si, D_size
        loop    .look
        jmp     chain
found:  mov     [drv], si
        ret

; drv = drive AL (0 = A), or the call is not ours
bylet:  call    letter
        jc      chain
        ret

; SI and drv = drive AL; carry if none of ours
letter: mov     si, drives
        mov     cx, [ndrv]
.look:  cmp     [si + D.letter], al
        je      found                   ; (CMP: no carry when equal)
        add     si, D_size
        loop    .look
        stc
        ret

; ES:DI = the caller's SFT, drv its drive, or the call is not ours
sftdrive:
        mov     es, [bp + F_ES]
        mov     di, [bp + F_DI]
        mov     ax, [es:di + S_INFO]
        and     ax, 0x8080
        cmp     ax, 0x8000
        jne     chain
        mov     al, [es:di + S_INFO]
        and     al, 0x3F
        call    bylet
        mov     es, [bp + F_ES]
        ret

; ---- the redirector ------------------------------------------------------------

deny:   call    namedrive
        mov     al, 0x41                ; network access denied, as MSCDEX
        jmp     fail

r_write:
        call    sftdrive
        mov     al, 5
        jmp     fail

r_nothing:
        call    sftdrive
        clc
        ret

r_close:
        call    sftdrive
        cmp     word [es:di + S_REFS], 0
        je      .ret
        dec     word [es:di + S_REFS]
.ret:   clc
        ret

r_chdir:
        call    namedrive
        call    getdir
        jc      .nopath
        cmp     byte [si], 0
        je      okay                    ; the root
        call    tofcb
        call    findpat
        jc      .nopath
        test    byte [ent + E_ATTR], 0x10
        jnz     okay
.nopath:
        mov     al, 3
        jmp     fail

r_attr: call    namedrive
        call    getdir
        jc      .fail
        mov     ax, 0x10
        cmp     byte [si], 0
        je      .put
        call    tofcb
        call    findpat
        jc      .fail
        mov     al, [ent + E_ATTR]
        xor     ah, ah
        mov     cx, [ent + E_TIME]
        mov     [bp + F_CX], cx
        mov     cx, [ent + E_DATE]
        mov     [bp + F_DX], cx
        mov     cx, [ent + E_SIZE]
        mov     [bp + F_DI], cx
        mov     cx, [ent + E_SIZE + 2]
        mov     [bp + F_BX], cx
.put:   mov     [bp + F_AX], ax
        clc
        ret
.fail:  jmp     fail

; Open (AX=1116h): the SFT at the caller's ES:DI has the mode
r_open: call    namedrive
        call    getfile
        jc      .fail
        call    opened
        jc      .fail
        ret
.fail:  jmp     fail

; Extended open (AX=112Eh): what to do as the SDA has it
r_xopen:
        call    namedrive
        call    getfile
        les     bx, [sdaptr]
        mov     dl, [es:bx + SDA_ACTION]
        jnc     .there
        cmp     al, 2
        jne     .fail
        test    dl, 0xF0                ; create it: not here
        jz      .fail
        mov     al, 5
        jmp     short .fail
.there: and     dl, 0x0F
        mov     al, 0x50                ; it exists
        cmp     dl, 1
        jb      .fail
        mov     al, 5                   ; replace it: not here
        ja      .fail
        call    opened
        jc      .fail
        mov     word [bp + F_CX], 1     ; opened
        ret
.fail:  jmp     fail

; ent to the caller's SFT if its mode reads: carry and AL if not
opened: mov     es, [bp + F_ES]
        mov     di, [bp + F_DI]
        mov     al, 5
        test    byte [es:di + S_MODE], 7
        stc
        jnz     .ret
        mov     al, [ent + E_ATTR]
        mov     [es:di + S_ATTR], al
        mov     bx, [drv]
        mov     al, [bx + D.letter]
        mov     ah, 0x80
        or      al, 0x40                ; not written
        mov     [es:di + S_INFO], ax
        mov     ax, [entext]
        mov     dx, [entext + 2]
        mov     [es:di + S_DEV], ax
        mov     [es:di + S_DEV + 2], dx
        mov     [es:di + S_START], ax
        mov     [es:di + S_ABSCLUS], ax
        mov     ax, [ent + E_TIME]
        mov     [es:di + S_TIME], ax
        mov     ax, [ent + E_DATE]
        mov     [es:di + S_DATE], ax
        mov     ax, [ent + E_SIZE]
        mov     [es:di + S_SIZE], ax
        mov     ax, [ent + E_SIZE + 2]
        mov     [es:di + S_SIZE + 2], ax
        xor     ax, ax
        mov     [es:di + S_POS], ax
        mov     [es:di + S_POS + 2], ax
        mov     [es:di + S_RELCLUS], ax
        mov     [es:di + S_DIRSEC], ax
        mov     [es:di + S_DIRSEC + 2], ax
        mov     [es:di + S_DIRIDX], al
        push    ds
        lds     si, [sdaptr]
        mov     ax, [si + SDA_PSP]
        pop     ds
        mov     [es:di + S_PSP], ax
        add     di, S_NAME
        mov     si, ent
        mov     cx, 11
        rep     movsb
        clc
.ret:   ret

; Read CX bytes of the caller's SFT to the DTA
r_read: call    sftdrive
        mov     [sftp], di
        mov     [sftp + 2], es
        mov     cx, [bp + F_CX]
        mov     ax, [es:di + S_SIZE]    ; no further than the end
        mov     dx, [es:di + S_SIZE + 2]
        sub     ax, [es:di + S_POS]
        sbb     dx, [es:di + S_POS + 2]
        jb      .none
        jnz     .some
        cmp     cx, ax
        jbe     .some
        mov     cx, ax
        jmp     short .some
.none:  xor     cx, cx
.some:  mov     [bp + F_CX], cx
        mov     [left], cx
        les     di, [sdaptr]
        les     di, [es:di + SDA_DTA]
        call    small
        mov     [dst], di
        mov     [dst + 2], es
.loop:  cmp     word [left], 0
        je      okay
        les     si, [sftp]
        mov     ax, [es:si + S_POS]
        mov     dx, [es:si + S_POS + 2]
        mov     bx, ax
        and     bx, 2047
        call    sector
        add     ax, [es:si + S_DEV]
        adc     dx, [es:si + S_DEV + 2]
        or      bx, bx
        jnz     .part
        mov     cl, [left + 1]          ; whole sectors: there at once
        shr     cl, 1
        shr     cl, 1
        shr     cl, 1
        mov     ch, 0
        jcxz    .part
        les     di, [dst]
        call    readto
        jc      .fail
        mov     ax, cx
        mov     cl, 11
        shl     ax, cl
        jmp     short .done
.part:  push    bx
        call    readsec
        pop     bx
        jc      .fail
        mov     cx, 2048
        sub     cx, bx
        cmp     cx, [left]
        jbe     .copy
        mov     cx, [left]
.copy:  les     di, [dst]
        lea     si, [buf + bx]
        mov     ax, cx
        rep     movsb
.done:  sub     [left], ax
        les     di, [dst]
        add     di, ax
        call    small
        mov     [dst], di
        mov     [dst + 2], es
        les     si, [sftp]
        add     [es:si + S_POS], ax
        adc     word [es:si + S_POS + 2], 0
        jmp     .loop
.fail:  jmp     fail

; Seek from the end (AX=1121h): CX:DX from it, DX:AX the place
r_seek: call    sftdrive
        mov     ax, [es:di + S_SIZE]
        mov     dx, [es:di + S_SIZE + 2]
        add     ax, [bp + F_DX]
        adc     dx, [bp + F_CX]
        mov     [bp + F_AX], ax
        mov     [bp + F_DX], dx
        clc
        ret

; Free space (AX=110Ch) of the CDS at the caller's ES:DI: none, of 65535
; clusters of 2048 bytes, as MSCDEX says whatever the disc
r_space:
        mov     ax, [bp + F_ES]
        cmp     ax, [cdsseg]
        jne     chain
        mov     bx, [bp + F_DI]
        mov     si, drives
        mov     cx, [ndrv]
.look:  cmp     [si + D.cds], bx
        je      .found
        add     si, D_size
        loop    .look
        jmp     chain
.found: mov     [drv], si
        call    mount
        jc      .fail
        mov     word [bp + F_BX], 0xFFFF
        mov     word [bp + F_AX], 1
        mov     word [bp + F_CX], 2048
        mov     word [bp + F_DX], 0
        clc
        ret
.fail:  jmp     fail

; Find first (AX=111Bh): the pattern and attributes as the SDA has them
r_first:
        call    namedrive
        call    getdir
        jc      .fail
        call    tofcb                   ; the pattern: the last part
        les     bx, [sdaptr]
        mov     al, [es:bx + SDA_SATTR]
        mov     [sattr], al
        xor     ax, ax
        mov     [doff], ax
        mov     [doff + 2], ax
        cmp     byte [sattr], 8         ; the label: in the root only
        jne     search
        call    isroot
        jne     .none
        mov     si, [drv]
        add     si, D.label
        push    cs
        pop     es
        mov     di, ent
        mov     cx, 11
        rep     movsb
        xor     ax, ax
        mov     cx, 21 / 1
        rep     stosb
        mov     byte [ent + E_ATTR], 8
        call    match
        jne     .none
        mov     ax, 0xFFFF              ; no more after it
        mov     [doff], ax
        mov     [doff + 2], ax
        jmp     putsdb
.none:  mov     al, 0x12
.fail:  jmp     fail

; Find next (AX=111Ch): the search as find first left it at the DTA
r_next: les     di, [sdaptr]
        les     di, [es:di + SDA_DTA]
        mov     al, [es:di]
        test    al, 0x80
        jz      chain
        and     al, 0x3F
        call    bylet
        les     di, [sdaptr]
        les     si, [es:di + SDA_DTA]
        push    ds
        push    es
        pop     ds
        push    cs
        pop     es
        inc     si
        mov     di, pat
        mov     cx, 11
        rep     movsb
        lodsb
        mov     [es:sattr], al
        mov     di, dext
        movsw
        movsw
        mov     di, doff
        movsw
        movsw
        pop     ds
        mov     ax, [doff]
        and     ax, [doff + 2]
        inc     ax
        jz      .none
        mov     ax, [dext]              ; the directory's size: in its "."
        mov     dx, [dext + 2]
        call    readsec
        jc      .fail
        mov     ax, [buf + 10]
        mov     [dsize], ax
        mov     ax, [buf + 12]
        mov     [dsize + 2], ax
        jmp     short search
.none:  mov     al, 0x12
.fail:  jmp     fail

; The next entry in dext from doff that matches pat and sattr: to the DTA
; and the SDA
search: call    nextent
        jc      .fail
        call    match
        jne     search
        mov     al, [sattr]             ; hidden, system, directories only
        not     al                      ; when asked for
        and     al, [ent + E_ATTR]
        test    al, 0x16
        jnz     search
        jmp     short putsdb
.fail:  jmp     fail

; The search to the DTA: the drive (with bit 7: a redirector's), the
; pattern, the attributes, the directory and where in it; the entry to the
; SDA
putsdb: les     di, [sdaptr]
        les     di, [es:di + SDA_DTA]
        mov     bx, [drv]
        mov     al, [bx + D.letter]
        or      al, 0x80
        stosb
        mov     si, pat
        mov     cx, 11
        rep     movsb
        mov     al, [sattr]
        stosb
        mov     si, dext
        movsw
        movsw
        mov     si, doff
        movsw
        movsw
        les     di, [sdaptr]
        add     di, SDA_DENTRY
        mov     si, ent
        mov     cx, 16
        rep     movsw
        clc
        ret

; ---- AH=15h: what MSCDEX offers programs -----------------------------------

m_count:
        mov     ax, [ndrv]
        mov     [bp + F_BX], ax
        mov     al, [drives + D.letter]
        xor     ah, ah
        mov     [bp + F_CX], ax
        clc
        ret

m_list: mov     es, [bp + F_ES]
        mov     di, [bp + F_BX]
        mov     si, drives
        mov     cx, [ndrv]
.each:  mov     al, [si + D.unit]
        stosb
        mov     ax, [si + D.dev]
        stosw
        mov     ax, [si + D.dev + 2]
        stosw
        add     si, D_size
        loop    .each
        clc
        ret

m_letters:
        mov     es, [bp + F_ES]
        mov     di, [bp + F_BX]
        mov     si, drives
        mov     cx, [ndrv]
.each:  mov     al, [si + D.letter]
        stosb
        add     si, D_size
        loop    .each
        clc
        ret

m_check:
        mov     word [bp + F_BX], 0xADAD
        mov     ax, [bp + F_CX]
        call    letter
        mov     ax, 0
        jc      .put
        dec     ax
.put:   mov     [bp + F_AX], ax
        clc
        ret

m_version:
        mov     word [bp + F_BX], 0x0217        ; as MSCDEX 2.23
        clc
        ret

; drv = drive CX of the caller, or error 15
mdrive: mov     ax, [bp + F_CX]
        or      ah, ah
        jnz     .none
        call    letter
        jnc     .ret
.none:  mov     al, 15
        pop     bx                      ; (not back to the call)
        jmp     fail
.ret:   ret

; Volume descriptor DX of drive CX to the caller's ES:BX: AX = its type
m_vtoc: call    mdrive
        call    mount
        jc      .fail
        mov     ax, [bp + F_DX]
        add     ax, 16
        xor     dx, dx
        call    readsec
        jc      .fail
        mov     es, [bp + F_ES]
        mov     di, [bp + F_BX]
        mov     si, buf
        mov     cx, 1024
        rep     movsw
        mov     al, [buf]
        mov     bx, [drv]
        cmp     byte [bx + D.hs], 0
        je      .type
        mov     al, [buf + 8]           ; High Sierra's
.type:  xor     ah, ah
        cmp     al, 0xFF
        jne     .put
        mov     ax, 0xFF
.put:   mov     [bp + F_AX], ax
        clc
        ret
.fail:  jmp     fail

; The copyright (AL=2), abstract (3) or bibliography (4) file of drive CX,
; as its volume descriptor names it, to the caller's ES:BX: up to 37
; characters without the blanks behind, and a 0. High Sierra has 32 and no
; bibliography.
m_name: call    mdrive
        call    mount
        jc      .fail
        mov     ax, 16
        xor     dx, dx
        call    readsec
        jc      .fail
        mov     al, [bp + F_AX]
        sub     al, 2
        mov     bx, [drv]
        cmp     byte [bx + D.hs], 0
        jne     .hs
        mov     ah, 37
        mul     ah
        add     ax, buf + 702
        mov     cx, 37
        jmp     short .copy
.hs:    xor     cx, cx
        cmp     al, 2
        je      .copy
        mov     ah, 32
        mul     ah
        add     ax, buf + 726
        mov     cl, 32
.copy:  mov     si, ax
        mov     es, [bp + F_ES]
        mov     di, [bp + F_BX]
        rep     movsb
.trim:  cmp     di, [bp + F_BX]
        je      .end
        cmp     byte [es:di - 1], ' '
        jne     .end
        dec     di
        jmp     .trim
.end:   mov     byte [es:di], 0
        clc
        ret
.fail:  jmp     fail

; DX sectors from SI:DI of drive CX to the caller's ES:BX
m_read: call    mdrive
        mov     ax, [bp + F_DI]
        mov     dx, [bp + F_SI]
        mov     cx, [bp + F_DX]
        mov     es, [bp + F_ES]
        mov     di, [bp + F_BX]
        call    readto
        jc      .fail
        clc
        ret
.fail:  jmp     fail

; The caller's request ES:BX to drive CX's unit
m_request:
        call    mdrive
        mov     es, [bp + F_ES]
        mov     bx, [bp + F_BX]
        mov     si, [drv]
        mov     al, [si + D.unit]
        mov     [es:bx + 1], al
        call    far [si + D.strat]
        mov     si, [cs:drv]
        call    far [si + D.intr]
        clc
        ret

; Which volume descriptor (BX = 0), or DH's from now on (1): always the
; primary one, DX = 0100h. MSCDEX takes Shift-JIS's, 0201h, too.
m_pref: call    mdrive
        mov     al, 1                   ; invalid function
        cmp     word [bp + F_BX], 1
        ja      .fail
        je      .set
        mov     word [bp + F_DX], 0x0100
        clc
        ret
.set:   cmp     byte [bp + F_DX + 1], 1
        je      okay
        mov     word [bp + F_DX], 0
.fail:  jmp     fail

; The directory record of the path ES:BX on drive CL to SI:DI; with bit 0 of
; CH as a structure that is the same for both formats:
;   00h byte   sectors of the extended attributes
;   01h dword  first sector
;   05h word   bytes a block
;   07h dword  bytes
;   0Bh 7      date and time
;   12h byte   flags
;   13h 2      interleaving: unit, gap
;   15h word   volume in the set
;   17h byte   the name's length
;   18h 32     the name with a 0, without its version
;   38h word   the version, 0 = none
;   3Ah byte   length of the system use area, which follows
; AX = 1 for ISO 9660, 0 for High Sierra. As MSCDEX: the path's first
; character is skipped, whatever it is, "?" matches any, "*" nothing.
m_entry:
        mov     ax, [bp + F_CX]
        xor     ah, ah
        call    letter
        mov     al, 15
        jc      .fail
        xor     al, al                  ; (CH comes back 0, as MSCDEX's)
        xchg    al, [bp + F_CX + 1]
        mov     [entryhow], al
        call    mount
        jc      .fail
        push    ds
        mov     si, [bp + F_BX]
        mov     ds, [bp + F_ES]
        push    cs
        pop     es
        inc     si
        mov     di, path
        mov     cx, 120
.path:  lodsb
        cmp     al, 'a'
        jb      .put
        cmp     al, 'z'
        ja      .put
        sub     al, 'a' - 'A'
.put:   stosb
        loop    .path
        pop     ds
        call    walk
        jnc     .last
.fail:  jmp     fail
.last:  mov     di, si
.char:  mov     al, [di]
        cmp     al, '*'
        je      .none
        cmp     al, ';'
        jne     .nover
        mov     al, 0
        mov     [di], al
.nover: inc     di
        or      al, al
        jnz     .char
        mov     ax, [si]
        or      al, al
        jz      .none
        push    ax
        call    tofcb
        pop     ax
        cmp     al, '.'                 ; "." and "..", which tofcb takes
        jne     .find                   ; for an extension
        mov     [pat], al
        cmp     ah, al
        jne     .find
        mov     [pat + 1], al
.find:  call    findpat                 ; SI = the record, in buf
        jnc     .found
        cmp     al, 2
        jne     .fail
.none:  mov     al, 0x12
        jmp     .fail
.found: mov     bx, [drv]
        mov     al, [bx + D.hs]
        xor     al, 1
        cbw
        mov     [bp + F_AX], ax
        mov     es, [bp + F_SI]
        mov     di, [bp + F_DI]
        test    byte [entryhow], 1
        jnz     .copy
        mov     cl, [si]                ; as it is
        mov     ch, 0
        jmp     .rest
.copy:  push    si
        inc     si
        movsb                           ; 00h
        movsw                           ; 01h
        movsw
        mov     ax, 2048                ; 05h
        stosw
        add     si, 4                   ; (big-endian)
        movsw                           ; 07h
        movsw
        add     si, 4
        mov     cx, 7                   ; 0Bh
        rep     movsb
        mov     al, [si]                ; 12h
        cmp     byte [bx + D.hs], 0
        je      .flags
        mov     al, [si - 1]
.flags: stosb
        inc     si
        movsw                           ; 13h
        movsw                           ; 15h
        inc     si
        inc     si
        lodsb                           ; the name: its length
        mov     dl, al
        mov     bx, di
        inc     di
        push    di
        xor     ax, ax
        mov     cl, (0x3A - 0x18) / 2
        rep     stosw
        pop     di
        mov     dh, al                  ; DH = characters kept
.name:  sub     dl, 1
        jb      .named
        lodsb
        cmp     al, ';'
        je      .digits
        cmp     dh, 31
        jae     .name
        stosb
        inc     dh
        jmp     .name
.digits:
        sub     dl, 1
        jb      .named
        push    dx
        mov     ax, 10
        mul     word [es:bx + 0x38 - 0x17]
        pop     dx
        xchg    ax, cx
        lodsb
        sub     al, '0'
        cbw
        add     ax, cx
        mov     [es:bx + 0x38 - 0x17], ax
        jmp     .digits
.named: mov     [es:bx], dh
        lea     di, [bx + 0x3A - 0x17]
        pop     si
        mov     bl, [si + 32]           ; the area: behind the name, at an
        xor     bh, bh                  ; even offset
        add     bx, 34
        and     bl, 0xFE
        mov     al, [si]
        sub     al, bl
        jnb     .area
        mov     al, 0
.area:  add     si, bx
        stosb
        xor     ah, ah
        xchg    ax, cx
.rest:  rep     movsb
        clc
        ret

; ---- long names: LFN.KMD's requests ----------------------------------------

; INT 2Fh AX=KM_FS, ES:DI = the request (struc FSQ): ours if its drive is
fsq:    mov     es, [bp + F_ES]
        mov     di, [bp + F_DI]
        mov     al, [es:di + FSQ.drive]
        call    bylet
        mov     [rqp], di
        mov     [rqp + 2], es
        mov     word [bp + F_AX], 0
        mov     al, [es:di + FSQ.func]
        cmp     al, FS_PROBE
        je      .probe
        push    ax
        call    mount
        pop     cx
        jc      .err
        mov     al, 1
        cmp     cl, FS_OPEN
        jne     .next
        call    fs_open
        jmp     short .done
.next:  cmp     cl, FS_NEXT
        stc
        jne     .err
        call    fs_next
.done:  jnc     .ret
.err:   xor     ah, ah
        les     di, [rqp]
        mov     [es:di + FSQ.err], ax
.ret:   clc
        ret
.probe: add     di, FSQ.ent
        mov     si, m_cdfs
        mov     cx, 5
        rep     movsb
        clc
        ret

m_cdfs: db      'CDFS', 0

; FS_OPEN: the directory at the request's path, short: its first sector in
; both trees to the request's dir (Joliet's 0 if it has none). Carry and AL
fs_open:
        les     di, [rqp]
        push    ds
        lds     si, [es:di + FSQ.path]
        cmp     byte [si + 1], ':'
        jne     .copy
        add     si, 2
.copy:  push    cs
        pop     es
        mov     di, path
        mov     cx, 120
        rep     movsb
        pop     ds
        mov     byte [path + 120], 0
        mov     bx, [drv]
        lea     si, [bx + D.root]       ; and D.rsize
        mov     di, dext                ; and dsize
        movsw
        movsw
        movsw
        movsw
        lea     si, [bx + D.jroot]
        mov     di, jext
        movsw
        movsw
        movsw                           ; jsize
        movsw
        cmp     byte [bx + D.rr], 0     ; Rock Ridge's names first: the
        je      .walk                   ; first tree's own
        xor     ax, ax
        mov     [jext], ax
        mov     [jext + 2], ax
.walk:  mov     si, path
.part:  cmp     byte [si], '\'
        jne     .name
        inc     si
        jmp     .part
.name:  cmp     byte [si], 0
        je      .done
        call    tofcb
        push    si
        call    findpat
        jc      .nopath
        mov     al, 2
        test    byte [ent + E_ATTR], 0x10
        jz      .nopath
        call    jpair
        mov     si, entext              ; and entlen
        mov     di, dext
        movsw
        movsw
        mov     di, dsize
        movsw
        movsw
        pop     si
        jmp     .part
.nopath:
        pop     si
        cmp     al, 2
        jne     .err
        mov     al, 3
.err:   stc
        ret
.done:  les     di, [rqp]
        add     di, FSQ.dir
        mov     si, dext
        movsw
        movsw
        mov     si, jext
        movsw
        movsw
        clc
        ret

; FS_NEXT: the entry of the request's dir from its cur: the entry as DOS
; has it, its Joliet name, cur behind it. Carry and AL (12h: no more)
fs_next:
        push    ds
        lds     si, [rqp]
        add     si, FSQ.dir
        push    cs
        pop     es
        mov     di, dext
        movsw
        movsw
        mov     di, jext
        movsw
        movsw
        mov     di, doff                ; .cur: the offset in the first,
        movsw                           ; where to look in Joliet's
        movsw
        mov     di, jhint
        movsw
        movsw
        pop     ds
        mov     ax, [dext]              ; the sizes: in their "."
        mov     dx, [dext + 2]
        call    readsec
        jc      .ret
        mov     ax, [buf + 10]
        mov     [dsize], ax
        mov     ax, [buf + 12]
        mov     [dsize + 2], ax
        mov     ax, [jext]
        or      ax, [jext + 2]
        jz      .find
        mov     ax, [jext]
        mov     dx, [jext + 2]
        call    readj
        jc      .ret
        mov     ax, [jbuf + 10]
        mov     [jsize], ax
        mov     ax, [jbuf + 12]
        mov     [jsize + 2], ax
.find:  call    nextent                 ; SI = its record
        jc      .ret
        les     di, [rqp]
        mov     word [es:di + FSQ.name], 0
        cmp     byte [ent], '.'
        je      .put
        mov     bx, [drv]
        cmp     byte [bx + D.rr], 0
        je      .joliet
        call    rrname
        jnc     .put
.joliet:
        mov     ax, [jext]
        or      ax, [jext + 2]
        jz      .put
        call    jfind
        jc      .put
        call    jcopy
.put:   les     di, [rqp]
        add     di, FSQ.cur
        mov     si, doff
        movsw
        movsw
        mov     si, jhint
        movsw
        movsw
        les     di, [rqp]
        add     di, FSQ.ent
        mov     si, ent
        mov     cx, 16
        rep     movsw
        clc
.ret:   ret

; jext, jsize = the Joliet directory of ent, a directory in jext's found by
; findpat; 0 if it has none
jpair:  mov     ax, [jext]
        or      ax, [jext + 2]
        jz      .ret
        xor     ax, ax
        mov     [jhint], ax
        mov     [jhint + 2], ax
        call    jfind
        jc      .lost
        mov     ax, [si + 2]
        mov     [jext], ax
        mov     ax, [si + 4]
        mov     [jext + 2], ax
        mov     ax, [si + 10]
        mov     [jsize], ax
        mov     ax, [si + 12]
        mov     [jsize + 2], ax
.ret:   ret
.lost:  xor     ax, ax
        mov     [jext], ax
        mov     [jext + 2], ax
        ret

; The record in Joliet's directory jext of the entry nextent found (ent,
; entext, entlen), looked for from jhint on and then from the start: SI =
; it, in jbuf, jhint behind it. A file has the same extent and size (and
; the same name in other letters if empty, as those may share one); a
; directory the same name, else see jcontent. Carry if none.
jfind:  mov     ax, [jhint]
        mov     [joff], ax
        mov     [jstart], ax
        mov     ax, [jhint + 2]
        mov     [joff + 2], ax
        mov     [jstart + 2], ax
        mov     byte [jwrap], 0
.loop:  cmp     byte [jwrap], 0         ; round once
        je      .read
        mov     ax, [joff + 2]
        cmp     ax, [jstart + 2]
        jb      .read
        ja      .none
        mov     ax, [joff]
        cmp     ax, [jstart]
        jae     .none
.read:  call    jnext
        jc      .end
        call    isdot
        je      .loop
        mov     al, [si + 25]
        test    byte [ent + E_ATTR], 0x10
        jnz     .dir
        test    al, 2
        jnz     .loop
        mov     ax, [si + 2]
        cmp     ax, [entext]
        jne     .loop
        mov     ax, [si + 4]
        cmp     ax, [entext + 2]
        jne     .loop
        mov     ax, [si + 10]
        cmp     ax, [entlen]
        jne     .loop
        mov     ax, [si + 12]
        cmp     ax, [entlen + 2]
        jne     .loop
        or      ax, [entlen]
        jnz     .found
        call    jsame
        jne     .loop
        jmp     short .found
.dir:   test    al, 2
        jz      .loop
        call    jsame
        jne     .loop
.found: mov     ax, [joff]
        mov     [jhint], ax
        mov     ax, [joff + 2]
        mov     [jhint + 2], ax
        clc
        ret
.end:   cmp     al, 0x12
        jne     .fail
        cmp     byte [jwrap], 0
        jne     .none
        inc     byte [jwrap]
        xor     ax, ax
        mov     [joff], ax
        mov     [joff + 2], ax
        jmp     .loop
.none:  test    byte [ent + E_ATTR], 0x10
        jnz     jcontent
.fail:  stc
        ret

; A directory ent without one of its name in Joliet's: the directory in
; jext's that holds its first file (not an empty one), which only it can
; hold. SI = its record in jbuf, carry if none. Its first sector only.
jcontent:
        mov     ax, [entext]
        mov     dx, [entext + 2]
        call    readsec
        jc      .ret
        mov     si, buf
.rec:   cmp     si, buf + 2048
        jae     .none
        mov     al, [si]
        or      al, al
        jz      .none
        call    isdot
        je      .skip
        test    byte [si + 25], 2
        jnz     .skip
        mov     ax, [si + 10]
        or      ax, [si + 12]
        jnz     .take
.skip:  mov     al, [si]
        xor     ah, ah
        add     si, ax
        jmp     .rec
.take:  push    cs
        pop     es
        mov     di, c_ext
        push    si
        add     si, 2
        movsw
        movsw
        pop     si
        add     si, 10                  ; c_size
        movsw
        movsw
        xor     ax, ax
        mov     [joff], ax
        mov     [joff + 2], ax
.cand:  call    jnext
        jc      .none
        call    isdot
        je      .cand
        test    byte [si + 25], 2
        jz      .cand
        push    si
        call    inside
        pop     si
        jne     .cand
        clc
        ret
.none:  stc
.ret:   ret

; Does the directory of record SI (in jbuf) hold the file c_ext, c_size? ZF
; if so. Reads it to buf.
inside: mov     ax, [si + 2]
        mov     [c_sec], ax
        mov     ax, [si + 4]
        mov     [c_sec + 2], ax
        mov     ax, [si + 10]
        mov     [c_left], ax
        mov     ax, [si + 12]
        mov     [c_left + 2], ax
.sec:   mov     ax, [c_sec]
        mov     dx, [c_sec + 2]
        call    readsec
        jc      .no
        mov     si, buf
.rec:   cmp     si, buf + 2048
        jae     .next
        mov     al, [si]
        or      al, al
        jz      .next
        mov     ax, [si + 2]
        cmp     ax, [c_ext]
        jne     .skip
        mov     ax, [si + 4]
        cmp     ax, [c_ext + 2]
        jne     .skip
        mov     ax, [si + 10]
        cmp     ax, [c_size]
        jne     .skip
        mov     ax, [si + 12]
        cmp     ax, [c_size + 2]
        je      .ret
.skip:  mov     al, [si]
        xor     ah, ah
        add     si, ax
        jmp     .rec
.next:  cmp     word [c_left + 2], 0
        jne     .more
        cmp     word [c_left], 2048
        jbe     .no
.more:  sub     word [c_left], 2048
        sbb     word [c_left + 2], 0
        add     word [c_sec], 1
        adc     word [c_sec + 2], 0
        jmp     .sec
.no:    or      sp, sp                  ; (not 0)
.ret:   ret

; The next record of Joliet's directory jext (jsize) from joff: SI = it, in
; jbuf; joff behind it. Carry and AL = 12h at the end, or an error.
jnext:  mov     ax, [joff]
        mov     dx, [joff + 2]
        cmp     dx, [jsize + 2]
        jb      .in
        ja      .end
        cmp     ax, [jsize]
        jae     .end
.in:    mov     cx, ax
        and     cx, 2047
        call    sector
        add     ax, [jext]
        adc     dx, [jext + 2]
        push    cx
        call    readj
        pop     cx
        jc      .ret
        mov     si, jbuf
        add     si, cx
        mov     al, [si]
        or      al, al
        jz      .skip                   ; none further in this sector
        xor     ah, ah
        add     [joff], ax
        adc     word [joff + 2], 0
        clc
        ret
.skip:  add     word [joff], 2048
        adc     word [joff + 2], 0
        and     word [joff], 0xF800
        jmp     jnext
.end:   mov     al, 0x12
        stc
.ret:   ret

; ZF if record SI is "." or ".."
isdot:  cmp     byte [si + 32], 1
        jne     .ret
        cmp     byte [si + 33], 1
        ja      .ret
        cmp     al, al
.ret:   ret

; ZF if Joliet's record SI may be ent: its name as the primary's would be
; made from it (as mkisofs does): in capitals, "_" for what ISO 9660 does
; not allow and for dots but the last, the name and the extension cut
jsame:  push    si
        push    cx
        push    bx
        mov     cl, [si + 32]
        shr     cl, 1
        xor     ch, ch
        cmp     cx, 127
        jbe     .len
        mov     cx, 127
.len:   lea     bx, [si + 33]
        push    cs
        pop     es
        mov     di, jm
.char:  jcxz    .built
        mov     ah, [bx]                ; big-endian
        mov     al, [bx + 1]
        add     bx, 2
        dec     cx
        cmp     ax, ';'
        je      .built
        or      ah, ah
        jnz     .bad
        cmp     al, '.'
        je      .put
        cmp     al, 'a'
        jb      .up
        cmp     al, 'z'
        ja      .up
        sub     al, 'a' - 'A'
.up:    cmp     al, '_'
        je      .put
        cmp     al, '0'
        jb      .bad
        cmp     al, '9'
        jbe     .put
        cmp     al, 'A'
        jb      .bad
        cmp     al, 'Z'
        jbe     .put
.bad:   mov     al, '_'
.put:   stosb
        jmp     .char
.built: mov     byte [di], 0
        mov     dx, di                  ; DX = the last dot, or the end
        mov     si, jm
.dot:   cmp     si, di
        jae     .dots
        cmp     byte [si], '.'
        jne     .dnext
        mov     dx, si
.dnext: inc     si
        jmp     .dot
.dots:  mov     si, jm                  ; the others are "_"
.under: cmp     si, dx
        jae     .names
        cmp     byte [si], '.'
        jne     .unext
        mov     byte [si], '_'
.unext: inc     si
        jmp     .under
.names: mov     si, jm
        mov     bx, ent
        mov     cx, 8
.name:  mov     al, [bx]
        cmp     al, ' '
        je      .ext
        cmp     si, dx                  ; ours is longer
        jae     .out
        cmp     al, [si]
        jne     .out
        inc     si
        inc     bx
        loop    .name
.ext:   mov     si, dx
        cmp     byte [si], '.'
        jne     .ext0
        inc     si
.ext0:  mov     bx, ent + 8
        mov     cx, 3
.ext1:  mov     al, [bx]
        cmp     al, ' '
        je      .yes
        cmp     al, [si]
        jne     .out
        inc     si
        inc     bx
        loop    .ext1
.yes:   cmp     al, al
.out:   pop     bx
        pop     cx
        pop     si
        ret

; Joliet's record SI: its name to the request's, little-endian, without
; ";1" and dots at the end
jcopy:  push    si
        les     di, [rqp]
        add     di, FSQ.name
        mov     bx, di
        mov     cl, [si + 32]
        shr     cl, 1
        xor     ch, ch
        add     si, 33
.char:  jcxz    .end
        mov     ah, [si]
        mov     al, [si + 1]
        add     si, 2
        dec     cx
        cmp     ax, ';'
        je      .end
        stosw
        jmp     .char
.end:   cmp     di, bx
        je      .zero
        cmp     word [es:di - 2], '.'
        jne     .zero
        dec     di
        dec     di
        jmp     .end
.zero:  xor     ax, ax
        stosw
        pop     si
        ret

%include "rockridge.inc"

; ---- the disc ------------------------------------------------------------

; The path of the call after the drive's root to path; dext and dsize the
; directory its last part is in, SI that part. Carry and AL on failure.
getdir: call    mount
        jc      walk.ret
        push    ds
        lds     si, [sdaptr]
        add     si, SDA_FN1 + ROOT
        push    cs
        pop     es
        mov     di, path
        mov     cx, 120
        rep     movsb
        pop     ds
; path (from mount's disc on) as getdir has it
walk:   mov     byte [path + 120], 0
        mov     bx, [drv]
        mov     ax, [bx + D.root]
        mov     [dext], ax
        mov     ax, [bx + D.root + 2]
        mov     [dext + 2], ax
        mov     ax, [bx + D.rsize]
        mov     [dsize], ax
        mov     ax, [bx + D.rsize + 2]
        mov     [dsize + 2], ax
        mov     si, path
.part:  cmp     byte [si], '\'
        jne     .name
        inc     si
        jmp     .part
.name:  mov     di, si
.scan:  mov     al, [di]
        or      al, al
        jz      .last
        inc     di
        cmp     al, '\'
        jne     .scan
        call    tofcb                   ; a directory on the way
        push    si
        call    findpat
        pop     si
        jc      .nopath
        mov     al, 2
        test    byte [ent + E_ATTR], 0x10
        jz      .nopath
        mov     ax, [entext]
        mov     [dext], ax
        mov     ax, [entext + 2]
        mov     [dext + 2], ax
        mov     ax, [entlen]
        mov     [dsize], ax
        mov     ax, [entlen + 2]
        mov     [dsize + 2], ax
        jmp     .part
.nopath:                                ; (AL = 2, as MSCDEX: not 3)
        stc
        ret
.last:  clc
.ret:   ret

; The file the call names: ent. Carry and AL: 2 none, 5 a directory.
getfile:
        call    getdir
        jc      .ret
        mov     al, 2
        cmp     byte [si], 0
        stc
        je      .ret
        call    tofcb
        call    findpat
        jc      .ret
        mov     al, 5
        test    byte [ent + E_ATTR], 0x10
        jz      .ret
        stc
.ret:   ret

; The name part at SI (it ends with 0 or "\") to pat, as in an FCB ("*"
; fills its part with "?"); SI to its end
tofcb:  push    di
        push    cs
        pop     es
        mov     di, pat
        mov     cx, 11
        mov     al, ' '
        rep     stosb
        mov     di, pat
        mov     dx, pat + 8
.char:  lodsb
        or      al, al
        jz      .end
        cmp     al, '\'
        je      .end
        cmp     al, '.'
        je      .ext
        cmp     al, '*'
        je      .any
        cmp     di, dx
        jae     .char
        mov     [di], al
        inc     di
        jmp     .char
.any:   cmp     di, dx
        jae     .char
        mov     byte [di], '?'
        inc     di
        jmp     .any
.ext:   mov     di, pat + 8
        mov     dx, pat + 11
        jmp     .char
.end:   dec     si
        pop     di
        ret

; ZF if the entry's name matches pat ("?" any character)
match:  push    si
        push    di
        push    cx
        mov     si, pat
        mov     di, ent
        mov     cx, 11
.char:  lodsb
        cmp     al, '?'
        je      .next
        cmp     al, [di]
        jne     .ret
.next:  inc     di
        loop    .char
        cmp     al, al
.ret:   pop     cx
        pop     di
        pop     si
        ret

; ZF if dext is the root
isroot: mov     bx, [drv]
        mov     ax, [dext]
        cmp     ax, [bx + D.root]
        jne     .ret
        mov     ax, [dext + 2]
        cmp     ax, [bx + D.root + 2]
.ret:   ret

; ent = the first entry of dext from the start named pat: carry and AL = 2
; if none
findpat:
        xor     ax, ax
        mov     [doff], ax
        mov     [doff + 2], ax
.next:  call    nextent
        jc      .none
        call    match
        jne     .next
        ret
.none:  cmp     al, 0x12
        jne     .err
        mov     al, 2
.err:   stc
        ret

; ent = the entry at doff in dext, doff behind it; carry and AL = 12h at
; the end, or an error
nextent:
        mov     ax, [doff]
        mov     dx, [doff + 2]
        cmp     dx, [dsize + 2]
        jb      .in
        ja      .end
        cmp     ax, [dsize]
        jae     .end
.in:    mov     bx, ax
        and     bx, 2047
        call    sector
        add     ax, [dext]
        adc     dx, [dext + 2]
        push    bx
        call    readsec
        pop     bx
        jc      .ret
        lea     si, [buf + bx]
        mov     al, [si]
        or      al, al
        jz      .skip                   ; none further in this sector
        xor     ah, ah
        add     [doff], ax
        adc     word [doff + 2], 0
        call    record
        jc      nextent
        ret
.skip:  add     word [doff], 2048
        adc     word [doff + 2], 0
        and     word [doff], 0xF800
        jmp     nextent
.end:   mov     al, 0x12
        stc
.ret:   ret

; The directory record at SI to ent: its name in 8.3, read-only, a
; directory, hidden, its time; carry to leave it out ("." and ".." in the
; root)
record: mov     ax, [si + 2]
        mov     [entext], ax
        mov     ax, [si + 4]
        mov     [entext + 2], ax
        mov     ax, [si + 10]
        mov     [entlen], ax
        mov     ax, [si + 12]
        mov     [entlen + 2], ax
        push    cs
        pop     es
        mov     di, ent
        mov     cx, 11
        mov     al, ' '
        rep     stosb
        xor     al, al
        mov     cx, 21
        rep     stosb
        mov     cl, [si + 32]
        lea     bx, [si + 33]
        cmp     cl, 1
        jne     .name
        mov     al, [bx]
        cmp     al, 1
        ja      .name
        push    ax
        call    isroot
        pop     ax
        stc
        je      .ret
        mov     byte [ent], '.'
        or      al, al
        jz      .attr
        mov     byte [ent + 1], '.'
        jmp     short .attr
.name:  mov     di, ent
        mov     dx, ent + 8
.char:  or      cl, cl
        jz      .attr
        mov     al, [bx]
        inc     bx
        dec     cl
        cmp     al, ';'
        je      .attr
        cmp     al, '.'
        jne     .upper
        mov     di, ent + 8
        mov     dx, ent + 11
        jmp     .char
.upper: cmp     al, 'a'
        jb      .put
        cmp     al, 'z'
        ja      .put
        sub     al, 'a' - 'A'
.put:   cmp     di, dx
        jae     .char
        mov     [di], al
        inc     di
        jmp     .char
.attr:  mov     di, [drv]
        mov     al, [si + 25]
        cmp     byte [di + D.hs], 0
        je      .flags
        mov     al, [si + 24]           ; High Sierra's
.flags:
        mov     ah, 0x01                ; read-only
        test    al, 2
        jz      .file
        mov     ah, 0x10
.file:  test    al, 1
        jz      .shown
        or      ah, 0x02
.shown: mov     [ent + E_ATTR], ah
        mov     ax, [entlen]            ; a directory's too, as MSCDEX
        mov     [ent + E_SIZE], ax
        mov     ax, [entlen + 2]
        mov     [ent + E_SIZE + 2], ax
        mov     ax, [entext]
        mov     [ent + E_CLUS], ax
        mov     al, [si + 18]           ; years since 1900
        sub     al, 80
        jnb     .year
        xor     al, al
.year:  xor     ah, ah
        mov     cl, 9
        shl     ax, cl
        mov     dx, ax
        mov     al, [si + 19]
        xor     ah, ah
        mov     cl, 5
        shl     ax, cl
        or      dx, ax
        mov     al, [si + 20]
        xor     ah, ah
        or      dx, ax
        mov     [ent + E_DATE], dx
        mov     al, [si + 21]           ; hour, minute, second
        xor     ah, ah
        mov     cl, 11
        shl     ax, cl
        mov     dx, ax
        mov     al, [si + 22]
        xor     ah, ah
        mov     cl, 5
        shl     ax, cl
        or      dx, ax
        mov     al, [si + 23]
        shr     al, 1
        xor     ah, ah
        or      dx, ax
        mov     [ent + E_TIME], dx
        clc
.ret:   ret

; DX:AX = DX:AX / 2048
sector: push    cx
        mov     cx, 11
.shift: shr     dx, 1
        rcr     ax, 1
        loop    .shift
        pop     cx
        ret

; ES:DI with DI below 16
small:  push    ax
        push    cx
        mov     ax, di
        mov     cl, 4
        shr     ax, cl
        mov     cx, es
        add     cx, ax
        mov     es, cx
        and     di, 15
        pop     cx
        pop     ax
        ret

; drv's disc read, again after a change: its primary volume descriptor.
; Carry and AL on failure.
mount:  mov     byte [req], 26          ; IOCTL input 9: changed?
        mov     byte [req + 2], 3
        mov     word [ctl], 9
        mov     word [req + 14], ctl
        mov     [req + 16], cs
        mov     word [req + 18], 2
        call    driver
        jc      .ret
        mov     bx, [drv]
        cmp     byte [ctl + 1], 1
        jne     .new
        cmp     byte [bx + D.valid], 0
        jne     .ret                    ; (CMP: no carry when above)
.new:   mov     byte [bx + D.valid], 0
        mov     word [bufdrv], 0
        mov     word [jbufdrv], 0
        xor     ax, ax
        mov     [bx + D.jroot], ax
        mov     [bx + D.jroot + 2], ax
        mov     [bx + D.rr], al
        mov     ax, 16
        xor     dx, dx
.desc:  call    readsec
        jc      .ret
        mov     bx, [drv]
        mov     byte [bx + D.hs], 0
        mov     si, buf                 ; ISO 9660: the type, "CD001"
        cmp     word [buf + 1], 'CD'
        jne     .hsg
        cmp     word [buf + 3], '00'
        jne     .hsg
        cmp     byte [buf + 5], '1'
        je      .type
.hsg:   cmp     word [buf + 9], 'CD'    ; High Sierra: 8 bytes, the type,
        jne     .bad                    ; "CDROM"
        cmp     word [buf + 11], 'RO'
        jne     .bad
        cmp     byte [buf + 13], 'M'
        jne     .bad
        mov     byte [bx + D.hs], 1
        mov     si, buf + 8
.type:  cmp     byte [si], 1
        je      .pvd
        cmp     byte [si], 2
        je      .svd
        cmp     byte [si], 0xFF
        je      .last
.more:  inc     ax
        cmp     ax, 32
        jb      .desc
.last:  mov     bx, [drv]
        cmp     byte [bx + D.valid], 0
        jne     .rr
.bad:   mov     al, 0x1F                ; neither: general failure
        stc
        ret
.rr:    call    rrcheck
        clc
        ret
.svd:   cmp     byte [bx + D.hs], 0     ; Joliet's: "%/" and @, C or E
        jne     .more
        cmp     word [buf + 88], '%/'
        jne     .more
        mov     cl, [buf + 90]
        cmp     cl, '@'
        je      .joliet
        cmp     cl, 'C'
        je      .joliet
        cmp     cl, 'E'
        jne     .more
.joliet:
        mov     cx, [buf + 156 + 2]     ; its root's record, as the
        mov     [bx + D.jroot], cx      ; primary's
        mov     cx, [buf + 156 + 4]
        mov     [bx + D.jroot + 2], cx
        mov     cx, [buf + 156 + 10]
        mov     [bx + D.jrsize], cx
        mov     cx, [buf + 156 + 12]
        mov     [bx + D.jrsize + 2], cx
        jmp     .more
.pvd:   mov     dx, 156                 ; the root's record; the rest 8
        xor     cx, cx                  ; bytes on in High Sierra
        cmp     byte [bx + D.hs], 0
        je      .iso
        mov     dx, 180
        mov     cl, 8
.iso:   mov     si, dx
        add     si, buf + 2
        lea     di, [bx + D.root]
        push    cs
        pop     es
        movsw
        movsw
        mov     si, dx
        add     si, buf + 10
        movsw
        movsw
        mov     si, buf + 80
        add     si, cx
        movsw
        movsw
        mov     si, buf + 40
        add     si, cx
        mov     cx, 11
        rep     movsb
        mov     byte [bx + D.valid], 1
        xor     dx, dx                  ; and on, for Joliet's
        jmp     .more
.ret:   ret

; Sector DX:AX of drv to buf, if not there already. Carry and AL on
; failure; keeps DX:AX.
readsec:
        mov     bx, [drv]
        cmp     bx, [bufdrv]
        jne     .read
        cmp     ax, [bufsec]
        jne     .read
        cmp     dx, [bufsec + 2]
        jne     .read
        ret                             ; (CMP: no carry when equal)
.read:  mov     word [bufdrv], 0
        push    cx
        push    di
        push    es
        push    cs
        pop     es
        mov     di, buf
        mov     cx, 1
        call    readto
        pop     es
        pop     di
        pop     cx
        jc      .ret
        mov     [bufsec], ax
        mov     [bufsec + 2], dx
        mov     bx, [drv]
        mov     [bufdrv], bx
.ret:   ret

; Sector DX:AX of drv to jbuf, as readsec to buf
readj:  mov     bx, [drv]
        cmp     bx, [jbufdrv]
        jne     .read
        cmp     ax, [jbufsec]
        jne     .read
        cmp     dx, [jbufsec + 2]
        jne     .read
        ret
.read:  mov     word [jbufdrv], 0
        push    cx
        push    di
        push    es
        push    cs
        pop     es
        mov     di, jbuf
        mov     cx, 1
        call    readto
        pop     es
        pop     di
        pop     cx
        jc      .ret
        mov     [jbufsec], ax
        mov     [jbufsec + 2], dx
        mov     bx, [drv]
        mov     [jbufdrv], bx
.ret:   ret

; CX sectors from DX:AX of drv to ES:DI: READ LONG. Carry and AL on
; failure; keeps the rest.
readto: mov     byte [req], 27
        mov     byte [req + 2], 128
        mov     byte [req + 13], 0      ; sector numbers
        mov     [req + 14], di
        mov     [req + 16], es
        mov     [req + 18], cx
        mov     [req + 20], ax
        mov     [req + 22], dx
        mov     word [req + 24], 0      ; cooked, not interleaved
        mov     byte [req + 26], 0

; The request in req to drv's unit: carry and AL (the error as INT 24h has
; it plus 13h, an extended one: 15h not ready) on failure; keeps the rest.
driver: push    ax
        push    bx
        push    dx
        push    es
        push    si
        mov     word [req + 3], 0
        mov     si, [drv]
        mov     al, [si + D.unit]
        mov     [req + 1], al
        push    cs
        pop     es
        mov     bx, req
        call    far [si + D.strat]
        mov     si, [cs:drv]
        call    far [si + D.intr]
        pop     si
        pop     es
        pop     dx
        pop     bx
        pop     ax
        test    byte [req + 4], 0x80
        jz      .ret
        mov     al, [req + 3]
        add     al, 0x13
        stc
.ret:   ret

; ---- not kept: the start (the buffers come here) -------------------------

init:   mov     al, [es:si]
        inc     si
        cmp     al, ' '
        je      init
        cmp     al, 9
        je      init
        or      al, al
        jz      .args
        mov     dx, m_usage
        cmp     al, '/'
        jne     .fail
        mov     al, [es:si]
        inc     si
        and     al, 0xDF
        cmp     byte [es:si], ':'
        jne     .which
        inc     si
.which: cmp     al, 'D'
        je      .name
        cmp     al, 'L'
        je      .letter
.skip:  mov     al, [es:si]             ; MSCDEX's others: nothing
        cmp     al, ' '
        jbe     init
        cmp     al, '/'
        je      init
        inc     si
        jmp     .skip
.letter:
        mov     al, [es:si]
        inc     si
        and     al, 0xDF
        sub     al, 'A'
        cmp     al, 26
        jae     .fail
        mov     [want], al
        jmp     init
.name:  mov     dx, m_many
        mov     bx, [ndevs]
        cmp     bx, 4
        je      .fail
        mov     cl, 3
        shl     bx, cl
        add     bx, devnames
        mov     di, bx
        mov     dx, m_usage
.char:  mov     al, [es:si]
        cmp     al, ' '
        jbe     .named
        cmp     al, '/'
        je      .named
        inc     si
        lea     cx, [di + 8]
        cmp     bx, cx
        je      .char
        cmp     al, 'a'
        jb      .put
        cmp     al, 'z'
        ja      .put
        sub     al, 'a' - 'A'
.put:   mov     [bx], al
        inc     bx
        jmp     .char
.named: cmp     bx, di
        je      .fail
        inc     word [ndevs]
        jmp     init

.args:  cmp     word [ndevs], 0      ; none named: ATAPI.KMD's, IMGCD.KMD's
        jne     .named_some
        mov     si, ldcdex
        mov     di, devnames
        push    ds
        pop     es
        mov     cx, 8
        rep     movsw
        mov     byte [ndevs], 2
        inc     byte [auto]             ; those of them that are there
.named_some:
        push    ds
        mov     ax, 0x5D06              ; where DOS keeps a call's state
        int     0x21
        mov     ax, ds
        pop     ds
        mov     [sdaptr], si
        mov     [sdaptr + 2], ax
        mov     ah, 0x52                ; the drives, the devices
        int     0x21
        mov     ax, [es:bx + 0x16]
        mov     [cdsoff], ax
        mov     ax, [es:bx + 0x18]
        mov     [cdsseg], ax
        mov     al, [es:bx + 0x21]
        mov     [lastdrv], al
        add     bx, 0x22
        mov     [nul], bx
        mov     [nul + 2], es
        mov     dx, m_nocds
        cmp     word [cdsseg], 0
        je      .fail
        cmp     word [cdsseg], 0xFFFF
        je      .fail
        mov     si, drives
        mov     bl, [want]              ; the first letter to try
        cmp     bl, 0xFF
        jne     .device
        mov     bl, 0

.device:                                ; each /D: in turn: its device
        mov     al, [devi]
        mov     ah, 8
        mul     ah
        add     ax, devnames
        mov     [thisname], ax
        les     di, [nul]
        mov     dx, m_nodev
.dev:   test    byte [es:di + 5], 0x80
        jz      .next
        push    si
        push    di
        lea     di, [di + 10]
        mov     si, [thisname]
        mov     cx, 4
        repe    cmpsw
        pop     di
        pop     si
        je      .dev_found
.next:  les     di, [es:di]
        cmp     di, 0xFFFF
        jne     .dev
        cmp     byte [auto], 0
        jne     .next_dev
        jmp     .fail
.dev_found:
        mov     [thisdev], di
        mov     [thisdev + 2], es
        mov     cl, [es:di + 21]        ; its units
        mov     ch, 0
        or      cx, cx
        jnz     .units
        inc     cx
.units: mov     [units], cx
        mov     byte [unit], 0
.unit:  mov     dx, m_noletter          ; a free letter: its CDS unused
        cmp     word [ndrv], MAXD
        je      .fail
        cmp     bl, [lastdrv]
        jae     .fail
        mov     es, [cdsseg]
        mov     al, 88
        mul     bl
        add     ax, [cdsoff]
        mov     di, ax
        test    word [es:di + 67], 0xC000
        jz      .free
        cmp     byte [want], 0xFF
        jne     .fail                   ; the one asked for is taken
        inc     bl
        jmp     .unit
.free:  mov     [si + D.letter], bl
        mov     al, [unit]
        mov     [si + D.unit], al
        mov     al, [devi]
        mov     [si + D.devi], al
        mov     [si + D.cds], di
        mov     ax, [thisdev]
        mov     [si + D.dev], ax
        mov     [si + D.strat], ax
        mov     [si + D.intr], ax
        mov     ax, [thisdev + 2]
        mov     [si + D.dev + 2], ax
        mov     [si + D.strat + 2], ax
        mov     [si + D.intr + 2], ax
        push    es
        les     bx, [thisdev]
        mov     ax, [es:bx + 6]
        mov     [si + D.strat], ax
        mov     ax, [es:bx + 8]
        mov     [si + D.intr], ax
        cmp     byte [unit], 0
        jne     .later
        mov     al, [si + D.letter]     ; the device learns its first letter
        inc     ax
        mov     [es:bx + 20], al
.later: pop     es
        mov     bl, [si + D.letter]
        push    di
        xor     ax, ax
        mov     cx, 88 / 2
        rep     stosw
        pop     di
        mov     word [es:di], '\\'
        mov     al, bl
        add     al, 'A'
        mov     ah, '.'
        mov     [es:di + 2], ax
        mov     al, [ndrv]
        add     al, 'A'
        mov     word [es:di + 4], '\' | 'A' << 8
        mov     [es:di + 5], al
        mov     byte [es:di + 6], '.'
        mov     word [es:di + 67], 0xC080       ; a redirector's, in use
        mov     word [es:di + 73], 0xFFFF
        mov     word [es:di + 79], ROOT
        cmp     byte [want], 0xFF
        je      .next_unit
        inc     byte [want]
.next_unit:
        inc     bl
        add     si, D_size
        inc     word [ndrv]
        inc     byte [unit]
        mov     al, [unit]
        cmp     al, [units]
        jb      .unit
.next_dev:
        inc     byte [devi]
        mov     al, [devi]
        cmp     al, [ndevs]
        jb      .device
        cmp     word [ndrv], 0
        je      .fail

        mov     word [bufdrv], 0
        mov     ax, 0x352F
        int     0x21
        mov     [old2f], bx
        mov     [old2f + 2], es
        mov     dx, int2f
        mov     ax, 0x252F
        int     0x21
        mov     si, drives              ; "CDEX: D: is LDCDEX, unit 0"
.say:   mov     dx, m_ok
        call    say
        mov     dl, [si + D.letter]
        add     dl, 'A'
        mov     ah, 2
        int     0x21
        mov     dx, m_is
        call    say
        mov     al, [si + D.devi]
        mov     ah, 8
        mul     ah
        add     ax, devnames
        mov     bx, ax
        mov     cx, 8
.name1: mov     dl, [bx]
        cmp     dl, ' '
        je      .unitno
        mov     ah, 2
        int     0x21
        inc     bx
        loop    .name1
.unitno:
        mov     dx, m_unit
        call    say
        mov     dl, [si + D.unit]
        add     dl, '0'
        mov     ah, 2
        int     0x21
        mov     dx, m_crlf
        call    say
        add     si, D_size
        mov     al, [ndrv]
        mov     ah, D_size
        mul     ah
        add     ax, drives
        cmp     si, ax
        jb      .say
        mov     ax, kmd_end
        clc
        retf
.fail:  stc
        retf

say:    mov     ah, 9
        int     0x21
        ret

want:           db 0xFF
lastdrv:        db 0
cdsoff:         dw 0
units:          dw 0
unit:           db 0
ndevs:          dw 0
devi:           db 0
nul:            dd 0
thisname:       dw 0
thisdev:        dd 0
devnames:       times 4 * 8 db ' '
ldcdex:         db 'LDCDEX  LDIMAGE '
auto:           db 0
m_usage:        db 'CDEX: [/D:device ...] [/L:letter]', 0
m_many:         db 'CDEX: four devices at most', 0
m_nodev:        db 'CDEX: no such CD-ROM device', 0
m_nocds:        db 'CDEX: no drives yet; LOADMOD it in AUTOEXEC.BAT', 0
m_noletter:     db 'CDEX: no free drive letter (LASTDRIVE)', 0
m_ok:           db 'CDEX: $'
m_is:           db ': is $'
m_unit:         db ', unit $'
m_crlf:         db 13, 10, '$'
init_end:

buf             equ init                ; a sector over the start
path            equ buf + 2048
jbuf            equ path + 128          ; one of Joliet's
jm              equ jbuf + 2048         ; a name of it, for jsame; Rock
stacktop        equ jm + 256 + 512      ; Ridge's, for rrname
kmd_end         equ stacktop


