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

        pad_to 0x04
                db 1                    ; the layout of this segment for
                                        ; SHARE: 0 DOS 3.x, 1 DOS 4-6. That
                                        ; of MS-DOS 5 where SHARE looks
        pad_to 0x08                     ; for MEM: what settings cost
                db 'LIONSDOS'
                dw SFT_size             ; bytes per file, buffer and drive letter
                dw 512 + 8
                dw CDS_size + DPB_size + UNIT_size
slots:          db 0                    ; letters there is room for
far_hma:        db 0                    ; 1: buffers in the HMA
far_n:          dw 0                    ; buffers not in this block (BUFFERS=n,,HMA)
retries:        dw 3                    ; sharing: tries, and the delay between
                dw 1                    ; them (AX=440Bh), as in MS-DOS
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
; File sharing: SHARE (MS-DOS 5's, Windows for Workgroups' VSHARE.386) puts
; its routines here, and sets share_on. The kernel calls them where MS-DOS
; 5 does, with its registers, on a DOS stack (SS = this segment). Without
; SHARE: sharing modes are not enforced, locks are an invalid function.
share_hooks:    dw share_no, DOSSEG     ; 90h: what for, see RBIL
                dw share_yes, DOSSEG    ; open: [cur_sft], [wfp_start]
                dw share_yes, DOSSEG    ; close: ES:DI = SFT
                dw share_no, DOSSEG     ; close all of a machine
                dw share_no, DOSSEG     ; close all of a process
                dw share_no, DOSSEG     ; close by name
                dw share_no, DOSSEG     ; lock: ES:DI, DS:DX, CX = 1
                dw share_no, DOSSEG     ; unlock: the same
                dw share_yes, DOSSEG    ; may CX bytes from [file_pos] be read
                dw share_no, DOSSEG     ; open files list
                dw share_no, DOSSEG     ; FCBs: from an SFT
                dw share_no, DOSSEG     ; FCBs: the first cluster
                dw share_yes, DOSSEG    ; FCBs: close a copy
                dw share_no, DOSSEG     ; close the newest
                dw share_no, DOSSEG     ; SFT ES:DI changed, AX: what
SH_OPEN         equ 0x94
SH_CLOSE        equ 0x98
SH_PROCESS      equ 0xA0
SH_LOCK         equ 0xA8
SH_UNLOCK       equ 0xAC
SH_CHECK        equ 0xB0
SH_UPDATE       equ 0xC8
share_no:       mov     ax, E_FUNC
                stc
                retf
share_yes:      clc
                retf

; Called while waiting for a key. Programs like SideKick search this segment
; for exactly these instructions to learn where the critical error flag is.
idle:           cmp     byte [criterr], 0
                jne     .ret
                int     0x28
.ret:           retf
idle_ptr:       dw idle, DOSSEG
mod_head:       dd 0                    ; the first kernel module (docs/MODULES.md)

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
                dw umb_head             ; MS-DOS 5 on: WIN386 links its
                                        ; upper memory in there
dm_save:        dw 0, 0
dm_user:        dw 0                    ; the machine number, one per VM
dm_crit:        dw 0                    ; the critical sections to patch: none
bufinfo:        dw 0, 0, 0, 0, 0, 0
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

d_iret: iret
; INT 13h goes through DOS, as in MS-DOS, so that INT 2Fh AH=13h can put a
; handler between DOS and the BIOS: Windows 3.1's WIN386 asks for the
; BIOS's there and puts its own in. boot13: INT 13h for a reboot
d_int13: db     0xEA
orig13: dd      0
boot13: dd      0
        pad_to 0x303
share_on:       db 0                    ; SHARE is there
; INT 19h, a restart that keeps the RAM: INT 13h to the BIOS's first, as
; the boot sector reads over DOS's data (MS-DOS does the same)
d_int19:
        xor     ax, ax
        mov     ds, ax
        mov     ax, [cs:boot13]
        mov     [0x13 * 4], ax
        mov     ax, [cs:boot13 + 2]
        mov     [0x13 * 4 + 2], ax
        jmp     far [cs:orig19]
orig19: dd      0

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
; Where SHARE reads them, the variables are where MS-DOS 5 has them; the
; rest fill the gaps. MSDOS: the offset, or an error when it is passed.
%macro MSDOS 1
        times   (%1) - $ resb 1
%endmacro
crmode:         resb 1                  ; open mode of a file being created
extend:         resb 1                  ; locate may add clusters
        MSDOS 0x33A
entry_ax:       resw 1                  ; AX of the INT 21h call
share_psp:      resw 1                  ; whose call it is, for SHARE
machine:        resw 1                  ; and on which computer: always 0
user_sp:        resw 1                  ; caller's stack, keep in this order
user_ss:        resw 1
dpb:            resw 1                  ; drive being worked on
isroot:         resb 1                  ; the path names a root directory
cdsdrv:         resb 1                  ; drive whose CDS canon used
usrdrv:         resb 1                  ; and the one named, before ASSIGN
pathroot:       resw 1                  ; where its root ends in pathbuf
dirclus:        resw 1                  ; directory holding name11
dircount:       resw 1                  ; index of the next directory entry
da_start:       resw 1                  ; directory position cache
da_rel:         resw 1
da_clus:        resw 1
dentsec:        resw 2
dentidx:        resb 1
critok:         resb 1                  ; what INT 24h may answer (its AH)
canbenew:       resb 1                  ; lookup: only the last part is missing
newonly:        resb 1
found_dev:      resw 1                  ; segment of the device the path names, or 0
found_ofs:      resw 1                  ; and offset of its header
sp24:           resw 1                  ; DOS stack during INT 24h
fcbattr:        resb 1                  ; keep these two together
fcbext:         resb 1
fcbsig:         resb 1
fcbwrite:       resb 1
fcbcount:       resw 1
fcbrec:         resw 2
fcb_table:      resw 3                  ; FCBS: a table of one entry, fcbsft
                                        ; (always free: its reference count
                                        ; stays 0); Windows 3.11's WIN386
                                        ; loops forever on a table of none
        MSDOS 0x3A9
