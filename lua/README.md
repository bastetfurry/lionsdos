# Lua for LionsDOS

`src/` is Lua 5.5.1 exactly as Lua.org ships it (`lua-5.5.1.tar.gz`,
SHA-256 `1c4b4068d67061f2a2231ad2b5422e77acea1487ea9890f6320af614f4373dce`),
MIT licence: see the end of `src/lua.h`. Nothing in it is changed; what
LionsDOS needs is in two files of ours, and in the flags of the Makefile:

- `dos.c`: the memory limit, Lua's own 64 KB stack, and `os.execute`:
  through INT 2Eh, so `CD` and `SET` stay and the errorlevel comes back;
  when COMMAND refuses, `system()` (a new `COMMAND /C`), on the stack the
  C library expects
- `dosinit.c`: the standard libraries, without `utf8` and `debug`

`make lua` builds `build/lua.exe` with Open Watcom (`WATCOM=`, default
`/usr/bin/watcom`): 8086 code, large model, about 260 KB. `make` works
without Watcom; `make test` builds and tests Lua when Watcom is there.

| Make variable | Default | |
|---|---|---|
| `LUA_MAXMEM` | `262144` | bytes Lua may allocate, as fantasy consoles limit it |
| `LUA_LIBS` | (none) | `"utf8 debug"`: those libraries too |
| `LUA_OPT` | `-os` | Watcom's optimisation, for most files |
| `LUA_FAST`, `LUA_FASTOPT` | the interpreter's core, `-otexan` | files optimised for speed: 2.4 times faster for 5 KB |

Scripts run by name with `SET EXECUTEWITH=LUA,C:\DOS\LUA.EXE` (COMMAND's,
an extension of ours): `HELLO A B` runs `C:\DOS\LUA.EXE C:\HELLO.LUA A B`.

## Limits of a 16-bit Lua

Integers are 32 bits, floats single precision (`LUA_32BITS`). Each limit
ends in an error a script can catch with `pcall`, never in a crash
(`tests/test_lua.py`):

- 256 KB of memory: "not enough memory"
- no block over 32 KB: pointer differences are 16-bit, and Lua subtracts
  pointers within its stack, tables and strings. So a string has at most
  32 KB, a list 4096 items, a table 2048 keys
- C calls nest 40 deep (`pcall`, metamethods, functions given to `gsub`
  or `table.sort`), Lua functions about 1300: "C stack overflow", "stack
  overflow". The interpreter needs about 1.5 KB of stack for each C call
  in the large model; Lua runs on a 64 KB stack of its own
- a function has at most 32767 instructions

## Speed

On a 4.77 MHz 8088 (the emulated XT): 10,000 turns of a loop that adds
take 5.5 s, `fib(15)` 4.3 s. Floating point without an 8087 is emulated:
1000 `math.sin` take 23 s. Lua is for gluing commands and files together
there, not for computing.
