; SPDX-License-Identifier: GPL-3.0-only
; Small system calls: version, vectors, date and time, settings.

fn_version:                             ; 30
        mov     word [bp + R.ax], 0x0005
        mov     word [bp + R.bx], 0     ; OEM number, like MS-DOS
        mov     word [bp + R.cx], 0
        ret

fn_break:                               ; 33, also runs on the caller's stack
        cmp     al, 1
        jb      .get
        je      .set
        cmp     al, 5
        je      .drive
        cmp     al, 6
        je      .version
        mov     al, 0xFF
        ret
.get:   mov     dl, [breakflag]
        ret
.set:   and     dl, 1
        mov     [breakflag], dl
        ret
.drive: mov     dl, [bootdrive]
        ret
.version:
        mov     bx, 0x0005
        xor     dl, dl
        mov     dh, [in_hma]            ; 10h: DOS=HIGH, in the HMA
        ret

fn_setvec:                              ; 25: DS:DX
        xor     ah, ah
        shl     ax, 1
        shl     ax, 1
        mov     di, ax
        mov     bx, es
        xor     ax, ax
        mov     es, ax
        cli
        mov     [es:di], dx
        mov     [es:di + 2], bx
        sti
        ret
fn_getvec:                              ; 35
        xor     ah, ah
        shl     ax, 1
        shl     ax, 1
        mov     di, ax
        xor     ax, ax
        mov     es, ax
        les     ax, [es:di]
        mov     [bp + R.bx], ax
        mov     [bp + R.es], es
        ret

fn_setdta:                              ; 1A
        mov     [dta], dx
        mov     [dta + 2], es
        ret
fn_getdta:                              ; 2F
        les     ax, [dta]
        mov     [bp + R.bx], ax
        mov     [bp + R.es], es
        ret
fn_indos:                               ; 34
        mov     word [bp + R.bx], indos
        mov     [bp + R.es], ds
        ret
fn_lol:                                 ; 52
        mov     word [bp + R.bx], lol
        mov     [bp + R.es], ds
        ret

fn_sda: cmp     al, 6                   ; 5D06
        jne     fn_invalid
        mov     [bp + R.ds], ds
        mov     word [bp + R.si], sda
        mov     word [bp + R.cx], (sda_end - bss_begin) + (data_end - sda)
        mov     word [bp + R.dx], SDA_ALWAYS
        jmp     ok

fn_verify:                              ; 2E
        and     al, 1
        mov     [verify], al
        ret
fn_getver:                              ; 54
        mov     al, [verify]
        mov     [bp + R.ax], al
        ret

fn_switchar:                            ; 37
        cmp     al, 1
        jb      .get
        je      .set
        mov     byte [bp + R.ax], 0xFF
        ret
.get:   mov     al, [switchar]
        mov     [bp + R.dx], al
        mov     byte [bp + R.ax], 0
        ret
.set:   mov     [switchar], dl
        mov     byte [bp + R.ax], 0
        ret

; 5E00h and 5E01h: get and set the machine name. Kept by DOS itself, as in
; MS-DOS: without a network, 5E00h still answers (no name), and a program
; such as Windows 3.0's Setup that gets an error takes it for a network.
fn_mname:
        cmp     al, 1
        ja      fn_invalid
        mov     si, mname
        mov     di, dx                  ; ES = the caller's DS
        je      .set
        mov     cx, 8
        rep     movsw
        mov     ax, [mname_cx]
        mov     [bp + R.cx], ax
        jmp     short .ok
.set:   mov     [mname_cx], cx
        push    es
        pop     ds
        mov     es, [cs:dosds]
        xchg    si, di
        mov     cx, 15
        rep     movsb
        push    es
        pop     ds
.ok:    xor     ax, ax
        jmp     ok_ax

fn_country:                             ; 38
        cmp     dx, 0xFFFF
        je      .set
        cmp     al, 1
        ja      .bad
        mov     si, curinfo
        mov     di, dx
        mov     cx, 17
        rep     movsw
        mov     ax, 1
        mov     [bp + R.bx], ax
        jmp     ok_ax
.set:   cmp     al, 1
        ja      .bad
        jmp     ok
.bad:   mov     ax, E_NOFILE
        jmp     fail

; AH=65h: country tables. The United States, code page 437 only.
fn_nls: cmp     al, 0x20
        jae     .char
        cmp     bx, 0xFFFF              ; code page
        je      .country
        cmp     bx, 437
        jne     .func
.country:
        cmp     dx, 0xFFFF
        je      .which
        cmp     dx, 1
        jne     .func
