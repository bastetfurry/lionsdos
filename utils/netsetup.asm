; SPDX-License-Identifier: GPL-3.0-only
; NETSETUP: the network onto the hard disk, from the network diskette it is
; started from (docs/NETWORK.md). Ours, not in MS-DOS.
;
;   NETSETUP [dir]
;
; Looks for an NE2000 or NE1000 card and its IRQ, asks for DHCP or a fixed
; address, the time zone and whether NTPDATE sets the clock at each start;
; copies the diskette's files into dir (C:\DOS unless given), then puts its
; lines into CONFIG.SYS and AUTOEXEC.BAT in the root of dir's drive: the
; lines of NE2000.KMD and TCPIP.KMD, SET TZ=, SET SSHKEYDIR= (when dir is not
; C:\DOS) and NTPDATE that are there already go, the rest stays. Started
; from dir itself it only asks and writes the lines anew. With a packet
; driver loaded the card is not looked for and its line stays.
        cpu     8086
        org     0x100

MAXTEXT equ     0x3000                  ; CONFIG.SYS or AUTOEXEC.BAT, at most
TZMAX   equ     9000                    ; TZ.DAT

; the DP8390's registers
CR      equ     0x00
RSAR0   equ     0x08
RSAR1   equ     0x09
RBCR0   equ     0x0A
RBCR1   equ     0x0B
ISR     equ     0x07
IMR     equ     0x0F
DCR     equ     0x0E
RXCR    equ     0x0C
TXCR    equ     0x0D
DATA    equ     0x10
RESET   equ     0x1F

%define NO_PUTC
%define NO_SECTORS
        %include "help.inc"
start:
        helpopt 'NETSETUP', ' [dir]'
        cld
        mov     sp, stack_top
        mov     di, bss
        mov     cx, bss_end - bss
        xor     al, al
        rep     stosb
        call    say
        db      'LionsDOS network setup', 13, 10, 13, 10, 0
        call    source
        call    target
        call    card
        call    address
        call    zone
        call    files
        call    config
        call    autoexec
        call    say
        db      13, 10, 'Done. The network starts with the next start of the PC.', 13, 10, 0
        mov     ax, 0x4C00
        int     0x21

quit:   call    say
        db      'Nothing was changed.', 13, 10, 0
fail:   mov     ax, 0x4C01
        int     0x21

; ---- where from, where to --------------------------------------------------

; src = the directory NETSETUP.COM is in (as TRUENAME has it), [srcend]
; where a name goes behind it
source: mov     es, [0x2C]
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
        mov     di, src
        call    truename
        push    cs
        pop     ds
        mov     di, src
        mov     bx, di
.end:   mov     al, [di]
        inc     di
        cmp     al, '\'
        jne     .more
        mov     bx, di
.more:  or      al, al
        jnz     .end
        mov     [srcend], bx
        ret

; dst = the directory of the command line, else C:\DOS; made if need be.
; [dstend] on its 0, [kdir]: not C:\DOS
target: mov     si, 0x81
.blank: lodsb
        cmp     al, ' '
        je      .blank
        cmp     al, 9
        je      .blank
        dec     si
        cmp     al, 13
        ja      .given
        mov     si, dosdir
.given: mov     di, si                  ; the word ends
.word:  mov     al, [di]
        cmp     al, ' '
        jbe     .cut
        inc     di
        jmp     .word
.cut:   mov     byte [di], 0
        mov     di, dst
        call    truename
        mov     di, dst
        mov     cx, 0xFFFF
        xor     al, al
        repne   scasb
        dec     di
        cmp     byte [di - 1], '\'      ; (C:\ itself)
        jne     .end
        dec     di
        mov     byte [di], 0
.end:   mov     [dstend], di
        mov     si, dst
        mov     di, dosdir
.cmp:   lodsb
        cmp     al, [di]
        jne     .other
        inc     di
        or      al, al
        jnz     .cmp
        jmp     short .make
.other: mov     byte [kdir], 1
.make:  mov     dx, dst
        mov     ah, 0x39
        int     0x21
        mov     ax, 0x4300              ; there now?
        int     0x21
        jc      .bad
        test    cl, 0x10
        jnz     .ret
