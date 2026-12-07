package com.kulipai.splyra.runtime

import android.content.Context
import com.kulipai.splyra.R
import com.kulipai.splyra.settings.PrivilegeMode
import com.kulipai.splyra.settings.SplyraSettings
import com.topjohnwu.superuser.Shell

data class RootProbeResult(
    val granted: Boolean,
    val detail: String,
)

object RootAppController : PrivilegedAppController {
    private val VALID_PKG_REGEX = Regex("""^[A-Za-z0-9._-]+$""")

    override val name: String = "Root (libsu)"

    @Volatile
    private var lastKnownGranted: Boolean = false

    fun probeRoot(context: Context): RootProbeResult {
        return runCatching {
            val cached = Shell.getCachedShell()
            if (cached != null && !cached.isRoot) {
                runCatching { cached.close() }
            }
            val idRes = Shell.cmd("id").exec()
            val idOutput = idRes.out.joinToString("\n").trim()
            val granted = (Shell.isAppGrantedRoot() == true) ||
                (idRes.isSuccess && idOutput.contains("uid=0"))
            lastKnownGranted = granted
            if (granted) {
                val suVer = runCatching {
                    val vRes = Shell.cmd("su -v").exec()
                    if (vRes.isSuccess) vRes.out.joinToString(" ").trim() else ""
                }.getOrDefault("")
                val summary = if (suVer.isNotBlank()) "$suVer ($idOutput)" else idOutput
                RootProbeResult(granted = true, detail = summary)
            } else {
                val err = idOutput.ifBlank { "exit=${idRes.code}" }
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
            val res = Shell.cmd("am force-stop $clean").exec()
            res.isSuccess
        }.getOrDefault(false)
    }

    fun syncPrivilegeController(context: Context) {
        val cur = SplyraSettings.current(context)
        TargetAppLauncher.privilegedController = if (cur.privilegeMode == PrivilegeMode.ROOT) {
            lastKnownGranted = cur.rootGranted
            this
        } else {
            KpmBridgeController.unbind(context)
            null
        }
    }
}
