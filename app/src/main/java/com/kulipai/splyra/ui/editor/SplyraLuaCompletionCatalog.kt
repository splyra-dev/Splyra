package com.kulipai.splyra.ui.editor

import android.content.Context
import io.github.rosemoe.sora.lang.completion.CompletionItemKind
import java.io.BufferedReader
import java.io.InputStreamReader

data class LuaApiItem(
    val name: String,
    val insertText: String,
    val signature: String,
    val doc: String,
    val kind: CompletionItemKind,
)

object SplyraLuaCompletionCatalog {

    @Volatile
    private var loaded = false

    private val moduleMembers = LinkedHashMap<String, MutableList<LuaApiItem>>()
    private val topLevelItems = mutableListOf<LuaApiItem>()
    private val moduleNames = linkedSetOf(
        "Log", "Sys", "Java", "Native", "Dex", "Ui", "Il2Cpp", "Bundle", "Memory", "Fs", "Json", "Crypto",
        "string", "table", "math", "bit", "ffi",
    )

    fun ensureLoaded(context: Context) {
        if (loaded) return
        synchronized(this) {
            if (loaded) return
            moduleMembers.clear()
            topLevelItems.clear()

            loadStubsFromAssets(context)
            addBuiltinModules()
            addTopLevelHooksAndKeywords()

            loaded = true
        }
    }

    fun getModuleNames(): Set<String> = moduleNames

    fun getMembersFor(moduleName: String): List<LuaApiItem> =
        moduleMembers[moduleName].orEmpty()

    fun getTopLevelItems(): List<LuaApiItem> = topLevelItems

