package com.kulipai.splyra.runtime

import android.content.Context
import com.kulipai.splyra.R
import com.kulipai.splyra.settings.PrivilegeMode
import com.kulipai.splyra.settings.SplyraSettings

data class RootProbeResult(
    val granted: Boolean,
    val detail: String,
)

object RootAppController : PrivilegedAppController {
    private val VALID_PKG_REGEX = Regex("""^[A-Za-z0-9._-]+$""")

    override val name: String = "Root (su)"

    @Volatile
    private var lastKnownGranted: Boolean = false

    fun probeRoot(context: Context): RootProbeResult {
        return runCatching {
            val idProc = ProcessBuilder("su", "-c", "id")
                .redirectErrorStream(true)
                .start()
            val idOutput = idProc.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText().trim() }
            val exitCode = idProc.waitFor()
            val granted = exitCode == 0 && idOutput.contains("uid=0")
            lastKnownGranted = granted
            if (granted) {
                val suVer = runCatching {
                    val vProc = ProcessBuilder("su", "-v").redirectErrorStream(true).start()
                    val vOut = vProc.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText().trim() }
                    if (vProc.waitFor() == 0 && vOut.isNotBlank()) vOut else ""
                }.getOrDefault("")
                val summary = if (suVer.isNotBlank()) "$suVer ($idOutput)" else idOutput
                RootProbeResult(granted = true, detail = summary)
            } else {
                val err = idOutput.ifBlank { "exit=$exitCode" }
                RootProbeResult(granted = false, detail = context.getString(R.string.root_not_granted, err))
            }
        }.getOrElse { err ->
            lastKnownGranted = false
            RootProbeResult(
                granted = false,
                detail = context.getString(R.string.root_no_su, err.message ?: err.javaClass.simpleName),
            )
        }
    }

    override fun isAvailable(): Boolean {
        val state = SplyraSettings.state.value
        return state.privilegeMode == PrivilegeMode.ROOT && (lastKnownGranted || state.rootGranted)
    }

    override fun forceStop(packageName: String): Boolean {
        val clean = packageName.trim()
        if (!VALID_PKG_REGEX.matches(clean)) return false
        return runCatching {
            val proc = ProcessBuilder("su", "-c", "am force-stop $clean")
                .redirectErrorStream(true)
                .start()
            proc.waitFor() == 0
        }.getOrDefault(false)
    }

    fun syncPrivilegeController(context: Context) {
        val cur = SplyraSettings.current(context)
        TargetAppLauncher.privilegedController = if (cur.privilegeMode == PrivilegeMode.ROOT) {
            lastKnownGranted = cur.rootGranted
            this
        } else {
            null
        }
    }
}
