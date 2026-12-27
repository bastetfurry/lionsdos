; SPDX-License-Identifier: GPL-3.0-only
; TCPIP.KMD's interface (modules/tcpip.asm, docs/NETWORK.md), a LionsDOS
; extension. A program finds the module by its name in the kernel's list
; (net.inc: tcpfind) and calls its entry far, at TCPIP_ENTRY of its
; segment: AH = the function. Carry: AX = an error. BX, CX, DX, SI and DI
; may change where they return nothing; DS, ES, BP and the stack stay.
; Addresses are 4 bytes in network order, ports numbers as usual.

TCPIP_ENTRY     equ     26              ; behind the module's header

%macro tcall 0                          ; a program's call, [tcpip] = entry
        call    far [tcpip]
%endmacro

T_INFO          equ     0               ; ES:DI <- struc CFG, CX = its size,
                                        ; AX = the version, 1
T_SET           equ     1               ; DS:SI: address, mask, gateway, DNS,
                                        ; 16 bytes; no DHCP from now on
T_DHCP          equ     2               ; ask a DHCP server now (some seconds)
T_RESOLVE       equ     3               ; DS:SI = a name or a.b.c.d, ends
                                        ; with 0: ES:DI <- its address
T_STAMP         equ     4               ; DX:AX = now, in the timer's 1193182
                                        ; Hz (the timer in mode 2: PING)
T_PING          equ     5               ; DS:SI -> address, CX = bytes of
                                        ; data (up to 1472), DX = sequence
T_PONG          equ     6               ; ES:DI <- struc PONG, the last echo
                                        ; reply; TE_NODATA if none came
T_UOPEN         equ     7               ; UDP: BX = our port (0: any), DS:SI
                                        ; -> address and port (word) of the
                                        ; other side: AX = handle, BX = port
T_USEND         equ     8               ; BX = handle, DS:SI = data, CX bytes
T_URECV         equ     9               ; BX = handle, ES:DI = room, CX its
                                        ; size: CX = bytes of the next
                                        ; datagram (more are dropped);
                                        ; TE_NODATA if none is there
T_UCLOSE        equ     10              ; BX = handle
; TCP: a handle is a connection. Nothing waits: open, then T_TSTATUS until
; it is S_ESTAB; T_TSEND takes what fits, T_TRECV gives what came
T_TOPEN         equ     11              ; BX = our port (0: any), DS:SI ->
                                        ; address and port: AX = handle
T_TLISTEN       equ     12              ; BX = our port: AX = handle; it
                                        ; takes the first that calls
T_TSEND         equ     13              ; BX, DS:SI = data, CX bytes: CX =
                                        ; how many it took (0: no room yet)
T_TRECV         equ     14              ; BX, ES:DI = room, CX its size: CX
                                        ; = bytes (0: none yet); TE_CLOSED
                                        ; when the other side has sent all
T_TSTATUS       equ     15              ; BX: AL = state (S_), AH = error,
                                        ; CX = bytes to read, DX = room to
                                        ; send
T_TCLOSE        equ     16              ; BX: we send no more (FIN), but
                                        ; still receive
T_TFREE         equ     17              ; BX: done with it; waits up to 5 s
                                        ; for the other side to take our FIN
T_TABORT        equ     18              ; BX: reset, and done with it
T_FUNCS         equ     19

S_CLOSED        equ     0               ; TCP's states
S_LISTEN        equ     1
S_SYNSENT       equ     2
S_SYNRCVD       equ     3
S_ESTAB         equ     4
S_FINWAIT1      equ     5
S_FINWAIT2      equ     6
S_CLOSEWAIT     equ     7
S_CLOSING       equ     8
S_LASTACK       equ     9
S_TIMEWAIT      equ     10

TE_FUNC         equ     1               ; no such function
TE_HANDLE       equ     2               ; no such handle
TE_NOSOCK       equ     3               ; all in use
TE_NODATA       equ     4               ; nothing there yet
TE_TIMEOUT      equ     5               ; no answer
TE_NOROUTE      equ     6               ; nobody answers to ARP, no gateway
TE_NONAME       equ     7               ; no such name
TE_NOADDR       equ     8               ; no address or DNS server known
TE_SIZE         equ     9               ; too long
TE_SEND         equ     10              ; the packet driver failed
TE_CLOSED       equ     11              ; the other side sent all it had
TE_RESET        equ     12              ; refused or reset by the other side
TE_NOTCONN      equ     13              ; not connected (any more)

struc CFG
.ip:            resb 4
.mask:          resb 4
.gw:            resb 4
.dns:           resb 4
.mac:           resb 6
.server:        resb 4                  ; the DHCP server
.lease:         resd 1                  ; seconds
.dhcp:          resb 1                  ; 1: from DHCP
.pdint:         resb 1                  ; the packet driver's INT
endstruc

struc PONG
.ip:            resb 4                  ; who answered
.seq:           resw 1
.size:          resw 1                  ; bytes of data
.ttl:           resb 1
                resb 1
.stamp:         resd 1                  ; when, as T_STAMP
endstruc
