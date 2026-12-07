package com.kulipai.splyra.runtime

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import android.os.Parcel
import android.util.Log
import com.topjohnwu.superuser.Shell
import com.topjohnwu.superuser.ipc.RootService
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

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

    private fun clearConnection(expected: ServiceConnection? = null) {
        synchronized(connLock) {
            if (expected == null || activeConnection === expected) {
                cachedBinder = null
                activeConnection = null
            }
        }
    }

    private fun getOrBindBinder(context: Context): IBinder? {
        if (!RootAppController.isAvailable()) return null
        cachedBinder?.let { b ->
            if (b.isBinderAlive && b.pingBinder()) return b
            clearConnection()
        }

        val appCtx = context.applicationContext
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

    fun queryStatus(context: Context): KpmStatus {
        if (!RootAppController.isAvailable()) {
            return KpmStatus(loaded = false, error = "root_unavailable")
        }
        val binder = getOrBindBinder(context)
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

    fun revokeUid(context: Context, uid: Int): Boolean {
        if (uid <= 0 || !RootAppController.isAvailable()) return false
        val binder = getOrBindBinder(context) ?: return false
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

    fun revokePackage(context: Context, packageName: String): Boolean {
        val clean = packageName.trim()
        if (clean.isEmpty() || !RootAppController.isAvailable()) return false
        val uid = runCatching { context.packageManager.getApplicationInfo(clean, 0).uid }.getOrDefault(-1)
        if (uid <= 0) return false
        return revokeUid(context, uid)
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
