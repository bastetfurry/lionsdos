; SPDX-License-Identifier: GPL-3.0-only
; INT 21h entry, dispatch and exit.

int21_entry:
        cli                             ; also when CALL 5 or Ctrl-C come here
        cld
%ifdef TRACE                            ; nasm -DTRACE: each call's AX and BX to
        push    ax                      ; QEMU's debug port E9h, for finding out
        push    dx                      ; what a program asks
        mov     dx, 0xE9
        push    ax
        mov     al, ah
        out     dx, al
        pop     ax
        out     dx, al
        mov     al, bl
        out     dx, al
        mov     al, bh
        out     dx, al
        pop     dx
        pop     ax
%endif
        cmp     ah, 0x71
        ja      int21_exit.unknown
        push    es
        push    ds
        push    bp
        push    di
        push    si
        push    dx
        push    cx
        push    bx
        push    ax
        mov     ds, [cs:dosds]
        ; these must work at any time, even inside a critical error handler
        cmp     ah, 0x33
        je      int21_exit.quick33
        cmp     ah, 0x50
        je      int21_exit.set_psp
        cmp     ah, 0x51
        je      int21_exit.get_psp
        cmp     ah, 0x62
        je      int21_exit.get_psp

        inc     byte [indos]
        mov     [entry_ax], ax          ; for SHARE
        mov     word [xopen], 0         ; and sharerr
        mov     byte [netfail], 0
        mov     cx, [user_ss]           ; a nested call must not lose these
        mov     dx, [user_sp]
        mov     bx, ss
        mov     si, sp
        mov     [user_ss], bx
        mov     [user_sp], si
        mov     di, err_stack           ; a critical error handler may ask
        cmp     byte [criterr], 0       ; for more than 01h-0Ch (30h, 59h):
        jne     .switch                 ; the disk stack is still in use
        mov     di, disk_stack
        cmp     ah, 0x0C
        ja      .switch
        or      ah, ah
        jz      .switch
        mov     di, char_stack
.switch:
        mov     ax, ds
        mov     ss, ax
        mov     sp, di
        sti
        push    cx
        push    dx
        mov     dx, [cur_psp]
        mov     [share_psp], dx
        mov     es, dx
        mov     [es:PSP.stack], si
        mov     [es:PSP.stack + 2], bx
        sub     sp, R_size
        mov     di, sp
        mov     bp, sp
        mov     es, ax
        mov     ds, bx
        mov     cx, R_size / 2
        rep     movsw
        mov     ds, ax

        mov     bx, .done
        push    bx
        mov     bl, [bp + R.ax + 1]
        xor     bh, bh
        shl     bx, 1
        push    word [cs:bx + functions]
        mov     es, [bp + R.ds]
        mov     ax, [bp + R.ax]
        mov     bx, [bp + R.bx]
        mov     cx, [bp + R.cx]
        mov     dx, [bp + R.dx]
        mov     si, [bp + R.si]
        mov     di, [bp + R.di]
        ret                             ; into the handler

.done:  cli
        cld
        les     di, [user_sp]
        mov     si, bp
        mov     cx, R_size / 2
        rep     movsw
        mov     sp, si
        mov     bx, [user_sp]
        mov     ax, [user_ss]
        pop     word [user_sp]
        pop     word [user_ss]
        dec     byte [indos]
        mov     ss, ax
        mov     sp, bx
int21_exit:
        pop     ax
        pop     bx
        pop     cx
        pop     dx
        pop     si
        pop     di
        pop     bp
        pop     ds
        pop     es
        iret

.quick33:
        call    fn_break
        jmp     short .quick_out
.set_psp:
        mov     [cur_psp], bx
        jmp     int21_exit
.get_psp:
        mov     bx, [cur_psp]
.quick_out:                             ; returns AX, BX and DX
        mov     bp, sp
        mov     [bp + R.ax], ax
        mov     [bp + R.bx], bx
        mov     [bp + R.dx], dx
        jmp     int21_exit
.unknown:
        xor     al, al
        iret

; Ways to leave a handler
ok_ax:  mov     [bp + R.ax], ax
ok:     and     byte [bp + R.fl], 0xFE
        ret

fail:   cmp     ax, E_NET               ; a call that knows no redirector
        jne     .set
        mov     ax, E_ACCESS
.set:   push    ax
        call    neterr                  ; AH=59h tells the real one
        mov     [bp + R.ax], ax
        pop     ax
        or      byte [bp + R.fl], 1
        push    ax
        cmp     al, E_ACCESS            ; SHARE's: AH=59h tells which
        jne     .code
        cmp     byte [sharerr], 0
        je      .code
        mov     al, [sharerr]
.code:  mov     [errcode], ax
        mov     bx, errinfo - 4         ; class, action, locus for AH=59h
.find:  add     bx, 4
        cmp     byte [cs:bx], 0
        je      .found
        cmp     [cs:bx], al
        jne     .find
