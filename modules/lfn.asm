; SPDX-License-Identifier: GPL-3.0-only
; LFN.KMD: long file names on FAT drives, the calls of Windows 95 for DOS
; programs (INT 21h AH=71h). A kernel module (docs/MODULES.md):
;
;   MODULE=C:\DOS\LFN.KMD       (CONFIG.SYS)  or  LOADMOD LFN
;
; A long name is kept as VFAT keeps it: entries of attribute 0Fh right
; before the file's own (its short name), 13 characters of Unicode each,
; last part first, each with the short name's checksum. Programs that know
; nothing of them see the short names (PROGRA~1), as under Windows 95.
;
; The kernel hands AH=71h over to us (kernel/int21.asm, fn_lfn), inside
; INT 21h on its stack, and lets us use some of its routines and data
; (INT 2Fh AX=4C44h BX=7, the table in kernel/parts.asm). A long path is
; turned into the short one, which the kernel's own handler of the old call
; then gets (AH=6Ch for 716Ch and so on); a new long name is written around
; the entry the kernel made, which the kernel leaves room for ([lfnslots]).
; Searching (714Eh) is done here, through the kernel's dir_next.
;
; On a drive of a redirector the module that serves it is asked for the
; names (INT 2Fh AX=KM_FS, utils/kmd.inc: CDEX.KMD for a CD's Joliet
; names), and such a drive is read-only; a drive whose module does not
; answer gets the old calls with the path as given. Names are of code page
; 437; a character it has not is shown as 04h (a diamond, as the box with a
; question mark of Linux and Windows), and written back as U+2666 (one).
        cpu     8086
        org     0

%include "kmd.inc"

        kmd     'LFN', init, exit, 0

; the caller's registers on the kernel's stack, struc R of kernel/defs.inc
R_AX            equ 0
R_BX            equ 2
R_CX            equ 4
R_DX            equ 6
R_SI            equ 8
R_DI            equ 10
R_DS            equ 14
R_ES            equ 16
R_FL            equ 22

CDS_ROOTOFS     equ 0x4F                ; struc CDS: where its root ends

E_FUNC          equ 1
E_NOFILE        equ 2
E_NOPATH        equ 3
E_ACCESS        equ 5
E_HANDLE        equ 6
E_DEVICE        equ 17
E_NOMORE        equ 18
E_NETDENY       equ 0x41

RF_NEW          equ 1                   ; resolve: the last part may be missing
RF_WILD         equ 2                   ; and may have wildcards

MAXH            equ 8                   ; searches at a time (714Eh)
PATLEN          equ 80                  ; their pattern, at most

struc FH                                ; a search
.age:   resw 1                          ; 0: free
.drv:   resb 1                          ; the drive (0 = A:)
.allow: resb 1                          ; CL: attributes it may have,
.need:  resb 1                          ; CH: those it must have
.fs:    resb 1                          ; on a drive of a module (FS_)
.dir:   resb 8                          ; the directory's cluster, 0 = root
.next:  resb 8                          ; and the entry to go on from (a
                                        ; module's: its .dir and .cur)
.pat:   resb PATLEN
endstruc

; call the kernel's routine LX.%1 (with DS = its data; all registers pass
; both ways but DS, which is ours again after it)
%macro K 1
        call    kc
        dw      LX.%1
%endmacro
; %1 = the offset of the kernel's variable LX.%2 (in SS)
%macro KV 2
        mov     %1, [lx + LX.%2]
%endmacro

; ---- the kernel ------------------------------------------------------------

kcs:    dw      0                       ; the kernel's code (moves to the HMA)
kds:    dw      0                       ; and data
kc_to:  dd      0                       ; the routine called
kc_ret: dw      0
kupc:   dd      0                       ; its upcase, far
savsp:  dw      0                       ; SP in our handler, for err
usr_dx: dw      0                       ; the caller's, which we change for
usr_si: dw      0                       ; the calls of the kernel
usr_di: dw      0
usr_ds: dw      0
usr_es: dw      0
age:    dw      0                       ; searches: the last one's
lx:     times   LX_size db 0

kc:     pop     word [kc_ret]
        push    bx
        mov     bx, [kc_ret]
        mov     bx, [bx]
        mov     bx, [lx + bx]
        mov     [kc_to], bx
        pop     bx
        add     word [kc_ret], 2
kgo:    mov     ds, [cs:kds]
        push    cs
        call    .far                    ; a far call: back through kretf
        push    cs                      ; (keeps the flags)
        pop     ds
        jmp     [kc_ret]
.far:   push    word [cs:lx + LX.retf]
        jmp     far [cs:kc_to]

; Call INT 21h's own handler of AH, with AL and the other registers from the
; frame, as the kernel's dispatcher does. Then the caller's pointers go back
; into the frame; a failure (the kernel set AX and carry there) ends the call.
kfunc:  mov     [bp + R_AX], ax
        and     byte [bp + R_FL], 0xFE
        mov     bl, ah
        xor     bh, bh
        shl     bx, 1
        add     bx, [lx + LX.functions]
        mov     es, [kcs]
        mov     bx, [es:bx]
        mov     [kc_to], bx
        mov     es, [bp + R_DS]
        mov     bx, [bp + R_BX]
        mov     cx, [bp + R_CX]
        mov     dx, [bp + R_DX]
        mov     si, [bp + R_SI]
        mov     di, [bp + R_DI]
        mov     ds, [cs:kds]
        push    cs
        call    kgo.far
        push    cs
        pop     ds
        call    restore
        test    byte [bp + R_FL], 1
        jnz     unwind
        ret

; The caller's DS:DX, ES:DI and so on back into the frame
restore:
        mov     ax, [usr_dx]
        mov     [bp + R_DX], ax
        mov     ax, [usr_si]
        mov     [bp + R_SI], ax
        mov     ax, [usr_di]
        mov     [bp + R_DI], ax
        mov     ax, [usr_ds]
        mov     [bp + R_DS], ax
        mov     ax, [usr_es]
        mov     [bp + R_ES], ax
        ret

; Our buffers for the kernel: AX in DS:DX, DS:SI or ES:DI of the frame
setdx:  mov     [bp + R_DX], ax
        mov     [bp + R_DS], cs
        ret
setsi:  mov     [bp + R_SI], ax
        mov     [bp + R_DS], cs
        ret
setdi:  mov     [bp + R_DI], ax
        mov     [bp + R_ES], cs
        ret

; ---- INT 21h AH=71h --------------------------------------------------------

; The kernel calls this far: DS = SS = its data, BP = the frame
lfn21:  mov     bx, sp
        mov     bx, [ss:bx + 2]         ; the kernel's code segment
        mov     ax, ds
        push    cs
        pop     ds
        mov     [kds], ax
        mov     [kcs], bx
        mov     [kupc + 2], bx
        mov     [kc_to + 2], bx
        mov     ax, [lx + LX.upcase]
        mov     [kupc], ax
        mov     [savsp], sp
        xor     ax, ax
        mov     [nodir], ax             ; and skipself
        mov     [d_all], ax             ; and fixcase
        mov     [r_fs], ax              ; and d_fs
        mov     ax, [bp + R_DX]
        mov     [usr_dx], ax
        mov     ax, [bp + R_SI]
        mov     [usr_si], ax
        mov     ax, [bp + R_DI]
        mov     [usr_di], ax
        mov     ax, [bp + R_DS]
        mov     [usr_ds], ax
        mov     ax, [bp + R_ES]
        mov     [usr_es], ax
        mov     al, [bp + R_AX]
        mov     bx, ftab
.find:  cmp     [bx], al
        je      .go
        add     bx, 3
        cmp     bx, ftab_end
        jb      .find
        call    nosup
        jmp     short done
.go:    and     byte [bp + R_FL], 0xFE  ; success unless we say otherwise
        call    [bx + 1]
done:   KV      bx, lfnslots
        mov     byte [ss:bx], 0
        mov     ds, [kds]
        retf

; End the call with error AX, from anywhere in it
err:    mov     sp, [savsp]
        push    ax
        call    restore
        pop     ax
        K       fail
        jmp     done
; End it after the kernel said why
unwind: mov     sp, [savsp]
        jmp     done

; AX = 7100h and carry, as without long names
nosup:  mov     word [bp + R_AX], 0x7100
        or      byte [bp + R_FL], 1
        ret

ftab:   db      0x39
        dw      f39
        db      0x3A
        dw      f3a
        db      0x3B
        dw      f3b
        db      0x41
        dw      f41
        db      0x43
        dw      f43
        db      0x47
        dw      f47
        db      0x4E
        dw      f4e
        db      0x4F
        dw      f4f
        db      0x56
        dw      f56
        db      0x60
        dw      f60
        db      0x6C
        dw      f6c
        db      0xA0
        dw      fa0
        db      0xA1
        dw      fa1
        db      0xA6
        dw      fa6
        db      0xA7
        dw      fa7
        db      0xA8
        dw      fa8
        db      0xA9
        dw      f6c
ftab_end:

; ---- paths -----------------------------------------------------------------