.bad:   cmp     byte [dst + 2], 0       ; (a root is no directory to DOS)
        je      .ret
        mov     si, dst
        call    puts
        call    say
        db      ' cannot be made.', 13, 10, 0
        jmp     fail
.ret:   ret

; The full name of DS:SI to ES:DI (= CS:DI; TRUENAME, AH=60h), in capitals;
; as it is if DOS cannot
truename:
        mov     bp, di
        push    si
        mov     ah, 0x60
        int     0x21
        pop     si
        mov     di, bp
        jnc     .up
.copy:  lodsb
        stosb
        or      al, al
        jnz     .copy
        mov     di, bp
.up:    mov     al, [es:di]
        call    upper
        stosb
        or      al, al
        jnz     .up
        ret

; ---- the card --------------------------------------------------------------

; A packet driver there: the card stays as it is ([keep]). Else an NE2000 or
; NE1000 at the ports NE2000.KMD tries, and its IRQ ([port], [irq])
card:   mov     bx, 0x60 * 4
        xor     ax, ax
        mov     es, ax
.vec:   les     di, [es:bx]
        cmp     word [es:di + 3], 'PK'
        jne     .next
        cmp     word [es:di + 5], 'T '
        jne     .next
        cmp     word [es:di + 7], 'DR'
        jne     .next
        push    cs
        pop     es
        mov     byte [keep], 1
        call    say
        db      'A packet driver is loaded: the card', "'", 's line in CONFIG.SYS stays.', 13, 10, 0
        ret
.next:  xor     ax, ax
        mov     es, ax
        add     bx, 4
        cmp     bx, 0x80 * 4
        jbe     .vec
        push    cs
        pop     es
        mov     si, bases
.port:  lodsw
        or      ax, ax
        jz      .none
        mov     [port], ax
        push    si
        call    probe
        pop     si
        jc      .port
        call    say
        db      'NE', 0
        mov     al, '2'
        cmp     byte [ne1000], 0
        je      .two
        mov     al, '1'
.two:   call    putc
        call    say
        db      '000 at ', 0
        call    putport
        call    say
        db      'h, address ', 0
        mov     si, mac
        mov     cx, 6
        jmp     short .first
.colon: mov     al, ':'
        call    putc
.first: lodsb
        call    puthex
        loop    .colon
        call    nl
        call    findirq
        jc      .ask
        mov     [irq], ax
        call    say
        db      'It uses IRQ ', 0
        call    putdecw
        call    nl
        ret
.ask:   call    say
        db      'Which IRQ does the card use (2-15, Enter for 3)? ', 0
        call    getline
        mov     ax, 3
        jz      .irq
        call    getdec
        jc      .ask
        cmp     ax, 2
        jb      .ask
        cmp     ax, 15
        ja      .ask
.irq:   mov     [irq], ax
        ret
.none:  call    say
        db      'No NE2000 or NE1000 card was found. Set up TCP/IP for another card', 13, 10
        db      'with its own packet driver (Y/N)? ', 0
        call    yesno
        jnz     quit
        mov     byte [keep], 2
        ret

putport:
        mov     ax, [port]
        push    ax
        mov     al, ah
        add     al, '0'
        call    putc
        pop     ax
        jmp     puthex

; Carry unless a card answers at [port]: then its address is in mac
probe:  mov     ah, CR
        call    rreg
        cmp     al, 0xFF
        je      .no
        mov     ah, RESET
        call    rreg
        out     dx, al
        xor     cx, cx
.reset: mov     ah, ISR
        call    rreg
        test    al, 0x80
        loopz   .reset
        jz      .no
        mov     si, stopped
        call    regs
        mov     si, prom                ; the address PROM, 32 bytes
        call    regs
        mov     dx, [port]
        add     dx, DATA
        mov     di, buf
        mov     cx, 32
.read:  in      al, dx
        stosb
        loop    .read
        mov     ax, 0x07 << 8 | 0xFF    ; ISR: all off
        call    wreg
        mov     si, buf                 ; every byte twice: an NE2000
        mov     cx, 16
.pair:  lodsw
        cmp     al, ah
        loope   .pair
        mov     si, buf
        mov     di, mac
        mov     cx, 6
        jne     .ne1000
