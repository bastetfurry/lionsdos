; SPDX-License-Identifier: GPL-3.0-only
; NTPDATE: the date and time from an NTP server (RFC 5905, as a client of
; SNTP), as Unix's ntpdate. Ours, not in MS-DOS; it needs TCPIP.KMD.
;
;   NTPDATE [-Q] [server[:port]]
;
; -Q only shows the time. The server is pool.ntp.org unless one is given.
; The zone is the environment's TZ: a name of the tz database as on Linux
; (TZ=Europe/Berlin), looked up in TZ.DAT, which lies with NTPDATE.COM
; (tools/mktz.py), or a POSIX string (TZ=CET-1CEST,M3.5.0,M10.5.0/3); no TZ
; is UTC. It sets DOS's date and time (and so the battery clock of an AT).
; Errorlevel 1 if no answer comes, 2 on other errors.

        cpu     8086
        org     0x100

NTP1980 equ     2524521600              ; 1980-01-01 in NTP's seconds
TZMAX   equ     9000                    ; TZ.DAT, at most

        %include "tcpip.inc"
        %include "help.inc"
start:  helpopt 'NTPDATE', ' [-Q] [server[:port]]'
        cld
        mov     word [argp], 0
.arg:   call    nextarg
        jc      .args
        cmp     byte [si], '-'
        jne     .server
        mov     ax, [si + 1]
        and     al, ~0x20
        cmp     ax, 'Q'
        jne     usage
        mov     byte [query], 1
        jmp     .arg
.server:
        cmp     word [server], deflt
        jne     usage
        mov     [server], si
        jmp     .arg
.args:  mov     si, [server]            ; :port
.colon: lodsb
        or      al, al
        jz      .zone
        cmp     al, ':'
        jne     .colon
        mov     byte [si - 1], 0
        call    getnum
        jc      usage
        or      ax, ax
        jz      usage
        mov     [port], ax
.zone:  call    zone
        jnc     .net
        call    say
        db      'ntpdate: TZ=', 0
        mov     si, tzval
        call    puts
        call    say
        db      ': unknown time zone', 13, 10, 0
        jmp     fail
.net:   call    tcpfind
        jc      fail
        mov     si, [server]
        mov     di, ip
        call    getip
        jnc     .open
        mov     si, [server]
        mov     ah, T_RESOLVE
        tcall
        jc      neterror
.open:  xor     bx, bx
        mov     si, ip
        mov     ah, T_UOPEN
        tcall
        jc      neterror
        mov     [handle], ax
        call    ask
        pushf
        mov     bx, [handle]
        mov     ah, T_UCLOSE
        tcall
        popf
        jnc     answer
        call    say
        db      'ntpdate: no answer from ', 0
        mov     si, [server]
        call    puts
        call    nl
        mov     ax, 0x4C01
        int     0x21

neterror:
        call    say
        db      'ntpdate: ', 0
        call    neterr
        call    nl
        jmp     short fail

usage:  call    say
        db      'Usage: NTPDATE [-Q] [server[:port]]', 13, 10, 0
fail:   mov     ax, 0x4C02
        int     0x21

; ---- the server -------------------------------------------------------------

; Asks three times, two seconds each; carry if no answer comes
ask:    mov     byte [tries], 3
.send:  mov     di, pkt                 ; version 4, a client
        mov     cx, 24
        xor     ax, ax
        rep     stosw
        mov     byte [pkt], 0x23
        mov     ah, T_STAMP             ; when it goes; and what it says
        tcall
        mov     [t1], ax
        mov     [t1 + 2], dx
        mov     [pkt + 40], ax
        mov     [pkt + 42], dx
        mov     bx, [handle]
        mov     si, pkt
        mov     cx, 48
        mov     ah, T_USEND
        tcall
        jc      .next
        call    ticks
        mov     [since], ax
.wait:  mov     bx, [handle]
        mov     di, pkt + 48
        mov     cx, 64
        push    ds
        pop     es
        mov     ah, T_URECV
        tcall
        jc      .none
        cmp     cx, 48
        jb      .none
        mov     al, [pkt + 48]
        and     al, 7
        cmp     al, 4                   ; a server's
        jne     .none
        mov     al, [pkt + 49]          ; stratum 0: it will not say
        dec     al
        cmp     al, 15
        jae     .none
        mov     si, pkt + 40            ; what we said
        mov     di, pkt + 48 + 24
        mov     cx, 2
        repe    cmpsw
        jne     .none
        mov     ah, T_STAMP
        tcall
        sub     ax, [t1]
        sbb     dx, [t1 + 2]
        mov     cx, 2 * 11932           ; half the way: hundredths
        cmp     dx, cx
        jae     .none
        div     cx
        mov     [delay], al
        clc
        ret
