---@meta
---@diagnostic disable: unused-local

-- ============================================================================
-- Splyra Native 模块类型存根（EmmyLua 注解）
-- 对应 doc/api.md 第 4 章
--
-- 注意：Ptr / Module / HookHandle 等是 userdata，这里用 class 描述其可用方法，
-- 以便链式调用（addr:readU32()）能获得补全。
-- ============================================================================

--- Native 模块：符号解析、Hook、内存读写
---@class SplyraNative
local Native = {}
-- ==================== 模块与地址解析 ====================

--- 按后缀或文件名查找已加载模块
---@param name string 如 "libc.so" / "libtarget.so"
---@return NativeModule|nil
function Native.module(name) end

--- 从内存（或磁盘 fromDisk=true）安全转储模块到文件或返回二进制串（默认自动修复 ELF 头部/PHDR）
---@param nameOrModule string|NativeModule
---@param outPathOrOpts? string|{path?: string, fixElf?: boolean, fromDisk?: boolean}
---@return table|string|nil res_or_bytes, table|string|nil info_or_err
function Native.dumpModule(nameOrModule, outPathOrOpts) end

--- 枚举进程内已加载 ELF 模块
---@param filter? string 路径子串过滤
---@return NativeModule[]
function Native.modules(filter) end

--- 获取模块基址并可选加上偏移
---@param name string
---@param offset? integer
---@return NativePtr|nil
function Native.base(name, offset) end

--- 解析 /proc/self/maps
---@param filter? string
---@return {start: NativePtr, endAddr: NativePtr, size: integer, perms: string, path: string}[]
function Native.maps(filter) end

--- 统一符号解析（缓存句柄 -> dlopen(RTLD_NOLOAD) -> 纯内存 ELF 符号表）
---@param mod_or_handle NativeModule|any
---@param sym string
---@return NativePtr|nil
function Native.symbol(mod_or_handle, sym) end

--- Native.symbol 的兼容别名
---@param mod_or_handle NativeModule|any
---@param sym string
---@return NativePtr|nil
function Native.dlsym(mod_or_handle, sym) end

--- 获取缓存或 Bionic soinfo 不透明句柄（仅用于传给 dlsym，非内存地址）
---@param name string
---@param noload? boolean 默认 true
---@return any
function Native.dlopen(name, noload) end

--- 通过 dladdr + maps 反查代码地址所属模块、偏移和符号
---@param addr any
---@return ResolvedAddr|nil
function Native.resolve(addr) end

--- 将整数、十六进制字符串 "0x..."、cdata 等包装为 Ptr
---@param addr any
---@return NativePtr
function Native.ptr(addr) end

--- 监听动态库加载，回调签名 cb(mod)
---@param pattern string 库名模式
---@param cb fun(mod: NativeModule)
---@param immediate? boolean 默认 true；目标库已在内存时立即触发一次
function Native.onLoad(pattern, cb, immediate) end

-- ==================== Hook / Attach / Call ====================

--- 签名式替换 Hook。fake(orig, ...args) 中不调 orig 即完全替换原函数
---@param target any 地址或 Ptr
---@param sig string C 函数签名，如 "int (*)(const char*, const char*)"
---@param fake fun(orig: function, ...): any
---@param guard_libc? boolean 省略时自动识别；true 启用线程级防递归守卫
---@return NativeHookHandle
function Native.hook(target, sig, fake, guard_libc) end

--- 在当前进程拦截 Bionic __system_property_get 并伪装多个属性；不覆盖 read_callback / Java 缓存或直接读取 prop_area
---@param props table<string, string> 属性名到伪装值；值最多 91 字节
---@return NativeHookHandle|nil handle, string|nil err
function Native.spoofProps(props) end

--- 无签名 Frida 风格 Hook（支持 arm64 / x86_64）
---@param target any
---@param opts_or_fn NativeAttachOpts|fun(args: NativeAttachArgs, ctx: NativeAttachCtx)
---@param guard_libc? boolean
---@return NativeHookHandle
function Native.attach(target, opts_or_fn, guard_libc) end