.mac:   movsb
        inc     si
        loop    .mac
        clc
        ret
.ne1000:
        mov     byte [ne1000], 1
        rep     movsb
        clc
        ret
.no:    stc
        ret

; Which IRQ rises when the card interrupts, at the end of a remote DMA: AX;
; carry if none or not one alone. The 8259's request register, with interrupts off: the
; timer and the keyboard may come meanwhile, the cascade with the second one
findirq:
        mov     byte [isat], 0
        mov     ax, 0xFFFF
        mov     es, ax
        mov     al, [es:0x0E]
        push    cs
        pop     es
        cmp     al, 0xFC
        je      .at
        cmp     al, 0xF8
        jne     .xt
.at:    mov     byte [isat], 1
.xt:    cli
        call    irr
        push    ax
        mov     si, trigger         ; two bytes by remote DMA: when they
        call    regs                ; are read, it interrupts until told
        mov     dx, [port]          ; (not none: 86Box only pulses then)
        add     dx, DATA
        in      al, dx
        in      al, dx
        mov     cx, 2000
.wait:  loop    .wait
        call    irr
        pop     bx
        not     bx
        and     bx, ax                  ; what rose
        mov     si, quiet
        call    regs
        sti
        and     bx, ~0x0103             ; timer, keyboard
        cmp     byte [isat], 0
        je      .one
        and     bx, ~0x0104             ; an AT's cascade and clock
.one:   or      bx, bx
        jz      .no
        xor     ax, ax
.bit:   shr     bx, 1
        jc      .found
        inc     ax
        jmp     .bit
.found: or      bx, bx                  ; more than one
        jnz     .no
        clc
        ret
.no:    stc
        ret

; AX = the request registers, the second PIC's in AH (an AT's)
irr:    mov     al, 0x0A
        out     0x20, al
        in      al, 0x20
        mov     ah, 0
        cmp     byte [isat], 0
        je      .ret
        push    ax
        mov     al, 0x0A
        out     0xA0, al
        in      al, 0xA0
        mov     ah, al
        pop     bx
        mov     al, bl
.ret:   ret

; The card's registers from the pairs at SI, 0FFh ends them
regs:   lodsw
        cmp     al, 0xFF
        je      .ret
        xchg    al, ah
        call    wreg
        jmp     regs
.ret:   ret

; AL to register AH, or AL from it; DX the port
wreg:   call    regport
        out     dx, al
        ret
rreg:   call    regport
        in      al, dx
        ret
regport:
        mov     dx, [port]
        add     dl, ah
        adc     dh, 0
        ret

; ---- the questions --------------------------------------------------------

; DHCP, or a fixed address: [fixed], ip, mask, gw, dns
address:
        call    say
        db      13, 10, 'The address of this PC:', 13, 10, 13, 10
        db      '  1  from the network', "'", 's DHCP server, as most networks have', 13, 10
        db      '  2  a fixed one', 13, 10, 13, 10, 0
.which: call    say
        db      'Which (1-2, Enter for 1)? ', 0
        call    getline
        jz      .ret
        lodsb
        cmp     al, '1'
        je      .ret
        cmp     al, '2'
        jne     .which
        mov     byte [fixed], 1
.ip:    call    say
        db      'Address (as 192.168.1.20): ', 0
        mov     di, ip
        call    getaddr
        jc      .ip
        jz      .ip
.mask:  call    say
        db      'Network mask (Enter for 255.255.255.0): ', 0
        mov     di, mask
        call    getaddr
        jc      .mask
        jnz     .gw
        mov     word [mask], 0xFFFF
        mov     word [mask + 2], 0x00FF
.gw:    call    say
        db      'Gateway, the router (Enter for none): ', 0
        mov     di, gw
        call    getaddr
        jc      .gw
.dns:   call    say
        db      'Name server (Enter for the gateway): ', 0
        mov     di, dns
        call    getaddr
        jc      .dns
        jnz     .ret
        mov     ax, [gw]
        mov     [dns], ax
        mov     ax, [gw + 2]
        mov     [dns + 2], ax
.ret:   ret

