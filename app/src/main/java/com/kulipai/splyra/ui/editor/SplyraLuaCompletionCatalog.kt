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
    val params: List<String> = emptyList(),
    val paramTypes: Map<String, String> = emptyMap(),
    val returnType: String = "",
    val isMethodSyntax: Boolean = false,
    val detailType: String = "",
)

object SplyraLuaCompletionCatalog {

    @Volatile
    private var loaded = false

    private val typeMembers = LinkedHashMap<String, MutableList<LuaApiItem>>()
    private val modulePrimaryClass = LinkedHashMap<String, String>()
    private val topLevelItems = mutableListOf<LuaApiItem>()
    private val moduleNames = linkedSetOf(
        "Kernel", "Syscall", "Protobuf", "Emu", "Splyra",
        "Log", "Sys", "Java", "Native", "Dex", "Ui", "Il2Cpp", "Bundle", "Fs", "Json", "Crypto",
        "string", "table", "math", "bit", "ffi",
    )

    val commonJavaClasses: List<String> = listOf(
        "android.app.Activity",
        "android.app.ActivityManager",
        "android.app.AlertDialog",
        "android.app.Application",
        "android.app.Notification",
        "android.app.PendingIntent",
        "android.app.Service",
        "android.content.BroadcastReceiver",
        "android.content.ClipData",
        "android.content.ClipboardManager",
        "android.content.ComponentName",
        "android.content.ContentResolver",
        "android.content.ContentValues",
        "android.content.Context",
        "android.content.Intent",
        "android.content.SharedPreferences",
        "android.content.pm.ApplicationInfo",
        "android.content.pm.PackageInfo",
        "android.content.pm.PackageManager",
        "android.content.pm.Signature",
        "android.database.Cursor",
        "android.database.sqlite.SQLiteDatabase",
        "android.net.Uri",
        "android.os.Binder",
        "android.os.Build",
        "android.os.Bundle",
        "android.os.Debug",
        "android.os.Environment",
        "android.os.Handler",
        "android.os.IBinder",
        "android.os.Looper",
        "android.os.Message",
        "android.os.Parcel",
        "android.os.Process",
        "android.os.SystemClock",
        "android.provider.Settings\$Secure",
        "android.telephony.TelephonyManager",
        "android.util.Base64",
        "android.util.Log",
        "android.view.View",
        "android.view.ViewGroup",
        "android.view.Window",
        "android.webkit.WebView",
        "android.widget.Button",
        "android.widget.EditText",
        "android.widget.TextView",
        "android.widget.Toast",
        "dalvik.system.BaseDexClassLoader",
        "dalvik.system.DexClassLoader",
        "dalvik.system.PathClassLoader",
        "java.io.BufferedReader",
        "java.io.ByteArrayInputStream",
        "java.io.ByteArrayOutputStream",
        "java.io.File",
        "java.io.FileDescriptor",
        "java.io.FileFilter",
        "java.io.FileInputStream",
        "java.io.FileNotFoundException",
        "java.io.FileOutputStream",
        "java.io.InputStream",
        "java.io.InputStreamReader",
        "java.io.OutputStream",
        "java.lang.Boolean",
        "java.lang.Class",
        "java.lang.ClassLoader",
        "java.lang.Integer",
        "java.lang.Long",
        "java.lang.Object",
        "java.lang.ProcessBuilder",
        "java.lang.Runtime",
        "java.lang.String",
        "java.lang.StringBuilder",
        "java.lang.System",
        "java.lang.Thread",
        "java.lang.Throwable",
        "java.net.HttpURLConnection",
        "java.net.InetAddress",
        "java.net.Socket",
        "java.net.URL",
        "java.nio.ByteBuffer",
        "java.security.KeyStore",
        "java.security.MessageDigest",
        "java.security.Signature",
        "java.util.ArrayList",
        "java.util.HashMap",
        "java.util.List",
        "java.util.Map",
        "javax.crypto.Cipher",
        "javax.crypto.Mac",
        "javax.crypto.spec.IvParameterSpec",
        "javax.crypto.spec.SecretKeySpec",
        "javax.net.ssl.SSLContext",
        "javax.net.ssl.TrustManager",
        "javax.net.ssl.X509TrustManager",
        "okhttp3.Call",
        "okhttp3.OkHttpClient",
        "okhttp3.Request",
        "okhttp3.Response",
        "org.json.JSONArray",
        "org.json.JSONObject",
    )

