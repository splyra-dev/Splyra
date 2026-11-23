//! ⚠️ 本文件由 tools/gen_bindings.sh 自动生成，请勿手工直接修改！
//! 源文件: deps/LuaJIT/src/
const __root = @This();
pub const __builtin = @import("std").zig.c_translation.builtins;
pub const __helpers = @import("std").zig.c_translation.helpers;
pub const struct___va_list_tag_1 = extern struct {
    unnamed_0: c_uint = 0,
    unnamed_1: c_uint = 0,
    unnamed_2: ?*anyopaque = null,
    unnamed_3: ?*anyopaque = null,
};
pub const __builtin_va_list = [1]struct___va_list_tag_1;
pub const va_list = __builtin_va_list;
pub const __gnuc_va_list = __builtin_va_list;
pub const ptrdiff_t = c_long;
pub const wchar_t = c_int;
pub const max_align_t = extern struct {
    __aro_max_align_ll: c_longlong = 0,
    __aro_max_align_ld: c_longdouble = 0,
};
pub const struct_lua_State = opaque {
    pub const lua_close = __root.lua_close;
    pub const lua_newthread = __root.lua_newthread;
    pub const lua_atpanic = __root.lua_atpanic;
    pub const lua_gettop = __root.lua_gettop;
    pub const lua_settop = __root.lua_settop;
    pub const lua_pushvalue = __root.lua_pushvalue;
    pub const lua_remove = __root.lua_remove;
    pub const lua_insert = __root.lua_insert;
    pub const lua_replace = __root.lua_replace;
    pub const lua_checkstack = __root.lua_checkstack;
    pub const lua_xmove = __root.lua_xmove;
    pub const lua_isnumber = __root.lua_isnumber;
    pub const lua_isstring = __root.lua_isstring;
    pub const lua_iscfunction = __root.lua_iscfunction;
    pub const lua_isuserdata = __root.lua_isuserdata;
    pub const lua_type = __root.lua_type;
    pub const lua_typename = __root.lua_typename;
    pub const lua_equal = __root.lua_equal;
    pub const lua_rawequal = __root.lua_rawequal;
    pub const lua_lessthan = __root.lua_lessthan;
    pub const lua_tonumber = __root.lua_tonumber;
    pub const lua_tointeger = __root.lua_tointeger;
    pub const lua_toboolean = __root.lua_toboolean;
    pub const lua_tolstring = __root.lua_tolstring;
    pub const lua_objlen = __root.lua_objlen;
    pub const lua_tocfunction = __root.lua_tocfunction;
    pub const lua_touserdata = __root.lua_touserdata;
    pub const lua_tothread = __root.lua_tothread;
    pub const lua_topointer = __root.lua_topointer;
    pub const lua_pushnil = __root.lua_pushnil;
    pub const lua_pushnumber = __root.lua_pushnumber;
    pub const lua_pushinteger = __root.lua_pushinteger;
    pub const lua_pushlstring = __root.lua_pushlstring;
    pub const lua_pushstring = __root.lua_pushstring;
    pub const lua_pushvfstring = __root.lua_pushvfstring;
    pub const lua_pushfstring = __root.lua_pushfstring;
    pub const lua_pushcclosure = __root.lua_pushcclosure;
    pub const lua_pushboolean = __root.lua_pushboolean;
    pub const lua_pushlightuserdata = __root.lua_pushlightuserdata;
    pub const lua_pushthread = __root.lua_pushthread;
    pub const lua_gettable = __root.lua_gettable;
    pub const lua_getfield = __root.lua_getfield;
    pub const lua_rawget = __root.lua_rawget;
    pub const lua_rawgeti = __root.lua_rawgeti;
    pub const lua_createtable = __root.lua_createtable;
    pub const lua_newuserdata = __root.lua_newuserdata;
    pub const lua_getmetatable = __root.lua_getmetatable;
    pub const lua_getfenv = __root.lua_getfenv;
    pub const lua_settable = __root.lua_settable;
    pub const lua_setfield = __root.lua_setfield;
    pub const lua_rawset = __root.lua_rawset;
    pub const lua_rawseti = __root.lua_rawseti;
    pub const lua_setmetatable = __root.lua_setmetatable;
    pub const lua_setfenv = __root.lua_setfenv;
    pub const lua_call = __root.lua_call;
    pub const lua_pcall = __root.lua_pcall;
    pub const lua_cpcall = __root.lua_cpcall;
    pub const lua_load = __root.lua_load;
    pub const lua_dump = __root.lua_dump;
    pub const lua_yield = __root.lua_yield;
    pub const lua_resume = __root.lua_resume;
    pub const lua_status = __root.lua_status;
    pub const lua_gc = __root.lua_gc;
    pub const lua_error = __root.lua_error;
    pub const lua_next = __root.lua_next;
    pub const lua_concat = __root.lua_concat;
    pub const lua_getallocf = __root.lua_getallocf;
    pub const lua_setallocf = __root.lua_setallocf;
    pub const lua_setlevel = __root.lua_setlevel;
    pub const lua_getstack = __root.lua_getstack;
    pub const lua_getinfo = __root.lua_getinfo;
    pub const lua_getlocal = __root.lua_getlocal;
    pub const lua_setlocal = __root.lua_setlocal;
    pub const lua_getupvalue = __root.lua_getupvalue;
    pub const lua_setupvalue = __root.lua_setupvalue;
    pub const lua_sethook = __root.lua_sethook;
    pub const lua_gethook = __root.lua_gethook;
    pub const lua_gethookmask = __root.lua_gethookmask;
    pub const lua_gethookcount = __root.lua_gethookcount;
    pub const lua_upvalueid = __root.lua_upvalueid;
    pub const lua_upvaluejoin = __root.lua_upvaluejoin;
    pub const lua_loadx = __root.lua_loadx;
    pub const lua_version = __root.lua_version;
    pub const lua_copy = __root.lua_copy;
    pub const lua_tonumberx = __root.lua_tonumberx;
    pub const lua_tointegerx = __root.lua_tointegerx;
    pub const lua_isyieldable = __root.lua_isyieldable;
    pub const luaL_openlib = __root.luaL_openlib;
    pub const luaL_register = __root.luaL_register;
    pub const luaL_getmetafield = __root.luaL_getmetafield;
    pub const luaL_callmeta = __root.luaL_callmeta;
    pub const luaL_typerror = __root.luaL_typerror;
    pub const luaL_argerror = __root.luaL_argerror;
    pub const luaL_checklstring = __root.luaL_checklstring;
    pub const luaL_optlstring = __root.luaL_optlstring;
    pub const luaL_checknumber = __root.luaL_checknumber;
    pub const luaL_optnumber = __root.luaL_optnumber;
    pub const luaL_checkinteger = __root.luaL_checkinteger;
    pub const luaL_optinteger = __root.luaL_optinteger;
    pub const luaL_checkstack = __root.luaL_checkstack;
    pub const luaL_checktype = __root.luaL_checktype;
    pub const luaL_checkany = __root.luaL_checkany;
    pub const luaL_newmetatable = __root.luaL_newmetatable;
    pub const luaL_checkudata = __root.luaL_checkudata;
    pub const luaL_where = __root.luaL_where;
    pub const luaL_error = __root.luaL_error;
    pub const luaL_checkoption = __root.luaL_checkoption;
    pub const luaL_ref = __root.luaL_ref;
    pub const luaL_unref = __root.luaL_unref;
    pub const luaL_loadfile = __root.luaL_loadfile;
    pub const luaL_loadbuffer = __root.luaL_loadbuffer;
    pub const luaL_loadstring = __root.luaL_loadstring;
    pub const luaL_gsub = __root.luaL_gsub;
    pub const luaL_findtable = __root.luaL_findtable;
    pub const luaL_fileresult = __root.luaL_fileresult;
    pub const luaL_execresult = __root.luaL_execresult;
    pub const luaL_loadfilex = __root.luaL_loadfilex;
    pub const luaL_loadbufferx = __root.luaL_loadbufferx;
    pub const luaL_traceback = __root.luaL_traceback;
    pub const luaL_setfuncs = __root.luaL_setfuncs;
    pub const luaL_pushmodule = __root.luaL_pushmodule;
    pub const luaL_testudata = __root.luaL_testudata;
    pub const luaL_setmetatable = __root.luaL_setmetatable;
    pub const luaL_buffinit = __root.luaL_buffinit;
    pub const luaopen_base = __root.luaopen_base;
    pub const luaopen_math = __root.luaopen_math;
    pub const luaopen_string = __root.luaopen_string;
    pub const luaopen_table = __root.luaopen_table;
    pub const luaopen_io = __root.luaopen_io;
    pub const luaopen_os = __root.luaopen_os;
    pub const luaopen_package = __root.luaopen_package;
    pub const luaopen_debug = __root.luaopen_debug;
    pub const luaopen_bit = __root.luaopen_bit;
    pub const luaopen_jit = __root.luaopen_jit;
    pub const luaopen_ffi = __root.luaopen_ffi;
    pub const luaopen_string_buffer = __root.luaopen_string_buffer;
    pub const luaL_openlibs = __root.luaL_openlibs;
    pub const luaJIT_setmode = __root.luaJIT_setmode;
    pub const luaJIT_profile_start = __root.luaJIT_profile_start;
    pub const luaJIT_profile_stop = __root.luaJIT_profile_stop;
    pub const luaJIT_profile_dumpstack = __root.luaJIT_profile_dumpstack;
    pub const close = __root.lua_close;
    pub const newthread = __root.lua_newthread;
    pub const atpanic = __root.lua_atpanic;
    pub const gettop = __root.lua_gettop;
    pub const settop = __root.lua_settop;
    pub const pushvalue = __root.lua_pushvalue;
    pub const insert = __root.lua_insert;
    pub const replace = __root.lua_replace;
    pub const checkstack = __root.lua_checkstack;
    pub const xmove = __root.lua_xmove;
    pub const isnumber = __root.lua_isnumber;
    pub const isstring = __root.lua_isstring;
    pub const iscfunction = __root.lua_iscfunction;
    pub const isuserdata = __root.lua_isuserdata;
    pub const @"type" = __root.lua_type;
    pub const typename = __root.lua_typename;
    pub const equal = __root.lua_equal;
    pub const rawequal = __root.lua_rawequal;
    pub const lessthan = __root.lua_lessthan;
    pub const tonumber = __root.lua_tonumber;
    pub const tointeger = __root.lua_tointeger;
    pub const toboolean = __root.lua_toboolean;
    pub const tolstring = __root.lua_tolstring;
    pub const objlen = __root.lua_objlen;
    pub const tocfunction = __root.lua_tocfunction;
    pub const touserdata = __root.lua_touserdata;
    pub const tothread = __root.lua_tothread;
    pub const topointer = __root.lua_topointer;
    pub const pushnil = __root.lua_pushnil;
    pub const pushnumber = __root.lua_pushnumber;
    pub const pushinteger = __root.lua_pushinteger;
    pub const pushlstring = __root.lua_pushlstring;
    pub const pushstring = __root.lua_pushstring;
    pub const pushvfstring = __root.lua_pushvfstring;
    pub const pushfstring = __root.lua_pushfstring;
    pub const pushcclosure = __root.lua_pushcclosure;
    pub const pushboolean = __root.lua_pushboolean;
    pub const pushlightuserdata = __root.lua_pushlightuserdata;
    pub const pushthread = __root.lua_pushthread;
    pub const gettable = __root.lua_gettable;
    pub const getfield = __root.lua_getfield;
    pub const rawget = __root.lua_rawget;
    pub const rawgeti = __root.lua_rawgeti;
    pub const createtable = __root.lua_createtable;
    pub const newuserdata = __root.lua_newuserdata;
    pub const getmetatable = __root.lua_getmetatable;
    pub const getfenv = __root.lua_getfenv;
    pub const settable = __root.lua_settable;
    pub const setfield = __root.lua_setfield;
    pub const rawset = __root.lua_rawset;
    pub const rawseti = __root.lua_rawseti;
    pub const setmetatable = __root.lua_setmetatable;
    pub const setfenv = __root.lua_setfenv;
    pub const call = __root.lua_call;
    pub const pcall = __root.lua_pcall;
    pub const cpcall = __root.lua_cpcall;
    pub const load = __root.lua_load;
    pub const dump = __root.lua_dump;
    pub const yield = __root.lua_yield;
    pub const @"resume" = __root.lua_resume;
    pub const status = __root.lua_status;
    pub const gc = __root.lua_gc;
    pub const @"error" = __root.lua_error;
    pub const next = __root.lua_next;
    pub const concat = __root.lua_concat;
    pub const getallocf = __root.lua_getallocf;
    pub const setallocf = __root.lua_setallocf;
    pub const setlevel = __root.lua_setlevel;
    pub const getstack = __root.lua_getstack;
    pub const getinfo = __root.lua_getinfo;
    pub const getlocal = __root.lua_getlocal;
    pub const setlocal = __root.lua_setlocal;
    pub const getupvalue = __root.lua_getupvalue;
    pub const setupvalue = __root.lua_setupvalue;
    pub const sethook = __root.lua_sethook;
    pub const gethook = __root.lua_gethook;
    pub const gethookmask = __root.lua_gethookmask;
    pub const gethookcount = __root.lua_gethookcount;
    pub const upvalueid = __root.lua_upvalueid;
    pub const upvaluejoin = __root.lua_upvaluejoin;
    pub const loadx = __root.lua_loadx;
    pub const version = __root.lua_version;
    pub const copy = __root.lua_copy;
    pub const tonumberx = __root.lua_tonumberx;
    pub const tointegerx = __root.lua_tointegerx;
    pub const isyieldable = __root.lua_isyieldable;
    pub const openlib = __root.luaL_openlib;
    pub const register = __root.luaL_register;
    pub const getmetafield = __root.luaL_getmetafield;
    pub const callmeta = __root.luaL_callmeta;
    pub const typerror = __root.luaL_typerror;
    pub const argerror = __root.luaL_argerror;
    pub const checklstring = __root.luaL_checklstring;
    pub const optlstring = __root.luaL_optlstring;
    pub const checknumber = __root.luaL_checknumber;
    pub const optnumber = __root.luaL_optnumber;
    pub const checkinteger = __root.luaL_checkinteger;
    pub const optinteger = __root.luaL_optinteger;
    pub const checktype = __root.luaL_checktype;
    pub const checkany = __root.luaL_checkany;
    pub const newmetatable = __root.luaL_newmetatable;
    pub const checkudata = __root.luaL_checkudata;
    pub const where = __root.luaL_where;
    pub const checkoption = __root.luaL_checkoption;
    pub const ref = __root.luaL_ref;
    pub const unref = __root.luaL_unref;
    pub const loadfile = __root.luaL_loadfile;
    pub const loadbuffer = __root.luaL_loadbuffer;
    pub const loadstring = __root.luaL_loadstring;
    pub const gsub = __root.luaL_gsub;
    pub const findtable = __root.luaL_findtable;
    pub const fileresult = __root.luaL_fileresult;
    pub const execresult = __root.luaL_execresult;
    pub const loadfilex = __root.luaL_loadfilex;
    pub const loadbufferx = __root.luaL_loadbufferx;
    pub const traceback = __root.luaL_traceback;
    pub const setfuncs = __root.luaL_setfuncs;
    pub const pushmodule = __root.luaL_pushmodule;
    pub const testudata = __root.luaL_testudata;
    pub const buffinit = __root.luaL_buffinit;
    pub const base = __root.luaopen_base;
    pub const math = __root.luaopen_math;
    pub const string = __root.luaopen_string;
    pub const table = __root.luaopen_table;
    pub const io = __root.luaopen_io;
    pub const os = __root.luaopen_os;
    pub const package = __root.luaopen_package;
    pub const debug = __root.luaopen_debug;
    pub const bit = __root.luaopen_bit;
    pub const jit = __root.luaopen_jit;
    pub const ffi = __root.luaopen_ffi;
    pub const buffer = __root.luaopen_string_buffer;
    pub const openlibs = __root.luaL_openlibs;
    pub const setmode = __root.luaJIT_setmode;
    pub const start = __root.luaJIT_profile_start;
    pub const stop = __root.luaJIT_profile_stop;
    pub const dumpstack = __root.luaJIT_profile_dumpstack;
};
pub const lua_State = struct_lua_State;
pub const lua_CFunction = ?*const fn (L: ?*lua_State) callconv(.c) c_int;
pub const lua_Reader = ?*const fn (L: ?*lua_State, ud: ?*anyopaque, sz: [*c]usize) callconv(.c) [*c]const u8;
pub const lua_Writer = ?*const fn (L: ?*lua_State, p: ?*const anyopaque, sz: usize, ud: ?*anyopaque) callconv(.c) c_int;
pub const lua_Alloc = ?*const fn (ud: ?*anyopaque, ptr: ?*anyopaque, osize: usize, nsize: usize) callconv(.c) ?*anyopaque;
pub const lua_Number = f64;
pub const lua_Integer = ptrdiff_t;
pub extern fn lua_newstate(f: lua_Alloc, ud: ?*anyopaque) ?*lua_State;
pub extern fn lua_close(L: ?*lua_State) void;
pub extern fn lua_newthread(L: ?*lua_State) ?*lua_State;
pub extern fn lua_atpanic(L: ?*lua_State, panicf: lua_CFunction) lua_CFunction;
pub extern fn lua_gettop(L: ?*lua_State) c_int;
pub extern fn lua_settop(L: ?*lua_State, idx: c_int) void;
pub extern fn lua_pushvalue(L: ?*lua_State, idx: c_int) void;
pub extern fn lua_remove(L: ?*lua_State, idx: c_int) void;
pub extern fn lua_insert(L: ?*lua_State, idx: c_int) void;
pub extern fn lua_replace(L: ?*lua_State, idx: c_int) void;
pub extern fn lua_checkstack(L: ?*lua_State, sz: c_int) c_int;
pub extern fn lua_xmove(from: ?*lua_State, to: ?*lua_State, n: c_int) void;
pub extern fn lua_isnumber(L: ?*lua_State, idx: c_int) c_int;
pub extern fn lua_isstring(L: ?*lua_State, idx: c_int) c_int;
pub extern fn lua_iscfunction(L: ?*lua_State, idx: c_int) c_int;
pub extern fn lua_isuserdata(L: ?*lua_State, idx: c_int) c_int;
pub extern fn lua_type(L: ?*lua_State, idx: c_int) c_int;
pub extern fn lua_typename(L: ?*lua_State, tp: c_int) [*c]const u8;
pub extern fn lua_equal(L: ?*lua_State, idx1: c_int, idx2: c_int) c_int;
pub extern fn lua_rawequal(L: ?*lua_State, idx1: c_int, idx2: c_int) c_int;
pub extern fn lua_lessthan(L: ?*lua_State, idx1: c_int, idx2: c_int) c_int;
pub extern fn lua_tonumber(L: ?*lua_State, idx: c_int) lua_Number;
pub extern fn lua_tointeger(L: ?*lua_State, idx: c_int) lua_Integer;
pub extern fn lua_toboolean(L: ?*lua_State, idx: c_int) c_int;
pub extern fn lua_tolstring(L: ?*lua_State, idx: c_int, len: [*c]usize) [*c]const u8;
pub extern fn lua_objlen(L: ?*lua_State, idx: c_int) usize;
pub extern fn lua_tocfunction(L: ?*lua_State, idx: c_int) lua_CFunction;
pub extern fn lua_touserdata(L: ?*lua_State, idx: c_int) ?*anyopaque;
pub extern fn lua_tothread(L: ?*lua_State, idx: c_int) ?*lua_State;
pub extern fn lua_topointer(L: ?*lua_State, idx: c_int) ?*const anyopaque;
pub extern fn lua_pushnil(L: ?*lua_State) void;
pub extern fn lua_pushnumber(L: ?*lua_State, n: lua_Number) void;
pub extern fn lua_pushinteger(L: ?*lua_State, n: lua_Integer) void;
pub extern fn lua_pushlstring(L: ?*lua_State, s: [*c]const u8, l: usize) void;
pub extern fn lua_pushstring(L: ?*lua_State, s: [*c]const u8) void;
pub extern fn lua_pushvfstring(L: ?*lua_State, fmt: [*c]const u8, argp: [*c]struct___va_list_tag_1) [*c]const u8;
pub extern fn lua_pushfstring(L: ?*lua_State, fmt: [*c]const u8, ...) [*c]const u8;
pub extern fn lua_pushcclosure(L: ?*lua_State, @"fn": lua_CFunction, n: c_int) void;
pub extern fn lua_pushboolean(L: ?*lua_State, b: c_int) void;
pub extern fn lua_pushlightuserdata(L: ?*lua_State, p: ?*anyopaque) void;
pub extern fn lua_pushthread(L: ?*lua_State) c_int;
pub extern fn lua_gettable(L: ?*lua_State, idx: c_int) void;
pub extern fn lua_getfield(L: ?*lua_State, idx: c_int, k: [*c]const u8) void;
pub extern fn lua_rawget(L: ?*lua_State, idx: c_int) void;
pub extern fn lua_rawgeti(L: ?*lua_State, idx: c_int, n: c_int) void;
pub extern fn lua_createtable(L: ?*lua_State, narr: c_int, nrec: c_int) void;
pub extern fn lua_newuserdata(L: ?*lua_State, sz: usize) ?*anyopaque;
pub extern fn lua_getmetatable(L: ?*lua_State, objindex: c_int) c_int;
pub extern fn lua_getfenv(L: ?*lua_State, idx: c_int) void;
pub extern fn lua_settable(L: ?*lua_State, idx: c_int) void;
pub extern fn lua_setfield(L: ?*lua_State, idx: c_int, k: [*c]const u8) void;
pub extern fn lua_rawset(L: ?*lua_State, idx: c_int) void;
pub extern fn lua_rawseti(L: ?*lua_State, idx: c_int, n: c_int) void;
pub extern fn lua_setmetatable(L: ?*lua_State, objindex: c_int) c_int;
pub extern fn lua_setfenv(L: ?*lua_State, idx: c_int) c_int;
pub extern fn lua_call(L: ?*lua_State, nargs: c_int, nresults: c_int) void;
pub extern fn lua_pcall(L: ?*lua_State, nargs: c_int, nresults: c_int, errfunc: c_int) c_int;
pub extern fn lua_cpcall(L: ?*lua_State, func: lua_CFunction, ud: ?*anyopaque) c_int;
pub extern fn lua_load(L: ?*lua_State, reader: lua_Reader, dt: ?*anyopaque, chunkname: [*c]const u8) c_int;
pub extern fn lua_dump(L: ?*lua_State, writer: lua_Writer, data: ?*anyopaque) c_int;
pub extern fn lua_yield(L: ?*lua_State, nresults: c_int) c_int;
pub extern fn lua_resume(L: ?*lua_State, narg: c_int) c_int;
pub extern fn lua_status(L: ?*lua_State) c_int;
pub extern fn lua_gc(L: ?*lua_State, what: c_int, data: c_int) c_int;
pub extern fn lua_error(L: ?*lua_State) c_int;
pub extern fn lua_next(L: ?*lua_State, idx: c_int) c_int;
pub extern fn lua_concat(L: ?*lua_State, n: c_int) void;
pub extern fn lua_getallocf(L: ?*lua_State, ud: [*c]?*anyopaque) lua_Alloc;
pub extern fn lua_setallocf(L: ?*lua_State, f: lua_Alloc, ud: ?*anyopaque) void;
pub extern fn lua_setlevel(from: ?*lua_State, to: ?*lua_State) void;
pub const struct_lua_Debug = extern struct {
    event: c_int = 0,
    name: [*c]const u8 = null,
    namewhat: [*c]const u8 = null,
    what: [*c]const u8 = null,
    source: [*c]const u8 = null,
    currentline: c_int = 0,
    nups: c_int = 0,
    linedefined: c_int = 0,
    lastlinedefined: c_int = 0,
    short_src: [60]u8 = @import("std").mem.zeroes([60]u8),
    i_ci: c_int = 0,
};
pub const lua_Debug = struct_lua_Debug;
pub const lua_Hook = ?*const fn (L: ?*lua_State, ar: [*c]lua_Debug) callconv(.c) void;
pub extern fn lua_getstack(L: ?*lua_State, level: c_int, ar: [*c]lua_Debug) c_int;
pub extern fn lua_getinfo(L: ?*lua_State, what: [*c]const u8, ar: [*c]lua_Debug) c_int;
pub extern fn lua_getlocal(L: ?*lua_State, ar: [*c]const lua_Debug, n: c_int) [*c]const u8;
pub extern fn lua_setlocal(L: ?*lua_State, ar: [*c]const lua_Debug, n: c_int) [*c]const u8;
pub extern fn lua_getupvalue(L: ?*lua_State, funcindex: c_int, n: c_int) [*c]const u8;
pub extern fn lua_setupvalue(L: ?*lua_State, funcindex: c_int, n: c_int) [*c]const u8;
pub extern fn lua_sethook(L: ?*lua_State, func: lua_Hook, mask: c_int, count: c_int) c_int;
pub extern fn lua_gethook(L: ?*lua_State) lua_Hook;
pub extern fn lua_gethookmask(L: ?*lua_State) c_int;
pub extern fn lua_gethookcount(L: ?*lua_State) c_int;
pub extern fn lua_upvalueid(L: ?*lua_State, idx: c_int, n: c_int) ?*anyopaque;
pub extern fn lua_upvaluejoin(L: ?*lua_State, idx1: c_int, n1: c_int, idx2: c_int, n2: c_int) void;
pub extern fn lua_loadx(L: ?*lua_State, reader: lua_Reader, dt: ?*anyopaque, chunkname: [*c]const u8, mode: [*c]const u8) c_int;
pub extern fn lua_version(L: ?*lua_State) [*c]const lua_Number;
pub extern fn lua_copy(L: ?*lua_State, fromidx: c_int, toidx: c_int) void;
pub extern fn lua_tonumberx(L: ?*lua_State, idx: c_int, isnum: [*c]c_int) lua_Number;
pub extern fn lua_tointegerx(L: ?*lua_State, idx: c_int, isnum: [*c]c_int) lua_Integer;
pub extern fn lua_isyieldable(L: ?*lua_State) c_int;
pub extern fn android_get_device_api_level(...) c_int;
pub const __int8_t = i8;
pub const __uint8_t = u8;
pub const __int16_t = c_short;
pub const __uint16_t = c_ushort;
pub const __int32_t = c_int;
pub const __uint32_t = c_uint;
pub const __int64_t = c_long;
pub const __uint64_t = c_ulong;
pub const __intptr_t = c_long;
pub const __uintptr_t = c_ulong;
pub const int_least8_t = i8;
pub const uint_least8_t = u8;
pub const int_least16_t = i16;
pub const uint_least16_t = u16;
pub const int_least32_t = i32;
pub const uint_least32_t = u32;
pub const int_least64_t = i64;
pub const uint_least64_t = u64;
pub const int_fast8_t = i8;
pub const uint_fast8_t = u8;
pub const int_fast64_t = i64;
pub const uint_fast64_t = u64;
pub const int_fast16_t = i64;
pub const uint_fast16_t = u64;
pub const int_fast32_t = i64;
pub const uint_fast32_t = u64;
pub const uintmax_t = u64;
pub const intmax_t = i64;
pub const __s8 = i8;
pub const __u8 = u8;
pub const __s16 = c_short;
pub const __u16 = c_ushort;
pub const __s32 = c_int;
pub const __u32 = c_uint;
pub const __s64 = c_longlong;
pub const __u64 = c_ulonglong;
pub const __kernel_fd_set = extern struct {
    fds_bits: [16]c_ulong = @import("std").mem.zeroes([16]c_ulong),
};
pub const __kernel_sighandler_t = ?*const fn (c_int) callconv(.c) void;
pub const __kernel_key_t = c_int;
pub const __kernel_mqd_t = c_int;
pub const __kernel_old_uid_t = c_ushort;
pub const __kernel_old_gid_t = c_ushort;
pub const __kernel_old_dev_t = c_ulong;
pub const __kernel_long_t = c_long;
pub const __kernel_ulong_t = c_ulong;
pub const __kernel_ino_t = __kernel_ulong_t;
pub const __kernel_mode_t = c_uint;
pub const __kernel_pid_t = c_int;
pub const __kernel_ipc_pid_t = c_int;
pub const __kernel_uid_t = c_uint;
pub const __kernel_gid_t = c_uint;
pub const __kernel_suseconds_t = __kernel_long_t;
pub const __kernel_daddr_t = c_int;
pub const __kernel_uid32_t = c_uint;
pub const __kernel_gid32_t = c_uint;
pub const __kernel_size_t = __kernel_ulong_t;
pub const __kernel_ssize_t = __kernel_long_t;
pub const __kernel_ptrdiff_t = __kernel_long_t;
pub const __kernel_fsid_t = extern struct {
    val: [2]c_int = @import("std").mem.zeroes([2]c_int),
};
pub const __kernel_off_t = __kernel_long_t;
pub const __kernel_loff_t = c_longlong;
pub const __kernel_old_time_t = __kernel_long_t;
pub const __kernel_time_t = __kernel_long_t;
pub const __kernel_time64_t = c_longlong;
pub const __kernel_clock_t = __kernel_long_t;
pub const __kernel_timer_t = c_int;
pub const __kernel_clockid_t = c_int;
pub const __kernel_caddr_t = [*c]u8;
pub const __kernel_uid16_t = c_ushort;
pub const __kernel_gid16_t = c_ushort;
pub const __s128 = i128;
pub const __u128 = u128;
pub const __le16 = __u16;
pub const __be16 = __u16;
pub const __le32 = __u32;
pub const __be32 = __u32;
pub const __le64 = __u64;
pub const __be64 = __u64;
pub const __sum16 = __u16;
pub const __wsum = __u32;
pub const __poll_t = c_uint;
pub const pthread_attr_t = extern struct {
    flags: u32 = 0,
    stack_base: ?*anyopaque = null,
    stack_size: usize = 0,
    guard_size: usize = 0,
    sched_policy: i32 = 0,
    sched_priority: i32 = 0,
    __reserved: [16]u8 = @import("std").mem.zeroes([16]u8),
};
pub const pthread_barrier_t = extern struct {
    __private: [4]i64 = @import("std").mem.zeroes([4]i64),
};
pub const pthread_barrierattr_t = c_int;
pub const pthread_cond_t = extern struct {
    __private: [12]i32 = @import("std").mem.zeroes([12]i32),
};
pub const pthread_condattr_t = c_long;
pub const pthread_key_t = c_int;
pub const pthread_mutex_t = extern struct {
    __private: [10]i32 = @import("std").mem.zeroes([10]i32),
};
pub const pthread_mutexattr_t = c_long;
pub const pthread_once_t = c_int;
pub const pthread_rwlock_t = extern struct {
    __private: [14]i32 = @import("std").mem.zeroes([14]i32),
};
pub const pthread_rwlockattr_t = c_long;
pub const pthread_spinlock_t = extern struct {
    __private: i64 = 0,
};
pub const pthread_t = c_long;
pub const __gid_t = __kernel_gid32_t;
pub const gid_t = __gid_t;
pub const __uid_t = __kernel_uid32_t;
pub const uid_t = __uid_t;
pub const __pid_t = __kernel_pid_t;
pub const pid_t = __pid_t;
pub const __id_t = u32;
pub const id_t = __id_t;
pub const blkcnt_t = c_ulong;
pub const blksize_t = c_ulong;
pub const caddr_t = __kernel_caddr_t;
pub const clock_t = __kernel_clock_t;
pub const __clockid_t = __kernel_clockid_t;
pub const clockid_t = __clockid_t;
pub const daddr_t = __kernel_daddr_t;
pub const fsblkcnt_t = c_ulong;
pub const fsfilcnt_t = c_ulong;
pub const __mode_t = __kernel_mode_t;
pub const mode_t = __mode_t;
pub const __key_t = __kernel_key_t;
pub const key_t = __key_t;
pub const __ino_t = __kernel_ino_t;
pub const ino_t = __ino_t;
pub const ino64_t = u64;
pub const __nlink_t = u32;
pub const nlink_t = __nlink_t;
pub const __timer_t = ?*anyopaque;
pub const timer_t = __timer_t;
pub const __suseconds_t = __kernel_suseconds_t;
pub const suseconds_t = __suseconds_t;
pub const __useconds_t = u32;
pub const useconds_t = __useconds_t;
pub const dev_t = u64;
pub const __time_t = __kernel_time_t;
pub const time_t = __time_t;
pub const off_t = i64;
pub const loff_t = off_t;
pub const off64_t = loff_t;
pub const __socklen_t = u32;
pub const socklen_t = __socklen_t;
pub const __va_list = __builtin_va_list;
pub const uint_t = c_uint;
pub const uint = c_uint;
pub const u_char = u8;
pub const u_short = c_ushort;
pub const u_int = c_uint;
pub const u_long = c_ulong;
pub const u_int32_t = u32;
pub const u_int16_t = u16;
pub const u_int8_t = u8;
pub const u_int64_t = u64;
pub const fpos_t = off_t;
pub const fpos64_t = off64_t;
pub const struct___sFILE = opaque {
    pub const clearerr = __root.clearerr;
    pub const fclose = __root.fclose;
    pub const feof = __root.feof;
    pub const ferror = __root.ferror;
    pub const fflush = __root.fflush;
    pub const fgetc = __root.fgetc;
    pub const fprintf = __root.fprintf;
    pub const fscanf = __root.fscanf;
    pub const getc = __root.getc;
    pub const rewind = __root.rewind;
    pub const setbuf = __root.setbuf;
    pub const setvbuf = __root.setvbuf;
    pub const vfprintf = __root.vfprintf;
    pub const fseek = __root.fseek;
    pub const ftell = __root.ftell;
    pub const fgetpos = __root.fgetpos;
    pub const fsetpos = __root.fsetpos;
    pub const fseeko = __root.fseeko;
    pub const ftello = __root.ftello;
    pub const vfscanf = __root.vfscanf;
    pub const fileno = __root.fileno;
    pub const pclose = __root.pclose;
    pub const flockfile = __root.flockfile;
    pub const ftrylockfile = __root.ftrylockfile;
    pub const funlockfile = __root.funlockfile;
    pub const getc_unlocked = __root.getc_unlocked;
    pub const fgetln = __root.fgetln;
    pub const fpurge = __root.fpurge;
    pub const setbuffer = __root.setbuffer;
    pub const setlinebuf = __root.setlinebuf;
    pub const unlocked = __root.getc_unlocked;
};
pub const FILE = struct___sFILE;
pub extern var stdin: ?*FILE;
pub extern var stdout: ?*FILE;
pub extern var stderr: ?*FILE;
pub extern fn clearerr(__fp: ?*FILE) void;
pub extern fn fclose(__fp: ?*FILE) c_int;
pub extern fn feof(__fp: ?*FILE) c_int;
pub extern fn ferror(__fp: ?*FILE) c_int;
pub extern fn fflush(__fp: ?*FILE) c_int;
pub extern fn fgetc(__fp: ?*FILE) c_int;
pub extern fn fgets(__buf: [*c]u8, __size: c_int, __fp: ?*FILE) [*c]u8;
pub extern fn fprintf(__fp: ?*FILE, __fmt: [*c]const u8, ...) c_int;
pub extern fn fputc(__ch: c_int, __fp: ?*FILE) c_int;
pub extern fn fputs(__s: [*c]const u8, __fp: ?*FILE) c_int;
pub extern fn fread(__buf: ?*anyopaque, __size: usize, __count: usize, __fp: ?*FILE) usize;
pub extern fn fscanf(__fp: ?*FILE, __fmt: [*c]const u8, ...) c_int;
pub extern fn fwrite(__buf: ?*const anyopaque, __size: usize, __count: usize, __fp: ?*FILE) usize;
pub extern fn getc(__fp: ?*FILE) c_int;
pub extern fn getchar() c_int;
pub extern fn getdelim(__line_ptr: [*c][*c]u8, __line_length_ptr: [*c]usize, __delimiter: c_int, __fp: ?*FILE) isize;
pub extern fn getline(__line_ptr: [*c][*c]u8, __line_length_ptr: [*c]usize, __fp: ?*FILE) isize;
pub extern fn perror(__msg: [*c]const u8) void;
pub extern fn printf(__fmt: [*c]const u8, ...) c_int;
pub extern fn putc(__ch: c_int, __fp: ?*FILE) c_int;
pub extern fn putchar(__ch: c_int) c_int;
pub extern fn puts(__s: [*c]const u8) c_int;
pub extern fn remove(__path: [*c]const u8) c_int;
pub extern fn rewind(__fp: ?*FILE) void;
pub extern fn scanf(__fmt: [*c]const u8, ...) c_int;
pub extern fn setbuf(__fp: ?*FILE, __buf: [*c]u8) void;
pub extern fn setvbuf(__fp: ?*FILE, __buf: [*c]u8, __mode: c_int, __size: usize) c_int;
pub extern fn sscanf(__s: [*c]const u8, __fmt: [*c]const u8, ...) c_int;
pub extern fn ungetc(__ch: c_int, __fp: ?*FILE) c_int;
pub extern fn vfprintf(__fp: ?*FILE, __fmt: [*c]const u8, __args: [*c]struct___va_list_tag_1) c_int;
pub extern fn vprintf(__fp: [*c]const u8, __args: [*c]struct___va_list_tag_1) c_int;
pub extern fn dprintf(__fd: c_int, __fmt: [*c]const u8, ...) c_int;
pub extern fn vdprintf(__fd: c_int, __fmt: [*c]const u8, __args: [*c]struct___va_list_tag_1) c_int;
pub extern fn sprintf(__s: [*c]u8, __fmt: [*c]const u8, ...) c_int;
pub extern fn vsprintf(__s: [*c]u8, __fmt: [*c]const u8, __args: [*c]struct___va_list_tag_1) c_int;
pub extern fn tmpnam(__s: [*c]u8) [*c]u8;
pub extern fn tempnam(__dir: [*c]const u8, __prefix: [*c]const u8) [*c]u8;
pub extern fn rename(__old_path: [*c]const u8, __new_path: [*c]const u8) c_int;
pub extern fn renameat(__old_dir_fd: c_int, __old_path: [*c]const u8, __new_dir_fd: c_int, __new_path: [*c]const u8) c_int;
pub extern fn fseek(__fp: ?*FILE, __offset: c_long, __whence: c_int) c_int;
pub extern fn ftell(__fp: ?*FILE) c_long;
pub extern fn fgetpos(__fp: ?*FILE, __pos: [*c]fpos_t) c_int;
pub extern fn fsetpos(__fp: ?*FILE, __pos: [*c]const fpos_t) c_int;
pub extern fn fseeko(__fp: ?*FILE, __offset: off_t, __whence: c_int) c_int;
pub extern fn ftello(__fp: ?*FILE) off_t;
pub extern fn fopen(__path: [*c]const u8, __mode: [*c]const u8) ?*FILE;
pub extern fn freopen(__path: [*c]const u8, __mode: [*c]const u8, __fp: ?*FILE) ?*FILE;
pub extern fn tmpfile() ?*FILE;
pub extern fn snprintf(__buf: [*c]u8, __size: usize, __fmt: [*c]const u8, ...) c_int;
pub extern fn vfscanf(__fp: ?*FILE, __fmt: [*c]const u8, __args: [*c]struct___va_list_tag_1) c_int;
pub extern fn vscanf(__fmt: [*c]const u8, __args: [*c]struct___va_list_tag_1) c_int;
pub extern fn vsnprintf(__buf: [*c]u8, __size: usize, __fmt: [*c]const u8, __args: [*c]struct___va_list_tag_1) c_int;
pub extern fn vsscanf(__s: [*c]const u8, __fmt: [*c]const u8, __args: [*c]struct___va_list_tag_1) c_int;
pub extern fn fdopen(__fd: c_int, __mode: [*c]const u8) ?*FILE;
pub extern fn fileno(__fp: ?*FILE) c_int;
pub extern fn pclose(__fp: ?*FILE) c_int;
pub extern fn popen(__command: [*c]const u8, __mode: [*c]const u8) ?*FILE;
pub extern fn flockfile(__fp: ?*FILE) void;
pub extern fn ftrylockfile(__fp: ?*FILE) c_int;
pub extern fn funlockfile(__fp: ?*FILE) void;
pub extern fn getc_unlocked(__fp: ?*FILE) c_int;
pub extern fn getchar_unlocked() c_int;
pub extern fn putc_unlocked(__ch: c_int, __fp: ?*FILE) c_int;
pub extern fn putchar_unlocked(__ch: c_int) c_int;
pub extern fn asprintf(__s_ptr: [*c][*c]u8, __fmt: [*c]const u8, ...) c_int;
pub extern fn fgetln(__fp: ?*FILE, __length_ptr: [*c]usize) [*c]u8;
pub extern fn fpurge(__fp: ?*FILE) c_int;
pub extern fn setbuffer(__fp: ?*FILE, __buf: [*c]u8, __size: c_int) void;
pub extern fn setlinebuf(__fp: ?*FILE) c_int;
pub extern fn vasprintf(__s_ptr: [*c][*c]u8, __fmt: [*c]const u8, __args: [*c]struct___va_list_tag_1) c_int;
pub const struct_luaL_Reg = extern struct {
    name: [*c]const u8 = null,
    func: lua_CFunction = null,
};
pub const luaL_Reg = struct_luaL_Reg;
pub extern fn luaL_openlib(L: ?*lua_State, libname: [*c]const u8, l: [*c]const luaL_Reg, nup: c_int) void;
pub extern fn luaL_register(L: ?*lua_State, libname: [*c]const u8, l: [*c]const luaL_Reg) void;
pub extern fn luaL_getmetafield(L: ?*lua_State, obj: c_int, e: [*c]const u8) c_int;
pub extern fn luaL_callmeta(L: ?*lua_State, obj: c_int, e: [*c]const u8) c_int;
pub extern fn luaL_typerror(L: ?*lua_State, narg: c_int, tname: [*c]const u8) c_int;
pub extern fn luaL_argerror(L: ?*lua_State, numarg: c_int, extramsg: [*c]const u8) c_int;
pub extern fn luaL_checklstring(L: ?*lua_State, numArg: c_int, l: [*c]usize) [*c]const u8;
pub extern fn luaL_optlstring(L: ?*lua_State, numArg: c_int, def: [*c]const u8, l: [*c]usize) [*c]const u8;
pub extern fn luaL_checknumber(L: ?*lua_State, numArg: c_int) lua_Number;
pub extern fn luaL_optnumber(L: ?*lua_State, nArg: c_int, def: lua_Number) lua_Number;
pub extern fn luaL_checkinteger(L: ?*lua_State, numArg: c_int) lua_Integer;
pub extern fn luaL_optinteger(L: ?*lua_State, nArg: c_int, def: lua_Integer) lua_Integer;
pub extern fn luaL_checkstack(L: ?*lua_State, sz: c_int, msg: [*c]const u8) void;
pub extern fn luaL_checktype(L: ?*lua_State, narg: c_int, t: c_int) void;
pub extern fn luaL_checkany(L: ?*lua_State, narg: c_int) void;
pub extern fn luaL_newmetatable(L: ?*lua_State, tname: [*c]const u8) c_int;
pub extern fn luaL_checkudata(L: ?*lua_State, ud: c_int, tname: [*c]const u8) ?*anyopaque;
pub extern fn luaL_where(L: ?*lua_State, lvl: c_int) void;
pub extern fn luaL_error(L: ?*lua_State, fmt: [*c]const u8, ...) c_int;
pub extern fn luaL_checkoption(L: ?*lua_State, narg: c_int, def: [*c]const u8, lst: [*c]const [*c]const u8) c_int;
pub extern fn luaL_ref(L: ?*lua_State, t: c_int) c_int;
pub extern fn luaL_unref(L: ?*lua_State, t: c_int, ref: c_int) void;
pub extern fn luaL_loadfile(L: ?*lua_State, filename: [*c]const u8) c_int;
pub extern fn luaL_loadbuffer(L: ?*lua_State, buff: [*c]const u8, sz: usize, name: [*c]const u8) c_int;
pub extern fn luaL_loadstring(L: ?*lua_State, s: [*c]const u8) c_int;
pub extern fn luaL_newstate() ?*lua_State;
pub extern fn luaL_gsub(L: ?*lua_State, s: [*c]const u8, p: [*c]const u8, r: [*c]const u8) [*c]const u8;
pub extern fn luaL_findtable(L: ?*lua_State, idx: c_int, fname: [*c]const u8, szhint: c_int) [*c]const u8;
pub extern fn luaL_fileresult(L: ?*lua_State, stat: c_int, fname: [*c]const u8) c_int;
pub extern fn luaL_execresult(L: ?*lua_State, stat: c_int) c_int;
pub extern fn luaL_loadfilex(L: ?*lua_State, filename: [*c]const u8, mode: [*c]const u8) c_int;
pub extern fn luaL_loadbufferx(L: ?*lua_State, buff: [*c]const u8, sz: usize, name: [*c]const u8, mode: [*c]const u8) c_int;
pub extern fn luaL_traceback(L: ?*lua_State, L1: ?*lua_State, msg: [*c]const u8, level: c_int) void;
pub extern fn luaL_setfuncs(L: ?*lua_State, l: [*c]const luaL_Reg, nup: c_int) void;
pub extern fn luaL_pushmodule(L: ?*lua_State, modname: [*c]const u8, sizehint: c_int) void;
pub extern fn luaL_testudata(L: ?*lua_State, ud: c_int, tname: [*c]const u8) ?*anyopaque;
pub extern fn luaL_setmetatable(L: ?*lua_State, tname: [*c]const u8) void;
pub const struct_luaL_Buffer = extern struct {
    p: [*c]u8 = null,
    lvl: c_int = 0,
    L: ?*lua_State = null,
    buffer: [1024]u8 = @import("std").mem.zeroes([1024]u8),
    pub const luaL_prepbuffer = __root.luaL_prepbuffer;
    pub const luaL_addlstring = __root.luaL_addlstring;
    pub const luaL_addstring = __root.luaL_addstring;
    pub const luaL_addvalue = __root.luaL_addvalue;
    pub const luaL_pushresult = __root.luaL_pushresult;
    pub const prepbuffer = __root.luaL_prepbuffer;
    pub const addlstring = __root.luaL_addlstring;
    pub const addstring = __root.luaL_addstring;
    pub const addvalue = __root.luaL_addvalue;
    pub const pushresult = __root.luaL_pushresult;
};
pub const luaL_Buffer = struct_luaL_Buffer;
pub extern fn luaL_buffinit(L: ?*lua_State, B: [*c]luaL_Buffer) void;
pub extern fn luaL_prepbuffer(B: [*c]luaL_Buffer) [*c]u8;
pub extern fn luaL_addlstring(B: [*c]luaL_Buffer, s: [*c]const u8, l: usize) void;
pub extern fn luaL_addstring(B: [*c]luaL_Buffer, s: [*c]const u8) void;
pub extern fn luaL_addvalue(B: [*c]luaL_Buffer) void;
pub extern fn luaL_pushresult(B: [*c]luaL_Buffer) void;
pub extern fn luaopen_base(L: ?*lua_State) c_int;
pub extern fn luaopen_math(L: ?*lua_State) c_int;
pub extern fn luaopen_string(L: ?*lua_State) c_int;
pub extern fn luaopen_table(L: ?*lua_State) c_int;
pub extern fn luaopen_io(L: ?*lua_State) c_int;
pub extern fn luaopen_os(L: ?*lua_State) c_int;
pub extern fn luaopen_package(L: ?*lua_State) c_int;
pub extern fn luaopen_debug(L: ?*lua_State) c_int;
pub extern fn luaopen_bit(L: ?*lua_State) c_int;
pub extern fn luaopen_jit(L: ?*lua_State) c_int;
pub extern fn luaopen_ffi(L: ?*lua_State) c_int;
pub extern fn luaopen_string_buffer(L: ?*lua_State) c_int;
pub extern fn luaL_openlibs(L: ?*lua_State) void;
pub const LUAJIT_MODE_ENGINE: c_int = 0;
pub const LUAJIT_MODE_DEBUG: c_int = 1;
pub const LUAJIT_MODE_FUNC: c_int = 2;
pub const LUAJIT_MODE_ALLFUNC: c_int = 3;
pub const LUAJIT_MODE_ALLSUBFUNC: c_int = 4;
pub const LUAJIT_MODE_TRACE: c_int = 5;
pub const LUAJIT_MODE_WRAPCFUNC: c_int = 16;
pub const LUAJIT_MODE_MAX: c_int = 17;
const enum_unnamed_2 = c_uint;
pub extern fn luaJIT_setmode(L: ?*lua_State, idx: c_int, mode: c_int) c_int;
pub const luaJIT_profile_callback = ?*const fn (data: ?*anyopaque, L: ?*lua_State, samples: c_int, vmstate: c_int) callconv(.c) void;
pub extern fn luaJIT_profile_start(L: ?*lua_State, mode: [*c]const u8, cb: luaJIT_profile_callback, data: ?*anyopaque) void;
pub extern fn luaJIT_profile_stop(L: ?*lua_State) void;
pub extern fn luaJIT_profile_dumpstack(L: ?*lua_State, fmt: [*c]const u8, depth: c_int, len: [*c]usize) [*c]const u8;
pub extern fn luaJIT_version_2_1_1794214635() void;

