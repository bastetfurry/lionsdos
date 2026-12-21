; SPDX-License-Identifier: GPL-3.0-only
; Sends sequences to ANSI.SYS and logs what they do to the screen.
        cpu     8086
        org     0x100
        %include "log.inc"
start:  cld
        mov     bx, 0x1000
        mov     ah, 0x4A
        int     0x21
        mov     ax, 0x1A00
        int     0x2F
        mov     ah, 0
        SHOW    'installed', ax
        mov     si, cases
.case:  cmp     si, cases_end
        jae     .keys
        call    log_case
        call    prepare
        mov     dx, t_home
        mov     cx, t_homelen
        call    output
        mov     cl, [si]                ; length, text
        mov     ch, 0
        lea     dx, [si + 1]
        add     si, cx
        inc     si
        call    output
        call    result
        jmp     .case

.keys:  LOG     'int29 '
        call    prepare
        mov     si, t_29
        mov     cx, t_29len
.fast:  lodsb
        int     0x29
        loop    .fast
        call    result

        mov     ax, 3
        int     0x10
        mov     si, infos               ; screen information
.info:  mov     byte [packet], 0
        mov     word [packet + 2], 14
        mov     dx, packet
        mov     cx, 0x037F
        mov     bx, 1
        mov     ax, 0x440C
        int     0x21
        SHOW    'info', cf
        mov     cx, 9
        mov     di, packet
.word:  mov     ax, [di]
        add     di, 2
        call    log_hex
        LOG     ' '
        loop    .word
        call    log_nl
        lodsb
        mov     ah, 0
        or      al, al
        jz      .infoend
        int     0x10
        jmp     .info
.infoend:
        mov     ax, 3
        int     0x10
        mov     dx, t_keys
        mov     cx, t_keyslen
        call    output
        LOG     'KEYS', 10
.key:   mov     ah, 7                   ; until a "q"
        int     0x21
        mov     ah, 0
        call    log_hex
        cmp     al, 'q'
        je      .keyend
        LOG     ' '
        cmp     al, 't'                 ; in the middle of "two words" an
        jne     .key                    ; entry before it changes size
        mov     dx, t_redef
        mov     cx, t_redeflen
        call    output
        jmp     .key
.keyend:
        call    log_nl
.brk:   mov     ah, 6                   ; then Ctrl-Break: what it leaves in
        mov     dl, 0xFF                ; the BIOS is no key that waits
        int     0x21
        jz      .brk
        mov     ah, 0
        call    log_hex
        LOG     ' '
        mov     ah, 6
        mov     dl, 0xFF
        int     0x21
        lahf
        call    log_hex
        call    log_nl
        LOG     'END', 10
        jmp     $

output: mov     bx, 1
        mov     ah, 0x40
        int     0x21
        ret

log_case:
        push    si
        lodsb
        mov     cl, al
        mov     ch, 0
        cmp     cl, 60
        jbe     .next
        mov     cl, 60
.next:  lodsb
        cmp     al, 27
        jne     .char
        mov     al, '^'
.char:  cmp     al, ' '
        jae     .out
        add     al, 'a'
        push    ax
        mov     al, '\'
        out     0xE9, al
        pop     ax
.out:   out     0xE9, al
        loop    .next
        pop     si
        ret

; 80x25 text, every row full of its own letter
prepare:
        push    si
        mov     ax, 3
        int     0x10
        mov     ax, 0xB800
        mov     es, ax
        xor     di, di
        mov     ax, 0x0761
.row:   mov     cx, 80
        rep     stosw
        inc     ax
        cmp     al, 'a' + 25
        jb      .row
        pop     si
        ret

; Cursor, mode and all cells that differ from that, as runs
result: push    si
        mov     ah, 0x0F
        int     0x10
        LOG     ' mode='
        call    log_hex
        mov     bh, 0
        mov     ah, 3
        int     0x10
        LOG     ' cursor='
        mov     ax, dx
        call    log_hex
        call    log_nl
        mov     ax, 0xB800
        mov     ds, ax
        xor     si, si
        xor     dx, dx                  ; DH = row, DL = column
