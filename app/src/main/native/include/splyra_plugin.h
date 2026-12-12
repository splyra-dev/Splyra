/*
 * SPDX-License-Identifier: MIT
 *
 * Splyra Native Plugin C ABI (v1)
 *
 * Independent plugin repositories (splyra-emu, splyra-ebpf, splyra-trace, etc.)
 * include ONLY this header and MUST NOT link a second copy of LuaJIT.
 * libsplyra.so passes all Lua C API and Splyra host primitives via SplyraHostApi.
 */

#ifndef SPLYRA_PLUGIN_H
#define SPLYRA_PLUGIN_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SPLYRA_PLUGIN_ABI_VERSION 1U

#define SPLYRA_RUNTIME_INJECT  0U
#define SPLYRA_RUNTIME_SANDBOX 1U

/* Lua 5.1 / LuaJIT ABI constants */
#define SPLYRA_LUA_REGISTRYINDEX (-10000)
#define SPLYRA_LUA_GLOBALSINDEX  (-10002)
#define SPLYRA_LUA_OK            0
#define SPLYRA_LUA_MULTRET       (-1)
#define SPLYRA_LUA_NOREF         (-2)

#define SPLYRA_LUA_TNONE          (-1)
#define SPLYRA_LUA_TNIL           0
#define SPLYRA_LUA_TBOOLEAN       1
#define SPLYRA_LUA_TLIGHTUSERDATA 2
#define SPLYRA_LUA_TNUMBER        3
#define SPLYRA_LUA_TSTRING        4
#define SPLYRA_LUA_TTABLE         5
#define SPLYRA_LUA_TFUNCTION      6
#define SPLYRA_LUA_TUSERDATA      7
#define SPLYRA_LUA_TTHREAD        8

#define SPLYRA_LOG_DEBUG 0
#define SPLYRA_LOG_INFO  1
#define SPLYRA_LOG_WARN  2
#define SPLYRA_LOG_ERROR 3

typedef struct lua_State lua_State;
typedef int (*splyra_lua_CFunction)(lua_State *L);
typedef ptrdiff_t splyra_lua_Integer;
typedef double splyra_lua_Number;

/*
 * SplyraHostApi: provided by libsplyra.so when calling splyra_plugin_init().
 * Plugins should check:
 *   host != NULL &&
 *   host->abi_version >= SPLYRA_PLUGIN_ABI_VERSION &&
 *   host->struct_size >= sizeof(SplyraHostApi)
 */