; An address typed to [DI]: ZF if none, carry if it is not one
getaddr:
        push    di
        call    getline
        pop     di
        jz      .ret
        push    ds
        pop     es
        call    getip
        jc      .ret
        cmp     byte [si], 0
        stc
        jne     .ret
        or      sp, sp                  ; ZF and carry clear
.ret:   ret

; The time zone into tz, as TZ.DAT spells it (or a POSIX string), and
; whether NTPDATE sets the clock ([ntp])
zone:   call    loadtz
.ask:   call    say
        db      13, 10, 'The time zone, as on Linux (Europe/Berlin, America/New_York),', 13, 10
        db      'Enter for UTC: ', 0
        call    getline
        jz      .ntp
        push    si
        mov     di, tz
        call    copyz
        pop     si
.digit: lodsb                           ; a digit: a POSIX string
        cmp     al, '0'
        jb      .more
        cmp     al, '9'
        jbe     .ntp
.more:  or      al, al
        jnz     .digit
        call    tzname
        jnc     .ntp
        call    say
        db      'TZ.DAT does not know that zone.', 13, 10, 0
        jmp     .ask
.ntp:   call    say
        db      13, 10, 'Set the clock from the Internet at each start, with NTPDATE (Y/N)? ', 0
        call    yesno
        jnz     .ret
        mov     byte [ntp], 1
.ret:   ret

; TZ.DAT from the diskette into tzbuf ([tzlen] 0 if there is none)
loadtz: mov     si, n_tzdat
        call    srcfile
        mov     dx, path
        mov     ax, 0x3D00
        int     0x21
        jc      .ret
        xchg    ax, bx
        mov     dx, tzbuf
        mov     cx, TZMAX
        mov     ah, 0x3F
        int     0x21
        jc      .close
        mov     [tzlen], ax
.close: mov     ah, 0x3E
        int     0x21
.ret:   ret

; The zone at tz in TZ.DAT: carry if it is not there, else tz as spelt
; there. (No TZ.DAT: any is taken.) TZ.DAT: the number of rules, the rules
; ending with 0; the names, each as the characters it shares with the one
; before, the rest and 0, and its rule's number; 0FFh ends them.
tzname: cmp     word [tzlen], 0
        je      .yes
        mov     si, tzbuf
        lodsb
        mov     cl, al
        mov     ch, 0
        jcxz    .names
.rule:  lodsb
        or      al, al
        jnz     .rule
        loop    .rule
.names: lodsb
        cmp     al, 0xFF
        je      .no
        mov     di, name
        mov     ah, 0
        add     di, ax
