; SPDX-License-Identifier: GPL-3.0-only
; DOS data segment. Everything the kernel writes to lives here.

        section DATA vstart=0 align=16 follows=CODE
data_begin:
%macro pad_to 1
        times (%1) - ($ - data_begin) db 0
%endmacro

; Device drivers: the header must share a segment with its entry points, so
; these small thunks live in RAM and jump to the real code.
%macro driver 5         ; label, next, attributes, 8-byte name or units, number
                        ; (the driver; COM and LPT: + 16 * port)
%1:     dw      %2, DOSSEG
        dw      %3, drv_strategy, %%int
        db      %4
%%int:  push    ax
        mov     al, %5
        jmp     drv_common
%endmacro

        pad_to 0x08                     ; for MEM: what settings cost
                db 'LIONSDOS'
                dw SFT_size             ; bytes per file, buffer and drive letter
                dw 512 + 8
                dw CDS_size + DPB_size + UNIT_size
slots:          db 0                    ; letters there is room for
        pad_to 0x18
far_n:          dw 0                    ; buffers not in this block (BUFFERS=n,,HMA)
far_hma:        db 0                    ; 1: they are in the HMA
        pad_to 0x24
first_mcb:      dw 0
lol:                                    ; List of Lists, INT 21h AH=52h
lol_dpb:        dw 0, DOSSEG
lol_sft:        dw sft_table, DOSSEG
lol_clock:      dw dev_clock, DOSSEG
lol_con:        dw dev_con, DOSSEG
                dw 512                  ; largest sector
                dw bufinfo, DOSSEG
lol_cds:        dw 0, DOSSEG
                dw fcb_table, DOSSEG
                dw 0
nblock:         db 0                    ; block devices
lastdrive:      db NDRIVES
dev_nul:        dw dev_con, DOSSEG
                dw 0x8004, drv_strategy, nul_int
                db 'NUL     '
njoined:        db 0                    ; drives JOINed to a directory
                dw 0
                dd 0                    ; SETVER list
                dw 0, 0
lol_bufs:       dw NBUFS, 1
bootdrive:      db 0                    ; 1 = A:
                db 0                    ; no 386 moves
extmem:         dw 0                    ; extended memory, KB

nul_int:        push ax
                mov al, 0
                jmp short drv_common
drv_strategy:   mov [cs:reqptr], bx
                mov [cs:reqptr + 2], es
                retf
drv_common:     db 0xEA                 ; jmp CODE:driver_entry
                dw driver_entry
drv_codeseg:    dw 0
reqptr:         dd 0
        pad_to lol - data_begin + 0x66  ; (the drivers' code above fits in)
umb_head:       dw 0xFFFF               ; LoL+66h: the first upper memory
                dw 0                    ; block, see umb_set in mem.asm

; Called while waiting for a key. Programs like SideKick search this segment
; for exactly these instructions to learn where the critical error flag is.
idle:           cmp     byte [criterr], 0
                jne     .ret
                int     0x28
.ret:           retf
idle_ptr:       dw idle, DOSSEG
mod_head:       dd 0                    ; the first kernel module (MODULES.md)

        driver dev_con,   dev_aux,   0x8013, 'CON     ', 1
        driver dev_aux,   dev_prn,   0x8000, 'AUX     ', 2
        driver dev_prn,   dev_clock, 0xA000, 'PRN     ', 3
        driver dev_clock, dev_block, 0x8008, 'CLOCK$  ', 4
        driver dev_block, dev_com1,  0x0002, {0,0,0,0,0,0,0,0}, 5
        driver dev_com1,  dev_lpt1,  0x8000, 'COM1    ', 2
        driver dev_lpt1,  dev_lpt2,  0xA000, 'LPT1    ', 3
        driver dev_lpt2,  dev_lpt3,  0xA000, 'LPT2    ', 0x13
        driver dev_lpt3,  dev_com2,  0xA000, 'LPT3    ', 0x23
        driver dev_com2,  dev_com3,  0x8000, 'COM2    ', 0x12
        driver dev_com3,  dev_com4,  0x8000, 'COM3    ', 0x22
        driver dev_com4,  0xFFFF,    0x8000, 'COM4    ', 0x32

mname:          db '               ', 0 ; AH=5Eh: the machine name, and
mname_cx:       dw 0                    ; CH = defined, CL = its NetBIOS number
; Windows 3.0's DOS manager (WIN386's DOSMGR) asks a DOS 5 for this table:
; INT 2Fh AX=1607h BX=0015h, answered by DOSMGRTB.KMD, which finds it with
; INT 2Fh AX=4C44h BX=6. Offsets in this segment. MS-DOS 5 keeps the
; caller's DS and BX in the first two; WIN386 only looks for MS-DOS's code
; that writes them, and not when the module says the patches are in place
dosmgr_tab:     db 5, 0                 ; DOS version
                dw dm_save, dm_save + 2, indos, dm_user, dm_crit
