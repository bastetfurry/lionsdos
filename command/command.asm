; SPDX-License-Identifier: GPL-3.0-only
; COMMAND.COM for LionsDOS. Uses only documented DOS calls and PSP fields.
;
; RES stays in memory: it starts programs and handles Ctrl-C, disk errors and
; aborts. TRANS holds everything else. It sits at the very top of memory
; without owning it, so programs may overwrite it; RES then loads it again.
; What has to survive a program lives in RES, in the environment, or in
; context blocks: one for each batch file being run, and one for each FOR or
; pipe, which are turned into small batch files in memory.

        cpu     8086

; CMDLITE.COM is built from the same files with -DLITE: without long names
; and Windows 2000's FOR. DOSCALL is INT 21h for the calls that take names,
; through the long ones where there are (dos in util.asm); LONGNAME makes SI
; the long name of what a search found, if it has one.
%ifdef LITE
%macro  DOSCALL 0
        int     0x21
%endmacro
%macro  LONGNAME 0
%endmacro
%else
%macro  DOSCALL 0
        call    dos
%endmacro
%macro  LONGNAME 0
        call    longname
%endmacro
%endif

; context block
C_PREV  equ     0                       ; segment of the one below
C_TYPE  equ     2                       ; 0 = file, 1 = lines in memory
C_QUIET equ     3                       ; do not echo
C_POS   equ     4                       ; dword: where to read on
C_PATH  equ     8                       ; file
C_ARGS  equ     88                      ; %0-%9..., each ending in 0, then 0
C_TEXT  equ     8                       ; memory: lines, then 0
C_ECHO  equ     304                     ; file: ECHO state to go back to
C_SKIP  equ     305                     ; file: in the rest of a long line
C_SIZE  equ     320
; type 3, FOR: the command and what goes into it
F_VAR   equ     8                       ; the variable's letter
F_N     equ     9                       ; how many there are (FOR /F)
F_FL    equ     10                      ; FL_ below
F_CUR   equ     12                      ; FOR /L: dwords, the next number,
F_STEP  equ     16
F_END   equ     20
F_CMD   equ     24                      ; the command, then each item: 1,
                                        ; then F_N strings; then 0
FL_SHORT equ    1                       ; /S
FL_DIRS equ     2                       ; /D
FL_TREE equ     4                       ; /R
FL_COUNT equ    8                       ; /L
FL_LINES equ    16                      ; /F
FL_DONE equ     32                      ; /L beyond 32 bits

; %~ modifiers
M_F     equ     1
M_D     equ     2
M_P     equ     4
M_N     equ     8
M_X     equ     16
M_S     equ     32
M_A     equ     64
M_T     equ     128
M_Z     equ     256

F_PERM  equ     1                       ; started with /P: cannot EXIT
F_ONCE  equ     2                       ; started with /C: one command
F_EMPTY equ     4                       ; the line typed last was empty
F_2E    equ     8                       ; running a line for INT 2Eh
F_2ENEW equ     16                      ; INT 2Eh was just called
F_2ERUN equ     32                      ; and its line is still to run

; INT 2Eh keeps the caller's state on the caller's stack, below its DS:SI
S_DTA   equ     0                       ; dword
S_PSP   equ     4
S_STACK equ     6                       ; dword: RES's PSP field 2Eh
S_CTX   equ     10                      ; r_ctx: where its contexts begin
S_CHILD equ     12                      ; r_child
S_VECS  equ     14                      ; INT 22h-24h
S_LINE  equ     26                      ; DS:SI as it called
S_SIZE  equ     26

        section RES start=0 vstart=0x100
        jmp     r_init

r_trans:        dw 0                    ; segment of TRANS
r_sum:          dw 0                    ; its checksum
r_ctx:          dw 0                    ; running batch file
r_level:        dw 0                    ; exit code of the last program
r_error:        dw 0                    ; why it could not be started
r_parent:       dw 0                    ; our real parent
r_int22:        dd 0
r_parm:         dw 0, 0x80, 0, 0x5C, 0, 0x6C, 0
r_flags:        db 0
r_first:        db 1
r_echo:         db 1
r_child:        db 0                    ; a program is running
r_lh:           db 0                    ; LH: the strategy and upper memory
r_lhstrat:      db 0                    ; link to go back to
r_lhlink:       db 0
r_break:        db 0                    ; Ctrl-C was pressed
r_in:           db 0xFF                 ; handle table entries put aside
r_out:          db 0xFF
r_buf:          dw 0                    ; TRANS's big buffer, freed if lost
r_top:          dw r_stack              ; lower while INT 2Eh runs a line: a
r_2esp:         dw 0                    ; program's EXEC lies on top then
r_2ess:         dw 0                    ; INT 2Eh's caller's stack

