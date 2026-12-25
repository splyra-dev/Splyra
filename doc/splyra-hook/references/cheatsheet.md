# Splyra API 一页速查

只列高频项。完整签名与语义一律查 `references/api.md`。

## CLI

```bash
./splyra doctor [-p <pkg>]                      # 环境自检：adb/luajit/设备/su/模块/LSPosed/作用域
./splyra --version                              # CLI 版本（与 APK 版本相互独立）
./splyra update                                 # 检查 GitHub 各通道最新版本（--apply 更新 CLI / --stub 更新 Stub）
./splyra update --app                           # ADB 直连更新手机端 Splyra App（SHA-256 校验，--force 可降级/重装）
./splyra uninstall --dry-run                    # 预览清理 ~/.splyra 缓存（--cache-only / --keep-keystore / -y）
./splyra compile a.lua -o a.luac                # 离线编译 LuaJIT 字节码（不连接设备）
./splyra info                                   # 框架/作用域/已附加进程
./splyra -p <pkg> -s a.lua                      # 推 + 重启 + 跟日志
./splyra -p <pkg> -s a.lua --no-log             # 推 + 重启，自己抓日志（推荐）
./splyra -p <pkg> -s a.lua -b                   # 编译 .luac 再推（自动匹配目标 ABI 位宽）
./splyra -p <pkg> -s a.lua -b --arch 32         # 显式指定 32 位，与目标 ABI 冲突会拒绝
./splyra -p <pkg> -s a.lua -r                   # 模块热重载（仅更新模块 APK 后有效，不重跑 Lua）
./splyra -p <pkg> -s a.lua --force              # 跳过作用域/ABI 预检（慎用）
./splyra init my-mod                            # 生成项目骨架 + LuaLS 补全
./splyra -P ./my-mod [-b]                       # 打包运行 .sly 项目（RemoteFile -> --media -> --tmp）
./splyra watch -p <pkg> -s hook.lua             # 保存即 Soft Reset 热重载（免杀重启 App；也支持 -P <dir>）
./splyra build ./my-mod [--debug-sign --install] # 打包为独立模块 APK（支持 --page/--launcher-icon/--keystore/--ext/--sly）
./splyra -p <pkg> -s a.lua --media              # 走 /sdcard/Android/media/<pkg>/.splyra/（需 adb shell 可写该目录）
./splyra -p <pkg> -s a.lua --tmp                # 强制用 /data/local/tmp 而非 RemoteFile / media
./splyra repl -p <pkg>                          # 交互式 Lua 终端
./splyra eval -p <pkg> -f a.lua                 # 向已运行进程注入（改脚本后热跑用这个）
./splyra eval -p <pkg> "return 1+1" --timeout 30
./splyra eval --json -p <pkg> "return 1+1"      # 严格单行 JSON，AI/自动化推荐
./splyra scope add <pkg>                        # 加入 LSPosed 作用域
./splyra logs show -p <pkg> -n 100              # 会话日志末尾 100 行（完整原文）
./splyra logs pull -p <pkg> --all               # 拉取全部会话日志
./splyra logs clean -p <pkg> --keep 3           # 仅保留最近 3 份
./splyra scripts                                # 查看持久化脚本 + App 已部署多项目（含 slot）
./splyra scripts pause -p <pkg> [--slot <s>]    # 软暂停自动注入（可精确到单个项目槽位）
./splyra scripts resume -p <pkg> [--slot <s>]   # 恢复自动注入
./splyra scripts rm -p <pkg> [--slot <s>]       # 清理指定包/槽位（或 clear --all 全部清理）
./splyra projects list / info <id> / files <id> # 查看 App 内自建项目与文件清单
./splyra projects read <id> src/main.lua        # 读取 App 项目文件（write 支持本地文件或 --code）
./splyra projects pull <id> [dir] / push <dir>  # 双向同步 App 项目与本地目录
./splyra projects create <name> [-p <pkg>] / deploy <id> [--launch] / rm <id>
./splyra log -t Splyra,MyTag                    # 跟踪多 tag
```