    val commonArm64Syscalls: List<Pair<String, String>> = listOf(
        "openat" to "nr 56 · 打开文件/目录",
        "close" to "nr 57 · 关闭 fd",
        "read" to "nr 63 · 读取 fd",
        "write" to "nr 64 · 写入 fd",
        "pread64" to "nr 67 · 指定偏移读取",
        "pwrite64" to "nr 68 · 指定偏移写入",
        "readv" to "nr 65 · 分散读取",
        "writev" to "nr 66 · 聚集写入",
        "faccessat" to "nr 48 · 检查路径可访问性",
        "readlinkat" to "nr 78 · 读取符号链接 (/proc/self/fd)",
        "newfstatat" to "nr 79 · 获取文件状态",
        "fstat" to "nr 80 · 获取 fd 状态",
        "statx" to "nr 291 · 扩展文件状态查询",
        "getdents64" to "nr 61 · 读取目录项",
        "inotify_add_watch" to "nr 27 · 监控路径变更",
        "uname" to "nr 160 · 获取内核版本/架构",
        "prctl" to "nr 167 · 进程控制/属性",
        "ptrace" to "nr 117 · 调试附加检测",
        "kill" to "nr 129 · 发送进程信号",
        "tkill" to "nr 130 · 发送线程信号",
        "tgkill" to "nr 131 · 发送线程组信号",
        "rt_sigaction" to "nr 134 · 注册信号处理器",
        "mmap" to "nr 222 · 内存映射",
        "munmap" to "nr 215 · 解除映射",
        "mprotect" to "nr 226 · 修改页权限",
        "socket" to "nr 198 · 创建套接字",
        "bind" to "nr 200 · 绑定地址",
        "connect" to "nr 203 · 发起网络连接",
        "sendto" to "nr 206 · 发送数据包",
        "recvfrom" to "nr 207 · 接收数据包",
        "execve" to "nr 221 · 执行程序",
        "clone" to "nr 220 · 创建线程/进程",
        "seccomp" to "nr 277 · 配置 seccomp 过滤",
    )

    val commonNativeLibs: List<String> = listOf(
        "libc.so",
        "libdl.so",
        "libm.so",
        "liblog.so",
        "libz.so",
        "libart.so",
        "libandroid_runtime.so",
        "libbinder.so",
        "libssl.so",
        "libcrypto.so",
        "libil2cpp.so",
        "libunity.so",
        "libmain.so",
        "libapp.so",
        "libflutter.so",
        "libjsc.so",
        "libv8.so",
        "libwebviewchromium.so",
    )

    fun ensureLoaded(context: Context) {
        if (loaded) return
        synchronized(this) {
            if (loaded) return
            resetState()
            loadStubsFromAssets(context)
            addBuiltinModules()
            addTopLevelHooksAndKeywords()
            loaded = true
        }
    }

    internal fun resetForTest() {
        synchronized(this) {
            resetState()
            addBuiltinModules()
            addTopLevelHooksAndKeywords()
            loaded = false
        }
    }

    private fun resetState() {
        typeMembers.clear()
        modulePrimaryClass.clear()
        topLevelItems.clear()
    }

    fun getModuleNames(): Set<String> = moduleNames

    fun getMembersFor(moduleOrTypeName: String): List<LuaApiItem> =
        getMembersForType(moduleOrTypeName)

