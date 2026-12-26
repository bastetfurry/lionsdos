; SPDX-License-Identifier: GPL-3.0-only
; Drive letters for hard disk partitions, and the LionsDOS calls on INT 2Fh
; AX=4C44h ('LD'). Reading the partition tables is left to the start-up code
; and to FDISK, so it costs no memory: both hand over a list of PENT entries
; (defs.inc), in the order of the letters.

; Give the partitions in the list at ES:DI (CX entries) the drive letters from
; C: on, past those of loaded drivers and of redirectors. A letter whose partition changes gets
; fresh tables. If a file is open on one of them, nothing changes: carry and
; AX = E_ACCESS.
setparts:
        mov     [p_list], di
        mov     [p_count], cx
        mov     byte [p_apply], 0       ; first look, then do
        call    .pass
        jc      .ret
        mov     byte [p_apply], 1
        call    .pass
        call    linkdpbs
        clc
.ret:   ret

.pass:  mov     si, [p_list]
        mov     dx, [p_count]           ; entries left
        mov     al, 2                   ; drive
        mov     bx, [units]
        add     bx, 2 * UNIT_size
.drive: cmp     al, [slots]
        jae     .end
        cmp     byte [bx + UNIT.bios], FOREIGN
        je      .next
        push    bx                      ; a redirector's (CDEX.KMD's, after
        call    cdsptr                  ; the start): not a partition's
        test    byte [bx + CDS.attr + 1], 0x80
        pop     bx
        jnz     .next
        mov     cl, 0xFF                ; what it is to be
        or      dx, dx
        jz      .cmp
        mov     cl, [es:si + PENT_bios]
.cmp:   cmp     cl, [bx + UNIT.bios]
        jne     .changed
        cmp     cl, 0xFF
        je      .same
        mov     di, [es:si + PENT_hidden]
        cmp     di, [bx + UNIT.hidden]
        jne     .changed
        mov     di, [es:si + PENT_hidden + 2]
        cmp     di, [bx + UNIT.hidden + 2]
        jne     .changed
        mov     di, [es:si + PENT_size]
        cmp     di, [bx + UNIT.size]
        jne     .changed
        mov     di, [es:si + PENT_size + 2]
        cmp     di, [bx + UNIT.size + 2]
        je      .same
.changed:
        cmp     byte [p_apply], 0
        jne     .apply
        push    bx                      ; SUBST or JOIN uses the letter
        call    cdsptr
        test    byte [bx + CDS.attr + 1], 0x30
        pop     bx
        jnz     .inuse
        cmp     byte [bx + UNIT.bios], 0xFF
        je      .same                   ; a new drive is not in use
        call    busy
        jz      .same
.inuse: mov     ax, E_ACCESS
        stc
        ret
.apply: call    newunit
.same:  or      dx, dx
        jz      .next
        dec     dx
        add     si, PENT
.next:  inc     ax
        add     bx, UNIT_size
        jmp     .drive
.end:   clc
        ret

; Drive AL, unit BX, is now BIOS disk CL (FF = none), from the entry at ES:SI.
; Keeps all but DI = its CDS.
newunit:
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    es
        mov     dl, al                  ; DL = drive
        mov     ah, DPB_size
        mul     ah
        add     ax, [dpbs]
        mov     di, ax                  ; DI = its DPB
        cmp     byte [bx + UNIT.bios], 0xFF
        je      .fresh
        call    dropbufs                ; they were written before