.none:  call    ticks
        sub     ax, [since]
        cmp     ax, 37
        jb      .wait
.next:  dec     byte [tries]
        jnz     .send
        stc
        ret

; BIOS ticks: AX
ticks:  push    es
        xor     ax, ax
        mov     es, ax
        mov     ax, [es:0x46C]
        pop     es
        ret

; ---- the answer -------------------------------------------------------------

answer: mov     ax, [pkt + 48 + 44]     ; hundredths, and the way here
        xchg    al, ah
        mov     cx, 100
        mul     cx
        add     dl, [delay]
        mov     ax, [pkt + 48 + 40]     ; NTP's seconds: since 1980, UTC
        xchg    al, ah
        mov     bx, [pkt + 48 + 42]
        xchg    bl, bh
        cmp     dl, 100
        jb      .hund
        sub     dl, 100
        add     bx, 1
        adc     ax, 0
.hund:  mov     [hund], dl
        xchg    ax, dx
        xchg    ax, bx                  ; DX:AX
        sub     ax, NTP1980 & 0xFFFF    ; (past 2036 too: modulo 2^32)
        sbb     dx, NTP1980 >> 16
        call    tolocal
        mov     [now], ax
        mov     [now + 2], dx
        mov     ah, 0x2A                ; the clock until now: the offset
        int     0x21
        xchg    ax, cx
        call    daynum
        push    ax
        mov     ah, 0x2C
        int     0x21
        pop     ax
        call    tosecs
        sub     dl, [hund]
        neg     dl                      ; new - old
        jns     .old
        add     dl, 100
        add     ax, 1
        adc     cx, 0
.old:   mov     [off], dl
        mov     dx, [now + 2]
        mov     bx, [now]
        sub     bx, ax
        sbb     dx, cx
        mov     [off + 2], bx
        mov     [off + 4], dx
        mov     ax, [now]
        mov     dx, [now + 2]
        call    split                   ; AX = days, CH:CL:DH
        push    cx
        push    dx
        call    todate                  ; CX = year, DH = month, DL = day
        mov     [date], cx
        mov     [date + 2], dx
        pop     dx
        pop     cx
        mov     [time], cx
        mov     [time + 2], dh
        cmp     byte [query], 0
        jne     .show
        mov     dl, [hund]
        mov     ah, 0x2D
        int     0x21
        mov     cx, [date]
        mov     dx, [date + 2]
        mov     ah, 0x2B                ; (and the battery clock: CLOCK$)
        int     0x21
.show:  call    say
        db      'server ', 0
        mov     si, ip
        call    putip
        call    say
        db      ', stratum ', 0
        mov     al, [pkt + 49]
        call    putbyte
        call    say
        db      ', offset ', 0
        mov     al, '+'
        mov     cx, [off + 4]
        mov     bx, [off + 2]
        mov     dl, [off]
        or      cx, cx
        jns     .plus
        neg     dl                      ; -(CX:BX + DL / 100)
        not     cx
        not     bx
        add     bx, 1
        adc     cx, 0
        or      dl, dl
        jz      .minus
        add     dl, 100
        sub     bx, 1
        sbb     cx, 0
.minus: mov     al, '-'
.plus:  call    putc
        push    dx
        mov     ax, bx
        mov     dx, cx
        call    putdec
        mov     al, '.'
        call    putc
        pop     ax
        call    put2
        call    say
        db      ' s', 13, 10, 0
        mov     bl, [wday]              ; Thu Jul 15 14:34:56 CEST 2027
        mov     bh, 0
        lea     si, [bx + wdays]
        add     si, bx
        add     si, bx
        call    put3
        mov     bl, [date + 3]
        dec     bx
        lea     si, [bx + months]
        add     si, bx
        add     si, bx
        call    put3
        mov     al, [date + 2]
        cmp     al, 10
        jae     .day
        mov     al, ' '
        call    putc
        mov     al, [date + 2]
