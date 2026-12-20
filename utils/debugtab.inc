; SPDX-License-Identifier: GPL-3.0-only
; Written by tools/debugtab.py: DEBUG's tables of the 8086 and 8087.

K_none   equ 0
K_Eb     equ 1
K_Ew     equ 2
K_EbP    equ 3
K_EwP    equ 4
K_Gb     equ 5
K_Gw     equ 6
K_Sw     equ 7
K_Ib     equ 8
K_Iw     equ 9
K_Is     equ 10
K_AL     equ 11
K_AX     equ 12
K_CL     equ 13
K_DX     equ 14
K_ONE    equ 15
K_THREE  equ 16
K_Rb     equ 17
K_Rw     equ 18
K_SR     equ 19
K_Jb     equ 20
K_Jw     equ 21
K_Ap     equ 22
K_Ob     equ 23
K_Ow     equ 24
S_NONE   equ 0
S_WORD   equ 1
S_DWORD  equ 2
S_QWORD  equ 3
S_TBYTE  equ 4
F_ST     equ 0
F_IST    equ 1
F_I      equ 2
F_ESC    equ 3
F_RM     equ 4
F_FNOP   equ 5
F_FDB    equ 6
F_FDE    equ 7
M_ADD      equ 0
M_PUSH     equ 1
M_POP      equ 2
M_OR       equ 3
M_DB       equ 4
M_ADC      equ 5
M_SBB      equ 6
M_AND      equ 7
M_ESP      equ 8
M_DAA      equ 9
M_SUB      equ 10
M_CSP      equ 11
M_DAS      equ 12
M_XOR      equ 13
M_SSP      equ 14
M_AAA      equ 15
M_CMP      equ 16
M_DSP      equ 17
M_AAS      equ 18
M_INC      equ 19
M_DEC      equ 20
M_JO       equ 21
M_JNO      equ 22
M_JB       equ 23
M_JNB      equ 24
M_JZ       equ 25
M_JNZ      equ 26
M_JBE      equ 27
M_JA       equ 28
M_JS       equ 29
M_JNS      equ 30
M_JPE      equ 31
M_JPO      equ 32
M_JL       equ 33
M_JGE      equ 34
M_JLE      equ 35
M_JG       equ 36
M_TEST     equ 37
M_XCHG     equ 38
M_MOV      equ 39
M_LEA      equ 40
M_NOP      equ 41
M_CBW      equ 42
M_CWD      equ 43
M_CALL     equ 44
M_WAIT     equ 45
M_PUSHF    equ 46
M_POPF     equ 47
M_SAHF     equ 48
M_LAHF     equ 49
M_MOVSB    equ 50
M_MOVSW    equ 51
M_CMPSB    equ 52
M_CMPSW    equ 53
M_STOSB    equ 54
M_STOSW    equ 55
M_LODSB    equ 56
M_LODSW    equ 57
M_SCASB    equ 58
M_SCASW    equ 59
M_RET      equ 60
M_LES      equ 61
M_LDS      equ 62
M_RETF     equ 63
M_INT      equ 64
M_INTO     equ 65
M_IRET     equ 66
M_AAM      equ 67
M_AAD      equ 68
M_XLAT     equ 69
M_LOOPNZ   equ 70
M_LOOPZ    equ 71
M_LOOP     equ 72
M_JCXZ     equ 73
M_IN       equ 74
M_OUT      equ 75
M_JMP      equ 76
M_LOCK     equ 77
M_REPNZ    equ 78
M_REPZ     equ 79
M_HLT      equ 80
M_CMC      equ 81
M_CLC      equ 82
M_STC      equ 83
M_CLI      equ 84
M_STI      equ 85
M_CLD      equ 86
M_STD      equ 87
M_ROL      equ 88
M_ROR      equ 89
M_RCL      equ 90
M_RCR      equ 91
M_SHL      equ 92
M_SHR      equ 93
M_QQQ      equ 94
M_SAR      equ 95
M_NOT      equ 96
M_NEG      equ 97
M_MUL      equ 98
M_IMUL     equ 99
M_DIV      equ 100
M_IDIV     equ 101
M_FADD     equ 102
M_FMUL     equ 103
M_FCOM     equ 104
M_FCOMP    equ 105
M_FSUB     equ 106
M_FSUBR    equ 107
M_FDIV     equ 108
M_FDIVR    equ 109
M_FLD      equ 110
M_ESC      equ 111
M_FST      equ 112
M_FSTP     equ 113
M_FLDENV   equ 114
M_FLDCW    equ 115
M_FSTENV   equ 116
M_FSTCW    equ 117
M_FIADD    equ 118
M_FIMUL    equ 119
M_FICOM    equ 120
M_FICOMP   equ 121
M_FISUB    equ 122
M_FISUBR   equ 123
M_FIDIV    equ 124
M_FIDIVR   equ 125
M_FILD     equ 126
M_FIST     equ 127
M_FISTP    equ 128
M_FRSTOR   equ 129
M_FSAVE    equ 130
M_FSTSW    equ 131
M_FBLD     equ 132
M_FBSTP    equ 133
M_FXCH     equ 134
M_FFREE    equ 135
M_FADDP    equ 136
M_FMULP    equ 137
M_FSUBRP   equ 138
M_FSUBP    equ 139
M_FDIVRP   equ 140
M_FDIVP    equ 141
M_FCHS     equ 142
M_FABS     equ 143
M_FTST     equ 144
M_FXAM     equ 145
M_FLD1     equ 146
M_FLDL2T   equ 147
M_FLDL2E   equ 148
M_FLDPI    equ 149
M_FLDLG2   equ 150
M_FLDLN2   equ 151
M_FLDZ     equ 152
M_F2XM1    equ 153
M_FYL2X    equ 154
M_FPTAN    equ 155
M_FPATAN   equ 156
M_FXTRACT  equ 157
M_FDECSTP  equ 158
M_FINCSTP  equ 159
M_FPREM    equ 160
M_FYL2XP1  equ 161
M_FSQRT    equ 162
M_FRNDINT  equ 163
M_FSCALE   equ 164
M_FENI     equ 165
M_FDISI    equ 166
M_FCLEX    equ 167
M_FINIT    equ 168
M_FNOP     equ 169
M_FCOMPP   equ 170
G_G1     equ 0xf0
G_G2     equ 0xf1
G_G3     equ 0xf2
G_G4     equ 0xf3
G_FPU     equ 0xf4