.which: cmp     cx, 5
        jb      .func
        mov     es, [bp + R.es]
        cmp     al, 1
        je      .info
        mov     bl, al                  ; 2..7: where a table is
        xor     bh, bh
        sub     bx, 2
        jb      .func
        cmp     bx, 5
        ja      .func
        shl     bx, 1
        mov     dx, [cs:nlstabs + bx]
        or      dx, dx
        jz      .func
        stosb
        xchg    ax, dx
        stosw
        mov     ax, cs
        stosw
        mov     word [bp + R.cx], 5
        jmp     ok
.info:  mov     ax, 41                  ; as much of it as fits
        cmp     cx, ax
        jbe     .copy
        mov     cx, ax
.copy:  mov     [bp + R.cx], cx
        mov     si, nlsinfo
        rep     movsb
        jmp     ok
.func:  jmp     fn_invalid
.char:  mov     ah, al                  ; 20..23: in upper case
        mov     al, dl
        call    toupper
        cmp     ah, 0x20
        je      .one
        cmp     ah, 0x23
        je      .yesno
        ja      .func
        mov     si, dx
.next:  cmp     ah, 0x21                ; a string with CX characters
        jne     .asciiz
        jcxz    .done
        dec     cx
        jmp     short .up
.asciiz:
        cmp     byte [es:si], 0
        je      .done
.up:    mov     al, [es:si]
        call    toupper
        mov     [es:si], al
        inc     si
        jmp     .next
.done:  jmp     ok
.one:   mov     [bp + R.dx], al
        jmp     ok
.yesno: xor     bx, bx
        cmp     al, 'N'
        je      .answer
        inc     bx
        cmp     al, 'Y'
        je      .answer
        inc     bx
.answer:
        xchg    ax, bx
        jmp     ok_ax

nlstabs:        dw upper_tab, 0, upper_tab, fileterm, collate, dbcs   ; AL = 2..7

; AH=66h: the code page is 437. Setting it fails, as on MS-DOS without
; NLSFUNC.
fn_codepage:
        cmp     al, 1
        jne     fn_nls.func
        mov     ax, 437
        mov     [bp + R.bx], ax
        mov     [bp + R.dx], ax
        jmp     ok

; AH=63h: AL = 0 the lead byte table of double-byte characters (DS:SI, empty
; here); 1 sets the interim console flag, 2 gets it (DL, always 0). Carry
; clear, as MS-DOS has it: MS-DOS 5's XCOPY takes the table only then
fn_dbcs:
        cmp     al, 2
        ja      fn_nls.func
        mov     byte [bp + R.ax], 0
        or      al, al
        jnz     .interim
        mov     word [bp + R.si], dbcs + 2  ; (after its length)
        mov     [bp + R.ds], cs
        jmp     ok
.interim:
        cmp     al, 1
        je      .set
        mov     byte [bp + R.dx], 0
.set:   jmp     ok

fn_exterr:                              ; 59
        mov     ax, [errcode]
        mov     [bp + R.ax], ax
        mov     al, [erraction]
        mov     ah, [errclass]
        mov     [bp + R.bx], ax
        mov     al, [errlocus]
        mov     [bp + R.cx + 1], al
        ret

; ---- date and time -----------------------------------------------------

readclock:
        mov     al, 4
        jmp     short clock
writeclock:
        mov     al, 8
clock:  push    ds
        pop     es
        mov     di, clkbuf
        mov     cx, 6
        mov     dx, [lol_clock + 2]
        mov     si, [lol_clock]
        jmp     chardev

monthdays:
        db      31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31

fn_getdate:                             ; 2A
        call    readclock
        mov     ax, [clkbuf]
        push    ax
        call    days2date
        mov     [bp + R.cx], cx
        mov     [bp + R.dx], dx
        pop     ax
        add     ax, 2                   ; 1980 began on a Tuesday
        xor     dx, dx
        mov     bx, 7
        div     bx
        mov     [bp + R.ax], dl
        ret

; AX = days since 1980 to CX = year, DH = month, DL = day
days2date:
        xor     dx, dx
        mov     bx, 1461                ; four years
        div     bx
        shl     ax, 1
        shl     ax, 1
        add     ax, 1980
        mov     cx, ax                  ; CX = year, DX = day within four
        mov     bl, 1                   ; leap year?
        cmp     dx, 366
        jb      .year
        dec     bl
        sub     dx, 366
        inc     cx
.more:  cmp     dx, 365
        jb      .year
        sub     dx, 365
        inc     cx
        jmp     .more
.year:  mov     si, monthdays
        mov     bh, 1                   ; BH = month
.month: mov     al, [cs:si]
        xor     ah, ah
        cmp     bh, 2
        jne     .days
        add     al, bl
