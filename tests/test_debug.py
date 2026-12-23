# SPDX-License-Identifier: GPL-3.0-only
"""DEBUG, compared with MS-DOS 5's: the same scripts fed to both with <
write the same output, once the segments are written relative to the
program's PSP (P+00, P+10 and so on: each DOS puts the program elsewhere).

The scripts keep away from what differs for other reasons: memory nobody
set, the PSP's DOS fields, and G into code that was never meant to run.
The kernel tests run our LIONSDOS.SYS through both: U over all of it (data
too: any bytes must come out the same), and A over all of its instructions,
written in DEBUG's syntax with the labels already turned into addresses.

Left out: ? and /? (our own words)."""
import concurrent.futures, pathlib, re, shutil, subprocess, sys, tempfile, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import reference
from reference import mt, B, ROOT
from test_dos import MSDOS5

MS = reference.MSTOOLS / "DEBUG.EXE"

BASIC = r"""l
f 100 l f00 0
r
e 100 b4 09 ba 0c 01 cd 21 b8 00 4c cd 21
e 10c 'hi there$'
u 100 10b
d 100 l 20
r ax
1234
r
h 1234 5678
h 5 ffff
h 1
f 200 20f 41 42
d 200 20f
s 100 20f 41
s 100 l 20 "hi"
s 100 l 20 99
s 0 ffff "hi there$"
e 200 d9 0e 34 12 dd 4f 05 db 26 78 56 90 90
u 200 20c
c 100 105 200
c 100 l 3 10c
m 100 10f 300
d 300 l 10
d 305 l 5
d 30e l 22
d
m 300 30f 308
d 300 l 20
d 100 200 300
d 200 100
d fffe l 4
d ds:200 l 8
d cs:200 l 8
e
e 100 123
e 100 'abc
u 100 104
u
x
xa
xs
xyz
k
n abc.txt def /x
d 80 l 20
d 5c l 20
r xx
r ip 200
r foo
r f
nv dn cy
r f
ov zr ng pe ac
r f
xx
r f
nv nv
r
r ip
zz
r ip
12345
r ip
104
r
p 0
t 0
r cx
20
n hello.com
w
n
w
n x.exe
w
n x.hex
w
l 400 1 0 1
d 400 l 40
e 400 'LionsDOS'
w 400 1 0 1
q
"""

ASM = r"""f 100 l 400 0
a 100
add ax,5
add ax,1234
add al,5
add bx,5
add bx,-2
add bx,1234
add [bx],ax
add ax,[bx]
add byte ptr [bx+si+12],7
sub word ptr [bp+1234],80
mov ax,bx
mov es,ax
mov ax,cs
mov ax,[1234]
mov [1234],al
mov bx,[1234]
mov byte ptr [di],12
mov word ptr [di],12
mov ax,es:[bx]
es:
mov cl,[bp]
mov dl,[bp+di-3]
mov dx,[si+ff00]
inc ax
inc byte ptr [bx]
inc word ptr [bx]
inc [bx]
dec cl
push ax
push es
pop ds
pop [bx]
push cs
push word [bx]
xchg ax,bx
xchg bx,ax
xchg cl,dl
xchg [bx],cx
test al,1
test [bx],al
test byte ptr [bx],1
lea si,[bx+di+4]
les di,[bx]
lds si,[1234]
les di,word ptr [bx]
shl ax,1
shl ax,cl
sal bx,1
rcr byte ptr [bx],cl
not ax
neg byte ptr [bx]
mul cx
imul byte ptr [si]
div bx
idiv cl
in al,60
in ax,dx
out 20,al
out dx,ax
int 3
int 21
into
iret
ret
ret 4
retf
retf 2
call 200
call bx
call [bx]
call far [bx]
call 1000:2000
jmp 200
jmp 10
jmp bx
jmp [bx]
jmp far [bx]
jmp 1000:2000
jz 120
jcxz 140
loop 140
loopne 140
movsb
movsw
cmpsb
stosw
lodsb
scasw
rep stosb
repe cmpsb
repne scasb
repz movsw
lock xchg [bx],ax
cs:
xlat
cbw
cwd
pushf
popf
sahf
lahf
clc
stc
cmc
cli
sti
cld
std
hlt
wait
nop
aaa
aas
daa
das
aam
aad
aam 10
aad 7
nop 5
cbw ax
mov al,'A'
cmp ax,-1
and cx,ff
and cx,3f
or dx,8000
xor bl,80
sbb al,ff
adc ax,ffff
dw 1234,5678
db 'hello',0
db "it's",'a"b'
fld dword ptr [bx]
fld qword ptr [bx]
fld tbyte ptr [bx]
fld st(1)
fadd st,st(2)
fadd st(3),st
faddp st(1),st
fild word ptr [bx]
fistp qword ptr [bx]
fstsw [bx]
fnstsw [bx]
finit
fldz
fxch st(1)
fcompp
fwait
mov ax,[bx+si]
mov ax,[si+bx]
mov ax,[bx][si]
mov ax,[bx+si+0]
mov ax,[bp]
mov ax,[bp+0]
mov ax,[bx+80]
mov ax,[bx+7f]
mov ax,[bx-80]
mov ax,[bx-81]
mov ax,12345
pop cs
mov cs,ax
jmp short 120
jmp near 120
call near 120
mov ax, bx
MOV AX , BX
mov ax,bx,cx
mov ax
xyz

u 100 l 260
a
nop

u 255 l 4
q
"""