dm_save:        dw 0, 0
dm_user:        dw 0                    ; the machine number, one per VM
dm_crit:        dw 0                    ; the critical sections to patch: none
bufinfo:        dw 0, 0, 0, 0, 0, 0
fcb_table:      dw 0xFFFF, 0xFFFF, 0
nlsinfo:        db 1                    ; AH=65h AL=01: what follows,
                dw 38, 1, 437           ; country, code page, then AH=38h's
curinfo:        ; AH=38h, United States
                dw 0
                db '$', 0, 0, 0, 0
                db ',', 0, '.', 0, '-', 0, ':', 0
                db 0, 2, 0
                dw upcase
upcase_seg:     dw 0
                db ',', 0
                times 10 db 0

shellparm:      dw 0, PSP.tail, 0, PSP.fcb1, 0, PSP.fcb2, 0     ; segments: init
msg_swap:       db 13, 10, 'Insert diskette for drive '
msg_swapletter: db 'A: and press any key when ready', 13, 10, 0
msg_noshell:    db 'Bad or missing $'
msg_ended:      db ' has ended, press a key to restart it', 13, 10, '$'
msg_crlf:       equ $ - 3

; Our interrupt vectors point here, not into CODE, which DOS=HIGH moves
; when a driver may have taken a vector already (HIMEM: INT 2Fh)
%macro stub 1
s_%1:   db      0xEA                    ; jmp CODE:%1
        dw      %1, 0
%endmacro
stubs:
        stub    int0_entry
        stub    int1b_entry
        stub    int20_entry
        stub    int21_entry
        stub    int23_default
        stub    int24_default
        stub    int25_entry
        stub    int26_entry
        stub    int27_entry
        stub    int29_entry
        stub    int2f_entry
stubs_end:
d_iret: iret

; ------------------------------------------------------------------------
; Swappable data area, INT 21h AX=5D06h. All state of a running call must be
; inside, so that a resident program can save it and call DOS again.
        pad_to 0x320
sda:
criterr:        db 0
indos:          db 0
errdrive:       db 0xFF
errlocus:       db 0
errcode:        dw 0
erraction:      db 0
errclass:       db 0
errptr:         dd 0
dta:            dw 0x80, 0
cur_psp:        dw 0
sp23:           dw 0
retcode:        dw 0
curdrive:       db 0
breakflag:      db 0
SDA_ALWAYS      equ $ - sda
data_end:

        absolute data_end - data_begin
