package com.kulipai.splyra.runtime

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import android.os.Parcel
import android.os.Process
import android.util.Log
import com.topjohnwu.superuser.Shell
import com.topjohnwu.superuser.ipc.RootService
import java.io.ByteArrayInputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream

data class KpmStatus(
    val loaded: Boolean,
    val raw: String = "",
    val version: String = "",
    val kpver: String = "",
    val sessions: Int = 0,
    val rules: Int = 0,
    val hits: Long = 0L,
    val exitHook: Boolean = false,
    val error: String = "",
)

object KpmBridgeController {
    private const val TAG = "KpmBridgeController"
    private const val BIND_TIMEOUT_SEC = 5L

    private val mainHandler: Handler by lazy { Handler(Looper.getMainLooper()) }
    private val connLock = Any()

    @Volatile
    private var cachedBinder: IBinder? = null

    @Volatile
    private var activeConnection: ServiceConnection? = null

    @Volatile
    private var appContextRef: Context? = null

    fun initAppContext(context: Context) {
        appContextRef = context.applicationContext
    }

    private fun hasRootAccess(context: Context, forceProbe: Boolean): Boolean {
        if (RootAppController.isAvailable()) return true
        if (!forceProbe) return false
        if (Shell.isAppGrantedRoot() == true) return true
        return RootAppController.probeRoot(context).granted
    }

    private fun clearConnection(expected: ServiceConnection? = null) {
        synchronized(connLock) {
            if (expected == null || activeConnection === expected) {
                cachedBinder = null
                activeConnection = null
            }
        }
    }

    private fun getOrBindBinder(context: Context, forceProbe: Boolean = false): IBinder? {
        val appCtx = context.applicationContext
        appContextRef = appCtx
        if (!hasRootAccess(appCtx, forceProbe)) return null
        cachedBinder?.let { b ->
            if (b.isBinderAlive && b.pingBinder()) return b
            clearConnection()
        }
        val latch = CountDownLatch(1)
        val conn = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
                if (service != null) {
                    runCatching {
                        service.linkToDeath({ clearConnection(this) }, 0)
                    }
                }
                synchronized(connLock) {
                    cachedBinder = service
                    activeConnection = this
                }
                latch.countDown()
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                clearConnection(this)
            }

            override fun onBindingDied(name: ComponentName?) {
                clearConnection(this)
                latch.countDown()
            }

            override fun onNullBinding(name: ComponentName?) {
                clearConnection(this)
                latch.countDown()
            }
        }

        val intent = Intent(appCtx, KpmRootService::class.java)
        val postBind = Runnable {
            runCatching {
                RootService.bind(intent, Shell.EXECUTOR, conn)
            }.onFailure { err ->
                Log.w(TAG, "RootService.bind failed: ${err.message}")
                latch.countDown()
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            // Avoid deadlocking if mistakenly called on main thread
            Log.w(TAG, "getOrBindBinder should not be called on main thread")
            postBind.run()
            return cachedBinder
        }
        mainHandler.post(postBind)
        runCatching { latch.await(BIND_TIMEOUT_SEC, TimeUnit.SECONDS) }
        return cachedBinder?.takeIf { it.isBinderAlive }
    }

    private fun transactString(binder: IBinder, code: Int, argInt: Int? = null): String? {
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        return try {
            data.writeInterfaceToken(KpmRootService.DESCRIPTOR)
            if (argInt != null) data.writeInt(argInt)
            val ok = binder.transact(code, data, reply, 0)
            if (!ok) return null
            reply.readException()
            reply.readString()
        } finally {
            reply.recycle()
            data.recycle()
        }
    }

    private fun transactBoolean(binder: IBinder, code: Int, argInt: Int? = null): Boolean {
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        return try {
            data.writeInterfaceToken(KpmRootService.DESCRIPTOR)
            if (argInt != null) data.writeInt(argInt)
            val ok = binder.transact(code, data, reply, 0)
            if (!ok) return false
            reply.readException()
            reply.readInt() != 0
        } finally {
            reply.recycle()
            data.recycle()
        }
    }

    fun isProxyVersionSupported(version: String?): Boolean {
        val clean = version?.trim()?.removePrefix("v").orEmpty()
        if (clean.isEmpty()) return false
        val core = clean.split('-', '+', limit = 2)[0]
        val parts = core.split('.')
        val major = parts.getOrNull(0)?.toIntOrNull() ?: return false
        val minor = parts.getOrNull(1)?.toIntOrNull() ?: 0
        val patch = parts.getOrNull(2)?.toIntOrNull() ?: 0
        if (major != 0) return major > 0
        if (minor != 9) return minor > 9
        return patch >= 0
    }

    internal fun parseStatus(raw: String?): KpmStatus {
        val trimmed = raw?.trim().orEmpty()
        if (trimmed.isEmpty() || !trimmed.startsWith("splyra-bridge")) {
            return KpmStatus(loaded = false, raw = trimmed)
        }
        val tokens = trimmed.split(Regex("""\s+"""))
        val version = tokens.getOrNull(1).orEmpty()
        var kpver = ""
        var sessions = 0
        var rules = 0
        var hits = 0L
        var exitHook = false
        for (tok in tokens.drop(2)) {
            val eq = tok.indexOf('=')
            if (eq <= 0) continue
            val k = tok.substring(0, eq)
            val v = tok.substring(eq + 1)
            when (k) {
                "kpver" -> kpver = v
                "sessions" -> sessions = v.toIntOrNull() ?: 0
                "rules" -> rules = v.toIntOrNull() ?: 0
                "hits" -> hits = v.toLongOrNull() ?: 0L
                "exit_hook" -> exitHook = (v == "1" || v.equals("true", ignoreCase = true))
            }
        }
        return KpmStatus(
            loaded = true,
            raw = trimmed,
            version = version,
            kpver = kpver,
            sessions = sessions,
            rules = rules,
            hits = hits,
            exitHook = exitHook,
        )
    }

    fun queryStatus(context: Context, forceProbe: Boolean = false): KpmStatus {
        val appCtx = context.applicationContext
        appContextRef = appCtx
        if (!hasRootAccess(appCtx, forceProbe)) {
            return KpmStatus(loaded = false, error = "root_unavailable")
        }
        val binder = getOrBindBinder(appCtx, forceProbe)
            ?: return KpmStatus(loaded = false, error = "root_service_unavailable")
        return runCatching {
            val raw = transactString(binder, KpmRootService.TX_STATUS)
            parseStatus(raw)
        }.getOrElse { err ->
            clearConnection()
            KpmStatus(loaded = false, error = err.message ?: err.javaClass.simpleName)
        }
    }

    fun grantUid(context: Context, uid: Int): String? {
        if (uid <= 0 || !RootAppController.isAvailable()) return null
        val binder = getOrBindBinder(context) ?: return null
        return runCatching {
            transactString(binder, KpmRootService.TX_GRANT, uid)?.trim()?.takeIf { it.isNotEmpty() }
        }.onFailure { clearConnection() }.getOrNull()
    }

    fun grantProxyUid(
        context: Context,
        targetUid: Int,
        controllerUid: Int = Process.myUid(),
        controllerTgid: Int = Process.myPid(),
        forceProbe: Boolean = true,
    ): String? {
        val appCtx = context.applicationContext
        appContextRef = appCtx
        if (targetUid <= 0 || controllerUid <= 0 || controllerTgid < 0) return null
        if (!hasRootAccess(appCtx, forceProbe)) return null
        val binder = getOrBindBinder(appCtx, forceProbe) ?: return null
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        return try {
            data.writeInterfaceToken(KpmRootService.DESCRIPTOR)
            data.writeInt(controllerUid)
            data.writeInt(targetUid)
            data.writeInt(controllerTgid)
            val ok = binder.transact(KpmRootService.TX_GRANT_PROXY, data, reply, 0)
            if (!ok) return null
            reply.readException()
            reply.readString()?.trim()?.takeIf { it.isNotEmpty() }
        } catch (_: Throwable) {
            clearConnection()
            null
        } finally {
            reply.recycle()
            data.recycle()
        }
    }

    fun grantProxyPackage(
        context: Context,
        packageName: String,
        controllerTgid: Int = Process.myPid(),
        forceProbe: Boolean = true,
    ): Pair<Int, String>? {
        val clean = packageName.trim()
        if (clean.isEmpty()) return null
        val uid = runCatching { context.packageManager.getApplicationInfo(clean, 0).uid }.getOrDefault(-1)
        if (uid <= 0) return null
        val token = grantProxyUid(
            context = context,
            targetUid = uid,
            controllerUid = Process.myUid(),
            controllerTgid = controllerTgid,
            forceProbe = forceProbe,
        ) ?: return null
        return uid to token
    }

    fun revokeUid(context: Context, uid: Int, forceProbe: Boolean = false): Boolean {
        val appCtx = context.applicationContext
        appContextRef = appCtx
        if (uid <= 0 || !hasRootAccess(appCtx, forceProbe)) return false
        val binder = getOrBindBinder(appCtx, forceProbe) ?: return false
        return runCatching {
            transactBoolean(binder, KpmRootService.TX_REVOKE, uid)
        }.onFailure { clearConnection() }.getOrDefault(false)
    }

    fun clearAll(context: Context): Boolean {
        if (!RootAppController.isAvailable()) return false
        val binder = getOrBindBinder(context) ?: return false
        return runCatching {
            transactBoolean(binder, KpmRootService.TX_CLEAR_ALL)
        }.onFailure { clearConnection() }.getOrDefault(false)
    }

    fun grantPackage(context: Context, packageName: String): String? {
        val clean = packageName.trim()
        if (clean.isEmpty() || !RootAppController.isAvailable()) return null
        val uid = runCatching { context.packageManager.getApplicationInfo(clean, 0).uid }.getOrDefault(-1)
        if (uid <= 0) return null
        return grantUid(context, uid)
    }

    fun revokePackage(context: Context, packageName: String, forceProbe: Boolean = false): Boolean {
        val clean = packageName.trim()
        if (clean.isEmpty() || !hasRootAccess(context.applicationContext, forceProbe)) return false
        val uid = runCatching { context.packageManager.getApplicationInfo(clean, 0).uid }.getOrDefault(-1)
        if (uid <= 0) return false
        return revokeUid(context, uid, forceProbe)
    }

    fun findPidsByPackage(
        context: Context,
        packageName: String,
        expectedUid: Int = 0,
        forceProbe: Boolean = true,
    ): IntArray {
        val clean = packageName.trim()
        if (clean.isEmpty()) return IntArray(0)
        val appCtx = context.applicationContext
        appContextRef = appCtx
        if (!hasRootAccess(appCtx, forceProbe)) return IntArray(0)
        val binder = getOrBindBinder(appCtx, forceProbe) ?: return IntArray(0)
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        return try {
            data.writeInterfaceToken(KpmRootService.DESCRIPTOR)
            data.writeString(clean)
            data.writeInt(expectedUid)
            val ok = binder.transact(KpmRootService.TX_FIND_PIDS, data, reply, 0)
            if (!ok) return IntArray(0)
            reply.readException()
            reply.createIntArray() ?: IntArray(0)
        } catch (_: Throwable) {
            clearConnection()
            IntArray(0)
        } finally {
            reply.recycle()
            data.recycle()
        }
    }

    fun readProcMaps(context: Context, pid: Int, forceProbe: Boolean = true): String? {
        if (pid <= 0) return null
        val appCtx = context.applicationContext
        appContextRef = appCtx
        if (!hasRootAccess(appCtx, forceProbe)) return null
        val binder = getOrBindBinder(appCtx, forceProbe) ?: return null
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        return try {
            data.writeInterfaceToken(KpmRootService.DESCRIPTOR)
            data.writeInt(pid)
            val ok = binder.transact(KpmRootService.TX_READ_PROC_MAPS, data, reply, 0)
            if (!ok) return null
            reply.readException()
            val gzBytes = reply.createByteArray() ?: return null
            GZIPInputStream(ByteArrayInputStream(gzBytes)).use { it.readBytes() }.toString(Charsets.UTF_8)
        } catch (_: Throwable) {
            clearConnection()
            null
        } finally {
            reply.recycle()
            data.recycle()
        }
    }

    fun listTids(context: Context, pid: Int, forceProbe: Boolean = true): IntArray {
        if (pid <= 0) return IntArray(0)
        val appCtx = context.applicationContext
        appContextRef = appCtx
        if (!hasRootAccess(appCtx, forceProbe)) return IntArray(0)
        val binder = getOrBindBinder(appCtx, forceProbe) ?: return IntArray(0)
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        return try {
            data.writeInterfaceToken(KpmRootService.DESCRIPTOR)
            data.writeInt(pid)
            val ok = binder.transact(KpmRootService.TX_LIST_TIDS, data, reply, 0)
            if (!ok) return IntArray(0)
            reply.readException()
            reply.createIntArray() ?: IntArray(0)
        } catch (_: Throwable) {
            clearConnection()
            IntArray(0)
        } finally {
            reply.recycle()
            data.recycle()
        }
    }

    @JvmStatic
    @androidx.annotation.Keep
    fun nativeBridgeFindPids(packageName: String, expectedUid: Int): IntArray {
        val ctx = appContextRef ?: return IntArray(0)
        return findPidsByPackage(ctx, packageName, expectedUid, forceProbe = true)
    }

    @JvmStatic
    @androidx.annotation.Keep
    fun nativeBridgeReadProcMaps(pid: Int): String? {
        val ctx = appContextRef ?: return null
        return readProcMaps(ctx, pid, forceProbe = true)
    }

    @JvmStatic
    @androidx.annotation.Keep
    fun nativeBridgeListTids(pid: Int): IntArray {
        val ctx = appContextRef ?: return IntArray(0)
        return listTids(ctx, pid, forceProbe = true)
    }

    fun unbind(@Suppress("UNUSED_PARAMETER") context: Context? = null) {
        val conn = synchronized(connLock) {
            val c = activeConnection
            cachedBinder = null
            activeConnection = null
            c
        } ?: return
        val runnable = Runnable { runCatching { RootService.unbind(conn) } }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            runnable.run()
        } else {
            mainHandler.post(runnable)
        }
    }
}
