# Splyra Lua 编辑器支持

为 VS Code、Neovim、IntelliJ IDEA 等编辑器提供 Splyra 脚本的**语法补全、类型提示与参数检查**。

不需要安装任何 Splyra 专用插件 —— 所有基于 LSP 的 Lua 编辑器都通用。

## 快速开始

1. VS Code 安装扩展 **Lua**（作者 sumneko，即 LuaLS）
2. 打开本仓库根目录（`.luarc.json` 自动生效）
3. 打开 `lua-stubs/_example/example.lua`，把光标放到 `Java.` 后面按 `Ctrl+Space`
4. 确认无误后，在任意 `examples/*.lua` 里写 `Java.` 都会有补全

> 改过 `.luarc.json` 或新增存根后，需要 **Reload Window**（LuaLS 只在启动时扫描一次库）。

## 已验证的能力

以下结果通过真实 LuaLS 3.19.2 + LSP 协议实测：

| 能力 | 结果 |
|---|---|
| 8 个模块成员补全 | ✅ Java 34 / Dex 28 / Native 36 / Sys 20 / Crypto 15 / Log 13 / Fs 12 / Json 5 |
| 参数类型检查 | ✅ `Java.use(123)` → `Cannot assign integer to parameter string` |
| 未知成员检查 | ✅ `Log.nonexistentMethod()` → `Undefined field` |
| 支持 `:` 方法调用 | ✅ `cls:findMethod(q)` 可解析 |

## 目录布局

仓库根目录只放三层与编辑器相关的东西：配置文件、存根目录、示例。

```
.luarc.json           LuaLS 配置（编辑器入口）
lua-stubs/            语法支持目录
├── README.md         本文档
├── _example/
│   └── example.lua   验证示例（语法完整，可直接运行）
├── Java.lua          ← 文件名 = 模块名，必须严格一致
├── Dex.lua
├── Native.lua
├── Log.lua
├── Sys.lua
├── Json.lua
├── Crypto.lua
└── Fs.lua
```

`doc/` 只放文档与 skill（`api.md`、`splyra-hook/`），不放任何编辑器配置。

## 编写存根的三条硬性规则

这三点是踩坑后总结出来的，缺一不可：

### 1. 文件名必须与 `require` 的字符串完全一致

LuaLS 用 `runtime.path` 模板（默认 `?.lua`）在 `workspace.library` 里找文件。

```
require('Java')  →  lua-stubs/Java.lua            ✅
require('Java')  →  lua-stubs/splyra-java.lua     ❌ 找不到
```

### 2. 文件必须 `return` 模块表

```lua
---@meta
---@class SplyraJava
local Java = {}

function Java.use(name) end

return Java   -- ← 必须有，否则 require 拿到的是 unknown
```

只写 `---@class` 而不 return，`require` 无法推断类型，成员全部无补全。

### 3. 一个模块一个文件

`require` 只能命中一个路径。多个模块塞进同一文件，除第一个外全部失效。

## `.luarc.json` 关键配置

```json
{
  "runtime.version": "LuaJIT",
  "workspace.library": ["lua-stubs"],
  "workspace.ignoreDir": [".git", "app", "build"],
  "diagnostics.libraryFiles": "Disable",
  "diagnostics.globals": ["dump", "onPackageReady", "..."]
}
```

| 配置 | 作用 |
| :--- | :--- |
| `workspace.library` | 把存根目录纳入索引。相对路径以工作区根为基准 |
| `diagnostics.libraryFiles: "Disable"` | 不诊断存根文件本身（避免 `missing-return` 等噪音刷屏） |
| `diagnostics.globals` | 声明生命周期回调与全局 `dump`，避免误报 undefined-global |

**不要**加 `$schema` 字段：VS Code 会尝试从 GitHub 拉取 schema，在无网络或受限环境会报「不受信任」警告。该字段只影响 `.luarc.json` 自身的校验提示，对补全无作用。

> 注意：`./splyra init` 生成的 `.luarc.json` 当前仍带 `$schema`（见 `splyra` 的 `cmd_init`）。在该字段被移除前，生成的项目在无网环境可能看到该警告，手动删掉即可，不影响补全。

## 各编辑器

| 编辑器 | 做法 |
| :--- | :--- |
| **VS Code** | 装 `sumneko.lua`，`.luarc.json` 自动生效 |
| **Neovim** | `lua_ls` + `settings.Lua.workspace.library` 指向 `lua-stubs` |
| **IntelliJ IDEA** | 装 `EmmyLua` 插件，把 `lua-stubs` 加为外部库 |