    fun getMembersForType(typeName: String): List<LuaApiItem> {
        val clean = normalizeTypeName(typeName)
        if (clean.isEmpty()) return emptyList()
        val mappedClass = modulePrimaryClass[clean]
        val direct = typeMembers[clean]
        val mapped = if (mappedClass != null && mappedClass != clean) typeMembers[mappedClass] else null
        return when {
            direct != null && mapped != null -> {
                val merged = LinkedHashMap<String, LuaApiItem>()
                for (item in direct) merged[item.name] = item
                for (item in mapped) merged.putIfAbsent(item.name, item)
                merged.values.toList()
            }
            direct != null -> direct.toList()
            mapped != null -> mapped.toList()
            else -> emptyList()
        }
    }

    fun getTopLevelItems(): List<LuaApiItem> = topLevelItems

    fun findFunctions(receiverType: String?, functionName: String): List<LuaApiItem> {
        if (functionName.isBlank()) return emptyList()
        if (!receiverType.isNullOrBlank()) {
            val members = getMembersForType(receiverType)
                .filter { it.name == functionName && (it.kind == CompletionItemKind.Method || it.kind == CompletionItemKind.Function) }
            if (members.isNotEmpty()) return members
        }
        return topLevelItems.filter {
            it.name == functionName &&
                (it.kind == CompletionItemKind.Function || it.kind == CompletionItemKind.Method || it.kind == CompletionItemKind.Event)
        }
    }