; Resolve the long path at ES:SI to short ones, AL = RF_ flags. Fails (err)
; unless all its directories exist, and its last part too without RF_NEW.
; Then [r_net]: a redirector's drive, nothing else done ([r_fs]: one whose
; module answers for its names, done as ours). Otherwise spath =
; the directory that holds the last part, short ("C:\PROGRA~1"); [r_last] =
; that part, long, in lp; [r_found]: it exists, its entry in ent, full = its
; short path, r_idx = its place in directory r_dir (r_dpb), its long name's
; r_n entries from r_run. A path that ends in a directory without naming it
; ("C:\", "..") has r_idx = -1, full = spath = it.
resolve:
        mov     [r_flags], al
        mov     byte [r_net], 0
        mov     byte [r_fs], 0
        mov     byte [r_found], 0
        mov     di, lp
        mov     cx, 261
.copy:  mov     al, [es:si]
        inc     si
        cmp     al, '/'
        jne     .put
        mov     al, '\'
.put:   mov     [di], al
        inc     di
        or      al, al
        jz      .copied
        loop    .copy
.nopath:
        mov     ax, E_NOPATH
        jmp     err
.copied:
        mov     si, lp
        mov     ax, E_NOFILE
        cmp     byte [si], 0
        je      .err
        KV      bx, curdrive
        mov     al, [ss:bx]
        cmp     byte [si + 1], ':'
        jne     .drive
        mov     al, [si]
        call    upper
        sub     al, 'A'
        add     si, 2
.drive: cmp     word [si], '\\'         ; a network's (UNC): not here
        je      .nopath
        add     al, 'A'
        mov     ah, ':'
        mov     [spath], ax
        mov     word [spath + 2], '\'
        push    si
        push    cs
        pop     es
        mov     si, spath
        K       canon                   ; is there such a drive?
        pop     si
        jc      .err
        KV      bx, netdrv
        cmp     byte [ss:bx], 0
        je      .local
        mov     al, [spath]             ; a module's, which knows its
        sub     al, 'A'                 ; names: as ours
        call    fsprobe
        jnc     .local
        inc     byte [r_net]
        ret
.err:   jmp     err
.local: mov     di, spath + 3
        cmp     byte [si], '\'
        je      .abs
        mov     al, [spath]             ; relative: from its current directory
        sub     al, 'A'
        K       cdsptr
        add     bx, [ss:bx + CDS_ROOTOFS]
        cmp     byte [ss:bx], '\'
        jne     .cur
        inc     bx
.cur:   mov     al, [ss:bx]
        inc     bx
        mov     [di], al
        inc     di
        or      al, al
        jnz     .cur
        dec     di
.abs:   mov     [spend], di

.next:  cmp     byte [si], '\'
        jne     .part
        inc     si
        jmp     .next
.part:  cmp     byte [si], 0
        je      .dir
        mov     [r_last], si
        mov     di, si
.end:   mov     al, [di]
        or      al, al
        jz      .ended
        cmp     al, '\'
        je      .ended
        inc     di
        jmp     .end
.ended: mov     byte [di], 0
        mov     [r_after], di           ; the last part? Only \ after it
        mov     byte [r_islast], 1
        or      al, al
        jz      .dots
.more:  inc     di
        cmp     byte [di], '\'
        je      .more
        cmp     byte [di], 0
        je      .dots
        mov     byte [r_islast], 0
.dots:  cmp     word [si], '.'          ; "."
        je      .skip
        cmp     word [si], '..'
        jne     .name
        cmp     byte [si + 2], 0
        jne     .name
        mov     di, [spend]             ; "..": up one
        cmp     di, spath + 3
        jbe     .nopath
.up:    dec     di
        cmp     byte [di], '\'
        jne     .up
        cmp     di, spath + 2
        jne     .cut
        inc     di
.cut:   mov     byte [di], 0
        mov     [spend], di
.skip:  cmp     byte [r_islast], 0
        jne     .dir
        mov     si, [r_after]
        inc     si
        jmp     .next

.name:  call    checkname               ; AL: wildcards in it
        mov     ah, [r_islast]
        or      al, al
        jz      .look
        or      ah, ah                  ; only in the last part, if allowed
        jz      .nopath
        test    byte [r_flags], RF_WILD
        jz      .nofile
        call    dopen                   ; its directory must be there
        jc      .err
        jmp     short .missing
.look:  call    find
        jnc     .found
        cmp     byte [r_islast], 0
        je      .nopath
        test    byte [r_flags], RF_NEW
        jz      .nofile
.missing:
        mov     ax, [d_dir]
        mov     [r_dir], ax
        mov     ax, [d_dpb]
        mov     [r_dpb], ax
        ret
.nofile:
        mov     ax, E_NOFILE
        jmp     err
.found: cmp     byte [r_islast], 0
        jne     .last
        test    byte [ent + 11], 0x10
        jz      .nopath
        mov     si, ent
        call    sfntext
        mov     si, s83
        call    spadd
        mov     si, [r_after]
        inc     si
        jmp     .next
.last:  mov     ax, [d_dir]
        mov     [r_dir], ax
        mov     ax, [d_dpb]
        mov     [r_dpb], ax
        mov     ax, [d_idx]
        mov     [r_idx], ax
        mov     ax, [d_run]
        mov     [r_run], ax
        mov     al, [d_n]
        mov     [r_n], al
        mov     byte [r_found], 1
        mov     si, ent
        jmp     mkfull
.dir:   mov     byte [r_found], 1       ; the directory itself
        mov     word [r_idx], -1
        mov     byte [r_n], 0
        mov     si, spath
        mov     di, full
        jmp     strcpy

; Check the part at SI (ends at [r_after]) for characters no name may
; have, and drop blanks and dots at its end. AL = 1 if it has wildcards.
checkname:
        push    si
        xor     ah, ah
.char:  lodsb
        or      al, al
        jz      .end
        cmp     al, 4                   ; one 437 has not (oem), as shown
        je      .char
        cmp     al, ' '
        jb      .bad
        cmp     al, '*'
        je      .wild
        cmp     al, '?'
        je      .wild
        push    di
        push    cx
        mov     di, badchars
        mov     cx, badchars_end - badchars
        push    cs
        pop     es
        repne   scasb
        pop     cx
        pop     di
        je      .bad
        jmp     .char
.wild:  mov     ah, 1
        jmp     .char
.end:   pop     si
        mov     al, ah
        or      al, al                  ; "*.": the dot means something
        jnz     .ret
        mov     di, [r_after]
.trim:  cmp     di, si
        je      .bad0
        mov     al, [di - 1]
        cmp     al, ' '
        je      .drop
        cmp     al, '.'
        jne     .done
.drop:  dec     di
        mov     byte [di], 0
        jmp     .trim
.done:  xor     al, al
.ret:   ret
.bad:   pop     si
.bad0:  mov     ax, E_NOPATH
        cmp     byte [r_islast], 0
        je      .err
        mov     al, E_NOFILE
.err:   jmp     err

; Add "\" and the name at SI to spath
spadd:  mov     di, [spend]
        cmp     byte [di - 1], '\'
        je      .copy
        mov     byte [di], '\'
        inc     di
.copy:  lodsb
        mov     [di], al
        inc     di
        cmp     di, spath + 116         ; as the kernel's PATHMAX allows
        jae     .long
        or      al, al
        jnz     .copy
        dec     di
        mov     [spend], di
        ret
.long:  mov     di, [spend]
        mov     byte [di], 0
        mov     ax, E_NOPATH
        jmp     err

; full = spath, "\" and the short name of the 11 bytes at SI
mkfull: call    sfntext
        mov     si, spath
        mov     di, full
        call    strcpy
        dec     di
        cmp     byte [di - 1], '\'
        je      .name
        mov     byte [di], '\'
        inc     di
.name:  mov     si, s83
strcpy: lodsb                           ; DS:SI to DS:DI, with the 0
        mov     [di], al
        inc     di
        or      al, al
        jnz     strcpy
        ret

; s83 = the 11 bytes at SI as "NAME.EXT"
sfntext:
        push    di
        mov     di, s83
        mov     cx, 8
        mov     al, [si]
        cmp     al, 5                   ; E5h as the first character
        jne     .name
        mov     al, 0xE5
        jmp     short .first
.name:  lodsb
.first: cmp     al, ' '
        je      .skip
        mov     [di], al
        inc     di
.skip:  loop    .name
        cmp     byte [si], ' '
        je      .end
        mov     byte [di], '.'
        inc     di
        mov     cl, 3
.ext:   lodsb
        cmp     al, ' '
        je      .eskip
        mov     [di], al
        inc     di
.eskip: loop    .ext
.end:   mov     byte [di], 0
        pop     di
        ret

; Find the part at SI in directory spath: carry if it is not there, else
; ent, d_idx and the others. Fails (err) if spath cannot be read.
find:   call    dopen
        jc      .err
.next:  call    dnext
        jc      .end
        call    dmatch
        jne     .next
        clc
        ret
.end:   cmp     ax, E_NOMORE
        stc
        je      .ret
.err:   jmp     err
.ret:   ret

; Does the part at SI name the entry dnext found? ZF if so
dmatch: cmp     byte [d_n], 0
        je      .short
        mov     di, lname
        call    strieq
        je      .ret
.short: push    si
        mov     si, ent
        call    sfntext
        pop     si
        mov     di, s83
        call    strieq
.ret:   ret

; DS:SI = DS:DI, upper and lower case alike? ZF if so. Keeps SI, DI
strieq: push    si
        push    di
.next:  mov     al, [si]
        call    upper
        mov     ah, al
        mov     al, [di]
        call    upper
        cmp     al, ah
        jne     .out
        inc     si
        inc     di
        or      al, al
        jnz     .next
.out:   pop     di
        pop     si
        ret

; AL in upper case, code page 437 as the kernel has it. Keeps all else
upper:  cmp     al, 'a'
        jb      .ret
        cmp     al, 'z'
        jbe     .low
        cmp     al, 0x80
        jb      .ret
        call    far [kupc]
.ret:   ret
.low:   sub     al, 'a' - 'A'
        ret

; ---- directories -----------------------------------------------------------

; Open directory spath for dnext: d_dir, d_dpb (on a module's drive
; d_fsdir). Carry and AX on failure. Keeps SI.
dopen:  cmp     byte [r_fs], 0
        jne     fsopen
        mov     byte [d_fs], 0
        push    si
        mov     di, [spend]
        push    di
        cmp     byte [di - 1], '\'
        je      .star
        mov     byte [di], '\'
        inc     di
.star:  mov     word [di], '*'
        push    cs
        pop     es
        mov     si, spath
        K       canon
        pop     di
        mov     byte [di], 0
        jc      .out
        K       walk
        jc      .out
        KV      bx, dirclus
        mov     ax, [ss:bx]
        mov     [d_dir], ax
        KV      bx, dpb
        mov     ax, [ss:bx]
        mov     [d_dpb], ax
.out:   pop     si
        ret

; Open directory AX of drive [d_dpb] at entry CX. Keeps SI.
dirat:  mov     byte [d_fs], 0
        push    cx
        KV      bx, dpb
        mov     dx, [d_dpb]
        mov     [ss:bx], dx
        K       dir_open
        pop     cx
        KV      bx, dircount
        mov     [ss:bx], cx
        ret

; The next file or directory of the one open: its entry to ent, its place
; to d_idx, its long name to lname with d_n = its entries from d_run (d_n =
; 0: it has none). Carry and AX at the end (E_NOMORE) or on failure.
; Keeps SI.
dnext:  cmp     byte [d_fs], 0
        jne     fsnext
        push    si
        mov     byte [d_n], 0
.next:  K       dir_next
        jc      .out
        KV      bx, dircount
        mov     ax, [ss:bx]
        dec     ax
        mov     [d_cur], ax
        mov     al, [es:di]
        or      al, al
        jnz     .used
        cmp     [d_all], al             ; the end, unless attach looks
        je      .end                    ; behind it
        jmp     .reset
.used:  cmp     al, 0xE5
        je      .reset
        cmp     byte [es:di + 11], 0x0F
        jne     .short
        test    al, 0x40                ; the last part, first on the disk
        jz      .part
        and     al, 0x1F
        jz      .reset
        cmp     al, 20
        ja      .reset
        mov     [d_n], al
        mov     [d_seq], al
        mov     ah, [es:di + 13]
        mov     [d_sum], ah
        mov     dx, [d_cur]
        mov     [d_run], dx
        mov     ah, 13                  ; it ends there, unless before
        mul     ah
        mov     bx, ax
        mov     byte [lname + bx], 0
        jmp     short .store
.part:  cmp     byte [d_n], 0
        je      .next
        cmp     al, [d_seq]
        jne     .reset
        mov     ah, [es:di + 13]
        cmp     ah, [d_sum]
        jne     .reset
.store: mov     al, [d_seq]             ; 13 characters to lname
        dec     al
        mov     [d_seq], al
        mov     ah, 13
        mul     ah
        mov     bx, ax
        mov     si, lfnofs
        mov     cx, 13
.char:  lodsb
        cbw
        push    bx
        mov     bx, ax
        mov     ax, [es:di + bx]
        pop     bx
        call    oem
        mov     [lname + bx], al
        inc     bx
        loop    .char
        jmp     .next
.reset: mov     byte [d_n], 0
        jmp     .next
.short: test    byte [es:di + 11], 8    ; a volume label
        jnz     .reset
        push    ds                      ; the entry
        push    es
        pop     ds
        pop     es
        mov     si, di
        mov     di, ent
        mov     cx, 16
        rep     movsw
        push    es
        pop     ds
        mov     ax, [d_cur]
        mov     [d_idx], ax
        cmp     byte [d_n], 0
        je      .ok
        cmp     byte [d_seq], 0         ; all of it, for this one?
        jne     .none
        mov     si, ent
        call    csum
        cmp     al, [d_sum]
        je      .ok
.none:  mov     byte [d_n], 0
.ok:    clc
.out:   pop     si
        ret
.end:   mov     ax, E_NOMORE
        stc
        jmp     .out

; ---- a module's drive -------------------------------------------------------

; Does a module serve drive AL (0 = A:) with its names? Carry if not, else
; [r_fs] = 1
fsprobe:
        mov     [rq + FSQ.drive], al
        mov     byte [rq + FSQ.func], FS_PROBE
        call    fsask
        jc      .ret
        mov     byte [r_fs], 1
.ret:   ret

; Request rq to the module of its drive: carry and AX = the error if it
; fails (KM_FS if no module answers)
fsask:  push    cs
        pop     es
        mov     di, rq
        mov     word [rq + FSQ.err], 0
        mov     ax, KM_FS
        push    bp
        int     0x2F
        pop     bp
        push    cs
        pop     es
        or      ax, ax
        jnz     .none
        mov     ax, [rq + FSQ.err]
        neg     ax                      ; carry unless 0
        neg     ax
        ret
.none:  mov     ax, KM_FS
        stc
        ret

; dopen on a module's drive: d_fsdir, d_fscur at its start, d_fs
fsopen: push    si
        mov     al, [spath]
        sub     al, 'A'
        mov     [d_fsdrv], al
        mov     [rq + FSQ.drive], al
        mov     byte [rq + FSQ.func], FS_OPEN
        mov     word [rq + FSQ.path], spath
        mov     [rq + FSQ.path + 2], cs
        call    fsask
        jc      .out
        mov     si, rq + FSQ.dir
        mov     di, d_fsdir
        mov     cx, 4
        rep     movsw
        xor     ax, ax
        mov     cx, 4                   ; d_fscur
        rep     stosw
        mov     byte [d_fs], 1
.out:   pop     si
        ret

; dnext on a module's drive: its entry to ent, its long name to lname (d_n
; = 1 if it has one other than its short name), d_fscur behind it
fsnext: push    si
        mov     al, [d_fsdrv]
        mov     [rq + FSQ.drive], al
        mov     byte [rq + FSQ.func], FS_NEXT
        push    cs
        pop     es
        mov     si, d_fsdir             ; and d_fscur
        mov     di, rq + FSQ.dir        ; and .cur
        mov     cx, 8
        rep     movsw
        call    fsask
        jc      .out
        mov     si, rq + FSQ.cur
        mov     di, d_fscur
        mov     cx, 4
        rep     movsw
        mov     si, rq + FSQ.ent
        mov     di, ent
        mov     cx, 16
        rep     movsw
        mov     si, rq + FSQ.name
        mov     di, lname
        mov     cx, 255