## 在你自己的项目里使用

把 `.luarc.json` 和 8 个存根拷到你的项目里，保持同一种布局即可：

```
你的项目/
├── .luarc.json          ← workspace.library 写 ["lua-stubs"] 就能直接用
├── lua-stubs/           ← 拷本目录的 8 个 .lua（不用拷 example.lua）
└── your_script.lua
```

## 存根与实现的一致性检查

存根是手写的，API 演进后可能失真。用脚本核对：

```bash
python3 - <<'PY'
import re, pathlib
d = pathlib.Path("app/src/main/native/src/lua_api")
apis = set()
for f in ["native_lib.zig", "memory_lib.zig"]:
    s = (d / f).read_text()
    apis |= set(re.findall(r'lua_setfield\(L,\s*t_idx,\s*"(\w+)"\)', s))
    apis |= set(re.findall(r'\.name\s*=\s*"(\w+)"', s))
stub = pathlib.Path("lua-stubs/Native.lua").read_text()
cov = set(re.findall(r'^function Native\w*[:.](\w+)', stub, re.M))
print("缺失:", sorted(apis - cov) or "无")
PY
```

当前覆盖：Native / Sys / Log 顶层成员全覆盖。

> 该脚本只比对「导出名」，**无法发现 stub 声明了引擎里不存在的 API**。2026-11-27 就曾出现
> `NativeAttachArgs:int/uint/float/double/ptr/setInt`、`NativePtr:add/sub/hexdump/toString`、
> `NativePtr:scanAll`、`NativeAttachRetval:int/float/double/ptr` 等一批编造的成员。
>
> 这类错误已改用**真机探针**核对：在目标进程里对每个声明的方法做 `type(obj.method)` 与
> `pcall(obj.method(...))`，与 stub 名单双向比对。修改 stub 后务必跑一次真机校验，不要只信
> 上面的静态脚本。

> 正则必须是 `Native\w*` 而不是 `Native|NativePtr|NativeModule`：`NativeAttachArgs` / `NativeAttachRetval` / `NativeHookHandle` 等方法簇的前缀各不相同，写成枚举会漏掉它们，从而误报「缺失」。

### 尚未提供存根的模块

`lua-stubs/` 目前只覆盖 8 个模块。以下模块**没有**对应 `.lua`，在这些模块上写代码不会有补全：

| 模块 | 成员 |
| :--- | :--- |
| `Bundle` | `read` / `exists` / `list` / `info` / `extract` / `loadDex` / `loadSo`（见 `references/api.md` §11.7） |
| `Il2Cpp` | `perform` / `init` / `isReady` / `assemblies` / `image` / `class` / `classes` / `choose` / `dumpCs` / `object` |
| `Ui` | `Overlay` / `Tab` / `Text` / `Button` / `Switch` / `Slider` / `Input` / `state` / `LogView` / `ReplBox` 等 |

补全时按本文件「三条硬性规则」新建 `Bundle.lua` / `Il2Cpp.lua` / `Ui.lua` 即可。`./splyra init` 生成的项目已把三者（连同更完整的其它模块）以 `---@class` 形式写进 `.splyra/types/splyra.lua`，可直接参考或复制。

## 已知限制

- **`JavaInstance` 动态成员无法补全**：`obj.someField` 依赖运行时对象，静态分析做不到，这是 JNI 反射的固有限制。
- **DSL 表字面量不检查未知字段**：`{ superClass = true }` 拼错不会报错，因为 Lua 表允许任意键。字段名补全需要先声明类型：
  ```lua
  ---@type JavaFindQuery
  local q = {}
  q.          -- ← 这里有字段补全
  ```
- **查询字符串前缀不校验**：`name = "regex:..."` 里的 `regex:` / `starts:` / `i:` 是约定，编辑器不会检查拼写。

## 排查：补全没反应

按顺序检查：

1. **是否输入了 `.`** —— 在 `local X = require('X')` 行尾请求补全只会得到关键字，必须写到 `X.` 之后
2. **日志里有没有 `Scan library at: .../lua-stubs`** —— 没有就是 `workspace.library` 没生效，检查路径与是否重启
3. **hover `local X = require('X')`** —— 显示成员列表说明关联成功，显示 `unknown` 说明存根缺 `return` 或文件名不匹配
4. **`runtime.pathStrict`** —— 若存根目录里存在同名文件（如 `a/X.lua` 与 `b/X.lua`），设 `true` 严格匹配
