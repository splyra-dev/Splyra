package com.kulipai.splyra.bridge

import android.annotation.SuppressLint
import android.app.Activity
import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.widget.AdapterView
import android.widget.CompoundButton
import android.widget.ImageView
import android.widget.TextView
import androidx.annotation.Keep
import dalvik.system.DexClassLoader
import dalvik.system.InMemoryDexClassLoader
import java.io.File
import java.lang.ref.WeakReference
import java.lang.reflect.AnnotatedElement
import java.lang.reflect.Array as JArray
import java.lang.reflect.Constructor
import java.lang.reflect.Executable
import java.lang.reflect.Field
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import java.nio.ByteBuffer
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.regex.Pattern

/**
 * Splyra Java Bridge（被 Zig JNI 层直接调用）：
 * 负责 ClassLoader 管理、反射重载体适配、API 102 Hook、动态代理与 Application/Activity 自动追踪。
 */
@Keep
object JavaBridge {
    private const val TAG = "Splyra"

    @Volatile
    private var appClassLoader: ClassLoader? = null

    @Volatile
    private var cachedApplication: Application? = null

    @Volatile
    private var cachedAppInfo: ApplicationInfo? = null

    @Volatile
    private var cachedPackageName: String? = null

    @Volatile
    var cachedProcessName: String? = null

    @Volatile
    private var topActivityRef: WeakReference<Activity>? = null

    private val logInitLock = Any()

    @Volatile
    private var logFileReady = false

    private val exitReasonChecked = AtomicBoolean(false)
    private val crashLoggingInProgress = ThreadLocal<Boolean>()

    @Volatile
    private var lastLoggedCrashRef: WeakReference<Throwable>? = null

    const val DEFAULT_MAX_LOG_FILES = 30

    @Volatile
    var maxLogFiles = DEFAULT_MAX_LOG_FILES

    @Volatile
    private var packageReady = false

    @Volatile
    var enableSessionLogFile = true

    @Volatile
    var remotePrefsResolver: ((String) -> android.content.SharedPreferences?)? = null