.day:   call    putbyte
        mov     al, ' '
        call    putc
        mov     al, [time + 1]
        call    put2
        mov     al, ':'
        call    putc
        mov     al, [time]
        call    put2
        mov     al, ':'
        call    putc
        mov     al, [time + 2]
        call    put2
        mov     al, ' '
        call    putc
        mov     si, [zname]
        call    puts
        mov     al, ' '
        call    putc
        mov     ax, [date]
        xor     dx, dx
        call    putdec
        call    nl
        mov     ax, 0x4C00
        int     0x21

; The three letters at SI, and a blank
put3:   mov     cx, 3
.put:   lodsb
        call    putc
        loop    .put
        mov     al, ' '
        jmp     putc

; AL as two digits
put2:   aam
        add     ax, '00'
        xchg    al, ah
        call    putc
        xchg    al, ah
        jmp     putc

; ---- the calendar -----------------------------------------------------------

; ZF if year AX is a leap year; keeps AX
leap:   push    ax
        push    dx
        push    cx
        test    al, 3
        jnz     .ret
        xor     dx, dx
        mov     cx, 100
        div     cx
        or      dx, dx
        jnz     .yes
        test    al, 3                   ; (the century by 400)
        jmp     short .ret
.yes:   xor     ax, ax
.ret:   pop     cx
        pop     dx
        pop     ax
        ret

; Days of year AX: CX
ylen:   mov     cx, 365
        call    leap
        jnz     .ret
        inc     cx
.ret:   ret

; Days of month DH in year AX: CX
mlen:   push    bx
        mov     bl, dh
        mov     bh, 0
        mov     cl, [bx + mdays - 1]
        mov     ch, 0
        cmp     dh, 2
        jne     .ret
        call    leap
        jnz     .ret
        inc     cx
.ret:   pop     bx
        ret

; Year AX, month DH, day DL: AX = days since 1980; keeps DX
daynum: push    si
        push    bx
        push    cx
        push    dx
        xchg    ax, bx                  ; BX = the year
        mov     ax, 1980
        xor     si, si
.year:  cmp     ax, bx
        jae     .month
        call    ylen
        add     si, cx
        inc     ax
        jmp     .year
.month: mov     dl, dh                  ; the months before
        mov     dh, 1
.mon:   cmp     dh, dl
        jae     .day
        call    mlen
        add     si, cx
        inc     dh
        jmp     .mon
.day:   pop     dx
        push    dx
        mov     al, dl
        mov     ah, 0
        dec     ax
        add     ax, si
        pop     dx
        pop     cx
        pop     bx
        pop     si
        ret

; AX = days since 1980: CX = year, DH = month, DL = day, [wday]
todate: push    ax
        xor     dx, dx
        add     ax, 2                   ; 1980-01-01 was a Tuesday
        adc     dx, 0
        mov     cx, 7
        div     cx
        mov     [wday], dl
        pop     si
        mov     ax, 1980
.year:  call    ylen
        cmp     si, cx
        jb      .month
        sub     si, cx
        inc     ax
        jmp     .year
.month: mov     dh, 1
.mon:   call    mlen
        cmp     si, cx
        jb      .day
        sub     si, cx
        inc     dh
        jmp     .mon
.day:   xchg    ax, cx
        xchg    ax, si
        inc     ax
        mov     dl, al
        ret

; Seconds DX:AX: AX = days, CH = hours, CL = minutes, DH = seconds
split:  shr     dx, 1
        rcr     ax, 1
        sbb     bx, bx                  ; (the bit shifted out)
        mov     cx, 43200
        div     cx                      ; AX = days, DX = 2 s since midnight
        push    ax
        xchg    ax, dx
        xor     dx, dx
        mov     cx, 1800
        div     cx                      ; AX = hours, DX = 2 s in the hour
        mov     ch, al
        xchg    ax, dx
        shl     ax, 1
        sub     ax, bx
        mov     bl, 60
        div     bl                      ; AL = minutes, AH = seconds
        mov     cl, al
        mov     dh, ah
        pop     ax
        ret