; TRANS jumps here to run the program DS:DX
r_exec: cli
        mov     ax, cs
        mov     ss, ax
        mov     sp, [cs:r_top]
        sti
        mov     es, ax
        mov     bx, r_parm
        mov     byte [es:r_child], 1
        mov     ax, 0x4B00
        int     0x21
        mov     bx, cs
        mov     ds, bx
        mov     byte [r_child], 0
        mov     [r_error], ax
        jc      r_enter
        mov     word [r_error], 0
        mov     ah, 0x4D
        int     0x21
        mov     byte [r_level], al
        dec     ah                      ; 1 = ended by Ctrl-C
        jnz     r_enter
        mov     byte [r_break], 1

; (Re)start TRANS, loading it first if it was overwritten
r_enter:
        cli
        mov     ax, cs
        mov     ss, ax
        mov     sp, [cs:r_top]
        sti
        mov     ds, ax
        cld
        mov     ah, 0x48                ; join the free blocks: a header
        mov     bx, 0xFFFF              ; left in TRANS's place by a block
        int     0x21                    ; that was taken from the top
.check: call    r_checksum
        cmp     ax, [r_sum]
        je      .intact
        mov     es, [0x2C]              ; find COMSPEC
        xor     di, di
.var:   mov     si, r_comspec
        mov     cx, 8
        repe    cmpsb
        je      .open
        xor     al, al
        dec     di
        mov     cx, 0x7FFF
        repne   scasb
        cmp     [es:di], al
        jne     .var
        jmp     short .ask
.open:  mov     dx, di
        push    es
        pop     ds
        mov     ax, 0x3D00
        int     0x21
        push    cs
        pop     ds
        jc      .ask
        mov     bx, ax
        mov     dx, section.TRANS.start
        xor     cx, cx
        mov     ax, 0x4200
        int     0x21
        mov     cx, t_end
        xor     dx, dx
        mov     ds, [r_trans]
        mov     ah, 0x3F
        int     0x21
        push    cs
        pop     ds
        mov     ah, 0x3E
        int     0x21
        call    r_checksum
        cmp     ax, [r_sum]
        je      .intact
.ask:   mov     dx, r_insert            ; to stderr and from the keyboard:
        mov     cx, r_insertlen         ; standard input and output may
        mov     bx, 2                   ; still be redirected
        mov     ah, 0x40
        int     0x21
        xor     ax, ax
        int     0x16
        jmp     .check
.intact:
        push    word [r_trans]
        mov     ax, t_entry
        push    ax
        mov     bx, cs
        retf

r_checksum:                             ; AX = sum of TRANS
        push    ds
        mov     ds, [r_trans]
        xor     si, si
        xor     bx, bx
        mov     cx, (t_end - t_begin) / 2
.add:   lodsw
        rol     bx, 1
        add     bx, ax
        loop    .add
        mov     ax, bx
        pop     ds
        ret

; Run the line at DS:SI (count, text, CR) as if typed, for a program this
; shell started. All registers are lost, AX = 0, BX = the errorlevel (ours).
; AX = FFFFh while one runs, or when TRANS's place is not free: it would be
; loaded over someone's memory.
r_int2e:
        test    byte [cs:r_flags], F_2E | F_2ENEW
        jnz     .refuse
        mov     ah, 0x52
        int     0x21
        mov     ax, [es:bx - 2]         ; the first memory block
.block: mov     es, ax
        stc
        adc     ax, [es:3]              ; AX = where the next one begins
        jc      .refuse
        cmp     ax, [cs:r_trans]        ; the block TRANS begins in
        ja      .found
        cmp     byte [es:0], 'M'
        je      .block
.refuse:
        mov     ax, 0xFFFF
        iret
.found: cmp     word [es:1], 0          ; free, and up to TRANS's end?
        jne     .refuse
        cmp     ax, [cs:r_trans]
        jbe     .refuse
        sub     ax, T_PARAS
        jc      .refuse
        cmp     ax, [cs:r_trans]
        jb      .refuse
        cli
        push    ds
        push    si
        mov     [cs:r_2ess], ss
        mov     [cs:r_2esp], sp
        or      byte [cs:r_flags], F_2E | F_2ENEW
        mov     word [cs:r_top], r_stack - 32
        jmp     r_enter