**`-p` 支持动态匹配**：按「精确 → 末段精确 → 后缀 → 子串」在 LSPosed 作用域与已安装列表中查找，`-p notes` 会命中 `com.miui.notes`。多候选时会列出并报错，此时写全名。

**预检**：`-s`/`push` 在推脚本和 `force-stop` 前会校验「已安装」+「在作用域内」，不通过直接中止（退出码 1）。

**退出码**：统一 `0` 成功 / `1` 失败，`--json` 与非 JSON 一致。

## 读日志

```bash
adb logcat -c
./splyra -p <pkg> -s a.lua --no-log; sleep 8
adb logcat -d -s Splyra | tail -50 | sed 's/.*Splyra  : //'
adb logcat -d -s Splyra | grep "\[mytag\]"
```

所有 `print`/`Log.*` 输出 tag 恒为 **`Splyra`**。

截断标记对照：
- `... [truncated]` → 环形缓冲单条超 512 B
- `... [logcat truncated; see session .log]` → logcat 单条超 ~940 B，完整内容在会话 `.log`
- 出现 `\0` → 原文含 NUL 字节，已转义（正常）

长文本 / hexdump / 大 JSON 一律用 `./splyra logs show` 看，别依赖 logcat。

## 死循环保护

`eval` 带指令计数看门狗（约 2 亿条 VM 指令）：

```
eval aborted: exceeded 200M Lua VM instructions (possible infinite loop)
```

看到它说明代码有死循环，不是连接问题。中止后 JIT 与 hook 会自动还原，可立即再 eval。

## 生命周期

```lua
function onNativeInit()            end   -- 最早，Native/Il2Cpp
function onPackageLoaded(param)    end   -- 默认 CL，脱壳
function onPackageReady(param)     end   -- 最终 CL，Java Hook 主入口
function onApplicationCreate(app)  end   -- 拿 Context / Ui
function onPageCreate(activity)    end   -- 独立模块设置页（src/page.lua + Ui.Page）
function onPageResume()            end   -- 设置页回到前台
function onPageDestroy()           end   -- 设置页销毁
```

`onPackageReady` 里不需要 `Java.perform`。

## 独立模块设置页（src/page.lua）

```lua
local Ui = require("Ui")
local sw
function onPageCreate(activity)
    sw = Ui.state(false, "my_sw")        -- 带 key 才持久化
    Ui.Page(function()
        Ui.Text("设置"):bold()
        Ui.Switch("开关", sw, function(v) Log.i("ui", v) end)
    end)                                  -- :theme/:accent/:bg 可全省略
end
```

```bash
./splyra build ./my-mod --debug-sign    # 打包独立模块
./splyra build ./my-mod --no-page       # 强制原生信息页
```

页面进程**能**：`require` 包内模块、`Bundle.loadDex/loadSo`、`Log/Sys/Json/Crypto/Fs`。
页面进程**不能**：`Java.use(...):hook()`、`Native.hook`、`Il2Cpp`（无注入环境）。
设置页改行为 → `Ui.state` 写配置 → 目标进程 `main.lua` 读出来再 Hook。

## Java