; Days AX, CH = hours, CL = minutes, DH = seconds: CX:AX = seconds; keeps
; DL
tosecs: push    dx
        push    cx
        mov     cx, 43200
        mul     cx
        shl     ax, 1
        rcl     dx, 1
        pop     cx
        push    dx
        push    ax
        mov     al, 60
        mul     ch
        mov     ch, 0
        add     ax, cx                  ; minutes since midnight
        mov     cx, 60
        mul     cx
        pop     bx
        add     ax, bx
        pop     bx
        adc     dx, bx
        pop     bx                      ; and the seconds
        push    bx
        mov     bl, bh
        mov     bh, 0
        add     ax, bx
        adc     dx, 0
        mov     cx, dx
        pop     dx
        ret

; ---- the zone ---------------------------------------------------------------

; UTC DX:AX, seconds since 1980: local time DX:AX, [zname]
tolocal:
        mov     [utc], ax
        mov     [utc + 2], dx
        mov     word [zname], stdname
        mov     ax, [stdeast]
        call    plusmin                 ; standard time
        cmp     byte [hasdst], 0
        je      .ret
        mov     [utc + 4], ax           ; (that)
        mov     [utc + 6], dx
        call    split
        call    todate                  ; its year: CX
        mov     si, rule1
        call    when
        mov     [utc + 8], ax
        mov     [utc + 10], dx
        mov     si, rule2               ; the end: in daylight saving time
        call    when
        mov     bx, [stdeast]
        sub     bx, [dsteast]
        xchg    ax, bx
        push    dx
        mov     cx, 60
        imul    cx
        add     bx, ax
        pop     ax
        adc     ax, dx
        xchg    ax, bx                  ; BX:AX = the end
        mov     cx, [utc + 4]
        mov     dx, [utc + 6]           ; DX:CX = now
        mov     si, [utc + 8]
        mov     di, [utc + 10]          ; DI:SI = the start
        cmp     di, bx                  ; start before end?
        jl      .north
        jg      .south
        cmp     si, ax
        jbe     .north
.south: call    before                  ; DST unless end <= now < start
        jc      .dst
        xchg    ax, si
        xchg    bx, di
        call    before
        jc      .std
        jmp     short .dst
.north: call    before                  ; DST if start <= now < end
        jnc     .std
        xchg    ax, si
        xchg    bx, di
        call    before
        jc      .std
.dst:   mov     word [zname], dstname
        mov     ax, [dsteast]
        jmp     short plusmin
.std:   mov     ax, [utc + 4]
        mov     dx, [utc + 6]
.ret:   ret

; Carry if DX:CX < BX:AX (signed)
before: cmp     dx, bx
        jl      .yes
        jg      .no
        cmp     cx, ax
        jb      .yes
.no:    clc
        ret
.yes:   stc
        ret

; [utc] plus AX minutes: DX:AX
plusmin:
        mov     cx, 60
        imul    cx
        add     ax, [utc]
        adc     dx, [utc + 2]
        ret

; Rule SI in year CX: DX:AX = when, seconds since 1980; keeps CX, SI
when:   push    cx
        mov     ax, cx
        mov     dh, [si]                ; Mm.w.d: day d of week w of month m
        mov     dl, 1
        call    daynum
        mov     bx, ax                  ; its first day
        xor     dx, dx
        add     ax, 2
        adc     dx, 0
        mov     cx, 7
        div     cx                      ; DL = the first's day of the week
        mov     al, [si + 2]
        sub     al, dl
        jae     .week
        add     al, 7
.week:  mov     ah, [si + 1]
        dec     ah
        mov     cl, al
        mov     al, 7
        mul     ah
        add     al, cl
        inc     ax                      ; the day of the month
        pop     cx
        push    cx
        push    ax
        mov     ax, cx
        mov     dh, [si]
        call    mlen                    ; week 5: the last one
        pop     ax
.last:  cmp     ax, cx
        jbe     .day
        sub     ax, 7
        jmp     .last
.day:   dec     ax
        add     ax, bx                  ; days since 1980
        mov     cx, 43200
        mul     cx
        shl     ax, 1
        rcl     dx, 1
        push    dx
        push    ax
        mov     ax, [si + 3]            ; and its time, in minutes
        mov     cx, 60
        imul    cx
        pop     bx
        add     ax, bx
        pop     bx
        adc     dx, bx
        pop     cx
        ret

; TZ from the environment: the zone; carry if it is not understood
zone:   mov     es, [0x2C]
        xor     di, di
.var:   cmp     byte [es:di], 0
        je      .utc
        cmp     word [es:di], 'TZ'
        jne     .skip
        cmp     byte [es:di + 2], '='
        je      .found
.skip:  xor     al, al
        mov     cx, -1
        repne   scasb
        jmp     .var
.utc:   push    ds
        pop     es
        mov     si, utc0
        jmp     posix
.found: lea     si, [di + 3]
        mov     di, tzval
        mov     cx, 63
.copy:  es lodsb
        cmp     al, ' '
        jb      .end
        cmp     al, '"'                 ; (SET TZ="<+05>-5": quotes for <>)
        je      .copy
        mov     [di], al
        inc     di
        loop    .copy
.end:   mov     byte [di], 0
        cmp     di, tzval
        je      .utc
        call    tzdat                   ; a name in TZ.DAT?
        push    ds
        pop     es
        jnc     posix
        mov     si, tzval
        jmp     posix

; TZ.DAT, from NTPDATE.COM's directory: SI -> the rule of [tzval], else
; carry. ES = the environment
tzdat:  xor     di, di
.var:   xor     al, al                  ; the program's path: behind the
        mov     cx, -1                  ; variables and a count
        repne   scasb
        cmp     byte [es:di], 0
        jne     .var
        add     di, 3
        mov     si, di
        mov     dx, path
        mov     bx, dx
        mov     di, dx
.copy:  es lodsb
        mov     [bx], al
        inc     bx
        cmp     al, '\'
        je      .dir
        cmp     al, ':'
        jne     .more
.dir:   mov     di, bx
.more:  or      al, al
        jnz     .copy
        mov     si, tzname
        mov     cx, 7
        push    ds
        pop     es
        cmp     di, path + 64 - 7       ; (the length of the path)
        ja      .no
        rep     movsb
        mov     ax, 0x3D00
        int     0x21
        jc      .no
        xchg    ax, bx
        mov     dx, tzbuf
        mov     cx, TZMAX
        mov     ah, 0x3F
        int     0x21
        pushf
        mov     ah, 0x3E
        int     0x21
        popf
        jc      .no
        mov     si, tzbuf
        lodsb
        mov     cl, al
        mov     ch, 0
        mov     bp, si                  ; the rules
        jcxz    .names
.rule:  lodsb
        or      al, al
        jnz     .rule
        loop    .rule
.names: lodsb
        cmp     al, 0xFF
        je      .no
        mov     ah, 0
        mov     di, namebuf
        add     di, ax
.name:  lodsb
        stosb
        or      al, al
        jnz     .name
        lodsb
        mov     dl, al
        push    si
        mov     si, namebuf
        mov     di, tzval
.cmp:   lodsb                           ; (letters of either case)
        mov     ah, [di]
        inc     di
        xor     ah, al
        jz      .same
        cmp     ah, 0x20
        jne     .diff
        or      al, 0x20
        cmp     al, 'a'
        jb      .diff
        cmp     al, 'z'
        ja      .diff
        jmp     .cmp
.same:  or      al, al
        jnz     .cmp
        pop     si
        mov     si, bp                  ; the rule: number DL
        mov     cl, dl
        mov     ch, 0
        jcxz    .yes
.skip:  lodsb
        or      al, al
        jnz     .skip
        loop    .skip
.yes:   clc
        ret
.diff:  pop     si
        jmp     .names
.no:    stc
        ret

; The POSIX TZ string at SI: the zone; carry if it is not one
posix:  mov     di, stdname
        call    tzname1
        jc      .ret
        call    hms
        jc      .ret
        neg     ax
        mov     [stdeast], ax
        mov     byte [hasdst], 0
        cmp     byte [si], 0
        je      .ok
        mov     di, dstname
        call    tzname1
        jc      .ret
        inc     byte [hasdst]
        mov     ax, [stdeast]
        add     ax, 60                  ; an hour ahead, unless it says
        mov     [dsteast], ax
        mov     al, [si]
        cmp     al, ','
        je      .rules
        or      al, al
        je      .us
        call    hms
        jc      .ret
        neg     ax
        mov     [dsteast], ax
        cmp     byte [si], 0
        je      .us
.rules: lodsb
        cmp     al, ','
        jne     .bad
        mov     di, rule1
        call    rule
        jc      .ret
        lodsb
        cmp     al, ','
        jne     .bad
        mov     di, rule2
        call    rule
        jc      .ret
        cmp     byte [si], 0
        jne     .bad
