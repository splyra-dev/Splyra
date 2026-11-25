package com.kulipai.splyra.bridge.dex

import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.annotation.Keep
import com.kulipai.splyra.bridge.JavaBridge
import com.kulipai.splyra.bridge.TypeCodec
import org.json.JSONArray
import org.json.JSONObject
import org.luckypray.dexkit.DexAccessFlags
import org.luckypray.dexkit.DexKitBridge
import org.luckypray.dexkit.annotations.DexKitExperimentalApi
import org.luckypray.dexkit.query.BatchFindClassUsingStrings
import org.luckypray.dexkit.query.BatchFindMethodUsingStrings
import org.luckypray.dexkit.query.FindClass
import org.luckypray.dexkit.query.FindField
import org.luckypray.dexkit.query.FindMethod
import org.luckypray.dexkit.query.NumberEncodeValueMatcherList
import org.luckypray.dexkit.query.enums.AnnotationEncodeValueType
import org.luckypray.dexkit.query.enums.MatchType
import org.luckypray.dexkit.query.enums.OpCodeMatchType
import org.luckypray.dexkit.query.enums.StringMatchType
import org.luckypray.dexkit.query.enums.UsingType
import org.luckypray.dexkit.query.matchers.AnnotationElementMatcher
import org.luckypray.dexkit.query.matchers.AnnotationMatcher
import org.luckypray.dexkit.query.matchers.AnnotationsMatcher
import org.luckypray.dexkit.query.matchers.ClassMatcher
import org.luckypray.dexkit.query.matchers.FieldMatcher
import org.luckypray.dexkit.query.matchers.FieldsMatcher
import org.luckypray.dexkit.query.matchers.InterfacesMatcher
import org.luckypray.dexkit.query.matchers.MethodMatcher
import org.luckypray.dexkit.query.matchers.MethodsMatcher
import org.luckypray.dexkit.query.matchers.ParametersMatcher
import org.luckypray.dexkit.query.matchers.StringMatchersGroup
import org.luckypray.dexkit.query.matchers.UsingFieldMatcher
import org.luckypray.dexkit.query.matchers.base.IntRange as DexIntRange
import org.luckypray.dexkit.query.matchers.base.NumberEncodeValueMatcher
import org.luckypray.dexkit.query.matchers.base.OpCodesMatcher
import org.luckypray.dexkit.query.matchers.base.StringMatcher
import org.luckypray.dexkit.result.AnnotationData
import org.luckypray.dexkit.result.AnnotationEncodeArrayData
import org.luckypray.dexkit.result.AnnotationEncodeValue
import org.luckypray.dexkit.result.ClassData
import org.luckypray.dexkit.result.FieldData
import org.luckypray.dexkit.result.MethodData
import org.luckypray.dexkit.util.DexSignUtil
import org.luckypray.dexkit.wrap.DexClass
import org.luckypray.dexkit.wrap.DexField
import org.luckypray.dexkit.wrap.DexMethod
import java.io.File
import java.lang.reflect.Constructor
import java.lang.reflect.Executable
import java.lang.reflect.Field
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * Splyra DexKit 2.x 桥接与离线缓存/描述符解析器。
 * - `libdexkit.so` 严格惰性加载：仅在调用 open() 创建会话时触发 System.loadLibrary("dexkit")。
 * - 磁盘缓存读取与离线描述符解析（resolveClass/Executable/Field）纯 Java 执行，零 native 开销。
 */
@Keep
object DexBridge {
    private const val TAG = "Splyra"
    private const val CACHE_SCHEMA_VERSION = 1

    private val loadLock = Any()

    @Volatile
    private var nativeLoaded = false

    private val nextSessionId = AtomicInteger(1)
    private val sessions = ConcurrentHashMap<Int, DexSession>()

    private data class DexSession(
        val id: Int,
        val bridge: DexKitBridge,
        val source: String,
        val classLoader: ClassLoader?,
        val memory: Boolean,
        val createdAtMs: Long,
        val apkPaths: List<String> = emptyList(),
        val rawDexBytes: List<ByteArray> = emptyList(),
        @Volatile var exportedSmaliDir: File? = null,
        @Volatile var smaliIndexes: List<SmaliDecoder.DexIndex>? = null,
    )

    @Volatile
    private var offlineAppIndexes: List<SmaliDecoder.DexIndex>? = null

    private fun ensureNativeLoaded() {
        if (nativeLoaded) return
        synchronized(loadLock) {
            if (!nativeLoaded) {
                try {
                    System.loadLibrary("dexkit")
                    nativeLoaded = true
                } catch (t: Throwable) {
                    Log.e(TAG, "[Dex] Failed to load libdexkit.so", t)
                    throw t
                }
            }
        }
    }

    @JvmStatic
    fun isNativeLoaded(): Boolean = nativeLoaded

    // ==================== 会话生命周期与 DEX 导出 ====================

    @JvmStatic
    fun openDefault(optsJson: String): Int = open(optsJson, null, null)

    @JvmStatic
    fun openWithLoader(optsJson: String, loader: ClassLoader): Int = open(optsJson, loader, null)

    @JvmStatic
    fun openWithBytes(optsJson: String, dexBytes: Any): Int = open(optsJson, null, dexBytes)

    @JvmStatic
    fun open(optsJson: String?, customLoader: ClassLoader?, dexBytes: Any?): Int {
        try {
            ensureNativeLoaded()
            val opts = if (optsJson.isNullOrBlank()) JSONObject() else JSONObject(optsJson)
            val loader = customLoader ?: JavaBridge.getAppClassLoader()
            val appInfo = JavaBridge.getApplicationInfo()

            val sourceDesc: String
            var usedMemory = false
            val apkPaths = ArrayList<String>()
            val rawDexBytes = ArrayList<ByteArray>()
            val bridge: DexKitBridge = when {
                dexBytes is ByteArray -> {
                    sourceDesc = "bytes:${dexBytes.size}"
                    rawDexBytes.add(dexBytes)
                    DexKitBridge.create(arrayOf(dexBytes))
                }
                dexBytes is Collection<*> -> {
                    val list = dexBytes.filterIsInstance<ByteArray>()
                    require(list.isNotEmpty()) { "dexBytes collection contains no ByteArray entries" }
                    sourceDesc = "bytes_list:${list.size}"
                    rawDexBytes.addAll(list)
                    DexKitBridge.create(list.toTypedArray())
                }
                opts.optString("apk", "").isNotEmpty() || opts.optString("path", "").isNotEmpty() -> {
                    val p = opts.optString("apk", "").ifEmpty { opts.optString("path") }
                    sourceDesc = "path:$p"
                    apkPaths.add(p)
                    DexKitBridge.create(p)
                }
                opts.optBoolean("memory", false) -> {
                    usedMemory = true
                    sourceDesc = "memory:${loader.javaClass.simpleName}"
                    DexKitBridge.create(loader, true)
                }
                else -> {
                    appInfo?.sourceDir?.let { apkPaths.add(it) }
                    appInfo?.splitSourceDirs?.let { apkPaths.addAll(it) }
                    val hasSplits = appInfo?.splitSourceDirs?.isNotEmpty() == true
                    if (hasSplits) {
                        sourceDesc = "loader:${loader.javaClass.simpleName}"
                        try {
                            DexKitBridge.create(loader, false)
                        } catch (e: Throwable) {
                            Log.w(TAG, "[Dex.open] ClassLoader bridge failed, falling back to base APK: $e")
                            val apkPath = appInfo.sourceDir ?: throw e
                            DexKitBridge.create(apkPath)
                        }
                    } else {
                        val apkPath = appInfo?.sourceDir
                        if (!apkPath.isNullOrEmpty()) {
                            sourceDesc = "apk:$apkPath"
                            DexKitBridge.create(apkPath)
                        } else {
                            usedMemory = true
                            sourceDesc = "loader_mem:${loader.javaClass.simpleName}"
                            DexKitBridge.create(loader, true)
                        }
                    }
                }
            }

            val threads = opts.optInt("threads", 0)
            if (threads > 0) {
                bridge.setThreadNum(threads)
            }
            if (opts.optBoolean("fullCache", false)) {
                bridge.initFullCache()
            }

            val id = nextSessionId.getAndIncrement()
            sessions[id] = DexSession(
                id = id,
                bridge = bridge,
                source = sourceDesc,
                classLoader = loader,
                memory = usedMemory,
                createdAtMs = System.currentTimeMillis(),
                apkPaths = apkPaths,
                rawDexBytes = rawDexBytes,
            )
            return id
        } catch (t: Throwable) {
            Log.e(TAG, "[Dex.open] Failed to open DexSession (opts=$optsJson): $t", t)
            throw t
        }
    }

    private fun requireSession(sessionId: Int): DexSession {
        val s = sessions[sessionId] ?: throw IllegalStateException("Dex session #$sessionId is closed or invalid")
        if (!s.bridge.isValid) {
            sessions.remove(sessionId)
            throw IllegalStateException("Dex session #$sessionId has been closed")
        }
        return s
    }

    @JvmStatic
    fun sessionInfoJson(sessionId: Int): String {
        val s = sessions[sessionId]
        val obj = JSONObject()
        if (s == null || !s.bridge.isValid) {
            obj.put("id", sessionId)
            obj.put("valid", false)
            obj.put("dexCount", 0)
            return obj.toString()
        }
        obj.put("id", s.id)
        obj.put("valid", true)
        obj.put("source", s.source)
        obj.put("memory", s.memory)
        obj.put("createdAtMs", s.createdAtMs)
        obj.put("dexCount", s.bridge.getDexNum())
        return obj.toString()
    }

    @JvmStatic
    fun close(sessionId: Int): Boolean {
        val removed = sessions.remove(sessionId) ?: return false
        runCatching { removed.bridge.close() }
            .onFailure { Log.w(TAG, "[Dex.close] Failed closing session #$sessionId: $it") }
        runCatching { removed.exportedSmaliDir?.deleteRecursively() }
        return true
    }

    @JvmStatic
    fun closeAll(): Int {
        var count = 0
        val keys = sessions.keys.toList()
        for (id in keys) {
            if (close(id)) count++
        }
        return count
    }

    @JvmStatic
    fun exportDexJson(sessionId: Int, outDir: String): String {
        val session = requireSession(sessionId)
        val dir = File(outDir)
        if (!dir.exists()) {
            dir.mkdirs()
        }
        session.bridge.exportDexFile(dir.absolutePath)
        val dexFiles = (dir.listFiles { f -> f.isFile && f.name.endsWith(".dex") } ?: emptyArray())
            .sortedBy { it.name }
        val arr = JSONArray()
        for (f in dexFiles) {
            arr.put(f.absolutePath)
        }
        return JSONObject().apply {
            put("dir", dir.absolutePath)
            put("count", dexFiles.size)
            put("files", arr)
        }.toString()
    }

    // ==================== 搜索与直接查询 API ====================

    private fun <T> sliceList(list: List<T>, offset: Int, limit: Int): List<T> {
        val start = offset.coerceAtLeast(0)
        if (start >= list.size) return emptyList()
        val end = if (limit > 0) (start + limit).coerceAtMost(list.size) else list.size
        return if (start == 0 && end == list.size) list else list.subList(start, end)
    }

    @JvmStatic
    fun findClassesJson(sessionId: Int, queryJson: String?): String {
        val session = requireSession(sessionId)
        val q = if (queryJson.isNullOrBlank()) JSONObject() else JSONObject(queryJson)
        val offset = q.optInt("offset", 0)
        val limit = q.optInt("limit", 0)
        val finder = buildFindClass(session, q)
        val list = sliceList(session.bridge.findClass(finder), offset, limit)
        return JSONArray().apply {
            for (c in list) put(encodeClassData(c))
        }.toString()
    }

    @JvmStatic
    fun findMethodsJson(sessionId: Int, queryJson: String?): String {
        val session = requireSession(sessionId)
        val q = if (queryJson.isNullOrBlank()) JSONObject() else JSONObject(queryJson)
        val offset = q.optInt("offset", 0)
        val limit = q.optInt("limit", 0)
        val finder = buildFindMethod(session, q)
        val list = sliceList(session.bridge.findMethod(finder), offset, limit)
        return JSONArray().apply {
            for (m in list) put(encodeMethodData(m))
        }.toString()
    }

    @JvmStatic
    fun findFieldsJson(sessionId: Int, queryJson: String?): String {
        val session = requireSession(sessionId)
        val q = if (queryJson.isNullOrBlank()) JSONObject() else JSONObject(queryJson)
        val offset = q.optInt("offset", 0)
        val limit = q.optInt("limit", 0)
        val finder = buildFindField(session, q)
        val list = sliceList(session.bridge.findField(finder), offset, limit)
        return JSONArray().apply {
            for (f in list) put(encodeFieldData(f))
        }.toString()
    }

    @JvmStatic
    fun batchFindClassesJson(sessionId: Int, queryJson: String): String {
        val session = requireSession(sessionId)
        val q = JSONObject(queryJson)
        val offset = q.optInt("offset", 0)
        val limit = q.optInt("limit", 0)
        val finder = BatchFindClassUsingStrings()
        applyScopePackages(q,
            onPackages = { finder.searchPackages(it) },
            onExclude = { finder.excludePackages(it) },
            onIgnoreCase = { finder.ignorePackagesCase(it) },
        )
        resolveInClasses(session, q)?.let { finder.searchIn(it) }
        val groupsObj = q.optJSONObject("groups")
            ?: throw IllegalArgumentException("batchFindClasses requires 'groups' object")
        val groups = ArrayList<StringMatchersGroup>()
        val keys = groupsObj.keys()
        while (keys.hasNext()) {
            val gName = keys.next()
            val gVal = groupsObj.get(gName)
            groups.add(buildStringMatchersGroup(gName, gVal))
        }
        finder.groups(groups)
        val resMap = session.bridge.batchFindClassUsingStrings(finder)
        return JSONObject().apply {
            for ((k, list) in resMap) {
                val arr = JSONArray()
                for (c in sliceList(list, offset, limit)) arr.put(encodeClassData(c))
                put(k, arr)
            }
        }.toString()
    }

    @JvmStatic
    fun batchFindMethodsJson(sessionId: Int, queryJson: String): String {
        val session = requireSession(sessionId)
        val q = JSONObject(queryJson)
        val offset = q.optInt("offset", 0)
        val limit = q.optInt("limit", 0)
        val finder = BatchFindMethodUsingStrings()
        applyScopePackages(q,
            onPackages = { finder.searchPackages(it) },
            onExclude = { finder.excludePackages(it) },
            onIgnoreCase = { finder.ignorePackagesCase(it) },
        )
        resolveInClasses(session, q)?.let { finder.searchInClasses(it) }
        resolveInMethods(session, q)?.let { finder.searchInMethods(it) }
        val groupsObj = q.optJSONObject("groups")
            ?: throw IllegalArgumentException("batchFindMethods requires 'groups' object")
        val groups = ArrayList<StringMatchersGroup>()
        val keys = groupsObj.keys()
        while (keys.hasNext()) {
            val gName = keys.next()
            val gVal = groupsObj.get(gName)
            groups.add(buildStringMatchersGroup(gName, gVal))
        }
        finder.groups(groups)
        val resMap = session.bridge.batchFindMethodUsingStrings(finder)
        return JSONObject().apply {
            for ((k, list) in resMap) {
                val arr = JSONArray()
                for (m in sliceList(list, offset, limit)) arr.put(encodeMethodData(m))
                put(k, arr)
            }
        }.toString()
    }

    @JvmStatic
    fun getClassJson(sessionId: Int, identifier: String): String? {
        if (identifier.isEmpty()) return null
        val session = requireSession(sessionId)
        val canon = if (identifier.startsWith("L") && identifier.endsWith(";")) {
            identifier
        } else {
            TypeCodec.canonicalTypeName(identifier)
        }
        val data = session.bridge.getClassData(canon) ?: return null
        return encodeClassData(data).toString()
    }

    @JvmStatic
    fun getMethodJson(sessionId: Int, descriptor: String): String? {
        val session = requireSession(sessionId)
        val data = session.bridge.getMethodData(descriptor) ?: return null
        return encodeMethodData(data).toString()
    }

    @JvmStatic
    fun getFieldJson(sessionId: Int, descriptor: String): String? {
        val session = requireSession(sessionId)
        val data = session.bridge.getFieldData(descriptor) ?: return null
        return encodeFieldData(data).toString()
    }

    // ==================== 交叉引用与详情查询 API ====================

    private fun requireClassData(sessionId: Int, descriptor: String): ClassData {
        val session = requireSession(sessionId)
        return session.bridge.getClassData(descriptor)
            ?: throw IllegalArgumentException("Class not found in DEX session: $descriptor")
    }

    private fun requireMethodData(sessionId: Int, descriptor: String): MethodData {
        val session = requireSession(sessionId)
        return session.bridge.getMethodData(descriptor)
            ?: throw IllegalArgumentException("Method not found in DEX session: $descriptor")
    }

    private fun requireFieldData(sessionId: Int, descriptor: String): FieldData {
        val session = requireSession(sessionId)
        return session.bridge.getFieldData(descriptor)
            ?: throw IllegalArgumentException("Field not found in DEX session: $descriptor")
    }

    @JvmStatic
    fun getClassSuperJson(sessionId: Int, descriptor: String): String? {
        val cd = requireClassData(sessionId, descriptor)
        return cd.superClass?.let { encodeClassData(it).toString() }
    }

    @JvmStatic
    fun getClassInterfacesJson(sessionId: Int, descriptor: String): String {
        val cd = requireClassData(sessionId, descriptor)
        return JSONArray().apply {
            for (iface in cd.interfaces) put(encodeClassData(iface))
        }.toString()
    }

    @JvmStatic
    fun getClassMethodsJson(sessionId: Int, descriptor: String): String {
        val cd = requireClassData(sessionId, descriptor)
        return JSONArray().apply {
            for (m in cd.methods) put(encodeMethodData(m))
        }.toString()
    }

    @JvmStatic
    fun getClassFieldsJson(sessionId: Int, descriptor: String): String {
        val cd = requireClassData(sessionId, descriptor)
        return JSONArray().apply {
            for (f in cd.fields) put(encodeFieldData(f))
        }.toString()
    }

    @JvmStatic
    fun getClassAnnotationsJson(sessionId: Int, descriptor: String): String {
        val cd = requireClassData(sessionId, descriptor)
        return encodeAnnotations(cd.annotations).toString()
    }

    @JvmStatic
    fun getMethodDeclaredClassJson(sessionId: Int, descriptor: String): String? {
        val md = requireMethodData(sessionId, descriptor)
        return md.declaredClass?.let { encodeClassData(it).toString() }
    }

    @JvmStatic
    fun getMethodCallersJson(sessionId: Int, descriptor: String): String {
        val md = requireMethodData(sessionId, descriptor)
        return JSONArray().apply {
            for (c in md.callers) put(encodeMethodData(c))
        }.toString()
    }

    @JvmStatic
    fun getMethodInvokesJson(sessionId: Int, descriptor: String): String {
        val md = requireMethodData(sessionId, descriptor)
        return JSONArray().apply {
            for (m in md.invokes) put(encodeMethodData(m))
        }.toString()
    }

    @JvmStatic
    fun getMethodUsingStringsJson(sessionId: Int, descriptor: String): String {
        val md = requireMethodData(sessionId, descriptor)
        return JSONArray().apply {
            for (s in md.usingStrings) put(s)
        }.toString()
    }

    @OptIn(DexKitExperimentalApi::class)
    @JvmStatic
    fun getMethodUsingNumbersJson(sessionId: Int, descriptor: String): String {
        val md = requireMethodData(sessionId, descriptor)
        return JSONArray().apply {
            for (n in md.usingNumbers) {
                val obj = JSONObject()
                obj.put("rawBits", n.rawBits)
                obj.put("opCode", n.opCode)
                obj.put("bitWidth", n.bitWidth)
                obj.put("long", n.longValue())
                if (n.bitWidth == 32) {
                    obj.put("int", n.intValue())
                }
                if (n.opCode in 0x12..0x15) {
                    obj.put("float", n.floatValue().toDouble())
                }
                if (n.opCode in 0x12..0x19) {
                    val d = n.doubleValue()
                    if (!d.isNaN() && !d.isInfinite()) {
                        obj.put("double", d)
                    }
                }
                put(obj)
            }
        }.toString()
    }

    @JvmStatic
    fun getMethodUsingFieldsJson(sessionId: Int, descriptor: String): String {
        val md = requireMethodData(sessionId, descriptor)
        return JSONArray().apply {
            for (uf in md.usingFields) {
                put(JSONObject().apply {
                    put("field", encodeFieldData(uf.field))
                    put("usingType", if (uf.usingType.isWrite()) "write" else "read")
                })
            }
        }.toString()
    }

    @JvmStatic
    fun getMethodOpCodesJson(sessionId: Int, descriptor: String): String {
        val md = requireMethodData(sessionId, descriptor)
        return JSONArray().apply {
            for (op in md.opCodes) put(op)
        }.toString()
    }

    @JvmStatic
    fun getMethodOpNamesJson(sessionId: Int, descriptor: String): String {
        val md = requireMethodData(sessionId, descriptor)
        return JSONArray().apply {
            for (name in md.opNames) put(name)
        }.toString()
    }

    @JvmStatic
    fun getMethodAnnotationsJson(sessionId: Int, descriptor: String): String {
        val md = requireMethodData(sessionId, descriptor)
        return encodeAnnotations(md.annotations).toString()
    }

    @JvmStatic
    fun getMethodParamNamesJson(sessionId: Int, descriptor: String): String? {
        val md = requireMethodData(sessionId, descriptor)
        val pnames = md.paramNames ?: return null
        return JSONArray().apply {
            for (p in pnames) put(p ?: JSONObject.NULL)
        }.toString()
    }

    @JvmStatic
    fun getFieldDeclaredClassJson(sessionId: Int, descriptor: String): String? {
        val fd = requireFieldData(sessionId, descriptor)
        return encodeClassData(fd.declaredClass).toString()
    }

    @JvmStatic
    fun getFieldReadersJson(sessionId: Int, descriptor: String): String {
        val fd = requireFieldData(sessionId, descriptor)
        return JSONArray().apply {
            for (r in fd.readers) put(encodeMethodData(r))
        }.toString()
    }

    @JvmStatic
    fun getFieldWritersJson(sessionId: Int, descriptor: String): String {
        val fd = requireFieldData(sessionId, descriptor)
        return JSONArray().apply {
            for (w in fd.writers) put(encodeMethodData(w))
        }.toString()
    }

    @JvmStatic
    fun getFieldAnnotationsJson(sessionId: Int, descriptor: String): String {
        val fd = requireFieldData(sessionId, descriptor)
        return encodeAnnotations(fd.annotations).toString()
    }

    // ==================== Milestone 3: 按需 Smali 反汇编解码 ====================

    private fun getOrLoadSessionSmaliIndexes(session: DexSession): List<SmaliDecoder.DexIndex> {
        session.smaliIndexes?.let { return it }
        synchronized(session) {
            session.smaliIndexes?.let { return it }
            val loaded = when {
                session.rawDexBytes.isNotEmpty() -> {
                    session.rawDexBytes.mapIndexed { idx, bytes -> SmaliDecoder.DexIndex(bytes, "bytes#$idx") }
                }
                !session.memory && session.apkPaths.isNotEmpty() -> {
                    SmaliDecoder.loadFromApkPaths(session.apkPaths)
                }
                else -> {
                    val base = JavaBridge.getApplication()?.cacheDir ?: File("/data/local/tmp")
                    val tmpDir = File(base, "splyra_smali_${session.id}_${System.nanoTime()}")
                    if (!tmpDir.exists()) tmpDir.mkdirs()
                    session.exportedSmaliDir = tmpDir
                    session.bridge.exportDexFile(tmpDir.absolutePath)
                    SmaliDecoder.loadFromDir(tmpDir)
                }
            }
            session.smaliIndexes = loaded
            return loaded
        }
    }

    private fun getOfflineAppIndexes(): List<SmaliDecoder.DexIndex> {
        offlineAppIndexes?.let { return it }
        synchronized(this) {
            offlineAppIndexes?.let { return it }
            val appInfo = JavaBridge.getApplicationInfo()
            val paths = ArrayList<String>()
            appInfo?.sourceDir?.let { paths.add(it) }
            appInfo?.splitSourceDirs?.let { paths.addAll(it) }
            require(paths.isNotEmpty()) { "Offline smali decoding requires ApplicationInfo APK paths (pass an open DexSession instead)" }
            val loaded = SmaliDecoder.loadFromApkPaths(paths)
            offlineAppIndexes = loaded
            return loaded
        }
    }

    private fun splitMethodDescriptor(descriptor: String): Triple<String, String, String> {
        val arrow = descriptor.indexOf("->")
        val paren = if (arrow >= 0) descriptor.indexOf('(', arrow + 2) else -1
        require(arrow > 0 && paren > arrow + 2) { "Not a valid method descriptor: $descriptor" }
        return Triple(descriptor.substring(0, arrow), descriptor.substring(arrow + 2, paren), descriptor.substring(paren))
    }

    private fun decodeMethodFromIndexes(indexes: List<SmaliDecoder.DexIndex>, descriptor: String, maxLines: Int): String {
        val (clsDesc, name, proto) = splitMethodDescriptor(descriptor)
        for (dex in indexes) {
            dex.decodeMethod(clsDesc, name, proto)?.let { smali ->
                return SmaliDecoder.truncateLines(smali, maxLines)
            }
        }
        throw IllegalArgumentException("Method bytecode not found in DEX: $descriptor")
    }

    private fun decodeClassFromIndexes(
        indexes: List<SmaliDecoder.DexIndex>,
        descriptor: String,
        headersOnly: Boolean,
        maxMethods: Int,
        maxLines: Int,
    ): String {
        val clsDesc = if (descriptor.startsWith("L") && descriptor.endsWith(";")) {
            descriptor
        } else {
            TypeCodec.canonicalTypeName(descriptor)
        }
        for (dex in indexes) {
            dex.decodeClass(clsDesc, headersOnly = headersOnly, maxMethods = maxMethods)?.let { smali ->
                return SmaliDecoder.truncateLines(smali, maxLines)
            }
        }
        throw IllegalArgumentException("Class definition not found in DEX: $descriptor")
    }

    @JvmStatic
    fun decompileMethodInSession(sessionId: Int, descriptor: String, maxLines: Int): String {
        val session = requireSession(sessionId)
        return decodeMethodFromIndexes(getOrLoadSessionSmaliIndexes(session), descriptor, maxLines)
    }

    @JvmStatic
    fun decompileClassInSession(
        sessionId: Int,
        descriptor: String,
        headersOnly: Boolean,
        maxMethods: Int,
        maxLines: Int,
    ): String {
        val session = requireSession(sessionId)
        return decodeClassFromIndexes(getOrLoadSessionSmaliIndexes(session), descriptor, headersOnly, maxMethods, maxLines)
    }

    @JvmStatic
    fun decompileMethodOffline(descriptor: String, maxLines: Int): String {
        return decodeMethodFromIndexes(getOfflineAppIndexes(), descriptor, maxLines)
    }

    @JvmStatic
    fun decompileClassOffline(
        descriptor: String,
        headersOnly: Boolean,
        maxMethods: Int,
        maxLines: Int,
    ): String {
        return decodeClassFromIndexes(getOfflineAppIndexes(), descriptor, headersOnly, maxMethods, maxLines)
    }

    // ==================== 离线纯 Java 描述符解析（命中缓存时不触碰 .so）====================

    @JvmStatic
    fun resolveClassDefault(descriptorOrName: String): Class<*> = resolveClass(descriptorOrName, null)

    @JvmStatic
    fun resolveClass(descriptorOrName: String, loader: ClassLoader?): Class<*> {
        val targetLoader = loader ?: JavaBridge.getAppClassLoader()
        val typeName = if (descriptorOrName.startsWith("L") || descriptorOrName.startsWith("[")) {
            DexClass(descriptorOrName).typeName
        } else {
            TypeCodec.canonicalTypeName(descriptorOrName)
        }
        return TypeCodec.resolveClass(typeName, targetLoader)
    }

    @JvmStatic
    fun resolveExecutableDefault(descriptor: String): Executable = resolveExecutable(descriptor, null)

    @JvmStatic
    fun resolveExecutable(descriptor: String, loader: ClassLoader?): Executable {
        val targetLoader = loader ?: JavaBridge.getAppClassLoader()
        val dm = DexMethod(descriptor)
        require(!dm.isStaticInitializer) { "Cannot reflect static initializer <clinit>: $descriptor" }

        val declared = TypeCodec.resolveClass(dm.className, targetLoader)
        val paramClasses = Array(dm.paramTypeNames.size) { i ->
            TypeCodec.resolveClass(dm.paramTypeNames[i], targetLoader)
        }

        if (dm.isConstructor) {
            try {
                return declared.getDeclaredConstructor(*paramClasses).apply { isAccessible = true }
            } catch (_: NoSuchMethodException) {
            }
            for (c in declared.declaredConstructors) {
                if (dm.methodSign == DexSignUtil.getConstructorSign(c)) {
                    c.isAccessible = true
                    return c
                }
            }
            throw NoSuchMethodException("Constructor not found for descriptor: $descriptor")
        }

        val expectedRet = TypeCodec.resolveClass(dm.returnTypeName, targetLoader)
        var cur: Class<*>? = declared
        while (cur != null) {
            try {
                val m = cur.getDeclaredMethod(dm.name, *paramClasses)
                if (m.returnType == expectedRet) {
                    m.isAccessible = true
                    return m
                }
            } catch (_: NoSuchMethodException) {
            }
            cur = cur.superclass
        }

        cur = declared
        while (cur != null) {
            try {
                for (m in cur.declaredMethods) {
                    if (m.name == dm.name && dm.methodSign == DexSignUtil.getMethodSign(m)) {
                        m.isAccessible = true
                        return m
                    }
                }
            } catch (_: LinkageError) {
            }
            cur = cur.superclass
        }
        throw NoSuchMethodException("Method not found for descriptor: $descriptor")
    }

    @JvmStatic
    fun resolveFieldDefault(descriptor: String): Field = resolveField(descriptor, null)

    @JvmStatic
    fun resolveField(descriptor: String, loader: ClassLoader?): Field {
        val targetLoader = loader ?: JavaBridge.getAppClassLoader()
        val df = DexField(descriptor)
        val declared = TypeCodec.resolveClass(df.className, targetLoader)
        val expectedType = TypeCodec.resolveClass(df.typeName, targetLoader)

        var cur: Class<*>? = declared
        while (cur != null) {
            try {
                val f = cur.getDeclaredField(df.name)
                if (f.type == expectedType) {
                    f.isAccessible = true
                    return f
                }
            } catch (_: NoSuchFieldException) {
            }
            cur = cur.superclass
        }

        cur = declared
        while (cur != null) {
            try {
                for (f in cur.declaredFields) {
                    if (f.name == df.name && df.typeSign == DexSignUtil.getTypeSign(f.type)) {
                        f.isAccessible = true
                        return f
                    }
                }
            } catch (_: LinkageError) {
            }
            cur = cur.superclass
        }
        throw NoSuchFieldException("Field not found for descriptor: $descriptor")
    }

    @JvmStatic
    fun parseDescriptorJson(kind: String, descriptor: String): String {
        return when (kind) {
            "class" -> {
                val norm = if (descriptor.startsWith("L") || descriptor.startsWith("[")) descriptor
                else DexSignUtil.getTypeSign(TypeCodec.canonicalTypeName(descriptor))
                val dc = DexClass(norm)
                JSONObject().apply {
                    put("__dexType", "class")
                    put("descriptor", norm)
                    put("name", dc.typeName)
                    put("simpleName", dc.simpleName)
                    put("isArray", dc.isArray)
                    put("sourceFile", "")
                    put("modifiers", 0)
                    put("accessFlags", 0)
                    put("methodCount", 0)
                    put("fieldCount", 0)
                    put("interfaceCount", 0)
                }.toString()
            }
            "method" -> {
                val dm = DexMethod(descriptor)
                JSONObject().apply {
                    put("__dexType", "method")
                    put("descriptor", descriptor)
                    put("methodSign", dm.methodSign)
                    put("className", dm.className)
                    put("declaredClassName", dm.declaredClassName)
                    put("name", dm.name)
                    put("returnType", dm.returnTypeName)
                    put("paramTypes", JSONArray(dm.paramTypeNames))
                    put("paramCount", dm.paramTypeNames.size)
                    put("isConstructor", dm.isConstructor)
                    put("isStaticInitializer", dm.isStaticInitializer)
                    put("isMethod", dm.isMethod)
                    put("modifiers", 0)
                    put("accessFlags", 0)
                }.toString()
            }
            "field" -> {
                val df = DexField(descriptor)
                JSONObject().apply {
                    put("__dexType", "field")
                    put("descriptor", descriptor)
                    put("className", df.className)
                    put("declaredClassName", df.declaredClassName)
                    put("name", df.name)
                    put("type", df.typeName)
                    put("typeSign", df.typeSign)
                    put("modifiers", 0)
                    put("accessFlags", 0)
                }.toString()
            }
            else -> throw IllegalArgumentException("Unknown descriptor kind: $kind")
        }
    }

    // ==================== 版本感知磁盘缓存（命中时不加载 .so）====================

    @JvmStatic
    fun computeAppFingerprint(): String {
        val pkg = JavaBridge.getPackageName() ?: "unknown"
        val app = JavaBridge.getApplication()
        val appInfo = JavaBridge.getApplicationInfo()

        var versionCode = -1L
        if (app != null) {
            try {
                val pm = app.packageManager
                val pi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    pm.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0))
                } else {
                    @Suppress("DEPRECATION")
                    pm.getPackageInfo(pkg, 0)
                }
                versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    pi.longVersionCode
                } else {
                    @Suppress("DEPRECATION")
                    pi.versionCode.toLong()
                }
            } catch (_: Throwable) {
            }
        }

        val sb = StringBuilder()
        sb.append(pkg).append('|').append(versionCode)
        val src = appInfo?.sourceDir
        if (!src.isNullOrEmpty()) {
            val f = File(src)
            sb.append('|').append(src).append(':').append(f.length()).append(':').append(f.lastModified())
        }
        val splits = appInfo?.splitSourceDirs
        if (splits != null) {
            for (s in splits) {
                val sf = File(s)
                sb.append('|').append(sf.name).append(':').append(sf.length()).append(':').append(sf.lastModified())
            }
        }
        return sb.toString()
    }

    private fun resolveCacheDir(): File? {
        val app = JavaBridge.getApplication()
        val pkg = JavaBridge.getPackageName()
        val candidates = ArrayList<File>(4)
        if (app != null) {
            runCatching { File(app.noBackupFilesDir, "splyra_dex_cache") }.getOrNull()?.let { candidates.add(it) }
            runCatching { File(app.cacheDir, "splyra_dex_cache") }.getOrNull()?.let { candidates.add(it) }
        }
        if (!pkg.isNullOrEmpty() && pkg != "android") {
            candidates.add(File("/data/data/$pkg/cache/splyra_dex_cache"))
            candidates.add(File("/data/user/0/$pkg/cache/splyra_dex_cache"))
        }
        for (dir in candidates) {
            try {
                if (!dir.exists()) dir.mkdirs()
                if (dir.isDirectory && dir.canWrite()) return dir
            } catch (_: Throwable) {
            }
        }
        return null
    }

    private fun sanitizeKey(key: String): String {
        val trimmed = key.trim()
        require(trimmed.isNotEmpty()) { "Cache key must not be empty" }
        return trimmed.replace(Regex("[^A-Za-z0-9._-]"), "_")
    }

    @JvmStatic
    fun readCacheJson(key: String): String? = readCacheJsonWithTag(key, "")

    @JvmStatic
    fun readCacheJsonWithTag(key: String, tag: String): String? {
        val dir = resolveCacheDir() ?: return null
        val file = File(dir, "${sanitizeKey(key)}.json")
        if (!file.isFile) return null
        return try {
            val root = JSONObject(file.readText(Charsets.UTF_8))
            if (root.optInt("_schema", -1) != CACHE_SCHEMA_VERSION) return null
            if (root.optString("_fingerprint", "") != computeAppFingerprint()) return null
            if (tag.isNotEmpty() && root.optString("_tag", "") != tag) return null
            val payload = root.opt("data") ?: return null
            payload.toString()
        } catch (t: Throwable) {
            Log.w(TAG, "Cache read ignored for $key: $t")
            null
        }
    }

    @JvmStatic
    fun writeCacheJson(key: String, dataJson: String): Boolean = writeCacheJsonWithTag(key, dataJson, "")

    @JvmStatic
    fun writeCacheJsonWithTag(key: String, dataJson: String, tag: String): Boolean {
        val dir = resolveCacheDir() ?: run {
            Log.e(TAG, "[Dex.cache] No writable cache directory for key=$key")
            return false
        }
        val safe = sanitizeKey(key)
        val tmp = File(dir, "$safe.json.tmp")
        val target = File(dir, "$safe.json")
        return try {
            val wrapped = JSONObject()
            wrapped.put("_schema", CACHE_SCHEMA_VERSION)
            wrapped.put("_fingerprint", computeAppFingerprint())
            if (tag.isNotEmpty()) wrapped.put("_tag", tag)
            wrapped.put("_savedAt", System.currentTimeMillis())
            val trimmed = dataJson.trim()
            val payload: Any = when {
                trimmed.startsWith("{") -> JSONObject(trimmed)
                trimmed.startsWith("[") -> JSONArray(trimmed)
                trimmed == "null" -> JSONObject.NULL
                trimmed == "true" -> true
                trimmed == "false" -> false
                else -> org.json.JSONTokener(trimmed).nextValue()
            }
            wrapped.put("data", payload)
            tmp.writeText(wrapped.toString(), Charsets.UTF_8)
            if (!tmp.renameTo(target)) {
                target.writeText(wrapped.toString(), Charsets.UTF_8)
                tmp.delete()
            }
            true
        } catch (t: Throwable) {
            Log.w(TAG, "Cache write failed for $key: $t")
            runCatching { tmp.delete() }
            false
        }
    }

    @JvmStatic
    fun clearCache(key: String?): Int {
        val dir = resolveCacheDir() ?: return 0
        if (!key.isNullOrBlank()) {
            val f = File(dir, "${sanitizeKey(key)}.json")
            return if (f.exists() && f.delete()) 1 else 0
        }
        var count = 0
        val files = dir.listFiles { f -> f.isFile && (f.name.endsWith(".json") || f.name.endsWith(".json.tmp")) }
            ?: return 0
        for (f in files) {
            if (f.delete()) count++
        }
        return count
    }

    @JvmStatic
    fun cacheInfoJson(): String {
        val dir = resolveCacheDir()
        val fp = computeAppFingerprint()
        val filesArr = JSONArray()
        if (dir != null && dir.isDirectory) {
            val files = (dir.listFiles { f -> f.isFile && f.name.endsWith(".json") } ?: emptyArray())
                .sortedBy { it.name }
            for (f in files) {
                var valid = false
                try {
                    val root = JSONObject(f.readText(Charsets.UTF_8))
                    valid = root.optInt("_schema", -1) == CACHE_SCHEMA_VERSION &&
                        root.optString("_fingerprint", "") == fp
                } catch (_: Throwable) {
                }
                filesArr.put(JSONObject().apply {
                    put("key", f.name.removeSuffix(".json"))
                    put("size", f.length())
                    put("lastModified", f.lastModified())
                    put("valid", valid)
                })
            }
        }
        return JSONObject().apply {
            put("dir", dir?.absolutePath ?: JSONObject.NULL)
            put("fingerprint", fp)
            put("nativeLoaded", nativeLoaded)
            put("files", filesArr)
        }.toString()
    }

    // ==================== Query DSL 编译器（JSON -> DexKit Find* / Matchers）====================

    private fun parseStringMatcher(raw: Any, defaultMatch: StringMatchType = StringMatchType.Equals): StringMatcher {
        if (raw is JSONObject) {
            val value = raw.getString("value")
            val mt = when (raw.optString("match", "").lowercase()) {
                "contains" -> StringMatchType.Contains
                "startswith", "starts" -> StringMatchType.StartsWith
                "endswith", "ends" -> StringMatchType.EndsWith
                "regex", "similarregex" -> StringMatchType.SimilarRegex
                "equals", "equal", "eq" -> StringMatchType.Equals
                "" -> defaultMatch
                else -> throw IllegalArgumentException("Unknown string match type: ${raw.optString("match")}")
            }
            return StringMatcher(value, mt, raw.optBoolean("ignoreCase", false))
        }
        var s = raw.toString()
        var ignoreCase = false
        if (s.startsWith("i:")) {
            ignoreCase = true
            s = s.substring(2)
        }
        val (matchType, pattern) = when {
            s.startsWith("eq:") -> StringMatchType.Equals to s.substring(3)
            s.startsWith("=") -> StringMatchType.Equals to s.substring(1)
            s.startsWith("contains:") -> StringMatchType.Contains to s.substring(9)
            s.startsWith("starts:") -> StringMatchType.StartsWith to s.substring(7)
            s.startsWith("ends:") -> StringMatchType.EndsWith to s.substring(5)
            s.startsWith("regex:") -> StringMatchType.SimilarRegex to s.substring(6)
            else -> defaultMatch to s
        }
        return StringMatcher(pattern, matchType, ignoreCase)
    }

    private fun parseIntRange(raw: Any): DexIntRange {
        return when (raw) {
            is Number -> DexIntRange(raw.toInt())
            is JSONObject -> {
                val lo = if (raw.has("min") && !raw.isNull("min")) raw.getInt("min") else 0
                val hi = if (raw.has("max") && !raw.isNull("max")) raw.getInt("max") else Int.MAX_VALUE
                DexIntRange(lo, hi)
            }
            is JSONArray -> {
                val lo = if (raw.length() >= 1 && !raw.isNull(0)) raw.getInt(0) else 0
                val hi = if (raw.length() >= 2 && !raw.isNull(1)) raw.getInt(1) else Int.MAX_VALUE
                DexIntRange(lo, hi)
            }
            else -> throw IllegalArgumentException("Expected int or {min, max} range, got $raw")
        }
    }

    private val COMMON_MODS = mapOf(
        "public" to Modifier.PUBLIC,
        "private" to Modifier.PRIVATE,
        "protected" to Modifier.PROTECTED,
        "static" to Modifier.STATIC,
        "final" to Modifier.FINAL,
        "synthetic" to DexAccessFlags.SYNTHETIC,
    )
    private val CLASS_MODS = COMMON_MODS + mapOf(
        "interface" to Modifier.INTERFACE,
        "abstract" to Modifier.ABSTRACT,
        "annotation" to DexAccessFlags.ANNOTATION,
        "enum" to DexAccessFlags.ENUM,
    )
    private val METHOD_MODS = COMMON_MODS + mapOf(
        "synchronized" to Modifier.SYNCHRONIZED,
        "bridge" to DexAccessFlags.BRIDGE,
        "varargs" to DexAccessFlags.VARARGS,
        "native" to Modifier.NATIVE,
        "abstract" to Modifier.ABSTRACT,
        "strict" to Modifier.STRICT,
        "strictfp" to Modifier.STRICT,
    )
    private val FIELD_MODS = COMMON_MODS + mapOf(
        "volatile" to Modifier.VOLATILE,
        "transient" to Modifier.TRANSIENT,
        "enum" to DexAccessFlags.ENUM,
    )
    private val RAW_DEX_FLAGS = mapOf(
        "public" to DexAccessFlags.PUBLIC,
        "private" to DexAccessFlags.PRIVATE,
        "protected" to DexAccessFlags.PROTECTED,
        "static" to DexAccessFlags.STATIC,
        "final" to DexAccessFlags.FINAL,
        "synchronized" to DexAccessFlags.SYNCHRONIZED,
        "bridge" to DexAccessFlags.BRIDGE,
        "volatile" to DexAccessFlags.VOLATILE,
        "varargs" to DexAccessFlags.VARARGS,
        "transient" to DexAccessFlags.TRANSIENT,
        "native" to DexAccessFlags.NATIVE,
        "interface" to DexAccessFlags.INTERFACE,
        "abstract" to DexAccessFlags.ABSTRACT,
        "strict" to DexAccessFlags.STRICT,
        "synthetic" to DexAccessFlags.SYNTHETIC,
        "annotation" to DexAccessFlags.ANNOTATION,
        "enum" to DexAccessFlags.ENUM,
        "constructor" to DexAccessFlags.CONSTRUCTOR,
        "declared_synchronized" to DexAccessFlags.DECLARED_SYNCHRONIZED,
    )

    private data class ParsedFlags(
        val positiveMask: Int = 0,
        val negBits: List<Int> = emptyList(),
        val packagePrivate: Boolean? = null,
    )

    private fun parseModifierSpec(raw: Any, table: Map<String, Int>, label: String): ParsedFlags {
        if (raw is Number) {
            return ParsedFlags(positiveMask = raw.toInt())
        }
        val tokens = ArrayList<String>()
        when (raw) {
            is String -> for (t in raw.split(Regex("[\\s,]+"))) if (t.isNotEmpty()) tokens.add(t)
            is JSONArray -> for (i in 0 until raw.length()) tokens.add(raw.getString(i))
            else -> throw IllegalArgumentException("Invalid $label spec: $raw")
        }
        var pos = 0
        val negs = ArrayList<Int>()
        var pkg: Boolean? = null
        for (rawTok in tokens) {
            var neg = false
            var tok = rawTok
            if (tok.startsWith("!") || tok.startsWith("-")) {
                neg = true
                tok = tok.substring(1)
            }
            val low = tok.lowercase()
            if (low == "package" || low == "package-private" || low == "package_private") {
                pkg = !neg
            } else {
                val bit = table[low]
                    ?: throw IllegalArgumentException("Unknown $label token '$rawTok'")
                if (neg) negs.add(bit) else pos = pos or bit
            }
        }
        return ParsedFlags(pos, negs, pkg)
    }

    private fun applyParsedModifiers(
        parsed: ParsedFlags,
        addPositive: (Int) -> Unit,
        addNegSingleBit: (Int) -> Unit,
        addAnyVisible: () -> Unit,
    ) {
        if (parsed.positiveMask != 0) addPositive(parsed.positiveMask)
        for (bit in parsed.negBits) addNegSingleBit(bit)
        when (parsed.packagePrivate) {
            true -> {
                addNegSingleBit(Modifier.PUBLIC)
                addNegSingleBit(Modifier.PRIVATE)
                addNegSingleBit(Modifier.PROTECTED)
            }
            false -> addAnyVisible()
            null -> {}
        }
    }

    private fun toStringList(raw: Any): List<String> {
        return when (raw) {
            is String -> listOf(raw)
            is JSONArray -> List(raw.length()) { raw.getString(it) }
            else -> throw IllegalArgumentException("Expected string or string array, got $raw")
        }
    }

    private fun applyScopePackages(
        obj: JSONObject,
        onPackages: (Collection<String>) -> Unit,
        onExclude: (Collection<String>) -> Unit,
        onIgnoreCase: (Boolean) -> Unit,
    ) {
        val pkgs = obj.opt("packages") ?: obj.opt("searchPackages")
        if (pkgs != null && pkgs != JSONObject.NULL) onPackages(toStringList(pkgs))
        val excl = obj.opt("excludePackages")
        if (excl != null && excl != JSONObject.NULL) onExclude(toStringList(excl))
        if (obj.has("ignorePackagesCase")) onIgnoreCase(obj.optBoolean("ignorePackagesCase", false))
    }

    private fun resolveInClasses(session: DexSession, obj: JSONObject): List<ClassData>? {
        val raw = obj.opt("inClasses") ?: obj.opt("searchClasses") ?: return null
        if (raw == JSONObject.NULL) return null
        val list = ArrayList<ClassData>()
        for (s in toStringList(raw)) {
            session.bridge.getClassData(TypeCodec.canonicalTypeName(s).let {
                if (s.startsWith("L") || s.startsWith("[")) s else it
            })?.let { list.add(it) }
        }
        return list
    }

    private fun resolveInMethods(session: DexSession, obj: JSONObject): List<MethodData>? {
        val raw = obj.opt("inMethods") ?: obj.opt("searchMethods") ?: return null
        if (raw == JSONObject.NULL) return null
        val list = ArrayList<MethodData>()
        for (s in toStringList(raw)) {
            session.bridge.getMethodData(s)?.let { list.add(it) }
        }
        return list
    }

    private fun resolveInFields(session: DexSession, obj: JSONObject): List<FieldData>? {
        val raw = obj.opt("inFields") ?: obj.opt("searchFields") ?: return null
        if (raw == JSONObject.NULL) return null
        val list = ArrayList<FieldData>()
        for (s in toStringList(raw)) {
            session.bridge.getFieldData(s)?.let { list.add(it) }
        }
        return list
    }

    private fun buildTypeMatcher(raw: Any): ClassMatcher {
        return when (raw) {
            is JSONObject -> buildClassMatcher(raw)
            is String -> {
                val s = raw.trim()
                if (s.startsWith("L") && s.endsWith(";")) {
                    ClassMatcher(s)
                } else {
                    val hasPrefix = s.startsWith("i:") || s.startsWith("eq:") || s.startsWith("=") ||
                        s.startsWith("contains:") || s.startsWith("starts:") ||
                        s.startsWith("ends:") || s.startsWith("regex:")
                    val sm = if (hasPrefix) {
                        parseStringMatcher(s, StringMatchType.Equals)
                    } else {
                        StringMatcher(TypeCodec.canonicalTypeName(s), StringMatchType.Equals, false)
                    }
                    ClassMatcher().className(sm)
                }
            }
            else -> throw IllegalArgumentException("Invalid type matcher: $raw")
        }
    }

    private fun buildAnnotationsMatcher(raw: Any): AnnotationsMatcher {
        val am = AnnotationsMatcher()
        when (raw) {
            is String -> am.add(AnnotationMatcher().type(buildTypeMatcher(raw)))
            is JSONArray -> for (i in 0 until raw.length()) am.add(buildSingleAnnotationMatcher(raw.get(i)))
            is JSONObject -> {
                if (raw.has("annotations") || raw.has("count") || raw.has("match")) {
                    raw.optJSONArray("annotations")?.let { arr ->
                        for (i in 0 until arr.length()) am.add(buildSingleAnnotationMatcher(arr.get(i)))
                    }
                    raw.opt("count")?.takeIf { it != JSONObject.NULL }?.let { am.count(parseIntRange(it)) }
                    if (raw.optString("match", "").lowercase() == "equals") am.matchType(MatchType.Equals)
                } else {
                    am.add(buildSingleAnnotationMatcher(raw))
                }
            }
            else -> throw IllegalArgumentException("Invalid annotations matcher: $raw")
        }
        return am
    }

    private fun buildSingleAnnotationMatcher(raw: Any): AnnotationMatcher {
        if (raw is String) return AnnotationMatcher().type(buildTypeMatcher(raw))
        val obj = raw as? JSONObject ?: throw IllegalArgumentException("Invalid annotation matcher: $raw")
        val m = AnnotationMatcher()
        obj.opt("type")?.takeIf { it != JSONObject.NULL }?.let { m.type(buildTypeMatcher(it)) }
        obj.opt("usingStrings")?.takeIf { it != JSONObject.NULL }?.let { us ->
            when (us) {
                is String -> m.addUsingString(parseStringMatcher(us, StringMatchType.Contains))
                is JSONArray -> for (i in 0 until us.length()) {
                    m.addUsingString(parseStringMatcher(us.get(i), StringMatchType.Contains))
                }
            }
        }
        obj.opt("elements")?.takeIf { it != JSONObject.NULL }?.let { elRaw ->
            when (elRaw) {
                is JSONObject -> {
                    val keys = elRaw.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        m.addElement(buildAnnotationElementMatcher(k, elRaw.get(k)))
                    }
                }
                is JSONArray -> {
                    for (i in 0 until elRaw.length()) {
                        val eo = elRaw.getJSONObject(i)
                        m.addElement(buildAnnotationElementMatcher(eo.optString("name", ""), eo.get("value")))
                    }
                }
            }
        }
        return m
    }

    private fun buildAnnotationElementMatcher(name: String, rawVal: Any): AnnotationElementMatcher {
        val em = AnnotationElementMatcher()
        if (name.isNotEmpty()) em.name(name)
        when (rawVal) {
            is String -> em.stringValue(parseStringMatcher(rawVal, StringMatchType.Equals))
            is Boolean -> em.boolValue(rawVal)
            is Number -> em.numberValue(rawVal)
            is JSONObject -> {
                rawVal.opt("name")?.takeIf { it != JSONObject.NULL }?.let { nRaw ->
                    val sm = parseStringMatcher(nRaw, StringMatchType.Equals)
                    em.name(sm.value ?: "", sm.matchType, sm.ignoreCase)
                }
                val v = rawVal.opt("value") ?: rawVal
                if (v is String) em.stringValue(parseStringMatcher(v, StringMatchType.Equals))
                else if (v is Boolean) em.boolValue(v)
                else if (v is Number) em.numberValue(v)
            }
        }
        return em
    }

    private fun buildStringMatchersGroup(groupName: String, raw: Any): StringMatchersGroup {
        val grp = StringMatchersGroup().groupName(groupName)
        when (raw) {
            is String -> grp.add(parseStringMatcher(raw, StringMatchType.Contains))
            is JSONArray -> for (i in 0 until raw.length()) {
                grp.add(parseStringMatcher(raw.get(i), StringMatchType.Contains))
            }
            is JSONObject -> {
                val arr = raw.optJSONArray("usingStrings") ?: raw.optJSONArray("strings")
                if (arr != null) {
                    for (i in 0 until arr.length()) grp.add(parseStringMatcher(arr.get(i), StringMatchType.Contains))
                } else {
                    grp.add(parseStringMatcher(raw, StringMatchType.Contains))
                }
            }
            else -> throw IllegalArgumentException("Invalid batch group '$groupName': $raw")
        }
        return grp
    }

    private fun parseNumberMatcher(raw: Any): NumberEncodeValueMatcher {
        if (raw is Number) {
            return NumberEncodeValueMatcher(raw)
        }
        if (raw is JSONObject) {
            val ntype = raw.optString("__numType", "").ifEmpty {
                when {
                    raw.has("float") -> "float"
                    raw.has("long") -> "long"
                    raw.has("double") -> "double"
                    raw.has("int") -> "int"
                    raw.has("short") -> "short"
                    raw.has("byte") -> "byte"
                    else -> throw IllegalArgumentException("Invalid number spec: $raw")
                }
            }.lowercase()
            val v = if (raw.has("value")) raw.get("value") else raw.get(ntype)
            val num = (v as? Number) ?: v.toString().toDouble()
            return NumberEncodeValueMatcher().apply {
                when (ntype) {
                    "byte" -> byteValue(num.toInt().toByte())
                    "short" -> shortValue(num.toInt().toShort())
                    "int" -> intValue(num.toInt())
                    "long" -> longValue(num.toLong())
                    "float" -> floatValue(num.toFloat())
                    "double" -> doubleValue(num.toDouble())
                    else -> throw IllegalArgumentException("Unknown __numType: $ntype")
                }
            }
        }
        if (raw is String) {
            val s = raw.trim()
            return NumberEncodeValueMatcher().apply {
                when {
                    s.startsWith("long:") -> longValue(java.lang.Long.decode(s.substring(5).trim()))
                    s.startsWith("int:") -> intValue(Integer.decode(s.substring(4).trim()))
                    s.startsWith("float:") -> floatValue(s.substring(6).trim().toFloat())
                    s.startsWith("double:") -> doubleValue(s.substring(7).trim().toDouble())
                    s.startsWith("short:") -> shortValue(java.lang.Short.decode(s.substring(6).trim()))
                    s.startsWith("byte:") -> byteValue(java.lang.Byte.decode(s.substring(5).trim()))
                    s.startsWith("0x") || s.startsWith("-0x") -> {
                        val lv = java.lang.Long.decode(s)
                        if (lv in Int.MIN_VALUE..Int.MAX_VALUE) intValue(lv.toInt()) else longValue(lv)
                    }
                    else -> {
                        val l = s.toLongOrNull()
                        if (l != null) {
                            if (l in Int.MIN_VALUE..Int.MAX_VALUE) intValue(l.toInt()) else longValue(l)
                        } else {
                            doubleValue(s.toDouble())
                        }
                    }
                }
            }
        }
        throw IllegalArgumentException("Invalid number matcher: $raw")
    }

    private fun buildClassMatcher(obj: JSONObject): ClassMatcher {
        val m = ClassMatcher()
        val noneOf = ArrayList<ClassMatcher>()

        obj.optString("descriptor", "").takeIf { it.isNotEmpty() }?.let { m.descriptor(it) }
        val cname = obj.opt("className") ?: obj.opt("name")
        if (cname != null && cname != JSONObject.NULL) {
            if (cname is String && !cname.contains(':') && !cname.startsWith("=")) {
                m.className(TypeCodec.canonicalTypeName(cname), StringMatchType.Equals, false)
            } else {
                m.className(parseStringMatcher(cname, StringMatchType.Equals))
            }
        }
        obj.opt("source")?.takeIf { it != JSONObject.NULL }?.let { m.source(parseStringMatcher(it, StringMatchType.Equals)) }

        obj.opt("modifiers")?.takeIf { it != JSONObject.NULL }?.let { spec ->
            val parsed = parseModifierSpec(spec, CLASS_MODS, "class modifiers")
            applyParsedModifiers(
                parsed,
                addPositive = { m.modifiers(it, MatchType.Contains) },
                addNegSingleBit = { bit -> noneOf.add(ClassMatcher().modifiers(bit, MatchType.Contains)) },
                addAnyVisible = {
                    m.anyOf(
                        ClassMatcher().modifiers(Modifier.PUBLIC),
                        ClassMatcher().modifiers(Modifier.PRIVATE),
                        ClassMatcher().modifiers(Modifier.PROTECTED),
                    )
                },
            )
        }
        obj.opt("accessFlags")?.takeIf { it != JSONObject.NULL }?.let { spec ->
            val parsed = parseModifierSpec(spec, RAW_DEX_FLAGS, "class accessFlags")
            applyParsedModifiers(
                parsed,
                addPositive = { m.accessFlags(it, MatchType.Contains) },
                addNegSingleBit = { bit -> noneOf.add(ClassMatcher().accessFlags(bit, MatchType.Contains)) },
                addAnyVisible = {
                    m.anyOf(
                        ClassMatcher().accessFlags(DexAccessFlags.PUBLIC),
                        ClassMatcher().accessFlags(DexAccessFlags.PRIVATE),
                        ClassMatcher().accessFlags(DexAccessFlags.PROTECTED),
                    )
                },
            )
        }
        if (obj.has("isStatic") && !obj.isNull("isStatic")) {
            if (obj.getBoolean("isStatic")) m.modifiers(Modifier.STATIC, MatchType.Contains)
            else noneOf.add(ClassMatcher().modifiers(Modifier.STATIC, MatchType.Contains))
        }

        obj.opt("superClass")?.takeIf { it != JSONObject.NULL }?.let { m.superClass(buildTypeMatcher(it)) }

        val ifacesRaw = obj.opt("interfaces")
        val ifaceCountRaw = obj.opt("interfaceCount")
        if ((ifacesRaw != null && ifacesRaw != JSONObject.NULL) || (ifaceCountRaw != null && ifaceCountRaw != JSONObject.NULL)) {
            val im = InterfacesMatcher()
            if (ifacesRaw != null && ifacesRaw != JSONObject.NULL) {
                when (ifacesRaw) {
                    is String, is JSONObject -> im.add(buildTypeMatcher(ifacesRaw))
                    is JSONArray -> for (i in 0 until ifacesRaw.length()) im.add(buildTypeMatcher(ifacesRaw.get(i)))
                }
            }
            if (ifaceCountRaw != null && ifaceCountRaw != JSONObject.NULL) im.count(parseIntRange(ifaceCountRaw))
            m.interfaces(im)
        }

        obj.opt("annotations")?.takeIf { it != JSONObject.NULL }?.let { m.annotations(buildAnnotationsMatcher(it)) }

        obj.opt("usingStrings")?.takeIf { it != JSONObject.NULL }?.let { us ->
            when (us) {
                is String -> m.addUsingString(parseStringMatcher(us, StringMatchType.Contains))
                is JSONArray -> for (i in 0 until us.length()) {
                    m.addUsingString(parseStringMatcher(us.get(i), StringMatchType.Contains))
                }
                is JSONObject -> m.addUsingString(parseStringMatcher(us, StringMatchType.Contains))
            }
        }

        val fieldsRaw = obj.opt("fields")
        val fieldCountRaw = obj.opt("fieldCount")
        if ((fieldsRaw != null && fieldsRaw != JSONObject.NULL) || (fieldCountRaw != null && fieldCountRaw != JSONObject.NULL)) {
            val fm = FieldsMatcher()
            if (fieldsRaw != null && fieldsRaw != JSONObject.NULL) {
                val arr = if (fieldsRaw is JSONArray) fieldsRaw else JSONArray().put(fieldsRaw)
                for (i in 0 until arr.length()) fm.add(buildFieldMatcher(arr.getJSONObject(i)))
            }
            if (fieldCountRaw != null && fieldCountRaw != JSONObject.NULL) fm.count(parseIntRange(fieldCountRaw))
            m.fields(fm)
        }

        val methodsRaw = obj.opt("methods")
        val methodCountRaw = obj.opt("methodCount")
        if ((methodsRaw != null && methodsRaw != JSONObject.NULL) || (methodCountRaw != null && methodCountRaw != JSONObject.NULL)) {
            val mm = MethodsMatcher()
            if (methodsRaw != null && methodsRaw != JSONObject.NULL) {
                val arr = if (methodsRaw is JSONArray) methodsRaw else JSONArray().put(methodsRaw)
                for (i in 0 until arr.length()) mm.add(buildMethodMatcher(arr.getJSONObject(i)))
            }
            if (methodCountRaw != null && methodCountRaw != JSONObject.NULL) mm.count(parseIntRange(methodCountRaw))
            m.methods(mm)
        }

        obj.optJSONArray("allOf")?.let { arr ->
            m.allOf(List(arr.length()) { buildClassMatcher(arr.getJSONObject(it)) })
        }
        obj.optJSONArray("anyOf")?.let { arr ->
            m.anyOf(List(arr.length()) { buildClassMatcher(arr.getJSONObject(it)) })
        }
        obj.optJSONArray("noneOf")?.let { arr ->
            for (i in 0 until arr.length()) noneOf.add(buildClassMatcher(arr.getJSONObject(i)))
        }
        if (noneOf.isNotEmpty()) {
            m.noneOf(noneOf)
        }
        return m
    }

    private fun buildMethodMatcher(obj: JSONObject): MethodMatcher {
        val m = MethodMatcher()
        val noneOf = ArrayList<MethodMatcher>()

        obj.optString("descriptor", "").takeIf { it.isNotEmpty() }?.let { m.descriptor(it) }
        obj.opt("name")?.takeIf { it != JSONObject.NULL }?.let { rawName ->
            val mapped = if (rawName is String && rawName == "\$init") "<init>" else rawName
            m.name(parseStringMatcher(mapped, StringMatchType.Equals))
        }

        val dcls = obj.opt("declaredClass") ?: obj.opt("className")
        if (dcls != null && dcls != JSONObject.NULL) {
            m.declaredClass(buildTypeMatcher(dcls))
        }

        obj.opt("modifiers")?.takeIf { it != JSONObject.NULL }?.let { spec ->
            val parsed = parseModifierSpec(spec, METHOD_MODS, "method modifiers")
            applyParsedModifiers(
                parsed,
                addPositive = { m.modifiers(it, MatchType.Contains) },
                addNegSingleBit = { bit -> noneOf.add(MethodMatcher().modifiers(bit, MatchType.Contains)) },
                addAnyVisible = {
                    m.anyOf(
                        MethodMatcher().modifiers(Modifier.PUBLIC),
                        MethodMatcher().modifiers(Modifier.PRIVATE),
                        MethodMatcher().modifiers(Modifier.PROTECTED),
                    )
                },
            )
        }
        obj.opt("accessFlags")?.takeIf { it != JSONObject.NULL }?.let { spec ->
            val parsed = parseModifierSpec(spec, RAW_DEX_FLAGS, "method accessFlags")
            applyParsedModifiers(
                parsed,
                addPositive = { m.accessFlags(it, MatchType.Contains) },
                addNegSingleBit = { bit -> noneOf.add(MethodMatcher().accessFlags(bit, MatchType.Contains)) },
                addAnyVisible = {
                    m.anyOf(
                        MethodMatcher().accessFlags(DexAccessFlags.PUBLIC),
                        MethodMatcher().accessFlags(DexAccessFlags.PRIVATE),
                        MethodMatcher().accessFlags(DexAccessFlags.PROTECTED),
                    )
                },
            )
        }
        if (obj.has("isStatic") && !obj.isNull("isStatic")) {
            if (obj.getBoolean("isStatic")) m.modifiers(Modifier.STATIC, MatchType.Contains)
            else noneOf.add(MethodMatcher().modifiers(Modifier.STATIC, MatchType.Contains))
        }

        obj.opt("returnType")?.takeIf { it != JSONObject.NULL }?.let { m.returnType(buildTypeMatcher(it)) }
        obj.optString("protoShorty", "").takeIf { it.isNotEmpty() }?.let { m.protoShorty(it) }

        val paramsRaw = obj.opt("params") ?: obj.opt("paramTypes")
        val paramCountRaw = obj.opt("paramCount")
        if ((paramsRaw != null && paramsRaw != JSONObject.NULL) || (paramCountRaw != null && paramCountRaw != JSONObject.NULL)) {
            val pm = ParametersMatcher()
            var hasVarDots = false
            var minDotsCount = 0
            if (paramsRaw != null && paramsRaw != JSONObject.NULL) {
                val arr = paramsRaw as? JSONArray
                    ?: throw IllegalArgumentException("params must be an array")
                for (i in 0 until arr.length()) {
                    val elem = arr.opt(i)
                    if (elem == "..") {
                        hasVarDots = true
                    } else {
                        minDotsCount++
                    }
                }
                if (!hasVarDots) {
                    if (arr.length() == 0) {
                        pm.count(0)
                    } else {
                        for (i in 0 until arr.length()) {
                            val elem = arr.opt(i)
                            if (elem == null || elem == JSONObject.NULL || elem == "*") {
                                pm.add(null)
                            } else {
                                pm.add(org.luckypray.dexkit.query.matchers.ParameterMatcher().type(buildTypeMatcher(elem)))
                            }
                        }
                    }
                }
            }
            if (paramCountRaw != null && paramCountRaw != JSONObject.NULL) {
                val r = parseIntRange(paramCountRaw)
                if (hasVarDots && r.min < minDotsCount) r.min = minDotsCount
                pm.count(r)
            } else if (hasVarDots) {
                pm.countMin(minDotsCount)
            }
            m.params(pm)
        }

        obj.opt("annotations")?.takeIf { it != JSONObject.NULL }?.let { m.annotations(buildAnnotationsMatcher(it)) }

        obj.opt("usingStrings")?.takeIf { it != JSONObject.NULL }?.let { us ->
            when (us) {
                is String -> m.addUsingString(parseStringMatcher(us, StringMatchType.Contains))
                is JSONArray -> for (i in 0 until us.length()) {
                    m.addUsingString(parseStringMatcher(us.get(i), StringMatchType.Contains))
                }
                is JSONObject -> m.addUsingString(parseStringMatcher(us, StringMatchType.Contains))
            }
        }

        obj.opt("usingNumbers")?.takeIf { it != JSONObject.NULL }?.let { un ->
            val list = NumberEncodeValueMatcherList()
            when (un) {
                is JSONArray -> for (i in 0 until un.length()) list.add(parseNumberMatcher(un.get(i)))
                else -> list.add(parseNumberMatcher(un))
            }
            m.usingNumbers(list)
        }

        obj.opt("usingFields")?.takeIf { it != JSONObject.NULL }?.let { uf ->
            val arr = if (uf is JSONArray) uf else JSONArray().put(uf)
            for (i in 0 until arr.length()) {
                val item = arr.get(i)
                when (item) {
                    is String -> m.addUsingField(UsingFieldMatcher(item, UsingType.Any))
                    is JSONObject -> {
                        val uType = when (item.optString("usingType", "any").lowercase()) {
                            "read", "get" -> UsingType.Read
                            "write", "put" -> UsingType.Write
                            else -> UsingType.Any
                        }
                        val fSpec = item.optJSONObject("field") ?: item
                        val fm = buildFieldMatcher(fSpec)
                        m.addUsingField(fm, uType)
                    }
                }
            }
        }

        val invRaw = obj.opt("invokes") ?: obj.opt("invokeMethods")
        if (invRaw != null && invRaw != JSONObject.NULL) {
            val arr = if (invRaw is JSONArray) invRaw else JSONArray().put(invRaw)
            for (i in 0 until arr.length()) {
                val it = arr.get(i)
                when (it) {
                    is String -> m.addInvoke(it)
                    is JSONObject -> m.addInvoke(buildMethodMatcher(it))
                }
            }
        }

        val callerRaw = obj.opt("callers") ?: obj.opt("callerMethods")
        if (callerRaw != null && callerRaw != JSONObject.NULL) {
            val arr = if (callerRaw is JSONArray) callerRaw else JSONArray().put(callerRaw)
            for (i in 0 until arr.length()) {
                val it = arr.get(i)
                when (it) {
                    is String -> m.addCaller(it)
                    is JSONObject -> m.addCaller(buildMethodMatcher(it))
                }
            }
        }

        obj.opt("opCodes")?.takeIf { it != JSONObject.NULL }?.let { opRaw ->
            val om = OpCodesMatcher()
            when (opRaw) {
                is JSONArray -> {
                    val ints = ArrayList<Int>()
                    val strs = ArrayList<String>()
                    for (i in 0 until opRaw.length()) {
                        val v = opRaw.get(i)
                        if (v is Number) ints.add(v.toInt()) else strs.add(v.toString())
                    }
                    if (ints.isNotEmpty()) om.opCodes(ints)
                    if (strs.isNotEmpty()) om.opNames(strs)
                }
                is JSONObject -> {
                    opRaw.optJSONArray("opCodes")?.let { arr ->
                        val ints = List(arr.length()) { arr.getInt(it) }
                        om.opCodes(ints)
                    }
                    opRaw.optJSONArray("opNames")?.let { arr ->
                        val strs = List(arr.length()) { arr.getString(it) }
                        om.opNames(strs)
                    }
                    opRaw.optString("match", "").takeIf { it.isNotEmpty() }?.let { mt ->
                        om.matchType(
                            when (mt.lowercase()) {
                                "contains" -> OpCodeMatchType.Contains
                                "startswith", "starts" -> OpCodeMatchType.StartsWith
                                "endswith", "ends" -> OpCodeMatchType.EndsWith
                                "equals", "equal", "eq" -> OpCodeMatchType.Equals
                                else -> throw IllegalArgumentException("Unknown opCodes match type: $mt")
                            }
                        )
                    }
                    opRaw.opt("size")?.takeIf { it != JSONObject.NULL }?.let { om.size(parseIntRange(it)) }
                }
                else -> throw IllegalArgumentException("Invalid opCodes matcher: $opRaw")
            }
            m.opCodes(om)
        }

        obj.optJSONArray("allOf")?.let { arr ->
            m.allOf(List(arr.length()) { buildMethodMatcher(arr.getJSONObject(it)) })
        }
        obj.optJSONArray("anyOf")?.let { arr ->
            m.anyOf(List(arr.length()) { buildMethodMatcher(arr.getJSONObject(it)) })
        }
        obj.optJSONArray("noneOf")?.let { arr ->
            for (i in 0 until arr.length()) noneOf.add(buildMethodMatcher(arr.getJSONObject(i)))
        }
        if (noneOf.isNotEmpty()) {
            m.noneOf(noneOf)
        }
        return m
    }

    private fun buildFieldMatcher(obj: JSONObject): FieldMatcher {
        val m = FieldMatcher()
        val noneOf = ArrayList<FieldMatcher>()

        obj.optString("descriptor", "").takeIf { it.isNotEmpty() }?.let { m.descriptor(it) }
        obj.opt("name")?.takeIf { it != JSONObject.NULL }?.let { m.name(parseStringMatcher(it, StringMatchType.Equals)) }

        val dcls = obj.opt("declaredClass") ?: obj.opt("className")
        if (dcls != null && dcls != JSONObject.NULL) m.declaredClass(buildTypeMatcher(dcls))

        obj.opt("type")?.takeIf { it != JSONObject.NULL }?.let { m.type(buildTypeMatcher(it)) }

        obj.opt("modifiers")?.takeIf { it != JSONObject.NULL }?.let { spec ->
            val parsed = parseModifierSpec(spec, FIELD_MODS, "field modifiers")
            applyParsedModifiers(
                parsed,
                addPositive = { m.modifiers(it, MatchType.Contains) },
                addNegSingleBit = { bit -> noneOf.add(FieldMatcher().modifiers(bit, MatchType.Contains)) },
                addAnyVisible = {
                    m.anyOf(
                        FieldMatcher().modifiers(Modifier.PUBLIC),
                        FieldMatcher().modifiers(Modifier.PRIVATE),
                        FieldMatcher().modifiers(Modifier.PROTECTED),
                    )
                },
            )
        }
        obj.opt("accessFlags")?.takeIf { it != JSONObject.NULL }?.let { spec ->
            val parsed = parseModifierSpec(spec, RAW_DEX_FLAGS, "field accessFlags")
            applyParsedModifiers(
                parsed,
                addPositive = { m.accessFlags(it, MatchType.Contains) },
                addNegSingleBit = { bit -> noneOf.add(FieldMatcher().accessFlags(bit, MatchType.Contains)) },
                addAnyVisible = {
                    m.anyOf(
                        FieldMatcher().accessFlags(DexAccessFlags.PUBLIC),
                        FieldMatcher().accessFlags(DexAccessFlags.PRIVATE),
                        FieldMatcher().accessFlags(DexAccessFlags.PROTECTED),
                    )
                },
            )
        }
        if (obj.has("isStatic") && !obj.isNull("isStatic")) {
            if (obj.getBoolean("isStatic")) m.modifiers(Modifier.STATIC, MatchType.Contains)
            else noneOf.add(FieldMatcher().modifiers(Modifier.STATIC, MatchType.Contains))
        }

        obj.opt("annotations")?.takeIf { it != JSONObject.NULL }?.let { m.annotations(buildAnnotationsMatcher(it)) }

        val readersRaw = obj.opt("readers") ?: obj.opt("readMethods") ?: obj.opt("getMethods")
        if (readersRaw != null && readersRaw != JSONObject.NULL) {
            val arr = if (readersRaw is JSONArray) readersRaw else JSONArray().put(readersRaw)
            for (i in 0 until arr.length()) {
                val it = arr.get(i)
                when (it) {
                    is String -> m.addReadMethod(it)
                    is JSONObject -> m.addReadMethod(buildMethodMatcher(it))
                }
            }
        }

        val writersRaw = obj.opt("writers") ?: obj.opt("writeMethods") ?: obj.opt("putMethods")
        if (writersRaw != null && writersRaw != JSONObject.NULL) {
            val arr = if (writersRaw is JSONArray) writersRaw else JSONArray().put(writersRaw)
            for (i in 0 until arr.length()) {
                val it = arr.get(i)
                when (it) {
                    is String -> m.addWriteMethod(it)
                    is JSONObject -> m.addWriteMethod(buildMethodMatcher(it))
                }
            }
        }

        obj.optJSONArray("allOf")?.let { arr ->
            m.allOf(List(arr.length()) { buildFieldMatcher(arr.getJSONObject(it)) })
        }
        obj.optJSONArray("anyOf")?.let { arr ->
            m.anyOf(List(arr.length()) { buildFieldMatcher(arr.getJSONObject(it)) })
        }
        obj.optJSONArray("noneOf")?.let { arr ->
            for (i in 0 until arr.length()) noneOf.add(buildFieldMatcher(arr.getJSONObject(i)))
        }
        if (noneOf.isNotEmpty()) {
            m.noneOf(noneOf)
        }
        return m
    }

    private fun buildFindClass(session: DexSession, q: JSONObject): FindClass {
        val f = FindClass()
        applyScopePackages(q,
            onPackages = { f.searchPackages(it) },
            onExclude = { f.excludePackages(it) },
            onIgnoreCase = { f.ignorePackagesCase(it) },
        )
        resolveInClasses(session, q)?.let { f.searchIn(it) }
        val matcherObj = q.optJSONObject("matcher") ?: q
        f.matcher(buildClassMatcher(matcherObj))
        return f
    }

    private fun buildFindMethod(session: DexSession, q: JSONObject): FindMethod {
        val f = FindMethod()
        applyScopePackages(q,
            onPackages = { f.searchPackages(it) },
            onExclude = { f.excludePackages(it) },
            onIgnoreCase = { f.ignorePackagesCase(it) },
        )
        resolveInClasses(session, q)?.let { f.searchInClass(it) }
        resolveInMethods(session, q)?.let { f.searchInMethod(it) }
        if (q.optBoolean("findFirst", false)) f.findFirst = true
        val matcherObj = q.optJSONObject("matcher") ?: q
        f.matcher(buildMethodMatcher(matcherObj))
        return f
    }

    private fun buildFindField(session: DexSession, q: JSONObject): FindField {
        val f = FindField()
        applyScopePackages(q,
            onPackages = { f.searchPackages(it) },
            onExclude = { f.excludePackages(it) },
            onIgnoreCase = { f.ignorePackagesCase(it) },
        )
        resolveInClasses(session, q)?.let { f.searchInClass(it) }
        resolveInFields(session, q)?.let { f.searchInField(it) }
        if (q.optBoolean("findFirst", false)) f.findFirst = true
        val matcherObj = q.optJSONObject("matcher") ?: q
        f.matcher(buildFieldMatcher(matcherObj))
        return f
    }

    // ==================== Result Serialization Helpers ====================

    private fun encodeClassData(c: ClassData): JSONObject = JSONObject().apply {
        put("__dexType", "class")
        put("descriptor", c.descriptor)
        put("name", c.name)
        put("simpleName", c.simpleName)
        put("sourceFile", c.sourceFile)
        put("modifiers", c.modifiers)
        put("accessFlags", c.accessFlags)
        put("methodCount", c.methodCount)
        put("fieldCount", c.fieldCount)
        put("interfaceCount", c.interfaceCount)
        put("isArray", c.isArray)
    }

    private fun encodeMethodData(m: MethodData): JSONObject = JSONObject().apply {
        put("__dexType", "method")
        put("descriptor", m.descriptor)
        put("methodSign", m.methodSign)
        put("className", m.className)
        put("declaredClassName", m.declaredClassName)
        put("name", m.name)
        put("returnType", m.returnTypeName)
        put("paramTypes", JSONArray(m.paramTypeNames))
        put("paramCount", m.paramCount)
        put("modifiers", m.modifiers)
        put("accessFlags", m.accessFlags)
        put("isConstructor", m.isConstructor)
        put("isStaticInitializer", m.isStaticInitializer)
        put("isMethod", m.isMethod)
    }

    private fun encodeFieldData(f: FieldData): JSONObject = JSONObject().apply {
        put("__dexType", "field")
        put("descriptor", f.descriptor)
        put("className", f.className)
        put("declaredClassName", f.declaredClassName)
        put("name", f.name)
        put("type", f.typeName)
        put("typeSign", f.typeSign)
        put("modifiers", f.modifiers)
        put("accessFlags", f.accessFlags)
    }

    private fun encodeAnnotationValue(ev: AnnotationEncodeValue): Any {
        return when (ev.type) {
            AnnotationEncodeValueType.ByteValue -> ev.byteValue().toInt()
            AnnotationEncodeValueType.ShortValue -> ev.shortValue().toInt()
            AnnotationEncodeValueType.CharValue -> ev.charValue().toString()
            AnnotationEncodeValueType.IntValue -> ev.intValue()
            AnnotationEncodeValueType.LongValue -> ev.longValue()
            AnnotationEncodeValueType.FloatValue -> ev.floatValue().toDouble()
            AnnotationEncodeValueType.DoubleValue -> ev.doubleValue()
            AnnotationEncodeValueType.StringValue -> ev.stringValue()
            AnnotationEncodeValueType.BoolValue -> ev.boolValue()
            AnnotationEncodeValueType.NullValue -> JSONObject.NULL
            AnnotationEncodeValueType.TypeValue -> encodeClassData(ev.typeValue())
            AnnotationEncodeValueType.MethodValue -> encodeMethodData(ev.methodValue())
            AnnotationEncodeValueType.EnumValue -> encodeFieldData(ev.enumValue())
            AnnotationEncodeValueType.ArrayValue -> JSONArray().apply {
                val arrData = ev.value as AnnotationEncodeArrayData
                for (elem in arrData.values) put(encodeAnnotationValue(elem))
            }
            AnnotationEncodeValueType.AnnotationValue -> encodeAnnotationData(ev.annotationValue())
        }
    }

    private fun encodeAnnotationData(a: AnnotationData): JSONObject = JSONObject().apply {
        put("type", a.typeName)
        put("descriptor", a.typeDescriptor)
        put("visibility", a.visibility?.name ?: JSONObject.NULL)
        val els = JSONArray()
        for (e in a.elements) {
            els.put(JSONObject().apply {
                put("name", e.name)
                put("type", e.value.type.name)
                put("value", encodeAnnotationValue(e.value))
            })
        }
        put("elements", els)
    }

    private fun encodeAnnotations(anns: List<AnnotationData>): JSONArray {
        return JSONArray().apply {
            for (a in anns) put(encodeAnnotationData(a))
        }
    }
}
