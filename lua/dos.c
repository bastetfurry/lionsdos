/* SPDX-License-Identifier: GPL-3.0-only */
/* Lua for LionsDOS.

   Memory: all Lua allocates counts against LUA_MAXMEM bytes, as fantasy
   consoles limit it, in blocks of at most 32 KB (see MAXBLOCK). Past that an allocation fails; Lua then collects
   garbage and tries again, else raises "not enough memory". lua.c gets
   this through -DluaL_newstate=dos_newstate.

   Stack: each C function Lua nests (pcall, a metamethod, gsub's function)
   runs the interpreter again, about 1.5 KB of stack in the large model.
   The stack inside DGROUP holds 40 KB at most, so Lua runs on a 64 KB
   segment of its own (everything is built with -zu: SS is not DGROUP),
   and LUAI_MAXCCALLS stops nesting before that is full. lua.c's main
   becomes lua_main through -Dmain=lua_main.

   os.execute (loslib.c gets -Dl_system=dos_system) hands its line to the
   shell through INT 2Eh, so CD and SET stay; LionsDOS's COMMAND gives the
   errorlevel in BX. When the shell refuses (AX = FFFFh: one runs already,
   or its transient part's memory is taken) or nothing answers INT 2Eh, it
   uses system(): a new COMMAND /C. The C library expects its stack in
   DGROUP, though, and system() hangs on ours, so that runs on main's. */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <dos.h>
#include "lua.h"
#include "lauxlib.h"

#ifndef LUA_MAXMEM
#define LUA_MAXMEM 262144L
#endif

/* Pointer differences are 16-bit ints: within a block of more than 32 KB
   they overflow, and Lua subtracts pointers in its stack, tables and string
   matching. So no block is bigger: no string over 32 KB, no table part
   over 32 KB (4096 array items, 2048 keys); LUAI_MAXSTACK keeps the stack
   just below. */
#ifndef MAXBLOCK
#define MAXBLOCK 32767u
#endif

static unsigned long used;

static void *dos_alloc (void *ud, void *ptr, size_t osize, size_t nsize) {
  void *block;
  (void)ud;
  if (ptr == NULL)
    osize = 0;                          /* then it names a type, no size */
  if (nsize == 0) {
    free(ptr);
    used -= osize;
    return NULL;
  }
  if (nsize > osize && (used + (nsize - osize) > LUA_MAXMEM || nsize > MAXBLOCK))
    return NULL;
  block = realloc(ptr, nsize);
  if (block != NULL)
    used = used - osize + nsize;
  return block;
}

static int dos_panic (lua_State *L) {
  const char *msg = lua_tostring(L, -1);
  fprintf(stderr, "PANIC: %s\n", msg ? msg : "error object is not a string");
  return 0;
}

lua_State *dos_newstate (void) {
  lua_State *L = lua_newstate(dos_alloc, NULL, luaL_makeseed(NULL));
  if (L != NULL)
    lua_atpanic(L, dos_panic);
  return L;
}

int lua_main (int argc, char **argv);

static int main_argc, main_result;
static char **main_argv;
static unsigned old_ss, old_sp;         /* the stack main was called on */

static void run (void) {
  main_result = lua_main(main_argc, main_argv);
}

/* Call fn with SS:SP = seg:sp, then come back to this stack */
void onstack (void (*fn)(void), unsigned seg, unsigned sp);
#pragma aux onstack = \
  "push bp" \
  "mov  cx, ss" \
  "mov  di, sp" \
  "cli" \
  "mov  ss, bx" \
  "mov  sp, si" \
  "sti" \
  "push cx" \
  "push di" \
  "push dx" \
  "push ax" \
  "mov  bp, sp" \
  "call dword ptr [bp]" \
  "add  sp, 4" \
  "pop  di" \
  "pop  cx" \
  "cli" \
  "mov  ss, cx" \
  "mov  sp, di" \
  "sti" \
  "pop  bp" \
  parm [dx ax] [bx] [si] \
  modify [ax bx cx dx si di es];

/* Where main's stack stands, for dos_system */
void markstack (void);
#pragma aux markstack = \
  "mov  old_ss, ss" \
  "mov  old_sp, sp" \
  modify [];

static const char *system_cmd;
static int system_result;

static void call_system (void) {
  system_result = system(system_cmd);
}

/* INT 2Eh with the line at DX:AX: DX = BX (the errorlevel), AX = AX. The
   shell returns on our stack; the other registers are lost. */
unsigned long int2e (char *line);
#pragma aux int2e = \
  "push ds" \
  "push bp" \
  "push es" \
  "push si" \
  "push di" \
  "mov  ds, dx" \
  "mov  si, ax" \
  "mov  ax, 0FFFFh" \
  "int  2Eh" \
  "pop  di" \
  "pop  si" \
  "pop  es" \
  "pop  bp" \
  "pop  ds" \
  "mov  dx, bx" \
  parm [dx ax] \
  value [dx ax] \
  modify [bx cx];

static char line[128];                  /* count, text, CR */

int dos_system (const char *cmd) {
  size_t len;
  if (cmd != NULL && (len = strlen(cmd)) <= 125) {
    unsigned long r;
    line[0] = (char)len;
    memcpy(line + 1, cmd, len);
    line[len + 1] = '\r';
    fflush(NULL);
    r = int2e(line);
    if ((unsigned)r == 0) {
      errno = 0;
      return (int)(r >> 16);
    }
  }
  system_cmd = cmd;
  onstack(call_system, old_ss, old_sp - 32);
  return system_result;
}

int main (int argc, char **argv) {
  unsigned seg;
  main_argc = argc;
  main_argv = argv;
  if (argc > 1 && argv[1][0] == '/' && argv[1][1] == '?') {
    puts("LUA [options] [script [arguments]]\n\n"
         "  -e text  runs this text\n"
         "  -i       goes on at a prompt after the script\n"
         "  -v       the version\n\n"
         "Alone it takes Lua line by line; os.exit() leaves.");
    return 0;
  }
  if (_dos_allocmem(0x1000, &seg) != 0) {
    fputs("lua: not enough memory\n", stderr);
    return 1;
  }
  markstack();
  onstack(run, seg, 0xFFFE);
  _dos_freemem(seg);
  return main_result;
}