typedef struct SplyraHostApi {
    uint32_t abi_version;
    uint32_t struct_size;
    const char *splyra_version;
    uint32_t runtime_mode; /* SPLYRA_RUNTIME_INJECT (0) or SPLYRA_RUNTIME_SANDBOX (1) */

    /* ---- 1. Lua 5.1 / LuaJIT stack & value operations ---- */
    int  (*lua_gettop)(lua_State *L);
    void (*lua_settop)(lua_State *L, int idx);
    void (*lua_pushvalue)(lua_State *L, int idx);
    void (*lua_remove)(lua_State *L, int idx);
    int  (*lua_type)(lua_State *L, int idx);
    const char *(*lua_typename)(lua_State *L, int tp);

    void (*lua_pushnil)(lua_State *L);
    void (*lua_pushboolean)(lua_State *L, int b);
    void (*lua_pushinteger)(lua_State *L, splyra_lua_Integer n);
    void (*lua_pushnumber)(lua_State *L, splyra_lua_Number n);
    void (*lua_pushlstring)(lua_State *L, const char *s, size_t len);
    void (*lua_pushstring)(lua_State *L, const char *s);
    void (*lua_pushlightuserdata)(lua_State *L, void *p);
    void (*lua_pushcclosure)(lua_State *L, splyra_lua_CFunction fn, int n);

    int  (*lua_toboolean)(lua_State *L, int idx);
    splyra_lua_Integer (*lua_tointeger)(lua_State *L, int idx);
    splyra_lua_Number (*lua_tonumber)(lua_State *L, int idx);
    const char *(*lua_tolstring)(lua_State *L, int idx, size_t *len);
    void *(*lua_touserdata)(lua_State *L, int idx);

    void (*lua_createtable)(lua_State *L, int narr, int nrec);
    void (*lua_gettable)(lua_State *L, int idx);
    void (*lua_settable)(lua_State *L, int idx);
    void (*lua_getfield)(lua_State *L, int idx, const char *k);
    void (*lua_setfield)(lua_State *L, int idx, const char *k);
    void (*lua_rawget)(lua_State *L, int idx);
    void (*lua_rawset)(lua_State *L, int idx);
    void (*lua_rawgeti)(lua_State *L, int idx, int n);
    void (*lua_rawseti)(lua_State *L, int idx, int n);
    int  (*lua_next)(lua_State *L, int idx);
    size_t (*lua_objlen)(lua_State *L, int idx);

    void *(*lua_newuserdata)(lua_State *L, size_t sz);
    int  (*luaL_newmetatable)(lua_State *L, const char *tname);
    void (*luaL_getmetatable)(lua_State *L, const char *tname);
    int  (*lua_setmetatable)(lua_State *L, int objindex);
    int  (*lua_getmetatable)(lua_State *L, int objindex);
    void *(*luaL_checkudata)(lua_State *L, int ud, const char *tname);
    void *(*luaL_testudata)(lua_State *L, int ud, const char *tname);

    int  (*luaL_ref)(lua_State *L, int t);
    void (*luaL_unref)(lua_State *L, int t, int ref);
    int  (*lua_pcall)(lua_State *L, int nargs, int nresults, int errfunc);
    int  (*lua_error)(lua_State *L);
    int  (*luaL_error)(lua_State *L, const char *fmt, ...);

    /* ---- 2. Splyra host primitives ---- */
    void (*log_msg)(int level, const char *tag, const char *msg, size_t len);

    /* Recursive global Lua state lock for background threads calling into Lua */
    void (*lock_lua)(void);
    void (*unlock_lua)(void);

    /* Push 64-bit address as Splyra.Ptr userdata (pushes nil when addr == 0) */
    int  (*push_ptr)(lua_State *L, uintptr_t addr);
    /* Parse Splyra.Ptr / lightuserdata / cdata / "0x..." hex string / integer; returns 1 on success */
    int  (*try_read_ptr)(lua_State *L, int idx, uintptr_t *out_addr);

    /* Read Lua string, Java byte[], or ByteBuffer uniformly; pair non-NULL out_handle with free_bytes() */
    int  (*try_read_bytes)(
        lua_State *L,
        int idx,
        const uint8_t **out_ptr,
        size_t *out_len,
        void **out_handle);
    void (*free_bytes)(void *handle);

    /* Register callback invoked in reverse order on Splyra.reset(); returns 1 on success */
    int  (*register_reset_cb)(void (*cb)(void *user), void *user);

    /* Register HookHandle/resource at handle_idx in Splyra session registry (.hooks / reset) */
    void (*register_handle)(lua_State *L, const char *kind, int handle_idx, const char *target);
} SplyraHostApi;

typedef struct SplyraPluginMeta {
    uint32_t abi_version;
    const char *plugin_id;   /* e.g. "splyra-emu" */
    const char *module_name; /* Lua require name, e.g. "Emu" */
    const char *version;     /* SemVer string, e.g. "0.1.0" */
    const char *description;
} SplyraPluginMeta;

/* Mandatory plugin entrypoint: push 1 module table onto L and return 1 (<= 0 on error) */
__attribute__((visibility("default")))
int splyra_plugin_init(lua_State *L, const SplyraHostApi *host, const char *mod_name);

/* Optional metadata & teardown entrypoints */
__attribute__((visibility("default")))
const SplyraPluginMeta *splyra_plugin_meta(void);

__attribute__((visibility("default")))
void splyra_plugin_deinit(void);

#ifdef __cplusplus
}
#endif

#endif /* SPLYRA_PLUGIN_H */