```lua
local Java = require("Java")

local C = Java.use("com.x.MainActivity")
local c = C()                                  -- 构造
C.onResume:hook(function(chain) return chain:proceed() end)
C.isVip:replaceReturn(true)
C.check:hook(function(chain)
    Log.i("arg", chain.args[1])
    return chain:proceed()                     -- 原参数
    -- return chain:proceed(999)               -- 改参
end)
C.calc:invokeOrigin(obj, "abc")                -- 调原方法（绕过 hook）
C.onResume:deoptimize()                        -- 防内联
local h = C.foo:hook(fn); h:unhook()

-- 重载
C.overloadMethod:overload("int", "String"):hook(fn)
C["$init"]:overload("Context"):hook(fn)

-- 实例字段 / 方法（属性风格）
obj.mName = "x"; local v = obj.mName
obj.flag(1337)                                 -- 调用实例方法

-- 基础类型消歧
Java.int(1337); Java.long(1); Java.float(0.5)

-- 其他
Java.cast(o, C); Java.instanceOf(o, C)
Java.array("byte", 16)                          -- 或直接传入 Lua 字节串
Java.toBytes(byteArrOrBuf, [off], [len])        -- Java byte[] / ByteBuffer -> Lua 字节串
Java.fromBytes(luaStrOrTbl)                     -- -> Java byte[]（别名 Java.bytes）
Java.array("byte", luaStr)                      -- 直接由 Lua 字节串建 byte[]
-- Protobuf/Crypto/Log/Fs/Json/Native 都直通 byte[] / ByteBuffer，无需先 toBytes
Java.proxy({"java.lang.Runnable"}, function(m, args) end)
Java.topActivity(); Java.application(); Java.context()
Java.backtrace("tag")
Java.inspect(target, { raw = true })            -- 一键结构自省（继承链/接口/字段/方法）
Java.dumpViewTree({ visibleOnly = true })        -- View 树 + R.id + onClick 真实类名
Java.callSuper(obj, "java.lang.Object", "toString")  -- 非虚调用父类实现
m:trace({ args=true, retval=true, timing=true })     -- 方法追踪（入参/返回/微秒/线程）

-- 活跃实例与跨 ClassLoader
local a = Java.choose("com.example.MainActivity$1", 10)  -- 默认含子类/接口实现类
local v = a[1]["val$rand"]                               -- 字段名带 $ 用方括号
local t = Java.trackInstances("com.example.MainActivity$1") -- 纯 Java 兜底追踪器
local cls, loader = Java.tryUseAny("com.example.Hidden")     -- 跨全部 Loader 找类（useAny 找不到时抛错）
local loaders = Java.enumerateClassLoaders()

-- Soft Reset / 热重载
Splyra.hooks(); Splyra.unhookAll(); Splyra.reset()             -- 一键清理旧状态
C:hook(fn); h:unhook()                                        -- 常规 Hook 生命周期

Java.loadDex("/data/local/tmp/extra.dex")      -- 动态加 DexClassLoader（支持 { parent, nativeLibDir }）
Java.loadDexBytes(dexBytes, [parent])          -- InMemoryDexClassLoader 免落盘

-- .sly 多文件项目（Bundle，无需手动路径管理）
local Bundle = require("Bundle")
Bundle.read("assets/config.json")              -- 读取包内字节
Bundle.extract("assets/config.json")           -- SHA256 缓存释放到应用私有 code_cache
local cl, p = Bundle.loadDex("demo.dex")       -- 0444 只读释放并加载 DEX（或 { inMemory = true }）
local mod = Bundle.loadSo("libdemo.so")        -- 自动匹配 Sys.abi() 并 dlopen 返回 Module
```

## Java 反射检索（§8.6）

```lua
local m = C:findMethod({
    name = "setVisibility",
    returnType = "void",
    params = { "int" },
    modifiers = "public !static",
    superclass = true,              -- false | true | "interfaces"
})
m:hook(fn)                          -- 直接链式 hook

C:findMethods({ name = "regex:^get(Text|Visibility)$", paramCount = { min = 0, max = 1 } })
C:findConstructors({ "Context", ".." })
C:findConstructor({ params = {} })
C:findField({ name = "mContext", superclass = true })
C:tryFindField({ name = "mContext" })   -- 找不到返回 nil，不抛错
```

```lua
-- name: "exact" | "regex:..." | "lua:..." | function(s) return bool end
-- returnType/type: "String" | "Context" | "int[]" | "regex:..." | "lua:..."
-- params: {} | "*" | ".." | {"Context","*"}
-- paramCount: 2 | { min = 1, max = 3 } | { 1, 3 }
-- modifiers: "private !static !synthetic !bridge final" | "package" | 位掩码
-- isStatic, annotations, where = function(m) ... end
-- optional = true | index = -1 | last = true
```