; the names, each with a 0
names:
        db      'ADD', 0
        db      'PUSH', 0
        db      'POP', 0
        db      'OR', 0
        db      'DB', 0
        db      'ADC', 0
        db      'SBB', 0
        db      'AND', 0
        db      'ES:', 0
        db      'DAA', 0
        db      'SUB', 0
        db      'CS:', 0
        db      'DAS', 0
        db      'XOR', 0
        db      'SS:', 0
        db      'AAA', 0
        db      'CMP', 0
        db      'DS:', 0
        db      'AAS', 0
        db      'INC', 0
        db      'DEC', 0
        db      'JO', 0
        db      'JNO', 0
        db      'JB', 0
        db      'JNB', 0
        db      'JZ', 0
        db      'JNZ', 0
        db      'JBE', 0
        db      'JA', 0
        db      'JS', 0
        db      'JNS', 0
        db      'JPE', 0
        db      'JPO', 0
        db      'JL', 0
        db      'JGE', 0
        db      'JLE', 0
        db      'JG', 0
        db      'TEST', 0
        db      'XCHG', 0
        db      'MOV', 0
        db      'LEA', 0
        db      'NOP', 0
        db      'CBW', 0
        db      'CWD', 0
        db      'CALL', 0
        db      'WAIT', 0
        db      'PUSHF', 0
        db      'POPF', 0
        db      'SAHF', 0
        db      'LAHF', 0
        db      'MOVSB', 0
        db      'MOVSW', 0
        db      'CMPSB', 0
        db      'CMPSW', 0
        db      'STOSB', 0
        db      'STOSW', 0
        db      'LODSB', 0
        db      'LODSW', 0
        db      'SCASB', 0
        db      'SCASW', 0
        db      'RET', 0
        db      'LES', 0
        db      'LDS', 0
        db      'RETF', 0
        db      'INT', 0
        db      'INTO', 0
        db      'IRET', 0
        db      'AAM', 0
        db      'AAD', 0
        db      'XLAT', 0
        db      'LOOPNZ', 0
        db      'LOOPZ', 0
        db      'LOOP', 0
        db      'JCXZ', 0
        db      'IN', 0
        db      'OUT', 0
        db      'JMP', 0
        db      'LOCK', 0
        db      'REPNZ', 0
        db      'REPZ', 0
        db      'HLT', 0
        db      'CMC', 0
        db      'CLC', 0
        db      'STC', 0
        db      'CLI', 0
        db      'STI', 0
        db      'CLD', 0
        db      'STD', 0
        db      'ROL', 0
        db      'ROR', 0
        db      'RCL', 0
        db      'RCR', 0
        db      'SHL', 0
        db      'SHR', 0
        db      '???', 0
        db      'SAR', 0
        db      'NOT', 0
        db      'NEG', 0
        db      'MUL', 0
        db      'IMUL', 0
        db      'DIV', 0
        db      'IDIV', 0
        db      'FADD', 0
        db      'FMUL', 0
        db      'FCOM', 0
        db      'FCOMP', 0
        db      'FSUB', 0
        db      'FSUBR', 0
        db      'FDIV', 0
        db      'FDIVR', 0
        db      'FLD', 0
        db      'ESC', 0
        db      'FST', 0
        db      'FSTP', 0
        db      'FLDENV', 0
        db      'FLDCW', 0
        db      'FSTENV', 0
        db      'FSTCW', 0
        db      'FIADD', 0
        db      'FIMUL', 0
        db      'FICOM', 0
        db      'FICOMP', 0
        db      'FISUB', 0
        db      'FISUBR', 0
        db      'FIDIV', 0
        db      'FIDIVR', 0
        db      'FILD', 0
        db      'FIST', 0
        db      'FISTP', 0
        db      'FRSTOR', 0
        db      'FSAVE', 0
        db      'FSTSW', 0
        db      'FBLD', 0
        db      'FBSTP', 0
        db      'FXCH', 0
        db      'FFREE', 0
        db      'FADDP', 0
        db      'FMULP', 0
        db      'FSUBRP', 0
        db      'FSUBP', 0
        db      'FDIVRP', 0
        db      'FDIVP', 0
        db      'FCHS', 0
        db      'FABS', 0
        db      'FTST', 0
        db      'FXAM', 0
        db      'FLD1', 0
        db      'FLDL2T', 0
        db      'FLDL2E', 0
        db      'FLDPI', 0
        db      'FLDLG2', 0
        db      'FLDLN2', 0
        db      'FLDZ', 0
        db      'F2XM1', 0
        db      'FYL2X', 0
        db      'FPTAN', 0
        db      'FPATAN', 0
        db      'FXTRACT', 0
        db      'FDECSTP', 0
        db      'FINCSTP', 0
        db      'FPREM', 0
        db      'FYL2XP1', 0
        db      'FSQRT', 0
        db      'FRNDINT', 0
        db      'FSCALE', 0
        db      'FENI', 0
        db      'FDISI', 0
        db      'FCLEX', 0
        db      'FINIT', 0
        db      'FNOP', 0
        db      'FCOMPP', 0

