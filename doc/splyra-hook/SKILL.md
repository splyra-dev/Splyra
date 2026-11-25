---
name: splyra-hook
description: Use this skill when writing or debugging Lua scripts for Splyra, an LSPosed-based Android dynamic hook framework driven by `./splyra` CLI over adb. Covers script lifecycle, Java/Native/Il2Cpp/Dex hook APIs, real-device test workflow, and log reading. Trigger when the user asks to hook an Android app method, dump dex members, patch native code, or run/test a `.lua` script on a connected device.
metadata:
  author: splyra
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

`-p <词>` 会依次在 **LSPosed 作用域** 和 **已安装应用列表** 中按「精确 -> 末段精确 -> 后缀 -> 子串」动态匹配真实包名（例如 `-p 0x5` 会自动匹配 `com.ad2001.frida0x5`）：

```bash
# 作用域或已安装列表唯一命中时可直接缩写
./splyra -p 0x5 -s my_test.lua
# 若同时安装多个相近后缀（如 foo0x5 与 bar0x5），CLI 会列出候选并报错提示你写更具体或完整包名
./splyra -p com.ad2001.frida0x5 -s my_test.lua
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
| `onNativeInit()` | 进程最早 | `Native.onLoad` / `Native.hook` / `Il2Cpp.perform` |
| `onPackageLoaded(param)` | 默认 ClassLoader 就绪，AppComponentFactory 之前 | 脱壳、拦截壳的 ClassLoader |
| `onPackageReady(param)` | 最终 ClassLoader 就绪（**最常用**） | Java 反射 / Hook，无需 `Java.perform` |
| `onApplicationCreate(app)` | Application.onCreate 之后 | 拿 Context、初始化 Ui 悬浮窗 |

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
| so 里的 native 函数 | `Native.symbol(mod, name):hook(...)` / `Native.attach` | §4 |
| Unity 游戏 | `Il2Cpp.perform(fn)` + `Il2Cpp.findClass` | §7 |
| `Dex.with(fn)` / `Dex.cached(...)` | §10 |
| 逆向自省与 Smali 反汇编 | `:info()`/`:summary()`/`:xrefs()`/`:smali()`/`:snippet()` | §10 |
| JSON / 加解密 / 安全文件读写 | `Json` / `Crypto` / `Fs` / `Native.hookRegisterNatives` | §11 |
| 悬浮窗 UI | `Ui.Overlay(...)` | §9 |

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

## 运行与查看日志

### 运行与抓日志（推荐组合）

```bash
adb logcat -c                                              # 清旧日志
./splyra -p com.example.app -s my_test.lua --no-log     # 推+拉起，不跟日志
sleep 8                                                     # 等进程起来跑完
adb logcat -d -s Splyra | tail -50 | sed 's/.*Splyra  : //'
```

用 `--no-log` + 事后 `adb logcat -d` 的好处：脚本崩了也能拿到完整日志；挂前台 logcat 会一直阻塞，得手动 Ctrl-C。

注意 `-s` 会 `force-stop` 再 `monkey` 拉起，**每次都是冷启动**，所以要给足 `sleep`（简单脚本 6~8 秒，跑 Dex 全量扫描给 15 秒以上）。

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
```
目标包必须已在作用域里，否则 hook 不生效。

### 持久化会话日志与其它常用命令

每次运行都会把本次完整日志自动落盘到目标应用目录（如 `/sdcard/Android/media/<pkg>/splyra_logs/*.log`），可用 `logs` 子命令直接查看、导出或清理：

```bash
./splyra logs                         # 列出设备上所有应用的持久日志摘要
./splyra logs show -p <pkg> -n 100    # 查看最新一次会话日志末尾 100 行（支持 -g 过滤）
./splyra logs pull -p <pkg> --all     # 拉取全部会话日志到本地
./splyra logs clean -p <pkg> --keep 3 # 仅保留最新 3 份，清理旧日志
./splyra -p <pkg> -s my_test.lua -r   # 热重载，不杀 App（改脚本快速迭代）
./splyra -p <pkg> -s my_test.lua -b   # 编译成 .luac 再推，启动更快
./splyra repl -p <pkg>                # 交互式 Lua 终端，可边试边调
./splyra eval -p <pkg> -f my_test.lua --timeout 120   # 向已运行进程单次注入（支持自定义超时）
./splyra eval --json -p <pkg> "return 1+1"            # AI/自动化脚本推荐：严格 JSON 输出
```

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

## 参考

全部在本 skill 的 `references/` 下，可直接读取：

- `references/api.md` — 完整 API 手册（写代码前必查）
- `references/cheatsheet.md` — 一页版 API 速查
- `references/test_selfcheck.lua` — Native/Sys/Log 基础自检
- `references/test_m1.lua` — Java 反射检索全量用例（33 项，含诊断分级）
- `references/test_find_api.lua` — Java findMethod/findField/findConstructor 继承链用例（39 项）
- `references/test_dex.lua` — Dex 模块全量用例（93 项）
- `references/test_m2_lazy_and_scan.lua` — Dex 惰性加载、全 APK 检索、交叉引用、内存 DEX（19 项）
- `references/test_m2_warm_cache.lua` — 热缓存零 DexKit 加载验证（两阶段运行）
- `references/test_m3_and_suggestions.lua` — Json/Crypto/Fs/smali/xrefs/分页/自动失效（22 项）
- `references/test_splyra_cli.py` — CLI 单元测试（10 项，含注入防护/中文路径/JSON 输出）
- `references/examples/0x*_exp.lua` — 各 FridaLabs 小目标的实战脚本

### 测试脚本的运行方式

`test_m*.lua` 是 REPL 注入风格（顶层 `return` 字符串结果），用 `eval` 跑：

```bash
# 无副作用的用例
./splyra eval -p <pkg> -f references/test_m3_and_suggestions.lua

# 需要干净进程的用例（Dex 惰性加载类）：先重启，再 eval
adb shell am force-stop <pkg>
adb shell monkey -p <pkg> -c android.intent.category.LAUNCHER 1
sleep 8
./splyra eval -p <pkg> -f references/test_m2_lazy_and_scan.lua

# 热缓存用例需要两阶段（首次写入，重启后验证）
./splyra eval -p <pkg> -f references/test_m2_warm_cache.lua   # 第 1 次：写入
# 重启 App
./splyra eval -p <pkg> -f references/test_m2_warm_cache.lua   # 第 2 次：热命中零加载

# CLI 单测（无需设备）
python3 references/test_splyra_cli.py
```

> 注意：`-s` 推送的脚本若留在 `/data/local/tmp/splyra_<pkg>.lua`，**下次启动进程时会自动执行**。测完记得 `adb shell rm -f /data/local/tmp/splyra_<pkg>.lua`，否则会干扰后续的「惰性加载」类断言。