失败时会抛结构化诊断（`Filter breakdown` / `narrowed to 0 here!` / `where [!]` / `Last non-empty candidates`）。

## Native

```lua
local Native = require("Native")

Native.module("libtarget.so")
Native.base("libfoo.so")
Native.symbol("libc.so", "strlen")
Native.maps("/data/app")
Native.onLoad("libgame.so", function(mod) ... end)

-- 签名 hook：不调 orig 即完全替换
Native.symbol("libc.so", "strcmp"):hook("int (*)(const char*, const char*)", function(orig, a, b)
    if ffi.string(a) == "666666" then return 0 end
    return orig(a, b)
end)

-- 无签名 hook（Frida 风格；ARM64 全寄存器保全，可用于 Flutter/Dart AOT & Blutter）
Native.attach("libc.so", "strcmp", {
    onEnter = function(args, ctx) ctx.s1 = args:cstr(0); ctx.sp = ctx:reg("x15") end,
    onLeave = function(retval, ctx) retval:replace(0) end,
})
-- Blutter 常用别名：ctx:reg("dart_sp"|"null"|"thr"|"pp"|"heap") / ctx:setReg(reg, v) / ctx:regs()

Native.gotHook("libtarget.so", "strlen", sig, fake)   -- 只改 .got
Native.hooks()                                        -- 枚举活跃 hook
Native.resolve(addr)                                  -- 地址反查模块/符号
local props = Native.spoofProps({ ["ro.build.version.release"] = "99" })
-- 仅拦截当前进程 Bionic __system_property_get；props:unhook() 恢复
```

## Ptr

```lua
local p = Native.base("libx.so")
p:add(0x100) / p + 0x100
p:readU8/u16/u32/u64/uPtr(off)
p:readCString(off) / p:readString(off)
p:writeU32(off, v)
p:hex(32) / p:hexdump(32)
p:scan(size, "7F 45 4C 46")
p:patchHex("1F 20 03 D5"):modify()
p:call("int (*)(void)")                              -- 无参
p:call("int (*)(const char*)", "abc")
p:offset(0x28):nop()
```

## Il2Cpp（Unity）

```lua
local Il2Cpp = require("Il2Cpp")
Il2Cpp.perform(function()
    local img = Il2Cpp.image("Assembly-CSharp")       -- 可省略 .dll，大小写不敏感
    local Player = img:class("Game", "Player")        -- 或 Il2Cpp.class("Game.Player")
    local m = Player:method("get_HP", 0)              -- (方法名, 参数个数)
    m:mock(9999)                                      -- 常量/函数替换返回值（不改 .text）
end)
```

详细见 api.md §7（`Il2Cpp.findClass` / `Class:findMethod` 均不存在，请用 `Il2Cpp.class` / `Il2Cpp.image(...):class` + `Class:method`）。

## Dex（§10）

```lua
local Dex = require("Dex")           -- Java.dex 等价

Dex.isLoaded()                       -- false 表示 libdexkit.so 未加载
local h = Dex.hookDynamicLoad(function(info)    -- 拦截 DexClassLoader/PathClassLoader/InMemoryDexClassLoader/DexFile
  print(info.kind, info.path, info.bufferCount)
end)
h:count(); h:unhook()                          -- 组合句柄
Dex.open() / Dex.with(function(d) ... end)
Dex.close() / Dex.closeAll()
Dex.class("Lcom/x/Y;")
Dex.method("Lcom/x/Y;->flag(I)V")    -- 必须完整方法描述符
Dex.field("Lcom/x/Y;->t1:Landroid/widget/TextView;")

-- 版本感知缓存（命中时不加载 .so）
local r = Dex.cached("key_v1", function(d)
    return { m = d:findMethod({ usingStrings = { "vip_fail" }, returnType = "boolean" }) }
end)
r.m:hook(fn)

Dex.clearCache("key") / Dex.clearCache() / Dex.cacheInfo()
Dex.exportDex("/data/data/<pkg>/out")
Dex.findClass / findMethod / findField / tryFind* / batchFind*
```