; each opcode: name (or G_), operand form
optab:
        db      0x00,  0, 0x00,  1, 0x00,  2, 0x00,  3, 0x00,  4, 0x00,  5, 0x01,  6, 0x02,  6   ; 00
        db      0x03,  0, 0x03,  1, 0x03,  2, 0x03,  3, 0x03,  4, 0x03,  5, 0x01,  6, 0x04,  7   ; 08
        db      0x05,  0, 0x05,  1, 0x05,  2, 0x05,  3, 0x05,  4, 0x05,  5, 0x01,  6, 0x02,  6   ; 10
        db      0x06,  0, 0x06,  1, 0x06,  2, 0x06,  3, 0x06,  4, 0x06,  5, 0x01,  6, 0x02,  6   ; 18
        db      0x07,  0, 0x07,  1, 0x07,  2, 0x07,  3, 0x07,  4, 0x07,  5, 0x08,  7, 0x09,  7   ; 20
        db      0x0a,  0, 0x0a,  1, 0x0a,  2, 0x0a,  3, 0x0a,  4, 0x0a,  5, 0x0b,  7, 0x0c,  7   ; 28
        db      0x0d,  0, 0x0d,  1, 0x0d,  2, 0x0d,  3, 0x0d,  4, 0x0d,  5, 0x0e,  7, 0x0f,  7   ; 30
        db      0x10,  0, 0x10,  1, 0x10,  2, 0x10,  3, 0x10,  4, 0x10,  5, 0x11,  7, 0x12,  7   ; 38
        db      0x13,  8, 0x13,  8, 0x13,  8, 0x13,  8, 0x13,  8, 0x13,  8, 0x13,  8, 0x13,  8   ; 40
        db      0x14,  8, 0x14,  8, 0x14,  8, 0x14,  8, 0x14,  8, 0x14,  8, 0x14,  8, 0x14,  8   ; 48
        db      0x01,  8, 0x01,  8, 0x01,  8, 0x01,  8, 0x01,  8, 0x01,  8, 0x01,  8, 0x01,  8   ; 50
        db      0x02,  8, 0x02,  8, 0x02,  8, 0x02,  8, 0x02,  8, 0x02,  8, 0x02,  8, 0x02,  8   ; 58
        db      0x04,  7, 0x04,  7, 0x04,  7, 0x04,  7, 0x04,  7, 0x04,  7, 0x04,  7, 0x04,  7   ; 60
        db      0x04,  7, 0x04,  7, 0x04,  7, 0x04,  7, 0x04,  7, 0x04,  7, 0x04,  7, 0x04,  7   ; 68
        db      0x15,  9, 0x16,  9, 0x17,  9, 0x18,  9, 0x19,  9, 0x1a,  9, 0x1b,  9, 0x1c,  9   ; 70
        db      0x1d,  9, 0x1e,  9, 0x1f,  9, 0x20,  9, 0x21,  9, 0x22,  9, 0x23,  9, 0x24,  9   ; 78
        db      0xf0, 10, 0xf0, 11, 0xf0, 10, 0xf0, 12, 0x25,  2, 0x25,  3, 0x26,  2, 0x26,  3   ; 80
        db      0x27,  0, 0x27,  1, 0x27,  2, 0x27,  3, 0x27, 13, 0x28,  3, 0x27, 14, 0x02, 15   ; 88
        db      0x29,  7, 0x26, 16, 0x26, 16, 0x26, 16, 0x26, 16, 0x26, 16, 0x26, 16, 0x26, 16   ; 90
        db      0x2a,  7, 0x2b,  7, 0x2c, 17, 0x2d,  7, 0x2e,  7, 0x2f,  7, 0x30,  7, 0x31,  7   ; 98
        db      0x27, 18, 0x27, 19, 0x27, 20, 0x27, 21, 0x32,  7, 0x33,  7, 0x34,  7, 0x35,  7   ; A0
        db      0x25,  4, 0x25,  5, 0x36,  7, 0x37,  7, 0x38,  7, 0x39,  7, 0x3a,  7, 0x3b,  7   ; A8
        db      0x27, 22, 0x27, 22, 0x27, 22, 0x27, 22, 0x27, 22, 0x27, 22, 0x27, 22, 0x27, 22   ; B0
        db      0x27, 23, 0x27, 23, 0x27, 23, 0x27, 23, 0x27, 23, 0x27, 23, 0x27, 23, 0x27, 23   ; B8
        db      0x04,  7, 0x04,  7, 0x3c, 24, 0x3c,  7, 0x3d,  3, 0x3e,  3, 0x27, 10, 0x27, 11   ; C0
        db      0x04,  7, 0x04,  7, 0x3f, 24, 0x3f,  7, 0x40, 25, 0x40, 26, 0x41,  7, 0x42,  7   ; C8
        db      0xf1, 27, 0xf1, 28, 0xf1, 29, 0xf1, 30, 0x43, 26, 0x44, 26, 0x04,  7, 0x45,  7   ; D0
        db      0xf4,  7, 0xf4,  7, 0xf4,  7, 0xf4,  7, 0xf4,  7, 0xf4,  7, 0xf4,  7, 0xf4,  7   ; D8
        db      0x46,  9, 0x47,  9, 0x48,  9, 0x49,  9, 0x4a,  4, 0x4a, 31, 0x4b, 32, 0x4b, 33   ; E0
        db      0x2c, 34, 0x4c, 34, 0x4c, 17, 0x4c,  9, 0x4a, 35, 0x4a, 36, 0x4b, 37, 0x4b, 38   ; E8
        db      0x4d,  7, 0x04,  7, 0x4e,  7, 0x4f,  7, 0x50,  7, 0x51,  7, 0xf2, 10, 0xf2, 11   ; F0
        db      0x52,  7, 0x53,  7, 0x54,  7, 0x55,  7, 0x56,  7, 0x57,  7, 0xf3, 39, 0xf3, 15   ; F8

; the operand forms: two kinds each
forms:
        db      K_Eb, K_Gb
        db      K_Ew, K_Gw
        db      K_Gb, K_Eb
        db      K_Gw, K_Ew
        db      K_AL, K_Ib
        db      K_AX, K_Iw
        db      K_SR, K_none
        db      K_none, K_none
        db      K_Rw, K_none
        db      K_Jb, K_none
        db      K_EbP, K_Ib
        db      K_EwP, K_Iw
        db      K_EwP, K_Is
        db      K_Ew, K_Sw
        db      K_Sw, K_Ew
        db      K_Ew, K_none
        db      K_Rw, K_AX
        db      K_Ap, K_none
        db      K_AL, K_Ob
        db      K_AX, K_Ow
        db      K_Ob, K_AL
        db      K_Ow, K_AX
        db      K_Rb, K_Ib
        db      K_Rw, K_Iw
        db      K_Iw, K_none
        db      K_THREE, K_none
        db      K_Ib, K_none
        db      K_EbP, K_ONE
        db      K_EwP, K_ONE
        db      K_EbP, K_CL
        db      K_EwP, K_CL
        db      K_AX, K_Ib
        db      K_Ib, K_AL
        db      K_Ib, K_AX
        db      K_Jw, K_none
        db      K_AL, K_DX
        db      K_AX, K_DX
        db      K_DX, K_AL
        db      K_DX, K_AX
        db      K_Eb, K_none