.char:  lodsw
        or      ax, ax
        jz      .end
        call    oem
        mov     [di], al
        inc     di
        loop    .char
.end:   mov     byte [di], 0
        mov     byte [d_n], 0
        cmp     di, lname
        je      .ok
        mov     si, ent
        call    sfntext
        mov     si, lname               ; the same as the short one: none
        mov     di, s83
.cmp:   lodsb
        cmp     al, [di]
        jne     .long
        inc     di
        or      al, al
        jnz     .cmp
        jmp     short .ok
.long:  mov     byte [d_n], 1
.ok:    clc
.out:   pop     si
        ret

; Fails on a module's drive, which is read-only: 41h, as its redirector
; says for what would write (CDEX.KMD, MSCDEX)
rdonly: cmp     byte [r_fs], 0
        je      .ret
        mov     ax, E_NETDENY
        jmp     err
.ret:   ret

; Where an entry of a long name has its 13 characters
lfnofs: db      1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30

; The checksum of the short name at SI, in AL (each long entry has it)
csum:   push    cx
        push    si
        xor     al, al
        mov     cx, 11
.add:   ror     al, 1
        add     al, [si]
        inc     si
        loop    .add
        pop     si
        pop     cx
        ret

; Unicode AX to code page 437 in AL; 0 for the end (0 or FFFFh), "_" for
; what it has not
oem:    or      ah, ah
        jnz     .high
        cmp     al, 0x80
        jb      .ret
.high:  cmp     ax, 0xFFFF
        jne     .look
        xor     al, al
.ret:   ret
.look:  push    di
        push    cx
        push    es
        push    cs
        pop     es
        mov     di, u437
        mov     cx, 128
        repne   scasw
        mov     al, 4                   ; none: a diamond
        jne     .none
        mov     ax, di
        sub     ax, u437 + 2
        shr     ax, 1
        add     al, 0x80
.none:  pop     es
        pop     cx
        pop     di
        ret

; Code page 437 AL to Unicode AX. Keeps all else
uni:    xor     ah, ah
        cmp     al, 4                   ; what oem could not say: a diamond
        jne     .low
        mov     ax, 0x2666
.low:   cmp     al, 0x80
        jb      .ret
        push    bx
        mov     bl, al
        xor     bh, bh
        shl     bx, 1
        mov     ax, [u437 - 0x100 + bx]
        pop     bx
.ret:   ret

; Code page 437's characters from 80h on, in Unicode
u437:   dw 0x00C7, 0x00FC, 0x00E9, 0x00E2, 0x00E4, 0x00E0, 0x00E5, 0x00E7
        dw 0x00EA, 0x00EB, 0x00E8, 0x00EF, 0x00EE, 0x00EC, 0x00C4, 0x00C5
        dw 0x00C9, 0x00E6, 0x00C6, 0x00F4, 0x00F6, 0x00F2, 0x00FB, 0x00F9
        dw 0x00FF, 0x00D6, 0x00DC, 0x00A2, 0x00A3, 0x00A5, 0x20A7, 0x0192
        dw 0x00E1, 0x00ED, 0x00F3, 0x00FA, 0x00F1, 0x00D1, 0x00AA, 0x00BA
        dw 0x00BF, 0x2310, 0x00AC, 0x00BD, 0x00BC, 0x00A1, 0x00AB, 0x00BB
        dw 0x2591, 0x2592, 0x2593, 0x2502, 0x2524, 0x2561, 0x2562, 0x2556
        dw 0x2555, 0x2563, 0x2551, 0x2557, 0x255D, 0x255C, 0x255B, 0x2510
        dw 0x2514, 0x2534, 0x252C, 0x251C, 0x2500, 0x253C, 0x255E, 0x255F
        dw 0x255A, 0x2554, 0x2569, 0x2566, 0x2560, 0x2550, 0x256C, 0x2567
        dw 0x2568, 0x2564, 0x2565, 0x2559, 0x2558, 0x2552, 0x2553, 0x256B
        dw 0x256A, 0x2518, 0x250C, 0x2588, 0x2584, 0x258C, 0x2590, 0x2580
        dw 0x03B1, 0x00DF, 0x0393, 0x03C0, 0x03A3, 0x03C3, 0x00B5, 0x03C4
        dw 0x03A6, 0x0398, 0x03A9, 0x03B4, 0x221E, 0x03C6, 0x03B5, 0x2229
        dw 0x2261, 0x00B1, 0x2265, 0x2264, 0x2320, 0x2321, 0x00F7, 0x2248
        dw 0x00B0, 0x2219, 0x00B7, 0x221A, 0x207F, 0x00B2, 0x25A0, 0x00A0

; not in any name; and not in short ones either
badchars:       db      '"/:<>\|'
badchars_end:
sfnbad:         db      ' +,;=[]."/:<>\|*?'
sfnbad_end:

; ---- new names -------------------------------------------------------------

