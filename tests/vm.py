# SPDX-License-Identifier: GPL-3.0-only
"""Headless QEMU that is driven by keyboard and read through text video RAM.

Nothing inside the guest has to cooperate, so a reference DOS can be driven
the same way as LionsDOS. Images are opened as snapshots and never modified.
"""
import json, pathlib, socket, subprocess, tempfile, time

class VM:
    def __init__(self, image, hd=False):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.tmp.name)
        name = str(image).replace(",", ",,")
        self.proc = subprocess.Popen(
            ["qemu-system-i386", "-display", "none", "-m", "4", "-net", "none",
             "-boot", "c" if hd else "a",
             "-drive", f"file={name},format=raw,snapshot=on,if={'ide' if hd else 'floppy'}",
             "-qmp", f"unix:{self.dir}/qmp,server=on,wait=off"])
        try:
            self.sock = socket.socket(socket.AF_UNIX)
            for _ in range(100):
                try:
                    self.sock.connect(f"{self.dir}/qmp")
                    break
                except OSError:
                    time.sleep(0.05)
            else:
                raise RuntimeError("QEMU did not start")
            self.sock.settimeout(10)
            self.io = self.sock.makefile("rw")
            self.io.readline()
            self.cmd("qmp_capabilities")
        except BaseException:
            self.close()
            raise

    def cmd(self, name, **args):
        self.io.write(json.dumps({"execute": name, "arguments": args}) + "\n")
        self.io.flush()
        while True:
            reply = json.loads(self.io.readline())
            if "error" in reply:
                raise RuntimeError(reply["error"])
            if "return" in reply:
                return reply["return"]

    def screen(self):
        path = self.dir / "vram"
        self.cmd("pmemsave", val=0xB8000, size=4000, filename=str(path))
        text = path.read_bytes()[::2].replace(b"\0", b" ").decode("cp437")
        return "\n".join(text[i:i + 80].rstrip() for i in range(0, 2000, 80)).strip()

    def wait_for(self, text, timeout=20):
        end = time.monotonic() + timeout
        while text not in (screen := self.screen()):
            if time.monotonic() > end:
                raise AssertionError(f"no {text!r} on screen:\n{screen}")
            time.sleep(0.1)
        return screen

    def key(self, *names):
        self.cmd("send-key", keys=[{"type": "qcode", "data": n} for n in names])

    def close(self):
        for f in getattr(self, "io", None), getattr(self, "sock", None):
            if f:
                f.close()
        self.proc.kill()
        self.proc.wait()
        self.tmp.cleanup()

    def __enter__(self): return self
    def __exit__(self, *_): self.close()