.fresh: mov     [di + DPB.drive], dl
        mov     [di + DPB.unit], dl
        mov     word [di + DPB.dev], dev_block
        mov     [di + DPB.dev + 2], ds
        mov     byte [di + DPB.stale], 0xFF
        mov     [bx + UNIT.bios], cl
        mov     ax, [es:si + PENT_hidden]
        mov     [bx + UNIT.hidden], ax
        mov     ax, [es:si + PENT_hidden + 2]
        mov     [bx + UNIT.hidden + 2], ax
        mov     ax, [es:si + PENT_size]
        mov     [bx + UNIT.size], ax
        mov     ax, [es:si + PENT_size + 2]
        mov     [bx + UNIT.size + 2], ax
        xor     ax, ax
        mov     [bx + UNIT.serial], ax
        mov     [bx + UNIT.serial + 2], ax
        push    ds                      ; its current directory: the root
        pop     es
        mov     si, di                  ; SI = DPB
        mov     al, dl
        call    cdsptr
        mov     di, bx
        push    cx
        push    di
        mov     cx, CDS_size
        xor     al, al
        rep     stosb
        pop     di
        pop     cx
        cmp     cl, 0xFF
        je      .gone
        mov     al, dl
        add     al, 'A'
        mov     [di + CDS.path], al
        mov     word [di + CDS.path + 1], ':\'
        mov     word [di + CDS.attr], 0x4000
        mov     [di + CDS.dpb], si
        mov     [di + CDS.dpb + 2], ds
        mov     word [di + CDS.rootofs], 2
        inc     dl
        cmp     dl, [lastdrive]
        jbe     .out
        mov     [lastdrive], dl
        jmp     short .out
.gone:  cmp     dl, [curdrive]          ; it was the current one
        jne     .out
        mov     byte [curdrive], 0
.out:   pop     es
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; The parameter blocks of the drives that exist, in a chain, and the count
linkdpbs:
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        mov     si, lol_dpb
        mov     di, [dpbs]
        mov     bx, [units]
        mov     cl, [slots]
        xor     ch, ch
        xor     dx, dx                  ; DH = drive, DL = our units
        mov     byte [nblock], ch
        mov     ax, 0xFFFF
        mov     [si], ax
        mov     [si + 2], ax
.link:  cmp     byte [bx + UNIT.bios], 0xFF
        je      .skip
        inc     byte [nblock]
        cmp     byte [bx + UNIT.bios], FOREIGN
        je      .foreign
        mov     dl, dh
        inc     dx
.foreign:
        mov     [si], di
        mov     [si + 2], ds
        lea     si, [di + DPB.next]
        mov     word [si], 0xFFFF
        mov     word [si + 2], 0xFFFF
.skip:  add     di, DPB_size
        add     bx, UNIT_size
        inc     dh
        loop    .link
        mov     [dev_block + 10], dl
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; Is a file open on drive AL? ZF clear if so. Keeps all but BX.
busy:   push    ax
        push    cx
        push    dx
        push    si
        push    es
        mov     ah, DPB_size
        mul     ah
        add     ax, [dpbs]
        mov     dx, ax
        push    ds
        pop     es
        mov     si, sft_table
.block: mov     cx, [es:si + 4]
        lea     bx, [si + 6]
        jcxz    .more
.entry: cmp     word [es:bx + SFT.refs], 0
        je      .next
        test    byte [es:bx + SFT.info], 0x80
        jnz     .next
        cmp     [es:bx + SFT.dev], dx
        jne     .next
        mov     ax, ds
        cmp     [es:bx + SFT.dev + 2], ax
        jne     .next
        or      sp, sp                  ; clears ZF
        jmp     short .out
.next:  add     bx, SFT_size
        loop    .entry
.more:  cmp     word [es:si], 0xFFFF
        je      .free
        les     si, [es:si]
        jmp     .block
.free:  cmp     ax, ax
.out:   pop     es
        pop     si
        pop     dx
        pop     cx
        pop     ax
        ret