; The short name for the long one at SI, as Windows 95 makes it: nsfn (11
; bytes) and nlfn = the entries of its long name, 0 if it needs none (a
; short name as it is, in capitals). "Long name.text" is LONGNA~1.TEX, the
; first of ~1, ~2... that directory spath has not (unless [nodir]).
mksfn:  mov     [ln_ptr], si
        mov     di, si
        xor     al, al
        mov     cx, 256
        push    cs
        pop     es
        repne   scasb
        mov     ax, E_NOPATH
        jne     .err                    ; 255 characters at most
        sub     di, si
        dec     di
        mov     [ln_len], di
        mov     ax, di
        add     ax, 12
        mov     bl, 13
        div     bl
        mov     [nlfn], al
        call    blank
        ; a short name as it is? lower case only needs the long name too
        mov     di, nsfn
        xor     bx, bx                  ; BL: characters in this part,
        mov     dx, 8                   ; DL: its room, DH: dots
        mov     byte [lossy], 0
        mov     byte [lower], 0
.char:  lodsb
        or      al, al
        jz      .end
        cmp     al, '.'
        je      .dot
        call    sfnok
        jc      .lossy
        mov     ah, al
        call    upper
        cmp     al, ah
        je      .upper
        mov     byte [lower], 1
.upper: cmp     bl, dl
        jae     .lossy
        stosb
        inc     bx
        jmp     .char
.dot:   inc     dh
        cmp     dh, 1
        ja      .lossy
        or      bl, bl
        jz      .lossy
        mov     di, nsfn + 8
        xor     bl, bl
        mov     dl, 3
        jmp     .char
.lossy: mov     byte [lossy], 1
        jmp     .char
.end:   cmp     byte [lossy], 0
        jne     .basis
        cmp     byte [lower], 0
        jne     .ret
        mov     byte [nlfn], 0
.ret:   ret
.err:   jmp     err

        ; the basis: capitals, no blanks or dots but the last, at most 8
        ; and 3, what short names may not have as "_"
.basis: call    blank
        mov     si, [ln_ptr]
.lead:  cmp     byte [si], '.'
        jne     .ldone
        inc     si
        jmp     .lead
.ldone: xor     bx, bx                  ; the last dot
        mov     di, si
.ldot:  mov     al, [di]
        or      al, al
        jz      .found
        cmp     al, '.'
        jne     .lnext
        mov     bx, di
.lnext: inc     di
        jmp     .ldot
.found: or      bx, bx
        jnz     .hasext
        mov     bx, di                  ; none: the name goes to its end
.hasext:
        mov     di, nsfn
        mov     cx, 8
        call    .take
        mov     ax, di
        sub     ax, nsfn
        mov     [baselen], al
        cmp     byte [bx], 0
        je      .tail
        lea     si, [bx + 1]
        mov     di, nsfn + 8
        mov     cx, 3
        mov     bx, 0xFFFF              ; (no end but its 0)
        call    .take
.tail:  push    cs
        pop     es
        mov     si, nsfn
        mov     di, basis
        mov     cx, 11
        rep     movsb
        mov     word [tailn], 0         ; then ~1, ~2...
.try:   inc     word [tailn]
        cmp     word [tailn], 10000
        mov     ax, E_ACCESS
        jae     .err
        push    cs
        pop     es
        mov     si, basis
        mov     di, nsfn
        mov     cx, 11
        rep     movsb
        mov     ax, [tailn]             ; "~n" in digits, at the end of
        mov     di, digits + 6          ; digits
        mov     bx, 10
.digit: xor     dx, dx
        div     bx
        add     dl, '0'
        dec     di
        mov     [di], dl
        or      ax, ax
        jnz     .digit
        dec     di
        mov     byte [di], '~'
        mov     cx, digits + 6
        sub     cx, di                  ; its length
        mov     ax, 8
        sub     ax, cx                  ; where it goes
        cmp     al, [baselen]
        jbe     .put
        mov     al, [baselen]
.put:   mov     si, di
        mov     di, nsfn
        add     di, ax
        rep     movsb
        call    exists11
        je      .try
        ret

; Up to CX characters from SI to DI, as a short name has them, stopping at
; BX; blanks and dots are left out, the rest is cut off
.take:  cmp     si, bx
        jae     .took
        lodsb
        or      al, al
        jz      .took
        cmp     al, ' '
        je      .take
        cmp     al, '.'
        je      .take
        call    sfnok
        jnc     .ok
        mov     al, '_'
.ok:    call    upper
        jcxz    .take
        stosb
        dec     cx
        jmp     .take
.took:  ret

; nsfn = blanks
blank:  push    cs
        pop     es
        mov     di, nsfn
        mov     cx, 11
        mov     al, ' '
        rep     stosb
        ret

; May a short name have AL? Carry if not. Keeps all
sfnok:  cmp     al, ' '                 ; (04h, see oem)
        jb      .ret
        push    di
        push    cx
        push    es
        push    cs
        pop     es
        mov     di, sfnbad
        mov     cx, sfnbad_end - sfnbad
        repne   scasb
        pop     es
        pop     cx
        pop     di
        stc
        je      .ret
        clc
.ret:   ret