    private val regexCache = object : LinkedHashMap<String, Pattern>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Pattern>?): Boolean = size > 128
    }

    // ==================== 供 Kotlin 回调进 Zig / Lua 的 JNI 原语 ====================
    @JvmStatic
    external fun nativeInitLogFile(path: String, tzOffsetSec: Int): Boolean

    @JvmStatic
    external fun nativeWriteEmergencyLog(tag: String, text: String)

    @JvmStatic
    external fun nativeWriteSessionLog(priority: Int, tag: String, text: String)

    @JvmStatic
    external fun nativeInvokeHook(hookId: Long, chain: ChainContext): Any?

    @JvmStatic
    external fun nativeInvokeProxy(callbackId: Long, methodName: String, args: Array<Any?>?): Any?

    @JvmStatic
    external fun nativeReleaseCallback(callbackId: Long)

    @JvmStatic
    external fun nativeOnPackageLoaded(
        pkgName: String,
        isFirstPackage: Boolean,
        defaultClassLoader: ClassLoader?,
        appInfo: ApplicationInfo?,
    )

    @JvmStatic
    external fun nativeOnPackageReady(
        pkgName: String,
        isFirstPackage: Boolean,
        classLoader: ClassLoader,
        defaultClassLoader: ClassLoader?,
        appInfo: ApplicationInfo?,
        appComponentFactory: Any?,
    )

    @JvmStatic
    external fun nativeOnSystemServerStarting(classLoader: ClassLoader)

    @JvmStatic
    external fun nativeOnApplicationCreate(app: Application)

    @JvmStatic
    private external fun nativeInvokeMainCallback(callbackId: Int)

    @JvmStatic
    fun postMainCallback(callbackId: Int) {
        val looper = android.os.Looper.getMainLooper()
        if (looper != null) {
            android.os.Handler(looper).post {
                nativeInvokeMainCallback(callbackId)
            }
        }
    }

    @JvmStatic
    fun attachPageActivity(activity: Activity) {
        topActivityRef = WeakReference(activity)
        appClassLoader = activity.classLoader
        cachedApplication = activity.application
        cachedPackageName = activity.packageName
        cachedAppInfo = activity.applicationInfo
        packageReady = true
    }

    @JvmStatic
    fun updateTopActivity(activity: Activity?) {
        topActivityRef = if (activity != null) WeakReference(activity) else null
    }

    @JvmStatic
    fun isModuleUiMode(): Boolean = remotePrefsResolver != null

    @JvmStatic
    fun getRemoteSharedPrefs(name: String): android.content.SharedPreferences? {
        try {
            remotePrefsResolver?.invoke(name)?.let { return it }
        } catch (_: Throwable) {
        }
        try {
            JavaHooker.getRemotePreferences(name)?.let { return it }
        } catch (_: Throwable) {
        }
        return null
    }

    @JvmStatic
    fun getSharedPrefs(name: String): android.content.SharedPreferences? {
        getRemoteSharedPrefs(name)?.let { return it }
        val ctx = getApplication() ?: getTopActivity() ?: return null
        return ctx.getSharedPreferences(name, android.content.Context.MODE_PRIVATE)
    }

    external fun nativeStartPageEngine(apkFd: Int, processName: String, activity: Activity): Boolean

    external fun nativeStartPageEngineBytes(
        codeBytes: ByteArray,
        resBytes: ByteArray?,
        processName: String,
        activity: Activity,
    ): Boolean

    external fun nativeDispatchPageLifecycle(eventName: String, activity: Activity?)

    // ==================== 生命周期接入 ====================

    internal fun onModuleAttached(defaultLoader: ClassLoader?) {
        appClassLoader = defaultLoader ?: Thread.currentThread().contextClassLoader
    }

    internal fun dispatchPackageLoaded(
        packageName: String,
        isFirstPackage: Boolean,
        defaultCl: ClassLoader?,
        appInfo: ApplicationInfo,
    ) {
        if (isFirstPackage) {
            cachedPackageName = packageName
            cachedAppInfo = appInfo
            if (defaultCl != null) {
                appClassLoader = defaultCl
            }
        }
        if (!logFileReady) {
            initSessionLogEarly(cachedProcessName ?: packageName, appInfo)
        }
        try {
            nativeOnPackageLoaded(packageName, isFirstPackage, defaultCl, appInfo)
        } catch (e: UnsatisfiedLinkError) {
            Log.e(TAG, "onPackageLoaded failed: native JNI not bound (libsplyra.so failed to load?)", e)
        }
    }

    internal fun dispatchPackageReady(
        packageName: String,
        isFirstPackage: Boolean,
        loader: ClassLoader,
        defaultCl: ClassLoader?,
        appInfo: ApplicationInfo,
        factory: Any?,
    ) {
        if (isFirstPackage) {
            appClassLoader = loader
            cachedPackageName = packageName
            cachedAppInfo = appInfo
            packageReady = true
        }
        if (!logFileReady) {
            initSessionLogEarly(cachedProcessName ?: packageName, appInfo)
        }
        tryResolveApplicationFallback()?.let { ensureActivityLifecycleTracker(it) }
        try {
            nativeOnPackageReady(
                packageName,
                isFirstPackage,
                loader,
                defaultCl,
                appInfo,
                factory,
            )
        } catch (e: UnsatisfiedLinkError) {
            Log.e(TAG, "onPackageReady failed: native JNI not bound (libsplyra.so failed to load?)", e)
        }
    }

    internal fun dispatchSystemServerStarting(loader: ClassLoader) {
        appClassLoader = loader
        packageReady = true
        try {
            nativeOnSystemServerStarting(loader)
        } catch (e: UnsatisfiedLinkError) {
            Log.e(TAG, "onSystemServerStarting failed: native JNI not bound (libsplyra.so failed to load?)", e)
        }
    }

    internal fun dispatchApplicationCreate(app: Application) {
        try {
            nativeOnApplicationCreate(app)
        } catch (e: UnsatisfiedLinkError) {
            Log.e(TAG, "onApplicationCreate failed: native JNI not bound (libsplyra.so failed to load?)", e)
        }
    }

    @JvmStatic
    fun isPackageReady(): Boolean {
        return packageReady || cachedApplication != null
    }

    internal fun ensureActivityLifecycleTracker(app: Application) {
        initSessionLogFileAsync(app)
        recordPreviousProcessExitAsync(app)
        if (cachedApplication === app) return
        cachedApplication = app
        if (cachedPackageName == null) {
            cachedPackageName = app.packageName
        }
        if (cachedAppInfo == null) {
            cachedAppInfo = app.applicationInfo
        }
        if (appClassLoader == null) {
            appClassLoader = app.classLoader
        }
        try {
            app.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
                override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
                    if (topActivityRef?.get() == null) {
                        topActivityRef = WeakReference(activity)
                    }
                }

                override fun onActivityStarted(activity: Activity) {}

                override fun onActivityResumed(activity: Activity) {
                    topActivityRef = WeakReference(activity)
                    try {
                        com.kulipai.splyra.bridge.ui.UiBridge.onActivityResumed(activity)
                    } catch (_: Throwable) {
                    }
                }

                override fun onActivityPaused(activity: Activity) {}
                override fun onActivityStopped(activity: Activity) {}
                override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}

                override fun onActivityDestroyed(activity: Activity) {
                    if (topActivityRef?.get() === activity) {
                        topActivityRef = null
                    }
                    try {
                        com.kulipai.splyra.bridge.ui.UiBridge.onActivityDestroyed(activity)
                    } catch (_: Throwable) {
                    }
                }
            })
        } catch (t: Throwable) {
            Log.w(TAG, "registerActivityLifecycleCallbacks failed: $t")
        }
    }

    private fun resolveLogDir(app: Application): File? {
        val candidates = ArrayList<File>(4)
        try {
            @Suppress("DEPRECATION")
            app.externalMediaDirs?.forEach { base ->
                if (base != null) candidates.add(File(base, "splyra_logs"))
            }
        } catch (_: Throwable) {
        }
        try {
            app.getExternalFilesDir("splyra_logs")?.let { candidates.add(it) }
        } catch (_: Throwable) {
        }
        try {
            candidates.add(File(app.filesDir, "splyra_logs"))
        } catch (_: Throwable) {
        }

        for (dir in candidates) {
            try {
                if (!dir.exists()) dir.mkdirs()
                if (dir.isDirectory && dir.canWrite()) {
                    try {
                        val nomedia = File(dir, ".nomedia")
                        if (!nomedia.exists()) nomedia.createNewFile()
                    } catch (_: Throwable) {
                    }
                    return dir
                }
            } catch (_: Throwable) {
            }
        }
        return null
    }

    private fun sanitizeSubprocTag(procName: String): String {
        val idx = procName.indexOf(':')
        if (idx < 0 || idx + 1 >= procName.length) return ""
        val sanitized = procName.substring(idx + 1).replace(Regex("[^A-Za-z0-9._-]"), "_")
        return if (sanitized.isNotEmpty()) "_$sanitized" else ""
    }

    private fun currentSubprocTag(): String {
        val procName = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            Application.getProcessName()
        } else {
            cachedProcessName.orEmpty()
        }
        return sanitizeSubprocTag(procName)
    }

    private fun pruneOldLogsAsync(dir: File, limit: Int) {
        if (limit <= 0) return
        Thread({
            try {
                val existing = dir.listFiles { f -> f.isFile && f.name.endsWith(".log") }
                if (existing != null && existing.size > limit) {
                    existing.sortBy { it.lastModified() }
                    val removeCount = existing.size - limit
                    for (i in 0 until removeCount) {
                        try {
                            existing[i].delete()
                        } catch (_: Throwable) {
                        }
                    }
                }
            } catch (_: Throwable) {
            }
        }, "splyra-log-prune").apply {
            isDaemon = true
            start()
        }
    }

    private fun tryOpenSessionLogInDir(dir: File, subprocTag: String): Boolean {
        return try {
            if (!dir.exists()) dir.mkdirs()
            if (!dir.isDirectory || !dir.canWrite()) return false
            try {
                val nomedia = File(dir, ".nomedia")
                if (!nomedia.exists()) nomedia.createNewFile()
            } catch (_: Throwable) {
            }
            val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
            val logFile = File(dir, "${stamp}${subprocTag}_pid${Process.myPid()}.log")
            val tzOffsetSec = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 1000
            val opened = nativeInitLogFile(logFile.absolutePath, tzOffsetSec)
            if (opened) {
                logFileReady = true
                pruneOldLogsAsync(dir, maxLogFiles)
            }
            opened
        } catch (_: Throwable) {
            false
        }
    }

    /**
     * L0: Early synchronous session log initialization before target script execution so crashes
     * during startup / Application.attachBaseContext / Application.onCreate are still captured.
     * Safe to call multiple times: retries only until one sink succeeds, opening at most one file.
     */
    internal fun initSessionLogEarly(processName: String, appInfo: ApplicationInfo? = null) {
        if (!enableSessionLogFile || logFileReady) return
        val mainPkg = processName.substringBefore(":")
        if (mainPkg.isBlank() || mainPkg == "android") return
        val subprocTag = sanitizeSubprocTag(processName)
        synchronized(logInitLock) {
            if (!enableSessionLogFile || logFileReady) return
            val candidates = ArrayList<File>(2)
            candidates.add(File("/storage/emulated/0/Android/media/$mainPkg/splyra_logs"))
            val info = appInfo ?: cachedAppInfo
            info?.dataDir?.takeIf { it.isNotBlank() }?.let {
                candidates.add(File(it, "files/splyra_logs"))
            }
            for (dir in candidates) {
                if (tryOpenSessionLogInDir(dir, subprocTag)) {
                    return
                }
            }
        }
    }

    private fun initSessionLogFileAsync(app: Application) {
        if (!enableSessionLogFile || logFileReady) return
        if (app.packageName == "android") return

        synchronized(logInitLock) {
            if (!enableSessionLogFile || logFileReady) return
            try {
                val dir = resolveLogDir(app) ?: run {
                    Log.w(TAG, "Persistent log disabled: no writable splyra_logs dir for ${app.packageName}")
                    return
                }
                tryOpenSessionLogInDir(dir, currentSubprocTag())
            } catch (t: Throwable) {
                Log.w(TAG, "Failed to initialize persistent session log file: $t")
            }
        }
    }

    /**
     * L1: Read-only uncaught Java exception recorder invoked from an Xposed hook on
     * `Thread.dispatchUncaughtException` (no replacement of `DefaultUncaughtExceptionHandler`).
     * Never throws or swallows the exception.
     */
    internal fun recordUncaughtJavaException(thread: Thread, throwable: Throwable) {
        if (crashLoggingInProgress.get() == true) return
        if (lastLoggedCrashRef?.get() === throwable) return
        crashLoggingInProgress.set(true)
        try {
            lastLoggedCrashRef = WeakReference(throwable)
            val procName = cachedProcessName ?: cachedPackageName ?: ""
            val isMain = try {
                thread === Looper.getMainLooper()?.thread
            } catch (_: Throwable) {
                false
            }
            val stamp = try {
                SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS", Locale.US).format(Date())
            } catch (_: Throwable) {
                "unknown"
            }
            val formatted = CrashLogFormatter.formatJavaCrash(
                pid = Process.myPid(),
                tid = Process.myTid(),
                processName = procName,
                threadName = thread.name.orEmpty(),
                threadId = thread.id,
                isMainThread = isMain,
                throwable = throwable,
                timestamp = stamp,
            )
            try {
                nativeWriteEmergencyLog("SplyraCrash", formatted)
            } catch (_: UnsatisfiedLinkError) {
                Log.e("SplyraCrash", formatted)
            }
        } catch (_: Throwable) {
        } finally {
            crashLoggingInProgress.set(false)
        }
    }

    /**
     * L2: Android 11+ historical exit reason backfill (covers SIGKILL, LMK, ANR, native crash, etc.).
     * Zero-risk observation: reads system history without touching signal handlers or crash chains.
     */
    private fun recordPreviousProcessExitAsync(app: Application) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        if (!enableSessionLogFile || app.packageName == "android") return
        if (!exitReasonChecked.compareAndSet(false, true)) return

        Thread({
            try {
                val am = app.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return@Thread
                val selfPid = Process.myPid()
                val selfProc = Application.getProcessName()
                val reasons = am.getHistoricalProcessExitReasons(app.packageName, 0, 5)
                if (reasons.isNullOrEmpty()) return@Thread
                val prev = reasons.firstOrNull { it.pid != selfPid && it.processName == selfProc }
                    ?: reasons.firstOrNull { it.pid != selfPid }
                    ?: return@Thread
                val stamp = SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS", Locale.US).format(Date(prev.timestamp))
                val summary = CrashLogFormatter.formatPreviousExit(
                    pid = prev.pid,
                    processName = prev.processName,
                    reason = prev.reason,
                    status = prev.status,
                    timestampStr = stamp,
                    pssKb = prev.pss,
                    rssKb = prev.rss,
                    description = prev.description,
                )
                val prio = if (CrashLogFormatter.isAbnormalExitReason(prev.reason)) Log.WARN else Log.INFO
                try {
                    nativeWriteSessionLog(prio, "SplyraExit", summary)
                } catch (_: UnsatisfiedLinkError) {
                    Log.println(prio, "SplyraExit", summary)
                }
            } catch (_: Throwable) {
            }
        }, "splyra-exit-info").apply {
            isDaemon = true
            start()
        }
    }

    @SuppressLint("PrivateApi", "DiscouragedPrivateApi")
    private fun tryResolveApplicationFallback(): Application? {
        cachedApplication?.let { return it }
        return try {
            val atClass = Class.forName("android.app.ActivityThread")
            val app = atClass.getDeclaredMethod("currentApplication").invoke(null) as? Application
            if (app != null) {
                cachedApplication = app
            }
            app
        } catch (_: Throwable) {
            null
        }
    }

    @JvmStatic
    fun getApplication(): Application? {
        return cachedApplication ?: tryResolveApplicationFallback()?.also {
            ensureActivityLifecycleTracker(it)
        }
    }

    @JvmStatic
    fun getApplicationInfo(): ApplicationInfo? {
        return cachedAppInfo ?: getApplication()?.applicationInfo
    }

    @JvmStatic
    fun getPackageName(): String? {
        return cachedPackageName ?: getApplication()?.packageName ?: getApplicationInfo()?.packageName
    }

    @JvmStatic
    fun getApkPath(): String? {
        return getApplicationInfo()?.sourceDir
    }

    @JvmStatic
    fun getTopActivity(): Activity? {
        getApplication()
        val existing = topActivityRef?.get()
        if (existing != null && !existing.isFinishing && !existing.isDestroyed) {
            return existing
        }
        // 兜底：通过 ActivityThread.mActivities 获取当前非 paused Activity
        return try {
            val atClass = Class.forName("android.app.ActivityThread")
            val thread = atClass.getDeclaredMethod("currentActivityThread").invoke(null) ?: return null
            val activitiesField = atClass.getDeclaredField("mActivities")
            activitiesField.isAccessible = true
            val map = activitiesField.get(thread) as? Map<*, *> ?: return null
            for (record in map.values) {
                if (record == null) continue
                val recCls = record.javaClass
                val pausedField = recCls.getDeclaredField("paused").apply { isAccessible = true }
                if (!pausedField.getBoolean(record)) {
                    val actField = recCls.getDeclaredField("activity").apply { isAccessible = true }
                    val act = actField.get(record) as? Activity
                    if (act != null && !act.isFinishing && !act.isDestroyed) {
                        topActivityRef = WeakReference(act)
                        return act
                    }
                }
            }
            null
        } catch (_: Throwable) {
            null
        }
    }

    // ==================== ClassLoader & Dex ====================

    @JvmStatic
    fun getAppClassLoader(): ClassLoader {
        appClassLoader?.let { return it }
        getApplication()?.classLoader?.let {
            appClassLoader = it
            return it
        }
        return Thread.currentThread().contextClassLoader ?: JavaBridge::class.java.classLoader!!
    }

    @JvmStatic
    fun setAppClassLoader(loader: ClassLoader) {
        appClassLoader = loader
    }

    @JvmStatic
    fun collectFallbackClassLoaders(): Array<ClassLoader> {
        val seen = java.util.IdentityHashMap<ClassLoader, Boolean>()
        val result = ArrayList<ClassLoader>()

        fun addChain(start: ClassLoader?) {
            var cur = start
            while (cur != null) {
                if (!seen.containsKey(cur)) {
                    seen[cur] = true
                    result.add(cur)
                }
                cur = runCatching { cur.parent }.getOrNull()
            }
        }

        addChain(runCatching { getAppClassLoader() }.getOrNull())
        addChain(runCatching { getApplication()?.classLoader }.getOrNull())
        addChain(runCatching { getTopActivity()?.classLoader }.getOrNull())
        addChain(runCatching { Thread.currentThread().contextClassLoader }.getOrNull())
        addChain(runCatching { ClassLoader.getSystemClassLoader() }.getOrNull())

        runCatching {
            val atClass = Class.forName("android.app.ActivityThread")
            val thread = atClass.getDeclaredMethod("currentActivityThread").invoke(null)
            if (thread != null) {
                for (fieldName in arrayOf("mPackages", "mResourcePackages")) {
                    val pkgField = runCatching {
                        atClass.getDeclaredField(fieldName).apply { isAccessible = true }
                    }.getOrNull() ?: continue
                    val map = pkgField.get(thread) as? Map<*, *> ?: continue
                    for (entry in map.values) {
                        val loadedApk = (entry as? WeakReference<*>)?.get() ?: continue
                        val cl = runCatching {
                            loadedApk.javaClass.getDeclaredMethod("getClassLoader").apply { isAccessible = true }
                                .invoke(loadedApk) as? ClassLoader
                        }.getOrNull()
                        addChain(cl)
                    }
                }
            }
        }

        return result.toTypedArray()
    }

    @JvmStatic
    fun loadDex(dexPath: String, optDir: String?): ClassLoader {
        return loadDexWithParent(dexPath, optDir, null, null)
    }

    @JvmStatic
    fun loadDexWithParent(
        dexPath: String,
        optDir: String?,
        nativeLibDir: String?,
        parent: ClassLoader?,
    ): ClassLoader {
        // Android 14+ (API 34–36) DCL 强制要求外部 dex 文件只读
        try {
            val f = File(dexPath)
            if (f.exists() && f.canWrite()) {
                f.setWritable(false, false)
                f.setReadable(true, false)
            }
        } catch (_: Throwable) {
        }
        val optimized = optDir
            ?: getApplication()?.codeCacheDir?.absolutePath
            ?: getApplicationInfo()?.dataDir?.let { "$it/code_cache" }
        return DexClassLoader(dexPath, optimized, nativeLibDir, parent ?: getAppClassLoader())
    }

    @JvmStatic
    fun loadDexBytes(dexBytes: ByteArray, parent: ClassLoader?): ClassLoader {
        return InMemoryDexClassLoader(ByteBuffer.wrap(dexBytes), parent ?: getAppClassLoader())
    }

    @JvmStatic
    fun byteBufferRemaining(buf: ByteBuffer): Int {
        return buf.remaining()
    }

    @JvmStatic
    fun copyByteBufferBytes(buf: ByteBuffer, offset: Int, length: Int): ByteArray {
        val dup = buf.duplicate()
        val avail = dup.remaining()
        if (avail <= 0) return ByteArray(0)
        val start = offset.coerceIn(0, avail)
        val maxLen = avail - start
        val count = if (length < 0) maxLen else length.coerceIn(0, maxLen)
        if (count <= 0) return ByteArray(0)
        dup.position(dup.position() + start)
        val out = ByteArray(count)
        dup.get(out)
        return out
    }

    // ==================== 类、方法、字段反射 ====================

    private fun safeDeclaredMethods(cls: Class<*>): Array<Method> {
        return try {
            cls.declaredMethods
        } catch (e: LinkageError) {
            Log.w(TAG, "declaredMethods skipped for ${cls.name}: ${e.javaClass.simpleName}: ${e.message}")
            emptyArray()
        }
    }

    private fun safeDeclaredFields(cls: Class<*>): Array<Field> {
        return try {
            cls.declaredFields
        } catch (e: LinkageError) {
            Log.w(TAG, "declaredFields skipped for ${cls.name}: ${e.javaClass.simpleName}: ${e.message}")
            emptyArray()
        }
    }

    private fun safeDeclaredConstructors(cls: Class<*>): Array<Constructor<*>> {
        return try {
            cls.declaredConstructors
        } catch (e: LinkageError) {
            Log.w(TAG, "declaredConstructors skipped for ${cls.name}: ${e.javaClass.simpleName}: ${e.message}")
            emptyArray()
        }
    }

    @JvmStatic
    fun findClass(name: String, loader: ClassLoader?): Class<*> {
        return TypeCodec.resolveClass(name, loader)
    }

    @JvmStatic
    fun tryFindClass(name: String, loader: ClassLoader?): Class<*>? {
        return TypeCodec.tryResolveClass(name, loader)
    }

    @JvmStatic
    fun hasMethodNamed(cls: Class<*>, name: String): Boolean {
        var cur: Class<*>? = cls
        while (cur != null) {
            for (m in safeDeclaredMethods(cur)) {
                if (m.name == name) return true
            }
            cur = cur.superclass
        }
        return false
    }

    @JvmStatic
    fun findField(cls: Class<*>, name: String): Field? {
        var cur: Class<*>? = cls
        while (cur != null) {
            try {
                val f = cur.getDeclaredField(name)
                f.isAccessible = true
                return f
            } catch (_: NoSuchFieldException) {
            }
            cur = cur.superclass
        }
        return null
    }

    @JvmStatic
    fun findNestedClass(cls: Class<*>, simpleName: String): Class<*>? {
        val fqcn = "${cls.name}\$$simpleName"
        return TypeCodec.tryResolveClass(fqcn, cls.classLoader)
    }

    @JvmStatic
    fun getClassMethods(
        cls: Class<*>,
        nameFilter: String?,
        retFilter: String?,
        paramCountFilter: Int,
        staticFilter: Int,
    ): Array<Method> {
        val list = ArrayList<Method>()
        for (m in safeDeclaredMethods(cls)) {
            if (nameFilter != null && m.name != nameFilter) continue
            if (paramCountFilter >= 0 && m.parameterCount != paramCountFilter) continue
            if (staticFilter >= 0) {
                val isStat = Modifier.isStatic(m.modifiers)
                if ((staticFilter == 1) != isStat) continue
            }
            if (retFilter != null) {
                val rname = m.returnType.name
                val rsimple = m.returnType.simpleName
                if (rname != retFilter && rsimple != retFilter) continue
            }
            m.isAccessible = true
            list.add(m)
        }
        return list.toTypedArray()
    }

    @JvmStatic
    fun getClassConstructors(cls: Class<*>): Array<Constructor<*>> {
        val arr = safeDeclaredConstructors(cls)
        for (c in arr) c.isAccessible = true
        return arr
    }

    @JvmStatic
    fun getClassFields(
        cls: Class<*>,
        nameFilter: String?,
        typeFilter: String?,
        staticFilter: Int,
    ): Array<Field> {
        val list = ArrayList<Field>()
        for (f in safeDeclaredFields(cls)) {
            if (nameFilter != null && f.name != nameFilter) continue
            if (staticFilter >= 0) {
                val isStat = Modifier.isStatic(f.modifiers)
                if ((staticFilter == 1) != isStat) continue
            }
            if (typeFilter != null) {
                val tname = f.type.name
                val tsimple = f.type.simpleName
                if (tname != typeFilter && tsimple != typeFilter) continue
            }
            f.isAccessible = true
            list.add(f)
        }
        return list.toTypedArray()
    }

    private fun collectClassHierarchy(cls: Class<*>, scope: Int): List<Class<*>> {
        if (scope <= 0) return listOf(cls)
        val visited = LinkedHashSet<Class<*>>()
        val superChain = ArrayList<Class<*>>()
        var cur: Class<*>? = cls
        while (cur != null) {
            if (visited.add(cur)) {
                superChain.add(cur)
            }
            cur = try {
                cur.superclass
            } catch (_: LinkageError) {
                break
            }
        }
        if (scope == 1) return superChain

        val queue = ArrayDeque<Class<*>>()
        for (c in superChain) {
            val ifaces = try {
                c.interfaces
            } catch (_: LinkageError) {
                continue
            }
            for (iface in ifaces) {
                if (visited.add(iface)) {
                    queue.addLast(iface)
                }
            }
        }
        val out = ArrayList<Class<*>>(superChain.size + queue.size)
        out.addAll(superChain)
        while (queue.isNotEmpty()) {
            val iface = queue.removeFirst()
            out.add(iface)
            val parents = try {
                iface.interfaces
            } catch (_: LinkageError) {
                continue
            }
            for (p in parents) {
                if (visited.add(p)) {
                    queue.addLast(p)
                }
            }
        }
        return out
    }

    @JvmStatic
    fun getClassMethodsInScope(cls: Class<*>, scope: Int): Array<Method> {
        val list = ArrayList<Method>()
        for (c in collectClassHierarchy(cls, scope)) {
            for (m in safeDeclaredMethods(c)) {
                runCatching { m.isAccessible = true }
                list.add(m)
            }
        }
        return list.toTypedArray()
    }

    @JvmStatic
    fun getClassFieldsInScope(cls: Class<*>, scope: Int): Array<Field> {
        val list = ArrayList<Field>()
        for (c in collectClassHierarchy(cls, scope)) {
            for (f in safeDeclaredFields(c)) {
                runCatching { f.isAccessible = true }
                list.add(f)
            }
        }
        return list.toTypedArray()
    }

    @JvmStatic
    fun getClassSuperChain(cls: Class<*>): Array<Class<*>> {
        val list = ArrayList<Class<*>>()
        var cur: Class<*>? = try {
            cls.superclass
        } catch (_: LinkageError) {
            null
        }
        while (cur != null) {
            list.add(cur)
            cur = try {
                cur.superclass
            } catch (_: LinkageError) {
                null
            }
        }
        return list.toTypedArray()
    }

    @JvmStatic
    fun getClassInterfaces(cls: Class<*>): Array<Class<*>> {
        val visited = LinkedHashSet<Class<*>>()
        val queue = ArrayDeque<Class<*>>()
        var cur: Class<*>? = cls
        while (cur != null) {
            val ifaces = try {
                cur.interfaces
            } catch (_: LinkageError) {
                null
            }
            if (ifaces != null) {
                for (iface in ifaces) {
                    if (visited.add(iface)) {
                        queue.addLast(iface)
                    }
                }
            }
            cur = try {
                cur.superclass
            } catch (_: LinkageError) {
                null
            }
        }
        val out = ArrayList<Class<*>>(queue.size)
        while (queue.isNotEmpty()) {
            val iface = queue.removeFirst()
            out.add(iface)
            val parents = try {
                iface.interfaces
            } catch (_: LinkageError) {
                continue
            }
            for (p in parents) {
                if (visited.add(p)) {
                    queue.addLast(p)
                }
            }
        }
        return out.toTypedArray()
    }

    @JvmStatic
    fun getAnnotations(elem: AnnotatedElement): Array<String> {
        val anns = try {
            elem.annotations
        } catch (_: Throwable) {
            try {
                elem.declaredAnnotations
            } catch (_: Throwable) {
                return emptyArray()
            }
        }
        val out = ArrayList<String>(anns.size)
        for (a in anns) {
            try {
                out.add(a.annotationClass.java.name)
            } catch (_: Throwable) {
            }
        }
        return out.toTypedArray()
    }

    @JvmStatic
    fun regexMatches(pattern: String, input: String): Boolean {
        val compiled = synchronized(regexCache) {
            regexCache.getOrPut(pattern) { Pattern.compile(pattern) }
        }
        return compiled.matcher(input).find()
    }

    @JvmStatic
    fun resolveMethodOverload(
        cls: Class<*>,
        name: String,
        typeNames: Array<String>,
        loader: ClassLoader?,
    ): Executable {
        val expected = Array(typeNames.size) { i ->
            TypeCodec.resolveClass(typeNames[i], loader ?: cls.classLoader)
        }
        if (name == "\$init") {
            val ctors = safeDeclaredConstructors(cls)
            for (c in ctors) {
                if (c.parameterTypes.contentEquals(expected)) {
                    c.isAccessible = true
                    return c
                }
            }
            val avail = ctors.joinToString("; ") { c ->
                c.parameterTypes.joinToString(", ") { it.simpleName }
            }
            throw NoSuchMethodException("Constructor ${cls.name}(${typeNames.joinToString(", ")}) not found. Available: [$avail]")
        }

        var cur: Class<*>? = cls
        while (cur != null) {
            for (m in safeDeclaredMethods(cur)) {
                if (m.name == name && m.parameterTypes.contentEquals(expected)) {
                    m.isAccessible = true
                    return m
                }
            }
            cur = cur.superclass
        }
        val avail = collectMethodsNamed(cls, name).joinToString("; ") { m ->
            m.parameterTypes.joinToString(", ") { it.simpleName }
        }
        throw NoSuchMethodException("Method ${cls.name}.$name(${typeNames.joinToString(", ")}) not found. Available: [$avail]")
    }

    private fun collectMethodsNamed(cls: Class<*>, name: String, includeSuper: Boolean = true): List<Method> {
        val out = ArrayList<Method>()
        var cur: Class<*>? = cls
        while (cur != null) {
            for (m in safeDeclaredMethods(cur)) {
                if (m.name == name) {
                    m.isAccessible = true
                    out.add(m)
                }
            }
            if (!includeSuper) break
            cur = cur.superclass
        }
        return out
    }

    @JvmStatic
    fun newInstance(cls: Class<*>, rawArgs: Array<Any?>?): Any {
        val args = rawArgs ?: emptyArray()
        val ctors = safeDeclaredConstructors(cls)
        var best: Constructor<*>? = null
        var bestScore = -1
        for (c in ctors) {
            val s = TypeCodec.matchScore(c.parameterTypes, c.isVarArgs, args)
            if (s > bestScore) {
                bestScore = s
                best = c
            }
        }
        if (best == null) {
            val sigs = ctors.joinToString("; ") { c -> c.parameterTypes.joinToString(", ") { it.simpleName } }
            throw NoSuchMethodException("No matching constructor on ${cls.name} for ${args.size} arg(s). Available: [$sigs]")
        }
        best.isAccessible = true
        val coerced = TypeCodec.coerceArgs(best.parameterTypes, best.isVarArgs, args)
        return try {
            best.newInstance(*coerced)
        } catch (e: InvocationTargetException) {
            throw (e.targetException ?: e)
        }
    }

    @JvmStatic
    fun invokeMethod(
        target: Any?,
        cls: Class<*>,
        name: String,
        rawArgs: Array<Any?>?,
        strictStatic: Boolean,
    ): Any? {
        val args = rawArgs ?: emptyArray()
        val candidates = collectMethodsNamed(cls, name, includeSuper = true)
        var best: Method? = null
        var bestScore = -1
        for (m in candidates) {
            if (strictStatic && !Modifier.isStatic(m.modifiers)) continue
            val s = TypeCodec.matchScore(m.parameterTypes, m.isVarArgs, args)
            if (s > bestScore) {
                bestScore = s
                best = m
            }
        }
        if (best == null) {
            val sigs = candidates.joinToString("; ") { m -> m.parameterTypes.joinToString(", ") { it.simpleName } }
            throw NoSuchMethodException("No matching method ${cls.name}.$name for ${args.size} arg(s). Available: [$sigs]")
        }
        val coerced = TypeCodec.coerceArgs(best.parameterTypes, best.isVarArgs, args)
        return try {
            best.invoke(if (Modifier.isStatic(best.modifiers)) null else target, *coerced)
        } catch (e: InvocationTargetException) {
            throw (e.targetException ?: e)
        }
    }

    @JvmStatic
    fun invokeExactMethod(exec: Executable, target: Any?, rawArgs: Array<Any?>?): Any? {
        exec.isAccessible = true
        val args = rawArgs ?: emptyArray()
        val coerced = TypeCodec.coerceArgs(exec.parameterTypes, exec.isVarArgs, args)
        return try {
            when (exec) {
                is Method -> exec.invoke(if (Modifier.isStatic(exec.modifiers)) null else target, *coerced)
                is Constructor<*> -> {
                    if (target != null) {
                        throw IllegalArgumentException("Use Cls(...) to invoke constructors")
                    }
                    exec.newInstance(*coerced)
                }
                else -> throw IllegalArgumentException("Unsupported executable: $exec")
            }
        } catch (e: InvocationTargetException) {
            throw (e.targetException ?: e)
        }
    }

    @JvmStatic
    fun getFieldValue(field: Field, target: Any?): Any? {
        field.isAccessible = true
        return field.get(if (Modifier.isStatic(field.modifiers)) null else target)
    }

    @JvmStatic
    fun setFieldValue(field: Field, target: Any?, value: Any?) {
        field.isAccessible = true
        val coerced = TypeCodec.coerceValue(value, field.type)
        field.set(if (Modifier.isStatic(field.modifiers)) null else target, coerced)
    }

    @JvmStatic
    fun dumpFields(target: Any): Array<Any?> {
        val out = ArrayList<Any?>()
        val seen = HashSet<String>()
        var cur: Class<*>? = target.javaClass
        while (cur != null && cur != Any::class.java) {
            for (f in safeDeclaredFields(cur)) {
                if (Modifier.isStatic(f.modifiers)) continue
                if (!seen.add(f.name)) continue
                f.isAccessible = true
                out.add(f.name)
                val v = try {
                    f.get(target)
                } catch (t: Throwable) {
                    "<error: $t>"
                }
                out.add(v)
            }
            cur = cur.superclass
        }
        return out.toTypedArray()
    }

    @JvmStatic
    fun describeExecutable(exec: Executable): Array<Any?> {
        val isCtor = exec is Constructor<*>
        val name = if (isCtor) "\$init" else (exec as Method).name
        val retName = if (isCtor) exec.declaringClass.name else (exec as Method).returnType.name
        val mods = exec.modifiers
        val isStat = !isCtor && Modifier.isStatic(mods)
        val ptypes = exec.parameterTypes
        val out = arrayOfNulls<Any?>(6 + ptypes.size)
        out[0] = name
        out[1] = retName
        out[2] = mods
        out[3] = isStat
        out[4] = isCtor
        out[5] = exec.declaringClass
        for (i in ptypes.indices) {
            out[6 + i] = ptypes[i].name
        }
        return out
    }

    @JvmStatic
    fun describeField(f: Field): Array<Any?> {
        return arrayOf(
            f.name,
            f.type.name,
            f.modifiers,
            Modifier.isStatic(f.modifiers),
            f.declaringClass,
        )
    }

    // ==================== Array / Collection / Proxy / Stack ====================

    @JvmStatic
    fun newArray(typeName: String, len: Int, initItems: Array<Any?>?): Any {
        val comp = TypeCodec.resolveClass(typeName, null)
        if (initItems != null) {
            val arr = JArray.newInstance(comp, initItems.size)
            for (i in initItems.indices) {
                JArray.set(arr, i, TypeCodec.coerceValue(initItems[i], comp))
            }
            return arr
        }
        return JArray.newInstance(comp, len)
    }

    @JvmStatic
    fun arrayLength(obj: Any): Int {
        if (obj.javaClass.isArray) return JArray.getLength(obj)
        return when (obj) {
            is Collection<*> -> obj.size
            is Map<*, *> -> obj.size
            is CharSequence -> obj.length
            else -> throw IllegalArgumentException("Object of type ${obj.javaClass.name} has no length (#)")
        }
    }

    @JvmStatic
    fun collectionGet(obj: Any, key: Any?): Any? {
        if (obj.javaClass.isArray) {
            val idx = (key as? Number)?.toInt() ?: throw IllegalArgumentException("Array index must be a number")
            return JArray.get(obj, idx)
        }
        if (obj is List<*> && key is Number) {
            return obj[key.toInt()]
        }
        if (obj is Map<*, *>) {
            return obj[key]
        }
        throw IllegalArgumentException("Object ${obj.javaClass.name} is not indexable")
    }

    @JvmStatic
    @Suppress("UNCHECKED_CAST")
    fun collectionSet(obj: Any, key: Any?, value: Any?) {
        if (obj.javaClass.isArray) {
            val idx = (key as? Number)?.toInt() ?: throw IllegalArgumentException("Array index must be a number")
            val comp = obj.javaClass.componentType ?: Any::class.java
            JArray.set(obj, idx, TypeCodec.coerceValue(value, comp))
            return
        }
        if (obj is MutableList<*> && key is Number) {
            (obj as MutableList<Any?>)[key.toInt()] = value
            return
        }
        if (obj is MutableMap<*, *>) {
            (obj as MutableMap<Any?, Any?>)[key] = value
            return
        }
        throw IllegalArgumentException("Object ${obj.javaClass.name} does not support index assignment")
    }

    @JvmStatic
    fun createProxy(
        loader: ClassLoader?,
        ifaceNames: Array<String>,
        handlerKeys: Array<String>?,
        handlerFns: Array<LuaFunctionRef>?,
        samFallback: LuaFunctionRef?,
    ): Any {
        val targetLoader = loader ?: getAppClassLoader()
        val ifaces = Array(ifaceNames.size) { i ->
            val cls = TypeCodec.resolveClass(ifaceNames[i], targetLoader)
            if (!cls.isInterface) throw IllegalArgumentException("${cls.name} is not an interface")
            cls
        }
        val map = HashMap<String, LuaFunctionRef>()
        if (handlerKeys != null && handlerFns != null) {
            val n = minOf(handlerKeys.size, handlerFns.size)
            for (i in 0 until n) {
                map[handlerKeys[i]] = handlerFns[i]
            }
        }
        return TypeCodec.createProxyInstance(ifaces, targetLoader, map, samFallback)
    }

    @JvmStatic
    fun getBacktrace(): Array<String> {
        val trace = Thread.currentThread().stackTrace
        // 跳过 getStackTrace / getBacktrace 等框架内部前几帧
        val out = ArrayList<String>(trace.size)
        var skipping = true
        for (ste in trace) {
            val cls = ste.className
            if (skipping) {
                if (cls == "dalvik.system.VMStack" ||
                    cls == "java.lang.Thread" ||
                    cls.startsWith("com.kulipai.splyra.bridge.")
                ) {
                    continue
                }
                skipping = false
            }
            out.add(ste.toString())
        }
        return out.toTypedArray()
    }

    @JvmStatic
    fun backtraceLog(tag: String) {
        val frames = getBacktrace()
        val sb = StringBuilder("Java Backtrace (").append(frames.size).append(" frames):")
        for (f in frames) {
            sb.append("\n  at ").append(f)
        }
        Log.i(tag.ifEmpty { TAG }, sb.toString())
    }

    @JvmStatic
    fun xposedInfo(): Array<Any?>? {
        return try {
            JavaHooker.xposedInfo()
        } catch (_: Throwable) {
            null
        }
    }

    // ==================== Hook / Deoptimize / Origin ====================

    @JvmStatic
    fun hookExecutable(
        exec: Executable,
        hookId: Long,
        priority: Int,
        exceptionMode: String?,
        hookTagId: String?,
    ): Any {
        return JavaHooker.installHook(exec, hookId, priority, exceptionMode, hookTagId)
    }

    @JvmStatic
    fun unhookHandle(handle: Any) {
        JavaHooker.unhook(handle)
    }

    @JvmStatic
    fun replaceHookHandle(handle: Any, newHookId: Long): Any {
        return JavaHooker.replaceHookAny(handle, newHookId)
    }

    @JvmStatic
    fun deoptimizeExecutable(exec: Executable): Boolean {
        return JavaHooker.deoptimize(exec)
    }

    @JvmStatic
    fun invokeOrigin(exec: Executable, target: Any?, rawArgs: Array<Any?>?): Any? {
        return JavaHooker.invokeOrigin(exec, target, rawArgs)
    }

    @JvmStatic
    fun newTypedValue(kind: String, value: Any?): TypedValue {
        return TypedValue(kind, value)
    }

    @JvmStatic
    fun isInstance(cls: Class<*>, obj: Any?): Boolean {
        return obj != null && cls.isInstance(obj)
    }

    @JvmStatic
    fun objectToString(obj: Any?): String {
        return obj?.toString() ?: "null"
    }

    // ==================== Non-virtual (callSuper) 与 View 树导出 ====================

    private fun jvmTypeCode(cls: Class<*>): Char = when (cls) {
        Void.TYPE -> 'V'
        java.lang.Boolean.TYPE -> 'Z'
        java.lang.Byte.TYPE -> 'B'
        java.lang.Character.TYPE -> 'C'
        java.lang.Short.TYPE -> 'S'
        Integer.TYPE -> 'I'
        java.lang.Long.TYPE -> 'J'
        java.lang.Float.TYPE -> 'F'
        java.lang.Double.TYPE -> 'D'
        else -> 'L'
    }

    private fun buildParamCodes(types: Array<Class<*>>): String {
        if (types.isEmpty()) return ""
        val sb = StringBuilder(types.size)
        for (t in types) sb.append(jvmTypeCode(t))
        return sb.toString()
    }

    @JvmStatic
    fun resolveSuperCall(
        target: Any,
        superCls: Class<*>?,
        methodName: String,
        rawArgs: Array<Any?>?,
    ): Array<Any?> {
        val baseCls = superCls ?: target.javaClass.superclass
            ?: throw NoSuchMethodException("${target.javaClass.name} has no superclass")
        if (!baseCls.isInstance(target)) {
            throw IllegalArgumentException("${target.javaClass.name} is not an instance of ${baseCls.name}")
        }
        val args = rawArgs ?: emptyArray()
        val candidates = ArrayList<Method>()
        var cur: Class<*>? = baseCls
        while (cur != null) {
            for (m in safeDeclaredMethods(cur)) {
                val mods = m.modifiers
                if (m.name == methodName && !Modifier.isStatic(mods) && !Modifier.isAbstract(mods)) {
                    candidates.add(m)
                }
            }
            cur = cur.superclass
        }
        var best: Method? = null
        var bestScore = -1
        for (m in candidates) {
            val s = TypeCodec.matchScore(m.parameterTypes, m.isVarArgs, args)
            if (s > bestScore) {
                bestScore = s
                best = m
            }
        }
        if (best == null) {
            val sigs = candidates.joinToString("; ") { m ->
                m.parameterTypes.joinToString(", ") { it.simpleName }
            }
            throw NoSuchMethodException("No matching non-virtual method ${baseCls.name}.$methodName for ${args.size} arg(s). Available: [$sigs]")
        }
        best.isAccessible = true
        val coerced = TypeCodec.coerceArgs(best.parameterTypes, best.isVarArgs, args)
        return arrayOf(
            best,
            best.declaringClass,
            jvmTypeCode(best.returnType).toString(),
            buildParamCodes(best.parameterTypes),
            coerced,
        )
    }

    @JvmStatic
    fun prepareExactNonvirtualCall(
        exec: Executable,
        target: Any,
        rawArgs: Array<Any?>?,
    ): Array<Any?> {
        if (exec !is Method) {
            throw IllegalArgumentException("callSuper only supports methods, got $exec")
        }
        val mods = exec.modifiers
        if (Modifier.isStatic(mods)) {
            throw IllegalArgumentException("callSuper cannot be used on static method ${exec.declaringClass.name}.${exec.name}")
        }
        if (Modifier.isAbstract(mods)) {
            throw IllegalArgumentException("callSuper cannot be used on abstract method ${exec.declaringClass.name}.${exec.name}")
        }
        if (!exec.declaringClass.isInstance(target)) {
            throw IllegalArgumentException("${target.javaClass.name} is not an instance of ${exec.declaringClass.name}")
        }
        exec.isAccessible = true
        val args = rawArgs ?: emptyArray()
        val coerced = TypeCodec.coerceArgs(exec.parameterTypes, exec.isVarArgs, args)
        return arrayOf(
            exec,
            exec.declaringClass,
            jvmTypeCode(exec.returnType).toString(),
            buildParamCodes(exec.parameterTypes),
            coerced,
        )
    }

    private object ViewReflectCache {
        val listenerInfoField: Field? by lazy {
            runCatching { View::class.java.getDeclaredField("mListenerInfo").apply { isAccessible = true } }.getOrNull()
        }
        val listenerClass: Class<*>? by lazy {
            listenerInfoField?.type ?: runCatching { Class.forName("android.view.View\$ListenerInfo") }.getOrNull()
        }
        val onClickField: Field? by lazy {
            runCatching { listenerClass?.getDeclaredField("mOnClickListener")?.apply { isAccessible = true } }.getOrNull()
        }
        val onLongClickField: Field? by lazy {
            runCatching { listenerClass?.getDeclaredField("mOnLongClickListener")?.apply { isAccessible = true } }.getOrNull()
        }
        val onTouchField: Field? by lazy {
            runCatching { listenerClass?.getDeclaredField("mOnTouchListener")?.apply { isAccessible = true } }.getOrNull()
        }
        val onFocusField: Field? by lazy {
            runCatching { listenerClass?.getDeclaredField("mOnFocusChangeListener")?.apply { isAccessible = true } }.getOrNull()
        }
        val checkedListenerField: Field? by lazy {
            runCatching { CompoundButton::class.java.getDeclaredField("mOnCheckedChangeListener").apply { isAccessible = true } }.getOrNull()
        }
    }

    private fun isOwnSplyraView(view: View): Boolean {
        if (runCatching { com.kulipai.splyra.bridge.ui.UiBridge.isOwnOverlayHost(view) }.getOrDefault(false)) {
            return true
        }
        return view.javaClass.name.startsWith("com.kulipai.splyra.")
    }

    private fun listWindowManagerViews(): List<View> {
        return runCatching {
            val wmgCls = Class.forName("android.view.WindowManagerGlobal")
            val getInst = wmgCls.getDeclaredMethod("getInstance").apply { isAccessible = true }
            val wmg = getInst.invoke(null) ?: return emptyList()
            val mViewsField = wmgCls.getDeclaredField("mViews").apply { isAccessible = true }
            val raw = mViewsField.get(wmg)
            val list = ArrayList<View>()
            when (raw) {
                is List<*> -> for (item in raw) {
                    if (item is View && !isOwnSplyraView(item)) list.add(item)
                }
                is Array<*> -> for (item in raw) {
                    if (item is View && !isOwnSplyraView(item)) list.add(item)
                }
            }
            list
        }.getOrDefault(emptyList())
    }

    private fun formatShortText(cs: CharSequence?): String? {
        if (cs == null) return null
        val s = cs.toString()
        if (s.isEmpty()) return null
        val sb = StringBuilder(minOf(s.length, 64))
        for (ch in s) {
            if (sb.length >= 60) {
                sb.append("...")
                break
            }
            when (ch) {
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                '"' -> sb.append("\\\"")
                else -> sb.append(ch)
            }
        }
        return sb.toString()
    }

    private fun formatViewNodeLine(view: View, fullNames: Boolean): String {
        val sb = StringBuilder(96)
        val clsName = view.javaClass.name
        val isStdWidget = clsName.startsWith("android.widget.") ||
            clsName.startsWith("android.view.") ||
            clsName.startsWith("com.android.internal.") ||
            clsName.startsWith("androidx.")
        sb.append(if (fullNames || !isStdWidget) clsName else view.javaClass.simpleName.ifEmpty { clsName })

        if (view.id != View.NO_ID) {
            val idStr = runCatching { "R.id.${view.resources.getResourceEntryName(view.id)}" }
                .getOrElse { "0x${Integer.toHexString(view.id)}" }
            sb.append(" id=").append(idStr)
        }

        val vis = when (view.visibility) {
            View.VISIBLE -> "V"
            View.INVISIBLE -> "I"
            else -> "G"
        }
        sb.append(' ').append(vis)

        runCatching {
            val loc = IntArray(2)
            view.getLocationOnScreen(loc)
            sb.append(" [").append(loc[0]).append(',').append(loc[1])
                .append(' ').append(view.width).append('x').append(view.height).append(']')
        }

        if (!view.isEnabled) sb.append(" disabled")

        if (view is TextView) {
            formatShortText(runCatching { view.text }.getOrNull())?.let {
                sb.append(" text=\"").append(it).append('"')
            }
            formatShortText(runCatching { view.hint }.getOrNull())?.let {
                sb.append(" hint=\"").append(it).append('"')
            }
        }
        formatShortText(runCatching { view.contentDescription }.getOrNull())?.let {
            sb.append(" desc=\"").append(it).append('"')
        }

        runCatching {
            val li = ViewReflectCache.listenerInfoField?.get(view)
            if (li != null) {
                ViewReflectCache.onClickField?.get(li)?.let {
                    sb.append(" onClick=").append(it.javaClass.name)
                }
                ViewReflectCache.onLongClickField?.get(li)?.let {
                    sb.append(" onLongClick=").append(it.javaClass.name)
                }
                ViewReflectCache.onTouchField?.get(li)?.let {
                    sb.append(" onTouch=").append(it.javaClass.name)
                }
                ViewReflectCache.onFocusField?.get(li)?.let {
                    sb.append(" onFocus=").append(it.javaClass.name)
                }
            }
        }
        if (view is CompoundButton) {
            runCatching { ViewReflectCache.checkedListenerField?.get(view) }.getOrNull()?.let {
                sb.append(" onChecked=").append(it.javaClass.name)
            }
        }
        if (view is AdapterView<*>) {
            runCatching { view.onItemClickListener }.getOrNull()?.let {
                sb.append(" onItemClick=").append(it.javaClass.name)
            }
        }

        return sb.toString()
    }

    private data class ViewTreeNode(
        val line: String,
        val children: MutableList<ViewTreeNode> = ArrayList(),
        var keep: Boolean = true,
    )

    private fun buildViewTreeNode(
        view: View,
        depth: Int,
        maxDepth: Int,
        visibleOnly: Boolean,
        fullNames: Boolean,
        counter: IntArray,
    ): ViewTreeNode? {
        if (isOwnSplyraView(view)) return null
        if (visibleOnly && view.visibility != View.VISIBLE) return null
        counter[0]++
        val node = ViewTreeNode(formatViewNodeLine(view, fullNames))
        if (depth < maxDepth && view is ViewGroup) {
            val childCount = runCatching { view.childCount }.getOrDefault(0)
            for (i in 0 until childCount) {
                val child = runCatching { view.getChildAt(i) }.getOrNull() ?: continue
                buildViewTreeNode(child, depth + 1, maxDepth, visibleOnly, fullNames, counter)?.let {
                    node.children.add(it)
                }
            }
        }
        return node
    }

    private fun markFilterMatches(node: ViewTreeNode, needleLower: String): Boolean {
        val selfMatched = node.line.lowercase(Locale.ROOT).contains(needleLower)
        var childMatched = false
        for (c in node.children) {
            if (markFilterMatches(c, needleLower)) childMatched = true
        }
        node.keep = selfMatched || childMatched
        return node.keep
    }

    private fun appendRenderedTree(node: ViewTreeNode, prefix: String, isLast: Boolean, isRoot: Boolean, sb: StringBuilder) {
        if (!node.keep) return
        if (isRoot) {
            sb.append(node.line).append('\n')
        } else {
            sb.append(prefix).append(if (isLast) "└─ " else "├─ ").append(node.line).append('\n')
        }
        val visibleChildren = node.children.filter { it.keep }
        val nextPrefix = if (isRoot) "" else prefix + (if (isLast) "   " else "│  ")
        for (i in visibleChildren.indices) {
            appendRenderedTree(visibleChildren[i], nextPrefix, i == visibleChildren.lastIndex, false, sb)
        }
    }

    private fun dumpViewTreeOnCallerThread(
        target: Any?,
        maxDepth: Int,
        visibleOnly: Boolean,
        allWindows: Boolean,
        fullNames: Boolean,
        filter: String?,
    ): String {
        val depthLimit = if (maxDepth <= 0) Int.MAX_VALUE else maxDepth
        val roots = ArrayList<Pair<String, View>>()

        when (target) {
            is View -> roots.add("View(${target.javaClass.name})" to target)
            is Activity -> {
                val decor = runCatching { target.window?.decorView }.getOrNull()
                    ?: return "[dumpViewTree] Activity ${target.javaClass.name} has no decorView"
                roots.add("Activity=${target.javaClass.name}" to decor)
            }
            else -> {
                if (allWindows) {
                    val wins = listWindowManagerViews()
                    for ((idx, v) in wins.withIndex()) {
                        roots.add("Window#${idx + 1}(${v.javaClass.simpleName})" to v)
                    }
                } else {
                    val act = getTopActivity()
                    val decor = runCatching { act?.window?.decorView }.getOrNull()
                    if (act != null && decor != null) {
                        roots.add("Activity=${act.javaClass.name}" to decor)
                    } else {
                        val wins = listWindowManagerViews()
                        if (wins.isNotEmpty()) {
                            val top = wins.last()
                            roots.add("Window(${top.javaClass.simpleName})" to top)
                        }
                    }
                }
            }
        }

        if (roots.isEmpty()) {
            return "[dumpViewTree] No active Activity or Window found"
        }

        val needle = filter?.trim()?.takeIf { it.isNotEmpty() }?.lowercase(Locale.ROOT)
        val out = StringBuilder(1024)
        for ((idx, pair) in roots.withIndex()) {
            val (label, rootView) = pair
            val counter = IntArray(1)
            val tree = buildViewTreeNode(rootView, 0, depthLimit, visibleOnly, fullNames, counter)
            if (tree == null) continue
            if (needle != null) {
                markFilterMatches(tree, needle)
            }
            if (idx > 0) out.append('\n')
            out.append("=== ").append(label).append(" (views=").append(counter[0]).append(") ===\n")
            if (tree.keep) {
                appendRenderedTree(tree, "", true, true, out)
            } else {
                out.append("  <no views matching \"").append(filter).append("\">\n")
            }
        }
        return out.toString().trimEnd('\n')
    }

    internal data class ViewInspectInfo(
        val className: String,
        val simpleName: String,
        val superClassName: String?,
        val viewToString: String,
        val isViewGroup: Boolean,
        val childCount: Int,
        val idName: String?,
        val idFullName: String?,
        val idHex: String?,
        val layoutRes: String?,
        val visibility: String,
        val x: Int,
        val y: Int,
        val width: Int,
        val height: Int,
        val enabled: Boolean,
        val clickable: Boolean,
        val alpha: Float,
        val density: Float,
        val scaledDensity: Float,
        val padLeft: Int,
        val padTop: Int,
        val padRight: Int,
        val padBottom: Int,
        val marginLeft: Int?,
        val marginTop: Int?,
        val marginRight: Int?,
        val marginBottom: Int?,
        val text: String?,
        val hint: String?,
        val contentDesc: String?,
        val textSizePx: Float?,
        val textColorHex: String?,
        val hintColorHex: String?,
        val scaleType: String?,
        val drawableDesc: String?,
        val backgroundDesc: String?,
        val tagStr: String?,
        val listenerInfoStr: String?,
        val onClickClass: String?,
        val onLongClickClass: String?,
        val onTouchClass: String?,
        val onFocusClass: String?,
        val onCheckedClass: String?,
        val onItemClickClass: String?,
        val parentClass: String?,
        val path: String,
    ) {
        fun pxAndDp(px: Int): String =
            "${px}px (${String.format(Locale.US, "%.1f", px / density)}dp)"

        fun pxAndSp(px: Float): String =
            "${String.format(Locale.US, "%.1f", px)}px (${String.format(Locale.US, "%.1f", px / scaledDensity)}sp)"

        private fun escJson(s: String): String {
            val sb = StringBuilder(s.length + 8)
            for (ch in s) {
                when (ch) {
                    '\\' -> sb.append("\\\\")
                    '"' -> sb.append("\\\"")
                    '\n' -> sb.append("\\n")
                    '\r' -> sb.append("\\r")
                    '\t' -> sb.append("\\t")
                    else -> if (ch.code < 0x20) {
                        sb.append(String.format(Locale.US, "\\u%04x", ch.code))
                    } else {
                        sb.append(ch)
                    }
                }
            }
            return sb.toString()
        }

        private fun appendStrField(sb: StringBuilder, key: String, value: String?) {
            sb.append('"').append(key).append("\":")
            if (value == null) sb.append("null") else sb.append('"').append(escJson(value)).append('"')
        }

        fun toJson(): String {
            val sb = StringBuilder(640)
            sb.append('{')
            appendStrField(sb, "className", className); sb.append(',')
            appendStrField(sb, "simpleName", simpleName); sb.append(',')
            appendStrField(sb, "superClass", superClassName); sb.append(',')
            appendStrField(sb, "id", idName); sb.append(',')
            appendStrField(sb, "idFullName", idFullName); sb.append(',')
            appendStrField(sb, "idHex", idHex); sb.append(',')
            appendStrField(sb, "layoutRes", layoutRes); sb.append(',')
            appendStrField(sb, "visibility", visibility); sb.append(',')
            sb.append("\"x\":").append(x).append(',')
            sb.append("\"y\":").append(y).append(',')
            sb.append("\"width\":").append(width).append(',')
            sb.append("\"height\":").append(height).append(',')
            sb.append("\"childCount\":").append(childCount).append(',')
            sb.append("\"enabled\":").append(enabled).append(',')
            sb.append("\"clickable\":").append(clickable).append(',')
            sb.append("\"alpha\":").append(alpha).append(',')
            appendStrField(sb, "text", text); sb.append(',')
            appendStrField(sb, "hint", hint); sb.append(',')
            appendStrField(sb, "contentDesc", contentDesc); sb.append(',')
            if (textSizePx != null) sb.append("\"textSizePx\":").append(textSizePx).append(',')
            appendStrField(sb, "textColor", textColorHex); sb.append(',')
            appendStrField(sb, "hintColor", hintColorHex); sb.append(',')
            appendStrField(sb, "onClick", onClickClass); sb.append(',')
            appendStrField(sb, "onLongClick", onLongClickClass); sb.append(',')
            appendStrField(sb, "onTouch", onTouchClass); sb.append(',')
            appendStrField(sb, "onFocus", onFocusClass); sb.append(',')
            appendStrField(sb, "onChecked", onCheckedClass); sb.append(',')
            appendStrField(sb, "onItemClick", onItemClickClass); sb.append(',')
            appendStrField(sb, "parentClass", parentClass); sb.append(',')
            appendStrField(sb, "path", path)
            sb.append('}')
            return sb.toString()
        }

        fun toSummaryText(): String {
            val sb = StringBuilder(320)
            sb.append("Class: ").append(className)
            if (superClassName != null) sb.append(" (").append(superClassName).append(')')
            sb.append('\n')
            if (idFullName != null || idName != null) {
                sb.append("ID: ").append(idFullName ?: idName)
                if (idHex != null) sb.append(" (").append(idHex).append(')')
                sb.append('\n')
            }
            if (layoutRes != null) sb.append("LayoutRes: ").append(layoutRes).append('\n')
            sb.append("Bounds: [").append(x).append(',').append(y).append(' ').append(pxAndDp(width))
                .append(" x ").append(pxAndDp(height)).append("]  ").append(visibility)
            if (!enabled) sb.append(" disabled")
            if (clickable) sb.append(" clickable")
            sb.append('\n')
            if (text != null) sb.append("Text: \"").append(text).append("\"\n")
            if (hint != null) sb.append("Hint: \"").append(hint).append("\"\n")
            if (contentDesc != null) sb.append("Desc: \"").append(contentDesc).append("\"\n")
            if (onClickClass != null) sb.append("onClick: ").append(onClickClass).append('\n')
            if (onLongClickClass != null) sb.append("onLongClick: ").append(onLongClickClass).append('\n')
            if (onTouchClass != null) sb.append("onTouch: ").append(onTouchClass).append('\n')
            if (onCheckedClass != null) sb.append("onChecked: ").append(onCheckedClass).append('\n')
            if (onItemClickClass != null) sb.append("onItemClick: ").append(onItemClickClass).append('\n')
            sb.append("Path: ").append(path)
            return sb.toString()
        }

        fun hookTargetClass(): String = onClickClass ?: onLongClickClass ?: onCheckedClass ?: onItemClickClass ?: className
    }

    @Suppress("DEPRECATION")
    internal fun inspectViewMeta(view: View): ViewInspectInfo {
        val clsName = view.javaClass.name
        val simpleName = view.javaClass.simpleName.ifEmpty { clsName }
        val superClsName = view.javaClass.superclass?.name
        val viewStr = runCatching { view.toString() }.getOrElse { clsName }
        val isVg = view is ViewGroup
        val childCnt = if (isVg) runCatching { (view as ViewGroup).childCount }.getOrDefault(0) else 0

        var idName: String? = null
        var idFullName: String? = null
        var idHex: String? = null
        if (view.id != View.NO_ID) {
            idHex = "0x${Integer.toHexString(view.id)}"
            idName = runCatching { "R.id.${view.resources.getResourceEntryName(view.id)}" }.getOrElse { idHex }
            idFullName = runCatching { view.resources.getResourceName(view.id) }.getOrNull()
        }

        val layoutResStr: String? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resId = runCatching { view.sourceLayoutResId }.getOrDefault(0)
            if (resId != 0 && resId != View.NO_ID) {
                runCatching { view.resources.getResourceName(resId) }.getOrElse { "0x${Integer.toHexString(resId)}" }
            } else null
        } else null

        val vis = when (view.visibility) {
            View.VISIBLE -> "VISIBLE"
            View.INVISIBLE -> "INVISIBLE"
            else -> "GONE"
        }
        val loc = IntArray(2)
        runCatching { view.getLocationOnScreen(loc) }
        val dm = runCatching { view.resources.displayMetrics }.getOrNull()
        val dens = dm?.density?.takeIf { it > 0f } ?: 1f
        val sdens = dm?.scaledDensity?.takeIf { it > 0f } ?: dens

        val mlp = view.layoutParams as? ViewGroup.MarginLayoutParams
        val textVal = if (view is TextView) formatShortText(runCatching { view.text }.getOrNull()) else null
        val hintVal = if (view is TextView) formatShortText(runCatching { view.hint }.getOrNull()) else null
        val descVal = formatShortText(runCatching { view.contentDescription }.getOrNull())
        val txtSize = if (view is TextView) runCatching { view.textSize }.getOrNull() else null
        val txtColor = if (view is TextView) runCatching { String.format(Locale.US, "#%08X", view.currentTextColor) }.getOrNull() else null
        val hColor = if (view is TextView) runCatching { String.format(Locale.US, "#%08X", view.currentHintTextColor) }.getOrNull() else null
        val imgScale = if (view is ImageView) runCatching { view.scaleType?.name }.getOrNull() else null
        val imgDraw = if (view is ImageView) runCatching { view.drawable?.toString() }.getOrNull() else null
        val bgDesc = runCatching { view.background?.toString() }.getOrNull()
        val tagDesc = formatShortText(runCatching { view.tag?.toString() }.getOrNull())

        var liStr: String? = null
        var onClickCls: String? = null
        var onLongClickCls: String? = null
        var onTouchCls: String? = null
        var onFocusCls: String? = null
        runCatching {
            val li = ViewReflectCache.listenerInfoField?.get(view)
            if (li != null) {
                liStr = li.toString()
                onClickCls = ViewReflectCache.onClickField?.get(li)?.javaClass?.name
                onLongClickCls = ViewReflectCache.onLongClickField?.get(li)?.javaClass?.name
                onTouchCls = ViewReflectCache.onTouchField?.get(li)?.javaClass?.name
                onFocusCls = ViewReflectCache.onFocusField?.get(li)?.javaClass?.name
            }
        }
        val onCheckedCls = if (view is CompoundButton) {
            runCatching { ViewReflectCache.checkedListenerField?.get(view)?.javaClass?.name }.getOrNull()
        } else null
        val onItemClickCls = if (view is AdapterView<*>) {
            runCatching { view.onItemClickListener?.javaClass?.name }.getOrNull()
        } else null

        val chain = ArrayList<String>(8)
        var cur: Any? = view
        var depth = 0
        while (cur is View && depth < 12) {
            chain.add(cur.javaClass.simpleName.ifEmpty { cur.javaClass.name })
            cur = cur.parent
            depth++
        }
        chain.reverse()

        return ViewInspectInfo(
            className = clsName,
            simpleName = simpleName,
            superClassName = superClsName,
            viewToString = viewStr,
            isViewGroup = isVg,
            childCount = childCnt,
            idName = idName,
            idFullName = idFullName,
            idHex = idHex,
            layoutRes = layoutResStr,
            visibility = vis,
            x = loc[0],
            y = loc[1],
            width = view.width,
            height = view.height,
            enabled = view.isEnabled,
            clickable = view.isClickable,
            alpha = view.alpha,
            density = dens,
            scaledDensity = sdens,
            padLeft = view.paddingLeft,
            padTop = view.paddingTop,
            padRight = view.paddingRight,
            padBottom = view.paddingBottom,
            marginLeft = mlp?.leftMargin,
            marginTop = mlp?.topMargin,
            marginRight = mlp?.rightMargin,
            marginBottom = mlp?.bottomMargin,
            text = textVal,
            hint = hintVal,
            contentDesc = descVal,
            textSizePx = txtSize,
            textColorHex = txtColor,
            hintColorHex = hColor,
            scaleType = imgScale,
            drawableDesc = imgDraw,
            backgroundDesc = bgDesc,
            tagStr = tagDesc,
            listenerInfoStr = liStr,
            onClickClass = onClickCls,
            onLongClickClass = onLongClickCls,
            onTouchClass = onTouchCls,
            onFocusClass = onFocusCls,
            onCheckedClass = onCheckedCls,
            onItemClickClass = onItemClickCls,
            parentClass = (view.parent as? View)?.javaClass?.name,
            path = chain.joinToString(" > "),
        )
    }

    @JvmStatic
    fun dumpViewTree(
        target: Any?,
        maxDepth: Int,
        visibleOnly: Boolean,
        allWindows: Boolean,
        fullNames: Boolean,
        filter: String?,
    ): String {
        val mainLooper = Looper.getMainLooper()
        if (mainLooper == null || Looper.myLooper() === mainLooper) {
            return dumpViewTreeOnCallerThread(target, maxDepth, visibleOnly, allWindows, fullNames, filter)
        }
        var result: String? = null
        var error: Throwable? = null
        val latch = CountDownLatch(1)
        Handler(mainLooper).post {
            try {
                result = dumpViewTreeOnCallerThread(target, maxDepth, visibleOnly, allWindows, fullNames, filter)
            } catch (t: Throwable) {
                error = t
            } finally {
                latch.countDown()
            }
        }
        val completed = runCatching { latch.await(3, TimeUnit.SECONDS) }.getOrDefault(false)
        if (!completed) {
            return dumpViewTreeOnCallerThread(target, maxDepth, visibleOnly, allWindows, fullNames, filter)
        }
        error?.let { throw it }
        return result ?: "[dumpViewTree] empty result"
    }
}