; INT 2Fh AX=4C44h ('LD'): LionsDOS's own calls. BX = function:
;   0  installed? AX = 0, BX = version (BH major, BL minor)
;   1  ES:DI = list of the partitions, CX = count (PENT entries, defs.inc):
;      the drive letters from C: on. Carry and AX = 5 if a file is open on a
;      drive that would change; then nothing changes
;   2  DL = drive (0 = A:): forget what is known of its disk, for FORMAT.
;      Carry and AX = 15 (no such drive) or 5 (a file is open on it)
;   3  DL = drive: AL = BIOS disk (FF = none, FE = a loaded driver's), DX:CX
;      = first sector, SI:DI = sectors (0 = not known, as for floppies).
;      Carry and AX = 15 if DL is beyond the drive tables
;   4  DS:SI = a path: ES:DI = it complete, as the program sees it: the
;      drive as named, a SUBST's or JOIN's directory not resolved, as
;      MS-DOS's DIR shows it (AH=60h resolves them). Carry and AX on failure
;   5  ES:DI = the kernel's pointer to the first kernel module (docs/MODULES.md),
;      0:0 for none. LOADMOD and MODULE= link and unlink them
;   6  ES:DI = the table a DOS 5 gives Windows 3.0's DOS manager (data.asm),
;      for DOSMGRTB.KMD
;   7  CX:DX = LFN.KMD's handler of INT 21h AH=71h (0:0 = none): the table
;      below to ES:DI, AX = this code's segment
;   8  DL = drive, ES:SI = what it is to be: a PENT entry, its disk FE = a
;      block driver's drive (then its header, far, and its unit follow) or
;      FF = no drive. The letter must be free (its CDS) or such a driver's.
;      Carry and AX = 5 (a file is open on it) or 15. For IMGDISK.KMD

; What LFN.KMD uses of the kernel, in the order of utils/kmd.inc's struc
; LX: near routines in this segment (kretf a far return), then data
; Each virtual machine's own (INT 2Fh AX=4C44h BX=6): the console's state,
; the strategy and the link to upper memory, what is left of a line. Nothing
; of the swappable data area: Windows knows that itself, and a piece that
; overlaps another makes its VMM lose all before it on the same page
dm_inst:        dw con_column, 3, memstrat, 3, line_pos, 4, umb_head, 2, 0
lfn_tab:        dw 1                    ; this table's version
                dw kretf, canon, walk, select, dir_open, dir_next
                dw freeentry, dirty, flushall, fail, lookup, editentry
                dw functions, cdsptr, upcase
                dw lfnslots, pathbuf, name11, dentry, dentsec
                dw dentidx, dircount, dirclus, netdrv, isroot, dpb
                dw srchattr, curdrive, found_dev
LFN_WORDS       equ ($ - lfn_tab) / 2

lionsfn:
        cmp     bx, 8
        ja      .iret
        push    ds
        push    es
        push    bp
        mov     ds, [cs:dosds]
        cld
        mov     [l_ss], ss              ; run on the disk stack, as INT 25h
        mov     [l_sp], sp
        cli
        push    ds
        pop     ss
        mov     sp, disk_stack
        sti
        push    word [user_ss]          ; a critical error handler runs on
        push    word [user_sp]          ; the caller's stack
        mov     bp, [l_ss]
        mov     [user_ss], bp
        mov     bp, [l_sp]
        mov     [user_sp], bp
        push    bp
        push    word [l_ss]
        inc     byte [indos]
        mov     bp, [l_sp]
        shl     bx, 1
        call    [cs:bx + .calls]
        dec     byte [indos]            ; keeps the carry
        pop     word [l_ss]
        pop     word [l_sp]
        pop     word [user_sp]
        pop     word [user_ss]
        cli
        mov     ss, [l_ss]
        mov     sp, [l_sp]
        sti
        mov     bp, sp
        jc      .err
        and     byte [bp + 10], 0xFE
        jmp     short .out
.err:   or      byte [bp + 10], 1
.out:   pop     bp
        pop     es
        pop     ds
.iret:  iret
.calls: dw      .check, .rescan, .forget, .info, .seen
        dw      .modules, .dosmgr, .lfn, .attach

.seen:  push    di
        call    .caller
        mov     es, [es:bp + 4]         ; its DS
        call    canon
        pop     di
        jc      .ret
        call    .caller
        mov     es, [es:bp + 2]         ; its ES
        mov     al, [usrdrv]
        add     al, 'A'
        stosb
        mov     ax, ':\'
        stosw
        mov     si, [pathroot]          ; what is below the root
        cmp     byte [si], '\'
        jne     .copy
        inc     si
.copy:  lodsb
        stosb
        or      al, al
        jnz     .copy
        ret
.dosmgr: mov     di, dosmgr_tab
        mov     cx, dm_inst             ; and DX:CX = what each virtual
        mov     dx, cs                  ; machine has its own copy of: where,
        jmp     short .give             ; bytes, and 0 at the end
.lfn:   mov     [lfnhook], dx
        mov     [lfnhook + 2], cx
        call    .caller
        mov     es, [es:bp + 2]
        mov     si, lfn_tab
        mov     cx, LFN_WORDS
.word:  cs lodsw                        ; (not cs rep movsw: an 8086 forgets one
        stosw                           ; of two prefixes at an interrupt)
        loop    .word
        mov     ax, cs
        ret
.modules:
        mov     di, mod_head
.give:  call    .caller                 ; ES for the caller: on its stack
        mov     [es:bp + 2], ds
        ret
.caller:                                ; ES:BP = the caller's stack
        mov     es, [l_ss]
        mov     bp, [l_sp]
        ret

.attach:
        push    dx
        push    si
        call    flushall
        pop     si
        pop     dx
        jc      .ret
        mov     ax, E_DRIVE
        cmp     dl, [slots]
        cmc
        jc      .ret
        mov     al, dl
        call    busy
        mov     ax, E_ACCESS
        stc
        jnz     .ret
        call    .caller
        mov     es, [es:bp + 2]
        mov     al, UNIT_size
        mul     dl
        mov     bx, ax
        add     bx, [units]
        mov     al, dl
        mov     cl, [es:si + PENT_bios]
        call    newunit                 ; DI = its CDS
        cmp     cl, FOREIGN
        jne     .linked
        mov     di, [di + CDS.dpb]
        mov     ax, [es:si + PENT]
        mov     [di + DPB.dev], ax
        mov     ax, [es:si + PENT + 2]
        mov     [di + DPB.dev + 2], ax
        mov     al, [es:si + PENT + 4]
        mov     [di + DPB.unit], al
.linked:
        call    linkdpbs
        xor     ax, ax
        ret

.check: xor     ax, ax
        mov     bx, VERSION
        ret

.rescan:
        push    es
        push    di
        push    cx
        call    flushall
        pop     cx
        pop     di
        pop     es
        jc      .ret
        call    .caller                 ; the caller's ES is on its stack
        mov     es, [es:bp + 2]
        call    setparts
        jc      .ret
        xor     ax, ax
.ret:   ret

.forget:
        mov     al, dl
        call    drvexists
        jc      .ret
        call    cdsptr
        test    byte [bx + CDS.attr + 1], 0x30  ; SUBST or JOIN: its path is
        mov     ax, E_ACCESS                    ; not the root's
        stc
        jnz     .ret
        mov     al, dl
        call    busy
        mov     ax, E_ACCESS
        stc
        jnz     .ret
        call    flushall
        jc      .ret
        mov     al, dl
        mov     ah, DPB_size
        mul     ah
        add     ax, [dpbs]
        mov     di, ax
        call    dropbufs
        mov     byte [di + DPB.stale], 0xFF
        mov     al, dl
        call    cdsptr
        mov     byte [bx + CDS.path + 3], 0
        mov     word [bx + CDS.clus], 0
        xor     ax, ax
        ret

.info:  mov     al, dl
        mov     ax, E_DRIVE
        cmp     dl, [slots]
        cmc
        jc      .ret
        mov     al, UNIT_size
        mul     dl
        add     ax, [units]
        mov     bx, ax
        mov     al, [bx + UNIT.bios]
        mov     cx, [bx + UNIT.hidden]
        mov     dx, [bx + UNIT.hidden + 2]
        mov     di, [bx + UNIT.size]
        mov     si, [bx + UNIT.size + 2]
        clc
        ret