.name:  lodsb
        stosb
        or      al, al
        jnz     .name
        inc     si                      ; (the rule's number)
        push    si
        mov     si, name
        mov     di, tz
.cmp:   lodsb
        mov     ah, [di]
        inc     di
        call    upper
        xchg    al, ah
        call    upper
        cmp     al, ah
        jne     .diff
        or      al, al
        jnz     .cmp
        pop     si
        mov     si, name
        mov     di, tz
        call    copyz
.yes:   clc
        ret
.diff:  pop     si
        jmp     .names
.no:    stc
        ret

; ---- the files ------------------------------------------------------------

; All of the diskette's into dst, but its texts; nothing when dst is where
; NETSETUP is
files:  mov     si, dst
        mov     di, src
.cmp:   lodsb
        cmp     al, [di]
        jne     .copy
        inc     di
        or      al, al
        jnz     .cmp
.copy:  or      al, al                  ; dst ended where src has its last '\'
        jnz     .go
        cmp     byte [di], '\'
        jne     .go
        inc     di
        cmp     di, [srcend]
        jne     .go
        ret
.go:    call    say
        db      13, 10, 'Copying the files to ', 0
        mov     si, dst
        call    puts
        call    nl
        mov     byte [column], 5
        mov     si, allfiles
        call    srcfile
        mov     dx, dta
        mov     ah, 0x1A
        int     0x21
        mov     dx, path
        xor     cx, cx
        mov     ah, 0x4E
.each:  int     0x21
        jc      .done
        call    copy
        mov     ah, 0x4F
        jmp     .each
.done:  cmp     byte [column], 5
        je      .ret
        call    nl
.ret:   ret

; The file of the DTA from src into dst
copy:   mov     si, dta + 30
        mov     di, si
.ext:   lodsb                           ; *.TXT stay
        or      al, al
        jz      .copy
        cmp     al, '.'
        jne     .ext
        cmp     word [si], 'TX'
        jne     .copy
        cmp     word [si + 2], 'T'
        je      .ret
.copy:  mov     si, di
        call    puts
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
.name:  mov     si, dta + 30
        call    srcfile
        mov     si, dta + 30
        mov     di, [dstend]
        mov     al, '\'
        stosb
        call    copyz
        mov     dx, path
        mov     ax, 0x3D00
        int     0x21
        jc      .bad
        mov     [h_in], ax
        mov     dx, dst
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        mov     di, [dstend]
        mov     byte [di], 0
        jc      .bad
        mov     [h_out], ax
.block: mov     bx, [h_in]
        mov     cx, MAXTEXT
        mov     dx, buf
        mov     ah, 0x3F
        int     0x21
        jc      .bad
        or      ax, ax
        jz      .end
        mov     cx, ax
        mov     bx, [h_out]
        mov     ah, 0x40
        int     0x21
        jc      .bad
        cmp     ax, cx
        je      .block
        call    nl
        mov     si, dst
        call    puts
        call    say
        db      ': the disk is full.', 13, 10, 0
        jmp     fail
.end:   mov     bx, [h_in]              ; its date and time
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
.bad:   call    nl
        call    say
        db      'This file cannot be copied.', 13, 10, 0
        jmp     fail

; path = src's directory and the name at SI
srcfile:
        push    si
        mov     si, src
        mov     di, path
        mov     cx, [srcend]
        sub     cx, si
        rep     movsb
        pop     si
        jmp     copyz

; ---- CONFIG.SYS and AUTOEXEC.BAT ------------------------------------------

config: mov     si, n_config
        mov     word [dropfn], dropc
        call    load
        mov     byte [tobuf], 1
        cmp     byte [keep], 0
        jne     .tcp
        call    say
        db      'MODULE=', 0
        call    putdst
        call    say
        db      '\NE2000.KMD IO=', 0
        call    putport
        call    say
        db      ' IRQ=', 0
        mov     ax, [irq]
        call    putdecw
        call    crlf
.tcp:   call    say
        db      'MODULE=', 0
        call    putdst
        call    say
        db      '\TCPIP.KMD', 0
        cmp     byte [fixed], 0
        je      .end
        call    say
        db      ' IP=', 0
        mov     si, ip
        call    putip
        call    say
        db      ' MASK=', 0
        mov     si, mask
        call    putip
        mov     si, gw
        cmp     word [si], 0
        je      .dns
        call    say
        db      ' GW=', 0
        call    putip
.dns:   mov     si, dns
        cmp     word [si], 0
        je      .end
        call    say
        db      ' DNS=', 0
        call    putip
.end:   call    crlf
        jmp     save

autoexec:
        mov     si, n_auto
        mov     word [dropfn], dropa
        call    load
        mov     byte [tobuf], 1
        cmp     word [inlen], 0         ; a new one: with a PATH
        jne     .tz
        call    say
        db      '@ECHO OFF', 13, 10, 'PATH ', 0
        call    putdst
        call    crlf
.tz:    cmp     byte [tz], 0
        je      .keys
        call    say
        db      'SET TZ=', 0
        mov     si, tz                  ; <+0530>-5:30 needs quotes
.lt:    lodsb
        cmp     al, '<'
        je      .quote
        or      al, al
        jnz     .lt
        mov     si, tz
        call    puts
        jmp     short .tzend
.quote: mov     al, '"'
        call    putc
        mov     si, tz
        call    puts
        mov     al, '"'
        call    putc
.tzend: call    crlf
.keys:  cmp     byte [kdir], 0
        je      .ntp
        call    say
        db      'SET SSHKEYDIR=', 0
        call    putdst
        call    say
        db      '\SSHKEYS', 13, 10, 0
.ntp:   cmp     byte [ntp], 0
        je      save
        call    putdst
        call    say
        db      '\NTPDATE', 13, 10, 0
        jmp     save

putdst: mov     si, dst
        jmp     puts

crlf:   mov     al, 13
        call    putc
        mov     al, 10
        jmp     putc

; File SI in the root of dst's drive into text, its lines that [dropfn]
; drops left out, into outbuf; DI on the end there (for putc with [tobuf])
load:   push    si
        mov     si, dst
        mov     di, path
        movsw                           ; d:
        mov     al, '\'
        stosb
        pop     si
        call    copyz
        mov     word [inlen], 0
        mov     dx, path
        mov     ax, 0x3D00
        int     0x21
        jc      .new
        xchg    ax, bx
        push    bx
        mov     dx, text
        mov     cx, MAXTEXT
        mov     ah, 0x3F
        int     0x21
        pop     bx
        pushf
        push    ax
        mov     ah, 0x3E
        int     0x21
        pop     ax
        popf
        jc      .cannot
        cmp     ax, MAXTEXT
        jae     .long
        mov     [inlen], ax
.new:   mov     si, [inlen]
        mov     byte [text + si], 0
        mov     si, text
        mov     di, outbuf
.line:  lodsb
        cmp     al, 0x1A                ; Ctrl-Z ends a text too
        je      .end
        or      al, al
        jz      .end
        dec     si
        push    si
        push    di
        call    [dropfn]                ; ZF: it goes
        pop     di
        pop     si
        mov     dl, 1
        jz      .copy
        mov     dl, 0
.copy:  lodsb
        cmp     al, 0x1A
        je      .last
        or      al, al
        jz      .last
        or      dl, dl
        jnz     .skip
        stosb
.skip:  cmp     al, 10
        jne     .copy
        jmp     .line
.last:  or      dl, dl                  ; a kept last line without its end
        jnz     .end
        cmp     di, outbuf
        je      .end
        cmp     byte [di - 1], 10
        je      .end
        mov     ax, 0x0A0D
        stosw
.end:   ret
.long:  mov     si, path
        call    puts
        call    say
        db      ' is too long for NETSETUP.', 13, 10, 0
        jmp     fail
.cannot:
        mov     si, path
        call    puts
        call    say
        db      ' cannot be read.', 13, 10, 0
        jmp     fail

; outbuf up to DI as the file at path, said
save:   mov     byte [tobuf], 0
        mov     [outp], di
        mov     dx, path
        xor     cx, cx
        mov     ah, 0x3C
        int     0x21
        jc      .bad
        xchg    ax, bx
        mov     dx, outbuf
        mov     cx, [outp]
        sub     cx, dx
        mov     ah, 0x40
        int     0x21
        pushf
        push    ax
        mov     ah, 0x3E
        int     0x21
        pop     ax
        popf
        jc      .bad
        cmp     ax, cx
        jne     .bad
        mov     si, path
        call    puts
        call    say
        db      ' is written.', 13, 10, 0
        ret
.bad:   mov     si, path
        call    puts
        call    say
        db      ' cannot be written.', 13, 10, 0
        jmp     fail

; A line of CONFIG.SYS at SI: ZF if it goes. MODULE= with NE2000.KMD (unless
; the card stays) or TCPIP.KMD
dropc:  call    blanks
        mov     di, w_module
        call    isword
        jnz     .ret
        call    blanks
        cmp     byte [si], '='
        jne     .ret
        inc     si
        call    blanks
        call    base
        mov     di, w_tcpip
        call    isword
        jz      .ret
        cmp     byte [keep], 0
        jne     .ret
        mov     di, w_ne2000
        call    isword
.ret:   ret

; A line of AUTOEXEC.BAT at SI: ZF if it goes. SET TZ=, SET SSHKEYDIR=,
; NTPDATE
dropa:  call    blanks
        cmp     byte [si], '@'
        jne     .set
        inc     si
.set:   push    si
        mov     di, w_set
        call    isword
        jnz     .ntp
        call    blanks
        mov     di, w_tz
        call    isword
        jz      .drop
        mov     di, w_keys
        call    isword
.drop:  pop     si
        ret
.ntp:   pop     si
        call    base
        mov     di, w_ntp
        call    isword
        jz      .ret
        mov     di, w_ntpcom
        call    isword
.ret:   ret

; SI past blanks
blanks: cmp     byte [si], ' '
        je      .skip
        cmp     byte [si], 9
        jne     .ret
.skip:  inc     si
        jmp     blanks
.ret:   ret

; SI to the name in the path at SI, behind its last \ or :
base:   mov     bx, si
.char:  lodsb
        cmp     al, '\'
        je      .cut
        cmp     al, ':'
        jne     .end
.cut:   mov     bx, si
        jmp     .char
.end:   cmp     al, ' '
        ja      .char
        mov     si, bx
        ret

; ZF if the text at SI starts with the word at DI (capitals, its end a 0;
; one ending in '=' needs nothing behind it); SI behind it then, else as it was
isword: push    si
.char:  mov     ah, [di]
        or      ah, ah
        jz      .end
        lodsb
        call    upper
        inc     di
        cmp     al, ah
        je      .char
        jmp     short .no
.end:   cmp     byte [di - 1], '='
        je      .yes
        mov     al, [si]                ; the word ends here
        cmp     al, ' '
        jbe     .yes
        cmp     al, '='
        je      .yes
        cmp     al, '/'
        je      .yes
.no:    pop     si
        or      sp, sp                  ; ZF clear
        ret
.yes:   pop     ax
        cmp     al, al
        ret

; SI to DI with its 0; DI on the 0
copyz:  lodsb
        stosb
        or      al, al
        jnz     copyz
        dec     di
        ret

; AL to the screen, or with [tobuf] to [DI]
putc:   cmp     byte [tobuf], 0
        je      .dos
        stosb
        ret
.dos:   push    ax
        push    dx
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret

bases:          dw 0x300, 0x280, 0x320, 0x340, 0x360, 0
stopped:        db CR, 0x21, DCR, 0x48, RBCR0, 0, RBCR1, 0, IMR, 0
                db ISR, 0xFF, RXCR, 0x20, TXCR, 0x02, 0xFF
prom:           db RSAR0, 0, RSAR1, 0, RBCR0, 32, RBCR1, 0, CR, 0x0A, 0xFF
trigger:        db ISR, 0xFF, IMR, 0x40, RSAR0, 0, RSAR1, 0, RBCR0, 2, RBCR1, 0
                db CR, 0x0A, 0xFF
quiet:          db IMR, 0, ISR, 0xFF, CR, 0x21, 0xFF
dosdir:         db 'C:\DOS', 0
allfiles:       db '*.*', 0
n_tzdat:        db 'TZ.DAT', 0
n_config:       db 'CONFIG.SYS', 0
n_auto:         db 'AUTOEXEC.BAT', 0
w_module:       db 'MODULE', 0
w_tcpip:        db 'TCPIP.KMD', 0
w_ne2000:       db 'NE2000.KMD', 0
w_set:          db 'SET', 0
w_tz:           db 'TZ=', 0
w_keys:         db 'SSHKEYDIR=', 0
w_ntp:          db 'NTPDATE', 0
w_ntpcom:       db 'NTPDATE.COM', 0

        %include "lib.inc"
        %include "ipaddr.inc"

section .bss
bss:
tobuf:          resb 1
keep:           resb 1                  ; 1: a packet driver is there, 2: none
ne1000:         resb 1
isat:           resb 1
fixed:          resb 1
ntp:            resb 1
kdir:           resb 1
column:         resb 1
port:           resw 1
irq:            resw 1
srcend:         resw 1
dstend:         resw 1
h_in:           resw 1
h_out:          resw 1
inlen:          resw 1
outp:           resw 1
dropfn:         resw 1
tzlen:          resw 1
ip:             resb 4
mask:           resb 4
gw:             resb 4
dns:            resb 4
mac:            resb 6
numbuf:         resb 11
numend:         resb 1
linebuf:        resb 82
tz:             resb 80
name:           resb 80
src:            resb 128
dst:            resb 128
path:           resb 128
dta:            resb 43
bss_end:
tzbuf:
buf:
text:           resb MAXTEXT + 1
outbuf:         resb MAXTEXT + 512
                resb 512
stack_top:
