package com.kulipai.splyra.cli

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Base64
import android.util.Log
import com.kulipai.splyra.app.App
import com.kulipai.splyra.project.DeploymentRepository
import com.kulipai.splyra.runtime.HostSandboxNative
import com.kulipai.splyra.runtime.HostSandboxRunner
import com.kulipai.splyra.runtime.PluginManager
import com.kulipai.splyra.runtime.SandboxEvalResult
import com.topjohnwu.superuser.Shell
import io.github.libxposed.service.HotReloadResult
import io.github.libxposed.service.XposedService
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import android.system.Os
import android.system.OsConstants
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.runBlocking

class CliReceiver : BroadcastReceiver() {

    companion object {
        private const val TAG = "Splyra"
        const val ACTION_INFO = "com.kulipai.splyra.ACTION_INFO"
        const val ACTION_RELOAD = "com.kulipai.splyra.ACTION_RELOAD"
        const val ACTION_SCOPE = "com.kulipai.splyra.ACTION_SCOPE"
        const val ACTION_SCRIPT = "com.kulipai.splyra.ACTION_SCRIPT"
        const val ACTION_SANDBOX = "com.kulipai.splyra.ACTION_SANDBOX"
        const val ACTION_PLUGIN = "com.kulipai.splyra.ACTION_PLUGIN"
        const val ACTION_KPM = "com.kulipai.splyra.ACTION_KPM"
        private val VALID_REMOTE_NAME = Regex("[A-Za-z0-9._-]+")

        private fun isValidRemoteName(name: String?): Boolean {
            return !name.isNullOrEmpty() &&
                name != "." &&
                name != ".." &&
                !name.contains('/') &&
                !name.contains('\\') &&
                VALID_REMOTE_NAME.matches(name)
        }

        internal fun formatSandboxEvalOutput(res: SandboxEvalResult): String {
            if (!res.ok) {
                return res.error.ifBlank { "Sandbox operation failed" }
            }
            val outLines = ArrayList<String>(res.logs.size + 1)
            for (line in res.logs) {
                if (line.msg.isNotBlank()) outLines.add(line.msg)
            }
            if (res.output.isNotBlank()) {
                outLines.add(res.output)
            }
            return if (outLines.isEmpty()) "OK" else outLines.joinToString("\n")
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_SANDBOX) {
            handleSandboxAction(context, intent)
            return
        }
        if (intent.action == ACTION_PLUGIN) {
            handlePluginAction(context, intent)
            return
        }
        if (intent.action == ACTION_KPM) {
            handleKpmAction(context, intent)
            return
        }
        // 等待 Service 绑定 (如果当前进程刚冷启动)
        var waitMs = 0
        while (App.mService == null && waitMs < 2000) {
            try {
                Thread.sleep(100)
            } catch (_: InterruptedException) {
                break
            }
            waitMs += 100
        }

        val service = App.mService
        if (service == null) {
            setResultCode(1)
            setResultData("ERROR: XposedService is not bound. Make sure module is enabled in LSPosed.")
            return
        }

        when (intent.action) {
            ACTION_INFO -> {
                val targets = if (service.apiVersion >= 102) {
                    service.runningTargets.map { "${it.processName}(uid=${it.uid})" }
                } else emptyList()
                val hasRemote = (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
                val remoteCount = if (hasRemote) runCatching { service.listRemoteFiles().size }.getOrNull() else null

                val info = buildString {
                    appendLine("--- splyra Module & LSPosed Info ---")
                    appendLine("API Version : ${service.apiVersion}")
                    appendLine("Framework   : ${service.frameworkName} ${service.frameworkVersion} (code: ${service.frameworkVersionCode})")
                    appendLine("RemoteFile  : ${if (hasRemote) "Supported (${remoteCount ?: "?"} files)" else "Unsupported"}")
                    appendLine("Scope       : ${service.scope.joinToString(", ")}")
                    appendLine("Targets     : ${if (targets.isEmpty()) "None running" else targets.joinToString(", ")}")
                }
                setResultCode(0)
                setResultData(info.trimEnd())
                Log.i(TAG, "[CLI] Info returned successfully")
            }

            ACTION_RELOAD -> {
                val targetPkg = intent.getStringExtra("package")
                if (service.apiVersion < 102) {
                    setResultCode(1)
                    setResultData("ERROR: Hot reload requires LibXposed API 102+")
                    return
                }

                val allTargets = service.runningTargets
                val matchedTargets = if (targetPkg.isNullOrBlank()) {
                    allTargets
                } else {
                    allTargets.filter { it.processName.contains(targetPkg) }
                }

                if (matchedTargets.isEmpty()) {
                    setResultCode(2)
                    setResultData("WARN: No running target found matching '${targetPkg ?: "all"}' (running: ${allTargets.map { it.processName }})")
                    return
                }

                val latch = CountDownLatch(matchedTargets.size)
                val details = Collections.synchronizedList(ArrayList<String>())
                val allSucceeded = AtomicBoolean(true)
                val anyUnsupported = AtomicBoolean(false)

                for (target in matchedTargets) {
                    service.hotReloadModule(target, null) { param, result ->
                        Log.i(TAG, "[CLI] Hot reload finished: ${param.processName} -> $result")
                        val msgPart = result.message?.takeIf { it.isNotBlank() }?.let { " ($it)" } ?: ""
                        details.add("${param.processName}=${result.status}$msgPart")
                        if (result.status != HotReloadResult.Status.SUCCEEDED) {
                            allSucceeded.set(false)
                            if (result.status == HotReloadResult.Status.UNSUPPORTED) {
                                anyUnsupported.set(true)
                            }
                        }
                        latch.countDown()
                    }
                }

                val done = try {
                    latch.await(8, TimeUnit.SECONDS)
                } catch (_: InterruptedException) {
                    false
                }

                val summary = synchronized(details) { details.joinToString("; ") }
                when {
                    !done -> {
                        setResultCode(2)
                        setResultData("WARN: Hot reload timed out ($summary)")
                    }
                    allSucceeded.get() -> {
                        setResultCode(0)
                        setResultData("SUCCESS: Hot reloaded $summary")
                    }
                    anyUnsupported.get() -> {
                        setResultCode(3)
                        setResultData("UNSUPPORTED: $summary")
                    }
                    else -> {
                        setResultCode(1)
                        setResultData("ERROR: Hot reload failed: $summary")
                    }
                }
            }

            ACTION_SCOPE -> {
                val pkg = intent.getStringExtra("package")
                if (pkg.isNullOrBlank()) {
                    setResultCode(1)
                    setResultData("ERROR: Missing 'package' extra")
                    return
                }

                val latch = CountDownLatch(1)
                var resultMsg = "Requested (timeout waiting for user approval)"

                service.requestScope(listOf(pkg), object : XposedService.OnScopeEventListener {
                    override fun onScopeRequestApproved(approved: List<String>) {
                        resultMsg = "Scope Approved: $approved"
                        Log.i(TAG, "[CLI] $resultMsg")
                        latch.countDown()
                    }

                    override fun onScopeRequestFailed(message: String) {
                        resultMsg = "Scope Request Failed: $message"
                        Log.w(TAG, "[CLI] $resultMsg")
                        latch.countDown()
                    }
                })

                try {
                    // 等待用户在手机弹窗点击确认或拒绝 (最多等 8 秒)
                    latch.await(8, TimeUnit.SECONDS)
                } catch (_: InterruptedException) {}

                setResultCode(0)
                setResultData(resultMsg)
            }

            ACTION_SCRIPT -> {
                handleScriptAction(context, service, intent)
            }

            else -> {
                setResultCode(1)
                setResultData("Unknown action: ${intent.action}")
            }
        }
    }

    private fun encodeB64(text: String): String =
        "B64:" + Base64.encodeToString(text.toByteArray(Charsets.UTF_8), Base64.NO_WRAP)

    private fun runAsyncBroadcast(
        workerName: String,
        timeoutMs: Long = 55_000L,
        block: () -> Pair<Int, String>,
    ) {
        val pending = goAsync()
        val responseCode = AtomicInteger(1)
        val responseText = AtomicReference(encodeB64("ERROR: Operation failed"))
        Thread({
            val worker = Thread({
                try {
                    val (code, payload) = block()
                    responseCode.set(code)
                    responseText.set(encodeB64(payload))
                } catch (t: Throwable) {
                    responseCode.set(1)
                    responseText.set(encodeB64("ERROR: ${t.message ?: t.javaClass.simpleName}"))
                }
            }, "${workerName}Worker").apply { isDaemon = true }
            worker.start()
            try {
                worker.join(timeoutMs)
                if (worker.isAlive) {
                    worker.interrupt()
                    pending.resultCode = 2
                    pending.resultData = encodeB64("ERROR: Operation timed out")
                } else {
                    pending.resultCode = responseCode.get()
                    pending.resultData = responseText.get()
                }
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                pending.resultCode = 2
                pending.resultData = encodeB64("ERROR: Operation interrupted")
            } finally {
                pending.finish()
            }
        }, "${workerName}Supervisor").apply { isDaemon = true }.start()
    }

    private fun handleSandboxAction(context: Context, intent: Intent) {
        val operation = intent.getStringExtra("op")
        val source = intent.getStringExtra("code") ?: ""
        if (operation == "eval" && source.isBlank()) {
            setResultCode(1)
            setResultData(encodeB64("ERROR: Empty Lua source"))
            return
        }
        if (operation == "eval" && source.toByteArray(Charsets.UTF_8).size > 24 * 1024) {
            setResultCode(1)
            setResultData(encodeB64("ERROR: Lua source exceeds the 24 KiB broadcast limit"))
            return
        }
        val appContext = context.applicationContext
        runAsyncBroadcast("SplyraSandboxCli") {
            when (operation) {
                "eval" -> {
                    val res = runBlocking { HostSandboxRunner.evalDetailed(appContext, source) }
                    val code = if (res.ok) 0 else 1
                    code to formatSandboxEvalOutput(res)
                }
                "reset" -> {
                    runBlocking { HostSandboxRunner.reset(appContext) }
                    0 to "Sandbox reset"
                }
                "status" -> {
                    check(PluginManager.ensureSandboxReady(appContext)) { "Host Sandbox initialization failed" }
                    0 to HostSandboxNative.nativeListPluginsJson()
                }
                else -> error("Unknown sandbox operation: $operation")
            }
        }
    }

    private fun handlePluginAction(context: Context, intent: Intent) {
        val operation = intent.getStringExtra("op")
        val appContext = context.applicationContext
        runAsyncBroadcast("SplyraPluginCli") {
            when (operation) {
                "list" -> {
                    0 to PluginManager.listPluginsPayloadJson(appContext)
                }
                "install" -> {
                    val stagePath = intent.getStringExtra("stage_path")?.trim().orEmpty()
                    require(stagePath.isNotEmpty()) { "Missing 'stage_path' extra" }
                    val stageFile = File(stagePath)
                    try {
                        val installed = PluginManager.importPluginFromFile(appContext, stageFile).getOrThrow()
                        val payload = JSONObject().apply {
                            put("ok", true)
                            put("abi", PluginManager.primaryAbi())
                            put("plugin", installed.toJsonObject())
                        }.toString()
                        0 to payload
                    } finally {
                        runCatching { if (stageFile.exists()) stageFile.delete() }
                    }
                }
                "remove" -> {
                    val name = intent.getStringExtra("name")?.trim().orEmpty()
                    require(name.isNotEmpty()) { "Missing 'name' extra" }
                    val removed = PluginManager.removePluginByName(appContext, name).getOrThrow()
                    val payload = JSONObject().apply {
                        put("ok", true)
                        put("removed", removed.toJsonObject())
                    }.toString()
                    0 to payload
                }
                else -> error("Unknown plugin operation: $operation")
            }
        }
    }

    private fun handleKpmAction(context: Context, intent: Intent) {
        val operation = intent.getStringExtra("op")
        val appContext = context.applicationContext
        val pkg = intent.getStringExtra("package")
        val code = intent.getStringExtra("code")
        val codeB64 = intent.getStringExtra("code_b64")
        val stagePath = intent.getStringExtra("stage_path")
        val launch = intent.getStringExtra("launch")?.let { it == "1" || it.equals("true", ignoreCase = true) } ?: false
        val reset = intent.getStringExtra("reset")?.let { it == "1" || it.equals("true", ignoreCase = true) } ?: false

        runAsyncBroadcast("SplyraKpmCli") {
            KpmCliDispatcher.execute(
                appContext = appContext,
                operation = operation,
                pkg = pkg,
                code = code,
                codeB64 = codeB64,
                stagePath = stagePath,
                launch = launch,
                reset = reset,
            )
        }
    }

    private fun handleScriptAction(receiverContext: Context, service: XposedService, intent: Intent) {
        val hasRemote = (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        if (!hasRemote) {
            setResultCode(3)
            setResultData("UNSUPPORTED: Framework does not support RemoteFile (PROP_CAP_REMOTE)")
            return
        }

        when (intent.getStringExtra("op")) {
            "push" -> {
                val name = intent.getStringExtra("name")
                if (!isValidRemoteName(name)) {
                    setResultCode(1)
                    setResultData("ERROR: Invalid remote filename: $name")
                    return
                }
                val stale = intent.getStringExtra("stale")
                val stagePath = intent.getStringExtra("stage_path")
                val dataB64 = intent.getStringExtra("data_b64")
                val stageFile = if (!stagePath.isNullOrEmpty()) File(stagePath) else null
                try {
                    val bytes: ByteArray = when {
                        stageFile != null -> {
                            if (!stageFile.isFile) {
                                setResultCode(1)
                                setResultData("ERROR: Staging file not found: $stagePath")
                                return
                            }
                            stageFile.readBytes()
                        }
                        dataB64 != null -> {
                            if (dataB64.isEmpty()) byteArrayOf() else Base64.decode(dataB64, Base64.DEFAULT)
                        }
                        else -> {
                            setResultCode(1)
                            setResultData("ERROR: Missing data_b64 or stage_path extra")
                            return
                        }
                    }

                    service.openRemoteFile(name!!).use { pfd ->
                        FileOutputStream(pfd.fileDescriptor).use { fos ->
                            fos.channel.truncate(0)
                            fos.channel.position(0)
                            if (bytes.isNotEmpty()) {
                                fos.write(bytes)
                            }
                            fos.flush()
                        }
                    }
                    if (!stale.isNullOrEmpty() && stale != name && isValidRemoteName(stale)) {
                        runCatching { service.deleteRemoteFile(stale) }
                    }
                    val targetPkg = DeploymentRepository.extractTargetPackageFromRemoteName(name!!)
                    if (targetPkg != null) {
                        val appCtx = receiverContext.applicationContext ?: receiverContext
                        val pending = goAsync()
                        val byteCount = bytes.size
                        Shell.EXECUTOR.execute {
                            try {
                                val granted = runCatching {
                                    DeploymentRepository.grantAndStoreKernelToken(appCtx, service, targetPkg)
                                }.getOrDefault(false)
                                Log.i(
                                    TAG,
                                    "[CLI] RemoteFile pushed: $name (${byteCount}B, kpmTokenGranted=$granted)",
                                )
                                pending.resultCode = 0
                                pending.resultData = "OK: wrote $name (${byteCount}B)"
                            } catch (t: Throwable) {
                                Log.w(TAG, "[CLI] KPM token auto-grant failed for $targetPkg: ${t.message}")
                                pending.resultCode = 0
                                pending.resultData = "OK: wrote $name (${byteCount}B)"
                            } finally {
                                pending.finish()
                            }
                        }
                        return
                    }
                    Log.i(TAG, "[CLI] RemoteFile pushed: $name (${bytes.size}B)")
                    setResultCode(0)
                    setResultData("OK: wrote $name (${bytes.size}B)")
                } catch (t: Throwable) {
                    Log.e(TAG, "[CLI] RemoteFile push failed for $name", t)
                    setResultCode(1)
                    setResultData("ERROR: ${t.javaClass.simpleName}: ${t.message}")
                } finally {
                    if (stageFile != null) {
                        runCatching { stageFile.delete() }
                    }
                }
            }

            "list" -> {
                try {
                    val files = service.listRemoteFiles().sorted()
                    val arr = JSONArray()
                    for (f in files) {
                        val sz = runCatching { service.openRemoteFile(f).use { it.statSize } }.getOrDefault(-1L)
                        arr.put(JSONObject().apply {
                            put("name", f)
                            put("size", sz)
                        })
                    }
                    val b64 = Base64.encodeToString(arr.toString().toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
                    setResultCode(0)
                    setResultData("B64:$b64")
                } catch (t: Throwable) {
                    Log.e(TAG, "[CLI] RemoteFile list failed", t)
                    setResultCode(1)
                    setResultData("ERROR: ${t.javaClass.simpleName}: ${t.message}")
                }
            }

            "rm" -> {
                val extraList = intent.getStringExtra("names")
                    ?.split(",")
                    ?.map { it.trim() }
                    ?: emptyList()
                val targets = (listOfNotNull(intent.getStringExtra("name"), intent.getStringExtra("stale")) + extraList)
                    .filter { it.isNotEmpty() }
                if (targets.isEmpty() || targets.any { !isValidRemoteName(it) }) {
                    setResultCode(1)
                    setResultData("ERROR: Invalid remote filename(s)")
                    return
                }
                var deleted = 0
                for (t in targets.distinct()) {
                    if (runCatching { service.deleteRemoteFile(t) }.getOrDefault(false)) {
                        deleted++
                    }
                }
                setResultCode(0)
                setResultData("OK: deleted $deleted")
            }

            "pause", "disable" -> {
                val pkg = intent.getStringExtra("package")?.trim()
                val marker = if (!pkg.isNullOrEmpty()) "splyra_disabled_$pkg" else null
                if (!isValidRemoteName(marker)) {
                    setResultCode(1)
                    setResultData("ERROR: Invalid or missing package for pause")
                    return
                }
                try {
                    val data = "1\n".toByteArray(Charsets.UTF_8)
                    service.openRemoteFile(marker!!).use { pfd ->
                        Os.ftruncate(pfd.fileDescriptor, 0L)
                        Os.lseek(pfd.fileDescriptor, 0L, OsConstants.SEEK_SET)
                        FileOutputStream(pfd.fileDescriptor).use { fos ->
                            fos.write(data)
                            fos.flush()
                        }
                    }
                    Log.i(TAG, "[CLI] RemoteFile paused: $pkg")
                    setResultCode(0)
                    setResultData("OK: paused $pkg")
                } catch (t: Throwable) {
                    Log.e(TAG, "[CLI] RemoteFile pause failed for $pkg", t)
                    setResultCode(1)
                    setResultData("ERROR: ${t.javaClass.simpleName}: ${t.message}")
                }
            }

            "resume", "enable" -> {
                val pkg = intent.getStringExtra("package")?.trim()
                val marker = if (!pkg.isNullOrEmpty()) "splyra_disabled_$pkg" else null
                if (!isValidRemoteName(marker)) {
                    setResultCode(1)
                    setResultData("ERROR: Invalid or missing package for resume")
                    return
                }
                val appCtx = receiverContext.applicationContext ?: receiverContext
                val cleanPkg = pkg!!
                val pending = goAsync()
                Shell.EXECUTOR.execute {
                    try {
                        val deleted = runCatching { service.deleteRemoteFile(marker!!) }.getOrDefault(false)
                        val granted = runCatching {
                            DeploymentRepository.grantAndStoreKernelToken(appCtx, service, cleanPkg)
                        }.getOrDefault(false)
                        Log.i(
                            TAG,
                            "[CLI] RemoteFile resumed: $cleanPkg (markerDeleted=$deleted, kpmTokenGranted=$granted)",
                        )
                        pending.resultCode = 0
                        pending.resultData = "OK: resumed $cleanPkg"
                    } catch (t: Throwable) {
                        Log.e(TAG, "[CLI] RemoteFile resume failed for $cleanPkg", t)
                        pending.resultCode = 1
                        pending.resultData = "ERROR: ${t.javaClass.simpleName}: ${t.message}"
                    } finally {
                        pending.finish()
                    }
                }
            }

            "clear" -> {
                try {
                    var cleared = 0
                    for (f in service.listRemoteFiles()) {
                        if (f.startsWith("splyra_") && runCatching { service.deleteRemoteFile(f) }.getOrDefault(false)) {
                            cleared++
                        }
                    }
                    setResultCode(0)
                    setResultData("OK: cleared $cleared")
                } catch (t: Throwable) {
                    setResultCode(1)
                    setResultData("ERROR: ${t.javaClass.simpleName}: ${t.message}")
                }
            }

            else -> {
                setResultCode(1)
                setResultData("ERROR: Unknown ACTION_SCRIPT op: ${intent.getStringExtra("op")}")
            }
        }
    }
}
