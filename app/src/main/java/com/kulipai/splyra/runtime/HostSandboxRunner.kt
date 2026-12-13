package com.kulipai.splyra.runtime

import android.content.Context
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
        val settings = SplyraSettings.current(context)
        if (settings.privilegeMode != PrivilegeMode.ROOT || !settings.rootGranted) return
        val token = KpmBridgeController.grantUid(context, Process.myUid())
        if (!token.isNullOrBlank()) {
            HostSandboxNative.nativeSetSandboxKernelToken(token)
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