.days:  cmp     dx, ax
        jb      .found
        sub     dx, ax
        inc     bh
        inc     si
        jmp     .month
.found: inc     dx
        mov     dh, bh
        ret

fn_setdate:                             ; 2B: CX = year, DH = month, DL = day
        call    date2days
        jc      .bad
        push    ax
        call    readclock
        pop     word [clkbuf]
        call    writeclock
        mov     byte [bp + R.ax], 0
        ret
.bad:   mov     byte [bp + R.ax], 0xFF
        ret

; CX = year, DH = month, DL = day to AX = days since 1980; carry if invalid
date2days:
        sub     cx, 1980
        jb      .bad
        cmp     cx, 119
        ja      .bad
        cmp     dh, 12
        ja      .bad
        or      dh, dh
        jz      .bad
        or      dl, dl
        jz      .bad
        mov     ax, 365
        push    dx
        mul     cx
        pop     dx
        mov     bx, cx
        add     bx, 3
        shr     bx, 1
        shr     bx, 1
        add     ax, bx                  ; leap days of the years before
        mov     si, monthdays
        mov     bh, 0
.month: mov     bl, [cs:si]
        cmp     si, monthdays + 1
        jne     .days
        test    cl, 3
        jnz     .days
        inc     bx
.days:  dec     dh
        jz      .last
        add     ax, bx
        inc     si
        jmp     .month
.last:  cmp     dl, bl
        ja      .bad
        add     ax, dx
        dec     ax
        clc
        ret
.bad:   stc
        ret

fn_gettime:                             ; 2C
        call    readclock
        mov     ax, [clkbuf + 2]
        mov     [bp + R.cx], ax         ; CH = hour, CL = minute
        mov     ax, [clkbuf + 4]
        mov     [bp + R.dx], ax         ; DH = second, DL = hundredths
        mov     byte [bp + R.ax], 0
        ret
fn_settime:                             ; 2D
        cmp     ch, 24
        jae     .bad
        cmp     cl, 60
        jae     .bad
        cmp     dh, 60
        jae     .bad
        cmp     dl, 100
        jae     .bad
        push    cx
        push    dx
        call    readclock
        pop     word [clkbuf + 4]
        pop     word [clkbuf + 2]
        call    writeclock
        mov     byte [bp + R.ax], 0
        ret
.bad:   mov     byte [bp + R.ax], 0xFF
        ret

; ---- parse a file name into an FCB, AH=29h -----------------------------
; ES:SI = text, caller's ES:DI = FCB, AL = flags: 1 skip leading separators,
; 2, 4, 8 = leave drive, name, extension alone if not given
fn_parse:
        mov     bl, al
        mov     bh, 0                   ; result
        test    bl, 1
        jz      .blank
        call    .skipblank
        mov     al, [es:si]
        call    .separator
        jne     .blank
        inc     si
.blank: call    .skipblank
        mov     cl, 0
        mov     al, [es:si]
        call    .isterm
        je      .nodrive
        cmp     byte [es:si + 1], ':'
        jne     .nodrive
        call    toupper
        sub     al, '@'
        add     si, 2
        mov     cl, al
        dec     ax                      ; A: to Z:, else no drive
        cmp     al, 26
        mov     al, 0xFF
        jae     .baddrive
        mov     al, cl
        call    ex_start.drive
.baddrive:
        mov     bh, al
        mov     al, cl
        jmp     short .setdrive
.nodrive:
        test    bl, 2
        jnz     .name
        mov     al, 0
.setdrive:
        call    .store1
.name:  inc     di
        mov     cx, 8
        mov     dl, 4
        call    .part
        mov     al, [es:si]
        cmp     al, '.'
        jne     .noext
        inc     si
        mov     dl, 0                   ; a dot always sets the extension
        jmp     short .ext
.noext: mov     dl, 8
        mov     cx, 3
        test    bl, dl
        jnz     .done
        jmp     short .fill
.ext:   mov     cx, 3
        call    .part
        jmp     short .done
.fill:  mov     al, ' '
        call    .store1
        inc     di
        loop    .fill
.done:  mov     [bp + R.si], si
        mov     [bp + R.ax], bh
        ret

.part:  mov     al, [es:si]             ; CX characters, DL = keep flag
        call    .isterm
        je      .empty
        cmp     al, '.'
        je      .empty
.char:  mov     al, [es:si]
        call    .isterm
        je      .pad
        cmp     al, '.'
        je      .pad
        inc     si
        jcxz    .char
        cmp     al, '*'
        je      .star
        cmp     al, '?'
        jne     .plain
        call    .wild