    private fun loadStubsFromAssets(context: Context) {
        val assetMgr = context.applicationContext.assets
        val files = runCatching { assetMgr.list("lua-stubs") }.getOrNull().orEmpty()
            .filter { it.endsWith(".lua") }
            .sorted()

        for (fileName in files) {
            val moduleGuess = fileName.removeSuffix(".lua")
            if (moduleGuess.isNotBlank()) {
                moduleNames.add(moduleGuess)
            }
            val lines = runCatching {
                assetMgr.open("lua-stubs/$fileName").use { stream ->
                    BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).readLines()
                }
            }.getOrDefault(emptyList())
            parseStubLines(moduleGuess, lines)
        }
    }

    internal fun parseStubLines(moduleGuess: String, lines: List<String>) {
        val funcPattern = Regex("""^function\s+([A-Za-z_][A-Za-z0-9_]*)([.:])([A-Za-z_][A-Za-z0-9_]*)\s*\(([^)]*)\)""")
        val tableInitPattern = Regex("""^(?:local\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*\{\}""")
        val returnPattern = Regex("""^return\s+([A-Za-z_][A-Za-z0-9_]*)\b""")

        val varToClass = mutableMapOf<String, String>()
        var currentClass: String? = null
        var currentFieldClass: String? = null
        val pendingDocs = mutableListOf<String>()
        val pendingParamTypes = LinkedHashMap<String, String>()
        var pendingReturn = ""

        for (rawLine in lines) {
            val line = rawLine.trim()
            if (line.startsWith("---")) {
                val body = line.removePrefix("---").trim()
                when {
                    body.startsWith("@class") -> {
                        val clsName = body.removePrefix("@class").trim()
                            .split(Regex("\\s+|[:<]"), limit = 2)
                            .firstOrNull()
                            .orEmpty()
                        if (clsName.isNotEmpty()) {
                            currentClass = clsName
                            currentFieldClass = clsName
                        }
                        pendingDocs.clear()
                        pendingParamTypes.clear()
                        pendingReturn = ""
                    }
                    body.startsWith("@field") -> {
                        val parts = body.removePrefix("@field").trim().split(Regex("\\s+"), limit = 3)
                        if (parts.isNotEmpty()) {
                            val fieldName = parts[0].removeSuffix("?").trim()
                            val rawType = parts.getOrNull(1).orEmpty().trim()
                            val fieldDoc = parts.getOrNull(2).orEmpty().trim()
                            val owner = currentFieldClass ?: currentClass ?: moduleGuess
                            if (owner.isNotEmpty() && fieldName.isNotEmpty() && !fieldName.startsWith("_")) {
                                val shortType = shortenTypeDisplay(rawType)
                                addMember(
                                    owner,
                                    LuaApiItem(
                                        name = fieldName,
                                        insertText = fieldName,
                                        signature = fieldName,
                                        doc = fieldDoc.ifEmpty { shortType.ifEmpty { "$owner 字段" } },
                                        kind = CompletionItemKind.Field,
                                        returnType = normalizeTypeName(rawType),
                                        detailType = shortType,
                                    ),
                                )
                            }
                        }
                    }
                    body.startsWith("@param") -> {
                        val parts = body.removePrefix("@param").trim().split(Regex("\\s+"), limit = 3)
                        if (parts.size >= 2) {
                            val paramName = parts[0].removeSuffix("?").trim()
                            val rawType = parts[1].trim()
                            if (paramName.isNotEmpty()) {
                                pendingParamTypes[paramName] = shortenTypeDisplay(rawType)
                            }
                        }
                    }
                    body.startsWith("@return") -> {
                        val retRaw = body.removePrefix("@return").trim()
                        if (retRaw.isNotEmpty()) {
                            pendingReturn = parsePrimaryReturnType(retRaw)
                        }
                    }
                    body.startsWith("@") -> {
                        // Other EmmyLua tags (@meta, @diagnostic, @overload, etc.)
                    }
                    else -> {
                        if (body.isNotEmpty()) pendingDocs.add(body)
                    }
                }
                continue
            }

            if (line.startsWith("--")) continue
            if (line.isEmpty()) {
                continue
            }

            val tblInit = tableInitPattern.find(line)
            if (tblInit != null) {
                val varName = tblInit.groupValues[1]
                val boundClass = currentClass ?: moduleGuess
                varToClass[varName] = boundClass
                if (varName == moduleGuess && boundClass != moduleGuess) {
                    modulePrimaryClass[moduleGuess] = boundClass
                }
                pendingDocs.clear()
                pendingParamTypes.clear()
                pendingReturn = ""
                continue
            }

            val fnMatch = funcPattern.find(line)
            if (fnMatch != null) {
                val ownerVar = fnMatch.groupValues[1]
                val sep = fnMatch.groupValues[2]
                val fnName = fnMatch.groupValues[3]
                val rawParams = fnMatch.groupValues[4].trim()
                val ownerClass = varToClass[ownerVar] ?: ownerVar
                if (ownerVar == moduleGuess && ownerClass.isNotEmpty()) {
                    modulePrimaryClass.putIfAbsent(moduleGuess, ownerClass)
                }

                val paramList = if (rawParams.isEmpty()) {
                    emptyList()
                } else {
                    rawParams.split(',').map { it.trim() }.filter { it.isNotEmpty() }
                }
                val insert = "$fnName()"
                val docText = pendingDocs.lastOrNull().orEmpty().ifEmpty { "$ownerVar API" }
                val retShort = shortenTypeDisplay(pendingReturn)

                addMember(
                    ownerClass,
                    LuaApiItem(
                        name = fnName,
                        insertText = insert,
                        signature = "$fnName(${paramList.joinToString(", ")})",
                        doc = docText,
                        kind = CompletionItemKind.Method,
                        params = paramList,
                        paramTypes = pendingParamTypes.toMap(),
                        returnType = normalizeTypeName(pendingReturn),
                        isMethodSyntax = sep == ":",
                        detailType = retShort.ifEmpty { "fn" },
                    ),
                )
                currentFieldClass = null
                pendingDocs.clear()
                pendingParamTypes.clear()
                pendingReturn = ""
                continue
            }

            val retMatch = returnPattern.find(line)
            if (retMatch != null) {
                val retVar = retMatch.groupValues[1]
                val resolved = varToClass[retVar] ?: retVar
                if (moduleGuess.isNotEmpty() && resolved.isNotEmpty()) {
                    modulePrimaryClass[moduleGuess] = resolved
                }
                currentClass = null
                currentFieldClass = null
                pendingDocs.clear()
                pendingParamTypes.clear()
                pendingReturn = ""
                continue
            }

            currentFieldClass = null
            pendingDocs.clear()
            pendingParamTypes.clear()
            pendingReturn = ""
        }
    }

    private fun parsePrimaryReturnType(rawReturn: String): String {
        val firstRet = rawReturn.split(',').firstOrNull()?.trim().orEmpty()
        if (firstRet.isEmpty()) return ""
        val token = firstRet.split(Regex("\\s+")).firstOrNull().orEmpty()
        return normalizeTypeName(token)
    }

    internal fun normalizeTypeName(raw: String): String {
        val cleaned = raw.trim().removeSuffix("?")
        if (cleaned.isEmpty()) return ""
        val parts = cleaned.split('|')
            .map { it.trim().removeSuffix("?") }
            .filter { it.isNotEmpty() && it != "nil" && it != "null" }
        val first = parts.firstOrNull().orEmpty()
        return first
    }

    internal fun shortenTypeDisplay(raw: String): String {
        val norm = normalizeTypeName(raw)
        if (norm.isEmpty()) return ""
        return when {
            norm.startsWith("{") -> "table"
            norm.startsWith("fun(") -> "function"
            norm.length > 24 -> norm.take(22) + ".."
            else -> norm
        }
    }

    private fun addBuiltinModules() {
        val uiFns = listOf(
            apiFn("Overlay", "id, builder", "创建悬浮窗容器 Ui.Overlay(id, fn)", "Overlay", CompletionItemKind.Method),
            apiFn("Window", "id, builder", "Ui.Overlay 的面板别名", "Overlay", CompletionItemKind.Method),
            apiFn("Page", "builder", "定义独立模块设置页 Ui.Page(fn)", "Page", CompletionItemKind.Method),
            apiFn("Tab", "title, builder", "悬浮窗分组标签页", "void", CompletionItemKind.Method),
            apiFn("Text", "text", "文本控件（支持链式 :bold() / :textSize()）", "TextView", CompletionItemKind.Method),
            apiFn("Button", "label, onClick", "交互按钮控件", "Button", CompletionItemKind.Method),
            apiFn("Switch", "label, stateOrInit, onChange", "开关控件", "Switch", CompletionItemKind.Method),
            apiFn("HookSwitch", "label, hookHandle", "绑定 Hook/Rule 句柄的开关控件", "Switch", CompletionItemKind.Method),
            apiFn("Slider", "label, min, max, step, init, onChange", "滑块控件", "Slider", CompletionItemKind.Method),
            apiFn("Input", "label, hint, init, onChange", "文本输入控件", "Input", CompletionItemKind.Method),
            apiFn("Row", "builder", "水平布局容器", "void", CompletionItemKind.Method),
            apiFn("Column", "builder", "垂直布局容器", "void", CompletionItemKind.Method),
            apiFn("Card", "builder", "卡片容器", "void", CompletionItemKind.Method),
            apiFn("Spacer", "dp", "间距占位", "void", CompletionItemKind.Method),
            apiFn("Divider", "", "分割线", "void", CompletionItemKind.Method),
            apiFn("LogView", "", "内嵌实时日志视图", "void", CompletionItemKind.Method),
            apiFn("ReplBox", "", "内嵌 Lua REPL 交互控制台", "void", CompletionItemKind.Method),
            apiFn("state", "defaultValue, key", "持久化响应式状态对象 (:get/:set/:toggle)", "UiState", CompletionItemKind.Method),
            apiFn("toast", "msg", "弹出短提示", "void", CompletionItemKind.Method),
            apiFn("close", "id", "关闭悬浮窗", "void", CompletionItemKind.Method),
        )
        uiFns.forEach { addMember("Ui", it) }

        val il2cppFns = listOf(
            apiFn("perform", "fn, opts", "等待 libil2cpp.so 与 RootDomain 就绪后执行", "void", CompletionItemKind.Method),
            apiFn("assemblies", "", "枚举所有已加载程序集", "table", CompletionItemKind.Method),
            apiFn("image", "name", "按名称查找 Assembly Image", "Il2CppImage", CompletionItemKind.Method),
            apiFn("class", "nameOrNamespace, className", "查找 C# 类定义", "Il2CppClass", CompletionItemKind.Method),
            apiFn("method", "klass, name, argCount", "查找类方法", "Il2CppMethod", CompletionItemKind.Method),
            apiFn("field", "klass, name", "查找字段描述", "Il2CppField", CompletionItemKind.Method),
            apiFn("instances", "klass", "搜索堆上对象实例", "table", CompletionItemKind.Method),
            apiFn("dump", "outDir", "导出 C# 伪代码 dump.cs", "boolean", CompletionItemKind.Method),
        )
        il2cppFns.forEach { addMember("Il2Cpp", it) }

        val bundleFns = listOf(
            apiFn("read", "path", "读取 .sly 包内文件原始内容（不存在返回 nil）", "string", CompletionItemKind.Method),
            apiFn("exists", "path", "判断 .sly 包内路径是否存在", "boolean", CompletionItemKind.Method),
            apiFn("list", "prefix", "列出 .sly 包内文件列表", "string[]", CompletionItemKind.Method),
            apiFn("extract", "bundlePath, destPath", "解压包内资源到目标路径", "boolean", CompletionItemKind.Method),
            apiFn("loadSo", "path", "从 .sly 包加载原生 .so 动态库", "NativeModule", CompletionItemKind.Method),
            apiFn("loadDex", "path", "从 .sly 包加载扩展 .dex", "any", CompletionItemKind.Method),
            apiFn("manifest", "", "读取 splyra.json 清单对象", "table", CompletionItemKind.Method),
        )
        bundleFns.forEach { addMember("Bundle", it) }

        val emuFns = listOf(
            apiFn("isAvailable", "", "检查 splyra-emu 插件 .so 是否已加载", "boolean", CompletionItemKind.Method),
            apiFn("new", "arch, opts", "创建 ARM64 模拟器实例", "EmuInstance", CompletionItemKind.Method),
        )
        emuFns.forEach { addMember("Emu", it) }

        val emuInstanceFns = listOf(
            apiFn("close", "", "释放模拟器实例", "void", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("alloc", "size", "在模拟器内存分配区域并返回基址", "integer", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("map", "address, size, perms", "映射模拟器内存段", "boolean", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("read", "address, length", "读取模拟器内存字节", "string", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("write", "address, bytes", "写入字节到模拟器内存", "boolean", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("reg", "index", "读取 ARM64 寄存器 (x0..x30/sp/pc)", "integer", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("setReg", "index, value", "设置 ARM64 寄存器值", "void", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("run", "startAddr, stopAddr, timeoutMs, maxInsn", "运行模拟执行直到 stopAddr", "boolean", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("loadElf", "bytes", "从内存字节加载 AArch64 ELF64", "table", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("loadElfFile", "path", "从文件路径加载 ELF64（Host Sandbox）", "table", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("stubImport", "symbol, handlerOrRet", "为导入符号绑定固定返回值或 Lua 回调", "boolean", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("symbol", "name", "查询已加载 ELF 的导出符号地址", "integer", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("call", "addrOrSymbol, ...", "按 AAPCS64 调用 guest 函数（最多 8 参数）", "integer", CompletionItemKind.Method, isMethodSyntax = true),
            apiFn("info", "", "查询已加载 ELF 基址、入口与 DT_NEEDED", "table", CompletionItemKind.Method, isMethodSyntax = true),
        )
        emuInstanceFns.forEach { addMember("EmuInstance", it) }

        val bitFns = listOf(
            apiFn("band", "a, b", "按位与", "integer", CompletionItemKind.Method),
            apiFn("bor", "a, b", "按位或", "integer", CompletionItemKind.Method),
            apiFn("bxor", "a, b", "按位异或", "integer", CompletionItemKind.Method),
            apiFn("bnot", "a", "按位取反", "integer", CompletionItemKind.Method),
            apiFn("lshift", "a, n", "逻辑左移", "integer", CompletionItemKind.Method),
            apiFn("rshift", "a, n", "逻辑右移", "integer", CompletionItemKind.Method),
            apiFn("tohex", "a, n", "转为十六进制字符串", "string", CompletionItemKind.Method),
        )
        bitFns.forEach { addMember("bit", it) }

        val ffiFns = listOf(
            apiFn("cdef", "decl", "声明 C 结构体与函数原型", "void", CompletionItemKind.Method),
            apiFn("cast", "ct, init", "指针/类型强转", "cdata", CompletionItemKind.Method),
            apiFn("new", "ct, nelem", "分配 C 对象", "cdata", CompletionItemKind.Method),
            apiFn("sizeof", "ct", "查询 C 类型大小", "integer", CompletionItemKind.Method),
            apiFn("string", "ptr, len", "读取 C 字符串", "string", CompletionItemKind.Method),
            apiFn("copy", "dst, src, len", "内存拷贝", "void", CompletionItemKind.Method),
            apiFn("fill", "dst, len, byte", "填充内存", "void", CompletionItemKind.Method),
        )
        ffiFns.forEach { addMember("ffi", it) }

        val stringFns = listOf(
            apiFn("format", "fmt, ...", "格式化字符串", "string", CompletionItemKind.Method),
            apiFn("find", "s, pattern, init, plain", "模式匹配查找", "integer", CompletionItemKind.Method),
            apiFn("match", "s, pattern, init", "捕获匹配分组", "string", CompletionItemKind.Method),
            apiFn("gmatch", "s, pattern", "全局迭代匹配", "function", CompletionItemKind.Method),
            apiFn("gsub", "s, pattern, repl, n", "全局替换", "string", CompletionItemKind.Method),
            apiFn("sub", "s, i, j", "截取子串", "string", CompletionItemKind.Method),
            apiFn("byte", "s, i, j", "读取字节码", "integer", CompletionItemKind.Method),
            apiFn("char", "...", "字节转字符串", "string", CompletionItemKind.Method),
            apiFn("len", "s", "字符串长度", "integer", CompletionItemKind.Method),
            apiFn("lower", "s", "转为小写", "string", CompletionItemKind.Method),
            apiFn("upper", "s", "转为大写", "string", CompletionItemKind.Method),
        )
        stringFns.forEach { addMember("string", it) }

        val tableFns = listOf(
            apiFn("insert", "list, pos_or_val, val", "插入元素", "void", CompletionItemKind.Method),
            apiFn("remove", "list, pos", "移除元素", "any", CompletionItemKind.Method),
            apiFn("concat", "list, sep, i, j", "拼接数组元素", "string", CompletionItemKind.Method),
            apiFn("sort", "list, comp", "原地排序", "void", CompletionItemKind.Method),
        )
        tableFns.forEach { addMember("table", it) }

        val mathFns = listOf(
            apiFn("abs", "x", "绝对值", "number", CompletionItemKind.Method),
            apiFn("floor", "x", "向下取整", "integer", CompletionItemKind.Method),
            apiFn("ceil", "x", "向上取整", "integer", CompletionItemKind.Method),
            apiFn("max", "x, ...", "最大值", "number", CompletionItemKind.Method),
            apiFn("min", "x, ...", "最小值", "number", CompletionItemKind.Method),
            apiFn("random", "m, n", "生成随机数", "number", CompletionItemKind.Method),
            apiFn("sqrt", "x", "平方根", "number", CompletionItemKind.Method),
        )
        mathFns.forEach { addMember("math", it) }
    }

    private fun addTopLevelHooksAndKeywords() {
        val hooks = listOf(
            apiEvent("onNativeInit", "", "Splyra 生命周期：最早阶段 (Native/Il2Cpp)"),
            apiEvent("onPackageLoaded", "param", "Splyra 生命周期：包加载初期"),
            apiEvent("onPackageReady", "param", "Splyra 生命周期：ClassLoader 就绪"),
            apiEvent("onApplicationCreate", "app", "Splyra 生命周期：Application.onCreate"),
            apiEvent("onSystemServerStarting", "param", "Splyra 生命周期：system_server"),
            apiEvent("onSubPackageReady", "param", "副包/插件包就绪回调"),
            apiEvent("onPageCreate", "activity", "独立设置页：page.lua 创建生命周期"),
            apiEvent("onPageResume", "", "独立设置页：page.lua 恢复生命周期"),
            apiEvent("onPageDestroy", "", "独立设置页：page.lua 销毁生命周期"),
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
                    returnType = mod,
                    detailType = "module",
                ),
            )
        }

        val keywords = listOf(
            "local", "function", "end", "if", "then", "elseif", "else",
            "for", "in", "while", "do", "repeat", "until", "return", "break",
            "and", "or", "not", "true", "false", "nil", "goto",
        )
        for (kw in keywords) {
            topLevelItems.add(
                LuaApiItem(
                    name = kw,
                    insertText = kw,
                    signature = kw,
                    doc = "Lua 关键字",
                    kind = CompletionItemKind.Keyword,
                    detailType = "keyword",
                ),
            )
        }

        val builtins = listOf(
            apiFn("require", "modname", "加载 Splyra 内置模块或项目内模块", "any"),
            apiFn("print", "...", "输出调试信息", "void"),
            apiFn("dump", "val, opts_or_depth", "美化打印任意 Lua 表/值", "string"),
            apiFn("pcall", "fn, ...", "保护模式调用，捕获异常", "boolean"),
            apiFn("xpcall", "fn, errHandler, ...", "带错误处理器的保护调用", "boolean"),
            apiFn("pairs", "t", "遍历表所有键值", "function"),
            apiFn("ipairs", "t", "遍历数组部分索引", "function"),
            apiFn("tostring", "v", "转为字符串", "string"),
            apiFn("tonumber", "e, base", "转为数字", "number"),
            apiFn("type", "v", "获取值类型", "string"),
            apiFn("select", "index, ...", "变长参数切片", "any"),
            apiFn("unpack", "list, i, j", "展开表为多返回值", "any"),
            apiFn("setmetatable", "table, metatable", "设置元表", "table"),
            apiFn("getmetatable", "object", "读取元表", "table"),
            apiFn("rawget", "table, index", "绕过元表读取键", "any"),
            apiFn("rawset", "table, index, value", "绕过元表写入键", "table"),
            apiFn("assert", "v, message", "断言为真否则抛错", "any"),
            apiFn("error", "message, level", "抛出运行时错误", "void"),
        )
        topLevelItems.addAll(builtins)
    }

    private fun apiEvent(name: String, params: String, doc: String): LuaApiItem {
        val paramList = if (params.isEmpty()) emptyList() else params.split(',').map { it.trim() }
        return LuaApiItem(
            name = name,
            insertText = "$name($params)",
            signature = "$name($params)",
            doc = doc,
            kind = CompletionItemKind.Event,
            params = paramList,
            detailType = "lifecycle",
        )
    }

    private fun apiFn(
        name: String,
        params: String,
        doc: String,
        returnType: String = "",
        kind: CompletionItemKind = CompletionItemKind.Function,
        isMethodSyntax: Boolean = false,
    ): LuaApiItem {
        val paramList = if (params.isEmpty()) emptyList() else params.split(',').map { it.trim() }.filter { it.isNotEmpty() }
        val insert = "$name()"
        return LuaApiItem(
            name = name,
            insertText = insert,
            signature = "$name(${paramList.joinToString(", ")})",
            doc = doc,
            kind = kind,
            params = paramList,
            returnType = returnType,
            isMethodSyntax = isMethodSyntax,
            detailType = returnType.ifEmpty { "fn" },
        )
    }

    private fun addMember(owner: String, item: LuaApiItem) {
        val list = typeMembers.getOrPut(owner) { mutableListOf() }
        val existingIdx = list.indexOfFirst { it.name == item.name }
        if (existingIdx < 0) {
            list.add(item)
        } else if (list[existingIdx].returnType.isEmpty() && item.returnType.isNotEmpty()) {
            list[existingIdx] = item
        }
    }
}