; Has directory spath an entry of short name nsfn? ZF if so. With [skipself]
; the one at o_idx of o_dir does not count (a rename's own)
exists11:
        cmp     byte [nodir], 0
        jne     .no
        call    dopen
        jc      .err
.next:  call    dnext
        jc      .end
        mov     si, ent
        mov     di, nsfn
        push    cs
        pop     es
        mov     cx, 11
        repe    cmpsb
        jne     .next
        cmp     byte [skipself], 0
        je      .yes
        mov     ax, [d_dir]
        cmp     ax, [o_dir]
        jne     .yes
        mov     ax, [d_idx]
        cmp     ax, [o_idx]
        je      .next
.yes:   cmp     al, al
        ret
.end:   cmp     ax, E_NOMORE
        jne     .err
.no:    or      sp, sp                  ; clears ZF
        ret
.err:   jmp     err

; A new entry r_last in directory spath: its short name, full its short
; path, and room for its long name for the kernel's entry ([lfnslots])
mknew:  mov     si, [r_last]
        call    mksfn
        mov     si, nsfn
        call    mkfull
        KV      bx, lfnslots
        mov     al, [nlfn]
        mov     [ss:bx], al
        ret

; Write the long name [ln_ptr] (nlfn entries) before the entry nsfn in
; directory spath, which the kernel made or renamed. Moves the entry to
; where there is room if need be (after a rename; the kernel puts a new one
; where there is, which may be behind the end: the long name's place, free
; until now, may have been the directory's end, 0)
attach: mov     al, [nlfn]
        or      al, [fixcase]
        jz      .ret
        call    dopen
        jc      .err
        mov     byte [d_all], 1
.find:  call    dnext
        jc      .end
        mov     si, ent
        mov     di, nsfn
        push    cs
        pop     es
        mov     cx, 11
        repe    cmpsb
        jne     .find
        mov     byte [d_all], 0
        cmp     byte [fixcase], 0       ; renamed: Windows NT's flags of
        je      .long                   ; lower case are not for the new name
        mov     byte [ent + 12], 0
        mov     ax, [d_dir]
        mov     cx, [d_idx]
        call    dirat
        K       dir_next
        jc      .err
        mov     byte [es:di + 12], 0
        K       dirty
        cmp     byte [nlfn], 0
        je      .write0
.long:  mov     ax, [d_idx]
        mov     [a_idx], ax
        mov     cl, [nlfn]
        xor     ch, ch
        sub     ax, cx
        jb      .move
        mov     [a_run], ax
        mov     cx, ax
        mov     ax, [d_dir]
        call    dirat
        mov     cl, [nlfn]
.free:  K       dir_next
        jc      .err
        mov     al, [es:di]
        or      al, al
        jz      .isfree
        cmp     al, 0xE5
        jne     .move
.isfree:
        loop    .free
        jmp     short .write
.move:  KV      bx, lfnslots            ; a place with room in front
        mov     al, [nlfn]
        mov     [ss:bx], al
        KV      bx, dirclus
        mov     ax, [d_dir]
        mov     [ss:bx], ax
        KV      bx, dpb
        mov     ax, [d_dpb]
        mov     [ss:bx], ax
        K       freeentry
        jc      .err
        KV      bx, lfnslots
        mov     byte [ss:bx], 0
        KV      bx, dircount
        mov     ax, [ss:bx]
        dec     ax
        mov     cl, [nlfn]
        xor     ch, ch
        sub     ax, cx
        mov     [a_run], ax
        K       editentry
        jc      .err
        mov     si, ent
        mov     cx, 16
        rep     movsw
        mov     ax, [d_dir]             ; and away from the old place
        mov     cx, [a_idx]
        call    dirat
        K       dir_next
        jc      .err
        mov     byte [es:di], 0xE5
        K       dirty
.write: call    writelfn
.write0:
        K       flushall
        jc      .err
.ret:   ret
.end:   cmp     ax, E_NOMORE            ; not there (a device's name)
        je      .ret
.err:   jmp     err

; The nlfn entries of long name [ln_ptr] for nsfn, from a_run in d_dir
writelfn:
        mov     ax, [d_dir]
        mov     cx, [a_run]
        call    dirat
        mov     al, [nlfn]
        mov     [w_seq], al
        mov     si, nsfn
        call    csum
        mov     [w_sum], al
.entry: K       dir_next
        jc      attach.err
        mov     al, [w_seq]
        cmp     al, [nlfn]
        jne     .seq
        or      al, 0x40
.seq:   mov     [es:di], al
        mov     byte [es:di + 11], 0x0F
        mov     byte [es:di + 12], 0
        mov     al, [w_sum]
        mov     [es:di + 13], al
        mov     word [es:di + 26], 0
        mov     al, [w_seq]
        dec     al
        mov     ah, 13
        mul     ah
        mov     dx, ax                  ; its first character
        mov     si, lfnofs
        mov     cx, 13
.char:  cmp     dx, [ln_len]
        mov     ax, 0xFFFF              ; after the end
        ja      .put
        mov     ax, 0                   ; the end
        je      .put
        mov     bx, [ln_ptr]
        add     bx, dx
        mov     al, [bx]
        call    uni
.put:   push    ax
        lodsb
        cbw
        mov     bx, ax
        pop     ax
        mov     [es:di + bx], ax
        inc     dx
        loop    .char
        K       dirty
        dec     byte [w_seq]
        jnz     .entry
        ret

; Mark the r_n entries of a long name from r_run in r_dir (r_dpb) free:
; its file is gone or renamed
delrun: mov     dl, [r_n]
        or      dl, dl
        jz      .ret
        mov     ax, [r_dpb]
        mov     [d_dpb], ax
        mov     ax, [r_dir]
        mov     cx, [r_run]
        push    dx
        call    dirat
        pop     dx
.entry: push    dx
        K       dir_next
        pop     dx
        jc      attach.err
        mov     byte [es:di], 0xE5
        K       dirty
        dec     dl
        jnz     .entry
        K       flushall
        jc      attach.err
.ret:   ret

; ---- wildcards -------------------------------------------------------------

; Does pattern SI fit the entry dnext found, by its long name or its short
; one? ZF if so. "*" fits any characters, "?" one; as in Windows, ".*" at
; the end fits a name without a dot, as "." at the end does.
fits:   cmp     byte [d_n], 0
        je      .short
        mov     di, lname
        call    glob2
        je      glob2.ret
.short: push    si
        mov     si, ent
        call    sfntext
        pop     si
        mov     di, s83
glob2:  call    glob
        je      .ret
        push    di                      ; no dot in the name?
.nodot: mov     al, [di]
        inc     di
        cmp     al, '.'
        je      .pop
        or      al, al
        jnz     .nodot
        pop     di
        push    si                      ; then without ".*" or "."
        mov     bx, si
.end:   inc     bx
        cmp     byte [bx - 1], 0
        jne     .end
        dec     bx                      ; BX at the 0
        mov     cx, bx
        sub     cx, si
        cmp     cx, 1
        jb      .no
        cmp     byte [bx - 1], '.'
        je      .cut1
        cmp     cx, 2
        jb      .no
        cmp     word [bx - 2], '.*'
        jne     .no
        dec     bx
.cut1:  dec     bx
        mov     al, [bx]
        mov     byte [bx], 0
        call    glob
        mov     [bx], al                ; (MOV keeps ZF)
        pop     si
        ret
.no:    pop     si
        or      sp, sp
        ret
.pop:   pop     di
        or      sp, sp
.ret:   ret

; Pattern SI against name DI, upper and lower case alike. ZF if it fits.
; Keeps SI, DI, BX
glob:   push    si
        push    di
        push    bx
        xor     bx, bx                  ; the last "*": pattern, name
        xor     dx, dx
.next:  mov     al, [di]
        or      al, al
        jz      .tail
        mov     ah, [si]
        cmp     ah, '*'
        je      .star
        cmp     ah, '?'
        je      .one
        call    upper
        xchg    al, ah
        call    upper
        cmp     al, ah
        jne     .back
.one:   inc     si
        inc     di
        jmp     .next
.star:  inc     si
        mov     bx, si
        mov     dx, di
        jmp     .next
.back:  or      bx, bx
        jnz     .retry
        or      sp, sp                  ; clears ZF
        jmp     short .out
.retry: mov     si, bx
        inc     dx
        mov     di, dx
        jmp     .next
.tail:  lodsb                           ; only "*" may be left
        cmp     al, '*'
        je      .tail
        or      al, al
.out:   pop     bx
        pop     di
        pop     si
        ret

; ---- the calls -------------------------------------------------------------

; DS:SI a device, "NUL" or "\DEV\NUL": the call AX of the kernel instead,
; which ends this one
isdev:  push    ax
        mov     es, [usr_ds]
        mov     si, [usr_si]
        K       canon
        pop     ax
        jc      .no
        KV      bx, netdrv
        cmp     byte [ss:bx + 1], 0     ; baredev
        je      .no
        pop     bx
        jmp     kfunc
.no:    ret

pathdx: mov     es, [usr_ds]
        mov     si, [usr_dx]
        jmp     resolve
pathsi: mov     es, [usr_ds]
        mov     si, [usr_si]
        jmp     resolve

errj:   jmp     err

; DS:SI to ES:DI, with the 0
putstr: lodsb
        stosb
        or      al, al
        jnz     putstr
        ret

; 7139h: make directory DS:DX
f39:    mov     al, RF_NEW
        call    pathdx
        mov     ax, 0x3900
        cmp     byte [r_net], 0
        je      .local
        jmp     kfunc
.local: cmp     byte [r_found], 0
        mov     ax, E_ACCESS
        jne     errj
        call    mknew
        mov     ax, full
        call    setdx
        mov     ax, 0x3900
        call    kfunc
        jmp     attach

; 713Ah: remove directory DS:DX
f3a:    call    dirpath
        mov     ax, 0x3A00
        cmp     byte [r_net], 0
        je      .local
        jmp     kfunc
.local: mov     ax, full
        call    setdx
        mov     ax, 0x3A00
        call    kfunc
        jmp     delrun

; A directory DS:DX that must be there: "path not found" if not, as the
; kernel's calls say
dirpath:
        mov     al, RF_NEW
        call    pathdx
        cmp     byte [r_net], 0
        jne     .ret
        cmp     byte [r_found], 0
        jne     .ret
        mov     ax, E_NOPATH
        jmp     err
.ret:   ret

; 713Bh: change directory to DS:DX
f3b:    call    dirpath
        cmp     byte [r_net], 0
        jne     .call
        mov     ax, full
        call    setdx
.call:  mov     ax, 0x3B00
        jmp     kfunc

; 7141h: delete DS:DX; SI = 1: wildcards, CL = attributes they may have,
; CH = those they must have
f41:    cmp     word [usr_si], 1
        je      .wild
        xor     al, al
        call    pathdx
        cmp     byte [r_net], 0
        je      .one
.net:   mov     ax, 0x4100
        jmp     kfunc
.wild:  mov     al, RF_NEW | RF_WILD
        call    pathdx
        cmp     byte [r_net], 0
        jne     .net
        cmp     byte [r_found], 0
        je      .some
.one:   mov     ax, full
        call    setdx
        mov     ax, 0x4100
        call    kfunc
        jmp     delrun
.some:  xor     ax, ax
        mov     [w_from], ax
        mov     [w_count], ax
.again: call    dopen
        jc      errj
        KV      bx, dircount
        mov     ax, [w_from]
        mov     [ss:bx], ax
.look:  call    dnext
        jc      .end
        mov     al, [ent + 11]
        test    al, 0x18
        jnz     .look
        mov     ah, [bp + R_CX]
        not     ah
        and     ah, al
        test    ah, 0x06
        jnz     .look
        mov     ah, [bp + R_CX + 1]
        and     al, ah
        cmp     al, ah
        jne     .look
        mov     si, [r_last]
        call    fits
        jne     .look
        mov     ax, [d_idx]
        inc     ax
        mov     [w_from], ax
        call    keepd
        mov     si, ent
        call    mkfull
        mov     ax, full
        call    setdx
        mov     ax, 0x4100
        call    kfunc
        call    delrun
        inc     word [w_count]
        jmp     .again
.end:   cmp     ax, E_NOMORE
        jne     errj
        cmp     word [w_count], 0
        jne     .ret
        mov     ax, E_NOFILE
        jmp     err
.ret:   ret

; r_ = d_: what delrun works on
keepd:  mov     ax, [d_dir]
        mov     [r_dir], ax
        mov     ax, [d_dpb]
        mov     [r_dpb], ax
        mov     ax, [d_run]
        mov     [r_run], ax
        mov     al, [d_n]
        mov     [r_n], al
        ret

; 7143h: attributes of DS:DX. BL = 0: get (CX), 1: set (CX), 2: the size
; on the disk (DX:AX), 3/4: set/get when written (DI date, CX time), 5/6:
; last access (DI), 7/8: created (DI, CX, SI = 10 ms)
f43:    xor     al, al
        call    pathdx
        mov     al, [bp + R_BX]
        cmp     al, 1
        ja      .ext
        mov     ah, 0x43
        cmp     byte [r_net], 0
        jne     .call
        push    ax
        mov     ax, full
        call    setdx
        pop     ax
.call:  jmp     kfunc
.ext:   cmp     byte [r_net], 0
        je      .local
        jmp     nosup
.local: cmp     al, 8
        ja      .func
        cmp     word [r_idx], -1
        je      .acc
        cmp     al, 2
        jne     .time
        mov     ax, [ent + 28]
        mov     [bp + R_AX], ax
        mov     ax, [ent + 30]
        mov     [bp + R_DX], ax
        ret
.time:  test    al, 1
        jz      .get
        call    rdonly
        push    ax
        mov     ax, [r_dpb]
        mov     [d_dpb], ax
        mov     ax, [r_dir]
        mov     cx, [r_idx]
        call    dirat
        K       dir_next
        pop     ax
        jc      errj
        mov     cx, [bp + R_CX]
        mov     dx, [bp + R_DI]
        cmp     al, 5
        je      .acc5
        ja      .cre
        mov     [es:di + 22], cx
        mov     [es:di + 24], dx
        jmp     short .write
.acc5:  mov     [es:di + 18], dx
        jmp     short .write
.cre:   mov     [es:di + 14], cx
        mov     [es:di + 16], dx
        mov     al, [bp + R_SI]
        mov     [es:di + 13], al
.write: K       dirty
        K       flushall
        jc      errj
        ret
.get:   cmp     al, 6
        je      .get6
        ja      .get8
        mov     ax, [ent + 22]
        mov     [bp + R_CX], ax
        mov     ax, [ent + 24]
        mov     [bp + R_DI], ax
        ret
.get6:  mov     ax, [ent + 18]
        mov     [bp + R_DI], ax
        ret
.get8:  mov     ax, [ent + 14]
        mov     [bp + R_CX], ax
        mov     ax, [ent + 16]
        mov     [bp + R_DI], ax
        mov     al, [ent + 13]
        xor     ah, ah
        mov     [bp + R_SI], ax
        ret
.func:  mov     ax, E_FUNC
        jmp     err
.acc:   mov     ax, E_ACCESS
        jmp     err

; 7147h: the current directory of drive DL (0 = the current one) to DS:SI,
; long
f47:    mov     ax, tmp
        call    setsi
        mov     ax, 0x4700
        call    kfunc
        mov     al, [bp + R_DX]
        dec     al
        jns     .drive
        KV      bx, curdrive
        mov     al, [ss:bx]
.drive: add     al, 'A'
        mov     ah, ':'
        mov     [full], ax
        mov     byte [full + 2], '\'
        mov     si, tmp
        mov     di, full + 3
        call    strcpy
        push    cs
        pop     es
        mov     si, full
        K       canon
        jc      errj
        KV      bx, netdrv
        cmp     byte [ss:bx], 0
        je      .long
        mov     al, [full]              ; a module's that knows its names
        sub     al, 'A'
        call    fsprobe
        mov     si, tmp
        jc      .out
.long:  mov     si, full
        call    longify
        mov     si, lout + 3
.out:   mov     es, [usr_ds]
        mov     di, [usr_si]
        jmp     putstr

; The short path at SI ("C:\PROGRA~1\X") with its long names, to lout
longify:
        mov     ax, [si]
        mov     [spath], ax
        mov     [lout], ax
        mov     ax, '\'
        mov     [spath + 2], ax
        mov     [lout + 2], ax
        mov     word [spend], spath + 3
        mov     word [lo_end], lout + 3
        add     si, 3
.part:  cmp     byte [si], 0
        je      .ret
        mov     di, cbuf
        mov     cx, 13
.char:  lodsb
        or      al, al
        jz      .zero
        cmp     al, '\'
        je      .end
        mov     [di], al
        inc     di
        loop    .char
        jmp     short .long
.zero:  dec     si
.end:   mov     byte [di], 0
        push    si
        mov     si, cbuf
        call    find
        mov     si, cbuf
        jc      .add
        mov     si, lname
        cmp     byte [d_n], 0
        jne     .add
        mov     si, ent
        call    sfntext
        call    ntcase
        mov     si, s83
.add:   call    loadd
        mov     si, cbuf
        call    spadd
        pop     si
        jmp     .part
.ret:   ret
.long:  mov     ax, E_NOPATH
        jmp     err

; Add "\" and the name SI to lout
loadd:  mov     di, [lo_end]
        cmp     byte [di - 1], '\'
        je      .copy
        mov     byte [di], '\'
        inc     di
.copy:  lodsb
        mov     [di], al
        inc     di
        cmp     di, lout + 261
        jae     longify.long
        or      al, al
        jnz     .copy
        dec     di
        mov     [lo_end], di
        ret

; 714Eh: find the first of DS:DX; CL = attributes it may have, CH = those
; it must have, SI = 0: times as Windows has them (FILETIME), 1: as DOS
; has them; ES:DI = where to (struc of Windows: WIN32_FIND_DATA). AX = a
; handle for 714Fh and 71A1h, CX = 0 (all characters had a place in 437)
f4e:    mov     al, RF_NEW | RF_WILD
        call    pathdx
        cmp     byte [r_net], 0
        je      .local
        jmp     nosup
.local: cmp     byte [r_found], 0
        je      .pat
        cmp     word [r_idx], -1
        jne     .pat
.nofile:
        mov     ax, E_NOFILE
        jmp     err
.pat:   mov     si, [r_last]
        mov     di, si
        push    cs
        pop     es
        xor     al, al
        mov     cx, PATLEN
        repne   scasb
        mov     ax, E_NOPATH
        jne     errj
        call    newh
        mov     [h_num], ax
        mov     [h_ptr], bx
        lea     di, [bx + FH.pat]
        mov     si, [r_last]
        call    strcpy
        mov     bx, [h_ptr]
        mov     ax, [bp + R_CX]
        mov     [bx + FH.allow], ax     ; and .need
        mov     al, [d_fs]
        mov     [bx + FH.fs], al
        or      al, al
        jz      .fat
        mov     al, [d_fsdrv]           ; a module's: the directory resolve
        mov     [bx + FH.drv], al       ; opened last, from its start
        lea     di, [bx + FH.dir]
        mov     si, d_fsdir
        push    cs
        pop     es
        mov     cx, 4
        rep     movsw
        xor     ax, ax
        mov     di, d_fscur
        mov     cx, 4
        rep     stosw
        jmp     short .scan
.fat:   mov     ax, [r_dir]
        mov     [bx + FH.dir], ax
        mov     word [bx + FH.next], 0
        mov     si, [r_dpb]
        mov     al, [ss:si]             ; DPB.drive
        mov     [bx + FH.drv], al
        mov     ax, [r_dpb]
        mov     [d_dpb], ax
        mov     ax, [r_dir]
        xor     cx, cx
        call    dirat
.scan:  call    hscan
        jnc     .found
        mov     bx, [h_ptr]
        mov     word [bx + FH.age], 0
        jmp     .nofile
.found: mov     ax, [h_num]
        mov     [bp + R_AX], ax
        mov     word [bp + R_CX], 0
        ret

; 714Fh: the next of search BX, SI and ES:DI as for 714Eh
f4f:    call    geth
        cmp     byte [bx + FH.fs], 0
        je      .fat
        mov     al, [bx + FH.drv]
        mov     [d_fsdrv], al
        lea     si, [bx + FH.dir]       ; and .next
        mov     di, d_fsdir             ; and d_fscur
        push    cs
        pop     es
        mov     cx, 8
        rep     movsw
        mov     byte [d_fs], 1
        jmp     short .scan
.fat:   mov     al, [bx + FH.drv]
        K       select
        jc      errj
        KV      si, dpb
        mov     ax, [ss:si]
        mov     [d_dpb], ax
        mov     bx, [h_ptr]
        mov     ax, [bx + FH.dir]
        mov     cx, [bx + FH.next]
        call    dirat
.scan:  call    hscan
        mov     ax, E_NOMORE
        jc      errj
        mov     word [bp + R_CX], 0
        ret

; 71A1h: search BX is done
fa1:    call    geth
        mov     word [bx + FH.age], 0
        ret

; Search [h_ptr] goes on in the directory open: carry if there is no more,
; else its data to the caller's ES:DI
hscan:  call    dnext
        jc      .end
        mov     bx, [h_ptr]
        mov     al, [ent + 11]
        mov     ah, [bx + FH.allow]
        not     ah
        and     ah, al
        test    ah, 0x16
        jnz     hscan
        mov     ah, [bx + FH.need]
        and     al, ah
        cmp     al, ah
        jne     hscan
        lea     si, [bx + FH.pat]
        call    fits
        jne     hscan
        mov     bx, [h_ptr]
        cmp     byte [d_fs], 0
        jne     .fs
        mov     ax, [d_idx]
        inc     ax
        mov     [bx + FH.next], ax
.put:   call    putfind
        clc
        ret
.fs:    mov     si, d_fscur
        lea     di, [bx + FH.next]
        push    cs
        pop     es
        mov     cx, 4
        rep     movsw
        jmp     .put
.end:   cmp     ax, E_NOMORE
        jne     errj
        stc
        ret

; BX of the frame: a search in use, [h_ptr] and BX = it
geth:   mov     ax, [bp + R_BX]
        dec     ax
        cmp     ax, MAXH
        jae     .bad
        mov     bl, FH_size
        mul     bl
        add     ax, fh
        mov     bx, ax
        cmp     word [bx + FH.age], 0
        je      .bad
        mov     [h_ptr], bx
        ret
.bad:   mov     ax, E_HANDLE
        jmp     err

; A search for a new 714Eh: a free one, or else the oldest. BX = it, AX =
; its number
newh:   inc     word [age]
        jnz     .aged
        inc     word [age]
.aged:  mov     bx, fh
        mov     si, bx
        mov     cx, MAXH
.next:  mov     ax, [bx + FH.age]
        or      ax, ax
        jz      .take
        cmp     ax, [si + FH.age]
        jae     .older
        mov     si, bx
.older: add     bx, FH_size
        loop    .next
        mov     bx, si
.take:  mov     ax, [age]
        mov     [bx + FH.age], ax
        mov     ax, bx
        sub     ax, fh
        mov     cl, FH_size
        div     cl
        xor     ah, ah
        inc     ax
        ret

; The entry dnext found to the caller's ES:DI, as WIN32_FIND_DATA
putfind:
        mov     es, [usr_es]
        mov     di, [usr_di]
        mov     al, [ent + 11]
        xor     ah, ah
        stosw
        xor     ax, ax
        stosw
        mov     ax, [ent + 14]          ; created
        mov     dx, [ent + 16]
        mov     bl, [ent + 13]
        call    puttime
        xor     ax, ax                  ; last access: a day
        mov     dx, [ent + 18]
        xor     bl, bl
        call    puttime
        mov     ax, [ent + 22]          ; written
        mov     dx, [ent + 24]
        xor     bl, bl
        call    puttime
        xor     ax, ax
        stosw
        stosw
        mov     ax, [ent + 28]
        stosw
        mov     ax, [ent + 30]
        stosw
        xor     ax, ax
        mov     cx, 4
        rep     stosw
        mov     si, ent                 ; the name, long if it has one
        call    sfntext
        call    ntcase
        mov     si, s83
        cmp     byte [d_n], 0
        je      .name
        mov     si, lname
.name:  push    di
        call    putstr
        pop     di
        add     di, 260
        mov     si, nothing                 ; and then the short one, if
        cmp     byte [d_n], 0               ; it is another
        je      .short
        mov     si, ent
        call    sfntext
        mov     si, s83
.short: jmp     putstr

; s83 in lower case where ent's byte 12 says so: Windows NT's flags (8 the
; name, 10h the extension) for a short name in lower case without a long
; one, which Linux writes too. Windows 95 knows them not. Keeps SI
ntcase: cmp     byte [d_n], 0
        jne     .ret
        push    si
        mov     ah, [ent + 12]
        mov     si, s83
        mov     dl, 8
.char:  mov     al, [si]
        or      al, al
        jz      .out
        cmp     al, '.'
        jne     .lower
        mov     dl, 0x10
.lower: test    ah, dl
        jz      .next
        cmp     al, 'A'
        jb      .next
        cmp     al, 'Z'
        ja      .next
        add     byte [si], 'a' - 'A'
.next:  inc     si
        jmp     .char
.out:   pop     si
.ret:   ret

; Time AX, date DX, BL 10 ms to ES:DI: as FILETIME, or as DOS has them if
; the frame's SI is 1
puttime:
        cmp     word [usr_si], 1
        jne     dos2ft
        stosw
        mov     ax, dx
        stosw
        xor     ax, ax
        stosw
        stosw
        ret

; 71A0h: what the drive of root DS:DX ("C:\") can, its file system's name
; to ES:DI (CX bytes): BX = 4006h (long names, their case kept, Unicode on
; the disk), CX = 255 (a name at most), DX = 260 (a path)
fa0:    mov     es, [usr_ds]
        mov     si, [usr_dx]
        KV      bx, curdrive
        mov     al, [ss:bx]
        cmp     byte [es:si + 1], ':'
        jne     .drive
        mov     al, [es:si]
        call    upper
        sub     al, 'A'
.drive: add     al, 'A'
        mov     ah, ':'
        mov     [full], ax
        mov     word [full + 2], '\'
        push    cs
        pop     es
        mov     si, full
        K       canon
        jc      errj
        mov     si, s_fat
        KV      bx, netdrv
        cmp     byte [ss:bx], 0
        je      .fat
        mov     al, [full]              ; a module's: the name it gives
        sub     al, 'A'
        call    fsprobe
        mov     si, rq + FSQ.ent
        jnc     .fat
        jmp     nosup
.fat:   push    si
.len:   lodsb
        or      al, al
        jnz     .len
        mov     ax, si
        pop     si
        sub     ax, si                  ; with its 0
        mov     cx, [bp + R_CX]
        mov     word [bp + R_BX], 0x4006
        mov     word [bp + R_CX], 255
        mov     word [bp + R_DX], 260
        cmp     cx, ax
        jb      .ret
        mov     es, [usr_es]
        mov     di, [usr_di]
        jmp     putstr
.ret:   ret

; 71A6h: about the file of handle BX, to DS:DX (BY_HANDLE_FILE_INFORMATION)
fa6:    mov     bx, [bp + R_BX]
        mov     ax, 0x1220
        int     0x2F
        jc      .bad
        mov     bl, [es:di]
        cmp     bl, 0xFF
        je      .bad
        xor     bh, bh
        mov     ax, 0x1216
        int     0x2F
        jc      .bad
        test    byte [es:di + 5], 0x80  ; a device
        jnz     .bad
        mov     al, [es:di + 4]
        mov     [t_attr], al
        mov     ax, [es:di + 0x0D]
        mov     [t_time], ax
        mov     ax, [es:di + 0x0F]
        mov     [t_date], ax
        mov     ax, [es:di + 0x11]
        mov     [t_size], ax
        mov     ax, [es:di + 0x13]
        mov     [t_size + 2], ax
        mov     ax, [es:di + 0x0B]
        mov     [t_clus], ax
        mov     es, [usr_ds]
        mov     di, [usr_dx]
        mov     al, [t_attr]
        xor     ah, ah
        stosw
        xor     ax, ax
        stosw
        mov     cx, 3                   ; created, used, written: what it has
.time:  push    cx
        mov     ax, [t_time]
        mov     dx, [t_date]
        xor     bl, bl
        call    dos2ft
        pop     cx
        loop    .time
        xor     ax, ax
        mov     cx, 4                   ; the volume's serial number, size
        rep     stosw
        mov     ax, [t_size]
        stosw
        mov     ax, [t_size + 2]
        stosw
        mov     ax, 1                   ; links
        stosw
        xor     ax, ax
        stosw
        stosw                           ; its number: the first cluster
        stosw
        mov     ax, [t_clus]
        stosw
        xor     ax, ax
        stosw
        ret
.bad:   mov     ax, E_HANDLE
        jmp     err

; 71A7h: BL = 0: FILETIME DS:SI to DOS's time CX, date DX, BH 10 ms; BL =
; 1: those to FILETIME ES:DI
fa7:    mov     al, [bp + R_BX]
        or      al, al
        jnz     .to
        push    ds
        mov     ds, [usr_ds]
        mov     si, [cs:usr_si]
        push    cs
        pop     es
        mov     di, acc
        mov     cx, 4
        rep     movsw
        pop     ds
        call    ft2dos
        jc      .bad
        mov     [bp + R_CX], cx
        mov     [bp + R_DX], dx
        mov     [bp + R_BX + 1], bh
        ret
.to:    dec     al
        jnz     .bad
        mov     ax, [bp + R_CX]
        mov     dx, [bp + R_DX]
        mov     bl, [bp + R_BX + 1]
        mov     es, [usr_es]
        mov     di, [usr_di]
        jmp     dos2ft
.bad:   mov     ax, E_FUNC
        jmp     err

; 71A8h: the short name for long name DS:SI to ES:DI, DH = 0: 11 bytes as
; in an FCB, 1: "NAME.EXT". Without looking at a directory.
fa8:    push    ds
        mov     ds, [usr_ds]
        mov     si, [cs:usr_si]
        push    cs
        pop     es
        mov     di, lp
        mov     cx, 256
.copy:  lodsb
        stosb
        or      al, al
        loopnz  .copy
        pop     ds
        mov     ax, E_NOPATH
        jnz     errj
        mov     byte [nodir], 1
        mov     si, lp
        call    mksfn
        mov     es, [usr_es]
        mov     di, [usr_di]
        mov     si, nsfn
        cmp     byte [bp + R_DX + 1], 0
        jne     .dot
        mov     cx, 11
        rep     movsb
        ret
.dot:   call    sfntext
        mov     si, s83
        jmp     putstr

; 7156h: rename DS:DX to ES:DI
f56:    xor     al, al
        call    pathdx
        cmp     byte [r_net], 0
        je      .local
        mov     ax, 0x5600
        jmp     kfunc
.local: call    rdonly
        cmp     word [r_idx], -1
        jne     .keep
.acc:   mov     ax, E_ACCESS
        jmp     err
.keep:  mov     si, full                ; the old one
        mov     di, ofull
        call    strcpy
        mov     ax, [r_dir]
        mov     [o_dir], ax
        mov     ax, [r_dpb]
        mov     [o_dpb], ax
        mov     ax, [r_idx]
        mov     [o_idx], ax
        mov     ax, [r_run]
        mov     [o_run], ax
        mov     al, [r_n]
        mov     [o_n], al
        mov     si, ent
        mov     di, o_sfn
        push    cs
        pop     es
        mov     cx, 11
        rep     movsb
        mov     es, [usr_es]            ; the new one
        mov     si, [usr_di]
        mov     al, RF_NEW
        call    resolve
        mov     ax, E_DEVICE
        cmp     byte [r_net], 0
        jne     errj
        mov     ax, [r_dpb]
        cmp     ax, [o_dpb]
        mov     ax, E_DEVICE
        jne     errj
        cmp     byte [r_found], 0
        je      .new
        mov     ax, [r_dir]             ; there is one: only itself, in
        cmp     ax, [o_dir]             ; another spelling
        jne     .acc
        mov     ax, [r_idx]
        cmp     ax, [o_idx]
        jne     .acc
.new:   mov     byte [skipself], 1
        mov     si, [r_last]
        call    mksfn
        mov     byte [skipself], 0
        mov     ax, [r_dir]             ; the same short name in the same
        cmp     ax, [o_dir]             ; directory: only the long name
        jne     .ren
        mov     si, nsfn
        mov     di, o_sfn
        push    cs
        pop     es
        mov     cx, 11
        repe    cmpsb
        je      .names
.ren:   mov     si, nsfn
        call    mkfull
        KV      bx, lfnslots
        mov     al, [nlfn]
        mov     [ss:bx], al
        mov     ax, ofull
        call    setdx
        mov     ax, full
        call    setdi
        mov     ax, 0x5600
        call    kfunc
.names: mov     ax, [o_dir]             ; the old long name goes
        mov     [r_dir], ax
        mov     ax, [o_dpb]
        mov     [r_dpb], ax
        mov     ax, [o_run]
        mov     [r_run], ax
        mov     al, [o_n]
        mov     [r_n], al
        call    delrun
        mov     byte [fixcase], 1
        jmp     attach

; 7160h: the full path of DS:SI to ES:DI; CL = 0: as it is, 1: short, 2:
; long. With 0 the last part need not be there.
f60:    mov     ax, 0x6000
        call    isdev
        mov     al, RF_NEW | RF_WILD
        call    pathsi
        cmp     byte [r_net], 0
        je      .local
        mov     ax, 0x6000
        jmp     kfunc
.local: mov     cl, [bp + R_CX]
        cmp     cl, 2
        ja      .func
        cmp     byte [r_found], 0
        jne     .found
        or      cl, cl
        jz      .new
        mov     ax, E_NOFILE
        jmp     err
.func:  mov     ax, E_FUNC
        jmp     err
.found: mov     ax, full
        call    setsi
        cmp     cl, 1
        jne     .long
        mov     ax, 0x6000
        jmp     kfunc
.new:   mov     ax, spath
        call    setsi
.long:  mov     si, [bp + R_SI]         ; a module's drive: as resolve has
        cmp     byte [r_fs], 0          ; it (the kernel's would be the
        jne     .fs                     ; redirector's, "\\D.\A.\")
        mov     ax, tmp
        call    setdi
        mov     ax, 0x6000
        call    kfunc
        mov     si, tmp
        jmp     short .lfy
.fs:    mov     di, tmp                 ; (longify makes spath anew)
        call    strcpy
        call    restore                 ; the caller's, as kfunc would
        mov     si, tmp
.lfy:   call    longify
        cmp     byte [r_found], 0
        jne     .out
        mov     si, [r_last]            ; and the last part as given
        call    loadd
.out:   mov     si, lout
        mov     es, [usr_es]
        mov     di, [usr_di]
        jmp     putstr

; 716Ch (and 71A9h): open or create DS:SI, as AH=6Ch (BX mode, CX
; attributes, DX action; AX = the handle, CX = what was done)
f6c:    mov     ax, 0x6C00
        call    isdev
        mov     al, RF_NEW
        call    pathsi
        mov     ax, 0x6C00
        cmp     byte [r_net], 0
        je      .local
.call:  jmp     kfunc
.local: cmp     byte [r_found], 0
        je      .new
        mov     ax, full
        call    setsi
        mov     ax, 0x6C00
        jmp     kfunc
.new:   test    byte [bp + R_DX], 0x10
        jnz     .make
        mov     byte [nodir], 1         ; not there: perhaps a device
        mov     si, [r_last]            ; ("DIR\NUL"), which the kernel
        call    mksfn                   ; knows by its short name
        mov     ax, E_NOFILE
        cmp     byte [lossy], 0
        jne     .err
        mov     si, nsfn
        call    mkfull
        mov     ax, full
        call    setsi
        mov     ax, 0x6C00
        jmp     kfunc
.err:   jmp     err
.make:  call    mknew
        mov     ax, full
        call    setsi
        mov     ax, 0x6C00
        call    kfunc
        cmp     word [bp + R_CX], 2     ; made, not opened (a device)
        jne     .ret
        jmp     attach
.ret:   ret

; ---- times -----------------------------------------------------------------

; DOS's time AX, date DX, BL 10 ms (0-199) as FILETIME (100 ns from 1601)
; to ES:DI. Date 0: 0.
dos2ft: or      dx, dx
        jnz     .date
        xor     ax, ax
        stosw
        stosw
        stosw
        stosw
        ret
.date:  mov     [t_time], ax
        mov     [t_date], dx
        mov     [t_ms], bl
        mov     ax, dx                  ; days from 1980
        mov     cl, 9
        shr     ax, cl
        mov     si, ax                  ; the year - 1980
        mov     cx, 365
        mul     cx
        mov     bx, si
        add     bx, 3
        shr     bx, 1
        shr     bx, 1
        add     ax, bx                  ; leap years before it
        cmp     si, 120                 ; 2100 is none
        jbe     .month
        dec     ax
.month: mov     dx, [t_date]
        mov     cl, 5
        shr     dx, cl
        and     dx, 15
        mov     cx, dx
        mov     [t_mon], dx
        mov     bx, mdays
        dec     cx
        jle     .day
.months:
        mov     dl, [bx]
        xor     dh, dh
        add     ax, dx
        inc     bx
        loop    .months
        cmp     word [t_mon], 2
        jbe     .day
        call    isleap
        jnz     .day
        inc     ax
.day:   mov     dx, [t_date]
        and     dx, 31
        jz      .days
        dec     dx
        add     ax, dx
.days:  mov     [acc], ax
        xor     ax, ax
        mov     [acc + 2], ax
        mov     [acc + 4], ax
        mov     [acc + 6], ax
        mov     ax, D1601 & 0xFFFF
        mov     dx, D1601 >> 16
        call    qadd
        mov     bx, 24
        call    qmul
        mov     ax, [t_time]
        mov     cl, 11
        shr     ax, cl
        call    qaddw
        mov     bx, 60
        call    qmul
        mov     ax, [t_time]
        mov     cl, 5
        shr     ax, cl
        and     ax, 63
        call    qaddw
        mov     bx, 60
        call    qmul
        mov     ax, [t_time]
        and     ax, 31
        shl     ax, 1
        call    qaddw
        mov     bx, 10000
        call    qmul
        mov     bx, 1000
        call    qmul
        mov     al, [t_ms]
        xor     ah, ah
        mov     bx, 100
        mul     bx
        mov     bx, 1000
        mul     bx
        call    qadd
        mov     si, acc
        mov     cx, 4
        rep     movsw
        ret

D1601           equ 138426              ; days from 1601 to 1980

; FILETIME acc to DOS's time CX, date DX, BH 10 ms. Carry if DOS has no such
; time (before 1980, after 2107)
ft2dos: mov     bx, 10000
        call    qdiv
        mov     bx, 1000
        call    qdiv
        mov     ax, dx
        mov     bl, 10
        div     bl
        mov     [t_ms], al
        mov     bx, 60
        call    qdiv
        mov     [t_sec], dx
        mov     bx, 60
        call    qdiv
        mov     [t_min], dx
        mov     bx, 24
        call    qdiv
        mov     [t_hour], dx
        sub     word [acc], D1601 & 0xFFFF
        sbb     word [acc + 2], D1601 >> 16
        sbb     word [acc + 4], 0
        sbb     word [acc + 6], 0
        jc      .bad
        mov     ax, [acc + 2]
        or      ax, [acc + 4]
        or      ax, [acc + 6]
        jnz     .bad
        mov     ax, [acc]               ; days from 1980
        xor     si, si
.year:  mov     cx, 365
        call    isleap
        jnz     .ylen
        inc     cx
.ylen:  cmp     ax, cx
        jb      .inyear
        sub     ax, cx
        inc     si
        cmp     si, 128
        jb      .year
.bad:   stc
        ret
.inyear:
        mov     bx, mdays
        mov     dx, 1
.month: mov     cl, [bx]
        xor     ch, ch
        cmp     dx, 2
        jne     .mlen
        call    isleap
        jnz     .mlen
        inc     cx
.mlen:  cmp     ax, cx
        jb      .inmonth
        sub     ax, cx
        inc     bx
        inc     dx
        jmp     .month
.inmonth:
        inc     ax
        mov     cl, 5
        shl     dx, cl
        or      ax, dx
        mov     dx, si
        mov     cl, 9
        shl     dx, cl
        or      dx, ax
        mov     ax, [t_hour]
        mov     cl, 11
        shl     ax, cl
        mov     bx, [t_min]
        mov     cl, 5
        shl     bx, cl
        or      ax, bx
        mov     bx, [t_sec]
        shr     bx, 1
        or      ax, bx
        mov     cx, ax
        mov     bh, [t_ms]
        test    byte [t_sec], 1
        jz      .ok
        add     bh, 100
.ok:    clc
        ret

; Is year SI (from 1980) a leap year? ZF if so
isleap: test    si, 3
        jnz     .ret
        cmp     si, 120
        je      .not
        cmp     si, si
.ret:   ret
.not:   or      sp, sp
        ret

; acc *= BX
qmul:    push    si
        push    cx
        push    dx
        mov     si, acc
        xor     cx, cx
.word:  mov     ax, [si]
        mul     bx
        add     ax, cx
        adc     dx, 0
        mov     [si], ax
        mov     cx, dx
        inc     si
        inc     si
        cmp     si, acc + 8
        jb      .word
        pop     dx
        pop     cx
        pop     si
        ret

; acc += AX, acc += DX:AX
qaddw:   xor     dx, dx
qadd:    add     [acc], ax
        adc     [acc + 2], dx
        adc     word [acc + 4], 0
        adc     word [acc + 6], 0
        ret

; acc /= BX, DX = what is left
qdiv:    push    si
        mov     si, acc + 6
        xor     dx, dx
.word:  mov     ax, [si]
        div     bx
        mov     [si], ax
        dec     si
        dec     si
        cmp     si, acc
        jae     .word
        pop     si
        ret

mdays:  db      31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31
s_fat:  db      'FAT'
nothing:
        db      0

; ---- start -----------------------------------------------------------------

init:   push    cs                      ; there already?
        pop     es
        mov     si, m_x
        mov     di, lx
        xor     dx, dx
        mov     ax, 0x71A8
        stc
        int     0x21
        mov     dx, m_twice
        jnc     .fail
        mov     ax, 0x4C44
        mov     bx, KM_LFN
        mov     cx, cs
        mov     dx, lfn21
        push    cs
        pop     es
        mov     di, lx
        int     0x2F
        mov     dx, m_old
        cmp     ax, 0x4C44              ; a kernel without it
        je      .fail
        cmp     word [lx + LX.ver], 1
        jne     .unhook
        push    cs
        pop     es
        mov     di, fh
        mov     cx, FH_size * MAXH
        xor     al, al
        rep     stosb
        mov     ax, kmd_end
        clc
        retf
.unhook:
        call    unhook
        mov     dx, m_old
.fail:  stc
        retf

exit:   call    unhook
        clc
        retf

unhook: mov     ax, 0x4C44
        mov     bx, KM_LFN
        xor     cx, cx
        xor     dx, dx
        push    cs
        pop     es
        mov     di, lx
        int     0x2F
        ret

m_x:    db      'x', 0
m_twice:
        db      'LFN: already loaded', 0
m_old:  db      'LFN: this kernel has no long names for it', 0
init_end:

        absolute init                   ; over the start, once done
lp:             resb 262                ; the path, long
spath:          resb 128                ; short, as it goes
full:           resb 128
ofull:          resb 128
tmp:            resb 262
lname:          resb 262
lout:           resb 262
cbuf:           resb 14
s83:            resb 14
ent:            resb 32
nsfn:           resb 11
basis:          resb 11
o_sfn:          resb 11
digits:         resb 6
                alignb 2
acc:            resw 4
spend:          resw 1
r_last:         resw 1
r_after:        resw 1
r_dir:          resw 1
r_dpb:          resw 1
r_idx:          resw 1
r_run:          resw 1
d_dir:          resw 1
d_dpb:          resw 1
d_idx:          resw 1
d_run:          resw 1
d_cur:          resw 1
o_dir:          resw 1
o_dpb:          resw 1
o_idx:          resw 1
o_run:          resw 1
ln_ptr:         resw 1
ln_len:         resw 1
tailn:          resw 1
a_idx:          resw 1
a_run:          resw 1
w_from:         resw 1
w_count:        resw 1
lo_end:         resw 1
h_ptr:          resw 1
h_num:          resw 1
t_time:         resw 1
t_date:         resw 1
t_mon:          resw 1
t_sec:          resw 1
t_min:          resw 1
t_hour:         resw 1
t_size:         resw 2
t_clus:         resw 1
t_ms:           resb 1
t_attr:         resb 1
r_flags:        resb 1
r_net:          resb 1
r_found:        resb 1
r_islast:       resb 1
r_n:            resb 1
d_n:            resb 1
d_seq:          resb 1
d_sum:          resb 1
o_n:            resb 1
nlfn:           resb 1
lossy:          resb 1
lower:          resb 1
baselen:        resb 1
w_seq:          resb 1
w_sum:          resb 1
nodir:          resb 1                  ; mksfn: no directory to look at
skipself:       resb 1                  ; exists11: a rename's own is no other
d_all:          resb 1                  ; dnext: past the end (0)
fixcase:        resb 1                  ; attach: after a rename
r_fs:           resb 1                  ; resolve: a module's drive
d_fs:           resb 1                  ; dnext: a module's directory
d_fsdrv:        resb 1                  ; its drive
                alignb 2
d_fsdir:        resb 8                  ; the module's for it, and
d_fscur:        resb 8                  ; where in it
rq:             resb FSQ_size           ; a request to it
fh:             resb FH_size * MAXH     ; (cleared by init: after it)
kmd_end:
