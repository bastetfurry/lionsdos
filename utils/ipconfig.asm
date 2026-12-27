; SPDX-License-Identifier: GPL-3.0-only
; IPCONFIG: what TCPIP.KMD knows of the network, and changes it. Ours, not
; in MS-DOS.
;
;   IPCONFIG                            shows it
;   IPCONFIG /RENEW                     asks DHCP again
;   IPCONFIG address [mask [gateway [dns]]]     sets them, no DHCP
;
; A mask not given is 255.255.255.0; a gateway or DNS server not given
; stays as it was. Errorlevel 1 on errors.

        cpu     8086
        org     0x100

        %include "tcpip.inc"
        %include "help.inc"
start:  helpopt 'IPCONFIG', ' [/RENEW | address [mask [gateway [dns]]]]'
        cld
        call    tcpfind
        jc      fail
        mov     di, cfg
        mov     ah, T_INFO
        tcall
        call    nextarg
        jc      show
        cmp     byte [si], '/'
        jne     .set
        mov     ax, [si + 1]
        and     ax, 0xDFDF
        cmp     ax, 'RE'
        jne     usage
        call    say
        db      'Asking DHCP...', 13, 10, 0
        mov     ah, T_DHCP
        tcall
        jc      error
        jmp     short again
.set:   mov     word [cfg + CFG.mask], 0xFFFF
        mov     word [cfg + CFG.mask + 2], 0x00FF
        mov     di, cfg                 ; address, mask, gateway, DNS
.addr:  push    di
        call    getip
        pop     di
        jc      usage
        cmp     byte [si], 0
        jne     usage
        add     di, 4
        cmp     di, cfg + 16
        jae     .done
        push    di
        call    nextarg
        pop     di
        jnc     .addr
.done:  call    nextarg
        jnc     usage
        mov     si, cfg
        mov     ah, T_SET
        tcall
again:  mov     di, cfg
        mov     ah, T_INFO
        tcall

show:   mov     si, m_ip
        mov     bx, cfg + CFG.ip
        mov     cx, 4
.addr:  call    puts
        xchg    si, bx
        call    putip
        call    nl
        add     si, 4
        xchg    si, bx
.skip:  lodsb
        or      al, al
        jnz     .skip
        loop    .addr
        call    say
        db      'MAC      ', 0
        mov     si, cfg + CFG.mac
        mov     cx, 6
        jmp     short .first
.colon: mov     al, ':'
        call    putc
.first: lodsb
        call    hex
        loop    .colon
        call    nl
        call    say
        db      'DHCP     ', 0
        cmp     byte [cfg + CFG.dhcp], 0
        je      .no
        call    say
        db      'from ', 0
        mov     si, cfg + CFG.server
        call    putip
        call    say
        db      ', lease ', 0
        mov     ax, [cfg + CFG.lease]
        mov     dx, [cfg + CFG.lease + 2]
        call    putdec
        call    say
        db      ' s', 0
        jmp     short .pd
.no:    call    say
        db      'no', 0
.pd:    call    say
        db      13, 10, 'Driver   packet driver at INT ', 0
        mov     al, [cfg + CFG.pdint]
        call    hex
        call    say
        db      'h', 13, 10, 0
        mov     ax, 0x4C00
        int     0x21

usage:  call    say
        db      'Usage: IPCONFIG [/RENEW | address [mask [gateway [dns]]]]', 13, 10, 0
fail:   mov     ax, 0x4C01
        int     0x21
error:  call    say
        db      'ipconfig: ', 0
        call    neterr
        call    nl
        jmp     fail

hex:    push    ax                      ; AL as two digits
        push    cx
        mov     cl, 4
        shr     al, cl
        call    .digit
        pop     cx
        pop     ax
        and     al, 15
.digit: add     al, '0'
        cmp     al, '9'
        jbe     .put
        add     al, 7
.put:   jmp     putc

m_ip:   db      'Address  ', 0
        db      'Mask     ', 0
        db      'Gateway  ', 0
        db      'DNS      ', 0

        %include "net.inc"

argp:   dw      0
tcpip:  dd      0
cfg:    times CFG_size db 0
