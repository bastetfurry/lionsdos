#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Writes utils/debugtab.inc: DEBUG's tables of the 8086 and 8087
instructions, which its disassembler and assembler share.

  python3 tools/debugtab.py > utils/debugtab.inc

Each opcode: a mnemonic (or a group) and an operand form, a pair of operand
kinds. The names end with a 0; their number is their place in the list."""

# operand kinds (the K_ equates in the output)
KINDS = ["none", "Eb", "Ew", "EbP", "EwP", "Gb", "Gw", "Sw", "Ib", "Iw", "Is", "AL", "AX",
         "CL", "DX", "ONE", "THREE", "Rb", "Rw", "SR", "Jb", "Jw", "Ap", "Ob", "Ow"]

GROUPS = {"G1": ["ADD", "OR", "ADC", "SBB", "AND", "SUB", "XOR", "CMP"],
          "G2": ["ROL", "ROR", "RCL", "RCR", "SHL", "SHR", "???", "SAR"],
          "G3": ["TEST", "???", "NOT", "NEG", "MUL", "IMUL", "DIV", "IDIV"],
          "G4": ["INC", "DEC", "CALL", "CALL", "JMP", "JMP", "PUSH", "???"]}

ALU = ["ADD", "OR", "ADC", "SBB", "AND", "SUB", "XOR", "CMP"]
JCC = ["JO", "JNO", "JB", "JNB", "JZ", "JNZ", "JBE", "JA",
       "JS", "JNS", "JPE", "JPO", "JL", "JGE", "JLE", "JG"]
SEG = ["ES", "CS", "SS", "DS"]

op = [None] * 256
for i, name in enumerate(ALU):
    b = i * 8
    op[b + 0] = (name, "Eb", "Gb")
    op[b + 1] = (name, "Ew", "Gw")
    op[b + 2] = (name, "Gb", "Eb")
    op[b + 3] = (name, "Gw", "Ew")
    op[b + 4] = (name, "AL", "Ib")
    op[b + 5] = (name, "AX", "Iw")
for i, s in enumerate(SEG):
    op[0x06 + i * 8] = ("PUSH", "SR", "none")
    op[0x26 + i * 8] = (s + ":", "none", "none")
op[0x07] = ("POP", "SR", "none")
op[0x17] = ("POP", "SR", "none")
op[0x1F] = ("POP", "SR", "none")
op[0x0F] = ("DB", "none", "none")
for b, name in ((0x27, "DAA"), (0x2F, "DAS"), (0x37, "AAA"), (0x3F, "AAS")):
    op[b] = (name, "none", "none")
for r in range(8):
    op[0x40 + r] = ("INC", "Rw", "none")
    op[0x48 + r] = ("DEC", "Rw", "none")
    op[0x50 + r] = ("PUSH", "Rw", "none")
    op[0x58 + r] = ("POP", "Rw", "none")
    op[0xB0 + r] = ("MOV", "Rb", "Ib")
    op[0xB8 + r] = ("MOV", "Rw", "Iw")
for b in range(0x60, 0x70):
    op[b] = ("DB", "none", "none")
for i, name in enumerate(JCC):
    op[0x70 + i] = (name, "Jb", "none")
op[0x80] = ("G1", "EbP", "Ib")
op[0x81] = ("G1", "EwP", "Iw")
op[0x82] = ("G1", "EbP", "Ib")
op[0x83] = ("G1", "EwP", "Is")
op[0x84] = ("TEST", "Gb", "Eb")
op[0x85] = ("TEST", "Gw", "Ew")
op[0x86] = ("XCHG", "Gb", "Eb")
op[0x87] = ("XCHG", "Gw", "Ew")
op[0x88] = ("MOV", "Eb", "Gb")
op[0x89] = ("MOV", "Ew", "Gw")
op[0x8A] = ("MOV", "Gb", "Eb")
op[0x8B] = ("MOV", "Gw", "Ew")
op[0x8C] = ("MOV", "Ew", "Sw")
op[0x8D] = ("LEA", "Gw", "Ew")
op[0x8E] = ("MOV", "Sw", "Ew")
op[0x8F] = ("POP", "Ew", "none")
op[0x90] = ("NOP", "none", "none")
for r in range(1, 8):
    op[0x90 + r] = ("XCHG", "Rw", "AX")
for b, name in ((0x98, "CBW"), (0x99, "CWD"), (0x9B, "WAIT"), (0x9C, "PUSHF"), (0x9D, "POPF"),
                (0x9E, "SAHF"), (0x9F, "LAHF"), (0xA4, "MOVSB"), (0xA5, "MOVSW"), (0xA6, "CMPSB"),
                (0xA7, "CMPSW"), (0xAA, "STOSB"), (0xAB, "STOSW"), (0xAC, "LODSB"), (0xAD, "LODSW"),
                (0xAE, "SCASB"), (0xAF, "SCASW"), (0xC3, "RET"), (0xCB, "RETF"), (0xCE, "INTO"),
                (0xCF, "IRET"), (0xD7, "XLAT"), (0xF0, "LOCK"), (0xF2, "REPNZ"), (0xF3, "REPZ"),
                (0xF4, "HLT"), (0xF5, "CMC"), (0xF8, "CLC"), (0xF9, "STC"), (0xFA, "CLI"),
                (0xFB, "STI"), (0xFC, "CLD"), (0xFD, "STD")):
    op[b] = (name, "none", "none")
op[0x9A] = ("CALL", "Ap", "none")
op[0xA0] = ("MOV", "AL", "Ob")
op[0xA1] = ("MOV", "AX", "Ow")
op[0xA2] = ("MOV", "Ob", "AL")
op[0xA3] = ("MOV", "Ow", "AX")
op[0xA8] = ("TEST", "AL", "Ib")
op[0xA9] = ("TEST", "AX", "Iw")
op[0xC2] = ("RET", "Iw", "none")
op[0xCA] = ("RETF", "Iw", "none")
op[0xC4] = ("LES", "Gw", "Ew")
op[0xC5] = ("LDS", "Gw", "Ew")
op[0xC6] = ("MOV", "EbP", "Ib")
op[0xC7] = ("MOV", "EwP", "Iw")
for b in (0xC0, 0xC1, 0xC8, 0xC9, 0xD6, 0xF1):
    op[b] = ("DB", "none", "none")
op[0xCC] = ("INT", "THREE", "none")
op[0xCD] = ("INT", "Ib", "none")
op[0xD0] = ("G2", "EbP", "ONE")
op[0xD1] = ("G2", "EwP", "ONE")
op[0xD2] = ("G2", "EbP", "CL")
op[0xD3] = ("G2", "EwP", "CL")
op[0xD4] = ("AAM", "Ib", "none")
op[0xD5] = ("AAD", "Ib", "none")
for b in range(0xD8, 0xE0):
    op[b] = ("FPU", "none", "none")
for b, name in ((0xE0, "LOOPNZ"), (0xE1, "LOOPZ"), (0xE2, "LOOP"), (0xE3, "JCXZ"), (0xEB, "JMP")):
    op[b] = (name, "Jb", "none")
op[0xE4] = ("IN", "AL", "Ib")
op[0xE5] = ("IN", "AX", "Ib")
op[0xE6] = ("OUT", "Ib", "AL")
op[0xE7] = ("OUT", "Ib", "AX")
op[0xE8] = ("CALL", "Jw", "none")
op[0xE9] = ("JMP", "Jw", "none")
op[0xEA] = ("JMP", "Ap", "none")
op[0xEC] = ("IN", "AL", "DX")
op[0xED] = ("IN", "AX", "DX")
op[0xEE] = ("OUT", "DX", "AL")
op[0xEF] = ("OUT", "DX", "AX")
op[0xF6] = ("G3", "EbP", "Ib")
op[0xF7] = ("G3", "EwP", "Iw")
op[0xFE] = ("G4", "Eb", "none")
op[0xFF] = ("G4", "Ew", "none")
assert all(op), [hex(i) for i, o in enumerate(op) if not o]

# 8087, memory forms: (opcode & 7, reg) -> (name, size); "ESC": the odd form
SIZES = ["", "WORD", "DWORD", "QWORD", "TBYTE"]
ARITH = ["FADD", "FMUL", "FCOM", "FCOMP", "FSUB", "FSUBR", "FDIV", "FDIVR"]
FMEM = {0: [(n, "DWORD") for n in ARITH],
        1: [("FLD", "DWORD"), ("ESC", ""), ("FST", "DWORD"), ("FSTP", "DWORD"),
            ("FLDENV", ""), ("FLDCW", ""), ("FSTENV", ""), ("FSTCW", "")],
        2: [("FI" + n[1:], "DWORD") for n in ARITH],
        3: [("FILD", "DWORD"), ("ESC", ""), ("FIST", "DWORD"), ("FISTP", "DWORD"),
            ("ESC", ""), ("FLD", "TBYTE"), ("ESC", ""), ("FSTP", "TBYTE")],
        4: [(n, "QWORD") for n in ARITH],
        5: [("FLD", "QWORD"), ("ESC", ""), ("FST", "QWORD"), ("FSTP", "QWORD"),
            ("FRSTOR", ""), ("ESC", ""), ("FSAVE", ""), ("FSTSW", "")],
        6: [("FI" + n[1:], "WORD") for n in ARITH],
        7: [("FILD", "WORD"), ("ESC", ""), ("FIST", "WORD"), ("FISTP", "WORD"),
            ("FBLD", "TBYTE"), ("FILD", "QWORD"), ("FBSTP", "TBYTE"), ("FISTP", "QWORD")]}
# register forms: (opcode & 7, reg) -> (name, form); forms: "st" ST,ST(i), "ist" ST(i),ST,
# "i" ST(i), "esc", "rm": by rm from FRM
FREG = {0: [(n, "i" if n in ("FCOM", "FCOMP") else "st") for n in ARITH],
        1: [("FLD", "i"), ("FXCH", "i"), ("", "fnop"), ("FSTP", "i"),
            ("", "rm"), ("", "rm"), ("", "rm"), ("", "rm")],
        2: [("", "esc")] * 8,
        3: [("", "esc")] * 4 + [("", "fdb")] + [("", "esc")] * 3,
        4: [(n, "i" if n in ("FCOM", "FCOMP") else "ist")
            for n in ("FADD", "FMUL", "FCOM", "FCOMP", "FSUBR", "FSUB", "FDIVR", "FDIV")],
        5: [("FFREE", "i"), ("FXCH", "i"), ("FST", "i"), ("FSTP", "i")] + [("", "esc")] * 4,
        6: [("FADDP", "ist"), ("FMULP", "ist"), ("FCOMP", "i"), ("", "fde"),
            ("FSUBRP", "ist"), ("FSUBP", "ist"), ("FDIVRP", "ist"), ("FDIVP", "ist")],
        7: [("FFREE", "i"), ("FXCH", "i"), ("FST", "i"), ("FSTP", "i")] + [("", "esc")] * 4}
FFORMS = ["st", "ist", "i", "esc", "rm", "fnop", "fdb", "fde"]
# D9 with mod 3 and reg 4-7, by reg and rm ("" gives an empty line)
FRM = ["FCHS", "FABS", "", "", "FTST", "FXAM", "", "",
       "FLD1", "FLDL2T", "FLDL2E", "FLDPI", "FLDLG2", "FLDLN2", "FLDZ", "",
       "F2XM1", "FYL2X", "FPTAN", "FPATAN", "FXTRACT", "", "FDECSTP", "FINCSTP",
       "FPREM", "FYL2XP1", "FSQRT", "", "FRNDINT", "FSCALE", "", ""]
FDB = ["FENI", "FDISI", "FCLEX", "FINIT"]

names = []


def nid(name):
    if name not in names:
        names.append(name)
    return names.index(name)


SPECIAL = {"G1": 0xF0, "G2": 0xF1, "G3": 0xF2, "G4": 0xF3, "FPU": 0xF4}
forms = []
optab = []
for name, k1, k2 in op:
    pair = (KINDS.index(k1), KINDS.index(k2))
    if pair not in forms:
        forms.append(pair)
    optab.append((SPECIAL.get(name) if name in SPECIAL else nid(name), forms.index(pair)))
grp = [nid(n) for g in ("G1", "G2", "G3", "G4") for n in GROUPS[g]]
fmem = [(nid(n), SIZES.index(s)) for o in range(8) for n, s in FMEM[o]]
freg = [(nid(n) if n else 0xFF, FFORMS.index(f)) for o in range(8) for n, f in FREG[o]]
frm = [nid(n) if n else 0xFF for n in FRM]
fdb = [nid(n) for n in FDB]
for n in ("FNOP", "FCOMPP", "ESC"):
    nid(n)
assert len(names) < 0xF0

out = ["; SPDX-License-Identifier: GPL-3.0-only",
       "; Written by tools/debugtab.py: DEBUG's tables of the 8086 and 8087.", ""]
out += [f"K_{k:<6} equ {i}" for i, k in enumerate(KINDS)]
out += [f"S_{s or 'NONE':<6} equ {i}" for i, s in enumerate(SIZES)]
out += [f"F_{f.upper():<6} equ {i}" for i, f in enumerate(FFORMS)]
out += [f"M_{n.replace('?', 'Q').replace(':', 'P'):<8} equ {i}" for i, n in enumerate(names)]
out += [f"G_{g}     equ {v:#04x}" for g, v in SPECIAL.items()]
out += ["", "; the names, each with a 0", "names:"]
for n in names:
    out.append(f"        db      '{n}', 0")
out += ["", "; each opcode: name (or G_), operand form", "optab:"]
for i in range(0, 256, 8):
    out.append("        db      " + ", ".join(f"{a:#04x}, {b:2}" for a, b in optab[i:i + 8])
               + f"   ; {i:02X}")
out += ["", "; the operand forms: two kinds each", "forms:"]
out += [f"        db      K_{KINDS[a]}, K_{KINDS[b]}" for a, b in forms]
out += ["", "; the names of the groups G1-G4 by reg", "groups:"]
for i in range(0, 32, 8):
    out.append("        db      " + ", ".join(f"{x:3}" for x in grp[i:i + 8]))
out += ["", "; 8087 memory forms by opcode & 7 and reg: name, size", "fmem:"]
for i in range(0, 64, 8):
    out.append("        db      " + ", ".join(f"{a:3}, {b}" for a, b in fmem[i:i + 8]))
out += ["", "; 8087 register forms by opcode & 7 and reg: name, form", "freg:"]
for i in range(0, 64, 8):
    out.append("        db      " + ", ".join(f"{a:#04x}, {b}" for a, b in freg[i:i + 8]))
out += ["", "; D9 register forms with reg 4-7, by reg and rm (0FFh: none)", "frm:"]
for i in range(0, 32, 8):
    out.append("        db      " + ", ".join(f"{x:#04x}" for x in frm[i:i + 8]))
out += ["", "; DB E0-E3", "fdb:", "        db      " + ", ".join(str(x) for x in fdb)]
out += [f"NFORMS  equ {len(forms)}", f"NNAMES  equ {len(names)}"]
print("\n".join(out))