r_int23:
        cmp     byte [cs:r_child], 0
        jne     .child
        mov     byte [cs:r_break], 1
        jmp     r_enter
.child: stc
        retf

; Critical errors. AL = drive, AH bit 7 = not a disk, DI = error code
r_int24:
        push    bx
        push    cx
        push    dx
        push    ds
        push    cs
        pop     ds
        sti
        mov     bx, ax
        mov     dx, r_errwp
        mov     ax, di
        or      al, al
        jz      .say
        mov     dx, r_errnr
        cmp     al, 2
        je      .say
        mov     dx, r_errany
.say:   mov     ah, 9
        int     0x21
        or      bh, bh
        js      .ask
        mov     dx, r_drive
        mov     ah, 9
        int     0x21
        mov     dl, bl
        add     dl, 'A'
        mov     ah, 2
        int     0x21
.ask:   mov     dx, r_ar
        mov     ah, 9
        int     0x21
        test    bh, 0x20                ; may it be ignored?
        jz      .nign
        mov     dx, r_ign
        int     0x21
.nign:  mov     dx, r_fail
        int     0x21
.key:   mov     ah, 8
        int     0x21
        or      al, al                  ; F7 gives 0, then "A": not an answer
        jnz     .char
        mov     ah, 8
        int     0x21
        jmp     .key
.char:  and     al, 0xDF
        mov     cx, 0x0200              ; CH = answer
        cmp     al, 'A'
        je      .done
        mov     ch, 1
        cmp     al, 'R'
        je      .done
        mov     ch, 0
        test    bh, 0x20
        jz      .noi
        cmp     al, 'I'
        je      .done
.noi:   mov     ch, 3
        cmp     al, 'F'
        jne     .key
.done:  mov     dl, al
        mov     ah, 2
        int     0x21
        mov     dx, r_crlf
        mov     ah, 9
        int     0x21
        mov     al, ch
        pop     ds
        pop     dx
        pop     cx
        pop     bx
        iret

r_comspec:      db 'COMSPEC='
r_insert:       db 13, 10, 'Insert disk with COMMAND.COM, press any key', 13, 10
r_insertlen     equ $ - r_insert
r_errwp:        db 13, 10, 'Write protected$'
r_errnr:        db 13, 10, 'Not ready$'
r_errany:       db 13, 10, 'Disk error$'
r_drive:        db ', drive $'
r_ar:           db 13, 10, 'Abort, Retry, $'
r_ign:          db 'Ignore, $'
r_fail:         db 'Fail? $'
r_crlf:         db 13, 10, '$'
                align 2, db 0
                times 192 db 0
r_stack:
r_end:

; ---- start-up, not kept ------------------------------------------------
R_PARAS equ     (r_end - $$ + 0x100 + 15) / 16
r_init: mov     sp, r_tempstack
        cld
        mov     ax, [2]                 ; top of memory
        sub     ax, T_PARAS
        mov     [r_trans], ax
        mov     es, ax
        mov     si, r_begin + section.TRANS.start
        mov     bx, si                  ; where TRANS is now
        mov     cl, 4
        shr     bx, cl
        mov     dx, cs
        add     bx, dx
        cmp     ax, bx                  ; lower, it would overwrite this code:
        jb      .small                  ; too little memory
        mov     cx, t_end               ; higher, and maybe overlapping: from
        mov     di, cx                  ; the end
        dec     di
        add     si, di
        std
        rep     movsb
        cld
        mov     ax, cs
        mov     [r_parm + 4], ax
        mov     [r_parm + 8], ax
        mov     [r_parm + 12], ax
        call    r_checksum
        mov     [r_sum], ax
        ; terminating this shell, e.g. by Abort, comes back to r_enter
        mov     ax, [0x16]
        mov     [r_parent], ax
        mov     ax, [0x0A]
        mov     [r_int22], ax
        mov     ax, [0x0C]
        mov     [r_int22 + 2], ax
        mov     [0x16], cs
        mov     word [0x0A], r_enter
        mov     [0x0C], cs
        jmp     r_enter                 ; TRANS releases what lies behind r_end
