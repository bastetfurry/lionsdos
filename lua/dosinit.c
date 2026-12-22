/* SPDX-License-Identifier: GPL-3.0-only */
/* In place of Lua's linit.c: the standard libraries, but utf8 and debug
   only when the Makefile is asked for them (LUA_LIBS="utf8 debug"). A
   library left out here is not linked at all. */

#include <stddef.h>
#include "lua.h"
#include "lualib.h"
#include "lauxlib.h"

static const struct {
  const char *name;
  lua_CFunction func;
  int bit;
} libs[] = {
  {LUA_GNAME, luaopen_base, LUA_GLIBK},
  {LUA_LOADLIBNAME, luaopen_package, LUA_LOADLIBK},
  {LUA_COLIBNAME, luaopen_coroutine, LUA_COLIBK},
#ifdef LUA_WITH_DEBUG
  {LUA_DBLIBNAME, luaopen_debug, LUA_DBLIBK},
#endif
  {LUA_IOLIBNAME, luaopen_io, LUA_IOLIBK},
  {LUA_MATHLIBNAME, luaopen_math, LUA_MATHLIBK},
  {LUA_OSLIBNAME, luaopen_os, LUA_OSLIBK},
  {LUA_STRLIBNAME, luaopen_string, LUA_STRLIBK},
  {LUA_TABLIBNAME, luaopen_table, LUA_TABLIBK},
#ifdef LUA_WITH_UTF8
  {LUA_UTF8LIBNAME, luaopen_utf8, LUA_UTF8LIBK},
#endif
  {NULL, NULL, 0}
};

LUALIB_API void luaL_openselectedlibs (lua_State *L, int load, int preload) {
  int i;
  luaL_getsubtable(L, LUA_REGISTRYINDEX, LUA_PRELOAD_TABLE);
  for (i = 0; libs[i].name != NULL; i++) {
    if (load & libs[i].bit) {
      luaL_requiref(L, libs[i].name, libs[i].func, 1);
      lua_pop(L, 1);
    }
    else if (preload & libs[i].bit) {
      lua_pushcfunction(L, libs[i].func);
      lua_setfield(L, -2, libs[i].name);
    }
  }
  lua_pop(L, 1);
}