pub const __VERSION__ = "Aro aro-zig";
pub const __Aro__ = "";
pub const __STDC__ = @as(c_int, 1);
pub const __STDC_HOSTED__ = @as(c_int, 1);
pub const __STDC_UTF_16__ = @as(c_int, 1);
pub const __STDC_UTF_32__ = @as(c_int, 1);
pub const __STDC_EMBED_NOT_FOUND__ = @as(c_int, 0);
pub const __STDC_EMBED_FOUND__ = @as(c_int, 1);
pub const __STDC_EMBED_EMPTY__ = @as(c_int, 2);
pub const __STDC_VERSION__ = @as(c_long, 201710);
pub const __GNUC__ = @as(c_int, 7);
pub const __GNUC_MINOR__ = @as(c_int, 1);
pub const __GNUC_PATCHLEVEL__ = @as(c_int, 0);
pub const __ARO_EMULATE_NO__ = @as(c_int, 0);
pub const __ARO_EMULATE_CLANG__ = @as(c_int, 1);
pub const __ARO_EMULATE_GCC__ = @as(c_int, 2);
pub const __ARO_EMULATE_MSVC__ = @as(c_int, 3);
pub const __ARO_EMULATE__ = __ARO_EMULATE_GCC__;
pub inline fn __building_module(x: anytype) @TypeOf(@as(c_int, 0)) {
    _ = &x;
    return @as(c_int, 0);
}
pub const linux = @as(c_int, 1);
pub const __linux = @as(c_int, 1);
pub const __linux__ = @as(c_int, 1);
pub const unix = @as(c_int, 1);
pub const __unix = @as(c_int, 1);
pub const __unix__ = @as(c_int, 1);
pub const __code_model_small__ = @as(c_int, 1);
pub const __amd64__ = @as(c_int, 1);
pub const __amd64 = @as(c_int, 1);
pub const __x86_64__ = @as(c_int, 1);
pub const __x86_64 = @as(c_int, 1);
pub const __SEG_GS = @as(c_int, 1);
pub const __SEG_FS = @as(c_int, 1);
pub const __seg_gs = @compileError("unable to translate macro: undefined identifier `address_space`");
// <builtin>:33:9
pub const __seg_fs = @compileError("unable to translate macro: undefined identifier `address_space`");
// <builtin>:34:9
pub const __LAHF_SAHF__ = @as(c_int, 1);
pub const __AES__ = @as(c_int, 1);
pub const __VAES__ = @as(c_int, 1);
pub const __PCLMUL__ = @as(c_int, 1);
pub const __VPCLMULQDQ__ = @as(c_int, 1);
pub const __LZCNT__ = @as(c_int, 1);
pub const __RDRND__ = @as(c_int, 1);
pub const __FSGSBASE__ = @as(c_int, 1);
pub const __BMI__ = @as(c_int, 1);
pub const __BMI2__ = @as(c_int, 1);
pub const __POPCNT__ = @as(c_int, 1);
pub const __PRFCHW__ = @as(c_int, 1);
pub const __RDSEED__ = @as(c_int, 1);
pub const __ADX__ = @as(c_int, 1);
pub const __MOVBE__ = @as(c_int, 1);
pub const __FMA__ = @as(c_int, 1);
pub const __F16C__ = @as(c_int, 1);
pub const __GFNI__ = @as(c_int, 1);
pub const __SHA__ = @as(c_int, 1);
pub const __FXSR__ = @as(c_int, 1);
pub const __XSAVE__ = @as(c_int, 1);
pub const __XSAVEOPT__ = @as(c_int, 1);
pub const __XSAVEC__ = @as(c_int, 1);
pub const __XSAVES__ = @as(c_int, 1);
pub const __PKU__ = @as(c_int, 1);
pub const __CLFLUSHOPT__ = @as(c_int, 1);
pub const __CLWB__ = @as(c_int, 1);
pub const __SHSTK__ = @as(c_int, 1);
pub const __KL__ = @as(c_int, 1);
pub const __WIDEKL__ = @as(c_int, 1);
pub const __RDPID__ = @as(c_int, 1);
pub const __WAITPKG__ = @as(c_int, 1);
pub const __MOVDIRI__ = @as(c_int, 1);
pub const __MOVDIR64B__ = @as(c_int, 1);
pub const __PTWRITE__ = @as(c_int, 1);
pub const __INVPCID__ = @as(c_int, 1);
pub const __HRESET__ = @as(c_int, 1);
pub const __AVXVNNI__ = @as(c_int, 1);
pub const __SERIALIZE__ = @as(c_int, 1);
pub const __CRC32__ = @as(c_int, 1);
pub const __AVX2__ = @as(c_int, 1);
pub const __AVX__ = @as(c_int, 1);
pub const __SSE4_2__ = @as(c_int, 1);
pub const __SSE4_1__ = @as(c_int, 1);
pub const __SSSE3__ = @as(c_int, 1);
pub const __SSE3__ = @as(c_int, 1);
pub const __SSE2__ = @as(c_int, 1);
pub const __SSE__ = @as(c_int, 1);
pub const __SSE_MATH__ = @as(c_int, 1);
pub const __MMX__ = @as(c_int, 1);
pub const __GCC_HAVE_SYNC_COMPARE_AND_SWAP_8 = @as(c_int, 1);
pub const __SIZEOF_FLOAT128__ = @as(c_int, 16);
pub const _LP64 = @as(c_int, 1);
pub const __LP64__ = @as(c_int, 1);
pub const __FLOAT128__ = @as(c_int, 1);
pub const __ORDER_LITTLE_ENDIAN__ = @as(c_int, 1234);
pub const __ORDER_BIG_ENDIAN__ = @as(c_int, 4321);
pub const __ORDER_PDP_ENDIAN__ = @as(c_int, 3412);
pub const __BYTE_ORDER__ = __ORDER_LITTLE_ENDIAN__;
pub const __LITTLE_ENDIAN__ = @as(c_int, 1);
pub const __ELF__ = @as(c_int, 1);
pub const __ATOMIC_RELAXED = @as(c_int, 0);
pub const __ATOMIC_CONSUME = @as(c_int, 1);
pub const __ATOMIC_ACQUIRE = @as(c_int, 2);
pub const __ATOMIC_RELEASE = @as(c_int, 3);
pub const __ATOMIC_ACQ_REL = @as(c_int, 4);
pub const __ATOMIC_SEQ_CST = @as(c_int, 5);
pub const __ATOMIC_BOOL_LOCK_FREE = @as(c_int, 1);
pub const __ATOMIC_CHAR_LOCK_FREE = @as(c_int, 1);
pub const __ATOMIC_CHAR16_T_LOCK_FREE = @as(c_int, 1);
pub const __ATOMIC_CHAR32_T_LOCK_FREE = @as(c_int, 1);
pub const __ATOMIC_WCHAR_T_LOCK_FREE = @as(c_int, 1);
pub const __ATOMIC_WINT_T_LOCK_FREE = @as(c_int, 1);
pub const __ATOMIC_SHORT_LOCK_FREE = @as(c_int, 1);
pub const __ATOMIC_INT_LOCK_FREE = @as(c_int, 1);
pub const __ATOMIC_LONG_LOCK_FREE = @as(c_int, 1);
pub const __ATOMIC_LLONG_LOCK_FREE = @as(c_int, 1);
pub const __ATOMIC_POINTER_LOCK_FREE = @as(c_int, 1);
pub const __WINT_UNSIGNED__ = @as(c_int, 1);
pub const __CHAR_BIT__ = @as(c_int, 8);
pub const __BOOL_WIDTH__ = @as(c_int, 8);
pub const __SCHAR_MAX__ = @as(c_int, 127);
pub const __SCHAR_WIDTH__ = @as(c_int, 8);
pub const __SHRT_MAX__ = @as(c_int, 32767);
pub const __SHRT_WIDTH__ = @as(c_int, 16);
pub const __INT_MAX__ = __helpers.promoteIntLiteral(c_int, 2147483647, .decimal);
pub const __INT_WIDTH__ = @as(c_int, 32);
pub const __LONG_MAX__ = __helpers.promoteIntLiteral(c_long, 9223372036854775807, .decimal);
pub const __LONG_WIDTH__ = @as(c_int, 64);
pub const __LONG_LONG_MAX__ = @as(c_longlong, 9223372036854775807);
pub const __LONG_LONG_WIDTH__ = @as(c_int, 64);
pub const __WCHAR_MAX__ = __helpers.promoteIntLiteral(c_int, 2147483647, .decimal);
pub const __WCHAR_WIDTH__ = @as(c_int, 32);
pub const __WINT_MAX__ = __helpers.promoteIntLiteral(c_uint, 4294967295, .decimal);
pub const __WINT_WIDTH__ = @as(c_int, 32);
pub const __INTMAX_MAX__ = __helpers.promoteIntLiteral(c_long, 9223372036854775807, .decimal);
pub const __INTMAX_WIDTH__ = @as(c_int, 64);
pub const __SIZE_MAX__ = __helpers.promoteIntLiteral(c_ulong, 18446744073709551615, .decimal);
pub const __SIZE_WIDTH__ = @as(c_int, 64);
pub const __UINTMAX_MAX__ = __helpers.promoteIntLiteral(c_ulong, 18446744073709551615, .decimal);
pub const __UINTMAX_WIDTH__ = @as(c_int, 64);
pub const __PTRDIFF_MAX__ = __helpers.promoteIntLiteral(c_long, 9223372036854775807, .decimal);
pub const __PTRDIFF_WIDTH__ = @as(c_int, 64);
pub const __INTPTR_MAX__ = __helpers.promoteIntLiteral(c_long, 9223372036854775807, .decimal);
pub const __INTPTR_WIDTH__ = @as(c_int, 64);
pub const __UINTPTR_MAX__ = __helpers.promoteIntLiteral(c_ulong, 18446744073709551615, .decimal);
pub const __UINTPTR_WIDTH__ = @as(c_int, 64);
pub const __SIG_ATOMIC_MAX__ = __helpers.promoteIntLiteral(c_int, 2147483647, .decimal);
pub const __SIG_ATOMIC_WIDTH__ = @as(c_int, 32);
pub const __BITINT_MAXWIDTH__ = __helpers.promoteIntLiteral(c_int, 65535, .decimal);
pub const __SIZEOF_FLOAT__ = @as(c_int, 4);
pub const __SIZEOF_DOUBLE__ = @as(c_int, 8);
pub const __SIZEOF_LONG_DOUBLE__ = @as(c_int, 10);
pub const __SIZEOF_SHORT__ = @as(c_int, 2);
pub const __SIZEOF_INT__ = @as(c_int, 4);
pub const __SIZEOF_LONG__ = @as(c_int, 8);
pub const __SIZEOF_LONG_LONG__ = @as(c_int, 8);
pub const __SIZEOF_POINTER__ = @as(c_int, 8);
pub const __SIZEOF_PTRDIFF_T__ = @as(c_int, 8);
pub const __SIZEOF_SIZE_T__ = @as(c_int, 8);
pub const __SIZEOF_WCHAR_T__ = @as(c_int, 4);
pub const __SIZEOF_WINT_T__ = @as(c_int, 4);
pub const __SIZEOF_INT128__ = @as(c_int, 16);
pub const __INTPTR_TYPE__ = c_long;
pub const __UINTPTR_TYPE__ = c_ulong;
pub const __INTMAX_TYPE__ = c_long;
pub const __INTMAX_C_SUFFIX__ = @compileError("unable to translate macro: undefined identifier `L`");
// <builtin>:162:9
pub const __INTMAX_C = __helpers.L_SUFFIX;
pub const __UINTMAX_TYPE__ = c_ulong;
pub const __UINTMAX_C_SUFFIX__ = @compileError("unable to translate macro: undefined identifier `UL`");
// <builtin>:165:9
pub const __UINTMAX_C = __helpers.UL_SUFFIX;
pub const __PTRDIFF_TYPE__ = c_long;
pub const __SIZE_TYPE__ = c_ulong;
pub const __WCHAR_TYPE__ = c_int;
pub const __WINT_TYPE__ = c_uint;
pub const __CHAR16_TYPE__ = c_ushort;
pub const __CHAR32_TYPE__ = c_uint;
pub const __INT8_TYPE__ = i8;
pub const __INT8_FMTd__ = "hhd";
pub const __INT8_FMTi__ = "hhi";
pub const __INT8_C_SUFFIX__ = "";
pub inline fn __INT8_C(c: anytype) @TypeOf(c) {
    _ = &c;
    return c;
}
pub const __INT16_TYPE__ = c_short;
pub const __INT16_FMTd__ = "hd";
pub const __INT16_FMTi__ = "hi";
pub const __INT16_C_SUFFIX__ = "";
pub inline fn __INT16_C(c: anytype) @TypeOf(c) {
    _ = &c;
    return c;
}
pub const __INT32_TYPE__ = c_int;
pub const __INT32_FMTd__ = "d";
pub const __INT32_FMTi__ = "i";
pub const __INT32_C_SUFFIX__ = "";
pub inline fn __INT32_C(c: anytype) @TypeOf(c) {
    _ = &c;
    return c;
}
pub const __INT64_TYPE__ = c_long;
pub const __INT64_FMTd__ = "ld";
pub const __INT64_FMTi__ = "li";
pub const __INT64_C_SUFFIX__ = @compileError("unable to translate macro: undefined identifier `L`");
// <builtin>:191:9
pub const __INT64_C = __helpers.L_SUFFIX;
pub const __UINT8_TYPE__ = u8;
pub const __UINT8_FMTo__ = "hho";
pub const __UINT8_FMTu__ = "hhu";
pub const __UINT8_FMTx__ = "hhx";
pub const __UINT8_FMTX__ = "hhX";
pub const __UINT8_C_SUFFIX__ = "";
pub inline fn __UINT8_C(c: anytype) @TypeOf(c) {
    _ = &c;
    return c;
}
pub const __UINT8_MAX__ = @as(c_int, 255);
pub const __INT8_MAX__ = @as(c_int, 127);
pub const __UINT16_TYPE__ = c_ushort;
pub const __UINT16_FMTo__ = "ho";
pub const __UINT16_FMTu__ = "hu";
pub const __UINT16_FMTx__ = "hx";
pub const __UINT16_FMTX__ = "hX";
pub const __UINT16_C_SUFFIX__ = "";
pub inline fn __UINT16_C(c: anytype) @TypeOf(c) {
    _ = &c;
    return c;
}
pub const __UINT16_MAX__ = __helpers.promoteIntLiteral(c_int, 65535, .decimal);
pub const __INT16_MAX__ = @as(c_int, 32767);
pub const __UINT32_TYPE__ = c_uint;
pub const __UINT32_FMTo__ = "o";
pub const __UINT32_FMTu__ = "u";
pub const __UINT32_FMTx__ = "x";
pub const __UINT32_FMTX__ = "X";
pub const __UINT32_C_SUFFIX__ = @compileError("unable to translate macro: undefined identifier `U`");
// <builtin>:216:9
pub const __UINT32_C = __helpers.U_SUFFIX;
pub const __UINT32_MAX__ = __helpers.promoteIntLiteral(c_uint, 4294967295, .decimal);
pub const __INT32_MAX__ = __helpers.promoteIntLiteral(c_int, 2147483647, .decimal);
pub const __UINT64_TYPE__ = c_ulong;
pub const __UINT64_FMTo__ = "lo";
pub const __UINT64_FMTu__ = "lu";
pub const __UINT64_FMTx__ = "lx";
pub const __UINT64_FMTX__ = "lX";
pub const __UINT64_C_SUFFIX__ = @compileError("unable to translate macro: undefined identifier `UL`");
// <builtin>:225:9
pub const __UINT64_C = __helpers.UL_SUFFIX;
pub const __UINT64_MAX__ = __helpers.promoteIntLiteral(c_ulong, 18446744073709551615, .decimal);
pub const __INT64_MAX__ = __helpers.promoteIntLiteral(c_long, 9223372036854775807, .decimal);
pub const __INT_LEAST8_TYPE__ = i8;
pub const __INT_LEAST8_MAX__ = @as(c_int, 127);
pub const __INT_LEAST8_WIDTH__ = @as(c_int, 8);
pub const INT_LEAST8_FMTd__ = "hhd";
pub const INT_LEAST8_FMTi__ = "hhi";
pub const __UINT_LEAST8_TYPE__ = u8;
pub const __UINT_LEAST8_MAX__ = @as(c_int, 255);
pub const UINT_LEAST8_FMTo__ = "hho";
pub const UINT_LEAST8_FMTu__ = "hhu";
pub const UINT_LEAST8_FMTx__ = "hhx";
pub const UINT_LEAST8_FMTX__ = "hhX";
pub const __INT_FAST8_TYPE__ = i8;
pub const __INT_FAST8_MAX__ = @as(c_int, 127);
pub const __INT_FAST8_WIDTH__ = @as(c_int, 8);
pub const INT_FAST8_FMTd__ = "hhd";
pub const INT_FAST8_FMTi__ = "hhi";
pub const __UINT_FAST8_TYPE__ = u8;
pub const __UINT_FAST8_MAX__ = @as(c_int, 255);
pub const UINT_FAST8_FMTo__ = "hho";
pub const UINT_FAST8_FMTu__ = "hhu";
pub const UINT_FAST8_FMTx__ = "hhx";
pub const UINT_FAST8_FMTX__ = "hhX";
pub const __INT_LEAST16_TYPE__ = c_short;
pub const __INT_LEAST16_MAX__ = @as(c_int, 32767);
pub const __INT_LEAST16_WIDTH__ = @as(c_int, 16);
pub const INT_LEAST16_FMTd__ = "hd";
pub const INT_LEAST16_FMTi__ = "hi";
pub const __UINT_LEAST16_TYPE__ = c_ushort;
pub const __UINT_LEAST16_MAX__ = __helpers.promoteIntLiteral(c_int, 65535, .decimal);
pub const UINT_LEAST16_FMTo__ = "ho";
pub const UINT_LEAST16_FMTu__ = "hu";
pub const UINT_LEAST16_FMTx__ = "hx";
pub const UINT_LEAST16_FMTX__ = "hX";
pub const __INT_FAST16_TYPE__ = c_short;
pub const __INT_FAST16_MAX__ = @as(c_int, 32767);
pub const __INT_FAST16_WIDTH__ = @as(c_int, 16);
pub const INT_FAST16_FMTd__ = "hd";
pub const INT_FAST16_FMTi__ = "hi";
pub const __UINT_FAST16_TYPE__ = c_ushort;
pub const __UINT_FAST16_MAX__ = __helpers.promoteIntLiteral(c_int, 65535, .decimal);
pub const UINT_FAST16_FMTo__ = "ho";
pub const UINT_FAST16_FMTu__ = "hu";
pub const UINT_FAST16_FMTx__ = "hx";
pub const UINT_FAST16_FMTX__ = "hX";
pub const __INT_LEAST32_TYPE__ = c_int;
pub const __INT_LEAST32_MAX__ = __helpers.promoteIntLiteral(c_int, 2147483647, .decimal);
pub const __INT_LEAST32_WIDTH__ = @as(c_int, 32);
pub const INT_LEAST32_FMTd__ = "d";
pub const INT_LEAST32_FMTi__ = "i";
pub const __UINT_LEAST32_TYPE__ = c_uint;
pub const __UINT_LEAST32_MAX__ = __helpers.promoteIntLiteral(c_uint, 4294967295, .decimal);
pub const UINT_LEAST32_FMTo__ = "o";
pub const UINT_LEAST32_FMTu__ = "u";
pub const UINT_LEAST32_FMTx__ = "x";
pub const UINT_LEAST32_FMTX__ = "X";
pub const __INT_FAST32_TYPE__ = c_int;
pub const __INT_FAST32_MAX__ = __helpers.promoteIntLiteral(c_int, 2147483647, .decimal);
pub const __INT_FAST32_WIDTH__ = @as(c_int, 32);
pub const INT_FAST32_FMTd__ = "d";
pub const INT_FAST32_FMTi__ = "i";
pub const __UINT_FAST32_TYPE__ = c_uint;
pub const __UINT_FAST32_MAX__ = __helpers.promoteIntLiteral(c_uint, 4294967295, .decimal);
pub const UINT_FAST32_FMTo__ = "o";
pub const UINT_FAST32_FMTu__ = "u";
pub const UINT_FAST32_FMTx__ = "x";
pub const UINT_FAST32_FMTX__ = "X";
pub const __INT_LEAST64_TYPE__ = c_long;
pub const __INT_LEAST64_MAX__ = __helpers.promoteIntLiteral(c_long, 9223372036854775807, .decimal);
pub const __INT_LEAST64_WIDTH__ = @as(c_int, 64);
pub const INT_LEAST64_FMTd__ = "ld";
pub const INT_LEAST64_FMTi__ = "li";
pub const __UINT_LEAST64_TYPE__ = c_ulong;
pub const __UINT_LEAST64_MAX__ = __helpers.promoteIntLiteral(c_ulong, 18446744073709551615, .decimal);
pub const UINT_LEAST64_FMTo__ = "lo";
pub const UINT_LEAST64_FMTu__ = "lu";
pub const UINT_LEAST64_FMTx__ = "lx";
pub const UINT_LEAST64_FMTX__ = "lX";
pub const __INT_FAST64_TYPE__ = c_long;
pub const __INT_FAST64_MAX__ = __helpers.promoteIntLiteral(c_long, 9223372036854775807, .decimal);
pub const __INT_FAST64_WIDTH__ = @as(c_int, 64);
pub const INT_FAST64_FMTd__ = "ld";
pub const INT_FAST64_FMTi__ = "li";
pub const __UINT_FAST64_TYPE__ = c_ulong;
pub const __UINT_FAST64_MAX__ = __helpers.promoteIntLiteral(c_ulong, 18446744073709551615, .decimal);
pub const UINT_FAST64_FMTo__ = "lo";
pub const UINT_FAST64_FMTu__ = "lu";
pub const UINT_FAST64_FMTx__ = "lx";
pub const UINT_FAST64_FMTX__ = "lX";
pub const __FLT16_DENORM_MIN__ = @as(f16, 5.9604644775390625e-8);
pub const __FLT16_HAS_DENORM__ = "";
pub const __FLT16_DIG__ = @as(c_int, 3);
pub const __FLT16_DECIMAL_DIG__ = @as(c_int, 5);
pub const __FLT16_EPSILON__ = @as(f16, 9.765625e-4);
pub const __FLT16_HAS_INFINITY__ = "";
pub const __FLT16_HAS_QUIET_NAN__ = "";
pub const __FLT16_MANT_DIG__ = @as(c_int, 11);
pub const __FLT16_MAX_10_EXP__ = @as(c_int, 4);
pub const __FLT16_MAX_EXP__ = @as(c_int, 16);
pub const __FLT16_MAX__ = @as(f16, 6.5504e+4);
pub const __FLT16_MIN_10_EXP__ = -@as(c_int, 4);
pub const __FLT16_MIN_EXP__ = -@as(c_int, 13);
pub const __FLT16_MIN__ = @as(f16, 6.103515625e-5);
pub const __FLT_DENORM_MIN__ = @as(f32, 1.40129846e-45);
pub const __FLT_HAS_DENORM__ = "";
pub const __FLT_DIG__ = @as(c_int, 6);
pub const __FLT_DECIMAL_DIG__ = @as(c_int, 9);
pub const __FLT_EPSILON__ = @as(f32, 1.19209290e-7);
pub const __FLT_HAS_INFINITY__ = "";
pub const __FLT_HAS_QUIET_NAN__ = "";
pub const __FLT_MANT_DIG__ = @as(c_int, 24);
pub const __FLT_MAX_10_EXP__ = @as(c_int, 38);
pub const __FLT_MAX_EXP__ = @as(c_int, 128);
pub const __FLT_MAX__ = @as(f32, 3.40282347e+38);
pub const __FLT_MIN_10_EXP__ = -@as(c_int, 37);
pub const __FLT_MIN_EXP__ = -@as(c_int, 125);
pub const __FLT_MIN__ = @as(f32, 1.17549435e-38);
pub const __DBL_DENORM_MIN__ = @as(f64, 4.9406564584124654e-324);
pub const __DBL_HAS_DENORM__ = "";
pub const __DBL_DIG__ = @as(c_int, 15);
pub const __DBL_DECIMAL_DIG__ = @as(c_int, 17);
pub const __DBL_EPSILON__ = @as(f64, 2.2204460492503131e-16);
pub const __DBL_HAS_INFINITY__ = "";
pub const __DBL_HAS_QUIET_NAN__ = "";
pub const __DBL_MANT_DIG__ = @as(c_int, 53);
pub const __DBL_MAX_10_EXP__ = @as(c_int, 308);
pub const __DBL_MAX_EXP__ = @as(c_int, 1024);
pub const __DBL_MAX__ = @as(f64, 1.7976931348623157e+308);
pub const __DBL_MIN_10_EXP__ = -@as(c_int, 307);
pub const __DBL_MIN_EXP__ = -@as(c_int, 1021);
pub const __DBL_MIN__ = @as(f64, 2.2250738585072014e-308);
pub const __LDBL_DENORM_MIN__ = @as(c_longdouble, 3.64519953188247460253e-4951);
pub const __LDBL_HAS_DENORM__ = "";
pub const __LDBL_DIG__ = @as(c_int, 18);
pub const __LDBL_DECIMAL_DIG__ = @as(c_int, 21);
pub const __LDBL_EPSILON__ = @as(c_longdouble, 1.08420217248550443401e-19);
pub const __LDBL_HAS_INFINITY__ = "";
pub const __LDBL_HAS_QUIET_NAN__ = "";
pub const __LDBL_MANT_DIG__ = @as(c_int, 64);
pub const __LDBL_MAX_10_EXP__ = @as(c_int, 4932);
pub const __LDBL_MAX_EXP__ = @as(c_int, 16384);
pub const __LDBL_MAX__ = @as(c_longdouble, 1.18973149535723176502e+4932);
pub const __LDBL_MIN_10_EXP__ = -@as(c_int, 4931);
pub const __LDBL_MIN_EXP__ = -@as(c_int, 16381);
pub const __LDBL_MIN__ = @as(c_longdouble, 3.36210314311209350626e-4932);
pub const __FLT_EVAL_METHOD__ = @as(c_int, 0);
pub const __FLT_RADIX__ = @as(c_int, 2);
pub const __DECIMAL_DIG__ = __LDBL_DECIMAL_DIG__;
pub const lua_h = "";
pub const __STDC_VERSION_STDARG_H__ = @as(c_int, 0);
pub const va_start = @compileError("unable to translate macro: undefined identifier `__builtin_va_start`");
// /usr/lib/zig/compiler/aro/include/stdarg.h:12:9
pub const va_end = @compileError("unable to translate macro: undefined identifier `__builtin_va_end`");
// /usr/lib/zig/compiler/aro/include/stdarg.h:14:9
pub const va_arg = @compileError("unable to translate macro: undefined identifier `__builtin_va_arg`");
// /usr/lib/zig/compiler/aro/include/stdarg.h:15:9
pub const __va_copy = @compileError("unable to translate macro: undefined identifier `__builtin_va_copy`");
// /usr/lib/zig/compiler/aro/include/stdarg.h:18:9
pub const va_copy = @compileError("unable to translate macro: undefined identifier `__builtin_va_copy`");
// /usr/lib/zig/compiler/aro/include/stdarg.h:22:9
pub const __GNUC_VA_LIST = @as(c_int, 1);
pub const __STDC_VERSION_STDDEF_H__ = @as(c_long, 202311);
pub const NULL = __helpers.cast(?*anyopaque, @as(c_int, 0));
pub const offsetof = @compileError("unable to translate macro: undefined identifier `__builtin_offsetof`");
// /usr/lib/zig/compiler/aro/include/stddef.h:18:9
pub const luaconf_h = "";
pub const WINVER = @as(c_int, 0x0501);
pub const LUA_MULTILIB = "lib";
pub const LUA_LMULTILIB = "lib";
pub const LUA_LROOT = "/usr/local";
pub const LUA_LUADIR = "/lua/5.1/";
pub const LUA_JROOT = LUA_LROOT;
pub const LUA_RLPATH = "";
pub const LUA_RCPATH = "";
pub const LUA_LJDIR = LUA_JROOT ++ "/share/luajit-2.1";
pub const LUA_JPATH = ";" ++ LUA_LJDIR ++ "/?.lua";
pub const LUA_LLDIR = LUA_LROOT ++ "/share" ++ LUA_LUADIR;
pub const LUA_LCDIR = LUA_LROOT ++ "/" ++ LUA_LMULTILIB ++ LUA_LUADIR;
pub const LUA_LLPATH = ";" ++ LUA_LLDIR ++ "?.lua;" ++ LUA_LLDIR ++ "?/init.lua";
pub const LUA_LCPATH1 = ";" ++ LUA_LCDIR ++ "?.so";
pub const LUA_LCPATH2 = ";" ++ LUA_LCDIR ++ "loadall.so";
pub const LUA_PATH_DEFAULT = "./?.lua" ++ LUA_JPATH ++ LUA_LLPATH;
pub const LUA_CPATH_DEFAULT = "./?.so" ++ LUA_LCPATH1 ++ LUA_LCPATH2;
pub const LUA_PATH = "LUA_PATH";
pub const LUA_CPATH = "LUA_CPATH";
pub const LUA_INIT = "LUA_INIT";
pub const LUA_DIRSEP = "/";
pub const LUA_PATHSEP = ";";
pub const LUA_PATH_MARK = "?";
pub const LUA_EXECDIR = "!";
pub const LUA_IGMARK = "-";
pub const LUA_PATH_CONFIG = LUA_DIRSEP ++ "\n" ++ LUA_PATHSEP ++ "\n" ++ LUA_PATH_MARK ++ "\n" ++ LUA_EXECDIR ++ "\n" ++ LUA_IGMARK ++ "\n";
pub inline fn LUA_QL(x: anytype) @TypeOf("'" ++ x ++ "'") {
    _ = &x;
    return "'" ++ x ++ "'";
}
pub const LUA_QS = LUA_QL("%s");
pub const LUAI_MAXSTACK = __helpers.promoteIntLiteral(c_int, 65500, .decimal);
pub const LUAI_MAXCSTACK = @as(c_int, 8000);
pub const LUAI_GCPAUSE = @as(c_int, 200);
pub const LUAI_GCMUL = @as(c_int, 200);
pub const LUA_MAXCAPTURES = @as(c_int, 32);
pub const LUA_INTEGER = ptrdiff_t;
pub const LUA_IDSIZE = @as(c_int, 60);
pub const LUAL_BUFFERSIZE = if (__helpers.cast(bool, BUFSIZ > @as(c_int, 16384))) @as(c_int, 8192) else BUFSIZ;
pub const LUA_NUMBER_DOUBLE = "";
pub const LUA_NUMBER = f64;
pub const LUAI_UACNUMBER = f64;
pub const LUA_NUMBER_SCAN = "%lf";
pub const LUA_NUMBER_FMT = "%.14g";
pub inline fn lua_number2str(s: anytype, n: anytype) @TypeOf(sprintf(s, LUA_NUMBER_FMT, n)) {
    _ = &s;
    _ = &n;
    return sprintf(s, LUA_NUMBER_FMT, n);
}
pub const LUAI_MAXNUMBER2STR = @as(c_int, 32);
pub const LUA_INTFRMLEN = "l";
pub const LUA_INTFRM_T = c_long;
pub const LUA_API = @compileError("unable to translate macro: undefined identifier `visibility`");
// deps/LuaJIT/src/luaconf.h:136:9
pub const LUALIB_API = LUA_API;
pub const luai_apicheck = @compileError("unable to translate C expr: unexpected token '{'");
// deps/LuaJIT/src/luaconf.h:153:9
pub const LUA_VERSION = "Lua 5.1";
pub const LUA_RELEASE = "Lua 5.1.4";
pub const LUA_VERSION_NUM = @as(c_int, 501);
pub const LUA_COPYRIGHT = "Copyright (C) 1994-2008 Lua.org, PUC-Rio";
pub const LUA_AUTHORS = "R. Ierusalimschy, L. H. de Figueiredo & W. Celes";
pub const LUA_SIGNATURE = "\x1bLua";
pub const LUA_MULTRET = -@as(c_int, 1);
pub const LUA_REGISTRYINDEX = -@as(c_int, 10000);
pub const LUA_ENVIRONINDEX = -@as(c_int, 10001);
pub const LUA_GLOBALSINDEX = -@as(c_int, 10002);
pub inline fn lua_upvalueindex(i: anytype) @TypeOf(LUA_GLOBALSINDEX - i) {
    _ = &i;
    return LUA_GLOBALSINDEX - i;
}
pub const LUA_OK = @as(c_int, 0);
pub const LUA_YIELD = @as(c_int, 1);
pub const LUA_ERRRUN = @as(c_int, 2);
pub const LUA_ERRSYNTAX = @as(c_int, 3);
pub const LUA_ERRMEM = @as(c_int, 4);
pub const LUA_ERRERR = @as(c_int, 5);
pub const LUA_TNONE = -@as(c_int, 1);
pub const LUA_TNIL = @as(c_int, 0);
pub const LUA_TBOOLEAN = @as(c_int, 1);
pub const LUA_TLIGHTUSERDATA = @as(c_int, 2);
pub const LUA_TNUMBER = @as(c_int, 3);
pub const LUA_TSTRING = @as(c_int, 4);
pub const LUA_TTABLE = @as(c_int, 5);
pub const LUA_TFUNCTION = @as(c_int, 6);
pub const LUA_TUSERDATA = @as(c_int, 7);
pub const LUA_TTHREAD = @as(c_int, 8);
pub const LUA_MINSTACK = @as(c_int, 20);
pub const LUA_GCSTOP = @as(c_int, 0);
pub const LUA_GCRESTART = @as(c_int, 1);
pub const LUA_GCCOLLECT = @as(c_int, 2);
pub const LUA_GCCOUNT = @as(c_int, 3);
pub const LUA_GCCOUNTB = @as(c_int, 4);
pub const LUA_GCSTEP = @as(c_int, 5);
pub const LUA_GCSETPAUSE = @as(c_int, 6);
pub const LUA_GCSETSTEPMUL = @as(c_int, 7);
pub const LUA_GCISRUNNING = @as(c_int, 9);
pub inline fn lua_pop(L: anytype, n: anytype) @TypeOf(lua_settop(L, -n - @as(c_int, 1))) {
    _ = &L;
    _ = &n;
    return lua_settop(L, -n - @as(c_int, 1));
}
pub inline fn lua_newtable(L: anytype) @TypeOf(lua_createtable(L, @as(c_int, 0), @as(c_int, 0))) {
    _ = &L;
    return lua_createtable(L, @as(c_int, 0), @as(c_int, 0));
}
pub inline fn lua_register(L: anytype, n: anytype, f: anytype) @TypeOf(lua_setglobal(L, n)) {
    _ = &L;
    _ = &n;
    _ = &f;
    return blk_1: {
        _ = lua_pushcfunction(L, f);
        break :blk_1 lua_setglobal(L, n);
    };
}
pub inline fn lua_pushcfunction(L: anytype, f: anytype) @TypeOf(lua_pushcclosure(L, f, @as(c_int, 0))) {
    _ = &L;
    _ = &f;
    return lua_pushcclosure(L, f, @as(c_int, 0));
}
pub inline fn lua_strlen(L: anytype, i: anytype) @TypeOf(lua_objlen(L, i)) {
    _ = &L;
    _ = &i;
    return lua_objlen(L, i);
}
pub inline fn lua_isfunction(L: anytype, n: anytype) @TypeOf(lua_type(L, n) == LUA_TFUNCTION) {
    _ = &L;
    _ = &n;
    return lua_type(L, n) == LUA_TFUNCTION;
}
pub inline fn lua_istable(L: anytype, n: anytype) @TypeOf(lua_type(L, n) == LUA_TTABLE) {
    _ = &L;
    _ = &n;
    return lua_type(L, n) == LUA_TTABLE;
}
pub inline fn lua_islightuserdata(L: anytype, n: anytype) @TypeOf(lua_type(L, n) == LUA_TLIGHTUSERDATA) {
    _ = &L;
    _ = &n;
    return lua_type(L, n) == LUA_TLIGHTUSERDATA;
}
pub inline fn lua_isnil(L: anytype, n: anytype) @TypeOf(lua_type(L, n) == LUA_TNIL) {
    _ = &L;
    _ = &n;
    return lua_type(L, n) == LUA_TNIL;
}
pub inline fn lua_isboolean(L: anytype, n: anytype) @TypeOf(lua_type(L, n) == LUA_TBOOLEAN) {
    _ = &L;
    _ = &n;
    return lua_type(L, n) == LUA_TBOOLEAN;
}
pub inline fn lua_isthread(L: anytype, n: anytype) @TypeOf(lua_type(L, n) == LUA_TTHREAD) {
    _ = &L;
    _ = &n;
    return lua_type(L, n) == LUA_TTHREAD;
}
pub inline fn lua_isnone(L: anytype, n: anytype) @TypeOf(lua_type(L, n) == LUA_TNONE) {
    _ = &L;
    _ = &n;
    return lua_type(L, n) == LUA_TNONE;
}
pub inline fn lua_isnoneornil(L: anytype, n: anytype) @TypeOf(lua_type(L, n) <= @as(c_int, 0)) {
    _ = &L;
    _ = &n;
    return lua_type(L, n) <= @as(c_int, 0);
}
pub inline fn lua_pushliteral(L: anytype, s: anytype) @TypeOf(lua_pushlstring(L, "" ++ s, __helpers.div(__helpers.sizeof(s), __helpers.sizeof(u8)) - @as(c_int, 1))) {
    _ = &L;
    _ = &s;
    return lua_pushlstring(L, "" ++ s, __helpers.div(__helpers.sizeof(s), __helpers.sizeof(u8)) - @as(c_int, 1));
}
pub inline fn lua_setglobal(L: anytype, s: anytype) @TypeOf(lua_setfield(L, LUA_GLOBALSINDEX, s)) {
    _ = &L;
    _ = &s;
    return lua_setfield(L, LUA_GLOBALSINDEX, s);
}
pub inline fn lua_getglobal(L: anytype, s: anytype) @TypeOf(lua_getfield(L, LUA_GLOBALSINDEX, s)) {
    _ = &L;
    _ = &s;
    return lua_getfield(L, LUA_GLOBALSINDEX, s);
}
pub inline fn lua_tostring(L: anytype, i: anytype) @TypeOf(lua_tolstring(L, i, NULL)) {
    _ = &L;
    _ = &i;
    return lua_tolstring(L, i, NULL);
}
pub inline fn lua_open() @TypeOf(luaL_newstate()) {
    return luaL_newstate();
}
pub inline fn lua_getregistry(L: anytype) @TypeOf(lua_pushvalue(L, LUA_REGISTRYINDEX)) {
    _ = &L;
    return lua_pushvalue(L, LUA_REGISTRYINDEX);
}
pub inline fn lua_getgccount(L: anytype) @TypeOf(lua_gc(L, LUA_GCCOUNT, @as(c_int, 0))) {
    _ = &L;
    return lua_gc(L, LUA_GCCOUNT, @as(c_int, 0));
}
pub const lua_Chunkreader = lua_Reader;
pub const lua_Chunkwriter = lua_Writer;
pub const LUA_HOOKCALL = @as(c_int, 0);
pub const LUA_HOOKRET = @as(c_int, 1);
pub const LUA_HOOKLINE = @as(c_int, 2);
pub const LUA_HOOKCOUNT = @as(c_int, 3);
pub const LUA_HOOKTAILRET = @as(c_int, 4);
pub const LUA_MASKCALL = @as(c_int, 1) << LUA_HOOKCALL;
pub const LUA_MASKRET = @as(c_int, 1) << LUA_HOOKRET;
pub const LUA_MASKLINE = @as(c_int, 1) << LUA_HOOKLINE;
pub const LUA_MASKCOUNT = @as(c_int, 1) << LUA_HOOKCOUNT;
pub const lauxlib_h = "";
pub const _STDIO_H_ = "";
pub const __BIONIC__ = @as(c_int, 1);
pub const __BEGIN_DECLS = "";
pub const __END_DECLS = "";
pub const __strong_alias = @compileError("unable to translate C expr: unexpected token '__asm__'");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:53:9
pub inline fn __BIONIC_CAST(_k: anytype, _t: anytype, _v: anytype) @TypeOf(_t(_v)) {
    _ = &_k;
    _ = &_t;
    _ = &_v;
    return _t(_v);
}
pub inline fn __BIONIC_ALIGN(__value: anytype, __alignment: anytype) @TypeOf(((__value + __alignment) - @as(c_int, 1)) & ~(__alignment - @as(c_int, 1))) {
    _ = &__value;
    _ = &__alignment;
    return ((__value + __alignment) - @as(c_int, 1)) & ~(__alignment - @as(c_int, 1));
}
pub const __BIONIC_COMPLICATED_NULLNESS = @compileError("unable to translate C expr: unexpected token '_Null_unspecified'");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:71:9
pub inline fn __P(protos: anytype) @TypeOf(protos) {
    _ = &protos;
    return protos;
}
pub const __CONCAT1 = @compileError("unable to translate C expr: unexpected token '##'");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:83:9
pub inline fn __CONCAT(x: anytype, y: anytype) @TypeOf(__CONCAT1(x, y)) {
    _ = &x;
    _ = &y;
    return __CONCAT1(x, y);
}
pub inline fn ___CONCAT(x: anytype, y: anytype) @TypeOf(__CONCAT(x, y)) {
    _ = &x;
    _ = &y;
    return __CONCAT(x, y);
}
pub const __STRING = @compileError("unable to translate C expr: unexpected token ''");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:87:9
pub inline fn ___STRING(x: anytype) @TypeOf(__STRING(x)) {
    _ = &x;
    return __STRING(x);
}
pub const __inline = @compileError("unable to translate C expr: unexpected token '__inline__'");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:95:9
pub const __always_inline = @compileError("unable to translate macro: undefined identifier `__always_inline__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:97:9
pub const __attribute_const__ = @compileError("unable to translate C expr: unexpected token '__attribute__'");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:98:9
pub const __attribute_pure__ = @compileError("unable to translate macro: undefined identifier `__pure__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:99:9
pub const __dead = @compileError("unable to translate macro: undefined identifier `__noreturn__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:100:9
pub const __noreturn = @compileError("unable to translate macro: undefined identifier `__noreturn__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:101:9
pub const __mallocfunc = @compileError("unable to translate macro: undefined identifier `__malloc__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:102:9
pub const __packed = @compileError("unable to translate macro: undefined identifier `__packed__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:103:9
pub const __returns_twice = @compileError("unable to translate macro: undefined identifier `__returns_twice__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:104:9
pub const __unused = @compileError("unable to translate macro: undefined identifier `__unused__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:105:9
pub const __used = @compileError("unable to translate macro: undefined identifier `__used__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:106:9
pub const __printflike = @compileError("unable to translate macro: undefined identifier `__format__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:108:9
pub const __scanflike = @compileError("unable to translate macro: undefined identifier `__format__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:109:9
pub const __strftimelike = @compileError("unable to translate macro: undefined identifier `__format__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:110:9
pub inline fn __predict_true(exp: anytype) @TypeOf(__builtin.expect(exp != @as(c_int, 0), @as(c_int, 1))) {
    _ = &exp;
    return __builtin.expect(exp != @as(c_int, 0), @as(c_int, 1));
}
pub inline fn __predict_false(exp: anytype) @TypeOf(__builtin.expect(exp != @as(c_int, 0), @as(c_int, 0))) {
    _ = &exp;
    return __builtin.expect(exp != @as(c_int, 0), @as(c_int, 0));
}
pub const __nodiscard = @compileError("unable to translate macro: undefined identifier `__warn_unused_result__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:143:9
pub const __wur = __nodiscard;
pub const __errorattr = @compileError("unable to translate macro: undefined identifier `__unavailable__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:146:9
pub const __warnattr = @compileError("unable to translate macro: undefined identifier `__deprecated__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:147:9
pub const __warnattr_real = @compileError("unable to translate macro: undefined identifier `__deprecated__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:148:9
pub const __enable_if = @compileError("unable to translate macro: undefined identifier `__enable_if__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:149:9
pub const __clang_error_if = @compileError("unable to translate macro: undefined identifier `__diagnose_if__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:150:9
pub const __clang_warning_if = @compileError("unable to translate macro: undefined identifier `__diagnose_if__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:151:9
pub inline fn __warnattr_strict(msg: anytype) void {
    _ = &msg;
    return;
}
pub inline fn __IDSTRING(_prefix: anytype, _s: anytype) void {
    _ = &_prefix;
    _ = &_s;
    return;
}
pub inline fn __COPYRIGHT(_s: anytype) void {
    _ = &_s;
    return;
}
pub inline fn __FBSDID(_s: anytype) void {
    _ = &_s;
    return;
}
pub inline fn __RCSID(_s: anytype) void {
    _ = &_s;
    return;
}
pub inline fn __SCCSID(_s: anytype) void {
    _ = &_s;
    return;
}
pub inline fn __RENAME_IF_FILE_OFFSET64(func: anytype) void {
    _ = &func;
    return;
}
pub const __WORDSIZE = @as(c_int, 64);
pub const __BIONIC_FORTIFY_UNKNOWN_SIZE = __helpers.cast(usize, -@as(c_int, 1));
pub const __bos_level = @as(c_int, 0);
pub inline fn __bosn(s: anytype, n: anytype) @TypeOf(__builtin.object_size(s, n)) {
    _ = &s;
    _ = &n;
    return __builtin.object_size(s, n);
}
pub inline fn __bos(s: anytype) @TypeOf(__bosn(s, __bos_level)) {
    _ = &s;
    return __bosn(s, __bos_level);
}
pub inline fn __pass_object_size_n(n: anytype) void {
    _ = &n;
    return;
}
pub const __pass_object_size = __pass_object_size_n(__bos_level);
pub const __pass_object_size0 = __pass_object_size_n(@as(c_int, 0));
pub inline fn __bos_unevaluated_lt(bos_val: anytype, val: anytype) @TypeOf((bos_val != __BIONIC_FORTIFY_UNKNOWN_SIZE) and (bos_val < val)) {
    _ = &bos_val;
    _ = &val;
    return (bos_val != __BIONIC_FORTIFY_UNKNOWN_SIZE) and (bos_val < val);
}
pub inline fn __bos_unevaluated_le(bos_val: anytype, val: anytype) @TypeOf((bos_val != __BIONIC_FORTIFY_UNKNOWN_SIZE) and (bos_val <= val)) {
    _ = &bos_val;
    _ = &val;
    return (bos_val != __BIONIC_FORTIFY_UNKNOWN_SIZE) and (bos_val <= val);
}
pub inline fn __bos_dynamic_check_impl_and(bos_val: anytype, op: anytype, index: anytype, cond: anytype) @TypeOf((bos_val == __BIONIC_FORTIFY_UNKNOWN_SIZE) or (((__builtin.constant_p(index) != 0) and ((bos_val ++ op ++ index) != 0)) and (cond != 0))) {
    _ = &bos_val;
    _ = &op;
    _ = &index;
    _ = &cond;
    return (bos_val == __BIONIC_FORTIFY_UNKNOWN_SIZE) or (((__builtin.constant_p(index) != 0) and ((bos_val ++ op ++ index) != 0)) and (cond != 0));
}
pub inline fn __bos_dynamic_check_impl(bos_val: anytype, op: anytype, index: anytype) @TypeOf(__bos_dynamic_check_impl_and(bos_val, op, index, @as(c_int, 1))) {
    _ = &bos_val;
    _ = &op;
    _ = &index;
    return __bos_dynamic_check_impl_and(bos_val, op, index, @as(c_int, 1));
}
pub const __bos_trivially_ge = @compileError("unable to translate C expr: unexpected token '>='");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:300:9
pub const __bos_trivially_gt = @compileError("unable to translate C expr: unexpected token '>'");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:301:9
pub const __overloadable = @compileError("unable to translate macro: undefined identifier `__overloadable__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:307:9
pub const __diagnose_as_builtin = @compileError("unable to translate macro: undefined identifier `__diagnose_as_builtin__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:309:9
pub const __LIBC_HIDDEN__ = @compileError("unable to translate macro: undefined identifier `__visibility__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:312:9
pub const __LIBC32_LEGACY_PUBLIC__ = @compileError("unable to translate macro: undefined identifier `__visibility__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:319:9
pub const __RENAME = @compileError("unable to translate C expr: unexpected token '__asm__'");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/sys/cdefs.h:325:9
pub inline fn __unsafe_check_mul_overflow(x: anytype, y: anytype) @TypeOf((__SIZE_TYPE__ - __helpers.div(@as(c_int, 1), x)) < y) {
    _ = &x;
    _ = &y;
    return (__SIZE_TYPE__ - __helpers.div(@as(c_int, 1), x)) < y;
}
pub const __BIONIC_AVAILABILITY = @compileError("unable to translate macro: undefined identifier `__availability__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/android/versioning.h:47:9
pub const __BIONIC_AVAILABILITY_GUARD = @compileError("unable to translate macro: undefined identifier `__ANDROID_MIN_SDK_VERSION__`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/android/versioning.h:58:9
pub const __INTRODUCED_IN = @compileError("unable to translate macro: undefined identifier `introduced`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/android/versioning.h:64:9
pub const __DEPRECATED_IN = @compileError("unable to translate macro: undefined identifier `deprecated`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/android/versioning.h:67:9
pub const __REMOVED_IN = @compileError("unable to translate macro: undefined identifier `obsoleted`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/android/versioning.h:68:9
pub inline fn __INTRODUCED_IN_32(api_level: anytype) void {
    _ = &api_level;
    return;
}
pub const __INTRODUCED_IN_64 = @compileError("unable to translate macro: undefined identifier `introduced`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/android/versioning.h:81:9
pub const __ANDROID_API_FUTURE__ = @as(c_int, 10000);
pub const __ANDROID_API__ = __ANDROID_API_FUTURE__;
pub const __ANDROID_API_G__ = @as(c_int, 9);
pub const __ANDROID_API_I__ = @as(c_int, 14);
pub const __ANDROID_API_J__ = @as(c_int, 16);
pub const __ANDROID_API_J_MR1__ = @as(c_int, 17);
pub const __ANDROID_API_J_MR2__ = @as(c_int, 18);
pub const __ANDROID_API_K__ = @as(c_int, 19);
pub const __ANDROID_API_L__ = @as(c_int, 21);
pub const __ANDROID_API_L_MR1__ = @as(c_int, 22);
pub const __ANDROID_API_M__ = @as(c_int, 23);
pub const __ANDROID_API_N__ = @as(c_int, 24);
pub const __ANDROID_API_N_MR1__ = @as(c_int, 25);
pub const __ANDROID_API_O__ = @as(c_int, 26);
pub const __ANDROID_API_O_MR1__ = @as(c_int, 27);
pub const __ANDROID_API_P__ = @as(c_int, 28);
pub const __ANDROID_API_Q__ = @as(c_int, 29);
pub const __ANDROID_API_R__ = @as(c_int, 30);
pub const __ANDROID_API_S__ = @as(c_int, 31);
pub const __ANDROID_API_T__ = @as(c_int, 33);
pub const __ANDROID_API_U__ = @as(c_int, 34);
pub const __ANDROID_API_V__ = @as(c_int, 35);
pub const __ANDROID_NDK__ = @as(c_int, 1);
pub const __NDK_MAJOR__ = @as(c_int, 28);
pub const __NDK_MINOR__ = @as(c_int, 2);
pub const __NDK_BETA__ = @as(c_int, 0);
pub const __NDK_BUILD__ = __helpers.promoteIntLiteral(c_int, 13676358, .decimal);
pub const __NDK_CANARY__ = @as(c_int, 0);
pub const _SYS_TYPES_H_ = "";
pub const _STDINT_H = "";
pub const WCHAR_MAX = __WCHAR_MAX__;
pub const WCHAR_MIN = -WCHAR_MAX - @as(c_int, 1);
pub const __BIT_TYPES_DEFINED__ = "";
pub inline fn INT8_C(c: anytype) @TypeOf(c) {
    _ = &c;
    return c;
}
pub inline fn INT_LEAST8_C(c: anytype) @TypeOf(INT8_C(c)) {
    _ = &c;
    return INT8_C(c);
}
pub inline fn INT_FAST8_C(c: anytype) @TypeOf(INT8_C(c)) {
    _ = &c;
    return INT8_C(c);
}
pub inline fn UINT8_C(c: anytype) @TypeOf(c) {
    _ = &c;
    return c;
}
pub inline fn UINT_LEAST8_C(c: anytype) @TypeOf(UINT8_C(c)) {
    _ = &c;
    return UINT8_C(c);
}
pub inline fn UINT_FAST8_C(c: anytype) @TypeOf(UINT8_C(c)) {
    _ = &c;
    return UINT8_C(c);
}
pub inline fn INT16_C(c: anytype) @TypeOf(c) {
    _ = &c;
    return c;
}
pub inline fn INT_LEAST16_C(c: anytype) @TypeOf(INT16_C(c)) {
    _ = &c;
    return INT16_C(c);
}
pub inline fn INT_FAST16_C(c: anytype) @TypeOf(INT32_C(c)) {
    _ = &c;
    return INT32_C(c);
}
pub inline fn UINT16_C(c: anytype) @TypeOf(c) {
    _ = &c;
    return c;
}
pub inline fn UINT_LEAST16_C(c: anytype) @TypeOf(UINT16_C(c)) {
    _ = &c;
    return UINT16_C(c);
}
pub inline fn UINT_FAST16_C(c: anytype) @TypeOf(UINT32_C(c)) {
    _ = &c;
    return UINT32_C(c);
}
pub inline fn INT32_C(c: anytype) @TypeOf(c) {
    _ = &c;
    return c;
}
pub inline fn INT_LEAST32_C(c: anytype) @TypeOf(INT32_C(c)) {
    _ = &c;
    return INT32_C(c);
}
pub inline fn INT_FAST32_C(c: anytype) @TypeOf(INT32_C(c)) {
    _ = &c;
    return INT32_C(c);
}
pub const UINT32_C = __helpers.U_SUFFIX;
pub inline fn UINT_LEAST32_C(c: anytype) @TypeOf(UINT32_C(c)) {
    _ = &c;
    return UINT32_C(c);
}
pub inline fn UINT_FAST32_C(c: anytype) @TypeOf(UINT32_C(c)) {
    _ = &c;
    return UINT32_C(c);
}
pub inline fn INT_LEAST64_C(c: anytype) @TypeOf(INT64_C(c)) {
    _ = &c;
    return INT64_C(c);
}
pub inline fn INT_FAST64_C(c: anytype) @TypeOf(INT64_C(c)) {
    _ = &c;
    return INT64_C(c);
}
pub inline fn UINT_LEAST64_C(c: anytype) @TypeOf(UINT64_C(c)) {
    _ = &c;
    return UINT64_C(c);
}
pub inline fn UINT_FAST64_C(c: anytype) @TypeOf(UINT64_C(c)) {
    _ = &c;
    return UINT64_C(c);
}
pub inline fn INTMAX_C(c: anytype) @TypeOf(INT64_C(c)) {
    _ = &c;
    return INT64_C(c);
}
pub inline fn UINTMAX_C(c: anytype) @TypeOf(UINT64_C(c)) {
    _ = &c;
    return UINT64_C(c);
}
pub const INT64_C = __helpers.L_SUFFIX;
pub const UINT64_C = __helpers.UL_SUFFIX;
pub inline fn INTPTR_C(c: anytype) @TypeOf(INT64_C(c)) {
    _ = &c;
    return INT64_C(c);
}
pub inline fn UINTPTR_C(c: anytype) @TypeOf(UINT64_C(c)) {
    _ = &c;
    return UINT64_C(c);
}
pub inline fn PTRDIFF_C(c: anytype) @TypeOf(INT64_C(c)) {
    _ = &c;
    return INT64_C(c);
}
pub const INT8_MIN = -@as(c_int, 128);
pub const INT8_MAX = @as(c_int, 127);
pub const INT_LEAST8_MIN = INT8_MIN;
pub const INT_LEAST8_MAX = INT8_MAX;
pub const INT_FAST8_MIN = INT8_MIN;
pub const INT_FAST8_MAX = INT8_MAX;
pub const UINT8_MAX = @as(c_int, 255);
pub const UINT_LEAST8_MAX = UINT8_MAX;
pub const UINT_FAST8_MAX = UINT8_MAX;
pub const INT16_MIN = -__helpers.promoteIntLiteral(c_int, 32768, .decimal);
pub const INT16_MAX = @as(c_int, 32767);
pub const INT_LEAST16_MIN = INT16_MIN;
pub const INT_LEAST16_MAX = INT16_MAX;
pub const INT_FAST16_MIN = INT32_MIN;
pub const INT_FAST16_MAX = INT32_MAX;
pub const UINT16_MAX = __helpers.promoteIntLiteral(c_int, 65535, .decimal);
pub const UINT_LEAST16_MAX = UINT16_MAX;
pub const UINT_FAST16_MAX = UINT32_MAX;
pub const INT32_MIN = -__helpers.promoteIntLiteral(c_int, 2147483647, .decimal) - @as(c_int, 1);
pub const INT32_MAX = __helpers.promoteIntLiteral(c_int, 2147483647, .decimal);
pub const INT_LEAST32_MIN = INT32_MIN;
pub const INT_LEAST32_MAX = INT32_MAX;
pub const INT_FAST32_MIN = INT32_MIN;
pub const INT_FAST32_MAX = INT32_MAX;
pub const UINT32_MAX = __helpers.promoteIntLiteral(c_uint, 4294967295, .decimal);
pub const UINT_LEAST32_MAX = UINT32_MAX;
pub const UINT_FAST32_MAX = UINT32_MAX;
pub const INT64_MIN = INT64_C(-__helpers.promoteIntLiteral(c_int, 9223372036854775807, .decimal)) - @as(c_int, 1);
pub const INT64_MAX = INT64_C(__helpers.promoteIntLiteral(c_int, 9223372036854775807, .decimal));
pub const INT_LEAST64_MIN = INT64_MIN;
pub const INT_LEAST64_MAX = INT64_MAX;
pub const INT_FAST64_MIN = INT64_MIN;
pub const INT_FAST64_MAX = INT64_MAX;
pub const UINT64_MAX = UINT64_C(__helpers.promoteIntLiteral(c_int, 18446744073709551615, .decimal));
pub const UINT_LEAST64_MAX = UINT64_MAX;
pub const UINT_FAST64_MAX = UINT64_MAX;
pub const INTMAX_MIN = INT64_MIN;
pub const INTMAX_MAX = INT64_MAX;
pub const UINTMAX_MAX = UINT64_MAX;
pub const SIG_ATOMIC_MAX = INT32_MAX;
pub const SIG_ATOMIC_MIN = INT32_MIN;
pub const WINT_MAX = UINT32_MAX;
pub const WINT_MIN = @as(c_int, 0);
pub const INTPTR_MIN = INT64_MIN;
pub const INTPTR_MAX = INT64_MAX;
pub const UINTPTR_MAX = UINT64_MAX;
pub const PTRDIFF_MIN = INT64_MIN;
pub const PTRDIFF_MAX = INT64_MAX;
pub const SIZE_MAX = UINT64_MAX;
pub const _UAPI_LINUX_TYPES_H = "";
pub const _UAPI_ASM_GENERIC_TYPES_H = "";
pub const _UAPI_ASM_GENERIC_INT_LL64_H = "";
pub const __ASM_X86_BITSPERLONG_H = "";
pub const __BITS_PER_LONG = @as(c_int, 64);
pub const _UAPI__ASM_GENERIC_BITS_PER_LONG = "";
pub const __BITS_PER_LONG_LONG = @as(c_int, 64);
pub const _LINUX_POSIX_TYPES_H = "";
pub const _UAPI_LINUX_STDDEF_H = "";
pub const __force = "";
pub const __user = "";
pub const __struct_group = @compileError("unable to translate macro: untranslatable usage of arg `TAG`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/linux/stddef.h:13:9
pub const __DECLARE_FLEX_ARRAY = @compileError("unable to translate macro: undefined identifier `__empty_`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/linux/stddef.h:17:9
pub inline fn __counted_by(m: anytype) void {
    _ = &m;
    return;
}
pub inline fn __counted_by_le(m: anytype) void {
    _ = &m;
    return;
}
pub inline fn __counted_by_be(m: anytype) void {
    _ = &m;
    return;
}
pub const __FD_SETSIZE = @as(c_int, 1024);
pub const _ASM_X86_POSIX_TYPES_64_H = "";
pub const __ASM_GENERIC_POSIX_TYPES_H = "";
pub const __bitwise = "";
pub const __bitwise__ = "";
pub const __aligned_u64 = @compileError("unable to translate macro: undefined identifier `aligned`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/linux/types.h:26:9
pub const __aligned_be64 = @compileError("unable to translate macro: undefined identifier `aligned`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/linux/types.h:27:9
pub const __aligned_le64 = @compileError("unable to translate macro: undefined identifier `aligned`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/linux/types.h:28:9
pub const _SSIZE_T_DEFINED_ = "";
pub const SEEK_SET = @as(c_int, 0);
pub const SEEK_CUR = @as(c_int, 1);
pub const SEEK_END = @as(c_int, 2);
pub const _IOFBF = @as(c_int, 0);
pub const _IOLBF = @as(c_int, 1);
pub const _IONBF = @as(c_int, 2);
pub const BUFSIZ = @as(c_int, 1024);
pub const EOF = -@as(c_int, 1);
pub const FOPEN_MAX = @as(c_int, 20);
pub const FILENAME_MAX = @as(c_int, 4096);
pub const L_tmpnam = @as(c_int, 4096);
pub const TMP_MAX = __helpers.promoteIntLiteral(c_int, 308915776, .decimal);
pub const P_tmpdir = "/tmp/";
pub const L_ctermid = @as(c_int, 1024);
pub const fropen = @compileError("unable to translate macro: undefined identifier `funopen`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/stdio.h:337:9
pub const fwopen = @compileError("unable to translate macro: undefined identifier `funopen`");
// /home/kulipai/Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/stdio.h:338:9
pub const LUA_ERRFILE = LUA_ERRERR + @as(c_int, 1);
pub const LUA_NOREF = -@as(c_int, 2);
pub const LUA_REFNIL = -@as(c_int, 1);
pub inline fn luaL_argcheck(L: anytype, cond: anytype, numarg: anytype, extramsg: anytype) anyopaque {
    _ = &L;
    _ = &cond;
    _ = &numarg;
    _ = &extramsg;
    return __helpers.cast(anyopaque, (cond != 0) or (luaL_argerror(L, numarg, extramsg) != 0));
}
pub inline fn luaL_checkstring(L: anytype, n: anytype) @TypeOf(luaL_checklstring(L, n, NULL)) {
    _ = &L;
    _ = &n;
    return luaL_checklstring(L, n, NULL);
}
pub inline fn luaL_optstring(L: anytype, n: anytype, d: anytype) @TypeOf(luaL_optlstring(L, n, d, NULL)) {
    _ = &L;
    _ = &n;
    _ = &d;
    return luaL_optlstring(L, n, d, NULL);
}
pub inline fn luaL_checkint(L: anytype, n: anytype) c_int {
    _ = &L;
    _ = &n;
    return __helpers.cast(c_int, luaL_checkinteger(L, n));
}
pub inline fn luaL_optint(L: anytype, n: anytype, d: anytype) c_int {
    _ = &L;
    _ = &n;
    _ = &d;
    return __helpers.cast(c_int, luaL_optinteger(L, n, d));
}
pub inline fn luaL_checklong(L: anytype, n: anytype) c_long {
    _ = &L;
    _ = &n;
    return __helpers.cast(c_long, luaL_checkinteger(L, n));
}
pub inline fn luaL_optlong(L: anytype, n: anytype, d: anytype) c_long {
    _ = &L;
    _ = &n;
    _ = &d;
    return __helpers.cast(c_long, luaL_optinteger(L, n, d));
}
pub inline fn luaL_typename(L: anytype, i: anytype) @TypeOf(lua_typename(L, lua_type(L, i))) {
    _ = &L;
    _ = &i;
    return lua_typename(L, lua_type(L, i));
}
pub inline fn luaL_dofile(L: anytype, @"fn": anytype) @TypeOf((luaL_loadfile(L, @"fn") != 0) or (lua_pcall(L, @as(c_int, 0), LUA_MULTRET, @as(c_int, 0)) != 0)) {
    _ = &L;
    _ = &@"fn";
    return (luaL_loadfile(L, @"fn") != 0) or (lua_pcall(L, @as(c_int, 0), LUA_MULTRET, @as(c_int, 0)) != 0);
}
pub inline fn luaL_dostring(L: anytype, s: anytype) @TypeOf((luaL_loadstring(L, s) != 0) or (lua_pcall(L, @as(c_int, 0), LUA_MULTRET, @as(c_int, 0)) != 0)) {
    _ = &L;
    _ = &s;
    return (luaL_loadstring(L, s) != 0) or (lua_pcall(L, @as(c_int, 0), LUA_MULTRET, @as(c_int, 0)) != 0);
}
pub inline fn luaL_getmetatable(L: anytype, n: anytype) @TypeOf(lua_getfield(L, LUA_REGISTRYINDEX, n)) {
    _ = &L;
    _ = &n;
    return lua_getfield(L, LUA_REGISTRYINDEX, n);
}
pub inline fn luaL_opt(L: anytype, f: anytype, n: anytype, d: anytype) @TypeOf(if (__helpers.cast(bool, lua_isnoneornil(L, n))) d else f(L, n)) {
    _ = &L;
    _ = &f;
    _ = &n;
    _ = &d;
    return if (__helpers.cast(bool, lua_isnoneornil(L, n))) d else f(L, n);
}
pub inline fn luaL_newlibtable(L: anytype, l: anytype) @TypeOf(lua_createtable(L, @as(c_int, 0), __helpers.div(__helpers.sizeof(l), __helpers.sizeof(l[@as(usize, @intCast(@as(c_int, 0)))])) - @as(c_int, 1))) {
    _ = &L;
    _ = &l;
    return lua_createtable(L, @as(c_int, 0), __helpers.div(__helpers.sizeof(l), __helpers.sizeof(l[@as(usize, @intCast(@as(c_int, 0)))])) - @as(c_int, 1));
}
pub inline fn luaL_newlib(L: anytype, l: anytype) @TypeOf(luaL_setfuncs(L, l, @as(c_int, 0))) {
    _ = &L;
    _ = &l;
    return blk_1: {
        _ = luaL_newlibtable(L, l);
        break :blk_1 luaL_setfuncs(L, l, @as(c_int, 0));
    };
}
pub const luaL_addchar = @compileError("TODO postfix inc/dec expr");
// deps/LuaJIT/src/lauxlib.h:142:9
pub inline fn luaL_putchar(B: anytype, c: anytype) @TypeOf(luaL_addchar(B, c)) {
    _ = &B;
    _ = &c;
    return luaL_addchar(B, c);
}
pub const luaL_addsize = @compileError("unable to translate C expr: expected ')' instead got '+='");
// deps/LuaJIT/src/lauxlib.h:149:9
pub const _LUALIB_H = "";
pub const LUA_FILEHANDLE = "FILE*";
pub const LUA_COLIBNAME = "coroutine";
pub const LUA_MATHLIBNAME = "math";
pub const LUA_STRLIBNAME = "string";
pub const LUA_TABLIBNAME = "table";
pub const LUA_IOLIBNAME = "io";
pub const LUA_OSLIBNAME = "os";
pub const LUA_LOADLIBNAME = "package";
pub const LUA_DBLIBNAME = "debug";
pub const LUA_BITLIBNAME = "bit";
pub const LUA_JITLIBNAME = "jit";
pub const LUA_FFILIBNAME = "ffi";
pub inline fn lua_assert(x: anytype) anyopaque {
    _ = &x;
    return __helpers.cast(anyopaque, @as(c_int, 0));
}
pub const _LUAJIT_H = "";
pub const LUAJIT_VERSION = "LuaJIT 2.1.1794214635";
pub const LUAJIT_VERSION_NUM = @as(c_int, 20199);
pub const LUAJIT_VERSION_SYM = luaJIT_version_2_1_1794214635;
pub const LUAJIT_COPYRIGHT = "Copyright (C) 2005-2026 Mike Pall";
pub const LUAJIT_URL = "https://luajit.org/";
pub const LUAJIT_MODE_MASK = @as(c_int, 0x00ff);
pub const LUAJIT_MODE_OFF = @as(c_int, 0x0000);
pub const LUAJIT_MODE_ON = @as(c_int, 0x0100);
pub const LUAJIT_MODE_FLUSH = @as(c_int, 0x0200);
pub const __sFILE = struct___sFILE;