```lua
-- 查询条件
-- packages, excludePackages, ignorePackagesCase, inClasses, inMethods, inFields
-- name/className/superClass: "exact" | "starts:" | "ends:" | "contains:" | "regex:" | "eq:"/"=" | 前缀 "i:"
-- modifiers, accessFlags, isStatic
-- returnType / type, params, paramCount
-- usingStrings, usingNumbers ("long:10001" / "float:0.5"), usingFields
-- invokes, callers, readers, writers
-- opCodes ({ "iget-object", "invoke-virtual" } 或 opcode 数字)
-- annotations, allOf/anyOf/noneOf, where, index(可负) / last / optional
```

`batchFind*` 的 `groups` 匹配的是 **DEX 字符串常量**，不是类名。

```lua
local r = Dex.cached("k", fn) ; r.m:toJava()    -- 离线转 Java 对象
```

## Json / Crypto / Fs

```lua
local Json = require("Json")
Json.encode(v, { pretty = true, indent = 2 })
Json.decode(s, { keepNull = true })    -- 默认 null -> nil
Json.tryDecode(s)                      -- -> (val | nil, err)
Json.null; Json.array()                -- 空表强制编码为 []

local Crypto = require("Crypto")
Crypto.md5/sha1/sha256/sha512(s, [raw]) -- raw=true 返回字节，默认小写 hex
Crypto.hmacSha256(key, msg, [raw])
Crypto.crc32(s)
Crypto.hexEncode(s) / Crypto.hexDecode(s)
Crypto.base64Encode(s, [urlSafe]) / Crypto.base64Decode(s, [urlSafe])
Crypto.randomBytes(n)
Crypto.aesEncrypt(key, plain, { mode="cbc|ecb|ctr|gcm", iv=..., aad=..., padding="pkcs7|none" })
Crypto.aesDecrypt(key, ct, { mode=..., iv=..., tag=..., aad=... })  -- -> (plain | nil, err)

local Fs = require("Fs")   -- 走 Linux syscall，免疫 libc Hook 递归
Fs.read/readBytes(p) / Fs.write(p, d) / Fs.append(p, d)
Fs.exists/isFile/isDir(p) / Fs.stat(p)
Fs.mkdir(p, [recursive=true]) / Fs.remove(p) / Fs.rename(a, b) / Fs.list(dir)
```

## 压缩与 Protobuf（§11.2 / §11.9）

```lua
local Crypto = require("Crypto")
local gz = Crypto.gzip(data)                    -- RFC 1952 gzip
local raw = Crypto.gunzip(gz)                   -- 64MB 解压上限防炸弹
local z = Crypto.deflate(data)                  -- 默认 zlib；传 true 走 raw deflate
local back = Crypto.inflate(z)                  -- 自动回退 raw deflate

local Protobuf = require("Protobuf")            -- Protobuf/Crypto/Log.hex/Fs.write/Json.decode 均直通 byte[] / ByteBuffer
Protobuf.isProtobuf(data)                       -- 启发式判定
print(Protobuf.format(data))                    -- protoc --decode_raw 风格
local d = Protobuf.decodeRaw(data, { recursive = true, maxDepth = 8 })
```

## Native 内存 ELF 转储

```lua
local bytes = Native.dumpModule("libfoo.so")    -- 返回字节串（自动修复 ELF 头/PHDR）
Native.dumpModule("libfoo.so", "/data/data/<pkg>/files/dump.so")  -- 写应用私有目录
local mod = Native.module("libfoo.so")
mod:dump({ fromDisk = true })                   -- 直接转储磁盘原文件
```