# a .COM to trace: a CALL, an INT 3, a LOOP, output, the end
TCOM = """        org 0x100
        mov ax, 1
        mov bx, 2
        call sub1
        int 3
        mov cx, 3
        loop $
        mov dx, msg
        mov ah, 9
        int 21h
        nop
        mov ax, 4C00h
        int 21h
sub1:   add ax, bx
        pushf
        popf
        ret
msg:    db 'hello$'
"""

RUN = r"""f 128 l 20 0
r
t
t
t
t 2
p
r
g 10f
t
p
p
p
p
g =100 106
g =100 10c
r
u
u 100 l 28
g =10b
r
q
"""

# an .EXE with a relocation and its own stack
TEXE = """        db 'MZ'
        dw (total % 512), (total + 511) / 512
        dw 1, 2, 0x10, 0xFFFF, 2, 0x100, 0, 0, 0, 28, 0
        dw 1, 0
        times 32 - ($ - $$) db 0
code:   mov ax, 0
        mov ds, ax
        xor ax, ax
        mov dx, msg - code
        mov ah, 9
        int 21h
        mov ax, 4C07h
        int 21h
msg:    db 'exe here', 13, 10, '$'
        times 1200 - ($ - $$) db 0
total equ $ - $$
"""

EXE = r"""r
u 0 l 11
t
p
p
p
p
p
r
g
r
n x.exe
w
q
"""


def normalize(text):
    """Segments near the program's PSP as P+xx: before a colon, after DS= and
    the like, and as AX's value (an .EXE's MOV AX,seg), the instruction's
    bytes too then"""
    m = (re.search(r"DS=([0-9A-F]{4})", text)
         or re.search(r"^([0-9A-F]{4}):[0-9A-F]{4} ", text, re.M))
    if not m:
        return text
    psp = int(m.group(1), 16)

    def seg(m):
        v = int(m.group(0), 16)
        return "P+%02X" % (v - psp) if 0 <= v - psp < 0x40 else m.group(0)
    pattern = r"(?:(?<=S=)|(?<=AX=)|(?<=MOV\tAX,))[0-9A-F]{4}\b|\b[0-9A-F]{4}(?=:)"
    out = []
    for line in text.split("\n"):
        new = re.sub(pattern, seg, line)
        for k in re.findall(r"AX,P\+([0-9A-F]{2})", new):      # MOV AX,seg: B8 lo hi
            v = psp + int(k, 16)
            new = new.replace("B8%02X%02X" % (v & 255, v >> 8), "B8p+" + k)
        out.append(new)
    return "\n".join(out)