--- 单模块 PLT/GOT Hook：仅改写目标模块自身的 .got/.got.plt 槽位
---@param mod_name string
---@param sym string
---@param sig string
---@param fake fun(orig: function, ...): any
---@param guard_libc? boolean
---@return NativeHookHandle
function Native.gotHook(mod_name, sym, sig, fake, guard_libc) end

--- 枚举当前所有活跃的 hook / attach / got 槽位
---@return {type: string, slot: integer, target: string, enabled: boolean, [string]: any}[]
function Native.hooks() end

--- 单次主动调用原生函数；参数中的 Ptr 会自动转为 C 指针
---@param target any
---@param sig string
---@vararg any
---@return any
function Native.call(target, sig, ...) end

--- 缓存 ffi.cast 签名并返回可高频复用的 Lua 函数
---@param target any
---@param sig string
---@return fun(...: any): any
function Native.fn(target, sig) end

--- 监听 JNI RegisterNatives 动态注册
---@param cb? fun(className: string, entries: NativeRegisterEntry[], rc: integer)
---@param opts? {filter?: string}
---@return NativeHookHandle
function Native.hookRegisterNatives(cb, opts) end

--- 按函数名查询 JNINativeInterface 中的函数地址
---@param name string 如 "FindClass"、"NewStringUTF"、"RegisterNatives"
---@return NativePtr|nil
function Native.jniAddr(name) end

--- 枚举 JNINativeInterface 全部（或按子串过滤的）函数名与地址
---@param filter? string
---@return {name: string, addr: NativePtr, index: integer}[]
function Native.jniList(filter) end

--- Hook JNINativeInterface 中的指定 JNI 函数（默认启用防递归守卫，同时支持 attach 风格与签名 hook 风格）
---@param name string 如 "FindClass" / "GetStringUTFChars"
---@param cbOrOptsOrSig NativeAttachOpts|fun(args: NativeAttachArgs, ctx: NativeAttachCtx)|string
---@param fakeOrGuard? boolean|fun(orig: function, ...): any
---@param guard? boolean
---@return NativeHookHandle
function Native.hookJni(name, cbOrOptsOrSig, fakeOrGuard, guard) end

--- ARM64 反汇编：默认返回带符号注释的多行文本；opts.raw = true 返回结构化指令表
---@param addr NativePtr|integer|string|nil 当传入 opts.bytes 时可传 nil
---@param countOrOpts? integer|{count?: integer, raw?: boolean, annotate?: boolean, stopAtRet?: boolean, bytes?: string}
---@return string|NativeDisasmInsn[]|nil
function Native.disasm(addr, countOrOpts) end

---@class NativeDisasmInsn
---@field addr NativePtr|number
---@field bytes string
---@field insn integer
---@field mnemonic string
---@field operands string
---@field text string
---@field target? NativePtr|number
---@field symbol? string

---@class NativeWatchEvent
---@field addr NativePtr 监视起始地址
---@field faultAddr NativePtr 实际触发访存地址
---@field pc NativePtr 触发指令 PC
---@field lr NativePtr 触发时刻 LR
---@field tid integer 触发线程 TID
---@field hit integer 命中序号（从 1 开始）
---@field size? integer 监控长度
---@field mode "w"|"r"|"rw"
---@field backend? "kpm"|"pageguard" 实际命中的后端
---@field resolved? ResolvedAddr PC 解析信息
---@field insn? string ARM64 单条反汇编文本

---@class NativeWatchHandle
NativeWatchHandle = {}
---@return boolean
function NativeWatchHandle:unhook() end
---@return boolean
function NativeWatchHandle:stop() end
---@param v? boolean
---@return boolean
function NativeWatchHandle:enable(v) end
---@return boolean
function NativeWatchHandle:isEnabled() end
---@return boolean
function NativeWatchHandle:isUnhooked() end
---@return integer
function NativeWatchHandle:hits() end
---@return boolean
function NativeWatchHandle:rearm() end
---@return "kpm"|"pageguard"
function NativeWatchHandle:backend() end

--- 实验性：基于页保护（mprotect + SIGSEGV）的内存访问监控断点
---@param addr NativePtr|integer|string
---@param sizeOrOpts? integer|fun(ev: NativeWatchEvent)|{size?: integer, mode?: "w"|"r"|"rw", once?: boolean, maxHits?: integer, callback?: fun(ev: NativeWatchEvent), onHit?: fun(ev: NativeWatchEvent)}
---@param cb? fun(ev: NativeWatchEvent)
---@return NativeWatchHandle
function Native.watch(addr, sizeOrOpts, cb) end

--- 统一写观察点：backend="auto" 时优先走 Kernel.watchHw（若可用且对齐），否则无缝降级 pageguard
---@param addr NativePtr|integer|string
---@param sizeOrOpts? integer|fun(ev: NativeWatchEvent)|{size?: integer, backend?: "auto"|"kpm"|"pageguard", once?: boolean, maxHits?: integer, tid?: integer, allThreads?: boolean, setRegs?: table, callback?: fun(ev: NativeWatchEvent), onHit?: fun(ev: NativeWatchEvent)}
---@param cb? fun(ev: NativeWatchEvent)
---@return NativeWatchHandle
function Native.watchWrite(addr, sizeOrOpts, cb) end

--- 统一读观察点：backend="auto" 时优先走 Kernel.watchHw（若可用且对齐），否则无缝降级 pageguard
---@param addr NativePtr|integer|string
---@param sizeOrOpts? integer|fun(ev: NativeWatchEvent)|{size?: integer, backend?: "auto"|"kpm"|"pageguard", once?: boolean, maxHits?: integer, tid?: integer, allThreads?: boolean, setRegs?: table, callback?: fun(ev: NativeWatchEvent), onHit?: fun(ev: NativeWatchEvent)}
---@param cb? fun(ev: NativeWatchEvent)
---@return NativeWatchHandle
function Native.watchRead(addr, sizeOrOpts, cb) end

---@class NativeRegisterEntry
---@field name string
---@field sig string
---@field signature string
---@field fnPtr NativePtr
---@field resolved ResolvedAddr|nil

---@class NativeAttachOpts
---@field onEnter? fun(args: NativeAttachArgs, ctx: NativeAttachCtx)
---@field onLeave? fun(retval: NativeAttachRetval, ctx: NativeAttachCtx)

---@class NativeAttachCtx
---@field returnAddress NativePtr 调用者返回地址
---@field [string] any 供 onEnter / onLeave 之间传递状态的自由表
NativeAttachCtx = {}
--- 跳过原函数执行并直接以指定值返回（仅 onEnter 内有效；ARM64 下可保全 x15/x22/x26/x27/x28 等全部寄存器）
---@param retval? any
function NativeAttachCtx:skip(retval) end
--- 基于调用者 LR + FP 回溯调用链（仅 onEnter 内有效）
---@param max? integer 默认 16，上限 64
---@return ResolvedAddr[]
function NativeAttachCtx:backtrace(max) end
--- 读取 ARM64 通用寄存器（支持索引 `0..31`、`"x0"`..`"x30"`、`"sp"`/`"fp"`/`"lr"` 及 Dart AOT 别名 `"dart_sp"`/`"null"`/`"thr"`/`"pp"`/`"heap"`）；onEnter 与 onLeave 均可用
---@param idxOrName integer|string
---@return NativePtr|nil
function NativeAttachCtx:reg(idxOrName) end
--- 修改 ARM64 通用寄存器（不允许写 x16/x17/sp，onLeave 另保留 x30）；onEnter 与 onLeave 均可用
---@param idxOrName integer|string
---@param val any
---@return boolean ok
function NativeAttachCtx:setReg(idxOrName, val) end
--- 获取当前全部 ARM64 通用寄存器快照表 `{ x0..x30, sp, fp, lr }`
---@return table<string, NativePtr>
function NativeAttachCtx:regs() end

---@class NativeAttachArgs
NativeAttachArgs = {}
--- 按寄存器/栈下标读取参数（0 起始）。整型、指针均可用，浮点请用 getFloat / getDouble。
---@param i integer
---@return any
function NativeAttachArgs:get(i) end
--- 按寄存器/栈下标写回参数（0 起始）
---@param i integer
---@param v any
function NativeAttachArgs:set(i, v) end
--- 读取 C 字符串参数
---@param i integer
---@return string|nil
function NativeAttachArgs:cstr(i) end
---@param i integer
---@return number
function NativeAttachArgs:getFloat(i) end
---@param i integer
---@param v number
function NativeAttachArgs:setFloat(i, v) end
---@param i integer
---@return number
function NativeAttachArgs:getDouble(i) end
---@param i integer
---@param v number
function NativeAttachArgs:setDouble(i, v) end

---@class NativeAttachRetval
NativeAttachRetval = {}
--- 替换返回值（整型 / 浮点 / 双精度）
---@param v any
function NativeAttachRetval:replace(v) end
---@param v number
function NativeAttachRetval:replaceFloat(v) end
---@param v number
function NativeAttachRetval:replaceDouble(v) end
---@return integer
function NativeAttachRetval:toInt() end
---@return integer
function NativeAttachRetval:toInt32() end
---@return number
function NativeAttachRetval:toFloat() end
---@return number
function NativeAttachRetval:toDouble() end
---@return NativePtr
function NativeAttachRetval:toPtr() end
---@return boolean
function NativeAttachRetval:isNull() end
---@return string 地址字符串
function NativeAttachRetval:addr() end
---@param max_len? integer
---@return string|nil
function NativeAttachRetval:readCString(max_len) end
---@param len? integer
---@return string
function NativeAttachRetval:hex(len) end

-- ==================== 内存读写（也可在 Ptr 上链式调用） ====================

---@param addr any
---@return integer
function Native.readU8(addr) end
---@param addr any
---@return integer
function Native.readU16(addr) end
---@param addr any
---@return integer
function Native.readU32(addr) end
---@param addr any
---@return integer
function Native.readU64(addr) end
---@param addr any
---@return integer
function Native.readS32(addr) end
---@param addr any
---@return integer
function Native.readS64(addr) end
---@param addr any
---@return number
function Native.readFloat(addr) end
---@param addr any
---@return number
function Native.readDouble(addr) end
---@param addr any
---@return NativePtr|nil
function Native.readPtr(addr) end
---@param addr any
---@param len integer
---@return string|nil
function Native.readBytes(addr, len) end
---@param addr any
---@param max_len? integer 默认 512
---@return string|nil
function Native.readCString(addr, max_len) end

---@param addr any
---@param val integer
---@return boolean
function Native.writeU8(addr, val) end
---@param addr any
---@param val integer
---@return boolean
function Native.writeU16(addr, val) end
---@param addr any
---@param val integer
---@return boolean
function Native.writeU32(addr, val) end
---@param addr any
---@param val integer
---@return boolean
function Native.writeU64(addr, val) end
---@param addr any
---@param val number
---@return boolean
function Native.writeFloat(addr, val) end
---@param addr any
---@param val number
---@return boolean
function Native.writeDouble(addr, val) end
---@param addr any
---@param bytes_str string
---@return boolean
function Native.writeBytes(addr, bytes_str) end

--- 修改内存页保护。prot 支持 "rwx"/"rx" 字符串或整数掩码
---@param addr any
---@param len integer
---@param prot string|integer
---@return boolean
function Native.protect(addr, len, prot) end

--- 在模块/地址范围内扫描全部匹配项，返回 Ptr 数组
---@param target any 模块名、Module 或 NativePtr
---@param pattern string 如 "FF 03 ?? D1"
---@param mask? string
---@return NativePtr[]
function Native.scanAll(target, pattern, mask) end

-- ==================== Ptr（userdata） ====================

--- Native.ptr / Native.base / Native.symbol 返回的指针对象，支持方法来链式调用
---@class NativePtr
NativePtr = {}

-- 地址算术请用运算符：`ptr + 16` / `ptr - 16`（Ptr 已重载 __add / __sub）。
-- 地址转字符串请用全局 `tostring(ptr)` 或 `ptr:hex()`。

---@return integer
function NativePtr:toInt() end
---@return boolean
function NativePtr:isNull() end
---@param off? integer
---@param n? integer
---@return string
function NativePtr:hex(off, n) end

---@param off? integer
---@return integer
function NativePtr:readU8(off) end
---@param off? integer
---@return integer
function NativePtr:readU16(off) end
---@param off? integer
---@return integer
function NativePtr:readU32(off) end
---@param off? integer
---@return integer
function NativePtr:readU64(off) end
---@param off? integer
---@return integer
function NativePtr:readS32(off) end
---@param off? integer
---@return integer
function NativePtr:readS64(off) end
---@param off? integer
---@return number
function NativePtr:readFloat(off) end
---@param off? integer
---@return number
function NativePtr:readDouble(off) end
---@param off? integer
---@return NativePtr|nil
function NativePtr:readPtr(off) end
---@param off? integer
---@param len integer
---@return string|nil
function NativePtr:readBytes(off, len) end
---@param off? integer
---@param max_len? integer
---@return string|nil
function NativePtr:readCString(off, max_len) end

---@param off integer
---@param val integer
---@return boolean
function NativePtr:writeU8(off, val) end
---@param off integer
---@param val integer
---@return boolean
function NativePtr:writeU16(off, val) end
---@param off integer
---@param val integer
---@return boolean
function NativePtr:writeU32(off, val) end
---@param off integer
---@param val integer
---@return boolean
function NativePtr:writeU64(off, val) end
---@param off integer
---@param val number
---@return boolean
function NativePtr:writeFloat(off, val) end
---@param off integer
---@param val number
---@return boolean
function NativePtr:writeDouble(off, val) end
---@param off integer
---@param bytes_str string
---@return boolean
function NativePtr:writeBytes(off, bytes_str) end

--- 以本指针为目标安装签名 Hook
---@param sig string
---@param fake fun(orig: function, ...): any
---@return NativeHookHandle
function NativePtr:hook(sig, fake) end

--- 以本指针为目标安装 attach Hook
---@param opts_or_fn NativeAttachOpts|fun(args: NativeAttachArgs, ctx: NativeAttachCtx)
---@return NativeHookHandle
function NativePtr:attach(opts_or_fn) end

--- 以本指针为目标主动调用
---@param sig string
---@vararg any
---@return any
function NativePtr:call(sig, ...) end

--- 扫描内存（支持十六进制模式串与掩码）
---@param size integer
---@param pattern string
---@param mask? string
---@return NativePtr|nil
function NativePtr:scan(size, pattern, mask) end

--- 以十六进制串形式打补丁，返回 MemoryPatch
---@param hex string
---@return NativeMemoryPatch
function NativePtr:patchHex(hex) end

--- 以字节串形式打补丁，返回 MemoryPatch
---@param bytes string
---@return NativeMemoryPatch
function NativePtr:patchBytes(bytes) end

--- 扫描内存（十六进制模式串 + 掩码）
---@param size integer
---@param bytes string
---@param mask? string
---@return NativePtr|nil
function NativePtr:scanMask(size, bytes, mask) end

--- 立即返回 true（用于 Hook 中短路）
---@return boolean
function NativePtr:retBool() end

--- 立即返回整型值（用于 Hook 中短路）
---@param v? integer
---@return integer
function NativePtr:retInt(v) end

--- 填充 NOP
---@param count integer
---@return boolean
function NativePtr:nop(count) end

---@param len integer
---@param prot string|integer
---@return boolean
function NativePtr:protect(len, prot) end

--- ARM64 反汇编当前指针指向代码
---@param countOrOpts? integer|{count?: integer, raw?: boolean, annotate?: boolean, stopAtRet?: boolean, bytes?: string}
---@return string|NativeDisasmInsn[]|nil
function NativePtr:disasm(countOrOpts) end

--- 实验性：监视当前指针所在内存地址的读写/写入访问
---@param sizeOrOpts? integer|fun(ev: NativeWatchEvent)|{size?: integer, mode?: "w"|"r"|"rw", once?: boolean, maxHits?: integer, callback?: fun(ev: NativeWatchEvent), onHit?: fun(ev: NativeWatchEvent)}
---@param cb? fun(ev: NativeWatchEvent)
---@return NativeWatchHandle
function NativePtr:watch(sizeOrOpts, cb) end

--- 统一写观察点（自动优先 KPM，不可用时降级 pageguard）
---@param sizeOrOpts? integer|fun(ev: NativeWatchEvent)|{size?: integer, backend?: "auto"|"kpm"|"pageguard", once?: boolean, maxHits?: integer, callback?: fun(ev: NativeWatchEvent), onHit?: fun(ev: NativeWatchEvent)}
---@param cb? fun(ev: NativeWatchEvent)
---@return NativeWatchHandle
function NativePtr:watchWrite(sizeOrOpts, cb) end

--- 统一读观察点（自动优先 KPM，不可用时降级 pageguard）
---@param sizeOrOpts? integer|fun(ev: NativeWatchEvent)|{size?: integer, backend?: "auto"|"kpm"|"pageguard", once?: boolean, maxHits?: integer, callback?: fun(ev: NativeWatchEvent), onHit?: fun(ev: NativeWatchEvent)}
---@param cb? fun(ev: NativeWatchEvent)
---@return NativeWatchHandle
function NativePtr:watchRead(sizeOrOpts, cb) end

---@class NativeMemoryPatch
NativeMemoryPatch = {}
---@return boolean
function NativeMemoryPatch:modify() end
---@return boolean
function NativeMemoryPatch:restore() end
---@return boolean
function NativeMemoryPatch:isApplied() end

-- ==================== Module（userdata） ====================

---@class NativeModule
---@field name string
---@field path string
---@field base NativePtr
---@field size integer
NativeModule = {}

--- 模块基址 + 偏移
---@param offset? integer
---@return NativePtr
function NativeModule:offset(offset) end

--- 导出符号地址
---@param sym string
---@return NativePtr|nil
function NativeModule:symbol(sym) end

--- 枚举导出表
---@param filter? string
---@return {name: string, addr: NativePtr, offset: integer}[]
function NativeModule:exports(filter) end

--- 在模块范围内扫描
---@param pattern string
---@param mask? string
---@return NativePtr|nil
function NativeModule:scan(pattern, mask) end

--- 枚举导入表
---@param filter? string
---@return {name: string, addr: NativePtr, [string]: any}[]
function NativeModule:imports(filter) end

--- 从内存（或磁盘 fromDisk=true）安全转储模块并自动重建 ELF 头部/PHDR
---@param outPathOrOpts? string|{path?: string, fixElf?: boolean, fromDisk?: boolean}
---@return table|string|nil res_or_bytes, table|string|nil info_or_err
function NativeModule:dump(outPathOrOpts) end

--- 枚举该模块在 /proc/self/maps 中的映射段
---@return {start: NativePtr, endAddr: NativePtr, size: integer, perms: string}[]
function NativeModule:maps() end

-- ==================== HookHandle（userdata） ====================

---@class NativeHookHandle
NativeHookHandle = {}

--- 启用 / 禁用 hook
---@param enable? boolean
function NativeHookHandle:enable(enable) end
---@return boolean
function NativeHookHandle:isEnabled() end
--- 卸载 hook
function NativeHookHandle:unhook() end
---@return boolean
function NativeHookHandle:isUnhooked() end

return Native