## Native.hookRegisterNatives

```lua
Native.hookRegisterNatives(function(clsName, entries, rc)
    for _, e in ipairs(entries) do
        -- e = { name, sig, signature, fnPtr, resolved }
    end
end, { filter = "com.example" })
-- 不传 cb 时自动打印 .so + offset
```

## Dex 自省与 smali

```lua
local m = Dex.method("Lcom/x/Y;->flag(I)V")   -- 离线，不加载 .so
m:smali({ maxLines = 60 })       -- maxLines <= 0 输出全部
m:info({ smali = true })         -- 结构化自省
m:summary()                      -- 极简摘要
m:snippet({ maxLines = 30 })
m:xrefs({ limit = 20 })          -- callers/invokes/usingStrings/...

Dex.cached(key, fn)                                   -- 自动按 fn 字节码哈希失效
Dex.cached(key, { version = "v1" }, fn)               -- 显式版本
Dex.cached(key, { autoInvalidate = false }, fn)       -- 关闭字节码哈希
d:findMethods({ packages = {...}, limit = 20, offset = 0 })  -- 分页
Dex.setDefaultLimit(50) / Dex.getDefaultLimit()
```

## CLI --json

```bash
./splyra doctor --json | jq '.summary'
./splyra info --json | jq '.scope'
./splyra eval --json -p <pkg> "return 1+1" | jq -r '.output'
./splyra logs list --json
```

## Log / Sys

```lua
local Log = require("Log")
Log.v/d/i/w/e(...)              -- 多参数自动 tostring + 空格拼接
Log.setTag("T")                 -- 仅改正文前缀风格的 tag（实际输出仍归 Splyra）
Log.hex(ptr, 64) / Log.hexdump(...)
Log.hexString(ptr, 16)
Log.getFile() / Log.setFile(false)
Log.enableCrashCapture({ trap = false, maxFrames = 8 }) -- 按需开启 L3 Native 致命信号捕获（默认关闭）
Log.disableCrashCapture() / Log.isCrashCaptureEnabled()
Log.dump(val)

local Sys = require("Sys")
Sys.packageName() / Sys.processName() / Sys.pid() / Sys.tid()
Sys.arch() / Sys.abi() / Sys.sdkInt()
Sys.prop("ro.build.version.sdk")
Sys.async(fn, 500)              -- 后台线程延时（优先于 Sys.sleep）
Sys.onMain(fn)                  -- 主线程
Sys.backtrace(16)
Sys.lastError()                 -- 启动期脚本报错
```

## 全局

```lua
dump(value)                     -- 美化打印（循环引用安全）
print(...)                      -- 输出到 Splyra tag + REPL 缓冲
Splyra.runtimeMode()            -- "inject" | "sandbox"（宿主本地实验室模式）
Splyra.plugins()                -- 列出原生插件状态 (Emu / Ebpf / Trace / 自定义 .so)
Splyra.loadPlugin(name, [path]) -- 显式加载 C ABI v1 插件；缺失时返回 isAvailable()==false 桩表
-- CLI 插件管理: ./splyra plugin list | ./splyra plugin install emu|<path.so|zip> | ./splyra plugin remove emu
```

## 脚本骨架

```lua
local Java = require("Java")
local Log  = require("Log")
local TAG  = "[mytag]"

function onPackageReady(param)
    Log.i(TAG, "start pkg=", param.packageName)
    local ok, err = pcall(function()
        -- 逻辑
    end)
    if not ok then Log.e(TAG, "异常:", err) end
end
```

> **Windows**：仓库根的 `splyra.bat` 会自动探测 `py -3` / `python` / `python3`，CMD / PowerShell 里把上面的 `./splyra` 换成 `.\splyra` 即可；也可从 GitHub Releases 下载免 Python 的 `splyra-windows-x64.exe`。参数与行为完全一致，输出统一按 UTF-8 解码。

## 屏幕控件吸管（Ui Inspector）

```lua
local Ui = require("Ui")
Ui.trackViewCreation(true)           -- 可选：采集新建 View 创建堆栈
local handle = Ui.startInspector(function(info)
    print("picked:", info.className, info.id, info.onClick)
end)
-- 三层面板：精准控制（父/子/上/下一个）→ View 详情（px/dp/属性/隐藏移除/转PNG）→ 调用堆栈
Ui.isInspectorActive()               -- 同步就绪状态（start 后立即可为 true）
Ui.stopInspector()                   -- 或 handle:stop()
Ui.InspectorButton("拾取控件")        -- 应用内放置一个启动按钮
```

`Splyra.reset()` / `Ui.closeAll()` 会自动清理吸管。

## Native JNI / ARM64 反汇编 / 内存断点

```lua
local Native = require("Native")
Native.jniList("String")                         -- 枚举 JNINativeInterface 槽位
local jaddr = Native.jniAddr("FindClass")        -- 获取 JNI 函数指针
local jh = Native.hookJni("FindClass", function(args) Log.i("FindClass:", args:cstr(1)) end)
print(Native.disasm(addr, { count = 24, stopAtRet = true }))  -- ARM64 反汇编 + dladdr 符号注释
local wh = Native.watch(dataPtr, { size = 4, mode = "w" }, function(ev)
    print(string.format("hit#%d pc=%s (%s)", ev.hit, tostring(ev.pc), ev.insn or ""))
end)
wh:hits(); wh:unhook()
local ww = Native.watchWrite(dataPtr, { size = 4, backend = "auto" }, cb) -- 优先 KPM watchHw，不可用自动降级 pageguard
local Syscall = require("Syscall")                 -- 免 Root/非 KPM seccomp-bpf + SIGSYS 拦内联 svc #0
local sh = Syscall.hook("openat", function(ctx) if (ctx:argStr(1) or ""):find("frida") then return -2 end return ctx:proceed() end)
Syscall.hidePath("magisk"); Syscall.raw(56, -100, "/data/local/tmp/ok", 0, 0)

-- ffi 分配的可写内存：用 cast 转指针，直接 Native.ptr(buf) 会报 invalid pointer/address
local ffi = require("ffi")
local buf = ffi.new("uint32_t[4]")
local w = require("Native").ptr(ffi.cast("void*", buf)):watch({ size = 4, mode = "w", once = true },
  function(ev) print(ev.hit, ev.pc, ev.insn) end)
buf[0] = 0x12345678   -- 触发 hits=1，回调给出 insn=str w6,[x0]
w:unhook()
```

## Kernel (KPM 内核桥接)