def kernel_asm():
    """LIONSDOS.SYS's instructions in DEBUG's syntax, from NASM's listing:
    each instruction's bytes disassembled at its address, so the labels
    are numbers already"""
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        subprocess.run(["nasm", "-f", "bin", "-I", "kernel/", "-I", "utils/", "-w-reloc-abs-word",
                        "-l", tmp / "k.lst", "-o", tmp / "k.sys", "kernel/lionsdos.asm"],
                       check=True, cwd=ROOT)
        code = []                       # (address, bytes) of each instruction
        cur = None
        for line in (tmp / "k.lst").read_text(encoding="latin-1").split("\n"):
            m = re.match(r"^\s*\d+ ([0-9A-F]{8}) ([0-9A-F()\[\]]+)(-?)\s*(<[^>]*>)?\s*(.*)$", line)
            if not m:
                continue
            addr, by, more, _, src = m.groups()
            if cur and cur[2]:              # the bytes go on from the line before
                cur[1] += by
                cur[2] = bool(more)
                continue
            word = re.sub(r"^[\w.]+:\s*", "", src.split(";")[0]).strip().lower()
            word = word.split()[0] if word else ""
            cur = [int(addr, 16), by, bool(more)]
            if (re.fullmatch(r"[0-9A-F]+", by) and word and not word.startswith("%")
                    and word not in ("db", "dw", "dd", "dq", "times", "incbin")):
                code.append(cur)
        text = []
        for addr, by, _ in code:
            (tmp / "i.bin").write_bytes(bytes.fromhex(by))
            out = subprocess.run(["ndisasm", "-b16", "-o", str(addr), tmp / "i.bin"],
                                 capture_output=True, text=True, check=True).stdout
            for line in out.splitlines():
                parts = line.split(None, 2)
                if len(parts) < 3 or parts[2].startswith("db "):
                    continue
                t = parts[2]
                t = re.sub(r"\b(byte|word) ([+-])0x", r"\2", t)
                t = re.sub(r"\b(short|near) ", "", t)
                t = re.sub(r"\b(jmp|call|retf?) word ", r"\1 ", t)
                t = re.sub(r"\b(les|lds) (\w+),word ", r"\1 \2,", t)
                t = re.sub(r"\b(byte|word|dword) \[", r"\1 ptr [", t)
                t = re.sub(r"\bint byte ", "int ", t)
                t = t.replace("0x", "").replace("xlatb", "xlat")
                t = re.sub(r"\bf{12}([0-9a-f]{4})\b", r"\1", t)
                seg = re.search(r"\[(es|cs|ss|ds):", t) or re.match(r"(es|cs|ss|ds) ", t)
                if seg:
                    text.append(seg.group(1) + ":")
                    t = t.replace(seg.group(1) + ":", "") if t[2] != " " else t[3:]
                text.append(t)
        return text


