#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""LUA.EXE on LionsDOS: the language works, and each limit of a 16-bit Lua
(256 KB of memory, blocks of 32 KB, the C stack) ends in an error Lua can
catch, never in a crash. Skipped when build/lua.exe is missing ("make lua",
which needs Open Watcom)."""
import pathlib, sys, tempfile, unittest
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import reference
from test_command import disk
LUA = reference.B / "lua.exe"

SCRIPTS = {
    "BASICS.LUA": r'''
print(_VERSION, math.maxinteger, 7 // 2, 7 / 2)
local t = {} for i = 1, 10 do t[#t + 1] = i * i end
print(table.concat(t, " "))
print(string.format("%d %5.2f %s %x", 42, 3.14159, "ok", 255))
print(("hello world"):gsub("o", "0"), ("a,b,c"):find(",", 3, true))
local f = assert(io.open("OUT.TXT", "w")) f:write("one\ntwo\n") f:close()
for l in io.lines("OUT.TXT") do io.write("[", l, "]") end print()
print(os.getenv("COMSPEC"), type(os.time()), os.remove("OUT.TXT"))
print(pcall(error, "caught"))
local co = coroutine.wrap(function(a) local b = coroutine.yield(a + 1) return b * 2 end)
print(co(1), co(5))
print(utf8, debug)
''',
    "EXEC.LUA": r'''
for _, line in ipairs{"echo via the shell", "a:e3", "md sub", "cd sub", "set FROM=lua"} do
  print(os.execute(line))
end
''',
    "LIMITS.LUA": r'''
local function try(name, f, ...) print(name, select(2, pcall(f, ...))) end
try("pcall", function() local function f() local ok, e = pcall(f) error(e, 0) end f() end)
try("deep", function() local function f(n) return n == 0 and 0 or 1 + f(n - 1) end return f(5000) end)
try("gsub", function() local function f(s) return (s:gsub(".", f)) end return f("ab") end)
try("index", function()
  local t = setmetatable({}, {__index = function(t, k) return t[k + 1] end}) return t[1] end)
try("parse", load, "return " .. ("("):rep(100) .. "1" .. (")"):rep(100))
try("list", function() local t = {} for i = 1, 5000 do t[i] = i end end)
try("keys", function() local t = {} for i = 1, 3000 do t[i .. ""] = i end end)
try("string", string.rep, "x", 40000)
try("memory", function() local t = {} for i = 1, 100000 do t[i % 4000 + 1] = {i} t[i] = nil end end)
try("all", function() local all = {} for i = 1, 1000 do all[i] = ("x"):rep(1000) .. i end end)
collectgarbage()
print("after", collectgarbage("count") < 64)
''',
}


@unittest.skipUnless(LUA.exists(), f"no {LUA}: make lua")
class Lua(unittest.TestCase):
    def run_lua(self, commands):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            files = [LUA]
            for name, text in SCRIPTS.items():
                (tmp / name).write_bytes(text.strip().replace("\n", "\r\n").encode() + b"\r\n")
                files.append(tmp / name)
            (tmp / "E3.COM").write_bytes(bytes.fromhex("B8034C CD21"))   # errorlevel 3
            files.append(tmp / "E3.COM")
            work = tmp / "work.img"
            disk(work)
            return reference.run(reference.lionsdos(tmp, files), work, commands, timeout=120)

    def test_lua(self):
        """os.execute runs in the shell (INT 2Eh): CD and SET stay after
        Lua, the errorlevel comes back."""
        basics, limits, execute, after, env = self.run_lua([
            "a:lua a:basics.lua", "a:lua a:limits.lua",
            "a:lua a:exec.lua",
            "cd", "set"])
        self.assertEqual(basics.split("\n"), [
            "Lua 5.5 2147483647      3       3.5",
            "1 4 9 16 25 36 49 64 81 100",
            "42  3.14 ok ff",
            "hell0 w0rld     4       4",
            "[one][two]",
            "A:\\COMMAND.COM  number  true",
            "false   caught",
            "2       10",
            "nil     nil"])
        self.assertEqual(limits.split("\n"), [
            "pcall   C stack overflow",
            "deep    a:limits.lua:3: stack overflow",
            "gsub    C stack overflow",
            "index   a:limits.lua:6: C stack overflow",
            "parse   nil     C stack overflow",
            "list    not enough memory",
            "keys    not enough memory",
            "string  not enough memory",
            "memory",
            "all     not enough memory",
            "after   true"])
        self.assertEqual(execute, "via the shell\ntrue    exit    0\nnil     exit    3\n"
                         + "true    exit    0\n" * 2 + "true    exit    0")
        self.assertEqual(after, "B:\\SUB")
        self.assertIn("FROM=lua", env)


if __name__ == "__main__":
    unittest.main()