.cell:  mov     bx, 0x0761
        add     bl, dh
        lodsw
        cmp     ax, bx
        je      .next
        push    ax
        LOG     '  '
        mov     ax, dx
        call    log_hex
        LOG     ' '
        pop     ax
        call    log_hex
        mov     cx, 1
.run:   inc     dl
        cmp     dl, 80
        jae     .runend
        cmp     [si], ax
        jne     .runend
        inc     si
        inc     si
        inc     cx
        jmp     .run
.runend:
        LOG     ' x'
        mov     ax, cx
        call    log_hex
        call    log_nl
        jmp     short .check
.next:  inc     dl
.check: cmp     dl, 80
        jb      .cell
        mov     dl, 0
        inc     dh
        cmp     dh, 25
        jb      .cell
        push    cs
        pop     ds
        pop     si
        ret
        log_code

%define E 27
%macro CASE 1+
        db      %%end - $ - 1
        db      %1
%%end:
%endmacro
cases:
        CASE    'Hello'
        CASE    'ab', 13, 10, 'c', 8, 'd', 9, 'e', 10, 'f', 7
        CASE    E, '[5;10HX'
        CASE    E, '[5HX'
        CASE    E, '[;10HX'
        CASE    E, '[5;HX'
        CASE    E, '[0;0HX'
        CASE    E, '[99;99HX'
        CASE    E, '[30;5HX'
        CASE    E, '[5;99HX'
        CASE    E, '[5;10fX'
        CASE    E, '[5;10H', E, '[AX'
        CASE    E, '[5;10H', E, '[3AX'
        CASE    E, '[5;10H', E, '[0AX'
        CASE    E, '[5;10H', E, '[9AX'
        CASE    E, '[5;10H', E, '[BX'
        CASE    E, '[5;10H', E, '[40BX'
        CASE    E, '[5;10H', E, '[CX'
        CASE    E, '[5;10H', E, '[90CX'
        CASE    E, '[5;10H', E, '[DX'
        CASE    E, '[5;10H', E, '[20DX'
        CASE    E, '[5;10H', E, '[2J'
        CASE    E, '[5;10H', E, '[JX'
        CASE    E, '[5;10H', E, '[1JX'
        CASE    E, '[44m', E, '[2J'
        CASE    E, '[5;10H', E, '[KX'
        CASE    E, '[5;10H', E, '[1KX'
        CASE    E, '[5;10H', E, '[2KX'
        CASE    E, '[5;10H', E, '[42m', E, '[KX'
        CASE    E, '[1mA', E, '[4mB', E, '[5mC', E, '[7mD', E, '[8mE', E, '[mF'
        CASE    E, '[2mA', E, '[3mB', E, '[6mC', E, '[9mD', E, '[22mE', E, '[99mF'
        CASE    E, '[31mA', E, '[32mB', E, '[33mC', E, '[34mD', E, '[35mE', E, '[36mF', E, '[37mG', E, '[30mH'
        CASE    E, '[41mA', E, '[42mB', E, '[43mC', E, '[44mD', E, '[45mE', E, '[46mF', E, '[47mG', E, '[40mH'
        CASE    E, '[1;33;44mA', E, '[7mB', E, '[31mC', E, '[0;7mD', E, '[8mE', E, '[0;31;8mF'
        CASE    E, '[1;5;31;42mA', E, '[4mB', E, '[0;4;31mC', E, '[1;4mD', E, '[24;25;27mE'
        CASE    E, '[39mA', E, '[49mB', E, '[31;;1mC', E, '[;32mD', E, '[33;mE'
        CASE    E, '[3;5H', E, '[s', E, '[9;9HX', E, '[uY'
        CASE    E, '[uY'
        CASE    E, '[5;78Habcdef'
        CASE    E, '[?7l', E, '[5;78Habcdef', E, '[?7h'
        CASE    E, '[7l', E, '[5;78Habcdef', E, '[7hgh'
        CASE    E, '[=7l', E, '[5;78Habcdef', E, '[=7h'
        CASE    E, '[25;78Habc'
        CASE    E, '[25;78Habcd'
        CASE    E, '[25;1H', E, '[44mX', 10, 'Y'
        CASE    E, '[25;1H', E, '[44m', E, '[KX', 10, 'Y'
        CASE    E, '[25;1H', E, '[44m', E, '[K', E, '[31;42m', 13, 10, 'Y'
        CASE    E, '[25;79H', E, '[44mabcd'
        CASE    E, '[25;1H', E, '[44m', E, '[K', E, '[25;79H', E, '[45mabcd'
        CASE    E, '[5;80Ha', 8, 'b'
        CASE    E, '[5;1H', 8, 'b'
        CASE    'A', E, 'B', E, E, '[CX'
        CASE    'A', E, '[5ZB'
        CASE    'A', E, '[ 5;5HB'
        CASE    'A', E, '[5 ;5HB'
        CASE    'A', E, '[5', 13, 'B'
        CASE    'A', E, '[300;5HB'
        CASE    'A', E, '[261;5HB'
        CASE    'A', E, '[5:5HB'
        CASE    'A', E, '[-5;5HB'
        CASE    'A', E, '["5";5HB'
        CASE    'A', E, '[3gB', E, '[3LC', E, '[3MD', E, '[3PE', E, '[3@F'
        CASE    'A', E, '7B', E, '[9;9HC', E, '8D', E, 'ME', E, 'cF'
        CASE    'A', E, '[h'
        CASE    'A', E, '[;5HB', E, '[5;;HC', E, '[;;6HD'
        CASE    'A', E, "['ab'JB"
        CASE    'A', E, '[5;5', 8, 'HB'
        CASE    'A', E, '[2hB'
        CASE    'A', E, '[=1hB'
        CASE    'A', E, '[=3hB'
        CASE    'A', E, '[=3lB'
        CASE    'A', E, '[3hB'
        CASE    'A', E, '[?3hB'
        CASE    'A', E, '[=99hB'
        CASE    'A', E, '[=hB'
        CASE    E, '[2;3'                ; goes on in the next one
        CASE    '4HX'
        CASE    E, '[1;2;3;4;5;6;7;8;9;10;11;12;13;14;31mX'
        CASE    E, '[6;5;3HX'
        CASE    E, '[3;4', E, '[5;6HX'
        CASE    0, 1, 2, 11, 12, 14, 15, 127, 255, 'X'
        CASE    E, '[=6hAB', 13, 10, E, '[31mC', E, '[5;5HD', E, '[K', 9, 'E'
        CASE    E, '[=4hAB', E, '[31mC', E, '[2JD', E, '[25;40HEF'
        CASE    E, '[31m', E, '[256mA', E, '[257mB'
        CASE    E, '[5;10H', E, '[0JX'
        CASE    E, '[20;70H', E, '[s', E, '[=1h', E, '[uX', E, '[=3hY'
        CASE    'A', E, '["5;5HB', E, '[2JC', 13, 10, 'D"E'
cases_end:
t_home: db      E, '[0m', E, '[H'
t_homelen equ   $ - t_home
t_29:   db      E, '[3;4H', E, '[1;35mfast', 9, 'tab', 13, 10, 'line'
t_29len equ     $ - t_29
infos:  db      1, 4, 6, 0x0D, 0x12, 0x13, 3, 0
; A gives B, B gives a text, F1 a command, F2 nothing new, c is set and reset,
; then a report
t_keys: db      E, '[120;120p', E, '[65;66p', E, '[66;"two words";33p', E, "[0;59;'dir';13p"
        db      E, '[99;100p', E, '[99p', E, '[100;100p', E, '[101;0;60p'
        db      E, '[65;67p', E, '[5;7H', E, '[6n', E, '[0n', E, '[5n'
t_keyslen equ   $ - t_keys
t_redef: db     E, '[120;"yy"p'
t_redeflen equ  $ - t_redef
        align   2, db 0
packet: times   18 db 0