@unittest.skipUnless(MSDOS5.exists() and MS.exists(), "no MS-DOS 5 DEBUG")
class Debug(unittest.TestCase):
    def session(self, script, files=(), args="", size="720", timeout=120):
        """DEBUG [args] < script on both; the outputs, and both disks"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = tmp / "work.img"
            disk.write_bytes(bytes(int(size) * 1024))
            mt("mformat", str(disk), "-f", size, "-v", "WORK", "-N", "12345678", "::")
            files = dict(files, **{"S.TXT": script.replace("\n", "\r\n").encode()})
            for name, data in files.items():
                (tmp / "x").write_bytes(data)
                mt("mcopy", str(disk), tmp / "x", "::" + name)
            theirs, ours = tmp / "theirs.img", tmp / "ours.img"
            shutil.copyfile(disk, theirs)
            shutil.copyfile(disk, ours)
            ms, lions = reference.msdos(tmp, [MS]), reference.lionsdos(tmp, [B / "debug.com"])
            command = f"debug {args} < s.txt > o.txt".replace("  ", " ")
            with concurrent.futures.ThreadPoolExecutor(2) as both:
                a = both.submit(reference.run, ms, theirs, [command], timeout=timeout)
                b = both.submit(reference.run, lions, ours, [command], timeout=timeout)
                a.result(), b.result()
            outs = [normalize(subprocess.run(["mtype", "-i", str(img), "::O.TXT"],
                                             capture_output=True, check=True)
                              .stdout.decode("cp437")) for img in (theirs, ours)]
            return outs, (theirs.read_bytes(), ours.read_bytes())

    def same(self, script, **kw):
        (want, got), disks = self.session(script, **kw)
        for side, text in (("ms", want), ("ours", got)):     # to look at
            (pathlib.Path(tempfile.gettempdir()) / f"debug-{self.id().split('.')[-1]}-{side}.txt"
             ).write_text(text)
        self.assertGreater(len(want), 100)
        self.assertEqual(got.splitlines(), want.splitlines())
        return disks

    def test_basic(self):
        theirs, ours = self.same(BASIC)
        self.assertEqual(ours[:512], theirs[:512])           # W to a sector
        with tempfile.TemporaryDirectory() as tmp:
            files = []
            for i, data in enumerate((theirs, ours)):
                img = pathlib.Path(tmp) / f"{i}.img"
                img.write_bytes(data)
                files.append(subprocess.run(["mtype", "-i", str(img), "::HELLO.COM"],
                                            capture_output=True).stdout)
            self.assertEqual(files[1], files[0])
            self.assertEqual(len(files[0]), 0x20)

    def test_full(self):
        """W of more than the disk holds"""
        (want, got), disks = self.session("n big.bin\nrbx\nc\nrcx\n0\nw\nq\n")
        self.assertEqual(got.splitlines(), want.splitlines())
        with tempfile.TemporaryDirectory() as tmp:
            names = []
            for i, data in enumerate(disks):
                img = pathlib.Path(tmp) / f"{i}.img"
                img.write_bytes(data)
                names.append(subprocess.run(["mdir", "-b", "-i", str(img), "::"],
                                            capture_output=True, text=True).stdout)
            self.assertEqual(names[1], names[0])

    def test_lengths(self):
        """L 0, and bytes too big for DB"""
        self.same("f 100 l 10 41\nf 108 l 0 90\nd 0 l 10\nd 100 l 10\nm 100 l 0 200\n"
                  "d 200 l 10\na 300\ndb 1234\ndb 123\ndb 1,12345\ndb 12\n\nd 300 l 4\nq\n")

    def test_memory_only(self):
        """LEA, LES and LDS take memory, not a register"""
        self.same("a 100\nlea ax,bx\nles ax,cx\nlds si,di\nlea ax,[bx]\n\nu 100 l 2\nq\n")

    def test_asm(self):
        self.same(ASM)

    def test_run(self):
        with tempfile.TemporaryDirectory() as tmp:
            (pathlib.Path(tmp) / "t.asm").write_text(TCOM)
            subprocess.run(["nasm", "-f", "bin", "-o", f"{tmp}/t.com", f"{tmp}/t.asm"], check=True)
            com = (pathlib.Path(tmp) / "t.com").read_bytes()
        self.same(RUN, files={"T.COM": com}, args="t.com")

    def test_exe(self):
        with tempfile.TemporaryDirectory() as tmp:
            (pathlib.Path(tmp) / "e.asm").write_text(TEXE)
            subprocess.run(["nasm", "-f", "bin", "-o", f"{tmp}/e.exe", f"{tmp}/e.asm"], check=True)
            exe = (pathlib.Path(tmp) / "e.exe").read_bytes()
        self.same(EXE, files={"E.EXE": exe}, args="e.exe")

    def test_kernel_u(self):
        kernel = (B / "lionsdos.sys").read_bytes()
        self.same("u 100 l %x\nq\n" % len(kernel), files={"K.SYS": kernel}, args="k.sys",
                  size="1440", timeout=900)

    @unittest.skipUnless(shutil.which("ndisasm"), "no ndisasm")
    def test_kernel_a(self):
        lines = kernel_asm()
        self.assertGreater(len(lines), 5000)
        self.same("a 100\n" + "\n".join(lines) + "\n\nd 100 l 4500\nq\n",
                  size="1440", timeout=900)

    def test_keys(self):
        """E without a list: byte after byte from the keyboard"""
        commands = ["debug|f 200 l 20 0|e 200|!4|!1|! |!z|!4|!2|!3|! |! |!-|!7|!<ret>"
                    "|e 20e|!1|! |!2|! |!3|!<ret>|d 200 l 12|q"]
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = tmp / "work.img"
            disk.write_bytes(bytes(737280))
            mt("mformat", str(disk), "-f", "720", "::")
            ms, lions = reference.msdos(tmp, [MS]), reference.lionsdos(tmp, [B / "debug.com"])
            theirs = reference.run(ms, disk, commands)
            ours = reference.run(lions, disk, commands)
        self.assertEqual(normalize(ours[0]), normalize(theirs[0]))


class Ours(unittest.TestCase):
    def test_small(self):
        self.assertLess((B / "debug.com").stat().st_size, 14000)    # MS-DOS 5's: 20,634

    def test_help(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            disk = tmp / "work.img"
            disk.write_bytes(bytes(737280))
            mt("mformat", str(disk), "-f", "720", "::")
            out = reference.run(reference.lionsdos(tmp, ["debug"]), disk,
                                ["debug /?", "debug|?|q"])
        self.assertIn("DEBUG [[drive:][path]filename [arguments]]", out[0])
        self.assertIn("A [address]", out[1])
        self.assertIn("XA XD XM XS", out[1])


if __name__ == "__main__":
    unittest.main()
