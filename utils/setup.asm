; SPDX-License-Identifier: GPL-3.0-only
; SETUP: LionsDOS onto the first hard disk, from the diskette it is started
; from. Asks, then does the work with FDISK, FORMAT and SYS from there:
;
;   no partitions yet      one of the whole disk? (FDISK /ALL)
;   none for DOS           says so: room for one first, with FDISK
;   C: not formatted       FORMAT C:
;   C: formatted           install over what is there, or format first
;
; Then SYS C:, all the files of the diskette into C:\DOS, and CONFIG.SYS and
; AUTOEXEC.BAT where there are none (on a 286 or later with extended memory
; CONFIG.SYS loads XMS.KMD and DOS=HIGH, on a 386 also DOSMGRTB.KMD for
; Windows 3.0's 386 enhanced mode, and EMM386.KMD and MOUSE.KMD if wanted).
; Files already on C: stay, but for those of the same name in C:\DOS.
;
; SETUP /U, ours: updates the LionsDOS on C: from the directory SETUP.COM is
; in, a diskette, a directory or a mounted disk image: SYS from there, the
; files into C:\DOS (and NET's where NETSETUP put the network), CMDLITE.COM
; again as C:\COMMAND.COM if it was;
; CONFIG.SYS and AUTOEXEC.BAT stay, nothing is asked.
        cpu     8086
        org     0x100

BUFSIZE equ     0x4000                  ; for copying

        %include "help.inc"
start:
        helpopt 'SETUP', ' [/U]'
        cld
        mov     sp, stack_top
        mov     di, bss                 ; (DOS leaves it as it is)
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        mov     bx, stack_top + 15
        mov     cl, 4
        shr     bx, cl
        mov     ah, 0x4A                ; the rest for FDISK, FORMAT and SYS
        int     0x21
        call    dmainit
        call    say
        db      'LionsDOS Setup', 13, 10, 13, 10, 0
        mov     si, 0x81                ; /U
.arg:   lodsb
        cmp     al, 13
        je      .args
        cmp     al, '/'
        jne     .arg
        lodsb
        call    upper
        cmp     al, 'U'
        jne     .arg
        mov     byte [update], 1
        jmp     .arg
.args:  call    source
        cmp     byte [update], 0
        je      .new
        jmp     upgrade
.new:
        mov     byte [disk], 0x80
        mov     ah, 8                   ; a hard disk?
        mov     dl, 0x80
        int     0x13
        jc      .nodisk
        or      dl, dl
        jnz     .disk
.nodisk:
        call    say
        db      'There is no hard disk.', 13, 10, 0
        jmp     fail
.disk:  mov     al, cl
        and     ax, 0x3F
        mov     [spt], ax
        mov     al, dh
        xor     ah, ah
        inc     ax
        mov     [heads], ax
        xor     ax, ax
        xor     dx, dx
        mov     di, mbr
        call    readsec
        jnc     .read
        call    say
        db      'The hard disk cannot be read.', 13, 10, 0
        jmp     fail
.read:  cmp     word [mbr + 510], 0xAA55
        jne     .empty
        mov     si, mbr + 446 + 4       ; any partition? one for DOS?
        xor     cx, cx                  ; CL: any, CH: DOS
.entry: lodsb
        or      al, al
        jz      .next
        inc     cl
        mov     di, dostypes
        push    cx
        mov     cx, dostypes_end - dostypes
        repne   scasb
        pop     cx
        jne     .next
        inc     ch
.next:  add     si, 15
        cmp     si, mbr + 510
        jb      .entry
        or      ch, ch
        jnz     formatted
        or      cl, cl
        jz      .empty
        call    say
        db      'The hard disk has partitions, but none for DOS. Make room for one', 13, 10
        db      'with FDISK, then start SETUP again.', 13, 10, 0
        jmp     fail
.empty: call    say
        db      'The hard disk has no partitions yet.', 13, 10
        db      'Make all of it one for LionsDOS (Y/N)? ', 0
        call    yesno
        jnz     quit
        mov     si, p_fdisk
        mov     di, t_all
        mov     byte [quiet], 1         ; (its questions answer themselves)
        call    run
        mov     byte [quiet], 0
        jnc     .made
        call    say
        db      'FDISK could not make the partition.', 13, 10, 0
        jmp     fail
.made:  call    say
        db      'C: is made.', 13, 10, 0
        jmp     format

; Is C: formatted? Then over it, or format first
formatted:
        call    space
        jc      format
        call    say
        db      'C: has ', 0
        call    putmb
        call    say
        db      ' MB, ', 0
        mov     ax, [free]
        call    putmb
        call    say
        db      ' MB of them free.', 13, 10, 13, 10
        db      '  1  install over what is there: the files on it stay', 13, 10
        db      '  2  format C: first: everything on it is lost', 13, 10
        db      '  3  quit', 13, 10, 13, 10
        db      'Which (1-3)? ', 0
.ask:   call    getline
        lodsb
        call    upper
        cmp     al, '1'
        je      install
        cmp     al, '2'
        je      format.go
        cmp     al, '3'
        je      quit
        cmp     al, 'Q'                 ; (the end of input)
        je      quit
        jmp     .ask

format: call    say
        db      'C: is not formatted yet.', 13, 10, 0
.go:    mov     si, p_format
        mov     di, t_format
        call    run
        jc      .not
        call    space
        jnc     install
.not:   call    say
        db      'C: was not formatted.', 13, 10, 0
        jmp     fail

install:
        call    say
        db      13, 10, 'Making C: start LionsDOS', 13, 10, 0
        mov     si, p_sys
        mov     di, t_sys
        call    run
        jnc     .dir
        call    say
        db      'SYS did not work.', 13, 10, 0
        jmp     fail
.dir:   call    copyall
.config0:
        call    shell
        call    memory
        call    mouse
        mov     di, buf                 ; CONFIG.SYS, piece by piece
        call    cpu286                  ; with extended memory: XMS too
        jc      .files
        mov     si, c_xms
        call    copyz
        cmp     byte [emm], '2'
        jb      .high                   ; (0: not asked)
        mov     si, c_emm
        call    copyz
        mov     si, c_noems
        cmp     byte [emm], '2'
        je      .option
        mov     si, c_ram
.option:
        call    copyz
.high:  mov     si, c_high
        call    copyz
        cmp     byte [emm], '2'
        jb      .crlf
        mov     si, c_umb
        call    copyz
.crlf:  mov     si, c_crlf
        call    copyz
.files: mov     si, c_config
        call    copyz
        call    cpu286
        jc      .mouse
        call    cpu386                  ; and on a 386 what Windows needs,
        jc      .mouse                  ; behind DOS=UMB: it goes up there
        mov     si, c_dosmgr
        call    copyz
.mouse: mov     si, c_mouse
        call    copyz
        mov     si, buf
        mov     dx, n_config
        call    newfile
        mov     si, c_auto
        mov     dx, n_auto
        call    newfile
        call    say
        db      13, 10, 'LionsDOS is on C:. Take the diskette out and restart the PC.', 13, 10, 0
        mov     ax, 0x4C00
        int     0x21

quit:   call    say
        db      'Nothing was changed.', 13, 10, 0
fail:   mov     ax, 0x4C01
        int     0x21

; The diskette's files into C:\DOS
copyall:
        mov     dx, dosdir              ; C:\DOS (there already: fine)
        mov     ah, 0x39
        int     0x21
        call    say
        db      13, 10, 'Copying the files to C:\DOS', 13, 10, 0
        mov     byte [column], 5
        mov     di, [srcend]            ; all of the diskette's
        mov     si, allfiles
        call    copyz
        mov     dx, fname
        mov     ah, 0x1A
        int     0x21
        mov     dx, path
        xor     cx, cx                  ; plain files
        mov     ah, 0x4E
.each:  int     0x21
        jc      .copied
        call    copy
        mov     ah, 0x4F
        jmp     .each
.copied:
        cmp     byte [column], 5        ; the last line's end
        je      .ret
        call    nl
.ret:   ret

; ---- SETUP /U -------------------------------------------------------------

upgrade:
        mov     dx, n_kernel            ; LionsDOS on C:?
        mov     ax, 0x4300
        int     0x21
        jnc     .there
        call    say
        db      'There is no LionsDOS on C: to update.', 13, 10, 0
        jmp     fail
.there: mov     si, path                ; not from C:\DOS itself
        mov     di, dosdir
.cmp:   lodsb
        call    upper
        mov     ah, [di]
        inc     di
        or      ah, ah
        jz      .end
        cmp     al, ah
        je      .cmp
        jmp     short .lite
.end:   cmp     al, '\'
        jne     .lite
        cmp     si, [srcend]
        jne     .lite
        call    say
        db      'Start SETUP /U from the new LionsDOS, not from C:\DOS.', 13, 10, 0
        jmp     fail
.lite:  mov     dx, fname               ; CMDLITE.COM as COMMAND.COM: of
        mov     ah, 0x1A                ; the same size
        int     0x21
        mov     dx, n_shell
        call    size
        mov     bx, ax
        mov     cx, dx
        mov     dx, n_lite
        call    size
        jc      .sys
        cmp     ax, bx
        jne     .sys
        cmp     dx, cx
        jne     .sys
        mov     byte [lite], 1
.sys:   mov     di, t_upd               ; SYS dir C:
        mov     si, path
        mov     cx, [srcend]
        dec     cx                      ; (without its \)
        sub     cx, si
        rep     movsb
        mov     si, t_sys2
        call    copyz
        call    say
        db      'Updating LionsDOS on C:', 13, 10, 0
        mov     si, p_sys
        mov     di, t_upd
        call    run
        jnc     .files
        call    say
        db      'SYS did not work.', 13, 10, 0
        jmp     fail
.files: call    copyall
        call    network
        cmp     byte [lite], 0
        je      .done
        mov     dx, n_lite
        mov     bx, n_shell
        call    copyfile
.done:  call    say
        db      13, 10, 'LionsDOS on C: is updated. Restart the PC.', 13, 10, 0
        mov     ax, 0x4C00
        int     0x21

; Where NETSETUP put the network (C:\DOS\TCPIP.KMD), its files too, from
; the folder NET beside SETUP.COM (on the disks of 1.2 and 1.44 MB): all but
; its README.TXT
network:
        mov     dx, n_tcpip
        mov     ax, 0x4300
        int     0x21
        jc      .ret
        mov     di, [srcend]
        mov     si, netdir
        call    copyz
        mov     dx, path
        mov     ax, 0x4300
        int     0x21
        jc      .ret
        test    cl, 0x10
        jz      .ret
        mov     al, '\'
        stosb
        mov     [srcend], di
        mov     byte [net], 1
        jmp     copyall
.ret:   ret

; DX:AX = the size of file DX (fname is the DTA); carry if there is none
size:   xor     cx, cx
        mov     ah, 0x4E
        int     0x21
        jc      .ret
        mov     ax, [fname + 26]
        mov     dx, [fname + 28]
.ret:   ret

; ---- the diskette ---------------------------------------------------------

; path = the directory SETUP.COM is in, [srcend] where the name goes;
; refuses C:
source: mov     es, [0x2C]              ; the environment, then its name
        xor     di, di
        xor     al, al
.var:   mov     cx, 0xFFFF
        repne   scasb
        cmp     [es:di], al
        jne     .var
        lea     si, [di + 3]
        push    ds
        push    es
        pop     ds
        pop     es
        mov     di, path
        mov     bx, di
.name:  lodsb
        stosb
        cmp     al, '\'
        jne     .end
        mov     bx, di                  ; behind the last backslash
.end:   or      al, al
        jnz     .name
        push    es
        pop     ds
        mov     [srcend], bx
        cmp     byte [update], 0        ; SETUP /U: from anywhere
        jne     .ret
        mov     al, [path]
        call    upper
        cmp     al, 'C'
        jne     .ret
        call    say
        db      'Start SETUP from the LionsDOS diskette, not from C:.', 13, 10, 0
        jmp     fail
.ret:   ret

; ---- the tools ------------------------------------------------------------

; Program SI of the diskette with the command tail DI ([quiet]: its output
; to NUL). Carry if it cannot start or its errorlevel is not 0
run:    push    di
        mov     di, [srcend]
        call    copyz
        pop     si
        mov     byte [tail + 1], ' '
        mov     di, tail + 2
        call    copyz
        mov     byte [di], 13
        mov     ax, di
        sub     ax, tail + 1
        mov     [tail], al
        cmp     byte [quiet], 0
        je      .exec
        mov     ah, 0x45                ; standard output to NUL, for now
        mov     bx, 1
        int     0x21
        mov     [saved], ax
        mov     dx, nul
        mov     ax, 0x3D01
        int     0x21
        jc      .exec
        mov     bx, ax
        mov     cx, 1
        mov     ah, 0x46
        int     0x21
        mov     ah, 0x3E
        int     0x21
.exec:  mov     [pb + 4], cs
        mov     [pb + 8], cs
        mov     [pb + 12], cs
        mov     [stack], sp
        mov     dx, path
        mov     bx, pb
        mov     ax, 0x4B00
        int     0x21
        cli
        push    cs
        pop     ss
        mov     sp, [cs:stack]
        sti
        push    cs
        pop     ds
        push    cs
        pop     es
        cld
        pushf
        cmp     byte [quiet], 0
        je      .back
        mov     bx, [saved]             ; standard output back
        mov     cx, 1
        mov     ah, 0x46
        int     0x21
        mov     ah, 0x3E
        int     0x21
.back:  popf
        jc      .ret
        mov     ah, 0x4D
        int     0x21
        cmp     al, 1                   ; carry if 0
        cmc
.ret:   ret

; ---- C: --------------------------------------------------------------------

; Carry if C: is not formatted; else AX = its MB, [free] the MB free
space:  mov     ax, 0x3524              ; not formatted: an error, not a
        int     0x21                    ; question
        push    es
        push    bx
        mov     dx, fail24
        mov     ax, 0x2524
        int     0x21
        mov     ah, 0x36
        mov     dl, 3
        int     0x21
        mov     [total], dx
        pop     dx
        pop     ds
        push    ax
        mov     ax, 0x2524
        int     0x21
        pop     ax
        push    cs
        pop     ds
        push    cs
        pop     es
        cmp     ax, 0xFFFF
        je      .no
        mul     cx                      ; bytes a cluster
        mov     cl, 10
        shr     ax, cl                  ; KB a cluster (2 to 32 on a hard
        mov     cx, ax                  ; disk)
        mul     bx
        call    .mb
        mov     [free], ax
        mov     ax, cx
        mul     word [total]
        call    .mb
        clc
        ret
.no:    stc
        ret
.mb:    mov     bx, 1024                ; DX:AX KB to AX MB
        jmp     divw

fail24: mov     al, 3                   ; INT 24h: fail
        iret

putmb:  push    ax
        call    putdecw
        pop     ax
        ret

; The file at fname (a DTA) from the diskette into C:\DOS
copy:   mov     si, fname + 30
        mov     di, skip                ; not these: SYS has put the
.skip:  mov     cl, [di]                ; system in the root
        xor     ch, ch
        inc     di
        push    si
        repe    cmpsb
        pop     si
        je      copyfile.ret
        add     di, cx
        cmp     di, skip_end
        jb      .skip
        cmp     byte [net], 0           ; NET's README.TXT
        je      .list
        mov     di, readme
        mov     cx, 11
        push    si
        repe    cmpsb
        pop     si
        je      copyfile.ret
.list:
        call    puts                    ; five a line, 16 places each
        mov     di, si
        mov     cx, 0xFFFF
        xor     al, al
        repne   scasb
        add     cx, 16 + 1
        call    spaces
        dec     byte [column]
        jnz     .name
        call    nl
        mov     byte [column], 5
.name:  mov     di, [srcend]
        call    copyz
        mov     si, fname + 30
        mov     di, dosdir_end
        mov     al, '\'
        stosb
        call    copyz
        mov     dx, path
        mov     bx, dosdir
; File DX to file BX, with its date and time; says so and fails if it cannot
copyfile:
        push    bx
        mov     ax, 0x3D00
        int     0x21
        pop     dx
        jc      .bad
        mov     [h_in], ax
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        jc      .bad
        mov     [h_out], ax
.block: mov     bx, [h_in]
        mov     cx, BUFSIZE
        mov     dx, buf
        mov     ah, 0x3F
        int     0x21
        jc      .bad
        or      ax, ax
        jz      .done
        mov     cx, ax
        mov     bx, [h_out]
        mov     ah, 0x40
        int     0x21
        jc      .bad
        cmp     ax, cx
        je      .block
        call    say
        db      'C: is full.', 13, 10, 0
        jmp     fail
.done:  mov     bx, [h_in]              ; its date and time
        mov     ax, 0x5700
        int     0x21
        mov     bx, [h_out]
        mov     ax, 0x5701
        int     0x21
        mov     ah, 0x3E
        int     0x21
        mov     bx, [h_in]
        mov     ah, 0x3E
        int     0x21
.ret:   ret
.bad:   call    say
        db      'This file cannot be copied.', 13, 10, 0
        jmp     fail

; Which shell as C:\COMMAND.COM: SYS has put the full one there, CMDLITE.COM
; is suggested on an 8088 or 8086. Both stay in C:\DOS.
shell:  mov     dx, n_lite              ; (a diskette without it: no question)
        mov     ax, 0x4300
        int     0x21
        jc      .ret
        mov     bl, '1'
        call    cpu186
        jnc     .known
        inc     bx
.known: mov     [pick], bl
.ask:   call    say
        db      13, 10, 'Which shell?', 13, 10, 13, 10
        db      '  1  COMMAND.COM: long names (with LFN.KMD), Windows 2000', "'", 's FOR', 13, 10
        db      '  2  CMDLITE.COM: as MS-DOS 5', "'", 's, for little memory: it needs 9 KB', 13, 10
        db      '     less to start, and is 4 KB smaller', 13, 10, 0
        mov     al, '2'
        call    choose
        jc      .ask
        cmp     al, '2'
        jne     .ret
        mov     dx, n_lite
        mov     bx, n_shell
        jmp     copyfile
.ret:   ret

; EMM386.KMD in CONFIG.SYS? Asked as for the mouse, on a 386 with 1 MB of
; extended memory or more. [emm] = '2' for NOEMS, '3' for RAM. Not
; suggested: some programs want the processor for themselves
memory: mov     dx, n_emm
        call    wanted
        jc      .ret
        call    cpu286
        jc      .ret
        cmp     ax, 1024
        jb      .ret
        call    cpu386
        jc      .ret
        mov     byte [pick], '1'
.ask:   call    say
        db      13, 10, 'Load EMM386.KMD, which gives drivers and resident programs memory above', 13, 10
        db      '640 KB?', 13, 10, 13, 10
        db      '  1  no: a few programs do not run with it', 13, 10
        db      '  2  yes (NOEMS)', 13, 10
        db      '  3  yes, and expanded memory (EMS) for programs (RAM)', 13, 10, 0
        mov     al, '3'
        call    choose
        jc      .ask
        mov     [emm], al
.ret:   ret

; "Which (1-AL, Enter for [pick])?": AL = the answer, carry if it is none
choose: mov     [last], al
        call    say
        db      13, 10, 'Which (1-', 0
        mov     al, [last]
        call    putc
        call    say
        db      ', Enter for ', 0
        mov     al, [pick]
        call    putc
        call    say
        db      ')? ', 0
        call    getline
        mov     al, [pick]
        jz      .ok
        lodsb
        cmp     al, '1'
        jb      .ret
        cmp     [last], al
.ret:   ret
.ok:    clc
        ret

; Carry unless the diskette had the file DX, and C: has no CONFIG.SYS yet
wanted: mov     ax, 0x4300
        int     0x21
        jc      .ret
        mov     dx, n_config
        mov     ax, 0x4300
        int     0x21
        cmc
.ret:   ret

; MOUSE.KMD in CONFIG.SYS? Asked only if there is none yet, as one that is
; there stays, and if the diskette had the driver
mouse:  mov     dx, n_mouse
        call    wanted
        jc      .ret
        call    say
        db      13, 10, 'Load the mouse driver, MOUSE.KMD, at each start (Y/N)? ', 0
        call    yesno
        je      .ret
        mov     byte [c_mouse], 0       ; the text ends before it
.ret:   ret

; File DX in the root of C: with the text at SI, if there is none
newfile:
        push    si
        mov     ax, 0x4300
        int     0x21
        pop     si
        jnc     .there
        push    si
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        pop     si
        jc      .ret
        mov     bx, ax
        mov     dx, si
        mov     di, si
        xor     al, al
        mov     cx, 0xFFFF
        repne   scasb
        not     cx
        dec     cx
        mov     ah, 0x40
        int     0x21
        mov     ah, 0x3E
        int     0x21
.ret:   ret
.there: mov     si, dx
        call    puts
        call    say
        db      ' is there already, and stays: add C:\DOS to its PATH yourself', 13, 10
        db      'if it lacks it.', 13, 10, 0
        ret

; Carry unless the CPU is a 286 or later with extended memory
cpu286: pushf
        pop     ax
        and     ah, 0x0F                ; an 8086 keeps the top four bits set
        push    ax
        popf
        pushf
        pop     ax
        and     ah, 0xF0
        cmp     ah, 0xF0
        je      .no
        mov     ah, 0x88
        clc
        int     0x15
        jc      .no
        cmp     ax, 64                  ; (the HMA at least)
        jb      .no
        clc
        ret
.no:    stc
        ret

; Carry if the CPU is an 8088 or 8086 (or a V20 or V30, which shift as
; they do): they take the whole count, an 80186 and later only 5 bits of it
cpu186: mov     ax, 1
        mov     cl, 33
        shl     ax, cl
        cmp     ax, 1                   ; 2 from a 186, 0 from an 8086
        ret

; After cpu286: a 386? Only it lets a program set IOPL and NT (bits 12-14
; of FLAGS) in real mode. CF set if not.
cpu386: pushf
        pushf
        pop     ax
        or      ah, 0x70
        push    ax
        popf
        pushf
        pop     ax
        popf
        test    ah, 0x70
        jnz     .yes
        stc
        ret
.yes:   clc
        ret

; SI to DI with its 0; DI on the 0
copyz:  lodsb
        stosb
        or      al, al
        jnz     copyz
        dec     di
        ret

; MS-DOS's FAT types, and the extended partitions logical drives are in
dostypes:       db 1, 4, 6, 5
dostypes_end:

p_fdisk:        db 'FDISK.COM', 0
p_format:       db 'FORMAT.COM', 0
p_sys:          db 'SYS.COM', 0
t_all:          db '/ALL', 0
t_format:       db 'C: /V:LIONSDOS', 0
t_sys:          db 'C:', 0
t_sys2:         db ' C:', 0
n_kernel:       db 'C:\LIONSDOS.SYS', 0
n_tcpip:        db 'C:\DOS\TCPIP.KMD', 0
netdir:         db 'NET', 0
readme:         db 'README.TXT', 0
nul:            db 'NUL', 0
allfiles:       db '*.*', 0
skip:           db 13, 'LIONSDOS.SYS', 0
                db 10, 'SETUP.COM', 0
                db 11, 'CONFIG.SYS', 0
                db 13, 'AUTOEXEC.BAT', 0
skip_end:
dosdir:         db 'C:\DOS', 0
dosdir_end:     equ $ - 1
                times 13 db 0           ; \ and the name, as it is copied
n_lite:         db 'C:\DOS\CMDLITE.COM', 0
n_shell:        db 'C:\COMMAND.COM', 0
n_mouse:        db 'C:\DOS\MOUSE.KMD', 0
n_config:       db 'C:\CONFIG.SYS', 0
n_auto:         db 'C:\AUTOEXEC.BAT', 0
n_emm:          db 'C:\DOS\EMM386.KMD', 0
c_xms:          db 'MODULE=C:\DOS\XMS.KMD', 13, 10, 0
c_emm:          db 'MODULE=C:\DOS\EMM386.KMD ', 0
c_noems:        db 'NOEMS', 13, 10, 0
c_ram:          db 'RAM', 13, 10, 0
c_high:         db 'DOS=HIGH', 0
c_umb:          db ',UMB', 0
c_crlf:         db 13, 10, 0
c_config:       db 'FILES=30', 13, 10
                db 'BUFFERS=20', 13, 10, 0
c_dosmgr:       db 'MODULE=C:\DOS\DOSMGRTB.KMD', 13, 10, 0
c_mouse:        db 'MODULE=C:\DOS\MOUSE.KMD', 13, 10, 0
c_auto:         db '@ECHO OFF', 13, 10
                db 'PROMPT $P$G', 13, 10
                db 'PATH C:\DOS', 13, 10, 0
pb:             dw 0, tail, 0, 0x5C, 0, 0x6C, 0

        %include "lib.inc"

section .bss
bss:
disk:           resb 1
quiet:          resb 1
column:         resb 1
s_cmd:          resb 1
pick:           resb 1                  ; what Enter answers
last:           resb 1                  ; the last answer there is
emm:            resb 1                  ; EMM386.KMD: '2' NOEMS, '3' RAM
update:         resb 1                  ; /U
lite:           resb 1                  ; C:\COMMAND.COM was CMDLITE.COM
net:            resb 1                  ; copying NET's files
t_upd:          resb 128                ; SYS's: the source and C:
spt:            resw 1
heads:          resw 1
dmabuf:         resw 1
srcend:         resw 1
saved:          resw 1
stack:          resw 1
free:           resw 1
total:          resw 1
h_in:           resw 1
h_out:          resw 1
numbuf:         resb 11
numend:         resb 1
linebuf:        resb 82
tail:           resb 128
path:           resb 128
fname:          resb 43                 ; the DTA
mbr:            resb 512
bss_end:
dmabufs:        resb 1024
buf:            resb BUFSIZE
                resb 512
stack_top:
