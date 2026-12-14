package com.kulipai.splyra.runtime

import android.content.Context
import android.content.Intent
import android.os.Process
import com.kulipai.splyra.project.ProjectRepository
import com.kulipai.splyra.project.SplyraProject
import com.kulipai.splyra.settings.PrivilegeMode
import com.kulipai.splyra.settings.SplyraSettings
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import org.json.JSONObject

data class SandboxLogLine(
    val seq: Long,
    val level: String, // "D", "I", "W", "E"
    val tag: String,
    val msg: String,
)

data class SandboxConsoleState(
    val running: Boolean = false,
    val lines: List<SandboxLogLine> = emptyList(),
    val lastError: String = "",
)

data class SandboxEvalResult(
    val ok: Boolean,
    val output: String = "",
    val logs: List<SandboxLogLine> = emptyList(),
    val error: String = "",
)

data class KpmProxySession(
    val packageName: String,
    val targetUid: Int,
    val targetPid: Int,
    val token: String,
) {
    fun toJsonObject(): JSONObject = JSONObject().apply {
        put("package", packageName)
        put("uid", targetUid)
        put("pid", targetPid)
        put("controllerUid", Process.myUid())
        put("controllerPid", Process.myPid())
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
object HostSandboxRunner {
    private val sandboxDispatcher = Dispatchers.IO.limitedParallelism(1)
    private const val MAX_CONSOLE_LINES = 500

    private val _state = MutableStateFlow(SandboxConsoleState())
    val state: StateFlow<SandboxConsoleState> = _state.asStateFlow()

    @Volatile
    private var lastLogSeq: Long = 0L

    @Volatile
    private var localSyntheticSeq: Long = -1L

    @Volatile
    private var activeProxySession: KpmProxySession? = null

    private fun appendSyntheticLine(level: String, tag: String, msg: String) {
        val nextSeq = localSyntheticSeq--
        _state.update { cur ->
            val combined = (cur.lines + SandboxLogLine(nextSeq, level, tag, msg)).takeLast(MAX_CONSOLE_LINES)
            cur.copy(lines = combined)
        }
    }

    private fun drainRingLogsLocked(): List<SandboxLogLine> {
        val raw = runCatching { HostSandboxNative.nativePollSandboxLogs(lastLogSeq) }.getOrNull() ?: return emptyList()
        val obj = runCatching { JSONObject(raw) }.getOrNull() ?: return emptyList()
        val newLast = obj.optLong("lastSeq", lastLogSeq)
        val arr = obj.optJSONArray("lines")
        val batch = if (arr != null && arr.length() > 0) {
            ArrayList<SandboxLogLine>(arr.length()).apply {
                for (i in 0 until arr.length()) {
                    val item = arr.optJSONObject(i) ?: continue
                    add(
                        SandboxLogLine(
                            seq = item.optLong("seq", 0L),
                            level = item.optString("level", "I"),
                            tag = item.optString("tag", "Splyra"),
                            msg = item.optString("msg", ""),
                        ),
                    )
                }
            }
        } else {
            emptyList()
        }
        if (batch.isNotEmpty()) {
            _state.update { cur ->
                val combined = (cur.lines + batch).takeLast(MAX_CONSOLE_LINES)
                cur.copy(lines = combined)
            }
        }
        if (newLast > lastLogSeq) {
            lastLogSeq = newLast
        }
        return batch
    }

    private fun tryEnsureSelfKpmTokenLocked(context: Context) {
        KpmBridgeController.initAppContext(context)
        val proxy = activeProxySession
        if (proxy != null) {
            HostSandboxNative.nativeSetSandboxKernelToken(proxy.token)
            HostSandboxNative.nativeSetSandboxKernelTarget(proxy.packageName, proxy.targetUid, proxy.targetPid)
            return
        }
        val settings = SplyraSettings.current(context)
        if (settings.privilegeMode != PrivilegeMode.ROOT || !settings.rootGranted) return
        val token = KpmBridgeController.grantUid(context, Process.myUid())
        if (!token.isNullOrBlank()) {
            HostSandboxNative.nativeSetSandboxKernelToken(token)
        }
    }

    private fun attachKpmProxyLocked(
        context: Context,
        packageName: String,
        launch: Boolean,
    ): Result<KpmProxySession> {
        val cleanPkg = packageName.trim()
        if (cleanPkg.isEmpty()) return Result.failure(IllegalArgumentException("Missing target package name"))

        val appCtx = context.applicationContext
        KpmBridgeController.initAppContext(appCtx)
        if (!PluginManager.ensureSandboxReady(appCtx)) {
            return Result.failure(IllegalStateException("Failed to initialize Host Sandbox"))
        }

        val status = KpmBridgeController.queryStatus(appCtx, forceProbe = true)
        if (!status.loaded) {
            val detail = status.error.ifBlank { "not_loaded" }
            return Result.failure(
                IllegalStateException(
                    "splyra_bridge.kpm is not loaded or Root access unavailable ($detail)",
                ),
            )
        }
        if (!KpmBridgeController.isProxyVersionSupported(status.version)) {
            return Result.failure(
                IllegalStateException(
                    "Loaded splyra_bridge.kpm (${status.version}) does not support Proxy Sessions; requires v0.9.0+",
                ),
            )
        }

        val targetUid = runCatching { appCtx.packageManager.getApplicationInfo(cleanPkg, 0).uid }
            .getOrElse {
                return Result.failure(IllegalArgumentException("Target package not installed: $cleanPkg"))
            }

        val prev = activeProxySession
        if (prev != null && (prev.packageName != cleanPkg || prev.targetUid != targetUid)) {
            HostSandboxNative.nativeResetSandbox()
            HostSandboxNative.nativeSetSandboxKernelTarget(null, 0, 0)
            HostSandboxNative.nativeSetSandboxKernelToken("")
            KpmBridgeController.revokeUid(appCtx, prev.targetUid, forceProbe = true)
            activeProxySession = null
        }

        val existing = activeProxySession
        val token = if (existing != null && existing.packageName == cleanPkg && existing.targetUid == targetUid) {
            existing.token
        } else {
            KpmBridgeController.grantProxyUid(
                context = appCtx,
                targetUid = targetUid,
                controllerUid = Process.myUid(),
                controllerTgid = Process.myPid(),
                forceProbe = true,
            ) ?: return Result.failure(
                IllegalStateException("CMD_ADMIN_GRANT_PROXY failed for $cleanPkg (uid=$targetUid)"),
            )
        }

        var targetPid = KpmBridgeController.findPidsByPackage(appCtx, cleanPkg, targetUid, forceProbe = true)
            .firstOrNull() ?: 0
        if (launch && targetPid <= 0) {
            val launchIntent = appCtx.packageManager.getLaunchIntentForPackage(cleanPkg)?.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            } ?: return Result.failure(IllegalStateException("No launcher Activity found for $cleanPkg"))
            appCtx.startActivity(launchIntent)
            val deadline = System.currentTimeMillis() + 3000L
            while (System.currentTimeMillis() < deadline) {
                targetPid = KpmBridgeController.findPidsByPackage(appCtx, cleanPkg, targetUid, forceProbe = true)
                    .firstOrNull() ?: 0
                if (targetPid > 0) break
                try {
                    Thread.sleep(100)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    break
                }
            }
        }

        check(HostSandboxNative.nativeSetSandboxKernelToken(token)) {
            "Failed to apply proxy session token to Host Sandbox"
        }
        HostSandboxNative.nativeSetSandboxKernelTarget(cleanPkg, targetUid, targetPid)

        val session = KpmProxySession(
            packageName = cleanPkg,
            targetUid = targetUid,
            targetPid = targetPid,
            token = token,
        )
        activeProxySession = session
        return Result.success(session)
    }

    suspend fun kpmStatusJson(context: Context): String {
        val appCtx = context.applicationContext
        return withContext(sandboxDispatcher) {
            KpmBridgeController.initAppContext(appCtx)
            val rootAvailable = RootAppController.isAvailable() || RootAppController.probeRoot(appCtx).granted
            val status = KpmBridgeController.queryStatus(appCtx, forceProbe = true)
            val cur = activeProxySession?.let { sess ->
                val refreshedPid = KpmBridgeController.findPidsByPackage(
                    appCtx,
                    sess.packageName,
                    sess.targetUid,
                    forceProbe = true,
                ).firstOrNull() ?: 0
                if (refreshedPid != sess.targetPid) {
                    val updated = sess.copy(targetPid = refreshedPid)
                    activeProxySession = updated
                    if (HostSandboxNative.ensureLoaded()) {
                        HostSandboxNative.nativeSetSandboxKernelTarget(
                            updated.packageName,
                            updated.targetUid,
                            updated.targetPid,
                        )
                    }
                    updated
                } else {
                    sess
                }
            }
            JSONObject().apply {
                put("ok", true)
                put("rootAvailable", rootAvailable)
                put("kpmLoaded", status.loaded)
                put("kpmVersion", status.version)
                put("kpver", status.kpver)
                put("sessions", status.sessions)
                put("rules", status.rules)
                put("hits", status.hits)
                put("exitHook", status.exitHook)
                put("proxySupported", status.loaded && KpmBridgeController.isProxyVersionSupported(status.version))
                put("raw", status.raw)
                put("error", status.error)
                put("controllerUid", Process.myUid())
                put("controllerPid", Process.myPid())
                put("activeSession", cur?.toJsonObject() ?: JSONObject.NULL)
            }.toString()
        }
    }

    suspend fun attachKpmProxy(
        context: Context,
        packageName: String,
        launch: Boolean = false,
    ): Result<KpmProxySession> {
        val appCtx = context.applicationContext
        return withContext(sandboxDispatcher) {
            attachKpmProxyLocked(appCtx, packageName, launch)
        }
    }

    suspend fun evalKpmProxy(
        context: Context,
        packageName: String,
        code: String,
        launch: Boolean = false,
        reset: Boolean = false,
    ): SandboxEvalResult {
        val trimmed = code.trim()
        if (trimmed.isEmpty()) return SandboxEvalResult(ok = false, error = "Empty Lua source")
        val appCtx = context.applicationContext
        appendSyntheticLine("D", "kpm>", trimmed)
        _state.update { it.copy(running = true, lastError = "") }
        return withContext(sandboxDispatcher) {
            try {
                val session = attachKpmProxyLocked(appCtx, packageName, launch).getOrElse { err ->
                    val msg = err.message ?: err.javaClass.simpleName
                    appendSyntheticLine("E", "KPM", msg)
                    _state.update { it.copy(lastError = msg) }
                    return@withContext SandboxEvalResult(ok = false, error = msg)
                }
                if (reset) {
                    HostSandboxNative.nativeResetSandbox()
                    HostSandboxNative.nativeSetSandboxKernelToken(session.token)
                    HostSandboxNative.nativeSetSandboxKernelTarget(session.packageName, session.targetUid, session.targetPid)
                }
                drainRingLogsLocked()
                val raw = HostSandboxNative.nativeEvalSandbox(trimmed)
                val emittedLogs = drainRingLogsLocked()
                val obj = runCatching { JSONObject(raw) }.getOrNull()
                val ok = obj?.optBoolean("ok", false) ?: false
                val out = obj?.optString("output", "").orEmpty()
                val err = obj?.optString("error", "").orEmpty()
                if (ok) {
                    if (out.isNotEmpty()) appendSyntheticLine("I", "=", out)
                    SandboxEvalResult(ok = true, output = out, logs = emittedLogs)
                } else {
                    val errText = err.ifEmpty { "eval error" }
                    appendSyntheticLine("E", "KPM", errText)
                    _state.update { it.copy(lastError = errText) }
                    SandboxEvalResult(ok = false, output = out, logs = emittedLogs, error = errText)
                }
            } catch (t: Throwable) {
                val msg = t.message ?: t.javaClass.simpleName
                appendSyntheticLine("E", "KPM", msg)
                _state.update { it.copy(lastError = msg) }
                SandboxEvalResult(ok = false, error = msg)
            } finally {
                _state.update { it.copy(running = false) }
            }
        }
    }

    suspend fun detachKpmProxy(context: Context, packageName: String? = null): Result<String> {
        val appCtx = context.applicationContext
        return withContext(sandboxDispatcher) {
            KpmBridgeController.initAppContext(appCtx)
            val cleanPkg = packageName?.trim()?.takeIf { it.isNotEmpty() }
            val explicitUid = if (cleanPkg != null) {
                runCatching { appCtx.packageManager.getApplicationInfo(cleanPkg, 0).uid }.getOrElse {
                    return@withContext Result.failure(IllegalArgumentException("Target package not installed: $cleanPkg"))
                }
            } else null

            val prev = activeProxySession
            val targetUid = explicitUid ?: prev?.targetUid ?: 0
            val targetPkg = cleanPkg ?: prev?.packageName ?: ""

            if (HostSandboxNative.ensureLoaded()) {
                if (cleanPkg == null || prev == null || prev.packageName == cleanPkg) {
                    HostSandboxNative.nativeResetSandbox()
                    HostSandboxNative.nativeSetSandboxKernelTarget(null, 0, 0)
                    HostSandboxNative.nativeSetSandboxKernelToken("")
                    activeProxySession = null
                }
            } else if (cleanPkg == null || prev?.packageName == cleanPkg) {
                activeProxySession = null
            }

            val revoked = if (targetUid > 0) {
                KpmBridgeController.revokeUid(appCtx, targetUid, forceProbe = true)
            } else {
                false
            }
            val msg = if (targetPkg.isNotEmpty()) {
                "Detached proxy session for $targetPkg (uid=$targetUid, revoked=$revoked)"
            } else {
                "No active proxy session to detach"
            }
            Result.success(msg)
        }
    }

    suspend fun runProject(context: Context, project: SplyraProject): Boolean {
        _state.update { it.copy(running = true, lastError = "") }
        return withContext(sandboxDispatcher) {
            try {
                check(PluginManager.ensureSandboxReady(context)) { "Failed to initialize Host Sandbox" }
                tryEnsureSelfKpmTokenLocked(context)

                val packed = ProjectRepository.packProjectForSandbox(context, project).getOrThrow()
                drainRingLogsLocked()

                val rawRes = HostSandboxNative.nativeRunSandboxBundle(
                    packed.codeBytes,
                    packed.resBytes,
                    packed.entryName,
                )
                drainRingLogsLocked()

                val obj = runCatching { JSONObject(rawRes) }.getOrNull()
                val ok = obj?.optBoolean("ok", false) ?: false
                val errMsg = obj?.optString("error", "").orEmpty()
                if (!ok && errMsg.isNotEmpty()) {
                    appendSyntheticLine("E", "Sandbox", errMsg)
                    _state.update { it.copy(lastError = errMsg) }
                }
                ok
            } catch (t: Throwable) {
                val msg = t.message ?: t.javaClass.simpleName
                appendSyntheticLine("E", "Sandbox", msg)
                _state.update { it.copy(lastError = msg) }
                false
            } finally {
                _state.update { it.copy(running = false) }
            }
        }
    }

    suspend fun eval(context: Context, code: String): Boolean = evalDetailed(context, code).ok

    suspend fun evalDetailed(context: Context, code: String): SandboxEvalResult {
        val trimmed = code.trim()
        if (trimmed.isEmpty()) return SandboxEvalResult(ok = true)
        appendSyntheticLine("D", ">", trimmed)
        _state.update { it.copy(running = true, lastError = "") }
        return withContext(sandboxDispatcher) {
            try {
                check(PluginManager.ensureSandboxReady(context)) { "Failed to initialize Host Sandbox" }
                tryEnsureSelfKpmTokenLocked(context)
                drainRingLogsLocked()
                val raw = HostSandboxNative.nativeEvalSandbox(trimmed)
                val emittedLogs = drainRingLogsLocked()
                val obj = runCatching { JSONObject(raw) }.getOrNull()
                val ok = obj?.optBoolean("ok", false) ?: false
                val out = obj?.optString("output", "").orEmpty()
                val err = obj?.optString("error", "").orEmpty()
                if (ok) {
                    if (out.isNotEmpty()) appendSyntheticLine("I", "=", out)
                    SandboxEvalResult(ok = true, output = out, logs = emittedLogs)
                } else {
                    val errText = err.ifEmpty { "eval error" }
                    appendSyntheticLine("E", "REPL", errText)
                    _state.update { it.copy(lastError = errText) }
                    SandboxEvalResult(ok = false, output = out, logs = emittedLogs, error = errText)
                }
            } catch (t: Throwable) {
                val msg = t.message ?: t.javaClass.simpleName
                appendSyntheticLine("E", "REPL", msg)
                _state.update { it.copy(lastError = msg) }
                SandboxEvalResult(ok = false, error = msg)
            } finally {
                _state.update { it.copy(running = false) }
            }
        }
    }

    suspend fun reset(context: Context) {
        withContext(sandboxDispatcher) {
            if (PluginManager.ensureSandboxReady(context)) {
                HostSandboxNative.nativeResetSandbox()
                drainRingLogsLocked()
                appendSyntheticLine("I", "Sandbox", "Soft reset complete")
            }
        }
    }

    suspend fun pollLogs() {
        withContext(sandboxDispatcher) {
            if (HostSandboxNative.ensureLoaded()) {
                drainRingLogsLocked()
            }
        }
    }

    suspend fun clearLogs() {
        withContext(sandboxDispatcher) {
            if (HostSandboxNative.ensureLoaded()) {
                HostSandboxNative.nativeClearSandboxLogs()
            }
            _state.update { it.copy(lines = emptyList(), lastError = "") }
        }
    }
}