.ok:    clc
.ret:   ret
.us:    push    si                      ; none: as the US's
        mov     si, usrules
        mov     di, rule1
        mov     cx, 10
        rep     movsb
        pop     si
        clc
        ret
.bad:   stc
        ret

; A zone's name at SI to DI: <+05> or letters
tzname1:
        mov     cx, 15
        cmp     byte [si], '<'
        jne     .alpha
        inc     si
.quoted:
        lodsb
        cmp     al, '>'
        je      .end
        or      al, al
        jz      .bad
        stosb
        loop    .quoted
        jmp     short .bad
.alpha: mov     al, [si]
        or      al, 0x20
        cmp     al, 'a'
        jb      .end1
        cmp     al, 'z'
        ja      .end1
        movsb
        loop    .alpha
.bad:   stc
        ret
.end1:  cmp     cx, 15
        je      .bad
.end:   mov     byte [di], 0
        clc
        ret

; [+-]h[:mm[:ss]] at SI: AX = minutes
hms:    mov     al, [si]
        push    ax                      ; the sign
        cmp     al, '+'
        je      .sign
        cmp     al, '-'
        jne     .hours
.sign:  inc     si
.hours: call    num
        jc      .bad
        mov     cx, 60
        mul     cx
        cmp     byte [si], ':'
        jne     .done
        inc     si
        push    ax
        call    num
        pop     cx
        jc      .bad
        add     ax, cx
        cmp     byte [si], ':'
        jne     .done
        inc     si
        push    ax
        call    num                     ; (seconds: not kept)
        pop     ax
        jc      .bad
.done:  pop     cx
        cmp     cl, '-'
        jne     .ok
        neg     ax
.ok:    clc
        ret
.bad:   pop     cx
        stc
        ret

; Digits at SI: AX; carry if there are none
num:    xor     ax, ax
        xor     cx, cx
.digit: mov     bl, [si]
        sub     bl, '0'
        cmp     bl, 9
        ja      .end
        mov     bh, 0
        push    dx
        mov     dx, 10
        mul     dx
        pop     dx
        add     ax, bx
        inc     si
        inc     cx
        jmp     .digit
.end:   cmp     cx, 1
        ret

; Mm.w.d[/time] at SI to DI: month, week, day, minutes (word)
rule:   lodsb
        cmp     al, 'M'
        jne     .bad
        call    num
        jc      .ret
        stosb
        lodsb
        cmp     al, '.'
        jne     .bad
        call    num
        jc      .ret
        stosb
        lodsb
        cmp     al, '.'
        jne     .bad
        call    num
        jc      .ret
        stosb
        mov     ax, 120                 ; 2:00 unless it says
        cmp     byte [si], '/'
        jne     .time
        inc     si
        call    hms
        jc      .ret
.time:  stosw
        clc
.ret:   ret
.bad:   stc
        ret

        %include "net.inc"

deflt:  db      'pool.ntp.org', 0
utc0:   db      'UTC0', 0
tzname: db      'TZ.DAT', 0
usrules:
        db      3, 2, 0
        dw      120
        db      11, 1, 0
        dw      120
mdays:  db      31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31
wdays:  db      'SunMonTueWedThuFriSat'
months: db      'JanFebMarAprMayJunJulAugSepOctNovDec'

argp:   dw      0
tcpip:  dd      0
server: dw      deflt
ip:     dd      0                       ; (T_UOPEN: the port behind it)
port:   dw      123
query:  db      0

        absolute $
handle: resw    1
tries:  resb    1
delay:  resb    1
hund:   resb    1
off:    resb    6                       ; hundredths, seconds
t1:     resd    1
since:  resw    1
now:    resd    1
utc:    resw    6
date:   resw    2                       ; year, day, month
time:   resb    3                       ; minutes, hours, seconds
wday:   resb    1
zname:  resw    1
stdeast:
        resw    1                       ; minutes east of Greenwich
dsteast:
        resw    1
hasdst: resb    1
rule1:  resb    5
rule2:  resb    5
stdname:
        resb    16
dstname:
        resb    16
tzval:  resb    64
path:   resb    80
namebuf:
        resb    64
pkt:    resb    48 + 64
tzbuf:  resb    TZMAX