.plain: call    toupper
        call    .store1
        inc     di
        dec     cx
        jmp     .char
.star:  call    .wild
        mov     al, '?'
.stars: call    .store1
        inc     di
        loop    .stars
        jmp     .char
.wild:  cmp     bh, 0xFF
        je      .ret
        mov     bh, 1
.ret:   ret
.empty: test    bl, dl
        jz      .pad
        add     di, cx
        ret
.pad:   jcxz    .ret
        mov     al, ' '
        call    .store1
        inc     di
        loop    .pad
        ret
.store1:                                ; AL to the caller's ES:DI
        push    es
        mov     es, [bp + R.es]
        mov     [es:di], al
        pop     es
        ret
.skipblank:
        mov     al, [es:si]
        cmp     al, ' '
        je      .sk
        cmp     al, 9
        jne     .ret
.sk:    inc     si
        jmp     .skipblank
.separator:                             ; ZF set for : ; , = +
        cmp     al, ':'
        je      .ret
        cmp     al, ';'
        je      .ret
        cmp     al, ','
        je      .ret
        cmp     al, '='
        je      .ret
        cmp     al, '+'
        ret
.isterm:                                ; ZF set if AL cannot be in a name
        cmp     al, ' '
        jbe     .yes
        call    .separator
        je      .ret
        push    di
        push    cx
        push    es
        push    cs
        pop     es
        mov     di, .terms
        mov     cx, .terms_end - .terms
        repne   scasb
        pop     es
        pop     cx
        pop     di
        ret
.yes:   cmp     al, al
        ret
.terms: db      '/\<>|"[]'
.terms_end:

; ---- other interrupts --------------------------------------------------

int2f_entry:                            ; only our own calls
        cmp     ax, 0x4C44
        jne     .redir
        jmp     lionsfn
.redir: cmp     ah, 0x11                ; no network redirector, as MS-DOS's
        jne     .dos                    ; own answers: 1100h not installed,
        or      al, al                  ; others invalid with CF (Windows 3.0's
        jz      iret_entry              ; Setup takes an unchanged AX and no
        mov     ax, 1                   ; carry for a network)
        push    bp
        mov     bp, sp
        or      byte [bp + 6], 1
        pop     bp
        iret
.dos:   cmp     ah, 0x12                ; DOS's own services: those that SHARE
        jne     .disk                   ; calls
        cmp     al, 0                   ; 1200h: DOS is installed
        jne     .close
        mov     al, 0xFF
        iret
.close: push    ds
        push    si
        mov     ds, [cs:dosds]
        cmp     al, 1                   ; 1201h: close the SFT [cur_sft]
        jne     .cmp
        push    ax
        push    bx
        push    cx
        push    dx
        push    di
        push    es
        mov     si, [cur_sft]
        call    closesft
        pop     es
        pop     di
        pop     dx
        pop     cx
        pop     bx
        pop     ax
.out:   pop     si
        pop     ds
        iret
.cmp:   pop     si                      ; 1214h: DS:SI = ES:DI? (ZF)
        pop     ds
        cmp     al, 0x14
        jne     .tables
        push    ax
        push    bx
        mov     ax, ds
        mov     bx, es
        cmp     ax, bx
        jne     .cmpd
        cmp     si, di
.cmpd:  pop     bx
        pop     ax
        sti
        retf    2
.tables:
        cmp     al, 0x08                ; 1208h: one user less for SFT ES:DI,
        jne     .tsft                   ; AX = how many before; FFFF (busy)
        mov     ax, [es:di + SFT.refs]  ; instead of none, as MS-DOS: a
        dec     ax                      ; redirector frees it (net.asm)
        jnz     .count
        dec     ax
.count: xchg    ax, [es:di + SFT.refs]
        iret
.tsft:  cmp     al, 0x16                ; 1216h: ES:DI = SFT BX
        je      .sft
        cmp     al, 0x20                ; 1220h: ES:DI = JFT entry of handle BX
%ifdef TRACE2F                          ; nasm -DTRACE2F: which others are
        je      .jft                    ; asked for, to QEMU's port E9h
        push    ax
        push    dx
        mov     dx, 0xE9
        mov     al, 0xF2                ; (no INT 21h call starts so)
        out     dx, al
        pop     dx
        pop     ax
        push    dx
        mov     dx, 0xE9
        out     dx, al
        pop     dx
        jmp     iret_entry
.jft:
%else
        jne     iret_entry
%endif
        push    ax
        push    ds
        mov     ds, [cs:dosds]
        mov     es, [cur_psp]
        cmp     bx, [es:PSP.jftsize]
        jae     .bad
        les     di, [es:PSP.jftptr]
        add     di, bx
        jmp     short .good