lockrange:      resd 2                  ; AH=5Ch: start, length
conchar:        resb 1
best:           resw 1
largest:        resw 1
ex_sft:         resw 1
ex_parm:        resw 2
ex_env:         resw 1
        ; From here on what a network redirector (INT 2Fh AH=11h, net.asm)
        ; reads and writes, where MS-DOS 4 to 6 have it
        MSDOS 0x3BE
PATHMAX         equ 128                 ; as MS-DOS: a directory 66 at most
pathbuf:        resb PATHMAX            ; canonical path, "C:\DIR\FILE"
pathbuf2:       resb PATHMAX            ; the second one: a rename's new name
EXBUF           equ 128                 ; also EXEC's and AH=0Ah's (keeping the
exbuf           equ pathbuf2            ; template): no rename meanwhile
sdb:            resb 21                 ; a redirector's search, DTA's first part
dentry:         resb 32                 ; directory entry found (just after sdb)
cdscopy:        resb CDS_size           ; MS-DOS's copy of the CDS used
name11:         resb 12                 ; "FILE    EXT" being looked for
rn_sec:         resw 2
rn_dir:         resw 1
rn_dpb:         resw 1
io_left:        resw 1
io_done:        resw 1
io_run:         resw 1
io_tries:       resw 1
rn_idx:         resb 1
        MSDOS 0x56D
srchattr:       resb 1                  ; attributes searched for
netmode:        resb 1                  ; open mode, for a redirector
comahead:       resw 4                  ; COM1-4: a byte read ahead, 1 if there is one
netword:        resw 1                  ; on the stack of a redirector call
netdrv:         resb 1                  ; canon, logdrv: a redirected drive
baredev:        resb 1                  ; canon: 1 if a device without a path
                                        ; (LFN.KMD: right behind netdrv)
rn_entry:       resb 32                 ; rename: the old entry
        MSDOS 0x59E
cur_sft:        resd 1                  ; SFT being opened, for SHARE
cur_cds:        resd 1                  ; CDS of the drive, for a redirector
fcbp:           resw 2                  ; FCB being worked on
ex_mode:        resb 1                  ; EXEC
ex_isexe:       resb 1
        MSDOS 0x5AC
                resw 1                  ; FCB calls: handle, JFT entry (SHARE)
                resd 1
wfp_start:      resw 1                  ; = pathbuf: the name, for SHARE
                resw 1                  ; and a second one
ex_entry:       resw 4                  ; SP, SS, IP, CS
ex_parms:       resb 14
linesft:        resw 1                  ; SFT of the CON a line comes from, or 0
        MSDOS 0x5CE
file_pos:       resd 1                  ; where a read or write starts, for SHARE
exehdr:         resb 32
        MSDOS 0x5F4
netxflag:       resw 1                  ; AH=6Ch: the action, for a redirector
xopen:          resb 1                  ; bit 1: SHARE's errors without
                                        ; INT 24h (and AX=6C00h's 2000h);
                                        ; bit 0: AH=6Ch on a redirector's
sharerr:        resb 1                  ; 20h or 21h: why SHARE said no, for
                                        ; AH=59h (the program gets 5)
netfail:        resb 1                  ; a redirector's error: neterr maps it
        MSDOS 0x5FD
netact:         resw 1                  ; AH=6Ch: action, attributes and mode,
netattr:        resw 1                  ; for a redirector
netxmode:       resw 1
netxname:       resd 1                  ; and the caller's name, DS:SI
fcbsft:         resb SFT_size           ; also to ask SHARE about a file
ex_psp:         resw 1
ex_size:        resw 1
ex_load:        resw 1
ex_image:       resw 1
ex_reloc:       resw 1
ex_fill:        resw 1
ex_fcbax:       resw 1
clkbuf:         resw 3                  ; CLOCK$ record
linebuf_max:    resb 1                  ; cooked reads of CON
linebuf_len:    resb 1
linebuf:        resb 129
ioreq:          resb REQ_size           ; disk requests
conreq:         resb REQ_size           ; character requests
                alignb 2
                resb 384
err_stack:
                resb 512
disk_stack:
                resb 384
char_stack:
sda_end:
; Our interrupt vectors point here, not into CODE, which DOS=HIGH moves
; when a driver may have taken a vector already (HIMEM: INT 2Fh). Each a
; jmp CODE:entry, which i_codeseg writes (to i_stubs)
%macro stub 1
s_%1:   resb    5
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
netfatid:       resb 1                  ; AH=1Bh, 1Ch: a redirector's FAT ID
lfnhook:        resd 1                  ; LFN.KMD's AH=71h, 0 = none
lfnslots:       resb 1                  ; freeentry: free entries before it
bounce:         resb 512                ; below 64 KB, so always good for DMA
bss_end:
