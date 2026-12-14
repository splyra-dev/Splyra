package com.kulipai.splyra.cli

import android.content.Context
import android.util.Base64
import com.kulipai.splyra.runtime.HostSandboxRunner
import com.kulipai.splyra.runtime.SandboxEvalResult
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import java.io.File

internal object KpmCliDispatcher {

    fun encodeB64(text: String): String =
        "B64:" + Base64.encodeToString(text.toByteArray(Charsets.UTF_8), Base64.NO_WRAP)

    fun formatSandboxEvalOutput(res: SandboxEvalResult): String {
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

    fun execute(
        appContext: Context,
        operation: String?,
        pkg: String?,
        code: String?,
        codeB64: String?,
        stagePath: String?,
        launch: Boolean,
        reset: Boolean,
    ): Pair<Int, String> {
        return try {
            when (operation?.trim()) {
                "status" -> {
                    0 to runBlocking { HostSandboxRunner.kpmStatusJson(appContext) }
                }
                "attach" -> {
                    val cleanPkg = pkg?.trim().orEmpty()
                    require(cleanPkg.isNotEmpty()) { "Missing 'package' extra" }
                    val sess = runBlocking { HostSandboxRunner.attachKpmProxy(appContext, cleanPkg, launch) }.getOrThrow()
                    val payload = sess.toJsonObject().apply {
                        put("ok", true)
                    }.toString()
                    0 to payload
                }
                "eval" -> {
                    val cleanPkg = pkg?.trim().orEmpty()
                    require(cleanPkg.isNotEmpty()) { "Missing 'package' extra" }
                    val cleanStage = stagePath?.trim().orEmpty()
                    val source = when {
                        cleanStage.isNotEmpty() -> {
                            val stageFile = File(cleanStage)
                            try {
                                require(stageFile.isFile) { "Staged KPM Lua file not found: $cleanStage" }
                                stageFile.readText(Charsets.UTF_8)
                            } finally {
                                runCatching { if (stageFile.exists()) stageFile.delete() }
                            }
                        }
                        !codeB64.isNullOrBlank() -> {
                            Base64.decode(codeB64.trim(), Base64.DEFAULT).toString(Charsets.UTF_8)
                        }
                        else -> code ?: ""
                    }
                    require(source.isNotBlank()) { "Empty KPM Lua source" }
                    val res = runBlocking {
                        HostSandboxRunner.evalKpmProxy(appContext, cleanPkg, source, launch = launch, reset = reset)
                    }
                    val rc = if (res.ok) 0 else 1
                    rc to formatSandboxEvalOutput(res)
                }
                "detach" -> {
                    val cleanPkg = pkg?.trim()?.takeIf { it.isNotEmpty() }
                    val msg = runBlocking { HostSandboxRunner.detachKpmProxy(appContext, cleanPkg) }.getOrThrow()
                    val payload = JSONObject().apply {
                        put("ok", true)
                        put("message", msg)
                    }.toString()
                    0 to payload
                }
                else -> error("Unknown KPM operation: $operation")
            }
        } catch (t: Throwable) {
            1 to "ERROR: ${t.message ?: t.javaClass.simpleName}"
        }
    }
}