```lua
local Kernel = require("Kernel")
-- 先判断 Kernel.isAvailable()（独立打包 APK 无 Token 时返回 false / 其余接口返回 nil, err，不会崩溃）
-- 多应用并发上限：16 UIDs / 8 rings (cap 512) / 64 hide / 32 redir / 32 maps / 32 fdHide / 16 uname / 64 sc / 16 hwbp
-- 时机：反检测与 Syscall 放 onNativeInit() 越早越好；readMem/writeMem/patch*/scanMem/watchHw 放 Native.onLoad("libxxx.so", ...) 内
Kernel.isAvailable() / Kernel.ping() / Kernel.diag() -- diag 返回 brpSlots/wrpSlots/mdscrEl1/hooks/32条logs
Kernel.hidePath("frida")                         -- openat/openat2/stat/statx/access/readlink/inotify/getdents64
Kernel.redirectPath("/data/x", "/data/y")        -- 内核态路径重定向（联动 readlinkat("/proc/*/fd/*") 返回原路径）
Kernel.hideMaps({ "frida", "lsposed" })          -- /proc/*/maps/smaps/mountinfo 实时过滤
Kernel.hideFd("frida") / Kernel.unhideFd("frida") -- 隐藏 /proc/*/fd/<n> 目录项与 readlinkat 链接目标
Kernel.spoofUname({ release = "5.15.74", scope = "uid" }) -- __NR_uname 伪装（scope="uid" 可作用于子 Shell/多进程）
Kernel.hideTracerPid(true)                       -- 返回统一 HookHandle，支持 :enable() / Ui.HookSwitch
Kernel.blockPtrace(true)                         -- PTRACE_TRACEME->0, ATTACH/SEIZE->-EPERM
Kernel.blockSelfKill(true, { blockExitGroup = false })
Kernel.traceSyscall({ "openat", "execve" }, function(ev) print(ev.str, ev.pc, ev.ret) end, { matchArg = 0, matchVal = -100 })
Kernel.hookSyscall("openat", { match = "su", skip = true, ret = -2 }) -- 多条规则同号互不覆盖
Kernel.pollEvents(64)                            -- 必须省略/nil 或传入 1..64 整数
Kernel.ringStats()                               -- -> { dropped, pending, capacity=512 }
Kernel.readMem(addr, len, [{ pid }])             -- 无痕内核内存读（支持 FOLL_FORCE）
Kernel.writeMem(addr, data, [{ pid, force }])    -- 无痕内存写 + flush_icache（保持 r-xp）
Kernel.patchBytes(addr, "\x1f\x20\x03\xd5")      -- 无痕 COW 原始二进制补丁（写 16 进制文本请用 patchHex(addr, "1F 20 03 D5")）
Kernel.patchHex(addr, "1F 20 03 D5")             -- 无痕 COW 十六进制补丁（同样提供 nop/retBool/retInt）
Kernel.scanMem("libfoo.so", "FD 7B ?? A9", { limit = 64 }) -- FOLL_FORCE 扫描（未指定 perms 时含 ---p 段）
Kernel.watchHw(addr, { mode="x"|"w"|"r"|"rw", size=4, allThreads=true, once=true, setRegs={x0=1,pc="lr"} }, cb)
-- allThreads 会枚举 /proc/self/task 存量 TID；枚举失败/空结果返回 nil, err 并回滚
Kernel.watchExit({ threads=false, persistUid=true }, function(ev) print(ev.tgid, ev.signalName, ev.status) end) -- KPM v0.10.0+
Kernel.lastExits(16)                             -- 最近退出历史（最新在前，KPM v0.10.0+）
Kernel.listRules() / Kernel.clear([{ allUid = true }])

-- 无注入 Pure-KPM 代理自省 (v0.9.0+, 宿主 Sandbox 内跨 UID 控制目标进程)
-- CLI: ./splyra kpm status | attach -p <pkg> --launch | eval -p <pkg> "..." | run -p <pkg> -s <file> | detach
Kernel.target() / Kernel.setTargetPid(pid)       -- 查询或切换默认目标 PID (readMem/watchHw/vmas 自动继承)
Kernel.pid([pkg]) / Kernel.pids([pkg]) / Kernel.waitProcess([pkg], [timeoutMs])
Kernel.vmas([pid]) / Kernel.modules([pid])       -- 宿主 Root 读 /proc/<pid>/maps (目标内零 syscall)
local m = assert(Kernel.waitModule("libtarget.so", 10000)) -- 等待模块加载; mod:symbol() 远程读 ELF64 导出表
local fn = assert(m:symbol("check_sig"))
Kernel.retBool(fn, true)                         -- 无痕 COW 跨进程篡改，无需注入任何 .so / 无需 LSPosed
```

## 可直接运行的示例脚本

```text
references/examples/kpm_recipes.lua     -- KPM/Kernel：诊断、反检测、trace/hook、setArgs、补丁、硬件断点、内存读写
references/examples/syscall_recipes.lua -- Syscall：hidePath、回调/数值过滤、raw、HookHandle 切换、watchWrite 路由
```

运行方式：`./splyra eval -p <pkg> -f references/examples/<file>.lua`（在 skill 包目录内）。