    private fun loadStubsFromAssets(context: Context) {
        val assetMgr = context.applicationContext.assets
        val files = runCatching { assetMgr.list("lua-stubs") }.getOrNull().orEmpty()
            .filter { it.endsWith(".lua") }
            .sorted()

        val funcPattern = Regex("""^function\s+([A-Za-z_][A-Za-z0-9_]*)[.:]([A-Za-z_][A-Za-z0-9_]*)\s*\(([^)]*)\)""")
        val classVarToModule = mutableMapOf<String, String>()

        for (fileName in files) {
            val moduleGuess = fileName.removeSuffix(".lua")
            moduleNames.add(moduleGuess)
            classVarToModule.clear()

            val lines = runCatching {
                assetMgr.open("lua-stubs/$fileName").use { stream ->
                    BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).readLines()
                }
            }.getOrDefault(emptyList())

            val pendingDocs = mutableListOf<String>()
            for (rawLine in lines) {
                val line = rawLine.trim()
                if (line.startsWith("---")) {
                    val body = line.removePrefix("---").trim()
                    if (!body.startsWith("@")) {
                        pendingDocs.add(body)
                    } else if (body.startsWith("@field")) {
                        val parts = body.removePrefix("@field").trim().split(Regex("\\s+"), limit = 3)
                        if (parts.isNotEmpty()) {
                            val fieldName = parts[0].removeSuffix("?")
                            val fieldDoc = parts.getOrNull(2) ?: parts.getOrNull(1) ?: ""
                            if (moduleGuess.isNotEmpty() && !fieldName.startsWith("_")) {
                                addMember(
                                    moduleGuess,
                                    LuaApiItem(
                                        name = fieldName,
                                        insertText = fieldName,
                                        signature = "$moduleGuess.$fieldName",
                                        doc = fieldDoc.ifEmpty { "$moduleGuess 字段" },
                                        kind = CompletionItemKind.Field,
                                    ),
                                )
                            }
                        }
                    }
                    continue
                }

                if (line.startsWith("--")) continue

                val localInit = Regex("""^local\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*\{\}""").find(line)
                if (localInit != null) {
                    classVarToModule[localInit.groupValues[1]] = moduleGuess
                    pendingDocs.clear()
                    continue
                }

                val m = funcPattern.find(line)
                if (m != null) {
                    val ownerRaw = m.groupValues[1]
                    val fnName = m.groupValues[2]
                    val params = m.groupValues[3].trim()
                    val owner = classVarToModule[ownerRaw] ?: ownerRaw
                    if (owner in moduleNames || ownerRaw == moduleGuess) {
                        val mod = if (owner in moduleNames) owner else moduleGuess
                        val insert = if (params.isEmpty()) "$fnName()" else "$fnName("
                        val docText = pendingDocs.lastOrNull().orEmpty().ifEmpty { "$mod API" }
                        addMember(
                            mod,
                            LuaApiItem(
                                name = fnName,
                                insertText = insert,
                                signature = "$fnName($params)",
                                doc = docText,
                                kind = CompletionItemKind.Method,
                            ),
                        )
                    }
                    pendingDocs.clear()
                } else if (line.isNotEmpty()) {
                    pendingDocs.clear()
                }
            }
        }
    }

    private fun addBuiltinModules() {
        val uiFns = listOf(
            apiFn("Overlay", "id, builder", "创建悬浮窗容器 Ui.Overlay(id, fn)"),
            apiFn("Window", "id, builder", "Ui.Overlay 的面板别名"),
            apiFn("Page", "builder", "定义独立模块设置页 Ui.Page(fn)"),
            apiFn("Tab", "title, builder", "悬浮窗分组标签页"),
            apiFn("Text", "text", "文本控件（支持链式 :bold() / :textSize()）"),
            apiFn("Button", "label, onClick", "交互按钮控件"),
            apiFn("Switch", "label, stateOrInit, onChange", "开关控件"),
            apiFn("Slider", "label, min, max, step, init, onChange", "滑块控件"),
            apiFn("Input", "label, hint, init, onChange", "文本输入控件"),
            apiFn("Row", "builder", "水平布局容器"),
            apiFn("Column", "builder", "垂直布局容器"),
            apiFn("Card", "builder", "卡片容器"),
            apiFn("Spacer", "dp", "间距占位"),
            apiFn("Divider", "", "分割线"),
            apiFn("LogView", "", "内嵌实时日志视图"),
            apiFn("ReplBox", "", "内嵌 Lua REPL 交互控制台"),
            apiFn("state", "defaultValue, key", "持久化响应式状态对象 (:get/:set/:toggle)"),
            apiFn("toast", "msg", "弹出短提示"),
            apiFn("close", "id", "关闭悬浮窗"),
        )
        uiFns.forEach { addMember("Ui", it) }

        val il2cppFns = listOf(
            apiFn("perform", "fn, opts", "等待 libil2cpp.so 与 RootDomain 就绪后执行"),
            apiFn("assemblies", "", "枚举所有已加载程序集"),
            apiFn("image", "name", "按名称查找 Assembly Image"),
            apiFn("class", "nameOrNamespace, className", "查找 C# 类定义"),
            apiFn("method", "klass, name, argCount", "查找类方法"),
            apiFn("field", "klass, name", "查找字段描述"),
            apiFn("instances", "klass", "搜索堆上对象实例"),
            apiFn("dump", "outDir", "导出 C# 伪代码 dump.cs"),
        )
        il2cppFns.forEach { addMember("Il2Cpp", it) }

        val bundleFns = listOf(
            apiFn("read", "path", "读取 .sly 包内文件原始内容（不存在返回 nil）"),
            apiFn("exists", "path", "判断 .sly 包内路径是否存在"),
            apiFn("list", "prefix", "列出 .sly 包内文件列表"),
            apiFn("extract", "bundlePath, destPath", "解压包内资源到目标路径"),
            apiFn("loadSo", "path", "从 .sly 包加载原生 .so 动态库"),
            apiFn("loadDex", "path", "从 .sly 包加载扩展 .dex"),
            apiFn("manifest", "", "读取 splyra.json 清单对象"),
        )
        bundleFns.forEach { addMember("Bundle", it) }

        val memoryFns = listOf(
            apiFn("base", "soName", "获取目标 .so 基址"),
            apiFn("maps", "", "读取进程 /proc/self/maps"),
            apiFn("readU8", "addr", "读取 uint8"),
            apiFn("readU32", "addr", "读取 uint32"),
            apiFn("readU64", "addr", "读取 uint64"),
            apiFn("readFloat", "addr", "读取 float32"),
            apiFn("readDouble", "addr", "读取 float64"),
            apiFn("readString", "addr, maxLen", "读取 C 字符串"),
            apiFn("writeU32", "addr, val", "写入 uint32"),
            apiFn("writeU64", "addr, val", "写入 uint64"),
            apiFn("writeBytes", "addr, hexOrBytes", "写入字节补丁"),
            apiFn("patch", "addr, hexAsmOrBytes", "安全内存 Patch"),
            apiFn("scan", "soName, pattern", "AOB 特征码扫描"),
        )
        memoryFns.forEach { addMember("Memory", it) }

        val bitFns = listOf(
            apiFn("band", "a, b", "按位与"),
            apiFn("bor", "a, b", "按位或"),
            apiFn("bxor", "a, b", "按位异或"),
            apiFn("bnot", "a", "按位取反"),
            apiFn("lshift", "a, n", "逻辑左移"),
            apiFn("rshift", "a, n", "逻辑右移"),
            apiFn("tohex", "a, n", "转为十六进制字符串"),
        )
        bitFns.forEach { addMember("bit", it) }

        val ffiFns = listOf(
            apiFn("cdef", "decl", "声明 C 结构体与函数原型"),
            apiFn("cast", "ct, init", "指针/类型强转"),
            apiFn("new", "ct, nelem", "分配 C 对象"),
            apiFn("sizeof", "ct", "查询 C 类型大小"),
            apiFn("string", "ptr, len", "读取 C 字符串"),
            apiFn("copy", "dst, src, len", "内存拷贝"),
        )
        ffiFns.forEach { addMember("ffi", it) }

        val stringFns = listOf(
            apiFn("format", "fmt, ...", "格式化字符串"),
            apiFn("find", "s, pattern, init, plain", "模式匹配查找"),
            apiFn("match", "s, pattern, init", "捕获匹配分组"),
            apiFn("gmatch", "s, pattern", "全局迭代匹配"),
            apiFn("gsub", "s, pattern, repl, n", "全局替换"),
            apiFn("sub", "s, i, j", "截取子串"),
            apiFn("byte", "s, i, j", "读取字节码"),
            apiFn("char", "...", "字节转字符串"),
            apiFn("len", "s", "字符串长度"),
        )
        stringFns.forEach { addMember("string", it) }

        val tableFns = listOf(
            apiFn("insert", "list, pos_or_val, val", "插入元素"),
            apiFn("remove", "list, pos", "移除元素"),
            apiFn("concat", "list, sep, i, j", "拼接数组元素"),
            apiFn("sort", "list, comp", "原地排序"),
        )
        tableFns.forEach { addMember("table", it) }
    }

    private fun addTopLevelHooksAndKeywords() {
        val hooks = listOf(
            LuaApiItem("onNativeInit", "onNativeInit()", "onNativeInit()", "Splyra 生命周期：最早阶段 (Native/Il2Cpp)", CompletionItemKind.Event),
            LuaApiItem("onPackageLoaded", "onPackageLoaded(param)", "onPackageLoaded(param)", "Splyra 生命周期：包加载初期", CompletionItemKind.Event),
            LuaApiItem("onPackageReady", "onPackageReady(param)", "onPackageReady(param)", "Splyra 生命周期：ClassLoader 就绪", CompletionItemKind.Event),
            LuaApiItem("onApplicationCreate", "onApplicationCreate(app)", "onApplicationCreate(app)", "Splyra 生命周期：Application.onCreate", CompletionItemKind.Event),
            LuaApiItem("onSystemServerStarting", "onSystemServerStarting(param)", "onSystemServerStarting(param)", "Splyra 生命周期：system_server", CompletionItemKind.Event),
            LuaApiItem("onPageCreate", "onPageCreate(activity)", "onPageCreate(activity)", "独立设置页：page.lua 创建生命周期", CompletionItemKind.Event),
            LuaApiItem("onPageResume", "onPageResume()", "onPageResume()", "独立设置页：page.lua 恢复生命周期", CompletionItemKind.Event),
            LuaApiItem("onPageDestroy", "onPageDestroy()", "onPageDestroy()", "独立设置页：page.lua 销毁生命周期", CompletionItemKind.Event),
        )
        topLevelItems.addAll(hooks)

        for (mod in moduleNames) {
            topLevelItems.add(
                LuaApiItem(
                    name = mod,
                    insertText = mod,
                    signature = mod,
                    doc = "Splyra / LuaJIT 模块",
                    kind = CompletionItemKind.Module,
                ),
            )
        }

        val keywords = listOf(
            "local", "function", "end", "if", "then", "elseif", "else",
            "for", "in", "while", "do", "repeat", "until", "return", "break",
            "and", "or", "not", "true", "false", "nil",
        )
        for (kw in keywords) {
            topLevelItems.add(
                LuaApiItem(
                    name = kw,
                    insertText = kw,
                    signature = kw,
                    doc = "Lua 关键字",
                    kind = CompletionItemKind.Keyword,
                ),
            )
        }

        val builtins = listOf(
            apiFn("require", "modname", "加载 Splyra 内置模块或 utils 子模块"),
            apiFn("pcall", "fn, ...", "保护模式调用，捕获异常"),
            apiFn("xpcall", "fn, errHandler, ...", "带自定义错误处理器的保护调用"),
            apiFn("pairs", "t", "遍历表所有键值"),
            apiFn("ipairs", "t", "遍历数组部分索引"),
            apiFn("tostring", "v", "转为字符串"),
            apiFn("tonumber", "e, base", "转为数字"),
            apiFn("type", "v", "获取值类型"),
            apiFn("select", "index, ...", "变长参数切片"),
            apiFn("unpack", "list, i, j", "展开表为多返回值"),
            apiFn("dump", "v", "格式化输出任意 Lua 表/值"),
        )
        topLevelItems.addAll(builtins)
    }

    private fun apiFn(name: String, params: String, doc: String): LuaApiItem {
        val insert = if (params.isEmpty()) "$name()" else "$name("
        return LuaApiItem(
            name = name,
            insertText = insert,
            signature = "$name($params)",
            doc = doc,
            kind = CompletionItemKind.Function,
        )
    }

    private fun addMember(module: String, item: LuaApiItem) {
        val list = moduleMembers.getOrPut(module) { mutableListOf() }
        if (list.none { it.name == item.name }) {
            list.add(item)
        }
    }
}
