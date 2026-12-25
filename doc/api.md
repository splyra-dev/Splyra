# Splyra Lua API 参考手册

本文档覆盖 Splyra 引擎的全部全局函数、内置模块（`Native`、`Log`、`Sys`、`Il2Cpp`、`Java`、`Ui`、`Dex`、`Json`、`Crypto`、`Protobuf`、`Fs`、`Bundle`、`Kernel`）、核心对象方法及 `splyra` 命令行用法。

---

## 目录

- [1. 快速开始与脚本生命周期](#1-快速开始与脚本生命周期)
- [2. splyra 命令行工具](#2-splyra-命令行工具)
  - [2.1 安全检查与退出码约定](#21-安全检查与退出码约定)
  - [2.2 版本](#22-版本)
  - [2.3 eval 死循环看门狗](#23-eval-死循环看门狗)
- [3. 全局函数](#3-全局函数)
  - [3.1 `dump(value, [opts_or_depth])`](#dumpvalue-opts_or_depth---string)
- [4. Native 模块 (`require("Native")`)](#4-native-模块-requirenative)
  - [4.1 模块与地址解析](#41-模块与地址解析)
  - [4.2 Hook、Attach、GOT Hook 与主动调用](#42-hookattachgot-hook-与主动调用)
  - [4.3 内存读写、权限、扫描与 Patch](#43-内存读写权限扫描与-patch)
  - [4.4 Ptr 对象](#44-ptr-对象)
  - [4.5 Module 对象](#45-module-对象)
  - [4.6 HookHandle 对象](#46-hookhandle-对象)
  - [4.7 AttachArgs / AttachCtx / AttachRetval 对象](#47-attachargs--attachctx--attachretval-对象)
  - [4.8 MemoryPatch 对象](#48-memorypatch-对象)
  - [4.9 ResolvedAddr 对象](#49-resolvedaddr-对象)
- [5. Log 模块 (`require("Log")`)](#5-log-模块-requirelog)
  - [5.1 长日志与内嵌 NUL 的处理约定](#51-长日志与内嵌-nul-的处理约定)
- [6. Sys 模块 (`require("Sys")`)](#6-sys-模块-requiresys)
- [7. Il2Cpp 模块 (`require("Il2Cpp")`)](#7-il2cpp-模块-requireil2cpp)
  - [7.1 初始化、转储与全局查找](#71-初始化转储与全局查找)
  - [7.2 Class / Image / Field / Object 对象](#72-class--image--field--object-对象)
  - [7.3 Method 快捷补丁、Mock、Tracing 与调用](#73-method-快捷补丁mocktracing-与调用)
- [8. Java 模块 (`require("Java")`)](#8-java-模块-requirejava)
  - [8.1 黄金铁律（`.` 与 `:`）与核心模型](#81-黄金铁律-与-与核心模型)
  - [8.2 查找类、构造、读写与 Luaj++ 糖衣](#82-查找类构造读写与-luaj-糖衣)
  - [8.3 LibXposed API 102 Hook、重载与反内联](#83-libxposed-api-102-hook重载与反内联)
  - [8.4 工具函数（数组、Proxy、调用栈、上下文）](#84-工具函数数组proxy调用栈上下文)
  - [8.5 JavaClass / JavaMethod / JavaField / JavaInstance 与 HookHandle 参考](#85-javaclass--javamethod--javafield--javainstance-与-hookhandle-参考)
  - [8.6 高级模糊反射与继承链检索 (findMethod / findField / findConstructor)](#86-高级模糊反射与继承链检索-findmethod--findfield--findconstructor)
- [9. Ui 模块 (`require("Ui")`)](#9-ui-模块--零权限悬浮球与折叠面板-dsl)
  - [9.1 悬浮窗容器与定制 (`Ui.Overlay` / `Ui.Window`)](#91-悬浮窗容器与定制-uioverlay--uiwindow)
  - [9.2 响应式状态、布局控件与修饰器](#92-响应式状态布局控件与修饰器)
  - [9.3 逆向专用组件、表声明逃生舱与快捷键急救](#93-逆向专用组件表声明逃生舱与快捷键急救)
  - [9.4 独立模块设置页 (`Ui.Page`)](#94-独立模块设置页-uipage)
- [10. Dex 模块 (`require("Dex")` / `Java.dex`)](#10-dex-模块-requiredex--javadex)
  - [10.1 惰性加载、会话管理、内存 DEX 与版本感知缓存](#101-惰性加载会话管理内存-dex-与版本感知缓存)
  - [10.2 查询条件 DSL (`findClass` / `findMethod` / `findField` / `batchFind*`)](#102-查询条件-dsl-findclass--findmethod--findfield--batchfind)
  - [10.3 `DexClass` / `DexMethod` / `DexField` 结果对象与交叉引用](#103-dexclass--dexmethod--dexfield-结果对象与交叉引用)
- [11. 内置实用工具模块与自省扩展 (`Json` / `Crypto` / `Fs` / `Native.hookRegisterNatives` / `Bundle`)](#11-内置实用工具模块与自省扩展-json--crypto--fs--nativehookregisternatives--bundle)
  - [11.1 `Json` 模块 (`require("Json")`)](#111-json-模块-requirejson)
  - [11.2 `Crypto` 模块 (`require("Crypto")`)](#112-crypto-模块-requirecrypto)
  - [11.3 `Fs` 模块 (`require("Fs")`)](#113-fs-模块-requirefs)
  - [11.4 `Native.hookRegisterNatives([cb], [opts])`](#114-nativehookregisternativescb-opts)
  - [11.5 自省、Smali 反汇编与交叉引用扩展](#115-自省smali-反汇编与交叉引用扩展)
  - [11.6 CLI 结构化输出 (`--json`)](#116-cli-结构化输出---json)
  - [11.7 `Bundle` 模块 (`require("Bundle")`) 与多文件 `.sly` 项目](#117-bundle-模块-requirebundle-与多文件-sly-项目)
  - [11.8 独立模块 APK 打包 (`./splyra build`)](#118-独立模块-apk-打包-splyra-build)
  - [11.9 `Protobuf` 模块 (`require("Protobuf")`)](#119-protobuf-模块-requireprotobuf)
  - [11.10 原生插件 C ABI v1 与宿主实验室 (`Host Sandbox`)](#1110-原生插件-c-abi-v1-与宿主实验室-host-sandbox)
  - [11.11 `Syscall` 模块 (`seccomp-bpf` 用户态内联 syscall 拦截)](#1111-syscall-模块-seccomp-bpf-用户态内联-syscall-拦截)
- [12. Kernel 模块 (`require("Kernel")`)](#12-kernel-模块-requirekernel)
  - [12.1 授权握手、生命周期隔离与适用前置](#121-授权握手生命周期隔离与适用前置)
  - [12.2 文件路径伪装、Maps 过滤与反反调试策略](#122-文件路径伪装maps-过滤与反反调试策略)
  - [12.3 通用 Syscall 追踪/拦截引擎与 RingBuffer 监控](#123-通用-syscall-追踪拦截引擎与-ringbuffer-监控)
  - [12.4 无痕内存读写与 ARM64 硬件断点](#124-无痕内存读写与-arm64-硬件断点)
  - [12.5 无注入 Pure-KPM 代理模式与远程自省](#125-无注入-pure-kpm-代理模式与远程自省)

---

## 1. 快速开始与脚本生命周期

Splyra 对应 LibXposed API 102 将 Native 与 Java 入口按实际加载阶段彻底拆开，按需定义对应全局回调即可：

| 入口回调 | 触发时机 | 参数 | 典型用途 |
| :--- | :--- | :--- | :--- |
| `onNativeInit()` | `onModuleLoaded`（进程最早阶段） | 无 | `Kernel` 反检测/Syscall 规则、`Native.onLoad`、`Native.hook`、`Il2Cpp.perform` |
| `onPackageLoaded(param)` | 主包 `onPackageLoaded`（默认 ClassLoader 已就绪、`AppComponentFactory` 之前，仅主包触发一次） | `{ packageName, isFirstPackage, defaultClassLoader, classLoader, appInfo }` | 壳/自定义 `AppComponentFactory` 拦截、早期系统类 Hook |
| `onPackageReady(param)` | 主包 `onPackageReady`（应用最终 `ClassLoader` 已就绪，仅主包触发一次；副包/插件包如 MIUI `contentcatcher` 走可选 `onSubPackageReady`） | `{ packageName, isFirstPackage, classLoader, defaultClassLoader, appInfo, appComponentFactory }` | **最常用 Java Hook 主入口**，直接 `Java.use(...)` 无需 `Java.perform` 或手写 `isFirstPackage` 判断 |
| `onApplicationCreate(app)` | `Application.onCreate()` 执行后 | `app`（`JavaInstance`） | 读取 `Context`/资源、初始化 UI 悬浮窗 |
| `onSystemServerStarting(param)` | `onSystemServerStarting`（仅系统进程） | `{ packageName = "android", classLoader }` | `system_server` 服务层 Hook |
| `onSubPackageReady(param)` | 副包/插件包（如 MIUI `contentcatcher`）加载完成；主包走 `onPackageReady` | 与 `onPackageReady` 相同 | 副进程/插件包内的 Java Hook |
| `onPageCreate(activity)` | 独立模块打开设置页且存在 `page` 脚本时 | `activity`（`JavaInstance`） | 初始化设置页自定义状态或额外窗口配置 |
| `onPageResume()` / `onPageDestroy()` | 独立模块设置页前后台切换 / 销毁 | `activity`（`JavaInstance`） | 刷新设置页状态或释放页面资源 |

```lua
local Native = require("Native")
local Java = require("Java")
local Log = require("Log")

-- Native 阶段入口
function onNativeInit()
    Native.onLoad("libtarget.so", function(mod)
        mod:hook("check", "int (*)(void*)", function(orig, arg)
            return 1
        end)
    end)
end

-- Java 阶段入口（ClassLoader 已就绪，无需 Java.perform 包装，也无需判断 isFirstPackage）
function onPackageReady(param)
    local User = Java.use("com.game.UserInfo")
    User.isVip:replaceReturn(true)
end
```

- 全局 `print(...)` 已重绑定：同时输出到 Android Logcat（Tag `Splyra`）以及当前 REPL 会话输出，并在内部开启 `libc` 防递归守卫。
- 脚本若在加载阶段或 `onNativeInit()` 中发生报错，错误信息可通过 `Sys.lastError()` 读取，且进入 `./splyra repl` 时会自动提示。

---

## 2. splyra 命令行工具

| 命令 | 说明 |
| :--- | :--- |
| `./splyra init <dir> [--template basic\|ui\|dex\|il2cpp] [-p <pkg>]` | 创建标准化 Splyra 项目目录（含 `splyra.json`、`.luarc.json` 与 LuaLS 类型提示） |
| `./splyra -P <dir>` | 将项目目录打包为 `.sly`（ZIP STORE 动静分离）推送运行，支持 `require` 多文件与 `Bundle` 资源，加 `-b` 批量编译 `.luac` |
| `./splyra build <dir>` | 将项目打包为**独立可安装的 Xposed 模块 APK**（自动改写包名/名称/版本/描述/图标/作用域、按需裁剪 `DexKit`、16KB 对齐并签名）；加 `--sly` 仅产出单文件 `.sly` |
| `./splyra -p 0x8 -l debug.lua` | 推送脚本（首选 `RemoteFile` 流式直写 -> 自动回退 `Android/media/<pkg>/.splyra/` -> `/data/local/tmp`；可显式 `--media` 或 `--tmp`），强停并拉起目标 |
| `./splyra -p 0x8 -l debug.lua -b` | 推送前先用宿主机 LuaJIT 编译为 `.luac`（启动更快）。**未指定 `--arch` 时自动按目标 ABI 选择 32/64 位**；显式 `--arch` 或预编译 `.luac` 的 FR2 头与目标 ABI 冲突时直接拒绝执行，`--force` 可跳过 |
| `./splyra -p 0x8 -l debug.lua -r` | 触发 LSPosed API 102 **模块热重载**（不杀 App）。注意：这仅适用于**更新 Splyra 模块 APK 后**让新代码生效，不会重新执行 Lua 脚本；失败或框架返回 `UNSUPPORTED` 时退出码为 1。若要在不重启 App 的前提下执行新脚本，请用 `splyra eval -p <pkg> -f <script.lua>`，或去掉 `-r` 冷重启 |
| `./splyra repl -p 0x8` | 通过按进程隔离的抽象域 Unix 套接字 `@splyra_ipc_<processName>` 连接交互式 LuaJIT REPL（无 `-p` 时回退主进程全局 `@splyra_repl`） |
| `./splyra repl -p <pkg> -l my_test.lua` | 推脚本、重启目标并进入交互式 REPL，同时实时滚动打印后台 Logcat |
| `./splyra repl --no-log` | 进入 REPL 但关闭后台实时日志输出 |
| `./splyra watch -p <pkg> -s hook.lua` / `-P <dir>` | **脚本保存自动热重载**：监听本地 `.lua` 或多文件项目目录，保存后自动执行 `Splyra.reloadScript` / `reloadProject`（先 Soft Reset 清理旧 Hook/Patch/Overlay/定时任务再重跑并重触发生命周期），全程免强杀重启 App；可选 `--no-log`、`--push`、`--interval` |
| `./splyra eval -p <pkg> "return require('Sys').pid()"` | 按包 IPC 向指定运行中目标进程发送 Lua 表达式求值并打印结果（也可 `./splyra -e "..."`） |
| `./splyra eval -p <pkg> -f my_test.lua` | 单次执行本地 Lua 文件并回显输出 |
| `./splyra log -c -t Splyra` | 清空缓冲区并监听指定 Tag 日志 |
| `./splyra scope list` / `scope add <pkg>` | 查看或申请将包名加入 LSPosed 模块作用域 |
| `./splyra info` | 查看模块版本、作用域及运行中的目标进程 |
| `./splyra --version` | 打印 CLI 版本号（如 `splyra 1.2.0`） |
| `./splyra doctor [-p <pkg>]` | 环境自检：宿主机 adb/luajit、设备连接、su、模块安装、LSPosed 激活、作用域；带 `-p` 时额外检查目标 ABI、IPC 套接字与已部署脚本 |
| `./splyra logs list/show/pull/clean -p <pkg>` | 持久化会话日志管理：列出 / 查看末尾若干行 / 拉取到本地 / 按保留份数清理 |
| `./splyra scripts` | 查看并管理持久化托管脚本（覆盖 `RemoteFile` 与 `Android/media`，支持 `list` / `pause` / `resume` / `rm` / `clear`、`--media`、`--all`、`--json`） |
| `./splyra compile <src> [-o <dst>] [--arch 32\|64]` | 离线用宿主机 LuaJIT 把 `.lua` 编译为 `.luac`（不连接设备） |
| `./splyra update [--check] [--apply] [--stub] [--app] [--json]` | 检查 GitHub Releases 各通道（CLI / 引擎 / Skill / LuaLS 存根）最新版本；`--apply` 校验 SHA-256 后原地更新 CLI，`--stub` 下载最新 Stub 壳到 `~/.splyra/stub/`，`--app` 校验 SHA-256 后通过 ADB 直接安装/升级手机端 Splyra App |
| `./splyra check-update` | `update` 的别名，仅做版本检查 |
| `./splyra uninstall [--dry-run] [--cache-only] [--keep-keystore] [-y] [--json]` | 清理 `~/.splyra/` 缓存与本机独立 CLI；默认保留签名文件、在 Git 仓库内保护源码不被删除 |

**Windows**：仓库根目录的 `splyra.bat` 会依次探测 `py -3` → `python` → `python3`，PowerShell / CMD 里直接用 `.\splyra ...` 即可；GitHub Releases 另提供免 Python 的 `splyra-windows-x64.exe`。两者与 Unix 下的 `./splyra` 接受完全相同的参数。CLI 内部统一以 UTF-8（替换非法字节）解码子进程输出，不依赖系统区域设置。

**`update` 说明**：默认只检查，不修改任何文件；`--apply` 在 Git 仓库内默认拒绝覆盖源码，需显式 `--force`；`--app` 需要已连接的 ADB 设备，签名不一致时 CLI 会给出明确提示，`--force` 可强制重装/降级；所有下载都会先用 Release 里的 `SHA256SUMS.txt` 校验再落盘。默认检查时若设备在线，还会额外探测手机端 `com.kulipai.splyra` 的已安装版本并与远端 `v*` Release 对比（离线时静默降级，不报错）。

**手机端应用内打包**：Splyra App 的「项目 → 打包独立 APK」使用同一套 `:stub` 壳在设备上完成重打包与签名，无需 PC / Gradle：

- **Stub 模板**：可从 GitHub Releases 在线下载最新 `Splyra-stub-*.apk`（`SHA256SUMS.txt` 校验），也可从本地导入任意版本 `.apk`；模板保存在 `filesDir/stub_templates/`，可随时切换或删除。
- **签名**：内置纯 Kotlin X.509 v3 自签证书生成与持久化 PKCS12 密钥，使用 `apksig` 执行 v1/v2/v3 签名并用 `ApkVerifier` 二次校验；正式发布仍建议用 CLI 的 `--keystore` 走自己的正式密钥。
- **产物**：与 CLI `splyra build` 等价——重写包名 / authority / 名称 / 描述 / 图标 / 作用域、`LauncherAlias` 开关、DexKit 按需裁剪、`.so` 16KB 页对齐，打包后可直接安装 / 分享 / 另存为。

**`uninstall` 说明**：`--dry-run` 只预览将删除的条目与体积；`--cache-only` 仅清缓存保留 CLI；`--keep-keystore` 保留 `keystore.properties` 与 `*.jks` / `*.keystore`；同样在 Git 仓库内默认不删源码，需 `--force`。

### 2.1 安全检查与退出码约定

**三档脚本投递通道**（`-s` / `push` / `-P` 共用，优先级从高到低；高优先级写入成功后会自动清理低优先级位置的旧文件，避免启动时加载到过期脚本）：

| 通道 | 触发方式 | 落地位置 | 适用场景 |
| :--- | :--- | :--- | :--- |
| Tier 1 RemoteFile | 默认首选 | LSPosed 托管文件（无真实路径） | 框架支持 `PROP_CAP_REMOTE`（`./splyra info` 显示 Supported） |
| Tier 2 Android/media | Tier 1 不可用时自动回退，或显式 `--media` | `/sdcard/Android/media/<pkg>/.splyra/`（自动放 `.nomedia`） | 写入依赖 adb shell 对目标目录的写权限；模块还需能读该路径。注意 SAF 授权不参与此通道 |
| Tier 3 /data/local/tmp | Tier 1/2 均失败，或显式 `--tmp` / `--dest` | `/data/local/tmp/splyra_<pkg>.lua` 等 | 兜底调试 |

> `--media` 与 `--tmp` 互斥；`--media` 必须指定 `-p`。注意 Tier 2 能否被目标进程读到，取决于模块自身对该外部目录的读取权限——写入成功不等于目标进程可加载，失败时日志会体现为未加载任何启动脚本。

> **持久化与软暂停**：`push` / `-P` 推入 `RemoteFile` 或 `Android/media` 的脚本会在目标应用冷启动时自动加载。如需临时关闭某个包名的自动注入又保留已推送包与 `res.sly` 缓存，可执行 `./splyra scripts pause -p <pkg>`（对应写入 `splyra_disabled_<pkg>` 或 `Android/media/<pkg>/.splyra/.disabled`，在 App「项目 -> 已部署」页也有同步开关）；用 `./splyra scripts resume -p <pkg>` 恢复，或重新推送时自动恢复。

在推送脚本与 `am force-stop` **之前**，CLI 会依次校验：

1. **目标是否已安装**（`pm path`）—— 未安装直接中止，避免误杀无关进程
2. **是否在 LSPosed 作用域内** —— 未授权时提示 `./splyra scope add <pkg>` 并中止，避免推送脚本残留

两者均可通过 `--force` 显式跳过（`push`/`eval` 的 `--force` 只跳过 ABI 校验）。

**退出码统一为 `0` 成功 / `1` 失败**，且 `--json` 模式与非 JSON 模式一致。以下情况均返回 1：

- Lua 执行报错、执行超时、连接目标失败
- `-f` 指定的脚本文件不存在
- 推送失败
- `run` / `reload` / `info` / `scope` / `logs show|pull` 异常路径

### 2.2 版本

CLI 与模块 APK 各自独立发版，二者**没有版本对应关系**，可任意组合使用。

| 组件 | 获取版本方式 |
| :--- | :--- |
| CLI | `./splyra --version`（如 `splyra 1.2.0`） |
| 模块 APK | `./splyra info`、`./splyra doctor`，或 Android 设置里的应用详情 |

> 引擎不再暴露 `Native.VERSION`。脚本中需要判断能力时，请用 `Sys.sdkInt()`、`Java.xposedInfo()`，或直接探测目标 API 是否存在（如 `if Native.gotHook then ... end`），不要依赖版本号比较。

### 2.3 eval 死循环看门狗

`eval` 执行期间会临时关闭 LuaJIT 的 JIT 编译并挂载指令计数钩子（步长 100 万条、上限 200 次 = **约 2 亿条 VM 指令**）。超过阈值时主动中止并报错：

```
eval aborted: exceeded 200M Lua VM instructions (possible infinite loop)
```

钩子退出后会恢复 JIT 引擎与原有 hook，同一进程可立即继续执行后续 eval。这使 `--timeout`（默认 60s）不再是死循环的唯一防线——纯计算型死循环通常在 1~2 秒内被拦下，且不会污染 VM 状态。

REPL 内置指令：`.hooks`（查看所有层活跃 Hook 与 Patch）、`.unhook all`（一键摘除全部活跃 Hook）、`.reset`（执行 Soft Reset）、`.views [filter]`（导出当前界面 View 树）、`.cl`（枚举全部 ClassLoader）、`.file <path>`（加载本地脚本执行）、`.log [n]`（查看最近 `n` 条日志）、`.reload [pkg]`（模块热重载）、`.help`、`.exit`。且 REPL 返回值遇到普通 `table` 时会自动调用 `dump(val, 3)` 做摘要展示（上限 `2048 B`）。

---

## 3. 全局函数

### `dump(value, [opts_or_depth]) -> string`
将任意 Lua 值（table、数组、嵌套表、`Module`、`Ptr`、字符串等）格式化为带缩进、键排序及循环引用检测的字符串。
- `opts_or_depth`：传数字表示最大递归深度（默认 `6`），或传配置表 `{ depth = 4, indent = 2 }`。

```lua
local s = dump({ a = 1, arr = { 10, 20, 30 }, mod = Native.module("libc.so") })
print(s)
```

### 全局会话注册表与热重载 (`Splyra`)
引擎自动把 `Java`、`Native`（含 `hook`/`attach`/`gotHook`/`hookRegisterNatives`）、`Il2Cpp`（`hookVTable`）、`MemoryPatch` 与 `Ui.Overlay` 收入全局 `Splyra` 会话表：
- `Splyra.hooks() -> table[]`：列出所有活跃条目（`{ id, kind, target, enabled }`）
- `Splyra.unhookAll() -> integer`：永久摘除所有活跃 Hook 并返回数量
- `Splyra.onReset(fn)`：注册自定义清理函数（在下次 `Soft Reset` 时优先执行）
- `Splyra.reset() -> { hooks, patches, overlays, onLoads }`：执行一次 **Soft Reset**（取消挂起 `Sys.async`、`Native` `onLoad` 监听、全部活跃 Hook、已应用 `MemoryPatch`、打开中的 `Ui.Overlay`、用户模块缓存与生命周期回调，并按注册逆序触发外部插件 `register_reset_cb`）
- `Splyra.runtimeMode() -> "inject" | "sandbox"`：返回当前运行时模式（注入目标进程为 `"inject"`，宿主本地实验室为 `"sandbox"`）
- `Splyra.plugins() -> SplyraPluginInfo[]`：列出预置及已加载的原生插件信息（`moduleName`, `pluginId`, `version`, `abiVersion`, `loaded`, `available`, `installed`, `source`, `path`, `error`）
- `Splyra.loadPlugin(modName, [explicitPath]) -> table`：按模块名（如 `"Emu"` / `"Dummy"`）或显式 `.so` 路径懒加载原生 C ABI 插件；未安装或加载失败时返回安全降级桩表（`mod.isAvailable() == false`）
- `Splyra.reloadScript(code, [chunkName])` / `Splyra.reloadProject(filesTbl, [entry])`：`splyra watch` 底层调用的增量热重载原语

---

## 4. Native 模块 (`require("Native")`)

### 4.1 模块与地址解析

| 函数 | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Native.onLoad(pattern, cb, [immediate=true])` | 监听动态库加载，回调签名 `cb(mod)`。`immediate=true` 时若目标库已在内存中会立即触发一次回调 | 无 |
| `Native.module(name)` | 按后缀或文件名查找已加载模块 | `Module \| nil` |
| `Native.dumpModule(nameOrMod, [outPathOrOpts])` | 安全转储内存（或 `fromDisk=true` 磁盘）ELF 模块到文件或二进制串，默认自动修复 `e_shoff` 与 PHDR `p_offset`/`p_filesz` | `table \| bytes, info` |
| `Native.modules([filter])` | 枚举进程内已加载 ELF 模块（按路径子串可选过滤） | `Module[]` |
| `Native.base(name, [offset])` | 获取模块基址并可选加上偏移 | `Ptr \| nil` |
| `Native.maps([filter])` | 解析 `/proc/self/maps`（可选路径子串过滤） | `MapEntry[]`（含 `start`, `endAddr`, `size`, `perms`, `path`） |
| `Native.symbol(mod_or_handle_or_nil, sym)` | 统一符号解析（缓存句柄 -> `dlopen(RTLD_NOLOAD)` -> 纯内存 ELF 符号表）；`Native.dlsym` 为兼容别名 | `Ptr \| nil` |
| `Native.dlopen(name, [noload=true])` | 获取缓存或 Bionic `soinfo` 不透明句柄（仅用于传给 `dlsym`，非内存地址） | `userdata \| nil` |
| `Native.resolve(addr)` | 通过 `dladdr` + `maps` 反查代码地址所属模块、偏移和符号 | `ResolvedAddr \| nil` |
| `Native.ptr(addr)` | 将整数、十六进制字符串 `"0x..."`、cdata 等包装为 `Ptr` 对象 | `Ptr` |

### 4.2 Hook、Attach、GOT Hook 与主动调用

| 函数 | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Native.hook(target, sig, fake, [guard_libc])` | 签名式替换 Hook；`sig` 可写 C 函数原型（如 `int(int)`），内部转换为 FFI 函数指针类型；`fake(orig, ...args)` 中不调 `orig` 即完全替换原函数 | `HookHandle` |
| `Native.hook(mod_name, sym, sig, fake, [guard_libc])` | 直接指定模块名与符号名安装签名 Hook（`sig` 使用 C 函数原型，如 `int(const char *, char *)`） | `HookHandle` |
| `Native.spoofProps(props)` | 在当前进程 Hook Bionic `libc.so::__system_property_get`，按属性名返回自定义值；`props` 为非空 `{ [name] = value }` 字符串表，单值最多 91 字节；返回标准 `HookHandle`，可 `unhook`/随 `Splyra.reset()` 清理 | `HookHandle \| nil, err` |
| `Native.attach(target, opts_or_fn, [guard_libc])` | 无签名 Frida 风格 Hook；`opts = { onEnter = fn(args, ctx), onLeave = fn(retval, ctx) }`，或直接传单个函数简写 `onEnter`。**原函数在全局 Lua 锁外执行**（支持 `arm64` / `x86_64`） | `HookHandle` |
| `Native.attach(mod_name, sym, opts_or_fn, [guard_libc])` | 按模块名 + 符号名安装 `attach` | `HookHandle` |
| `Native.gotHook(mod_name, sym, sig, fake, [guard_libc])` | 单模块 PLT/GOT Hook：仅改写目标模块自身的 `.got`/`.got.plt` 槽位，不修改目标函数 `.text` 代码段 | `HookHandle` |
| `Native.hookJni(name, cbOrOptsOrSig, [fakeOrGuard], [guard])` | 一键 Hook `JNINativeInterface` 函数（如 `"FindClass"`、`"NewStringUTF"`）；同时支持 Attach（函数 / `{ onEnter, onLeave }`）与签名式（`sig, fake`）两种写法，默认开启防递归守卫 | `HookHandle` |
| `Native.jniAddr(name)` / `Native.jniList([filter])` | 查询指定 JNI 函数表入口地址 / 按关键字枚举 `JNINativeInterface` 槽位 (`{ name, addr, index }`) | `Ptr \| table[]` |
| `Native.hooks()` | 枚举当前所有活跃的 `"hook"` / `"attach"` / `"got"` 槽位（含 `type`, `slot`, `target`, `enabled` 等） | `table[]` |
| `Native.call(target, sig, ...args)` | 单次主动调用原生函数；参数中若传入 `Ptr` 对象会自动转为 C 指针 | 原生返回值 |
| `Native.call(mod_name, sym, sig, ...args)` | 按模块名 + 符号名直接调用原生函数 | 原生返回值 |
| `Native.fn(target, sig)` / `Native.fn(mod_name, sym, sig)` | 缓存 `ffi.cast` 签名并返回可高频复用的 Lua 函数 | `function` |

> **属性伪装边界**：`Native.spoofProps` 仅覆盖进程内经过 `__system_property_get` 的读取，不改内核/全局属性，也不覆盖 `__system_property_read_callback`、Java 层缓存或直接 mmap 读取 prop_area；属性值表通过 Hook 回调逐次查找，会增加属性读取开销。
>
> 说明：`guard_libc` 省略时自动识别目标是否位于 `libc.so`；为 `true` 时会启用线程级防递归守卫，避免日志/FFI 内部调用 `strcmp`、`fopen` 等触发死循环。在 ARM64/x86_64 Android 下，`Native.hook` 回调里调用 `orig(...)` 与 `Native.attach` 一样会自动临时释放全局 Lua 锁并在返回后恢复，避免跨线程阻塞或死锁；回调内发生的 Lua 运行时异常均会对同源高频报错自动折叠节流（前 3 次全栈输出，第 4 次起提示折叠并在 5 秒窗口内汇总计数）。

### 4.3 内存读写、权限、扫描与 Patch

以下函数也可直接在 `Ptr` 实例上以冒号链式调用（`addr` 参数可为 `Ptr`、`number`、`"0x..."`、cdata 等）：

- **安全读取**（先检查映射与可读权限）：
  - `Native.readU8(addr)` / `readU16` / `readU32` / `readU64`
  - `Native.readS32(addr)` / `readS64` / `readFloat` / `readDouble`
  - `Native.readPtr(addr) -> Ptr | nil`
  - `Native.readBytes(addr, len) -> string | nil`（二进制 Lua string）
  - `Native.readCString(addr, [max_len=512]) -> string | nil`
- **安全写入与页保护**（`write*` 写入代码页时会自动临时 `mprotect` 加写权限并刷新指令缓存）：
  - `Native.writeU8(addr, val)` / `writeU16` / `writeU32` / `writeU64` / `writeFloat` / `writeDouble` -> `boolean`
  - `Native.writeBytes(addr, bytes_str) -> boolean`
  - `Native.protect(addr, len, prot) -> boolean`（`prot` 支持 `"rwx"`/`"rx"` 字符串或整数掩码）
- **Patch 工具**（所有快捷/十六进制 Patch 方法默认**立即生效**，并统一返回可随时 `:restore()` / `:modify()` 的 `MemoryPatch`）：
  - `Native.patchBytes(addr, bytes_str, [autoApply=true]) -> MemoryPatch | nil`（传 `autoApply = false` 可仅构造未应用补丁，稍后手动调 `:modify()` 或交给默认关闭的 `Ui.HookSwitch` 控制）
  - `Native.patchHex(addr, "90 90 ...", [autoApply=true]) -> MemoryPatch | nil`（默认立即应用，传 `autoApply = false` 可延迟生效）
  - `Native.nop(addr, [count=1]) -> MemoryPatch | nil`（立即应用对应架构 `NOP` 指令）
  - `Native.retBool(addr, [val=true]) -> MemoryPatch | nil`（立即应用返回 `true`/`false` 指令）
  - `Native.retInt(addr, val) -> MemoryPatch | nil`（立即应用返回整数指令；ARM32/Thumb 支持 `0..255`，ARM64 支持 32 位立即数）
- **特征码扫描、ARM64 反汇编与内存监控**：
  - `Native.scan("libfoo.so", "FF 03 ?? D1")`：扫描模块内首个 IDA 风格特征码匹配 -> `Ptr | nil`
  - `Native.scan(ptr, size, "FF 03 ?? D1")`：扫描指定区间首个匹配 -> `Ptr | nil`
  - `Native.scanAll("libfoo.so", "FF 03 ?? D1")`：返回模块内全部匹配 -> `Ptr[]`
  - `Native.scanMask(ptr, size, bytes, mask)`：按字节串 + 掩码（如 `"\x48\x8b\x00\x10"`, `"xx?x"`）扫描 -> `Ptr | nil`
  - `Native.disasm(addr, [countOrOpts])`（`ptr:disasm(...)`）：纯 Zig ARM64 反汇编；`opts = { count = 16, raw = false, annotate = true, stopAtRet = false, bytes = nil }`。默认输出带分支目标与符号注释的对齐文本；`raw = true` 返回 `{ addr, bytes, insn, mnemonic, operands, text, target, symbol }` 数组；传入 `bytes` 可离线反汇编任意二进制 ARM64 指令串
  - `Native.watch(addr, [sizeOrOpts], [cb])`（`ptr:watch(...)`，**实验性**）：基于页保护 `mprotect` + `SIGSEGV` 的内存监控断点；`opts = { size = pointerSize, mode = "w"|"r"|"rw", once = false, maxHits = 0, callback | onHit }`。命中时后台线程异步派发回调 `cb({ addr, faultAddr, pc, lr, tid, hit, size, mode, backend, resolved, insn })`（会在当前 Lua 执行让出全局锁后触发）；自动剥离 ARM64 MTE/TBI 高字节标签（传入 Scudo 等 MTE 高位地址 $> 2^{53}$ 时请用 `Native.ptr`、FFI cdata 或 `"0x..."` 字符串，勿用 `tonumber()` 以免 double 丢精度）。返回句柄支持 `:unhook()` / `:enable([bool])` / `:hits()` / `:rearm()` / `:backend()`（自动拒绝代码页、栈邻近页与引擎内部页，共享页误触发达阈值自动熔断，并随 `Splyra.reset()` 自动还原页权限）
  - `Native.watchWrite(addr, [sizeOrOpts], [cb])` / `Native.watchRead(addr, [sizeOrOpts], [cb])`（`ptr:watchWrite(...)` / `ptr:watchRead(...)`）：统一内存读写观察点高阶路由。默认 `backend = "auto"`：当 `Kernel.isAvailable()` 且硬件观察点可用、`size ∈ {1,2,4,8}` 且对齐时优先走 `Kernel.watchHw`（`ev.backend = "kpm"`），否则自动降级至 `Native.watch` 页保护（`ev.backend = "pageguard"`）；也可传 `{ backend = "kpm" | "pageguard", callback | onHit }` 显式锁定后端，支持 ARM64 MTE/TBI 标签地址（请以 `Native.ptr` / cdata / `"0x..."` 传入），返回统一 `HookHandle`（含 `:backend()`）

### 4.4 `Ptr` 对象

- **运算符**：
  - `ptr + offset` / `offset + ptr` -> 新 `Ptr`
  - `ptr - offset` -> 新 `Ptr`；`ptr1 - ptr2` -> 有符号差值整数
  - `ptr1 == ptr2` -> 比较地址是否相等
  - `tostring(ptr)` -> `"0x..."`
- **常用方法**：
  - `ptr:offset(off)`、`ptr:addr()`、`ptr:toInt()`、`ptr:isNull()`
  - `ptr:readU8()` ... `ptr:readCString([max])`、`ptr:writeU8(v)` ... `ptr:writeBytes(s)`、`ptr:protect(len, prot)`
  - `ptr:patchBytes(s, [autoApply=true])`、`ptr:patchHex(hex, [autoApply=true])`、`ptr:nop([count])`、`ptr:retBool([val])`、`ptr:retInt(val)`
  - `ptr:scan(size, pattern)`、`ptr:scanMask(size, bytes, mask)`
  - `ptr:hook(sig, fake, [guard])`、`ptr:attach(opts_or_fn, [guard])`
  - `ptr:call(sig, ...args)`、`ptr:fn(sig)`
  - `ptr:disasm([countOrOpts])`、`ptr:watch([sizeOrOpts], [cb])`、`ptr:watchWrite([sizeOrOpts], [cb])`、`ptr:watchRead([sizeOrOpts], [cb])`
  - `ptr:hex([len=64])`（等价于 `Log.hex(ptr, len)`）

### 4.5 `Module` 对象

- **属性字段**：`mod.name`（文件名）、`mod.path`（完整路径）、`mod.base`（`Ptr | nil`）、`mod.endAddr`（`Ptr | nil`）、`mod.size`（字节数）、`mod.handle`（linker 缓存句柄，可能为 `nil`）
- **方法**：
  - `mod:offset(off)` -> `mod.base + off`
  - `mod:symbol(sym_name)` -> `Ptr | nil`
  - `mod:exports([filter])` -> `{ { name, addr, size }, ... }`
  - `mod:imports([filter])` -> `{ { name, got, target }, ... }`
  - `mod:maps()` -> 该模块在 `/proc/self/maps` 中的映射段数组
  - `mod:dump([outPathOrOpts])` -> 同 `Native.dumpModule(mod, [outPathOrOpts])`
  - `mod:scan(pattern)` / `mod:scanAll(pattern)`
  - `mod:hook(sym_or_off_or_ptr, sig, fake, [guard])`
  - `mod:attach(sym_or_off_or_ptr, opts_or_fn, [guard])`
  - `mod:gotHook(sym_name, sig, fake, [guard])`
  - `mod:call(sym_or_off_or_ptr, sig, ...args)`
  - `mod:fn(sym_or_off_or_ptr, sig)`

### 4.6 `HookHandle` 对象

Splyra 全端（`Native` 的 `hook`/`attach`/`gotHook`、`Il2Cpp` 的 `mock`/`hookVTable`/`observe`/`trace`、`Java` 的 `hook`/`replaceReturn`/`nop`/`hookAll`、`Kernel` 的 `hidePath`/`redirectPath`/`hideMaps`/`hideTracerPid`/`blockPtrace`/`blockSelfKill`/`traceSyscall`/`hookSyscall`/`watchHw`）统一遵循同一套 `HookHandle` 契约，均可直接传给 `Ui.HookSwitch`：
- `h:enable([bool])`：不传参或传 `nil` 返回当前是否生效；传 `false` 临时摘除/旁路，传 `true` 重新激活（若已 `unhook()` 返回 `false`）
- `h:unhook() -> boolean`：永久解除钩子并释放槽位与引用
- `h:isEnabled() -> boolean`：返回是否处于激活态（未 `unhook` 且已启用）
- `h:isUnhooked() -> boolean`：返回是否已被永久摘除

### 4.7 `AttachArgs` / `AttachCtx` / `AttachRetval` 对象

> **注意（下标规则）**：`AttachArgs` 的寄存器/栈索引采用 **0 起始下标**（`args[0] .. args[15]` 对应 ARM64 `X0..X7` / `Q0..Q7` 与栈参；实例方法若未声明为 `static`，通常 `args[0]` 为 `this` 指针）。

在 `Native.attach(target, { onEnter = function(args, ctx) ... end, onLeave = function(retval, ctx) ... end })` 中使用：
- **`args`（仅在 `onEnter` 期间有效）**：
  - `args[0] .. args[15]`：读取参数寄存器与栈上参数，返回 `Ptr`（空指针返回 `0x0`）
  - `args[i] = val`（或 `args:set(i, val)`）：在进入原函数前改写参数（支持 `Ptr`、`number`、`boolean`）
  - `args:get(i)`：同 `args[i]`
  - `args:getFloat(i)` / `args:getDouble(i)`：读取浮点参数寄存器（`q0..q7` / `xmm0..xmm7`）
  - `args:setFloat(i, val)` / `args:setDouble(i, val)`：在进入原函数前修改浮点参数寄存器
  - `args:cstr(i)`：高速读取参数指向的 C 字符串（仅用 `msync` 按页校验，适合 `strcmp` 等高频 Hook）
- **`ctx`（单次调用在 `onEnter` 与 `onLeave` 间共享）**：
  - 任意自定义字段（如 `ctx.buf = args[1]`）
  - `ctx.returnAddress`：调用者返回地址 `Ptr`
  - `ctx:backtrace([max=16])`（仅 `onEnter` 内有效）：基于调用者 `LR + FP` 回溯完整调用链
  - `ctx:skip([retval=0])`（仅 `onEnter` 内有效）：跳过原函数执行并直接以指定值返回（若同时定义了 `onLeave`，会先走 `onLeave`）
  - `ctx:reg(idxOrName) -> Ptr | nil`（`ARM64` 在 `onEnter` 与 `onLeave` 均可用）：读取任意通用寄存器（`0..31`、`"x0"`..`"x30"`、`"sp"`/`"fp"`/`"lr"`，以及 Dart AOT / Blutter 别名 `"dart_sp"`=`x15`、`"null"`=`x22`、`"thr"`=`x26`、`"pp"`=`x27`、`"heap"`=`x28`）
  - `ctx:setReg(idxOrName, val) -> boolean`：改写通用寄存器（禁止写入 `x16`/`x17`/`sp`，`onLeave` 另保留 `x30`）
  - `ctx:regs() -> table<string, Ptr>`：返回全部 ARM64 寄存器快照 `{ x0..x30, sp, fp, lr }`
  - **Dart AOT / Blutter 支持说明**：ARM64 `Native.attach` 已完整保全/恢复 `x0..x15`、`x18..x29`、`q0..q7`（避免 `x15` Dart SP 与 `x22`/`x26`/`x27`/`x28` 被破坏），并在栈展开（如抛异常）时自动清理过期 `onLeave` 返回帧。Hook Flutter `libapp.so` 函数请统一使用 `Native.attach` 而非 `Native.hook`（`Native.hook` 在调用 `orig()` 时会受 LuaJIT VM 占用 `x19..x28` 影响）。

```lua
-- Flutter / Dart AOT (Blutter) 示例：读取 Dart 栈 (x15)、Object Pool (x27) 与 Heap Base (x28)
Native.attach(dartFnAddr, {
    onEnter = function(args, ctx)
        local dsp  = ctx:reg("dart_sp") -- x15
        local pp   = ctx:reg("pp")      -- x27 (Object Pool)
        local heap = ctx:reg("heap")    -- x28 (Compressed Pointer Base)
        Log.i("[Dart]", "x15=", tostring(dsp), "pp=", tostring(pp), "heap=", tostring(heap))
    end,
    onLeave = function(retval, ctx)
        Log.i("[DartRet]", tostring(retval), "x28=", tostring(ctx:reg("x28")))
    end
})
```
- **`retval`（仅在 `onLeave` 期间有效可修改）**：
  - `retval:replace(val)`：篡改整数/指针返回值寄存器
  - `retval:replaceFloat(val)` / `retval:replaceDouble(val)`：篡改单/双精度浮点返回值寄存器（`s0`/`d0` 或 `xmm0`）
  - `retval:toPtr()`、`retval:toInt()`、`retval:toInt32()`（有符号 32 位转换）、`retval:toFloat()`、`retval:toDouble()`、`retval:isNull()`、`retval:addr()`
  - `retval:readCString()`、`retval:hex([len=64])`

### 4.8 `MemoryPatch` 对象

- `p:modify() -> boolean`：应用补丁
- `p:restore() -> boolean`：还原原始字节
- `p:isApplied() -> boolean`：是否已应用

### 4.9 `ResolvedAddr` 对象

- 字段：`addr`（`Ptr`）、`module`、`path`、`base`（`Ptr | nil`）、`offset`、`symbol`、`symbolOffset`、`text`
- `tostring(resolved)` 返回 `text`

---

## 5. Log 模块 (`require("Log")`)

所有输出方法内部自带 `libc` 防递归守卫，并同时同步到 Logcat 与 REPL：

| 函数 | 说明 |
| :--- | :--- |
| `Log.v(...)` / `Log.d(...)` / `Log.i(...)` / `Log.w(...)` / `Log.e(...)` | 按对应日志等级输出多参数（自动 `tostring`，空格拼接） |
| `Log.setTag(tag)` / `Log.getTag()` | 设置/读取当前 Logcat Tag（长度 `1..63`，默认 `"Splyra"`） |
| `Log.getFile()` | 返回当前正在实时写入的会话日志文件路径（未启用或已关闭时返回 `nil`） |
| `Log.setFile(path_or_false)` | 手动切换日志输出文件路径，或传 `false`/`nil` 关闭本地文件写入 |
| `Log.dump(val, [opts_or_depth])` | 调用全局 `dump()` 并以 Debug 级别打印 |
| `Log.hex(ptr_or_bytes, [len=64])` / `Log.hexdump(...)` | 打印 16 字节/行经典 Hex + ASCII 转储（支持内存指针、Lua 字节串以及 Java `byte[]`/`ByteBuffer`，安全校验不可读地址） |
| `Log.hexString(ptr_or_bytes, [len=64])` | 仅返回格式化后的 hexdump 字符串（不自动打印），读取失败返回 `nil` |
| `Log.enableCrashCapture([opts])` | 按需启用 L3 Native 致命信号捕获（**默认关闭**）；`opts = { signals?: (string\|integer)[], trap?: boolean, maxFrames?: integer (0..16, 默认 8) }`；捕获后无锁直写当前 `.log`（含信号、fault_addr、PC/LR/SP/FP、寄存器与 `/proc/self/maps` 模块偏移）并恢复/转发原处理器至 `tombstoned` |
| `Log.disableCrashCapture()` | 关闭 Native 致命信号捕获并恢复此前保存的 `sigaction` 处理器，返回是否已执行关闭 |
| `Log.isCrashCaptureEnabled()` | 查询当前是否已启用 Native 致命信号捕获 |

> **自动会话日志持久化与异常/退出记录**：每次注入目标应用运行后，Splyra 会在引擎启动前（`onModuleLoaded` 提前同步建档，若不可写则在 `onPackageLoaded` / `onPackageReady` / `Application.onCreate` 自动重试）创建独立会话日志文件（优先 `/sdcard/Android/media/<pkg>/splyra_logs/YYYYMMDD_HHMMSS_pid<PID>.log`，不可写时回退 `dataDir/files/splyra_logs/`）。底层直接通过 Linux 系统调用实时落盘（防闪退丢日志且免疫 `libc.so` Hook 递归），并自动按时间顺序回放早启动日志；单目录最多保留最近 `30` 份历史日志，单文件上限 `16 MB`。
> - **L1（默认开启，低侵入）**：通过 Xposed Hook `Thread.dispatchUncaughtException`（不替换 `DefaultUncaughtExceptionHandler`）只读记录未捕获 Java 异常栈与 `Caused by` 链，无锁直写会话 `.log` 与 Logcat，随后原样放行给 App 与系统崩溃流程。
> - **L2（默认开启，零风险）**：Android 11+ 下次启动时自动通过 `ApplicationExitInfo` 回溯上次进程退出原因（`CRASH` / `CRASH_NATIVE` / `LOW_MEMORY` / `SIGNALED` / `ANR` / `FREEZER` 等、信号名与 PSS/RSS），以 `[W/SplyraExit]` 或 `[I/SplyraExit]` 写入新会话日志。
> - **L3（默认关闭，按需开启）**：`Log.enableCrashCapture()` 注册独立 `sigaltstack` + `SA_SIGINFO | SA_ONSTACK`（通过 Bionic `sigaction` / `libsigchain`，不抢 ART 空指针检测）；强反作弊目标可保持关闭以维持零 `sigaction` 暴露面。

### 5.1 长日志与内嵌 NUL 的处理约定

三个输出通道的容量不同，行为也不同，排查「日志显示不全」时按下表对照：

| 通道 | 容量 | 超限行为 |
| :--- | :--- | :--- |
| 会话 `.log` 文件 | 单文件 16 MB | **保留完整原文**，超限后停止写入并在末尾追加提示 |
| 环形缓冲（UI `Log` 面板） | 单条 2048 B | 截断并附加 `... [truncated]` |
| Logcat | 单条最大 3600 B | 超过 `3600 B` 时自动按换行边界分片连续输出（最多 64 片；全部原文同步写入会话 `.log` 文件） |

因此即便单条日志超过几 KB，也能直接在 Logcat 和会话日志文件中查看完整内容，完整会话历史仍可通过 `./splyra logs show -p <pkg>` 或 `logs pull` 取回。

`print()` 现改用动态缓冲（安全上限 `2 MB`），长文本与大对象在 REPL 和会话日志中均可完整输出，Logcat 同步自动分片。

**Hook 回调异常折叠**：Java / Native Hook 回调内若发生高频 Lua 异常，引擎按报错来源与堆栈前缀做节流：前 3 次打印完整报错，第 4 次提示进入折叠，之后每 5 秒（或每 1000 次）汇总输出一条计数摘要，避免刷爆日志或拖慢宿主。

**内嵌 NUL 字节**：字符串中出现 `\0`（例如从内存里读出的二进制数据）时，三个通道都会转义为字面量 `\0` 再输出，避免日志被 C 字符串语义提前截断。

---

## 6. Sys 模块 (`require("Sys")`)

| 函数 | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Sys.os()` | 操作系统名（`"android"` / `"linux"`） | `string` |
| `Sys.arch()` | Frida 风格架构名（`"arm64"` / `"arm"` / `"x64"` / `"ia32"`） | `string` |
| `Sys.abi()` | Android ABI 名（`"arm64-v8a"` / `"armeabi-v7a"` / `"x86_64"` / `"x86"`） | `string` |
| `Sys.pointerSize()` / `Sys.pageSize()` | 指针字节宽度（`8`/`4`）与系统页大小 | `integer` |
| `Sys.pid()` / `Sys.tid()` / `Sys.uid()` | 当前进程 PID、当前线程 TID、UID | `integer` |
| `Sys.processName()` | 进程名（优先 `/proc/self/cmdline`，早期启动阶段自动回退到 Xposed `param.processName`） | `string` |
| `Sys.packageName()` | 主包名（去掉 `:subproc` 后缀） | `string` |
| `Sys.sdkInt()` | Android SDK API 版本号（宿主机返回 `0`） | `integer` |
| `Sys.prop(key, [default=""])` | 读取 Android 系统属性（`__system_property_get`） | `string` |
| `Sys.getenv(name)` | 读取环境变量 | `string \| nil` |
| `Sys.timeMs()` | 单调递增时钟毫秒数（`CLOCK_MONOTONIC`） | `integer` |
| `Sys.timeUs()` | 单调递增时钟微秒数（`CLOCK_MONOTONIC`） | `number` |
| `Sys.sleep(ms)` | 当前线程休眠（**休眠期间会自动释放全局 Lua 锁**，不阻塞其他线程 Hook 与 REPL；但仍勿在 Android 主线程阻塞休眠） | 无 |
| `Sys.async(fn, [delay_ms=0])` | 在独立 Bionic 后台线程延时后加锁执行 `fn()`（也可用 `Sys.setTimeout` 别名） | `boolean` |
| `Sys.onMain(fn)` | 通过 `Looper.getMainLooper()` 投递到 Android 主线程执行 | `boolean`（失败返回 `false, err`） |
| `Sys.backtrace([max=16])` | 基于当前线程 FP 链回溯调用栈 | `ResolvedAddr[]` |
| `Sys.lastError()` | 获取最近一次启动脚本 / `onNativeInit()` 的报错信息 | `string \| nil` |

---

## 7. Il2Cpp 模块 (`require("Il2Cpp")`)

纯 Zig 实现的无侵入 Unity IL2CPP 运行时分析、一键静态/动态篡改、Metadata/C# 头文件转储与实例扫描模块（支持 Unity 2018 – Unity 6，符号查找优先走纯内存 ELF `.dynsym`/`.symtab` 解析以绕过 linker namespace 限制）。

```lua
local Il2Cpp = require("Il2Cpp")
local Log = require("Log")

Il2Cpp.perform(function()
    -- 1. 导出内存解密后的 global-metadata.dat 与 dump.cs
    Il2Cpp.dumpMetadata("/data/local/tmp/global-metadata.dat")
    Il2Cpp.dumpCs("/data/local/tmp/dump.cs")

    -- 2. 查找类、查看返回枚举可能值、动态/静态一键改返回值
    local cls = Il2Cpp.class("Game", "PlayerStats")
    local m = cls:method("GetGold")
    m:mock(999999) -- 不改 .text，动态替换返回值

    -- 3. 扫描活跃托管实例并读取/调用成员
    for _, inst in ipairs(cls:instances(10)) do
        Log.i("gold=", inst:get("gold"), "name=", inst:get("playerName"))
        inst:call("AddGold", 100)
    end
end)
```

### 7.1 初始化、转储与全局查找

| 函数 | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Il2Cpp.perform(fn, [opts_or_lib])` | 自动等待 `libil2cpp.so` 加载与 RootDomain 就绪后再异步执行 `fn()`；若已就绪则同步立即执行。`opts` 可传 `{ lib = "libil2cpp.so", timeoutMs = 30000 }` | 无（同步命中时透传 `fn()` 返回值） |
| `Il2Cpp.init([lib_name="libil2cpp.so"])` | 立即解析 `il2cpp_*` API 并检测 Domain 是否就绪（传 `"self"` 可解析当前进程导出符号） | `boolean` |
| `Il2Cpp.isReady()` | 当前是否已绑定就绪的 IL2CPP 运行时 | `boolean` |
| `Il2Cpp.modBase()` | 返回 `libil2cpp.so` 基址 | `Ptr \| nil` |
| `Il2Cpp.assemblies()` | 枚举所有已加载程序集（`Image` 对象数组） | `Image[]` |
| `Il2Cpp.image(name)` | 按镜像名查找（自动忽略 `.dll` 后缀与大小写，如 `"Assembly-CSharp"`） | `Image \| nil` |
| `Il2Cpp.class(ns_or_name, [name], [image_name])` | 查找类：支持 `Il2Cpp.class("Game.Player")`、`Il2Cpp.class("Game", "Player")` 或全局类名 | `Class \| nil` |
| `Il2Cpp.classes([image_or_filter])` | 枚举匹配镜像名或类名/命名空间子串的所有类 | `Class[]` |
| `Il2Cpp.object(ptr)` | 将裸指针包装为 `Il2CppObject` 便利对象 | `Object \| nil` |
| `Il2Cpp.objectNew(cls_ptr)` | 调用 `il2cpp_object_new` 分配托管对象裸指针 | `Ptr \| nil` |
| `Il2Cpp.choose(cls_or_name, [limit=64])` | 扫描 `rw-p` 匿名/堆内存（`obj[0] == klass`），不依赖 Unity 主线程返回活跃实例 | `Object[]` |
| `Il2Cpp.string(utf8)` | 调用 `il2cpp_string_new` 构造托管 `System.String*` | `Ptr \| nil` |
| `Il2Cpp.readString(ptr)` | 读取托管 `Il2CppString*` 转为 UTF-8 Lua 字符串 | `string \| nil` |
| `Il2Cpp.findMetadata()` | 在 `/proc/self/maps` 可读数据段中定位解密后的 `global-metadata.dat`（Magic `0xFAB11BAF`） | `{ addr, size, version, pathHint } \| nil` |
| `Il2Cpp.dumpMetadata(out_path)` | 从内存完整转储解密后的 `global-metadata.dat` 到指定路径 | `{ addr, size, version, pathHint, outPath } \| (nil, err)` |
| `Il2Cpp.dumpCs([out_path], [filter])` | 无需魔数完整，直接基于实时 IL2CPP 运行时生成 `dump.cs`（带 RVA/VA/字段偏移/Enum 值）；不传路径则返回字符串 | `string` / `(true, bytes)` / `(nil, err)` |

### 7.2 `Class` / `Image` / `Field` / `Object` 对象

- **`Image`**：属性 `name`、`filename`、`assembly`、`image`、`classCount`；方法 `img:class(ns_or_name, [name])`、`img:classes([filter])`。
- **`Class`**：属性 `ptr`、`name`、`namespace`、`fullName`、`imageName`、`parentPtr`、`flags`、`isEnum`、`isValueType`、`isInterface`、`instanceSize`；方法：
  - `cls:method(name, [argc])`、`cls:methods([filter])`
  - `cls:field(name)`、`cls:fields()`、`cls:static(name)`、`cls:setStatic(name, val)`
  - `cls:parent()`、`cls:new()`、`cls:instances([limit=64])`
  - `cls:enumValues()` -> `{ NAME = value, ... }`
  - `cls:dumpCs()` -> 单类 C# 声明文本
  - `cls:info([opts])` / `cls:summary([opts])` -> 紧凑自省表（`name`/`namespace`/`fullName`/`image`/`parent`/`fieldCount`/`methodCount` + 截断版 `fields`/`methods` + `truncated`），`opts = { limit }` 控制成员列表条数；适合终端打印与 AI 消费
  - `cls:trace([opts_or_filter])` -> 批量 Hook 类下所有非抽象方法，返回含 `handles` 与统一 `:enable([bool])`/`:isEnabled()`/`:unhook()`/`:isUnhooked()` 的组句柄
- **`Field`**：属性 `ptr`、`name`、`offset`、`flags`、`isStatic`、`isLiteral`、`isReadOnly`、`type`、`kind`、`enumValue`；方法 `f:get([obj])`、`f:set([obj,] val)`。
- **`Object`**：属性 `ptr`、`class`；方法 `obj:get(field_name)`、`obj:set(field_name, val)`、`obj:call(method_name, ...)`（均支持自动沿父类继承链查找）。

### 7.3 `Method` 快捷补丁、Mock、Tracing 与调用

`Method` 属性包含：`ptr`（`MethodInfo*`）、`va`（`methodPointer`）、`rva`、`name`、`flags`、`isStatic`、`isVirtual`、`isAbstract`、`paramCount`、`returnType`、`returnKind`、`isReturnEnum`、`params`。

| 方法 | 说明 |
| :--- | :--- |
| `m:retBool([val=true])` | 静态修改 `.text` 使方法直接返回布尔值，返回 `MemoryPatch`（可 `:restore()`） |
| `m:retInt(val)` | 静态修改 `.text` 使方法直接返回整数，返回 `MemoryPatch` |
| `m:nop()` | 静态在 `.text` 写入对应架构直接返回指令（`RET`/`C3`/`BX LR`），返回 `MemoryPatch` |
| `m:patchHex(hex, [autoApply=true])` | 静态写入自定义十六进制机器码，默认立即 `:modify()` 并返回 `MemoryPatch`（与 `Native.patchHex` 一致，传 `false` 可延迟生效） |
| `m:mock(val_or_fn)` | **不修改 `.text` 代码段**，返回统一 `HookHandle`（支持 `:enable(bool)`、`:isEnabled()`、`:unhook()`、`:isUnhooked()` 及直接绑定 `Ui.HookSwitch`）：<br>- 传**常量**（`bool`/`int`/`float`/`double`/`string`/`nil`）：在 `onEnter` 调用 `ctx:skip(...)` **直接跳过原函数体执行**并立即返回该常量（其中 `float32`/`float64` 会在 `onLeave` 写入 `s0`/`d0`/`xmm0` 浮点返回寄存器）；<br>- 传 **`function`**：`void` 方法在 `onEnter(args, ctx)` 执行（不跳过原体），有返回值方法在 `onLeave(retval, ctx)` 中回调（原函数体已执行，若回调返回非 `nil` 值则替换返回值）；<br>- 传 **`{ onEnter, onLeave }` 表**：直接透传给 `va:attach(...)` |
| `m:setPointer(new_ptr)` / `m:restorePointer()` | 直接改写 `MethodInfo->methodPointer` 指针（不修改 `.text`、不插跳板），适合拦截反射/虚表调用 |
| `m:hookVTable(sig, fake_fn)` | 在所属 `Il2CppClass` 尾部 VTable 槽位替换函数指针（`fake_fn(orig, ...)`），返回统一 `HookHandle`（含 `slot`, `orig`, `:enable([bool])`, `:isEnabled()`, `:unhook()`, `:isUnhooked()`） |
| `m:attach(opts_or_fn)` / `m:hook(sig, fake)` | 等价于在 `m.va` 上调用 `Native.attach` / `Native.hook` |
| `m:possibleReturns()` | 静态分析返回值可能空间（`bool` 返回 `{false, true}`，枚举自动展开 `enumValues()`，其余返回提示） |
| `m:observe([opts])` | 采样器：统计去重后的全部返回值，返回含 `values()`、`counts()` 及统一 `:enable([bool])`/`:isEnabled()`/`:unhook()`/`:isUnhooked()` 的句柄，`opts = { log = false, args = false, onValue = fn }` |
| `m:trace([opts])` | 等价于开启 `log = true, args = true` 的 `observe()`，实时打印调用者 `this` 与返回值 |
| `m:invoke(obj_or_nil, ...)` | 通过 `il2cpp_thread_attach` + `il2cpp_runtime_invoke` 线程安全反射调用，自动封送 `string`/原始类型并拆箱返回值 |
| `m:fn(sig)` / `m:call(sig, ...)` | 等价于 `m.va:fn(sig)` / `m.va:call(sig, ...)` 直调机器码入口 |

---

## 8. Java 模块 (`require("Java")`)

基于 **LibXposed API 102 + JNI GlobalRef 自动回收 (`__gc`) + 全局递归锁** 实现的 Java 反射桥接与 Hook 引擎。

### 8.1 黄金铁律（`.` 与 `:`）与核心模型

- **`.`（点号）= Java 世界**：访问 Java 静态属性/方法、实例字段/方法、Getter/Setter 属性简写，一律用 `.`（如 `list.add("a")`、`Toast.makeText(...)`）。若误写成 `list:add("a")`，底层防呆检测会给出明确提示。
- **`:`（冒号）= Splyra 引擎世界**：调用 Splyra 提供的元能力（Hook、重载、反内联、逃生反射等），一律用 `:`（如 `User.isVip:hook(...)`、`chain:proceed()`、`Cls:method("a")`）。

四大核心包装对象：`JavaClass`、`JavaMethod`、`JavaField`、`JavaInstance`（底层持有 `GlobalRef` 并在 Lua GC 时自动 `DeleteGlobalRef`）。

### 8.2 查找类、构造、读写与 Luaj++ 糖衣

```lua
local Java = require("Java")

-- 推荐：直接在 onPackageReady(param) 中写 Java 反射与 Hook，无需包裹 Java.perform() 或判断 isFirstPackage
function onPackageReady(param)
    local User = Java.use("com.game.UserInfo")
    local Toast, Button = Java.import("android.widget.Toast", "android.widget.Button")
    Java.import("android.widget.*") -- 通配符懒加载，通过 widget.TextView 访问

    -- 直接实例化 + 批量属性与事件监听器简写糖
    local btn = Button(Java.topActivity()) {
        text = "确认修改",
        enabled = true,
        onClick = function(v)
            Java.backtrace("BtnClick")
        end,
    }

    -- Getter / Setter / is 简写、私有字段直读、数组与集合 # / [idx]
    local t = btn.text          -- 自动走 getText()
    local act = btn.activated   -- 自动走 isActivated()
    local arr = Java.array("byte", { 0x48, 0x69 })
    print(#arr, arr[0])
end
```

> **注意（Java 数组/List 下标）**：访问 Java 数组和 `List` 元素（如 `arr[0]`、`list[0]`）沿用 Java 语义，采用 **0 起始下标**（`0 .. #arr - 1`）。

| API / 糖衣 | 说明 |
| :--- | :--- |
| `onPackageLoaded(param)` / `onPackageReady(param)` / `onApplicationCreate(app)` / `onSystemServerStarting(param)` | 全局 Java 生命周期入口（详见第 1 节）；`onPackageReady` 时默认 `ClassLoader` 已自动切换，可直接调用 `Java.use(...)` |
| `Java.perform(fn)` / `Java.performNow(fn)` | 兼容快捷封装（适合在 `onNativeInit()` 或 REPL 中使用：未就绪时自动排队等待 `onPackageReady`，已就绪则立即执行） |
| `Java.use(name, [loader])` / `Java.tryUse(...)` | 查找类（支持 `"int"`, `"byte[]"`, `"String"` 等简写；`tryUse` 找不到返回 `nil`） |
| `Java.import(...)` | 支持单个/多个类名导入，以及 `"pkg.*"` 懒加载包代理表 |
| `Java.classLoader()` / `Java.setClassLoader(loader)` / `Java.loadDex(path, [optDir])` | 读取、切换默认 `ClassLoader` 或通过 `DexClassLoader` 动态加载外部 DEX |
| `Java.new(cls, ...)` / `Cls(...)` | 智能重载匹配实例化对象（支持可变参数、显式类型与接口自动代理） |
| `Java.getField(obj, k)` / `Java.setField(obj, k, v)` / `Java.call(obj, k, ...)` | 同名碰撞时的逃生通道（同时也可使用 `Cls:field(k)` / `Cls:method(k, ...)`） |
| `Java.dumpFields(obj)` | 沿继承链导出现有对象全部实例字段值表 |
| `Java.int/long/float/double/short/byte/char/boolean(v)` | 显式基本类型包装，消除 `int` / `long` / `float` / `double` 重载歧义 |

### 8.3 LibXposed API 102 Hook、重载与反内联

> **注意（Hook 参数下标）**：`chain.args[1]`、`chain:arg(1)` 与 `param.args[1]` 均为标准 Lua 数组，采用 **1 起始下标**（第 1 个 Java 形参为 `[1]`，与 `Native.attach` 的 `0` 起始寄存器下标以及 Java 数组的 `0` 起始下标区分）。

```lua
-- 方式 A：API 102 拦截器链（1-indexed chain.args）
local h = User.buyItem:overload("int", "String"):hook(function(chain)
    print("购买 ID:", chain.args[1])
    local ok = chain:proceed(999, chain.args[2])
    return ok or true
end, { priority = 100, exceptionMode = "PROTECTIVE", id = "buy_hook" })

-- 方式 B：before / after 包装糖（param:skip(val) / param.result / param.throwable）
User.getNickname:hook({
    after = function(param)
        param.result = "[Splyra] " .. tostring(param.result)
    end,
})

-- 方式 C：一行流快捷糖与反内联 / Origin 调用
User.isVip:deoptimize()
local h2 = User.isVip:replaceReturn(true)
local h3 = User.verify:hookAll(function(chain) return true end)
local raw = User.calcSign:invokeOrigin(userObj, "abc")

-- 动态开关 / 热替换回调 / 永久摘除（与 Native / Il2Cpp 统一的 HookHandle 契约）
h:enable(false)                 -- 临时旁路直接走 chain:proceed()
h:enable(true)                  -- 恢复拦截
h2:replace(function(c) return false end)
h:unhook()
```

### 8.4 工具函数（数组、Proxy、调用栈、上下文）

| 函数 | 说明 |
| :--- | :--- |
| `Java.cast(obj, cls)` / `Java.instanceOf(obj, cls)` / `Java.classOf(obj)` | 类型检查、视角转换与反向获取 `JavaClass` |
| `Java.array(type, len_or_tbl)` / `Cls:array(...)` | 创建强类型 Java 数组（如 `"byte"`, `"String"`, `"android.view.View"`；`type=="byte"` 也支持直接传入 Lua 字节串） |
| `Java.toBytes(obj, [offset], [len])` | 将 Java `byte[]` 或 `java.nio.ByteBuffer`（无副作用读取 `remaining`）零损转为 Lua 二进制字节串（`offset` 从 0 开始） |
| `Java.fromBytes(data)` / `Java.bytes(data)` | 将 Lua 字节串、字节数组表或 `ByteBuffer` 转为 Java `byte[]` |
| `Java.proxy(ifaces, fn_or_tbl, [loader])` | `java.lang.reflect.Proxy` 动态代理（此外在调用方法或 `onClick=` 赋值时也可直接传 function / table 自动转代理） |
| `Java.backtrace([tag])` | 打印当前 Java 栈帧到 Logcat 并返回栈帧字符串数组 |
| `Java.enumerateClassLoaders()` | 枚举进程内全部活跃 `ClassLoader`（合并 `ActivityThread`/`LoadedApk`、父链与 ART 堆扫描结果） |
| `Java.tryUseAny(name, [opts])` / `Java.useAny(name, [opts])` | 自动跨全部活跃 `ClassLoader` 查找目标类，返回 `cls, loader`（`opts.setDefault = true` 时顺带切为默认 Loader） |
| `Java.choose(clsOrName, [opts_or_limit])` | 通过 ART JVMTI 扫描托管堆并返回活跃 `JavaInstance[]`（`opts` 支持 `limit=64`、`subclasses=true`、`onMatch(inst)`、`onComplete(list)`） |
| `Java.trackInstances(clsOrName, [opts])` | 纯 Java 构造器 Hook + `WeakReference` 活跃实例追踪器（跨版本兜底，支持 `:list()` / `:count()` / `:clear()` / `:unhook()`） |
| `Java.inspect(target, [opts])` | 一键自省 `JavaInstance` / `JavaClass` / 类名（继承链、接口、注解、构造、字段值与方法签名）；`opts` 支持 `maxFields`/`maxMethods`/`includeInherited`/`showValues`/`raw`/`print` |
| `Java.dumpViewTree([target,] [opts])` | 递归导出当前 `Activity` / 指定 `View` / 全部窗口的控件层级、`R.id`、可见性、坐标、文本与 `onClick`/`onTouch`/`onLongClick`/`onChecked` 真实类名；`opts` 支持 `maxDepth`/`visibleOnly`/`allWindows`/`fullNames`/`filter`/`print` |
| `Java.callSuper(obj, superClsOrName, methodName, ...)` | 封装 JNI `CallNonvirtual*Method`，跳过子类重写直接调用父类（或指定祖先类）实现；传 `nil` 默认直接父类 |
| `Java.application()` / `Java.topActivity()` / `Java.context()` | 自动通过 `ActivityLifecycleCallbacks` + `ActivityThread` 追踪宿主 `Application` 与顶层 `Activity` |
| `Java.synchronized(obj, fn)` | 基于 JNI `MonitorEnter` / `MonitorExit` 对任意 Java 对象加锁执行 |
| `Java.xposedInfo()` | 读取 LibXposed 框架名、API 版本、能力标志等元信息 |

#### 二进制互通：Lua 字节串 ⇄ Java `byte[]` / `ByteBuffer`

所有消费二进制数据的引擎模块都**直接接受** Lua 字节串、Java `byte[]` 与 `java.nio.ByteBuffer`，无需先手动转换：

| 模块 | 直通接口 |
| :--- | :--- |
| `Protobuf` | `decodeRaw` / `format`(`dump`) / `isProtobuf` |
| `Crypto` | `md5`/`sha1`/`sha256`/`sha512`/`hmac*`/`crc32`/`hex*`/`base64*`/`aesEncrypt`/`aesDecrypt`（含 `opts.iv`/`aad`/`tag`）/`gzip`/`gunzip`/`deflate`/`inflate` |
| `Log` | `hex` / `hexdump` / `hexString`（识别 Java 字节对象，不会误当内存地址解析） |
| `Fs` | `write` / `writeBytes` / `append` |
| `Json` | `decode` / `tryDecode`（解码 UTF-8 JSON 字节） |
| `Native` | `writeBytes` / `patchBytes` / `disasm(..., { bytes = ... })` |
| `Java` | `loadDexBytes` / `Java.array("byte", data)` |

方向转换用 `Java.toBytes(obj, [offset], [len])`（Java → Lua，`ByteBuffer` 走 `duplicate()` 无副作用读取，不移动原 `position()`）与 `Java.fromBytes(data)`（Lua → Java `byte[]`，也接受字节整数表）。

> 典型陷阱：从 Java 侧拿到的 `byte[]` 在日志里显示为 `[B@4a2b3c`，直接传给 `tostring` 得到的是对象标识而非内容——先 `Java.toBytes(arr)` 再喂给 `Protobuf` / `Crypto`。
> REPL 返回值与 `m:trace()` 遇到 Java 字节对象时会自动附带长度与前 16/24 字节十六进制预览。


### 8.5 `JavaClass` / `JavaMethod` / `JavaField` / `JavaInstance` 与 `HookHandle` 参考

- **`JavaClass`**：由 `Java.use(...)` / `Java.tryUse(...)` / `Java.import(...)` / `Java.classOf(...)` 返回：

| 成员 / 方法 | 说明 |
| :--- | :--- |
| `cls.name` / `cls.simpleName` / `cls.superClass` / `cls.class` | 全限定类名、短类名、父类 `JavaClass \| nil` 及底层 `java.lang.Class` `JavaInstance` |
| `cls["$init"]` / `cls:constructors()` | 获取构造方法组（`JavaMethod`），支持 `:overload(...)` 与 `:hook(...)` |
| `cls.<name>` / `cls.<name>(...)` | 按优先级查找：声明方法（`JavaMethod`）→ 静态字段读取 → 嵌套内部类（`JavaClass`）；写入触发静态字段赋值 |
| `cls(...)` | 智能匹配重载构造方法并返回 `JavaInstance` |
| `cls:method(name, [...typeNames])` | 返回同名 `JavaMethod`；若传入参数类型名（如 `"int", "String"` 或 `"$init", "Context"`）直接锁定单重载 |
| `cls:methods([filter])` | 枚举方法数组（`JavaMethod[]`）；等价于 `cls:findMethods(filter)`，兼容旧字符串/简表也支持全部模糊过滤条件 |
| `cls:findMethod(filter)` / `cls:findMethods([filter])` / `cls:tryFindMethod([filter])` | 高级模糊方法检索（支持通配形参 `"*"` / `".."`、`regex:`、修饰符、`superclass`、注解与 `where` 断言；`tryFindMethod` 未找到返回 `nil`，`findMethod` 抛出详细诊断） |
| `cls:field(name)` / `cls:fields([filter])` | 返回 `JavaField \| nil` 或枚举字段数组（等价于 `cls:findFields(filter)`） |
| `cls:findField(filter)` / `cls:findFields([filter])` / `cls:tryFindField([filter])` | 高级模糊字段检索（支持类型别名/`regex:`、修饰符、`superclass`、注解、`where` 与结构化诊断） |
| `cls:findConstructor([filter])` / `cls:findConstructors([filter])` / `cls:tryFindConstructor([filter])` | 高级构造方法检索（支持 `{ "Context", ".." }` 简写或 `{ params = {}, modifiers = ..., annotations = ... }`） |
| `cls:superChain()` / `cls:interfaces()` / `cls:annotations()` | 返回父类链（`JavaClass[]`，从直接父类至 `Object`）、全量已实现接口（`JavaClass[]`）及类注解全名列表（`string[]`） |
| `cls:array(len_or_tbl)` | 创建该类强类型 Java 数组（等价于 `Java.array(cls.name, ...)`） |
| `cls:deoptimizeAll()` | 对类下全部声明方法执行反内联，返回成功数量 |
| `cls:hookAll([name,] fn_or_opts)` | 批量 Hook 指定方法所有重载或整类方法，返回多句柄（含 `handles` 及统一 `:enable([bool])`/`:isEnabled()`/`:unhook()`/`:isUnhooked()`） |
| `cls:trace([opts_or_filter])` | 批量追踪类下方法入参、返回值、耗时与线程（支持子串/`fn` `filter`、`exclude`、默认过滤 `Object` 噪音、`scope = "declared"\|"super"\|"all"` 与防递归守卫），返回含 `.count` 的组句柄 |
| `cls:inspect([opts])` | 类结构自省快捷方法，等价于 `Java.inspect(cls, opts)` |
| `cls:choose([opts_or_limit])` | 扫描托管堆获取该类的活跃实例（等价于 `Java.choose(cls, opts_or_limit)`） |

- **`JavaMethod`**：由 `cls.foo`、`cls:method(...)`、`cls:findMethod(...)`、`cls:constructors()` 或 `chain.executable` 返回：
  - 属性：`name`、`returnType`、`modifiers`、`isStatic`、`isConstructor`、`declaringClass`（`JavaClass | nil`）、`paramTypes`（`string[]`）、`paramCount`、`isPublic`/`isPrivate`/`isProtected`/`isFinal`/`isSynchronized`/`isBridge`/`isVarArgs`/`isNative`/`isAbstract`/`isSynthetic`、`overloads`（底层 `Executable` 引用数组）。

| 方法 | 说明 |
| :--- | :--- |
| `m(...)` / `m(obj, ...)` | 直接调用静态/构造方法（`m(a, b)`）或显式传入实例调用（`m(obj, a, b)`） |
| `m:overload(...typeNames)` | 精确解析单个重载并返回新 `JavaMethod`（支持 `"int"`, `"byte[]"`, `"String"`, `"android.content.Context"`） |
| `m:hook(fn_or_opts, [opts])` | 对单一重载安装 API 102 Hook：`fn(chain)` 或 `{ before, after, intercept, priority, exceptionMode, id }`，返回 `HookHandle` |
| `m:hookAll(fn_or_opts, [opts])` | 同时 Hook 该方法全部重载，返回支持 `:enable([bool])`、`:isEnabled()`、`:unhook()`、`:isUnhooked()` 的组句柄 |
| `m:replaceReturn(val, [opts])` / `m:nop([opts])` | 快捷 Hook 直接返回常量或 `nil`，返回 `HookHandle` |
| `m:deoptimize()` | 对所有重载触发 `deoptimizeExecutable`，防止内联导致 Hook 失效 |
| `m:invokeOrigin([obj,] ...)` | 绕过所有 Hook 直接调用原方法实现（需先完成 Hook） |
| `m:callSuper(obj, ...)` | 非虚调用当前 `JavaMethod` 声明类对应的实现（跳过子类重写） |
| `m:trace([opts])` | 追踪该方法（含全部重载）的入参、返回值、耗时（微秒精度）、线程与可选调用栈；`opts` 支持 `args`/`retval`/`timing`/`thread`/`backtrace`/`backtraceLimit`/`tag`/`filter`/`onEnter`/`onLeave`/`maxArgLen`/`log`/`priority` |
| `m:annotations()` / `m:signature()` | 返回方法/构造注解全名数组（`string[]`）与人类可读完整签名字符串 |

- **`JavaField`**：由 `cls:field(name)`、`cls:findField(...)` 或 `cls:fields()` 返回：
  - 属性：`name`、`type`、`modifiers`、`isStatic`、`isPublic`/`isPrivate`/`isProtected`/`isFinal`/`isVolatile`/`isTransient`/`isSynthetic`/`isEnum`、`declaringClass`（`JavaClass | nil`）。
  - 方法：`f:get([obj])`、`f:set([obj,] val)`（静态字段可省略 `obj`）、`f:annotations()`、`f:signature()`。

- **`JavaInstance`**：支持 `.method(...)` 实例调用、`.field` 读写、`getter`/`is*`/`setter`/`on*Listener` 糖衣、批量属性赋值 `obj { prop = val }`、`#arr` 长度、`arr[0]` 0 起始索引读写与 `map["key"]` 键值读写、`a == b` 引用同源判断与 `tostring(obj)`。

- **Java `HookHandle`**：`h:enable([bool])`（支持运行期无缝开关旁路）、`h:isEnabled()`、`h:unhook()`、`h:isUnhooked()`，以及单重载句柄独有的 `h:replace(fn_or_opts)`（热替换拦截回调并保留当前启用状态）。

### 8.6 高级模糊反射与继承链检索 (`findMethod` / `findField` / `findConstructor`)

面向混淆后类名/方法名变化或需要精准锁定重载的场景，Splyra 提供与 `Hook` 无缝衔接的筛选与分级诊断能力（返回的 `JavaMethod` 可直接链式调用 `:hook(...)` / `:replaceReturn(...)` / `:invokeOrigin(...)`）：

```lua
local TextView = Java.use("android.widget.TextView")

-- 1. 沿父类链搜索被继承的 setVisibility(int) 并直接 Hook
local setVis = TextView:findMethod({
    name = "setVisibility",
    returnType = "void",
    params = { "int" },
    modifiers = "public !static",
    superclass = true, -- false(仅当前类) | true(含父类链) | "interfaces"(含父类+全部接口)
})

-- 2. 通配形参 "*" (任一单参数) 与 ".." (0..N 个任意参数)，"{}" 表示严格 0 参数
local ctors = TextView:findConstructors({ "Context", ".." })
local noArgCtor = Java.use("java.util.ArrayList"):findConstructor({ params = {} })

-- 3. 正则匹配、Lua 模式与自定义 where 断言 + tryFind* 安全回退
local getters = TextView:findMethods({
    name = "regex:^get(Text|Visibility)$",
    paramCount = { min = 0, max = 1 },
    where = function(m) return m.isPublic and not m.isBridge end,
    superclass = true,
})
local maybeField = TextView:tryFindField({ name = "mContext", superclass = true })
```

| 过滤字段 | 适用范围 | 说明 |
| :--- | :--- | :--- |
| `name` | method / field | 精确名称、`"regex:..."`（Java cached `Pattern`）、`"lua:..."`（Lua pattern）或 `function(name) return bool end` |
| `returnType` / `type` | method (`returnType`) / field (`type`) | 支持常见短名（`"String"`, `"Context"`, `"int[]"`, `"byte[]"`）、`JavaClass`、`"regex:..."`、`"lua:..."`、`function(canon, jvmName)` 或简单类名 |
| `params` | method / constructor | `{}`（严格 0 参数）、`"*"`（匹配任意单个形参）、`".."`（匹配 0..N 个任意位置参数）或具体类型列表；`findConstructor` 亦可直接传 `{ "Context", ".." }` |
| `paramCount` | method / constructor | 精确数量 `2` 或范围 `{ min = 1, max = 3 }`（也支持 `{ 1, 3 }`） |
| `modifiers` | 全部 | 正向/取反修饰符串（如 `"private !static !synthetic !bridge final"`，另支持 `"package"`）、字符串数组或 Java `Modifier` 位掩码整数 |
| `isStatic` | method / field | `true` / `false` 快捷筛选静态与否 |
| `superclass` | method / field | `false`（默认，仅当前类声明）、`true`（沿 `superclass` 链向上查找）、`"interfaces"`（含父类与全量已实现接口，含 `default`/接口静态方法） |
| `annotations` | 全部 | 注解类名（支持短名或 `"regex:..."`）或数组，惰性解析（仅当传入该条件时才触发注解查询） |
| `where` | 全部 | 自定义断言 `function(member) return bool end`；异常会被 `pcall` 安全隔离并在诊断表中标记 `[!]` |
| `optional` / `index` / `last` | 全部 | `optional = true`（找不到返回 `nil`，`tryFind*` 默认开启）；`index` 支持负数逆序（如 `-1`）；`last = true` 取最后一个匹配 |

> **失败分级诊断**：当 `findMethod` / `findField` / `findConstructor`（未设 `optional = true`）匹配数为 `0` 时，Splyra 会输出结构化错误，展示每个过滤条件的逐步收敛计数（定位精确归零条件）、`where` 异常 `[!]` 提示以及最后非空阶段的候选签名列表，便于一键排查签名偏差。

---

## 9. `Ui` 模块 — 零权限悬浮球与折叠面板 DSL

`local Ui = require("Ui")`

基于宿主 `DecorView`（全原生框架控件、禁用焦点抢占、兼容 `SurfaceView` 横竖屏动态移动）实现，无需 `SYSTEM_ALERT_WINDOW` 权限。支持跨 `Activity` 自动迁移、三态切换（悬浮球 `BALL` ↔ 精简标题栏 `MINI` ↔ 展开面板 `EXPANDED`）、边缘吸附、闲置半透明半隐藏、右下角拖拽缩放、同 ID 热替换（保留位置与展开态），并内置 **快速连按两下音量键急救重载置顶**（防止悬浮球被目标应用其他全屏图层遮挡或长按隐藏后找回）。

> **创建时机**：既可写在 `onApplicationCreate()` 中，也可随时在 `onPackageReady()`、REPL 或热重载中动态调用 `Ui.Overlay(...)`；若当前已有顶层 `Activity` 会立即挂载，否则自动排队等待 `onActivityResumed` 挂载。`Ui.Window(...)` 是 `Ui.Overlay(...)` 的完全别名（搭配 `:expanded(true)` 可默认以展开面板形态显示）。

### 9.1 悬浮窗容器与定制 (`Ui.Overlay` / `Ui.Window`)

```lua
local Ui = require("Ui")

function onApplicationCreate()
    local god = Ui.state(false, "god_mode") -- 第 2 参数自动持久化到 SharedPreferences
    local spd = Ui.state(1.0, "speed")
    local spdLabel = spd:map(function(v)
        return string.format("当前倍速: %.1fx", v)
    end)

    Ui.Overlay("main", function()
        Ui.Tab("功能", function()
            Ui.Text(spdLabel):color("#A7A7BC") -- 通过 :map 绑定动态格式化文本
            Ui.Switch("无敌模式", god)
            Ui.Slider("倍速", spd, 0.5, 5.0, 0.5)
            Ui.When(god, function()
                Ui.Text("已激活高级选项"):color("#68D391")
            end)
        end)
        Ui.Tab("日志", function() Ui.LogView() end)
        Ui.Tab("REPL", function() Ui.ReplBox() end)
    end)
        :title("⚡ Splyra")
        :icon("⚡")               -- 支持 Emoji/短文字、本地图片路径，或用 :iconBase64(b64) / :ball(fn) 完全自定义胶囊
        :theme("glass")           -- "dark" | "glass" | "light" | "cyber"
        :accent("#7C5CFF")        -- 主题强调色
        :width(310):height(400)
        :snapEdge(true)           -- 松手自动贴边
        :autoDim(0.4, 3000)       -- 3 秒无操作自动半透明贴边半隐藏
        :resizable(true)          -- 右下角自由缩放
end
```

> **提示**：动态拼接文本应通过 `state:map(fn)` 生成派生状态后再传给 `Ui.Text(derived)`；若直接写 `Ui.Text("倍速: " .. spd())`，只会传入一次性静态字符串而不会随滑块刷新。

| 链式配置 / 运行时控制 | 说明 |
| :--- | :--- |
| `:title(str)` / `:icon(strOrPath)` / `:iconBase64(b64)` | 设置面板标题与悬浮球图标（支持文字、Emoji、图片路径或 Base64） |
| `:ball(builderFn)` | 完全接管悬浮球内容，用 `Ui.Row`/`Ui.Text` 等自定义实时状态胶囊 |
| `:theme(name)` / `:accent(hex)` / `:bg(hex)` / `:radius(dp)` | 预设主题（`dark` / `glass` / `light` / `cyber`）与配色微调 |
| `:width(dp)` / `:height(dp)` / `:size(w, h)` / `:alpha(a)` | 面板尺寸与透明度 |
| `:snapEdge(bool)` / `:autoDim(alpha, delayMs)` / `:resizable(bool)` / `:expanded(bool)` | 贴边吸附、闲置半透明、右下角缩放与初始展开状态 |
| `:mountMode("decor" \| "window")` | 挂载模式：默认 `"decor"`（零额外窗口、全量采用标准原生框架控件无自定义 `View` 子类、全控件禁用焦点抢占，兼容强检测与 MIUI/HyperOS）；可选 `"window"`（应用内 `TYPE_APPLICATION_PANEL` + `FLAG_NOT_FOCUSABLE` 子窗口）。<br>在 `onApplicationCreate` / `onActivityResumed` 中切换 `"window"` 是安全的：内部会先剥离上一轮挂载再重新 `addView`，失败时自动回退 `"decor"` 而不会抛 `IllegalStateException` 崩宿主 |
| `:show()` / `:toBall()` / `:toMini()` / `:hide()` / `:rescue()` / `:rebuild()` / `:close()` | 运行时随时切换三态、急救置顶、重建或销毁 |

### 9.2 响应式状态、布局控件与修饰器

| API | 说明 |
| :--- | :--- |
| `Ui.state(defaultVal, [persistKey])` | 创建响应式状态，支持 `:get()`、`s()`、`:set(v)`、`:toggle()`、`:watch(fn)`、`:map(fn)`；传入 `persistKey` 自动读写 `SharedPreferences` |
| `Ui.Tab(title, fn)` / `Ui.Column(fn)` / `Ui.Row(fn)` / `Ui.Scroll(fn)` / `Ui.Card(fn)` | 作用域式零逗号嵌套布局容器 |
| `Ui.When(condOrState, fn)` | 响应式条件渲染槽，状态变化自动增删子树 |
| `Ui.Text(strOrState)` / `Ui.Button(strOrState, onClick)` | 文本与按钮（绑定 `Ui.state` 自动刷新） |
| `Ui.Switch(title, stateOrBool, [onChange])` | 自定义动画胶囊开关（双向绑定 `Ui.state`） |
| `Ui.Slider(title, stateOrNum, min, max, [step], [onChange])` | 带实时数值回显的滑块 |
| `Ui.Input(hint, [stateOrInit], [onChange])` | 文本输入框（`:text()` 读写文本） |
| `Ui.Divider()` / `Ui.Spacer(dp)` / `Ui.View(javaView)` | 分割线、占位间距与原始 Android `View` 挂载 |
| 通用修饰器 | `:padding(...)`、`:margin(...)`、`:size(w,h)`、`:width(w)`、`:height(h)`、`:fillWidth()`、`:fillHeight()`、`:weight(w)`、`:spacing(dp)`、`:bg(hex,r,bw,bh)`、`:border(w,hex,r)`、`:color(hex)`、`:textSize(sp)`、`:bold(b)`、`:gravity(g)`、`:alpha(v)`、`:visible(b)`、`:enabled(b)`、`:onClick(fn)`、`:view()` |

### 9.3 逆向专用组件、表声明逃生舱与快捷键急救

| API | 说明 |
| :--- | :--- |
| `Ui.HookSwitch(title, target, [persistKey])` | 一键开关统一绑定 `MemoryPatch`（`modify`/`restore`）、`Native`/`Java`/`Il2Cpp` `HookHandle`（`enable(bool)`，并自动读取 `isEnabled()`/`isApplied()` 同步初始开关状态）、`{ enable, disable }` / `{ on, off }` 表或 `function(bool)` |
| `Ui.ValueRow(title, getter, setter, [opts])` | 内置读/写/定时锁定（`opts.lockable`、`opts.interval`）的数值修改卡片 |
| `Ui.LogView([opts])` | 实时捕获 `Log.*` 与 `print` 日志环形缓冲区，自带关键字过滤、清屏与一键复制 |
| `Ui.ReplBox([opts])` | 面板内实时执行任意 Lua 表达式/语句并回显结果 |
| `Ui.layout(tbl, [viewsOut])` | 现代化 AndroLua 表声明逃生舱，同时支持 `Ui.*` 控件与原生 `Java.use(...)` View 类，自动按 `id` 收集控件并支持 `Ui.state` 绑定 |
| `Ui.toast(msg)` / `Ui.copy(text)` | 弹出短提示 / 复制到剪贴板 |
| `Ui.rescue()` / `Ui.setVolumeRescue(bool)` | 手动强制重载置顶所有悬浮窗 / 开关“连按两下音量键急救重载”机制（默认开启，450ms 窗口） |
| `Ui.setAntiFocus(bool)` | 开关扩展“抗焦点检测 Hook 盾”（默认 `false` 不注入 `Activity` 焦点 Hook 以防反 Hook 检测；若目标在弹输入法或 `"window"` 模式下检测失焦，可设为 `true` 拦截 `onWindowFocusChanged(false)` 与 `hasWindowFocus`） |
| `Ui.inspectView([cbOrOpts])` / `Ui.startInspector([cbOrOpts])` / `Ui.stopInspector()` / `Ui.isInspectorActive()` | 开启/停止三层专业屏幕控件吸管：`cbOrOpts` 支持回调或 `{ once, log, trackCreation, onSelect }`。<br>• **精准控制浮窗**：可拖拽移动，支持「父控件」「子控件」「上一个」「下一个」及同级/全局视图树遍历切换；<br>• **View 详情页**：展示 `class`/父类、`width`/`height`/`bounds`（含 `px/dp`）、`id`、`layoutRes`、`state`、`listenerInfo`、`padding`/`margin`、`text`/`textSize`/`textColor`、`hintColor` 等全量属性（点击任意行复制），并提供「移除控件」「隐藏/显示」「控件转图片 (PNG)」「复制 Hook 片段」「调用堆栈」；<br>• **调用堆栈**：支持拷贝、框架栈过滤，以及一键开启创建堆栈采集 |
| `Ui.trackViewCreation(bool)` / `Ui.isTrackViewCreationEnabled()` | 开关 `View.<init>` 创建调用栈追踪（默认关闭以保持零开销；开启后新建控件在吸管「调用堆栈」页展示完整创建栈，随 `Splyra.reset()` 自动关闭） |
| `Ui.InspectorButton([label], [opts])` | 悬浮面板内置“🎯 吸取控件”快捷按钮，点击后自动收起悬浮窗并启动控件吸管 |
| `Ui.close(id)` / `Ui.closeAll()` | 关闭指定或全部悬浮窗（`Ui.closeAll()` 同时停止活跃的控件吸管） |

### 9.4 独立模块设置页 (`Ui.Page`)

独立打包模块（`./splyra build`）采用**「约定优先、按需启动」**的混合设置页架构：

- **默认零开销信息页**：项目未声明 `page` 脚本时，LSPosed「模块设置」或桌面入口打开后由原生 Framework 渲染模块详情页（**完全不启动 LuaJIT**），实时展示 LSPosed 激活状态（框架名 / API 版本 / RemotePreferences 支持情况）、模块元数据及作用域目标快捷启动按钮。
- **自定义 Lua 设置页**：当项目中存在 `src/page.lua`（或 `splyra.json` 中 `"page"` / CLI `--page` 指定脚本）时，独立模块自身进程会以**纯 UI + 反射模式**按需启动 LuaJIT（不注入 Xposed Hook、不开启 REPL），并支持使用全部 `Ui` 控件构建全屏滚动设置页：

```lua
-- src/page.lua
local Ui  = require("Ui")
local Log = require("Log")

local god, spd

function onPageCreate(activity)
    -- persistKey 让状态跨进程/跨重启保留（详见下方「跨进程配置同步」）
    god = Ui.state(false, "god_mode")
    spd = Ui.state(1.0, "speed")

    Ui.Page(function()
        Ui.Text("模块设置"):textSize(20):bold(true)
        Ui.Card(function()
            -- 第三个参数是切换回调；省略也能渲染，但拿不到用户操作通知
            Ui.Switch("无敌模式", god, function(on)
                Log.i("settings", "god_mode ->", on)
            end)
            Ui.Slider("倍速", spd, 0.5, 5.0, 0.5, function(v)
                Log.i("settings", "speed ->", v)
            end)
        end)
    end):theme("dark"):accent("#58A6FF")
end
```

> `:theme()` / `:accent()` / `:bg()` 全部可省略，默认即 `theme="dark"`。页面顶层直接写 `Ui.Page(...)`（不定义 `onPageCreate`）同样可以挂载；定义 `onPageCreate(activity)` 是为了在挂载前初始化状态或拿到 `activity`。

| 特性 / 方法 | 说明 |
| :--- | :--- |
| `Ui.Page(contentFn)` | 将控件树渲染为全屏安全区自适应 `ScrollView`（自动处理 API 35+ 状态栏/导航栏 `WindowInsets`）；支持 `:theme(name)`、`:accent(hex)`、`:bg(hex)`、`:rebuild()` 链式调用。三个样式方法均可省略 |
| 页面生命周期回调 | 可选全局函数 `onPageCreate(activity)`、`onPageResume()`、`onPageDestroy()`；即使仅写顶层 `Ui.Page(...)` 也可直接挂载 |
| 跨进程配置同步 (`Ui.state`) | 模块设置页进程**先写本地** `SharedPreferences`（`splyra_ui_state.xml`，即时落盘），随后镜像写入 `XposedService.getRemotePreferences("splyra_ui_state")`；目标进程内的 `main.lua` 用相同 `persistKey` 读取时优先走框架同步的 RemotePreferences，缺失则回退本地。读取优先级按进程区分，避免 RemotePreferences 只读或未绑定服务时丢配置 |

#### 页面进程内可用的能力

页面脚本运行在**模块自身进程**，与注入目标进程的 `main.lua` 是两个不同的 LuaJIT 实例，但引擎模块注册完全一致。已实测可用：

| 能力 | 说明 |
| :--- | :--- |
| `require("utils.helper")` | 从内嵌 `assets/splyra_code.sly` 按 `package.loaders` 解析包内其余 `.lua` / `.luac` 模块 |
| `Bundle.loadDex("dex/xxx.dex")` | 从 `assets/splyra_res.sly` 释放到模块私有 `code_cache/splyra_bundle/<hash>/` 并用 `DexClassLoader` 加载，返回 `(ClassLoader, path)`；配合 `Java.use(name, loader)` 调用其中类 |
| `Bundle.loadSo("libxxx.so")` | 按 `Sys.abi()` 匹配 `libs/<abi>/` 下的 `.so`，`0755` 释放后 `dlopen`，返回可 `:call` / `:hook` 的 `Module` 对象 |
| `Log` / `Sys` / `Json` / `Crypto` / `Fs` | 与普通脚本一致，可直接使用 |

```lua
-- src/page.lua 中加载资源包内的 DEX / SO
local Bundle = require("Bundle")
local Java   = require("Java")

local cl = Bundle.loadDex("dex/plugin.dex")   -- 找不到/加载失败会抛错，需容错请 pcall
local Calc = Java.use("com.example.Calc", cl) -- 必须传入 loadDex 返回的 ClassLoader
local mod  = Bundle.loadSo("libplugin.so")
local r    = mod:call("add", "int32_t (*)(int32_t,int32_t)", 1, 2)
```

> **限制**：页面进程不注入 Xposed Hook，因此 `Java.use(...):hook(...)`、`Native.hook`、`Il2Cpp` 等需要注入环境的能力在设置页里不可用（调用会报错）。需要在设置页改行为时，通过 `Ui.state` 写配置，由目标进程的 `main.lua` 读取后执行 Hook。
>
> **不依赖 libxposed-api**：模块 UI 进程没有 LSPosed 注入的 ClassLoader，`UiBridge` / `JavaBridge` 已做类型隔离，不要在页面脚本里直接引用 `io.github.libxposed.api.*` 的类型。

---

## 10. Dex 模块 (`require("Dex")` / `Java.dex`)

基于 **DexKit 2.3.0 C++ 引擎（严格惰性加载 `libdexkit.so`）+ 版本感知原子磁盘缓存 + 离线纯 Java 描述符解析** 构建的高性能全 APK / 内存 DEX 检索与交叉引用分析模块。

```lua
local Dex = require("Dex") -- 或通过懒加载别名 Java.dex 访问

-- 1. 推荐：版本感知磁盘缓存（冷启动扫描一次并自动 close 释放内存；热启动零扫描且完全不加载 libdexkit.so）
local targets = Dex.cached("vip_hooks_v1", function(d)
    return {
        isVip = d:findMethod({
            packages = { "com.app.vip" },
            usingStrings = { "vip_check_failed" },
            returnType = "boolean",
            modifiers = "public !static !synthetic",
        }),
        userMgr = d:findClass({
            usingStrings = { "UserSession" },
            fields = { { type = "String", modifiers = "private" } },
        }),
    }
end)

-- 2. 一键转回 Java 对象并直接 Hook（离线命中缓存时纯 Java 解析，zero native overhead）
local h = targets.isVip:hook(function(chain) return true end)
local cls = targets.userMgr:toJava()
```

### 10.1 惰性加载、会话管理、内存 DEX 与版本感知缓存

| API | 说明 |
| :--- | :--- |
| `Dex.isLoaded()` | 查询当前进程是否已加载 `libdexkit.so`（未调用 `open`/`with` 或命中 `Dex.cached` 时始终为 `false`） |
| `Dex.open([opts])` | 创建检索会话 `DexSession`；`opts` 可传 APK 路径字符串或 `{ apk, path, classLoader, bytes, memory = true, threads, fullCache }` |
| `Dex.with([opts,] fn)` | 作用域自动管理会话：`fn(session)` 执行完毕或抛错后自动 `:close()` 释放 C++ 内存 |
| `Dex.cached(key, [opts,] fn)` | 版本感知持久化缓存（绑定包名、`longVersionCode`、APK 大小、时间戳，以及默认自动计算的 `string.dump(fn)` SHA-256 与可选 `opts.version`，防改规则命中旧缓存）；命中直接还原对象并跳过 `fn`（不加载 `.so`），未命中自动走 `Dex.with` 构建并原子落盘；可传 `autoInvalidate = false` 关闭函数哈希 |
| `Dex.setDefaultLimit(n)` / `Dex.getDefaultLimit()` | 设置/读取 `findClasses` / `findMethods` / `findFields` / `batchFind*` 的默认返回条数上限（默认 `0` 不限制；单次查询可传 `limit` / `offset` 覆盖） |
| `Dex.clearCache([key])` / `Dex.cacheInfo()` | 清理指定或全部缓存文件 / 查看缓存目录、指纹与各缓存有效性状态 |
| `Dex.exportDex(outDir, [opts])` / `d:exportDex(outDir)` | 导出当前会话解析到的全部 DEX（可配合 `{ memory = true }` 转储热更新/加壳内存 DEX） |
| `Dex.hookDynamicLoad([cb], [opts])` | 拦截 `DexClassLoader` / `PathClassLoader` / `InMemoryDexClassLoader` / `DexFile.loadDex`，回调 `cb(info)` 提供 `kind`/`loader`/`path`/`readBuffer(i)`/`saveTo(dest)`/`openDex()`；支持 `opts = { dumpDir, autoSetClassLoader, includePathClassLoader, includeDexFile }` |
| `Dex.close()` / `Dex.closeAll()` | 关闭默认共享会话或全部活跃 `DexSession` |
| `Dex.class(desc)` / `Dex.method(desc)` / `Dex.field(desc)` | 离线构造描述符对象（不开启 DexKit 会话、不加载 `.so`），可直接 `:toJava()`/`:hook()`。<br>格式示例：`Dex.class("com.x.Y")` 或 `"Lcom/x/Y;"`；`Dex.method("Lcom/x/Y;->flag(I)V")`（需完整方法描述符，传类描述符会报错）；`Dex.field("Lcom/x/Y;->count:I")` |
| `Dex.findClasses(q)` / `d:findClasses(q, [mode])` | 查询全部匹配类（受默认上限或 `limit`/`offset` 约束）；`mode` 可选 `"all"` \| `"single"` \| `"try"` | `DexClass[]` |
| `Dex.findClass(q)` / `d:findClass(q)` | 查询单个匹配类；找不到或未设 `optional` 时抛错 | `DexClass` |
| `Dex.tryFindClass(q)` / `d:tryFindClass(q)` | 安全查询单个类，未找到返回 `nil` | `DexClass \| nil` |
| `Dex.findMethods(q)` / `d:findMethods(q, [mode])` | 查询全部匹配方法（支持分页 `limit` / `offset`） | `DexMethod[]` |
| `Dex.findMethod(q)` / `d:findMethod(q)` | 查询单个匹配方法；找不到时抛错 | `DexMethod` |
| `Dex.tryFindMethod(q)` / `d:tryFindMethod(q)` | 安全查询单个方法，未找到返回 `nil` | `DexMethod \| nil` |
| `Dex.findFields(q)` / `d:findFields(q, [mode])` | 查询全部匹配字段 | `DexField[]` |
| `Dex.findField(q)` / `d:findField(q)` | 查询单个匹配字段；找不到时抛错 | `DexField` |
| `Dex.tryFindField(q)` / `d:tryFindField(q)` | 安全查询单个字段，未找到返回 `nil` | `DexField \| nil` |
| `Dex.batchFindClasses(q)` / `d:batchFindClasses(q)` | 单遍扫描按 `groups` 常量字符串分组检索类 | `table<string, DexClass[]>` |
| `Dex.batchFindMethods(q)` / `d:batchFindMethods(q)` | 单遍扫描按 `groups` 常量字符串分组检索方法 | `table<string, DexMethod[]>` |
| `Dex.getClass(c)` / `Dex.getMethod(m)` / `Dex.getField(f)` | 按 `JavaClass` / `Dex*` 或描述符从会话取对象（会话实例 `d:getClass` / `d:getMethod` / `d:getField` 等价） | `DexClass \| DexMethod \| DexField \| nil` |
| `d:info()` / `d:dexCount()` / `d:close()` | 获取会话元信息（`{ dexCount, ... }`）、DEX 数量或关闭当前 `DexSession` | `table` / `integer` / `boolean` |

### 10.2 查询条件 DSL (`findClass` / `findMethod` / `findField` / `batchFind*`)

- **字符串匹配前缀**（适用 `name`、`className`、`source`、`superClass`、`usingStrings` 等）：支持 `"exact"`（类名/方法名默认）、`"contains:"`（`usingStrings` 默认）、`"starts:"`、`"ends:"`、`"regex:"`（映射到 DexKit `SimilarRegex`，仅支持 `^`/`$` 锚点的类正则部分匹配，不支持 `.*`/`[a-z]` 等完整 PCRE 语法；复杂正则请配合 `where` 回调）、`"eq:"`/`"="` 与不区分大小写前导 `"i:"`（如 `"i:starts:com.app"`），或 `{ value, match, ignoreCase }` 表。
- **包与范围约束**：`packages`、`excludePackages`、`ignorePackagesCase`、`inClasses`、`inMethods`、`inFields`。
- **修饰符与标志位**：`modifiers`（如 `"public !static !synthetic !bridge"`、`"package"` 或 Java `Modifier` 位掩码）、`accessFlags`（原始 DEX flag，支持 `constructor`/`declared_synchronized`）、`isStatic`。
- **方法/字段专属条件**：
  - `returnType` / `type`（支持 `"String"`, `"Context"`, `"int[]"`, `JavaClass`, `DexClass` 或 matcher）
  - `params`（`{}` 严格 0 参、`{"Context", "*"}`、含 `".."` 时自动转最小参数约束+Lua 精确通配匹配）、`paramCount`（整数或 `{ min, max }`）
  - `usingNumbers`（整数、浮点，或 `"long:10001"` / `"float:0.5"` / `Java.long(...)` / `Java.float(...)`）
  - `usingFields`（描述符或 `{ descriptor/name/type, usingType = "read"|"write"|"any" }`）
  - `invokes` / `callers` / `readers` / `writers`（描述符或嵌套 `MethodMatcher`）
  - `opCodes`（操作码数组或 smali 指令名数组如 `{ "iget-object", "invoke-virtual" }`，或 `{ opNames, match, size }`）
  - `annotations`（注解名/数组或 `{ type, usingStrings, elements }`）
  - `allOf` / `anyOf` / `noneOf`（布尔组合）、`where`（Lua 后置断言）、`index`（支持负索引）/ `last` / `optional`、`limit` / `offset`（结果分页防爆，无 `where`/`..` 时下推 Kotlin 侧先切片再序列化）。
- **批量字符串检索**：`d:batchFindClasses({ packages = ..., groups = { keyA = { "str1", "starts:str2" }, ... } })` 与 `d:batchFindMethods(...)` 单遍扫描返回分组结果表。注意：`groups` 中的每个列表匹配的是 **DEX 方法体/类中引用的字符串常量（`usingStrings`）**，而非类名或方法名。

### 10.3 `DexClass` / `DexMethod` / `DexField` 结果对象与交叉引用

| 对象 | 属性与方法 |
| :--- | :--- |
| **`DexClass`** | 属性：`name`、`simpleName`、`descriptor`、`sourceFile`、`modifiers`、`accessFlags`、`methodCount`、`fieldCount`、`interfaceCount`、`isPublic`/`isStatic`/`isInterface`/`isAbstract`/`isSynthetic`/`isEnum`等。<br>方法：`:toJava([loader])`、`:superClass()`、`:interfaces()`、`:methods()`、`:fields()`、`:annotations()`、`:findMethod(q)`/`:findMethods(q)`/`:tryFindMethod(q)`、`:findField(q)`/`:findFields(q)`/`:tryFindField(q)`、`:info([opts])`/`:summary([opts])`、`:xrefs([opts])`、`:smali([opts])`、`:snippet([opts])`（离线缓存命中时 `:smali()` 直接解包 APK DEX，无需加载 `libdexkit.so`） |
| **`DexMethod`** | 属性：`name`、`className`、`descriptor`、`methodSign`、`returnType`、`paramTypes`、`paramCount`、`modifiers`、`accessFlags`、`isConstructor`、`isStatic`、`isSynthetic`/`isBridge` 等。<br>方法：`:toJava([loader])`、`:hook(fn_or_opts)`、`:replaceReturn(val)`、`:nop()`、`:deoptimize()`、`:invokeOrigin(...)`、`:signature()`、`:declaredClass()`、`:callers()`、`:invokes()`、`:usingStrings()`、`:usingNumbers()`、`:usingFields()`、`:opCodes()`、`:opNames()`、`:annotations()`、`:paramNames()`、`:info([opts])`/`:summary([opts])`、`:xrefs([opts])`、`:smali([opts])`、`:snippet([opts])` |
| **`DexField`** | 属性：`name`、`className`、`descriptor`、`type`、`typeSign`、`modifiers`、`accessFlags`、`isStatic`/`isPublic`/`isFinal`/`isSynthetic` 等。<br>方法：`:toJava([loader])`、`:get([obj])`、`:set([obj,] val)`、`:signature()`、`:declaredClass()`、`:readers()`、`:writers()`、`:annotations()`、`:info([opts])`/`:summary([opts])`、`:xrefs([opts])`、`:snippet([opts])` |

---

## 11. 内置实用工具模块与自省扩展 (`Json` / `Crypto` / `Fs` / `Native.hookRegisterNatives` / `Bundle`)

基于 Zig `std.json`、`std.crypto` 与 Linux 原生系统调用直接提供零外部依赖的常用逆向能力。所有模块均为纯 Zig 实现，不依赖任何外部 `.so`。`Bundle`（§11.7）额外提供 `.sly` 包内只读文件系统与资源/DEX/SO 释放加载能力。

### 11.1 `Json` 模块 (`require("Json")`)

| API | 说明 |
| :--- | :--- |
| `Json.encode(val, [opts])` | 序列化为 JSON 字符串。`opts = { pretty = true, indent = 2 }` 输出缩进格式（默认紧凑单行） |
| `Json.decode(str, [opts])` | 反序列化；默认把 `null` 转为 Lua `nil`（数组中的 `null` 会被丢弃）。`opts = { keepNull = true }` 时保留为 `Json.null` 哨兵 |
| `Json.tryDecode(str, [opts])` | 安全版本，返回 `(val | nil, err)`，解析失败不抛错 |
| `Json.null` | `null` 哨兵对象，`tostring(Json.null) == "Json.null"`。用于区分「字段不存在」与「字段显式为 null」 |
| `Json.array([tbl])` | 构造一定被编码为空数组 `[]` 的 table（Lua 空表默认编码为 `{}`） |

```lua
local Json = require("Json")
local s = Json.encode({ ok = true, n = 42, msg = "中文\n换行", arr = { 1, 2 }, e = Json.array() })
local v = Json.decode(s)
assert(v.msg == "中文\n换行" and v.arr[2] == 2 and #v.e == 0)

local strict = Json.decode('{"a":null}', { keepNull = true })
assert(strict.a == Json.null)          -- 未开 keepNull 时 a 为 nil

local bad, err = Json.tryDecode("{bad}")
assert(bad == nil and err ~= nil)      -- err 为 SyntaxError 描述
```

### 11.2 `Crypto` 模块 (`require("Crypto")`)

| 分组 | API |
| :--- | :--- |
| 哈希 | `md5(s, [raw])`、`sha1(s, [raw])`、`sha256(s, [raw])`、`sha512(s, [raw])`、`hmacMd5(key, msg, [raw])`、`hmacSha1(key, msg, [raw])`、`hmacSha256(key, msg, [raw])`、`crc32(s)` |
| 编码 | `hexEncode(s)` / `hexDecode(s)`、`base64Encode(s, [urlSafe])` / `base64Decode(s, [urlSafe])` |
| 压缩 | `gzip(s, [level])` / `gunzip(s)`、`deflate(s, [optsOrRaw])` / `inflate(s, [optsOrRaw])` |
| 随机 | `randomBytes(len)`（走 `getrandom` 系统调用） |
| 对称加密 | `aesEncrypt(key, plain, [opts])`、`aesDecrypt(key, cipher, [opts])` |

- `gzip(s, [level])` 与 `gunzip(s)` 采用 RFC 1952（`level` 默认 `6`，可选 `1..9`）；`deflate(s, [optsOrRaw])` 默认生成 zlib 容器（传 `true` 或 `{ raw = true, level = ... }` 输出 raw deflate）。`inflate(s, [optsOrRaw])` 省略第 2 参数时会**先尝试 zlib，失败后自动回退 raw deflate**；均设 64MB 解压上限保护，出错返回 `(nil, err)` 而不抛异常。

- 哈希第 2 参数 `raw = true` 返回原始字节串，默认返回**小写 hex**（长度为摘要字节数的 2 倍，如 `#sha256(s) == 64`）。
- `base64Decode` 兼容无 padding 输入；`urlSafe = true` 使用 `-`/`_` 字母表且自动去除 `=`。
- `aesEncrypt(key, plain, opts)` 中 `key` 长度决定算法：16 字节 = AES-128，32 字节 = AES-256。
  - `opts.mode = "cbc"`（默认）| `"ecb"` | `"ctr"` | `"gcm"`
  - `opts.iv`：cbc/ctr 需 16 字节，gcm 建议 12 字节
  - `opts.padding = "pkcs7"`（默认）| `"none"`（ecb/cbc 有效）
  - `opts.aad`：GCM 附加认证数据
  - **GCM 模式返回两个值**：`cipher, tag`（`tag` 为 16 字节）
- `aesDecrypt(key, cipher, opts)` 返回 `(plain | nil, err)`；GCM 需传 `opts.tag`，认证失败返回 `(nil, "AES-GCM authentication failed")` 而不抛错。

```lua
local Crypto = require("Crypto")
assert(Crypto.sha256("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
assert(#Crypto.sha256("abc", true) == 32)

local key, iv = "0123456789abcdef", "fedcba9876543210"
local ct = Crypto.aesEncrypt(key, "payload", { mode = "cbc", iv = iv })
assert(Crypto.aesDecrypt(key, ct, { mode = "cbc", iv = iv }) == "payload")

local gcmCt, tag = Crypto.aesEncrypt(key, "secret", { mode = "gcm", iv = "123456789012", aad = "hdr" })
local pt, err = Crypto.aesDecrypt(key, gcmCt, { mode = "gcm", iv = "123456789012", aad = "wrong", tag = tag })
assert(pt == nil and err ~= nil)   -- 篡改被拒绝
```

### 11.3 `Fs` 模块 (`require("Fs")`)

直接走 Linux 系统调用（`openat`/`statx`/`mkdirat`/`unlinkat`/`renameat`/`getdents64`），**完全免疫 `libc` Hook 递归**——当你的脚本 Hook 了 `fopen`/`open`/`read` 时，用 `Fs` 读写日志与文件不会触发自身 Hook。

| API | 返回 |
| :--- | :--- |
| `Fs.read(path)` / `Fs.readBytes(path)` | 文件内容字符串（文本 / 原始字节）；失败返回 `nil, err` |
| `Fs.write(path, data)` / `Fs.append(path, data)` | `true` / `false` |
| `Fs.exists(path)` / `Fs.isFile(path)` / `Fs.isDir(path)` | `boolean` |
| `Fs.stat(path)` | `{ size, isFile, isDir, mode, mtime, ... }` 或 `nil` |
| `Fs.mkdir(path, [recursive=true])` | `boolean`，默认递归创建父目录 |
| `Fs.remove(path)` / `Fs.rename(old, new)` | `boolean` |
| `Fs.list(dirPath)` | 子项名数组（不含 `.`/`..`） |

```lua
local Fs = require("Fs")
local dir = "/data/data/" .. require("Sys").packageName() .. "/files/logs"
assert(Fs.mkdir(dir))
Fs.write(dir .. "/a.txt", "line1\n")
Fs.append(dir .. "/a.txt", "line2\n")
assert(Fs.read(dir .. "/a.txt") == "line1\nline2\n")
assert(Fs.stat(dir .. "/a.txt").size == 12)
assert(#Fs.list(dir) == 1)
```

### 11.4 `Native.hookRegisterNatives([cb], [opts])`

监听 JNI `RegisterNatives` 动态注册——常用于脱壳后定位真正实现的 native 方法、或在加固 App 中拿到 `fnPtr` 直接 Hook。

- `cb(className, entries, rc)`：`entries` 为数组，每项含 `{ name, sig, signature, fnPtr, resolved }`
  - `fnPtr` 为注册的函数地址（`Ptr`），`resolved` 为 `Native.resolve(fnPtr)` 结果（所属 `.so` 与符号）
- 不传 `cb` 时自动把所属 `.so + offset` 打印到日志
- `opts.filter`：类名过滤（子串匹配，如 `"com.example.game"`）
- 返回句柄支持 `:enable([bool])` / `:isEnabled()` / `:unhook()` / `:isUnhooked()`

```lua
local Native = require("Native")
function onNativeInit()
    Native.hookRegisterNatives(function(clsName, entries, rc)
        for _, e in ipairs(entries) do
            print("RegisterNatives:", clsName, e.name, e.sig, e.resolved)
        end
    end, { filter = "com.example" })
end
```

### 11.5 自省、Smali 反汇编与交叉引用扩展

`DexClass` / `DexMethod` / `DexField` 在 §10.3 基础方法之上新增以下能力（详见 §10.3 表格）：

| 方法 | 说明 |
| :--- | :--- |
| `:info([opts])` | 紧凑自省表：基本信息 + 结构化成员摘要。`opts = { limit, smali = true, maxLines }` |
| `:summary([opts])` | 极简单表摘要，适合终端打印与 AI 消费；`opts = { maxLines, maxMethods, headersOnly }` |
| `:xrefs([opts])` | 交叉引用聚合：`{ callers, invokes, readers, writers, usingStrings, usingNumbers, usingFields }`；`opts = { limit }` |
| `:smali([opts])` | 纯 Kotlin Dalvik 反汇编（完整 DEX 035~041 指令、分支/`try-catch` 标签、`switch`/`array-data` payload） |
| `:snippet([opts])` | 带 `Descriptor:` 头部的可读片段，适合快速查看 |

`smali()` / `summary()` / `snippet()` 的公共参数：

- `maxLines`：最大输出行数，**默认 200~250（视方法不同）；`maxLines <= 0` 表示完整输出**，超限时末尾追加 `# ... truncated (N more lines; pass { maxLines = 0 } for full output)`
- `headersOnly`：仅输出签名/字段声明等头部，不含方法体（适合大类的类级 `smali()`）
- `maxMethods`：类级反汇编时最多展开的方法数

**离线能力**：缓存命中（`Dex.cached`）或 `Dex.method(...)` 构造的对象，`:smali()` / `:info()` / `:snippet()` 直接解包 APK 的 DEX，**全程不加载 `libdexkit.so`**；`bytes = ...`（内存 DEX）会话同样支持。

```lua
-- 离线：不开启会话、不加载 .so
local m = Dex.method("Lcom/app/MainActivity;->flag(I)V")
print(m:smali({ maxLines = 60 }))
print(m:info({ smali = true, maxLines = 40 }).smali)

-- 在线：交叉引用
Dex.with(function(d)
    local m2 = d:findMethod({ packages = { "com.app" }, name = "flag" })
    local x = m2:xrefs({ limit = 20 })
    print("callers:", #x.callers, "strings:", #x.usingStrings)
    print(m2:declaredClass():smali({ headersOnly = true, maxLines = 80 }))
end)
```

### 11.6 CLI 结构化输出 (`--json`)

`./splyra eval --json`、`info --json`、`doctor --json`、`logs list/show/pull/clean --json` 统一向 **stdout 输出单行合法 JSON**，诊断/进度日志自动分流到 **stderr**，便于管道与 AI 自动化消费：

```bash
./splyra doctor --json | jq '.summary'
# {"ok": 7, "warn": 0, "fail": 0}

./splyra eval --json -p com.app "return 1 + 1" | jq -r '.output'
```

### 11.7 `Bundle` 模块 (`require("Bundle")`) 与多文件 `.sly` 项目

通过 `./splyra init` 与 `./splyra -P <dir>` 运行项目包时，Zig 引擎会通过 `mmap` 零拷贝挂载 `.sly`（纯 ZIP STORE）压缩包并注册 LuaJIT `package.loaders`：

- `require("utils.helper")`：自动按序检索 `src/utils/helper.luac` ➔ `src/utils/helper.lua` ➔ `src/utils/helper/init.luac` ➔ `src/utils/helper/init.lua`（以及包根路径）。
- **三档分发与加载优先级**：**Tier 1 `RemoteFile`**（经 `ContentProvider` 管道流直写） ➔ **Tier 2 `/sdcard/Android/media/<pkg>/.splyra/`**（CLI 用 `adb push` 写入，依赖 adb shell 对目标目录有写权限；`--media` 可强制走此档） ➔ **Tier 3 `/data/local/tmp/`**（`--tmp`）。
- **关于 SAF**：模块内置的 SAF 授权页（MainActivity「授权 Android/media」按钮）目前只保存授权状态，`MediaSafStorage.writePackageFile()` 尚无调用方，**CLI 不使用它投递脚本**。在无 Root 且 adb shell 无法写入目标 media 目录的设备上，请改用 Tier 1 或 Tier 3。
- 资源包（`assets/` + `dex/` + `libs/`）与代码包分离存储，按 SHA256 校验未改动时自动跳过推送。

| 接口 | 说明 |
| :--- | :--- |
| `Bundle.read(path)` | 读取 `.sly` 包内任意文件内容（原始字节串），不存在返回 `nil` |
| `Bundle.exists(path)` | 判断包内路径是否存在（boolean） |
| `Bundle.list([prefix])` | 列出 `code.sly` 与 `res.sly` 中去重后的全部路径（可选按前缀过滤） |
| `Bundle.info()` | 返回 `{ active, codeCount, resCount, entry, manifest }` |
| `Bundle.extract(path, [opts])` | 按内容 SHA256 去重释放到目标应用私有 `code_cache/splyra_bundle/<hash>/`（重复启动秒级复用）；默认按后缀自动设权（`.so` `0755`、`.dex/.jar/.apk` `0444` 只读合规 Android 14+）；支持 `{ dest?, baseDir?, readonly?, executable?, mode?, force? }` |
| `Bundle.loadDex(path, [opts])` | 解析 `path` / `dex/<name>` / `dex/<name>.dex`：默认只读 `0444` 原子释放并调用 `DexClassLoader`，返回 `(ClassLoader, extractedPath)`；支持 `{ inMemory=true }` 走 `InMemoryDexClassLoader` 免落盘，及 `parent`/`nativeLibDir`/`asAppLoader`/`force` |
| `Bundle.loadSo(nameOrPath, [opts])` | 按当前进程 `Sys.abi()` 自动匹配 `libs/<abi>/<name>`、`libs/<abi>/lib<name>.so` 或 `jni/<abi>/...`，`0755` 释放并 `dlopen` 返回完整 Splyra `Module` 对象（可直接 `:call` / `:hook` / `:attach` / `:gotHook`） |

> **错误契约（Error Contract）**：
> - `Bundle.read(path)`：找不到返回 `nil`（不抛异常）。
> - `Bundle.extract(path, [opts])`：找不到或提取失败返回 `nil, err`（软失败，不抛异常）。
> - `Bundle.loadDex(path, [opts])` / `Bundle.loadSo(nameOrPath, [opts])`：找不到、提取失败或加载（`DexClassLoader` / `dlopen`）失败时直接抛出 Lua 错误（`luaL_error`）；如需容错回退，请使用 `pcall` 包裹。
>
> **补充**：`Java.loadDex(dexPath, optDirOrOpts)` 现也支持传入 `{ optDir?, nativeLibDir?, parent? }` 表，以及 `Java.loadDexBytes(bytes, [parent])` 直接内存加载。

### 11.8 独立模块 APK 打包 (`./splyra build`)

使用 `./splyra build <project_dir>` 可将任意 Splyra 项目秒级封装为**完全独立可安装的 Xposed 模块 APK**（基于 `./gradlew buildStub` 产出的极简 `:stub` 壳，无需 Gradle/源码环境）：

```bash
# 使用项目或全局 ~/.splyra/keystore.properties 正式签名打包
./splyra build ./my-mod --name "我的模块" --id com.author.mymod --scope com.target.app

# 本地临时测试签名 + 自动安装到手机（还支持 --ext .apK / --sly 单文件导出）
./splyra build ./my-mod --debug-sign --install
```

- **Stub 壳放置与查找顺序**：纯脚本用户拿到发布页分发的 `Splyra-stub-*.apk` 后，只需将其放到全局 **`~/.splyra/stub/`**（或单项目的 `<project>/.splyra/stub/`）即可直接运行 `./splyra build`（无需源码仓库、JDK 或 Gradle）；CLI 按 `--stub` ➔ `SPLYRA_STUB_APK` ➔ `<project>/.splyra/stub/` ➔ `~/.splyra/stub/` ➔ 仓库 `app/release/` 依次查找。
- **自动按需瘦身 (`dexkit`)**：默认 `"auto"` 扫描 `src/**/*.lua`；仅当脚本显式调用 `require("Dex")` 或 `Java.dex` 时才保留 `libdexkit.so`，否则自动裁剪以减小包体积（若仅使用离线描述符或需强制开关，可用 `--dexkit` / `--no-dexkit` 或在 `splyra.json` 配置 `build.dexkit`）。
- **Standalone 安全隔离**：打包后的独立模块内嵌只读 `assets/splyra_code.sly` / `assets/splyra_res.sly`（通过 `mmap` 零拷贝挂载），默认锁定内置加载源（不回退外部 `RemoteFile` / `/sdcard/Android/media` / `/data/local/tmp`）、默认关闭 `@splyra_repl` 调试套接字与持久化落盘日志（可按需加 `--debug-repl` / `--session-log` 开启）。
- **混合设置页与桌面图标开关**：
  - 支持 `--page <path>`（或在 `splyra.json` 配置 `"page"`，或按约定放置 `src/page.lua`）启用自定义 `Ui.Page` 设置页；传 `--no-page` 或 `--page ""` 可强制剥离自定义设置页并回退纯原生信息页。未配置时默认以纯原生详情页零延迟展示激活状态与作用域。
  - 默认隐藏桌面图标（仅从 LSPosed 模块设置打开），可通过 `--launcher-icon` / `splyra.json` 中 `launcherIcon: true` 启用 `<activity-alias>` 桌面入口，或 `--no-launcher-icon` 显式关闭。
  - CLI 会自动将 Manifest 中 `<provider>` 的 authority 从 `com.kulipai.splyra.stub.placeholder.XposedService` 改写为 `<id>.XposedService`，确保多个独立模块同时安装零冲突且均可使用 `RemotePreferences`。
- **4 级签名密钥优先级**（格式兼容 `keystore.properties`）：
  1. CLI 显式指定：`--keystore-props <file>` 或 `--keystore <jks> --ks-alias <alias> --ks-pass <pass|env:VAR|file:PATH>`
  2. 项目目录 `<project>/keystore.properties`（或 `splyra.json` 中 `signing.keystoreProperties`）
  3. 全局 `~/.splyra/keystore.properties` ➔ 仓库根目录 `keystore.properties`
  4. `--debug-sign` 自动生成并使用 `~/.splyra/debug.keystore`

### 11.9 `Protobuf` 模块 (`require("Protobuf")`)

基于纯 Zig 实现的无 Schema Protobuf Wire Format 递归解析器，适用于协议逆向、未混淆/无 `.proto` 二进制抓包载荷的即时解码与结构打印。

| API | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Protobuf.decodeRaw(bytes, [opts])` | 递归解码 Protobuf 二进制（直通支持 Lua 字节串、Java `byte[]` 与 `ByteBuffer`）。`opts = { recursive = true, maxDepth = 8, asMap = false }`。<br>每条记录含 `field`、`wire`、`wireName`，按类型附带 `value`/`sint`/`u64`/`i32`/`f32`/`f64`/`utf8`/`hex`/`raw`/`message` | `table \| nil, err` |
| `Protobuf.format(bytesOrDecoded, [opts])` | 格式化为 `protoc --decode_raw` 风格多行缩进文本；别名 `Protobuf.dump`（同样直通支持 Java `byte[]` / `ByteBuffer`） | `string \| nil, err` |
| `Protobuf.isProtobuf(bytes)` | 启发式快速判定二进制是否为合法 Protobuf（纯可读文本返回 `false`；支持 `byte[]` / `ByteBuffer`） | `boolean` |

```lua
local Protobuf = require("Protobuf")
local Crypto   = require("Crypto")

-- 常见场景：先解压 gzip / inflate 响应包，再判断并解码 Protobuf
local plain = assert(Crypto.gunzip(rawResp))
if Protobuf.isProtobuf(plain) then
    print(Protobuf.format(plain))
    local fields = Protobuf.decodeRaw(plain, { asMap = true })
    print("field #2 utf8:", fields[2] and fields[2].utf8)
end
```

### 11.10 原生插件 C ABI v1 与宿主实验室 (`Host Sandbox`)

为了让重型扩展能力（`Emu` / `Ebpf` / `Trace` 等）在独立仓库编译并按需接入而**不重复链接 LuaJIT**，Splyra 提供稳定 C99 ABI（`splyra_plugin.h`，`SPLYRA_PLUGIN_ABI_VERSION = 1`）：

- **懒加载与安全降级**：引擎在 `package.preload` 注册常见插件（`"Emu"`、`"Ebpf"`、`"Trace"`），首次 `require("<Name>")` 时按「用户导入目录 (`files/plugins/<abi>/libsplyra_<mod>.so`) → 包内捆绑 `.sly` libs → App `nativeLibraryDir`」顺序 `dlopen(..., RTLD_LOCAL | RTLD_NOW)` 并调用 `splyra_plugin_init(L, host, mod_name)`。若未安装 `.so`，返回一个降级桩表（`isAvailable()` 返回 `false`，任意方法调用返回 `nil, "plugin '<name>' not installed"`），绝不抛出崩溃。
- **插件生命周期与句柄集成**：插件通过 `SplyraHostApi` 共享宿主 `lua_*`、`log_msg`、`lock_lua/unlock_lua`、`push_ptr/try_read_ptr`、`try_read_bytes/free_bytes`、`register_reset_cb` 与 `register_handle`，在 `Splyra.reset()` 时自动逆序触发插件重置回调。
- **Host Sandbox（宿主本地实验室）**：在项目 `splyra.json` 中配置 `"mode": "sandbox"`（或在「新建项目」选择「本地实验室 / Host Sandbox」模板，或在编辑器右上菜单选择「本地沙箱运行」），即可直接在 Splyra 宿主进程内执行 Lua 脚本与 REPL 表达式（`runtimeMode() == "sandbox"`）。该模式**不依赖 LSPosed 或目标应用进程**，开放 `Sys`/`Log`/`Json`/`Crypto`/`Fs`/`Protobuf`/`Bundle`/`Kernel` 与原生插件模块，并自动向当前宿主 UID 签发 KPM Token（若 Root + `splyra_bridge.kpm` 可用）。

- **插件管理（App 页面 & CLI）**：
  - **App 内管理**：进入「设置 → 原生插件」，在独立管理页查看 `ABI v1` 兼容状态与已安装插件（含版本与来源），未安装 `Emu` 等官方扩展时可一键跳转对应 GitHub Releases 页面下载，并直接导入 `.so` 或含 `.so` 的 `.zip` 发行包。
  - **CLI 管理**：`./splyra plugin list` 列出设备端已安装插件及官方扩展；`./splyra plugin install emu`（自动从 `splyra-dev/splyra-emu` Releases 下载校验并推送安装，亦支持传入本地 `.so` / `.zip` 路径）；`./splyra plugin remove emu` 移除已导入插件。
- **官方 `Emu` 插件 (`splyra-emu`)**：独立以 `libsplyra_emu.so` 外部导入分发（基于 Unicorn ARM64），免目标注入即可在 Host Sandbox 中模拟运行 `.so`：支持 `Emu.new("arm64")`、`alloc`/`map`/`read`/`write`/`reg`/`setReg`/`run`、`loadElf`/`loadElfFile`、`stubImport`（固定返回或 Lua 回调）、`symbol`/`call`。详细 API 与发布包见 `splyra-dev/splyra-emu`（`Stage 4` 稳定并打 tag 后主仓将同步 `Emu` 类型存根）。

```lua
local Emu = require("Emu")
print("mode=", Splyra.runtimeMode(), "emu=", Emu.isAvailable())
for _, p in ipairs(Splyra.plugins()) do
    print(p.moduleName, p.installed, p.version, p.source)
end
```

### 11.11 `Syscall` 模块 (`seccomp-bpf` 用户态内联 syscall 拦截)

面向 **Magisk / 原版 KernelSU / 免 Root** 环境（无需 KPM 或 `ptrace`），内置基于 `seccomp-bpf` (`SECCOMP_RET_TRAP`) + `SIGSYS` + 固定地址白名单跳板 `splyraRawSyscall6` 的轻量用户态内联 `svc #0` 拦截器（当前支持 `arm64-v8a` Android）：

| API | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Syscall.isSupported()` / `Syscall.tsyncUsed()` | 检查当前架构是否支持 `seccomp-bpf` 拦截，以及是否已通过 `SECCOMP_FILTER_FLAG_TSYNC` 同步全线程 | `boolean` |
| `Syscall.hook(nrOrName, cbOrOpts, [cb])` | 拦截指定系统调用号或名称（如 `"openat"`, `"faccessat"`, `"newfstatat"`, `"statx"`, `"readlinkat"`, `"ptrace"`, `"uname"`）。支持函数回调 `cb(ctx)`（opts 表支持 `callback` / `onEnter` / `onHit` 别名）或无锁声明式表 `{ strArg = 1, match = "frida", matchArg, matchVal, skip = true, ret = -2 }` | `handle \| nil, err` |
| `Syscall.hidePath(pattern, [ret=-2])` | 快捷在 `openat`/`faccessat`/`newfstatat`/`statx`/`readlinkat` 上挂载无锁声明式路径隐藏规则 | `handle \| nil, err` |
| `Syscall.hooks()` / `Syscall.clear()` | 查询当前活跃规则（含 `slot`, `nr`, `enabled`, `hits`, `match`）或清空全部规则（`Splyra.reset()` 自动清理） | `table[]` / `integer` |
| `Syscall.raw(nrOrName, [a0..a5])` | 通过固定白名单 `svc #0` 跳板直接发起系统调用，绕过 `Syscall.hook` 规则且不递归触发 `SIGSYS` | `integer` |

- **`SyscallCtx` 方法（0 起始寄存器约定）**：`ctx:nr()`、`ctx:arg(i)`、`ctx:argPtr(i)`、`ctx:setArg(i, v)`、`ctx:argStr(i)`、`ctx:pc()`、`ctx:lr()`、`ctx:sp()`、`ctx:proceed()`（在放行真实 syscall 时临时释放全局 Lua 锁）。回调返回整数则直接跳过原调用并以该值作为返回；声明式规则直接在 `SIGSYS` 信号处理器内无锁完成过滤与返回，不进入 Lua VM。
- **句柄方法**：均实现统一 `HookHandle`（`:enable([bool])`、`:isEnabled()`、`:unhook()`、`:isUnhooked()`、`:hits()`）。

```lua
local Syscall = require("Syscall")
if Syscall.isSupported() then
    -- 1) 声明式无锁拦截（高吞吐，不进 Lua VM）
    local h1 = assert(Syscall.hidePath("magisk_probe"))
    -- 2) 函数回调：查看路径，命中返回 -2 (-ENOENT)，其余走白名单 svc 放行
    local h2 = assert(Syscall.hook(Syscall.NR_OPENAT, function(ctx)
        local path = ctx:argStr(1)
        if path and path:find("secret_probe", 1, true) then
            return -2
        end
        return ctx:proceed()
    end))
end
```

---

## 12. Kernel 模块 (`require("Kernel")`)

基于 KernelPatch 常驻桥接模块 `splyra_bridge.kpm`（v0.7.0+）的内核级反检测与系统调用引擎（当前仅限 `arm64-v8a`，需设备通过 APatch 加载配套 `splyra_bridge.kpm` 并在 Splyra 设置中开启 Root 模式）。相比用户态 Hook，它直接工作在 Linux 系统调用与进程页表上下文中，可直接捕获/伪装加固二进制里的内联 `svc #0` 系统调用且不触碰目标 `.text` 段字节。

### 12.1 授权握手、时机、并发上限与独立打包降级

- **零 SuperKey 自动授权**：在 Splyra 设置页开启 Root 模式后，无论是 App 内部署还是通过 `./splyra -p <pkg> -s / -P / push / resume` 推送，Splyra 都会通过 `libsu` `RootService` 向 `splyra_bridge.kpm` 申请目标包 UID 的随机 64 位 Session Token，并写入由 LSPosed 框架托管的 RemoteFile（`splyra_kp_token_<pkg>`）；脚本启动前 `SplyraModule` 会自动完成注入，`Lua` 中可直接调用 `Kernel.isAvailable()`。
- **进程生命周期隔离**：从目标进程注册的所有规则、策略与事件 RingBuffer 默认绑定当前 `TGID`；在 `Splyra.reset()`、CLI `scripts clear`、`Kernel.clear()` 或目标进程退出时（内核 `do_exit` Hook），所有规则与内存自动回收清理，不会污染系统或其它进程。
- **调用时机与搭配使用**：
  - `hidePath` / `redirectPath` / `hideMaps` / `hideFd` / `spoofUname` / `hideTracerPid` / `blockPtrace` / `blockSelfKill` / `traceSyscall` / `hookSyscall` 不依赖 `.so` 加载，**越早越好**：建议直接写在脚本顶层或 `onNativeInit()` 内（运行在 `onModuleLoaded` 最早阶段，早于 `Application` 与多数业务 `.so` 初始化）。
  - `readMem` / `writeMem` / `patchBytes` / `patchHex` / `nop` / `retBool` / `retInt` / `scanMem` / `watchHw` 依赖目标虚拟地址，需等对应 `.so` 映射进内存后在 `Native.onLoad("libxxx.so", function(mod) ... end)`（或 REPL）中调用。
  - `Kernel` 可与 `Native` / `Java` / `Ui.HookSwitch` 自由搭配使用：`ev.pc` / `ev.lr` 可直接传入 `Native.resolve()`，全部规则句柄与 `Kernel.patch*`/`nop`/`retBool`/`retInt` 补丁句柄均兼容 `Ui.HookSwitch`（同一地址避免同时混用 `Native.patchHex` 与 `Kernel.patch*` / `Kernel.writeMem`）。
- **多应用并发与内核资源上限**：KPM 按 `uid + owner_tgid` 隔离，**支持多个目标应用同时启动运行**；全局静态槽位池上限如下：
  - 并发授权会话：最多 **16** 个不同 UID（`MAX_SESSIONS`）；并发异步事件 RingBuffer：最多 **8** 个进程（`MAX_EVENT_RINGS`，每环容量 **512** 条、`pollEvents` 单次上限 **64** 条、`str` 最长 **255** 字节保留尾部）；
  - 全局规则池：`hidePath` **64** 条、`redirectPath` **32** 条、`hideMaps` **32** 条、`hideFd` **32** 条、`spoofUname` **16** 条、策略 **32** 项、`traceSyscall`/`hookSyscall` **64** 条、`watchHw` 每进程 **16** 条规则 / 全局 **256** 个线程绑定（单线程受 ARM64 硬件调试寄存器限制约 4 执行断点 + 4 观察点）、单次 `readMem`/`writeMem` 上限 **256 KiB**、`setRegs` 单条最多 **4** 个寄存器。
- **独立打包模块（Standalone APK）降级行为**：独立 Xposed 模块默认不注入 KPM Token，但 `require("Kernel")` 不会抛错：`Kernel.isAvailable()` 返回 `false`，其余 `Kernel.*` 接口优雅返回 `(nil, "Kernel session token not set ...")` 而不会崩溃。请务必先判断 `if Kernel.isAvailable() then ... end`，不要在未检测时直接 `assert(...)`，即可让同一份脚本兼容独立模块与调试环境。

| API | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Kernel.isAvailable()` | 检测配套 `splyra_bridge.kpm` 是否已加载且当前进程已完成授权握手 | `boolean` |
| `Kernel.ping()` | 探测内核桥接模块版本、`kpver` 及当前 `uid`/`tgid` | `string \| nil, err` |
| `Kernel.diag()` | 查询内核诊断信息：`version`/`kpver`/`hwbpMode`/`brpSlots`/`wrpSlots`/`mdscrEl1`/`hooks`（含 `openat2`/`faccessat2`/`statx`/`inotify`/`uname` 状态）及最近 32 条环形日志 `logs`（`v0.7.0+`） | `table \| nil, err` |
| `Kernel.setToken(hexStrOrNum)` / `Kernel.getToken()` | 手动覆盖或读取当前会话 64 位十六进制 Token（一般无需手动调用；传 `nil` 清空） | `boolean, [err]` / `string \| nil` |
| `Kernel.listRules()` | 查看当前进程/UID 的全部活跃隐藏/重定向/Maps/FD/Uname/策略/Syscall 规则与命中次数 | `string \| nil, err` |
| `Kernel.clear([opts])` | 清空当前进程在内核态与本地的全部规则、策略与回调引用；传 `{ allUid = true }` 时一并清空同 UID 其它进程与 UID 持久规则 | `integer \| nil, err` |

- **进程与 UID 双作用域（多进程 / Termux 子 Shell）**：从目标进程注册的规则默认绑定当前 `TGID`（`scope = "process"`），进程退出或 `Kernel.clear()` 时自动回收。若目标是多进程应用（WebView / 独立安全检测进程）或需要在 Termux 中同时作用于 `bash` / `uname` 等子进程，可在规则接口传入 `{ scope = "uid" }`（或 `{ allUid = true }`），使规则对该 UID 全部进程生效；卸载时调用 `h:unhook()` 或 `Kernel.clear({ allUid = true })` 即可。

### 12.2 文件路径伪装、Maps 过滤与反反调试策略

所有路径、Maps、FD/Uname 伪装与反调试策略 API 均返回统一 `HookHandle`（支持 `:enable([bool])`、`:isEnabled()`、`:unhook()`、`:isUnhooked()`，可直接传给 `Ui.HookSwitch` 一键开关；多数均支持可选 `{ scope = "uid" }` / `{ allUid = true }`）：

| API | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Kernel.hidePath(pattern, [opts])` | 在内核 Syscall 层（`openat`/`openat2`/`faccessat`/`faccessat2`/`newfstatat`/`statx`/`readlinkat`/`inotify_add_watch`/`getdents64`）隐藏路径与目录枚举项；`opts = { scope = "uid" }` 可全 UID 生效 | `handle \| nil, err` |
| `Kernel.unhidePath(pattern)` | 按子串移除路径隐藏规则，返回移除数量 | `integer \| nil, err` |
| `Kernel.redirectPath(fromPattern, toPath, [opts])` | 命中 `fromPattern` 时在内核态将路径参数替换为 `toPath`（涵盖 `statx` / `inotify_add_watch`），且自动记录原始路径以便 `readlinkat("/proc/*/fd/<fd>")` 返回真实来源路径而非伪造目标路径（`v0.7.0+`） | `handle \| nil, err` |
| `Kernel.unredirectPath(fromPattern)` | 按 `fromPattern` 移除路径重定向规则，返回移除数量 | `integer \| nil, err` |
| `Kernel.hideMaps(keywordOrList, [opts])` | 实时剔除目标读取 `/proc/self/maps`（含 `smaps`、`mountinfo`、`mounts` 及 `/proc/<tgid>/maps`）中匹配关键字的行；支持单字符串或数组，可与 `openat` 通用 Syscall 规则安全共存 | `handle \| nil, err` |
| `Kernel.unhideMaps(keyword)` | 移除指定 `maps` 过滤关键字 | `integer \| nil, err` |
| `Kernel.hideFd(pattern, [opts])` | 隐藏目标路径匹配 `pattern` 的 `/proc/*/fd/<n>` 目录项与 `readlinkat("/proc/*/fd/<n>")` 符号链接（返回 `-ENOENT`，`v0.7.0+`） | `handle \| nil, err` |
| `Kernel.unhideFd(pattern)` | 按匹配子串移除 FD 隐藏规则，返回移除数量（`v0.7.0+`） | `integer \| nil, err` |
| `Kernel.spoofUname(opts)` | 拦截 `__NR_uname` 并篡改 `utsname` 字段：`opts = { sysname, nodename, release, version, machine, scope? }`（每项最多 64 字节；传 `scope = "uid"` 可同步作用于同 UID 子进程，`v0.7.0+`） | `handle \| nil, err` |
| `Kernel.hideTracerPid([enabled], [opts])` | 实时将读取 `/proc/*/status` 返回的 `TracerPid` 改写为 `0`（默认 `true`），支持 `{ scope = "uid" }`，可与 `openat` 通用 Syscall 规则共存 | `handle \| nil, err` |
| `Kernel.blockPtrace([enabled], [opts])` | 拦截内联/直调 `ptrace` 反调试探测（`PTRACE_TRACEME` 伪装返回 `0`，`ATTACH`/`SEIZE` 返回 `-EPERM`），支持 `{ scope = "uid" }` | `handle \| nil, err` |
| `Kernel.blockSelfKill([enabled], [opts])` | 拦截针对自身的致命信号（`kill`/`tkill`/`tgkill`）及非零 `exit_group`；`opts = { blockExitGroup = true, scope = "uid" }` | `handle \| nil, err` |
| `Kernel.getPolicies()` | 返回 `{ hideTracerPid, blockPtrace, blockSelfKill, blockExitGroup }` 当前生效策略位图 | `table \| nil, err` |

### 12.3 通用 Syscall 追踪/拦截引擎与 RingBuffer 监控

| API | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Kernel.syscallNr(name)` / `Kernel.syscallName(nr)` | 常用 ARM64 系统调用名与编号互转 | `integer \| nil` / `string \| nil` |
| `Kernel.traceSyscall(nrOrNames, [cb], [opts])` | 异步 RingBuffer 追踪指定或一组 Syscall（直接捕获内联 `svc #0`）；支持同号挂载多条独立过滤/追踪规则；`opts = { match, strArg, matchArg, matchVal, scope? }` | `handle \| nil, err` |
| `Kernel.hookSyscall(nrOrName, opts)` | 通用声明式 Syscall 拦截/篡改；`opts = { match, strArg, matchArg, matchVal, setArgs, skip, ret, setRet, trace, onMatch, scope? }`；`setArgs` 可按 0 起始寄存器索引静态替换 `x0..x5`，且可单独使用而不产生事件；支持 `AT_FDCWD = -100` 等有符号 32 位负值 `matchVal` 匹配 | `handle \| nil, err` |
| `Kernel.traceNet([callback], [opts])` | 组合追踪 `socket` / `connect` / `sendto` / `recvfrom`；回调收到原始 syscall 事件及 `x0..x5`，不自动解析/复制 sockaddr 或网络负载。支持 `matchArg`/`matchVal` 数值过滤；显式传入 `match` 或 `strArg` 会返回说明性错误（这四个 syscall 没有可安全作为 C 字符串读取的默认参数） | `handle \| nil, err` |
| `Kernel.redirectConnect(fd, sockaddrPtr, sockaddrLen)` | 对指定 fd 的 `connect` 静态替换 sockaddr 指针与长度；缓冲区必须是当前目标进程内有效且在规则存活期内稳定的地址（可由 LuaJIT FFI 持有），不会复制地址内容 | `handle \| nil, err` |
| `Kernel.pollEvents([maxCount])` | 非阻塞拉取当前进程 RingBuffer 事件数组。省略或传 `nil` 默认拉取最多 `64` 条；传参必须为 `1..64` 的有限整数，非法/越界返回 `nil, err` | `Event[] \| nil, err` |
| `Kernel.ringStats()` | 查询当前进程与 UID 持久事件 RingBuffer 的状态 `{ dropped, pending, capacity }`（容量固定 `512`） | `table \| nil, err` |

- **网络 API 边界**：`traceNet` 当前只做四类 syscall 的异步原始参数观测，可用 `matchArg`/`matchVal` 数值过滤；由于这些 syscall 的参数是整数、指针或二进制缓冲区，显式传入 `match` 或 `strArg` 会返回说明性错误（需要字符串过滤时请改用 `traceSyscall` 选择具有 C 字符串参数的 syscall）。不缓存/解码 sockaddr，也不捕获数据包负载；`redirectConnect` 只替换 `connect` 的 sockaddr 指针/长度，调用方必须提供目标进程内持续有效的结构体缓冲区。它不是通用 socket 层代理，也不支持自动 DNS/IPv4/IPv6 构造。
- **参数改写与多规则语义**：`hookSyscall(..., { setArgs = { [0] = value, [1] = value } })` 在 syscall 原函数执行前改写 ARM64 `x0..x5`；键为 0 起始参数索引，值可为整数、`Ptr`、或十进制/`0x` 字符串。仅对静态值生效，**不会同步调用 Lua**；字符串/结构体指针指向的数据不会自动复制或改写。多个匹配规则按规则槽位顺序应用，同一参数由最后一条设置该参数的规则获胜。`setArgs` 可作为唯一动作注册；除非另外设置 `trace = true` 或 `onMatch`，纯改写规则不会写入事件。它使用新增 ABI 命令 26，旧命令 12 的布局不变；旧 KPM 不支持此能力时会返回错误。同一 `nr` 下挂载多条规则时，所有匹配规则都会累计 `hits`；每条启用 `trace` / `onMatch` 的规则独立投递事件。
- **`Event` 结构字段**：`seq`、`tsNs`、`ruleId`、`kind`（`"trace"` / `"hook"`）、`nr`、`name`、`uid`、`tgid`、`tid`、`args`（1 起始数组 `[1]..[6]`）、`regs`（按名访问 `{ x0..x5, sp, lr, pc }`）、`pc`（`Ptr`，`svc #0` 后返回地址，可直接传给 `Native.resolve(ev.pc)` 溯源暗桩偏移）、`lr`（`Ptr`）、`sp`（`Ptr`）、`ret`、`skipped`、`hasRet`、`str`（可选，最长 255 字节，超长路径自动保留 `...` 结尾文件名）。注：`matchArg` / `strArg` 传参为 **0 起始**（`0..5` 对应 `x0..x5`），`ev.args` 为 Lua **1 起始**（`[1]..[6]`），推荐优先读取 `ev.regs.x0..x5` 避免混淆。
- **句柄切换与开关联动**：`traceSyscall` / `hookSyscall` / `watchHw` 返回句柄同样实现 `:enable([bool])`、`:isEnabled()`、`:unhook()`、`:isUnhooked()`；其中 `:enable(false)` 临时静音但不释放规则槽位，适合直接绑定 `Ui.HookSwitch`。

```lua
local Kernel = require("Kernel")
local Native = require("Native")

function onNativeInit()
    if not Kernel.isAvailable() then return end

    -- 1) 反检测与反反调试组合（放在 onNativeInit/顶层尽早生效，均返回统一 HookHandle）
    Kernel.hidePath("frida")
    Kernel.hideMaps({ "frida", "lsposed", "libsplyra", "magisk" })
    local tracerH = assert(Kernel.hideTracerPid(true))
    Kernel.blockPtrace(true)
    Kernel.blockSelfKill(true)
    -- 支持绑定悬浮窗开关：Ui.HookSwitch("伪装 TracerPid", tracerH)

    -- 2) 同一系统调用挂载多条独立条件追踪/拦截规则（支持 AT_FDCWD=-100 与 Native.resolve(ev.pc) 溯源）
    Kernel.traceSyscall("openat", function(ev)
        local loc = ev.pc and Native.resolve(ev.pc)
        print(string.format("[SC %s] str=%s from=%s ret=%d",
            ev.name or tostring(ev.nr), tostring(ev.str), tostring(loc or ev.pc), ev.ret))
    end, { matchArg = 0, matchVal = -100 })

    Kernel.hookSyscall("openat", { match = "su", skip = true, ret = -2 })

    -- 网络追踪会返回原始寄存器参数；sockaddr 指针只在原 syscall 时有效，建议即时 Kernel.readMem
    Kernel.traceNet(function(ev)
        print("net syscall", ev.name, ev.args[1], ev.args[2], ev.args[3])
    end)
    -- 静态改写数值/指针参数；如需替换字符串内容，须另行准备目标进程可读的缓冲区
    -- Kernel.hookSyscall("openat", { match = "su", setArgs = { [0] = -100 } })

    -- 3) 监控异步 RingBuffer 积压与丢包
    local st = Kernel.ringStats()
    if st and st.dropped > 0 then
        print("ring dropped:", st.dropped, "pending:", st.pending)
    end
end
```

### 12.4 无痕内存读写、COW 热补丁、特征码扫描与 ARM64 硬件断点

基于内核 `access_process_vm` / `access_remote_vm`（`FOLL_FORCE`）与 `register_user_hw_breakpoint` + `perf_event_output_forward` / `perf_bp_event` Hook（`splyra_bridge.kpm` v0.7.0+），不经过 `ptrace`、不打开 `/proc/pid/mem`、也不调用 `mprotect`（`/proc/maps` 仍保持 `r-xp`）即可完成内存读写、COW 静默热补丁、受保护段特征码扫描与硬件断点/观察点监控。

| API | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Kernel.readMem(addr, len, [opts])` | 无痕读取用户态内存（`len` 范围 `1..262144`，携带 `FOLL_FORCE` 可读隐藏/保护页）；`opts = { pid }`（默认当前进程，非 Root 限同 UID 进程） | `string \| nil, err` |
| `Kernel.writeMem(addr, data, [opts])` | 无痕写入用户态内存（支持 Lua 字符串、Java `byte[]`、`ByteBuffer`，写后自动 `flush_icache_all`）；`opts = { pid, force = true }`，开启 `force` 可走 COW 写 `.text` 只读页且 `/proc/maps` 仍保持 `r-xp` | `integer \| nil, err` |
| `Kernel.patchBytes(addr, bytes, [opts])` / `Kernel.patchHex(addr, hexStr, [opts])` | 基于 `readMem` 备份原字节 + `writeMem(force=true)` COW 写入的无痕热补丁语法糖（`1..64` 字节，`opts = { pid, force = true, apply = true }`）。**注意区分格式**：`patchBytes` 接收**原始二进制字节**（如 `"\x1f\x20\x03\xd5"` / `byte[]`；若传 `"4142"` 会按 ASCII 写入），十六进制文本请用 `patchHex(addr, "1F 20 03 D5")`；返回句柄同时实现 `MemoryPatch`（`:modify()`/`:restore()`/`:isApplied()`）与 `HookHandle`（`:enable([bool])`/`:isEnabled()`/`:unhook()`/`Splyra.reset()` 自动还原）（`v0.7.0+`） | `patch \| nil, err` |
| `Kernel.nop(addr, [count=1], [opts])` / `Kernel.retBool(addr, [val=true], [opts])` / `Kernel.retInt(addr, val, [opts])` | 常用 ARM64 无痕 COW 补丁快捷构造器：`nop`（`1..16` 条）、`retBool`、`retInt`（32 位整数），均不触发 `mprotect` 且兼容 `Ui.HookSwitch` 与 `Splyra.reset()` 自动还原（`v0.7.0+`） | `patch \| nil, err` |
| `Kernel.scanMem(pattern, [opts])` / `Kernel.scanMem(moduleName, pattern, [opts])` | 基于内核 `FOLL_FORCE` 页表读取的 IDA 通配符扫描器（支持 `??`/`?`，最长 128 字节）；`opts = { module, start, endAddr, size, perms, pid, limit = 64 }`（`limit` 上限 1024）。未指定 `perms` 时连同 `---p` 保护段一并扫描且跳过未映射空洞不崩溃（`v0.7.0+`） | `Ptr[] \| nil, err` |
| `Kernel.watchHw(addr, [opts], [cb])` | 安装 ARM64 硬件断点/观察点并自动完成单步重装；`opts = { mode = "x"\|"w"\|"r"\|"rw", size = 1\|2\|4\|8, tid = 0, allThreads = false, once = false, setRegs = { x0 = ..., pc = "lr" }, setReg, onHit }` | `handle \| nil, err` |
| `Kernel.watchExit([opts], [cb])` | 注册 KPM `do_exit` 进程/线程退出监控（需 `splyra_bridge.kpm v0.10.0+`，推荐在 Pure-KPM 宿主代理模式下监听目标崩溃）；`opts = { threads = false, persistUid = true }`；回调收到 `kind = "exit"` 事件（含 `signal`、`signalName`、`status`、`exitCode`、`isGroupLeader`、`coredump`、`isCrash`、`tgid`、`tid`） | `handle \| nil, err` |
| `Kernel.lastExits([limit=32])` | 查询当前 UID 最近捕获的 `do_exit` 退出历史（`1..32` 条，最新在前，需 `splyra_bridge.kpm v0.10.0+`）；只要目标 UID 存在活跃会话或退出监控，组长退出时会自动记录 | `ExitRecord[] \| nil, err` |

- **约束与自动多槽位**：
  - 地址 `addr` 必须按 `size` 对齐（`addr % size == 0`），且 `mode = "x"`（执行断点）固定要求 `size = 4`；分配调试寄存器槽位前 KPM 会通过 `access_process_vm` 探针校验目标地址在当前进程已映射可读（如传入 `0x1000` 等未映射地址直接返回 `nil, "FAULT"`）。受硬件调试寄存器限制，每个线程可用执行断点与观察点各约 4 个。
  - **入口零字节篡改返回值语义**：在函数入口（第一条指令）命中执行断点时，`x0` 尚为入参而非返回值；若只改 `x0` 而不改 `pc`，函数体会继续执行并覆盖 `x0`。零字节篡改返回值请使用 `setRegs = { x0 = 1, pc = "lr" }`（`pc = "lr"` 直接跳回调用方，跳过整个函数体）。
  - **TBI / MTE 高位地址**：Android ARM64 Scudo 堆分配的带 tag 指针（如 `0xb4000072...`）已由 KPM 自动去标签；Lua 侧传参请务必直接传入 `Ptr`（`Native.ptr` / FFI cdata）或 `"0x..."` 十六进制字符串，切勿使用 `tonumber(ffi.cast("uintptr_t", p))`（LuaJIT `number` 为 double，超过 $2^{53}$ 会丢失低位精度）。
  - **设备内核兼容性**：部分 OEM 或定制内核（如启动参数含 `nodebugmon` 或内核 perf 硬件断点事件层未上报调试异常）虽可正常写入 `DBGBVR`/`DBGWVR` 寄存器，但可能不会产生命中事件；使用 `Kernel.watchHw` 前建议先用 `Kernel.pollEvents()` 自测是否触发，并可通过 `dmesg | grep splyra_bridge` 查看 `mdscr`/`b0`/`w0` 与命中诊断日志。
  - 省略 `tid` 或传 `0` 时至少挂载当前线程；若内核提供安全获取/释放其他线程引用所需的符号，也会一并尝试挂载进程主线程，但主线程的可选挂载失败不会回滚当前线程规则。显式设置 `allThreads = true` 会先安装 `wake_up_new_task` 继承路径，再通过 Bionic `opendir/readdir` 枚举 `/proc/self/task` 并挂载存量线程，竞态重复挂载会幂等去重；目录打开/读取失败或没有枚举到有效 TID 时返回 `nil, err` 并回滚规则。规则上限为每进程 16 条，线程绑定池全局 256 个。返回句柄的 `allThreadsComplete` 表示存量线程是否全部挂载，`threadsSkipped` 为因内核能力不支持而跳过的线程数；部分 4.19 内核未导出可用的 `put_task_struct` 时，存量非当前线程会被跳过，但当前线程规则保留，新线程继承路径仍可运行，并由句柄和 WARN 日志报告部分覆盖。新增线程超过容量或设备内核未导出 `wake_up_new_task` Hook 时仍无法完整覆盖。`allThreads = true` 不可与非零 `tid` 同时使用。`:enable([bool])` / `:unhook()` / `Splyra.reset()` / 线程与进程退出时由内核自动停用或反注册回收。
  - `poc_client` 调试命令说明：`mem-read`/`mem-write` 传 `pid=0` 时读写 `poc_client` 自身内存，跨进程调试需传入目标 `pid`；运行 `mem-read`/`mem-write`/`hwbp-add`/`ring-stats`/`sc-*` 等数据面命令时需切到目标 UID 执行（如 `su <uid> -c "/data/local/tmp/poc_client <token> ring-stats"`），否则会因 UID 与 Token 不匹配返回 `EINVAL`。
- **`hwbp` 事件字段**：`kind = "hwbp"`、`mode`、`size`、`pc`（`Ptr`）、`addr`（`Ptr`）、`lr`（`Ptr`）、`sp`（`Ptr`）、`hits`、`args`（1 起始 `x0..x5`）、`regs`（`{ x0..x5, sp, lr, pc }`）、`tid`、`ruleId`。

```lua
local Kernel = require("Kernel")
local Native = require("Native")

function onNativeInit()
    if not Kernel.isAvailable() then return end

    -- readMem / writeMem / watchHw 需要目标库加载后的虚拟地址，配合 Native.onLoad 使用
    Native.onLoad("libtarget.so", function(mod)
        local fn = mod:symbol("check_sig")
        if not fn then return end

        -- 1) 无痕读取指令字节；或用 writeMem(fn, "\x20\x00\x80\x52\xc0\x03\x5f\xd6") 保持 r-xp
        local raw = assert(Kernel.readMem(fn, 16))
        print("bytes hex len:", #raw)

        -- 2) 零字节改写硬件执行断点：入口命中时写 x0 = 1 并把 pc 切到 lr，直接返回 1 跳过函数体
        local hw = assert(Kernel.watchHw(fn, {
            mode = "x",
            once = true,
            setRegs = { x0 = 1, pc = "lr" },
        }, function(ev)
            print(string.format("[HWBP] pc=%s lr=%s x0=%d hits=%d",
                tostring(ev.pc), tostring(ev.lr), ev.regs.x0, ev.hits))
        end))
        -- 随时暂停/卸载：hw:enable(false) / hw:unhook()
    end)
end
```

### 12.5 无注入 Pure-KPM 代理模式与远程自省

当目标具备强反注入/完整性检测（连 LSPosed/Xposed 或宿主模块加载都不能进入目标进程）时，可使用 **Pure-KPM 代理模式**：脚本仅运行在 Splyra 宿主进程自己的 `Host Sandbox` 中，通过 `splyra_bridge.kpm`（`v0.9.0+`）的 **Proxy Session** 跨 UID 对目标应用生效，**目标应用无需加入 LSPosed 作用域，也不加载任何 `.so`**：

| 接口 | 说明 | 返回值 |
| :--- | :--- | :--- |
| `Kernel.target()` | 返回当前代理绑定的目标上下文 `{ package, uid, pid, isProxy }` | `table` |
| `Kernel.setTargetPid(pid)` | 设置当前默认目标 PID（传 `nil` 或 `0` 清除）；绑定后 `readMem`/`writeMem`/`patch*`/`scanMem`/`watchHw`/`vmas`/`modules` 省略 `pid` 时自动指向该目标 | `boolean, [err]` |
| `Kernel.pids([pkg])` / `Kernel.pid([pkg])` | 查询包名对应的全部活跃 PID（主进程优先）或首个 PID；省略 `pkg` 使用当前绑定的代理目标 | `integer[] \| nil, err` / `integer \| nil` |
| `Kernel.waitProcess([pkg], [timeoutMs], [intervalMs])` | 轮询等待目标应用进程启动（也支持 `(pkg, { timeoutMs, intervalMs })`） | `integer \| nil, err` |
| `Kernel.vmas([pid])` | 读取目标进程真实 `/proc/<pid>/maps` 段列表（宿主 Root 读取，不惊动目标内部 syscalls，绕过 `hideMaps`） | `Vma[] \| nil, err` |
| `Kernel.modules([pid])` / `Kernel.module(name, [pid])` | 枚举或按文件名查找目标进程内已加载 `.so`，返回 `{ name, path, base, endAddr, size, pid, symbol }` | `RemoteModule \| nil, err` |
| `mod:symbol(symName)` | 纯通过 `Kernel.readMem` 解析目标远程进程内 ELF64 动态符号表（`DT_GNU_HASH` / `DT_HASH`）并返回虚拟地址 `Ptr` | `Ptr \| nil, err` |
| `Kernel.waitModule(name, [opts])` | 轮询等待目标进程加载指定 `.so`（`opts = { timeoutMs = 15000, intervalMs = 100, pid }`） | `RemoteModule \| nil, err` |

**CLI 工作流（免作用域 / 免目标重启注入）**：

```bash
./splyra kpm status                              # 检查 KPM 代理支持状态与当前附着目标
./splyra kpm attach -p com.example.target --launch
./splyra kpm eval -p com.example.target '
    local pid = assert(Kernel.waitProcess(5000))
    local libc = assert(Kernel.waitModule("libc.so", 5000))
    local sym = assert(libc:symbol("open"))
    return string.format("pid=%d libc=%s open=%s magic=%q",
        pid, tostring(libc.base), tostring(sym), Kernel.readMem(libc.base, 4))
'
./splyra kpm run -p com.example.target -s ./pure_kpm.lua
./splyra kpm detach -p com.example.target        # 释放目标 UID 全部代理规则与 Token
```

- 在代理会话中调用 `Kernel.hidePath` / `hideMaps` / `hideFd` / `spoofUname` / `traceSyscall` / `hookSyscall` /反调试策略等规则自动按目标 UID 作用域下发到目标进程，无需 `{ allUid = true }`。
- `Kernel.watchHw(addr, { mode = "x", allThreads = true }, cb)` 在代理模式下会自动填充目标默认 `pid` 并通过宿主 Root 枚举 `/proc/<pid>/task` 覆盖存量与后续新建线程。