.found: mov     ax, [cs:bx + 1]
        mov     [errclass], al
        mov     [erraction], ah
        mov     al, [cs:bx + 3]
        mov     [errlocus], al
        pop     ax
        stc
        ret

errinfo:        ; error, class, action, locus
        db      E_FUNC,    7, 4, 1
        db      E_NOFILE,  8, 3, 2
        db      E_NOPATH,  8, 3, 2
        db      E_HANDLES, 1, 4, 1
        db      E_ACCESS,  3, 3, 2
        db      E_HANDLE,  7, 4, 1
        db      E_MCB,     7, 5, 5
        db      E_MEMORY,  1, 4, 5
        db      E_BLOCK,   7, 4, 5
        db      E_FORMAT,  9, 3, 1
        db      E_MODE,    7, 4, 1
        db      E_DRIVE,   8, 3, 2
        db      E_CURDIR,  3, 3, 2
        db      E_DEVICE,  13, 4, 2
        db      E_NOMORE,  8, 3, 2
        db      E_FULL,    1, 4, 2
        db      E_EXISTS,  12, 3, 2
        db      E_SHARE,   10, 2, 2
        db      E_LOCK,    10, 2, 2
        db      0,         13, 5, 1

fn_invalid:
        mov     ax, E_FUNC
        jmp     fail
fn_none:                                ; old calls just report AL = 0
        mov     byte [bp + R.ax], 0
        ret

; 71: long file names, if LFN.KMD is loaded (docs/MODULES.md); else AX =
; 7100h and carry, as Windows 95 without them
fn_lfn: cmp     word [lfnhook + 2], 0
        je      .none
        call    far [lfnhook]
        ret
.none:  or      byte [bp + R.fl], 1
        jmp     fn_none

functions:
        dw fn_exit0,    fn_getche,  fn_putch,   fn_auxin        ; 00
        dw fn_auxout,   fn_prnout,  fn_dircon,  fn_rawin
        dw fn_getch,    fn_puts,    fn_gets,    fn_constat
        dw fn_flushin,  fn_reset,   fn_setdrv,  fcb_open
        dw fcb_close,   fcb_first,  fcb_next,   fcb_delete      ; 10
        dw fcb_seqread, fcb_seqwrite, fcb_create, fcb_rename
        dw fn_none,     fn_getdrv,  fn_setdta,  fn_curalloc
        dw fn_alloc,    fn_none,    fn_none,    fn_curdpb
        dw fn_none,     fcb_ranread, fcb_ranwrite, fcb_filesize ; 20
        dw fcb_setran,  fn_setvec,  fn_newpsp,  fcb_blkread
        dw fcb_blkwrite, fn_parse,   fn_getdate, fn_setdate
        dw fn_gettime,  fn_settime, fn_verify,  fn_getdta
        dw fn_version,  fn_keep,    fn_getdpb,  fn_none         ; 30
        dw fn_indos,    fn_getvec,  fn_free,    fn_switchar
        dw fn_country,  fn_mkdir,   fn_rmdir,   fn_chdir
        dw fn_create,   fn_open,    fn_close,   fn_read
        dw fn_write,    fn_unlink,  fn_seek,    fn_attr         ; 40
        dw fn_ioctl,    fn_dup,     fn_dup2,    fn_getcwd
        dw fn_malloc,   fn_mfree,   fn_mresize, fn_exec
        dw fn_exit,     fn_wait,    fn_first,   fn_next
        dw fn_none,     fn_none,    fn_lol,     fn_none         ; 50
        dw fn_getver,   fn_mkpsp,   fn_rename,  fn_fdate
        dw fn_strategy, fn_exterr,  fn_temp,    fn_mknew
        dw fn_lock,     fn_sda,     fn_mname,   fn_invalid
        dw fn_truename, fn_none,    fn_none,    fn_dbcs         ; 60
        dw fn_none,     fn_nls,     fn_codepage, fn_sethandles
        dw fn_commit,   fn_media,   fn_invalid, fn_none
        dw fn_extopen,  fn_none,    fn_none,    fn_none
        dw fn_none,     fn_lfn
%if $ - functions != 0x72 * 2
%error INT 21h table has the wrong length
%endif

; CALL 5 arrives through a jump at INT 30h with a far return address on top
; of a near one: turn that into an INT 21h frame, function number in CL.
; All registers but AH reach the function, as in MS-DOS.
cpm_entry:
        push    bp
        mov     bp, sp
        push    ax
        mov     ax, [bp + 6]            ; where CALL 5 returns to, in place
        mov     [bp + 2], ax            ; of the offset within the PSP
        pushf
        pop     ax
        mov     [bp + 6], ax
        pop     ax
        pop     bp
        cmp     cl, 0x24
        ja      .bad
        mov     ah, cl
        jmp     int21_entry
.bad:   xor     al, al
        iret