.sft:   push    ax
        push    ds
        mov     ds, [cs:dosds]
        or      bh, bh
        jnz     .bad
        cmp     bl, [nfiles]
        jae     .bad
        push    si
        mov     al, bl
        call    sftptr
        mov     di, si
        pop     si
        push    ds
        pop     es
.good:  clc
        db      0xB0                    ; mov al, (stc): skips it
.bad:   stc
        pop     ds
        pop     ax
        sti
        retf    2
; AH=13h: DS:DX = where DOS's INT 13h goes on to, ES:BX = INT 13h for a
; reboot; returns the ones before, as MS-DOS
.disk:  cmp     ah, 0x13
        jne     .drvtab
        push    ax
        push    ds
        mov     ds, [cs:dosds]
        pop     ax
        xchg    ax, [orig13 + 2]
        xchg    dx, [orig13]
        push    ax
        mov     ax, es
        xchg    ax, [boot13 + 2]
        xchg    bx, [boot13]
        mov     es, ax
        pop     ds
        pop     ax
        iret
; AX=0803h: DS:DI = the drive data table list, as IO.SYS keeps it for
; DRIVER.SYS: +4 the BIOS drive, +5 the drive (0 = A:), +0 the next, FFFFh
; ends. One for each drive on a BIOS disk; made anew on each call. SMARTDRV
; asks with DS:DI = 0, and without the list it went on with DS = 0 and wrote
; into low memory.
.drvtab:
        cmp     ax, 0x0803
        jne     .hma
        push    ax
        push    cx
        push    ds
        push    di
        mov     ds, [cs:dosds]
        mov     al, UNIT_size
        mov     cl, [slots]
        mul     cl
        add     ax, [units]             ; past the last
        mov     di, 0xFFFF              ; the list so far
.dtab:  sub     ax, UNIT_size
        dec     cx                      ; CL = its drive
        xchg    ax, di
        cmp     byte [di + UNIT.bios], FOREIGN
        jae     .dnot                   ; none, or a driver's
        mov     [di + UNIT.drive], cl
        mov     [di + UNIT.next], ax
        mov     [di + UNIT.next + 2], ds
        mov     ax, di                  ; heads it now
.dnot:  xchg    ax, di
        or      cl, cl
        jnz     .dtab
        cmp     di, 0xFFFF
        je      .dnone                  ; no list: as before
        add     sp, 4
        push    ds
        push    di
.dnone: pop     di
        pop     ds
        pop     cx
        pop     ax
        iret
; AX=4A01h: BX = bytes free in the HMA, ES:DI = where; 4A02h: BX of them,
; ES:DI = where, DI = FFFFh if they are not there. As MS-DOS 5 has it with
; DOS=HIGH, and already while the code waits for HIMEM: HIMEM puts its own
; code there then, behind ours.
.hma:   cmp     ax, 0x4A01
        jb      iret_entry
        cmp     ax, 0x4A02
        ja      iret_entry
        push    ax
        push    ds
        mov     ds, [cs:dosds]
        mov     di, [hma_next]
        je      .alloc
        mov     bx, di
        neg     bx
        jmp     short .where
.alloc: or      di, di
        jz      .where
        cmp     byte [in_hma], 0        ; while the code waits: A20 on for
        jne     .on                     ; good first (HIMEM is there now)
        push    bx
        push    bp
        mov     ax, 0x4310
        int     0x2F
        push    es
        push    bx
        mov     bp, sp
        mov     ah, 3
        call    far [ss:bp]
        add     sp, 4
        pop     bp
        pop     bx
        dec     ax
        jnz     .none
.on:    add     bx, 15
        jc      .none
        and     bl, 0xF0
        mov     ax, di
        add     ax, bx
        jc      .none
        mov     [hma_next], ax
        jmp     short .where
.none:  xor     di, di
.where: or      di, di                  ; none: FFFF:FFFF
        jnz     .es
        dec     di
.es:    mov     ax, 0xFFFF
        mov     es, ax
        pop     ds
        pop     ax
iret_entry:
        iret

near_to_far:                            ; lets init.asm call near routines
        retf

int0_entry:                             ; division by zero ends the program
        mov     ds, [cs:dosds]
        push    cs
        pop     es
        mov     si, .msg
.char:  mov     al, [cs:si]
        inc     si
        or      al, al
        jz      .end
        int     0x29
        jmp     .char
.end:   mov     word [retcode], 0x0200
        jmp     terminate
.msg:   db      13, 10, 'Divide overflow', 13, 10, 0