bss_begin:
user_sp:        resw 1                  ; caller's stack, keep in this order
user_ss:        resw 1
dpb:            resw 1                  ; drive being worked on
PATHMAX         equ 128                 ; as MS-DOS: a directory 66 at most
pathbuf:        resb PATHMAX            ; canonical path, "C:\DIR\FILE"
name11:         resb 12                 ; "FILE    EXT" being looked for
isroot:         resb 1                  ; the path names a root directory
cdsdrv:         resb 1                  ; drive whose CDS canon used
usrdrv:         resb 1                  ; and the one named, before ASSIGN
pathroot:       resw 1                  ; where its root ends in pathbuf
dirclus:        resw 1                  ; directory holding name11
srchattr:       resb 1
dircount:       resw 1                  ; index of the next directory entry
da_start:       resw 1                  ; directory position cache
da_rel:         resw 1
da_clus:        resw 1
dentry:         resb 32                 ; directory entry found
dentsec:        resw 2
dentidx:        resb 1
found_dev:      resw 1                  ; segment of the device the path names, or 0
found_ofs:      resw 1                  ; and offset of its header
sp24:           resw 1                  ; DOS stack during INT 24h
critok:         resb 1                  ; what INT 24h may answer (its AH)
canbenew:       resb 1                  ; lookup: only the last part is missing
newonly:        resb 1
crmode:         resb 1                  ; open mode of a file being created
extend:         resb 1                  ; locate may add clusters
fcbp:           resw 2                  ; FCB being worked on
fcbattr:        resb 1                  ; keep these two together
fcbext:         resb 1
fcbsig:         resb 1
fcbwrite:       resb 1
fcbcount:       resw 1
fcbrec:         resw 2
fcbsft:         resb SFT_size
rn_entry:       resb 32                 ; rename: the old entry
rn_sec:         resw 2
rn_dir:         resw 1
rn_dpb:         resw 1
rn_idx:         resb 1
io_left:        resw 1
io_done:        resw 1
io_run:         resw 1
io_tries:       resw 1
ioreq:          resb REQ_size           ; disk requests
conreq:         resb REQ_size           ; character requests
comahead:       resw 4                  ; COM1-4: a byte read ahead, 1 if there is one
conchar:        resb 1
best:           resw 1
largest:        resw 1
ex_mode:        resb 1                  ; EXEC
ex_sft:         resw 1
ex_parm:        resw 2
ex_env:         resw 1
ex_psp:         resw 1
ex_size:        resw 1
ex_load:        resw 1
ex_image:       resw 1
ex_reloc:       resw 1
ex_fill:        resw 1
ex_fcbax:       resw 1
ex_isexe:       resb 1
ex_parms:       resb 14
exehdr:         resb 32
ex_entry:       resw 4                  ; SP, SS, IP, CS
EXBUF           equ 128
exbuf:          resb EXBUF
clkbuf:         resw 3                  ; CLOCK$ record
linesft:        resw 1                  ; SFT of the CON a line comes from, or 0
linebuf_max:    resb 1                  ; cooked reads of CON
linebuf_len:    resb 1
linebuf:        resb 129
                alignb 2
                resb 384
err_stack:
                resb 512
disk_stack:
                resb 384
char_stack:
sda_end:
; ------------------------------------------------------------------------

con_column:     resb 1
con_pending:    resb 1                  ; scan code after a 0 byte
con_havepend:   resb 1
break_hit:      resb 1
in_hma:         resb 1                  ; 10h: the code is in the HMA
hma_next:       resw 1                  ; the HMA's free part, 0 for none
line_pos:       resw 1                  ; unread part of linebuf
line_left:      resw 1
days:           resw 1                  ; since 1980-01-01
memstrat:       resw 1
umb_link:       resb 1                  ; upper memory linked in: 1
verify:         resb 1
switchar:       resb 1
buf_seg:        resw 1                  ; buffers: 32 paragraphs each
buf_clock:      resw 1
bufs:           resw 1                  ; their table: drive, changed, sector (4),
bufs_end:       resw 1                  ; last use (2)
bufs_low:       resw 1                  ; entries from here on have their data
far_off:        resw 1                  ; at far_seg:far_off + n * 512, in the
far_seg:        resw 1                  ; HMA or a block apart (BUFFERS=n,,HMA)
nfiles:         resb 1
                alignb 2
sft2:           resw 1                  ; where file table entry 0 would be, for
                                        ; those from NFILES on
dpbs:           resw 1                  ; tables with an entry for each of [slots]
units:          resw 1
sft_table:      resb 6
sfts:           resb SFT_size * NFILES
dpt:            resb 12                 ; diskette parameters, INT 1Eh
p_list:         resw 1                  ; drive letters: see parts.asm
p_count:        resw 1
l_ss:           resw 1
l_sp:           resw 1
p_apply:        resb 1
bounce:         resb 512                ; below 64 KB, so always good for DMA
bss_end:
