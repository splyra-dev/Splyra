---
name: splyra-hook
description: Use this skill when writing or debugging Lua scripts for Splyra, an LSPosed-based Android dynamic hook framework driven by `./splyra` CLI over adb. Covers script lifecycle, Java/Native/Il2Cpp/Dex hook APIs, real-device test workflow, and log reading. Trigger when the user asks to hook an Android app method, dump dex members, patch native code, or run/test a `.lua` script on a connected device.
metadata:
  author: splyra
  version: 1.5.0
  keywords:
  - Android
  - LSPosed
  - Hook
  - Lua
  - Frida
  - adb
  - Reverse Engineering
  - DexKit
  - Il2Cpp
---

# Splyra Hook 开发

Splyra 是一个基于 LSPosed (LibXposed API 102) 的 Android 动态 Hook 框架：脚本用 Lua 写，通过 `./splyra` CLI 经 adb 推送到目标进程执行。引擎同时暴露 Java 反射 Hook、Native inline hook、Il2Cpp (Unity) hook、Dex 静态检索四套 API。

**完整 API 参考在 `references/api.md`**。本 skill 只讲上手路径、必须知道的坑，以及真机验证流程。不要凭记忆写 API——写之前先查 `references/api.md` 对应章节。

## 工作流总览

```
改 lua 脚本 → ./splyra -p <包名> -s <脚本> → 读日志 → 改 → 重复
```

`-s` 会先把脚本推到手机再 force-stop 并重新拉起 App（所以每次运行都是全新进程）。调试期用 `--no-log` 关掉日志跟随，再自己抓 logcat，比挂着前台 logcat 更好用（见「读日志」）。

## 三条必须记住的坑

### 1. `-p` 支持动态匹配包名，仅在多匹配或未匹配时需写全名

`-p <词>` 会依次在 **LSPosed 作用域** 和 **已安装应用列表** 中按「精确 -> 末段精确 -> 后缀 -> 子串」动态匹配真实包名（例如 `-p notes` 会自动匹配 `com.miui.notes`）：

```bash
# 作用域或已安装列表唯一命中时可直接缩写
./splyra -p notes -s my_test.lua
# 若同时安装多个相近后缀的包，CLI 会列出候选并报错提示你写更具体或完整包名
./splyra -p com.miui.notes -s my_test.lua
```

`splyra` 会严格校验 `-p` 仅包含包名允许字符（字母/数字/`.`/`_`/`-`），并在未匹配到真实包名时直接报错退出，不再静默推送空占位。

### 2. 没有全局 `Java`，必须 `require`

```lua
local Java = require("Java")   -- 必须
Java.use("android.widget.TextView")

-- 直接写 Java.use(...) 会报:
-- attempt to index global 'Java' (a nil value)
```

### 3. 对象方法用 `:` 不用 `.`

```lua
local m = dex:tryFindMethod({ name = "flag" })
m:signature()        -- 对
m.signature()        -- 错，报 attempt to index local 'self' (a nil value)
```

`Java.use(...)` 返回的类和 Dex 返回的 wrapper 都是普通 table + 元表，点号调用不传 self。

## 脚本骨架

按加载阶段挑回调，定义哪个跑哪个，不需要 main：

```lua
local Java = require("Java")
local Log  = require("Log")

function onPackageReady(param)          -- 最常用：ClassLoader 就绪，直接 Java.use
    Log.i("hook", "pkg=", param.packageName)
    local M = Java.use("com.example.app.MainActivity")
    M.onCreate:hook(function(chain)
        Log.i("hook", "onCreate hit")
        return chain:proceed()
    end)
end
```

| 回调 | 时机 | 干什么 |
|---|---|---|
| `onNativeInit()` | 进程最早 | `Kernel` 反检测/Syscall 规则注册、`Native.onLoad` / `Native.hook` / `Il2Cpp.perform` |
| `onPackageLoaded(param)` | 默认 ClassLoader 就绪，AppComponentFactory 之前 | 脱壳、拦截壳的 ClassLoader |
| `onPackageReady(param)` | 最终 ClassLoader 就绪（**最常用**） | Java 反射 / Hook，无需 `Java.perform` |
| `onApplicationCreate(app)` | Application.onCreate 之后 | 拿 Context、初始化 Ui 悬浮窗 |
| `onSystemServerStarting(param)` | 仅系统进程 | `system_server` 服务层 Hook |
| `onSubPackageReady(param)` | 副包/插件包加载完成（主包走 `onPackageReady`） | 副进程或插件包内的 Hook |

`onPackageReady` 里 **不需要** `Java.perform` 包装。在 REPL 或 `onNativeInit` 里才需要。

## 逆向前先摸清目标

不要凭类名猜。目标 App 的 APK 可以直接拉下来反编译：

```bash
# 找 APK 路径
adb shell pm path com.example.app
# 拉取并反编译（jadx 在 /usr/bin/jadx）
adb pull /data/app/.../base.apk /tmp/t.apk
jadx -d /tmp/t_out --no-res --no-debug-info /tmp/t.apk
# 看业务类
find /tmp/t_out/sources/com/example -name "*.java"
```

多开或加固的 App 拉不到明文时，用 `Il2Cpp`（Unity）或 `Dex`（内存 DEX）模块。

## 四套 Hook API 速查

细节全部查 `references/api.md`，这里只给选型：

| 场景 | 用什么 | api.md |
|---|---|---|
| Java 方法拦截/改返回值 | `Java.use(cls).method:hook(fn)` / `:replaceReturn(v)` | §8 |
| 要精准锁定重载/混淆名 | `Java.use(cls):findMethod({...})` 系列 | §8.6 |
| so 里的 native / Dart AOT 函数 | `Native.symbol(mod, name):hook(...)` / `Native.attach`（Flutter 请走 `attach`） | §4 |
| Unity 游戏 | `Il2Cpp.perform(fn)` + `Il2Cpp.class(...)` / `Il2Cpp.image(...):class(...)` | §7 |
| Dex 会话 / 版本感知缓存 | `Dex.with(fn)` / `Dex.cached(...)` | §10 |
| 逆向自省与 Smali 反汇编 | `:info()`/`:summary()`/`:xrefs()`/`:smali()`/`:snippet()` | §10 |
| JSON / 加解密 / 安全文件读写 | `Json` / `Crypto` / `Fs` / `Native.hookRegisterNatives` | §11 |
| 悬浮窗 / 独立设置页 UI | `Ui.Overlay(...)` / `Ui.Page(...)` | §9 |

### Java Hook 最小模式

```lua
local Java = require("Java")
function onPackageReady()
    local M = Java.use("com.example.MainActivity")
    -- 拦截 + 改返回值
    M.check:hook(function(chain)
        return true                       -- 直接给结果，不调用原方法
    end)
    -- 需要看参数
    M.flag:hook(function(chain)
        local arg = chain.args[1]
        Log.i("hook", "flag(", arg, ")")
        return chain:proceed()            -- 调原方法，返回值透传
    end)
end
```

`chain:proceed()` 不传参 = 用原始参数；传参 = 改参：`chain:proceed(999)`。

### 找活跃实例与跨 ClassLoader 找类

只知道类名不够时（比如要读某个匿名内部类里 `val$rand` 这类字段），需要拿到**活着的实例**：

```lua
local Java = require("Java")
local Dex  = require("Dex")

-- 1. 先用 Dex 定位字段所属类（混淆名尤其有用）
local f = Dex.findField({ name = "val$rand" })
local owner = f.declaredClass.name        -- com.example.MainActivity$1

-- 2. 扫堆拿活跃实例（默认含子类/接口实现类；subclasses=false 走精确匹配）
local insts = Java.choose(owner, 10)
for _, inst in ipairs(insts) do
    Log.i("rand =", inst["val$rand"])     -- 字段名含 $ 必须用方括号
end

-- 3. 纯 Java 兜底（构造器 Hook + WeakReference，兼容任意 ROM/非调试进程）
local tracker = Java.trackInstances(owner)
local list = tracker:list()
tracker:unhook()

-- 4. 跨全部 ClassLoader 找类（脱壳/多开常见）
local cls, loader = Java.tryUseAny("com.example.Something")  -- 找不到返回 nil；用 Java.useAny 则直接抛错
local all = Java.enumerateClassLoaders()
```

`Java.choose` 支持 `onMatch(inst)`（返回 `"stop"` 或 `false` 提前中止）与 `onComplete(list)`；
`JavaClass:choose(...)` 是等价的对象方法。字段名带 `$` 时写 `inst["name$"]`，点号语法会报 Lua 语法错。

### Java 字节对象与 Lua 二进制互通

从 Java 侧拿到的 `byte[]` / `ByteBuffer` 不能直接喂给 `tostring`（只会得到 `[B@4a2b3c`）。
所有二进制消费模块已经内置直通，但仍要知道怎么转换与排查：

```lua
local Java     = require("Java")
local Protobuf = require("Protobuf")

-- Java byte[] → Lua 字节串（ByteBuffer 也行，内部 duplicate 读取不会移动 position）
local raw = Java.toBytes(javaByteArray)

-- Lua → Java byte[]
local arr = Java.fromBytes("\x08\x96\x01")      -- 也接受 { 0x08, 0x96, 0x01 }
local arr2 = Java.array("byte", raw)                -- 等价写法

-- 这些模块可直接吃 byte[] / ByteBuffer，不必先 toBytes：
Protobuf.decodeRaw(javaByteArray)                   -- 同样适用于 isProtobuf / format
Crypto.sha256(byteBuffer) / Crypto.gunzip(byteArr)
Log.hex(javaByteArray, 32)                          -- 不会误当内存地址
Fs.write(path, byteArr) / Json.decode(jsonBytes) / Native.writeBytes(addr, byteArr)
```

> 常见报错：把 Java `byte[]` 直接传给 `Protobuf.decodeRaw` 旧版本会报
> `unsupported wire type`——因为 `tostring` 首字符 `[`（0x5B）被当作 wire type 3。现在直通已修，
> 但自己拼字节时仍要确保传的是 Lua 字符串或上面那两种 Java 对象。
> REPL 回显与 `m:trace()` 遇到字节对象会自动附加长度和十六进制预览，便于快速核对。

### 脚本热重载：`splyra watch` + Soft Reset

改完脚本不用每次 `force-stop` 冷启动。在 PC 上开一个 watch，手机端保存即重载：

```bash
./splyra watch -p <pkg> -s hook.lua          # 或 -P ./my-mod
# 编辑并保存 hook.lua → 自动 Soft Reset 清理旧 Hook/Patch/Overlay/定时器后重跑
```

脚本里也可直接用全局 `Splyra`：`Splyra.hooks()` 查活跃资源、`Splyra.unhookAll()`、
`Splyra.reset()` 一键清理、`Splyra.onReset(fn)` 注册清理回调。REPL 里对应 `.hooks` /
`.unhook all` / `.reset` / `.views` / `.cl` 快捷指令。

### Dex 静态检索（找混淆类名）

0x1~0x5 这类小目标的类名是明文的，直接 `Java.use` 就够。遇到混淆/加固才需要 Dex：

```lua
local Dex = require("Dex")
function onPackageReady()
    local r = Dex.cached("vip_v1", function(d)
        return {
            isVip = d:findMethod({ usingStrings = { "vip_check_failed" }, returnType = "boolean" }),
        }
    end)
    r.isVip:hook(function(chain) return true end)
end
```

`Dex.cached` 是版本感知磁盘缓存：首次扫一遍落盘，后续命中直接还原对象且**完全不加载 libdexkit.so**。重复调试同一条件时强烈建议用它，否则每次冷启都要全量扫描。

### 逆向辅助：压缩 / Protobuf / 内存 ELF 转储 / 动态 DEX 拦截

```lua
local Crypto = require("Crypto")
local raw = assert(Crypto.gunzip(Crypto.gzip(data)))   -- RFC 1952，64MB 解压上限
local z = Crypto.deflate(data)                        -- 默认 zlib；传 true 走 raw deflate

local P = require("Protobuf")
if P.isProtobuf(data) then
    print(P.format(data))                             -- protoc --decode_raw 风格，无需 schema
    local t = P.decodeRaw(data, { recursive = true, maxDepth = 8 })
end

local bytes = Native.dumpModule("libfoo.so")          -- 安全读 /proc/self/maps，自动修复 ELF 头
Native.dumpModule("libfoo.so", "/data/data/<pkg>/files/dump.so")  -- 写应用私有目录（/data/local/tmp 通常无权限）
print(Native.disasm(addr, { count = 20, stopAtRet = true }))      -- 纯 Zig ARM64 反汇编 + 符号注释
local slots = Native.jniList("String")                           -- JNINativeInterface 槽位（name/addr/index）
local jaddr = Native.jniAddr("FindClass")                        -- JNI 函数指针
local jh = Native.hookJni("FindClass", { onEnter = function(a) Log.i("FindClass:", a:cstr(1)) end })
local wh = Native.watchWrite(targetPtr, { size = 4, backend = "auto", once = true }, function(ev) print(ev.backend, ev.pc, ev.insn) end) -- 无 KPM 时自动降级 pageguard
local sy = require("Syscall"); sy.hidePath("frida_probe") -- 免 Root / 非 KPM 用 seccomp-bpf+SIGSYS 拦内联 svc #0

> `Native.watch` 需要真正的指针地址。用 LuaJIT 内置 `ffi` 分配内存时，
> `Native.ptr(buf)` 对 cdata 数组会报 `invalid pointer/address`，需先
> `Native.ptr(ffi.cast("void*", buf))` 再传给 `watch`；否则断点装上了也不会命中。

local h = Dex.hookDynamicLoad(function(info)
    print(info.kind, info.path, info.bufferCount)     -- ClassLoader / DexFile 动态加载
    -- info.readBuffer(idx) / info.saveTo(dest) / info.openDex(opts)
end)
h:count(); h:unhook()
```

> Protobuf 的 bytes 字段会尝试识别 UTF-8 文本或严格递归的嵌套消息；`decodeRaw` 的 `asMap=true` 可返回去重键表。
> `dumpModule` 写文件一定要写到**应用私有目录**（`/data/data/<pkg>/files/`），`/data/local/tmp` 属于沙箱外会报 `failed to open file`。

### 当前进程 Android 属性伪装

`Native.spoofProps({ ["ro.build.version.release"] = "99" })` 会 Hook `libc.so::__system_property_get`，返回标准 `HookHandle`，可用 `:unhook()` 或 `Splyra.reset()` 清理。它是当前注入进程内的 Bionic 读取视图，不会修改系统属性，也不覆盖 `__system_property_read_callback`、Java 缓存或直接读取 mmap prop_area 的实现；每次属性读取都会进入 Hook 回调，避免在高频场景无差别启用。

```lua
local h = Native.spoofProps({
    ["ro.build.version.release"] = "99",
    ["ro.product.model"] = "Demo Device",
})
-- h:unhook() 恢复原始读取
```

### Flutter / Dart AOT（Blutter）Hook

Hook Flutter `libapp.so` 的 Dart AOT 函数时**务必使用 `Native.attach`**，不要用 `Native.hook`：
- **为什么不能用 `Native.hook`**：Dart AOT 在 ARM64 下复用非常规寄存器（`x15` = Dart SP、`x22` = NULL、`x26` = THR、`x27` = PP 对象池、`x28` = `HEAP_BASE`），在 `Native.hook` 回调里调 `orig()` 时 LuaJIT VM 正占用 `x19..x28`，会破坏 Dart 现场并崩溃。
- **全寄存器保全 + 栈展开清理**：ARM64 `Native.attach` 会完整保存并恢复 `x0..x15`、`x18..x29`、`q0..q7`，且当 Dart/C++ 抛异常发生栈展开时自动清理过期的 `onLeave` 返回帧。
- **寄存器读取与 `onLoad` 去重**：`onEnter` / `onLeave` 均可调用 `ctx:reg("dart_sp"|"null"|"thr"|"pp"|"heap")`、`ctx:setReg(...)`、`ctx:regs()`；`Native.onLoad("libapp.so", ...)` 可能触发多次，挂钩前务必加布尔标志去重避免重复 attach 报错。

```lua
local Native = require("Native")
local hooked = false

Native.onLoad("libapp.so", function(mod)
    if hooked then return end
    hooked = true
    local target = mod.base + 0x123456 -- Blutter 产出的函数偏移
    Native.attach(target, {
        onEnter = function(args, ctx)
            Log.i("[Dart]", "sp=", tostring(ctx:reg("dart_sp")), "pp=", tostring(ctx:reg("pp")), "heap=", tostring(ctx:reg("heap")))
        end,
    })
end)
```

### 屏幕上直接拾取控件：Ui Inspector

```lua
local Ui = require("Ui")
Ui.trackViewCreation(true) -- 可选：采集后续新建控件的完整创建调用栈（默认关闭）
local h = Ui.startInspector(function(info)
    print("picked:", info.className, info.id, info.onClick)
end)
-- 拖动高亮控件，抬手弹出可拖拽的「精准控制」卡片（父/子/上一个/下一个导航），
-- 点详情可看全量 px/dp/layoutRes/padding/margin/textColor 等属性、隐藏/移除/导出 PNG/查看调用堆栈
Ui.isInspectorActive()   -- 同步就绪，立即返回 true/false
Ui.stopInspector()       -- 或 h:stop()
Ui.InspectorButton("拾取控件")
```

`Splyra.reset()` / `Ui.closeAll()` 会自动清理吸管。详见 `references/api.md` §9。

## 内核级反检测与 Syscall 引擎（Kernel）

设备通过 APatch 加载 `splyra_bridge.kpm` 且 Splyra 开启 Root 模式时，可通过 `require("Kernel")` 在 Linux 内核系统调用层拦截或伪装加固应用的内联 `svc #0` 调用：

- **时机与搭配**：反检测（`hidePath`/`hideMaps`/`hideFd`/`spoofUname`/`redirectPath`）与 Syscall 规则建议放脚本顶层或 `onNativeInit()` 越早生效；`readMem` / `writeMem` / `patch*` / `nop` / `retBool` / `retInt` / `scanMem` / `watchHw` 需放在 `Native.onLoad("libxxx.so", ...)` 拿到地址后调用；全部句柄均兼容 `Ui.HookSwitch` 与 `Splyra.reset()` 自动清理。
- **进程 / UID 双作用域**：默认 `scope = "process"` 仅绑定当前 TGID（随进程退出 / `Splyra.reset()` 自动清理）；多进程应用（WebView / 独立风控进程）或 Termux 子 Shell 场景可传 `{ scope = "uid" }`（或 `{ allUid = true }`）一键对同 UID 全部进程生效；清理单条用 `h:unhook()`，全局清空用 `Kernel.clear({ allUid = true })`。
- **并发与上限**：支持多应用同时运行（最多 **16** 个 UID 会话、**8** 个并发事件环 × 512 条、`64` hide、`32` redir、`32` maps、`32` fdHide、`16` uname、`64` syscall 规则、`16` hwbp 槽位）。
- **独立打包降级**：Standalone APK 默认不注入 Token，`Kernel.isAvailable()` 返回 `false`、其余接口返回 `nil, err`（不抛异常）；务必先判断 `if Kernel.isAvailable() then`，切勿直接 `assert`。

```lua
local Kernel = require("Kernel")
local Native = require("Native")

function onNativeInit()
    if not Kernel.isAvailable() then return end

    -- 1) 反检测与反反调试组合（越早注册越好，默认随进程退出 / Splyra.reset() 自动回收，均返回 HookHandle）
    Kernel.hidePath("frida")
    Kernel.hideMaps({ "frida", "lsposed", "libsplyra" })
    Kernel.hideFd("frida")
    Kernel.spoofUname({ release = "5.15.74-android14", scope = "uid" }) -- scope="uid" 可跨子进程生效
    Kernel.hideTracerPid(true)
    Kernel.blockPtrace(true)
    Kernel.blockSelfKill(true)

    -- 2) 同一 syscall 支持多条规则叠加，matchVal 支持 AT_FDCWD (-100)，ev.pc 可直接传入 Native.resolve
    Kernel.traceSyscall("openat", function(ev)
        Log.i("[SC]", ev.name or ev.nr, ev.str, "pc=", tostring(ev.pc), "ret=", ev.ret)
    end, { matchArg = 0, matchVal = -100 })
    Kernel.hookSyscall("openat", { match = "su", skip = true, ret = -2 })

    -- 3) 诊断信息、退出监控与 RingBuffer 状态监控
    local d = Kernel.diag()         -- { brpSlots, wrpSlots, mdscrEl1, hooks (含 exitWatch), logs }
    local st = Kernel.ringStats()   -- { dropped, pending, capacity = 512 }
    -- Pure-KPM v0.10.0+ 可无注入监听目标进程崩溃/强杀/退出：
    -- Kernel.watchExit({ persistUid = true }, function(ev) Log.w("[EXIT]", ev.tgid, ev.signalName, ev.status) end)
    -- local exits = Kernel.lastExits(16)

    -- 4) 无痕页表 COW 热补丁 / 特征码扫描 / ARM64 硬件断点（需等 .so 加载完成）
    Native.onLoad("libtarget.so", function(mod)
        local hits = Kernel.scanMem("libtarget.so", "FD 7B ?? A9 FD 03 00 91")
        local fn = mod:symbol("check_sig")
        if not fn then return end
        local raw = Kernel.readMem(fn, 16)
        local p = Kernel.retBool(fn, true) -- 无痕 COW 改 .text 且 /proc/maps 保持 r-xp，可 :restore() / :enable()
        local hw = Kernel.watchHw(fn, { mode = "x", once = true, setRegs = { x0 = 1, pc = "lr" } }, function(ev)
            Log.i("[HWBP]", tostring(ev.pc), "lr=", tostring(ev.lr), "x0=", ev.regs.x0)
        end)
    end)
end
```

完整接口与规则叠加语义见 `references/api.md` §12。

## 运行与查看日志

### 运行与抓日志（推荐组合）

```bash
adb logcat -c                                              # 清旧日志
./splyra -p com.example.app -s my_test.lua --no-log     # 推+拉起，不跟日志
sleep 8                                                     # 等进程起来跑完
adb logcat -d -s Splyra | tail -50 | sed 's/.*Splyra  : //'
```

用 `--no-log` + 事后 `adb logcat -d` 的好处：脚本崩了也能拿到完整日志；挂前台 logcat 会一直阻塞，得手动 Ctrl-C。

注意 `-s` 会 `force-stop` 再通过 `am start`（经 `cmd package resolve-activity` 解析启动入口，不再使用会触发自动旋转的 `monkey`）拉起，**每次都是冷启动**，所以要给足 `sleep`（简单脚本 6~8 秒，跑 Dex 全量扫描给 15 秒以上）。

### 多文件项目：`init` + `-P`（推荐用于超过一个文件的脚本）

单个脚本用 `-s` 够了。需要 `require` 多文件、或要随包带 `assets/` / `dex/` / `so` 时用项目模式：

```bash
./splyra init my-mod -p com.example.app        # basic|ui|dex|il2cpp 四种模板
./splyra -p com.example.app -P ./my-mod        # 打包成 code.sly/res.sly 并推送
```

生成的项目结构：

```
my-mod/
├── splyra.json          # { name, version, package, entry, luac }
├── .luarc.json          # 指向 .splyra/types，编辑器补全用
├── .splyra/types/splyra.lua
├── src/main.lua         # 入口（splyra.json 的 entry 可改）
├── src/utils/helper.lua # require("utils.helper")
├── assets/              # 进 res.sly，用 Bundle.read("assets/xxx") 读
├── dex/                 # 进 res.sly，用 Bundle.loadDex("demo.dex")
└── libs/<abi>/lib*.so   # 进 res.sly，用 Bundle.loadSo("libdemo.so")
```

`require("utils.helper")` 会在包内自动检索 `src/` 和包根，`.luac` 优先于 `.lua`；加 `-b` 会把全部源码编成 `.luac`。

```lua
local Bundle = require("Bundle")
local cfg  = Bundle.read("assets/config.json")      -- 找不到返回 nil
local cl   = Bundle.loadDex("demo.dex")             -- 找不到/DCL 失败会抛错
local mod  = Bundle.loadSo("libdemo.so")            -- 按 Sys.abi() 选目录并 dlopen
mod:call("add", "int (*)(int,int)", 1, 2)           -- 返回的是完整 Module，可 :hook/:call
```

工程细节（`Bundle.extract` 缓存目录、只读 `0444` 规则、`inMemory` 加载）见 `references/api.md` §11.7。

> **改了脚本用 `-P` 重推后再 `eval`？** `-P` 同样会 `force-stop` 冷启动。只想热改一个文件时，直接对现成包里的模块 `require` 是拿不到新内容的——包在进程启动时已 `mmap` 固定，改完必须重推重启。

### 独立模块设置页：`src/page.lua` + `Ui.Page`

`./splyra build` 打的独立模块 APK，可以在 LSPosed「模块设置」里提供一个自定义界面：

```bash
./splyra build ./my-mod --name "我的模块" --id com.author.mymod --debug-sign
```

- 项目里有 `src/page.lua`（或 `splyra.json` 写 `"page"`）→ 打开设置页时启动 Lua 渲染 `Ui.Page`
- 没有 → 零开销原生信息页（显示激活状态、模块信息、作用域目标「启动」按钮）
- 想强制用原生页：`--no-page`，或 `--page ""`

```lua
-- src/page.lua
local Ui = require("Ui")
local Log = require("Log")

local god

function onPageCreate(activity)
    god = Ui.state(false, "god_mode")     -- 带 persistKey 才会持久化
    Ui.Page(function()
        Ui.Text("模块设置"):textSize(20):bold(true)
        Ui.Switch("无敌模式", god, function(on)
            Log.i("settings", "god ->", on)
        end)
    end)                                   -- :theme/:accent/:bg 全部可省略
end
```

| 回调 | 时机 |
|---|---|
| `onPageCreate(activity)` | 页面挂载前，拿 `activity`、初始化 `Ui.state` |
| `onPageResume()` / `onPageDestroy()` | 前后台切换 / 销毁 |

**页面进程能做什么**（已实测）：

- `require("utils.helper")` —— 引用 `code.sly` 里其他 Lua 模块
- `Bundle.loadDex("dex/x.dex")` + `Java.use(name, loader)` —— 加载资源包里的 DEX
- `Bundle.loadSo("libx.so")` + `mod:call(...)` —— 加载资源包里的 SO
- `Log` / `Sys` / `Json` / `Crypto` / `Fs` 与普通脚本一致

**页面进程不能做什么**：它**不注入 Xposed Hook、不开 REPL**，所以 `Java.use(...):hook(...)`、`Native.hook`、`Il2Cpp` 都不可用。要在设置页改行为，用 `Ui.state` 写配置，由目标进程的 `main.lua` 读出来再 Hook。

> `Ui.state` 在设置页写本地 `SharedPreferences`（即时落盘）并镜像到 RemotePreferences；目标进程用同一个 `persistKey` 读取。所以「设置页改开关 → 目标进程读到」是通的，但需要目标进程重新读一次（重启或由你的 `main.lua` 轮询）。

细节见 `references/api.md` §9.4。

### 日志只认 Tag `Splyra`

`print()` 和 `Log.i/w/e/d()` 全部输出到 Tag **`Splyra`**，不是你的自定义 tag：

```lua
Log.i("myTAG", "hello")     -- 输出 tag 仍是 Splyra，正文是 "myTAG hello"
```

所以 `adb logcat -s myTAG` **抓不到东西**。要么抓 `Splyra`，要么在正文里加可 grep 的前缀：

```lua
local TAG = "[mytest]"
Log.i(TAG, "step1 done")
```
```bash
adb logcat -d -s Splyra | grep "\[mytest\]"
```

### 快速环境诊断与模块检查

```bash
./splyra doctor          # 一键检查 adb、luajit、设备、su、Splyra APK、LSPosed API 102
./splyra doctor -p <pkg> # 额外诊断目标应用 ABI、作用域、IPC 套接字、已部署脚本与持久日志
./splyra info            # 看 LSPosed 版本、作用域、已附加进程
./splyra --version       # 打印 CLI 版本（与模块 APK 版本相互独立）
./splyra update          # 检查 GitHub 最新 CLI / App / Skill / LuaLS 存根版本（已连 adb 时顺带对比手机端 App 版本）
./splyra update --apply  # 校验 SHA-256 后原地更新当前 CLI（Git 仓库内需 --force）
./splyra update --stub   # 下载最新 Splyra-stub-*.apk 到 ~/.splyra/stub/
./splyra update --app    # 校验 SHA-256 后通过 ADB 直接安装/升级手机端 Splyra App APK
./splyra check-update    # update 的别名
./splyra uninstall       # 清理本机 ~/.splyra 缓存并卸载独立 CLI（支持 --cache-only / --keep-keystore / --dry-run）
./splyra compile a.lua   # 离线编译 .luac（无需设备）
```
Windows 下把 `./splyra` 换成 `.\splyra`（仓库根的 `splyra.bat` 自动探测 Python 3），
或从 Releases 下载免 Python 的 `splyra-windows-x64.exe`；参数与输出编码一致。

**手机端也能打包**：App → 项目 → 「打包独立 APK」在设备上完成与 `splyra build` 等价的重打包，
Stub 模板可从 GitHub Releases 在线下载（SHA-256 校验）或从本地导入，签名用设备端 `apksig`
v1/v2/v3 + 持久化自签证书；成品可直接安装 / 分享 / 另存为。适用于没有 PC 的场景。

目标包必须已在作用域里，否则 hook 不生效。

### 持久化会话日志与其它常用命令

每次运行都会把本次完整日志自动落盘到目标应用目录（如 `/sdcard/Android/media/<pkg>/splyra_logs/*.log`），且默认自带 **L0（启动前同步建档 + 无锁紧急直写）**、**L1（Xposed Hook `Thread.dispatchUncaughtException` 记录 Java 崩溃栈）** 与 **L2（Android 11+ `ApplicationExitInfo` 回溯上次 `CRASH`/`SIGKILL`/LMK）**；遇到 Native 崩溃可按需在脚本中调用 `Log.enableCrashCapture()`（默认关闭，保持零 `sigaction` 暴露面）。可用 `logs` 子命令直接查看、导出或清理：

```bash
./splyra init my-mod                 # 创建项目模板 + LuaLS 类型补全 (.luarc.json)
./splyra -P ./my-mod [-p <pkg>]       # 打包项目为 .sly（支持 require 多文件与 Bundle.read/extract/loadDex/loadSo）
./splyra build ./my-mod [--debug-sign] # 打包为独立 Xposed 模块 APK（支持 --page / --launcher-icon / --sly）
./splyra logs                         # 列出设备上所有应用的持久日志摘要
./splyra logs show -p <pkg> -n 100    # 查看最新一次会话日志末尾 100 行（支持 -g 过滤）
./splyra logs pull -p <pkg> --all     # 拉取全部会话日志到本地
./splyra logs clean -p <pkg> --keep 3 # 仅保留最新 3 份，清理旧日志
./splyra scripts                      # 查看持久化脚本 (RemoteFile + Android/media，支持 pause/resume/rm/clear)
./splyra -p <pkg> -s my_test.lua -r   # 触发 API 102 模块热重载（仅适用于更新模块 APK 后；热运行脚本请用 eval -f）
./splyra -p <pkg> -s my_test.lua -b   # 编译成 .luac 再推（默认 RemoteFile，失败自动回退 Android/media，或加 --tmp 走 /data/local/tmp）
./splyra repl -p <pkg>                # 交互式 Lua 终端，可边试边调
./splyra eval -p <pkg> -f my_test.lua --timeout 120   # 向已运行进程单次注入（支持自定义超时）
./splyra eval --json -p <pkg> "return 1+1"            # AI/自动化脚本推荐：严格 JSON 输出
```

### 推送前的自动预检

`-s` / `push` 在推送脚本和 `am force-stop` **之前**会做两项检查，任一项不通过就直接中止（退出码 1），不会误杀进程或留下脚本：

1. 目标是否已安装（`pm path`）
2. 目标是否已在 LSPosed 作用域内 —— 未授权时提示 `./splyra scope add <pkg>`

加 `--force` 可显式跳过。**看到「尚未加入作用域」的报错时不要绕过去**，先执行 `scope add`，否则脚本推过去也不会被执行。

**退出码统一 0/1**（`--json` 与非 JSON 一致）：脚本报错、超时、连接失败、`-f` 文件不存在、推送失败、`run/reload/info/scope/logs` 异常路径全部返回 1。写自动化脚本时直接判 `$?` 即可。

### eval 死循环看门狗

`eval` 期间会临时关掉 JIT 并挂指令计数钩子，**约 2 亿条 VM 指令**时主动中止：

```
eval aborted: exceeded 200M Lua VM instructions (possible infinite loop)
```

纯计算死循环通常 1~2 秒被拦下，且会自动恢复 JIT 与原 hook，同一进程可立即执行下一次 eval。所以看到这个报错说明是脚本逻辑写错了，不是连接问题——不要盲目加大 `--timeout`。

### 日志被截断时的判断

三个通道容量不同，看到截断标记时按此定位：

| 看到 | 含义 | 怎么办 |
|---|---|---|
| `... [truncated]` | 环形缓冲单条超 512 B | 内容已进会话日志 |
| `... [logcat truncated; see session .log]` | Logcat 单条超 ~940 B | 用 `logs show -p <pkg>` 看完整内容 |
| 日志里出现 `\0` | 原文字符串含 NUL 字节，已转义 | 正常行为，不是数据损坏 |

**排查长文本、Hexdump、大 JSON 时优先用 `logs show` 而不是 logcat**——logcat 有 liblog 约 1 KB 的静默截断，会话 `.log` 才是完整原文。

## 写测试脚本的约定

`references/test_*.lua` 是真机自检脚本，照这个模式写便于对比：

```lua
local TAG = "[mytest]"
local pass, fail = 0, 0

local function check(name, ok, detail)
    if ok then
        pass = pass + 1
        Log.i(TAG, "PASS", name, detail or "")
    else
        fail = fail + 1
        Log.e(TAG, "FAIL", name, detail or "")
    end
end

function onPackageReady(param)
    Log.i(TAG, "=== start pkg=", param.packageName, "===")
    local ok, err = pcall(function()
        check("demo", 1 + 1 == 2)
    end)
    if not ok then
        Log.e(TAG, "异常:", err)
        fail = fail + 1
    end
    Log.i(TAG, "=== 结束 PASS=", pass, "FAIL=", fail, "===")
end
```

要点：
- 整个测试体用 `pcall` 包住，一处抛错不会吞掉后面的结果
- 结尾打 `PASS=/FAIL=` 汇总行，方便 `grep "结束 PASS"`
- 断言里别用点号调对象方法（见坑 3）

## 排错对照表

| 现象 | 原因 | 处理 |
|---|---|---|
| `-p` 匹配不到或报候选不唯一 | 作用域/已安装列表中无唯一匹配 | 传更精确后缀或完整包名；用 `./splyra info` 看列表 |
| 不确定环境/作用域/ABI 是否就绪 | 首次部署或新目标排查 | 运行 `./splyra doctor -p <pkg>` 逐项定位 |
| 需要回溯历史运行崩溃前日志 | `logcat` 已被覆盖 | `./splyra logs show -p <pkg>` 读取持久 `.log` |
| `attempt to index global 'Java'` | 没 `require("Java")` | 文件头加 `local Java = require("Java")` |
| `attempt to index local 'self' (a nil value)` | 对象方法用了 `.` | 改成 `:` |
| `adb logcat -s 你的tag` 没输出 | 日志 tag 固定是 Splyra | 抓 `Splyra` 或正文加前缀 |
| hook 不触发、无报错 | 包不在 LSPosed 作用域 | `./splyra info` 确认，`./splyra scope add <pkg>` |
| hook 后进程立刻崩 | hook 点太早或签名错 | 换 `onPackageReady`，用 `findMethod` 精确锁签名 |
| 日志打印长文本后进程崩 | 早期版本的日志环形缓冲越界 bug | 升级到最新版 Splyra |
| `IllegalAccessError: not method descriptor` | `Dex.method` 传了类描述符 | 传完整 `Lcom/x/Y;->flag(I)V` |
| `eval aborted: exceeded 200M Lua VM instructions` | 脚本里有死循环或超长循环 | 是代码问题，检查循环退出条件；不要加大 `--timeout` |
| `eval` 在后台目标进程上连续超时（无死循环、未卡 DexKit） | Android Freezer 将后台 cached 进程冻结（REPL 线程卡在 `do_freezer_trap`），无法响应 socket | 将目标 App 切回前台（或 `adb shell am start` 唤醒）后再 `eval` |
| `Bundle.loadSo/loadDex: '...' not found in bundle` 直接中断脚本 | 这两个 API 找不到或加载失败会 `luaL_error` 抛出，不像 `Bundle.read` 返回 `nil` | 用 `pcall` 包裹，或先用 `Bundle.exists(path)` 判断；`Bundle.extract` 才是软失败（返回 `nil, err`） |
| `-P` 推送显示成功但目标启动后没跑新脚本 | 包在进程启动时 `mmap` 固定，热改文件不会进已运行的进程；或 Tier 2 写入成功但模块读不到该外部目录 | 重推并冷启动；确认日志里有 `Loaded bundle (RemoteFile:...)` / `(Media:...)` / `(Tmp:...)` 之一 |
| `尚未加入 Splyra 的 LSPosed 作用域，已中止` | 新目标未授权 | `./splyra scope add <pkg>`；确认授权后再推 |
| `设备上未安装目标应用` | 包名写错或应用已卸载 | `./splyra info` 看已安装/作用域列表 |
| `-r` 跑完脚本没变化 | `-r` 是模块热重载，不重跑 Lua | 用 `eval -p <pkg> -f <script.lua>`，或去掉 `-r` 冷重启 |
| `字节码位宽冲突 / 不兼容` | `.luac` 的 32/64 位与目标 ABI 不符 | 去掉 `--arch` 让它自动匹配，或指定 `--arch <目标位宽>` 重编 |
| `mountMode("window")` 导致崩溃 | 早期版本重复挂载缺陷 | 升级到最新版；现在会自动剥离并回退 `"decor"` |
| `Kernel.isAvailable()` 返回 `false` | 设备未加载 `splyra_bridge.kpm`、Splyra 未开启 Root 模式，或 Token 未完成自动下发 | 在 APatch 加载对应 KPM、Splyra 设置页开启 Root，并重推或 `scripts resume` 重新签发 Token；或用 `Kernel.setToken(...)` 手动注入 |
| `Kernel.pollEvents()` 报错或返回 `nil, err` | 传入非整数或超出 `1..64` 范围的 `maxCount` | 省略 / 传 `nil`（默认 64），或传入 `1..64` 的正整数；用 `Kernel.ringStats()` 看积压与丢包 |
| `Kernel.*` 规则在 Termux 子进程 / 多进程 App 中不生效 | 规则默认 `scope = "process"` 仅匹配注册时的 TGID | 传 `{ scope = "uid" }` 或 `{ allUid = true }` 对同 UID 全进程生效；清理用 `h:unhook()` 或 `Kernel.clear({ allUid = true })` |
| 目标禁用了 LSPosed/注入检测极严，需要彻底无注入控制 | 普通 Hook 需注入 `.so` 到目标进程 | 使用 Pure-KPM 代理模式：`./splyra kpm attach -p <pkg> --launch` + `./splyra kpm eval -p <pkg> ...`（需 `splyra_bridge.kpm v0.9.0+`），脚本仅跑在 Splyra 宿主沙箱内，配合 `Kernel.waitModule` / `mod:symbol` / `readMem` / `patchHex` / `watchHw` 对目标零注入生效 |
| Flutter `libapp.so` 用 `Native.hook` 崩溃（`x15`/`x28` 异常）或 `onLoad` 重复 hook 报错 | Dart AOT 使用非标准寄存器（`x15`=SP、`x28`=HEAP），`Native.hook` 调 `orig()` 会与 LuaJIT VM 寄存器冲突；`onLoad` 可能多次回调 | 改用 `Native.attach`（ARM64 全寄存器保全）配合 `ctx:reg("dart_sp"\|"pp"\|"heap")`，并在 `onLoad` 内加布尔标志去重 |
| `Emu` / `Ebpf` / `Trace` 等插件报 `not installed` 或需要免目标快速验证 | 未安装对应插件 `.so`，或未使用 Host Sandbox 本地实验室 | 用 `require("<Name>").isAvailable()` 检查可用性；可在「设置 → 原生插件」下载并导入 `.so`/`.zip`，或执行 `./splyra plugin install emu` / `./splyra plugin list`；无需目标进程测试时新建 `"mode": "sandbox"` 项目或选「本地沙箱运行」 |
| Logcat 里日志被截断 | logcat 单条约 940 B 上限 | 用 `./splyra logs show -p <pkg>` 看完整原文 |

## 参考

全部在本 skill 的 `references/` 下，可直接读取：

- `references/api.md` — 完整 API 手册（写代码前必查）
- `references/cheatsheet.md` — 一页版 API 速查
- `references/test_selfcheck.lua` — Native/Sys/Log 基础自检
- `references/test_m1.lua` — Java 反射检索全量用例（含诊断分级）
- `references/test_find_api.lua` — Java `findMethod`/`findField`/`findConstructor` 继承链与动态分支用例
- `references/test_dex.lua` — Dex 模块全量用例
- `references/test_m2_lazy_and_scan.lua` — Dex 惰性加载、全 APK 检索、交叉引用、内存 DEX（21 项）
- `references/test_m2_warm_cache.lua` — 热缓存零 DexKit 加载验证（两阶段运行）
- `references/test_m3_and_suggestions.lua` — Json/Crypto/Fs/smali/xrefs/分页/自动失效（23 项）
- `references/examples/0x*_exp.lua` — 各 FridaLabs 小目标的实战脚本（需自行安装对应靶场 App 才有意义）

### 测试脚本的运行方式

这批脚本**不绑定任何特定 App**：除 `test_dex.lua` 全量扫描依赖目标内有足够多类之外，其余脚本用任意已授作用域的 App 都能跑。下面以 `<pkg>` 代指你自己的目标包名，以 `references/` 代指本 skill 包解压后的路径（若 `cd` 进了 `references/` 目录，直接写 `test_m3_and_suggestions.lua` 即可）。

`test_m*.lua` 是 REPL 注入风格（顶层 `return` 字符串结果），用 `eval` 跑：

```bash
# 无副作用的用例（先起一个 <pkg> 进程即可）
./splyra eval -p <pkg> -f references/test_m3_and_suggestions.lua

# 需要干净进程的用例（Dex 惰性加载类）：先重启，再 eval
adb shell am force-stop <pkg>
COMP=$(adb shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER <pkg> | tail -n 1)
adb shell am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n "$COMP"
sleep 8
./splyra eval -p <pkg> -f references/test_m2_lazy_and_scan.lua

# 热缓存用例需要两阶段（首次写入，重启后验证）
./splyra eval -p <pkg> -f references/test_m2_warm_cache.lua   # 第 1 次：写入
# 重启 App
./splyra eval -p <pkg> -f references/test_m2_warm_cache.lua   # 第 2 次：热命中零加载
```

> **脚本与目标的依赖关系**：
> - `test_selfcheck.lua`、`test_m1.lua`、`test_m2_*.lua` 与目标 App 无关，任意已授作用域的进程都能跑。
> - `test_dex.lua`、`test_find_api.lua` 必须装在 fridalabs 0x1~0x5 靶场上才有意义（脚本按包名挑选素材类）。
> - `test_m3_and_suggestions.lua` 大部分用例与包无关，个别 xref/hook 用例只在 0x5 上启用，其它包自动跳过。
> - 脚本头部出现的 `com.ad2001.frida0x5` 只是作者自测靶场，跑自己的目标时换成你的 `<pkg>`。

> **测完务必暂停或清理残留脚本，否则会污染后续测试。** `-s` / `-P` 推送的脚本会在**下次启动进程时自动执行**，建议优先用 `scripts` 统一管理：
>
> ```bash
> # ① 统一查看 / 暂停 / 清除 RemoteFile 与 Android/media 持久化脚本及多项目槽位
> ./splyra scripts                              # 列出所有持久化脚本与 App 已部署多项目（含 slot/暂停状态）
> ./splyra scripts pause -p <pkg> [--slot <s>]  # 软暂停该包名（或指定槽位）自动注入
> ./splyra scripts resume -p <pkg> [--slot <s>] # 恢复自动注入（重新推送也会自动恢复）
> ./splyra scripts rm -p <pkg> [--slot <s>]     # 彻底移除该包名（或指定槽位）RemoteFile 与 Android/media 部署
> ./splyra scripts clear --all                  # 清空全部 RemoteFile 与 Android/media 持久化脚本与项目
>
> # ② 查看与操作 App 内自建项目（支持 --json，双向流式读写）
> ./splyra projects list                        # 列出 App 内全部项目及部署状态
> ./splyra projects info <id> / files <id>      # 查看项目元数据、manifest 与文件清单
> ./splyra projects read <id> src/main.lua      # 直接读取项目文件内容（支持 -o <outFile>）
> ./splyra projects write <id> src/main.lua [localFile | --code "..."]
> ./splyra projects pull <id> [outDir]          # 拉取整项目到本地目录
> ./splyra projects push <localDir> [--id <id>] # 将本地目录同步/导入回 App 内项目
> ./splyra projects create <name> [-p <pkg>] [--template basic|ui|dex|il2cpp|sandbox]
> ./splyra projects deploy <id> [--launch]      # 部署注入项目（或直接运行 sandbox 项目）
> ./splyra projects rm <id> [--keep-deployments]
>
> # ③ /data/local/tmp 兜底路径（--tmp 模式或 RemoteFile/media 不可用时）
> adb shell rm -f /data/local/tmp/splyra_<pkg>.lua /data/local/tmp/splyra_<pkg>.luac
> ```
>
> **典型症状**：跑 `test_m2_lazy_and_scan.lua` / `test_m3_and_suggestions.lua` 时报
> `Dex must remain unloaded before session/cache`，但确认没调用过 Dex。这说明启动时执行了旧脚本并加载了 DexKit。
> 用 `adb logcat -d | grep -ci dexkit` 验证——正常应为 `0`，非 0 就是有残留脚本。
> **只清 `/data/local/tmp` 是不够的**，RemoteFile 里的脚本优先级更高，很容易漏。


> `Kernel.watchHw(..., { allThreads = true })` 通过 Bionic `opendir/readdir` 枚举 `/proc/self/task`，返回句柄可检查 `allThreadsComplete` 与 `threadsSkipped`。部分内核因缺少安全获取/释放 task 引用的 API 会跳过存量线程并记录 WARN；新线程继承路径仍生效。目录打开/读取失败或未枚举到有效 TID 时返回 `nil, err` 并回滚规则。