.small: mov     dx, r_small
        mov     ah, 9
        int     0x21
        mov     ax, 0x4C08
        int     0x21
r_small: db     'Not enough memory for COMMAND', 13, 10, '$'
        align   2, db 0
        times   128 db 0
r_tempstack:
r_begin equ     0x100

        section TRANS vstart=0 align=16 follows=RES
t_begin:
        %include "main.asm"
        %include "batch.asm"
%ifdef LITE
        %include "forlite.asm"
%else
        %include "for.asm"
%endif
        %include "files.asm"
        %include "util.asm"
        %include "help.asm"
        %include "text.asm"
        align   2, db 0
t_end:
        absolute t_end - t_begin
bss_begin:
rseg:           resw 1                  ; segment of RES
callflag:       resb 1
negate:         resb 1
wild:           resb 1
failed:         resb 1
concat:         resb 1
mode:           resb 1                  ; COPY: A = text, B = binary
destmode:       resb 2                  ; and the source's device bit
                alignb 2
got:            resw 1
appending:      resb 1
sw:             resb 1                  ; DIR switches
amask:          resb 1                  ; DIR /A:HS-D: attributes looked at
awant:          resb 1                  ; and what they must be
cols:           resb 1
lines:          resb 1
count:          resw 1
total:          resw 2
gcount:         resw 1                  ; DIR /S: all directories'
gtotal:         resw 2
spat:           resb 13                 ; the pattern
sbest:          resb 13                 ; next subdirectory, by name
dirhead:        resb 1                  ; its header still to come
number:         resb 12
envparas:       resw 1
withpos:        resw 1                  ; EXECUTEWITH: the next entry
withptr:        resw 1                  ; and the program found
withext:        resb 4
withonce:       resb 1                  ; looking for its program
floor:          resw 1                  ; r_ctx when INT 2Eh was called
bufseg:         resw 1
bufsize:        resw 1
hin:            resw 1
hout:           resw 1
args:           resw 1
srcs:           resw 1
dest:           resw 1
                alignb 2
word11:         resb 12
fcb1:           resb 40
fcb2:           resb 40
dta:            resb 44
inbuf:          resb 130
line:           resb 260
temp:           resb 260
pname:          resb 134                ; 127 characters, and room for
fname:          resb 134                ; "\*.*" behind them
path1:          resb 134
%ifdef LITE
path2:          resb 134
%else
path2:          resb 262                ; and the long current directory
%endif
iobuf:          resb 258
%ifndef LITE
lfind:          resb 318                ; a search with long names (714Eh)
lname:          resb 262                ; the long name it found
lold:           resw 1                  ; the old call's AX
lfn:            resb 1                  ; there are long names
fvar:           resb 1                  ; FOR: its variable
fn:             resb 1                  ; how many (tokens)
fflags:         resb 1                  ; FL_
ffull:          resb 1                  ; no more room for items
fwild:          resb 1
fbackq:         resb 1                  ; FOR /F: usebackq
fstar:          resb 1                  ; tokens=...*
fmax:           resb 1                  ; the highest token wanted
feol:           resb 1
                alignb 2
fpos:           resw 1                  ; where the next item goes
fopts:          resw 1                  ; /F's options, 0 for none
fskip:          resw 1
fmask:          resw 2                  ; bit n - 1: token n wanted
fpre:           resw 1
fhandle:        resw 1
fcmd:           resw 1
tout:           resw 1                  ; %~: where the text goes,
tlim:           resw 1                  ; how far it may,
tcheck:         resw 1                  ; who knows the variables,
tbest:          resw 1
tenvp:          resw 1                  ; $NAME:
tmods:          resw 1                  ; M_
fdelims:        resb 64
fdir:           resb 134                ; FOR /R's directory
fraw:           resb 262                ; an item as typed
fitem:          resb 262                ; and without quotes
fout:           resb 530                ; (these while FOR gathers, the
fpat:           resb 530                ; next three when its lines run)
foritem equ     fout                    ; the item being run
targ    equ     fpat                    ; %~: an argument
tval    equ     fpat + 220              ; the value
ftoks:          resb 300
tline:          resb 262                ; FOR /F: a line
wpath:          resb 262                ; FOR /R: the directory
wlong:          resb 262                ; and with long names
tfull:          resb 262
ttmp:           resb 530
%endif
                alignb 2
bss_end:
                resb 512
t_stack:
T_PARAS equ     (t_stack + 15) / 16