; the names of the groups G1-G4 by reg
groups:
        db        0,   3,   5,   6,   7,  10,  13,  16
        db       88,  89,  90,  91,  92,  93,  94,  95
        db       37,  94,  96,  97,  98,  99, 100, 101
        db       19,  20,  44,  44,  76,  76,   1,  94

; 8087 memory forms by opcode & 7 and reg: name, size
fmem:
        db      102, 2, 103, 2, 104, 2, 105, 2, 106, 2, 107, 2, 108, 2, 109, 2
        db      110, 2, 111, 0, 112, 2, 113, 2, 114, 0, 115, 0, 116, 0, 117, 0
        db      118, 2, 119, 2, 120, 2, 121, 2, 122, 2, 123, 2, 124, 2, 125, 2
        db      126, 2, 111, 0, 127, 2, 128, 2, 111, 0, 110, 4, 111, 0, 113, 4
        db      102, 3, 103, 3, 104, 3, 105, 3, 106, 3, 107, 3, 108, 3, 109, 3
        db      110, 3, 111, 0, 112, 3, 113, 3, 129, 0, 111, 0, 130, 0, 131, 0
        db      118, 1, 119, 1, 120, 1, 121, 1, 122, 1, 123, 1, 124, 1, 125, 1
        db      126, 1, 111, 0, 127, 1, 128, 1, 132, 4, 126, 3, 133, 4, 128, 3

; 8087 register forms by opcode & 7 and reg: name, form
freg:
        db      0x66, 0, 0x67, 0, 0x68, 2, 0x69, 2, 0x6a, 0, 0x6b, 0, 0x6c, 0, 0x6d, 0
        db      0x6e, 2, 0x86, 2, 0xff, 5, 0x71, 2, 0xff, 4, 0xff, 4, 0xff, 4, 0xff, 4
        db      0xff, 3, 0xff, 3, 0xff, 3, 0xff, 3, 0xff, 3, 0xff, 3, 0xff, 3, 0xff, 3
        db      0xff, 3, 0xff, 3, 0xff, 3, 0xff, 3, 0xff, 6, 0xff, 3, 0xff, 3, 0xff, 3
        db      0x66, 1, 0x67, 1, 0x68, 2, 0x69, 2, 0x6b, 1, 0x6a, 1, 0x6d, 1, 0x6c, 1
        db      0x87, 2, 0x86, 2, 0x70, 2, 0x71, 2, 0xff, 3, 0xff, 3, 0xff, 3, 0xff, 3
        db      0x88, 1, 0x89, 1, 0x69, 2, 0xff, 7, 0x8a, 1, 0x8b, 1, 0x8c, 1, 0x8d, 1
        db      0x87, 2, 0x86, 2, 0x70, 2, 0x71, 2, 0xff, 3, 0xff, 3, 0xff, 3, 0xff, 3

; D9 register forms with reg 4-7, by reg and rm (0FFh: none)
frm:
        db      0x8e, 0x8f, 0xff, 0xff, 0x90, 0x91, 0xff, 0xff
        db      0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0xff
        db      0x99, 0x9a, 0x9b, 0x9c, 0x9d, 0xff, 0x9e, 0x9f
        db      0xa0, 0xa1, 0xa2, 0xff, 0xa3, 0xa4, 0xff, 0xff

; DB E0-E3
fdb:
        db      165, 166, 167, 168
NFORMS  equ 40
NNAMES  equ 171
