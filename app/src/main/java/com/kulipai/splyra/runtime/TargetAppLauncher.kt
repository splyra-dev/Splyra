package com.kulipai.splyra.runtime

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import androidx.core.content.getSystemService
import com.kulipai.splyra.R

interface PrivilegedAppController {
    val name: String
    fun isAvailable(): Boolean
    fun forceStop(packageName: String): Boolean
}

data class LaunchResult(
    val launched: Boolean,
    val killedFirst: Boolean,
    val message: String,
)

object TargetAppLauncher {

    @Volatile
    var privilegedController: PrivilegedAppController? = null

    fun restartAndLaunch(context: Context, packageName: String): LaunchResult {
        val cleanPkg = packageName.trim()
        if (cleanPkg.isEmpty()) {
            return LaunchResult(
                launched = false,
                killedFirst = false,
                message = context.getString(R.string.launch_no_target),
            )
        }

        val controller = privilegedController
        val killed = if (controller != null && runCatching { controller.isAvailable() }.getOrDefault(false)) {
            runCatching { controller.forceStop(cleanPkg) }.getOrDefault(false)
        } else {
            runCatching {
                context.getSystemService<ActivityManager>()?.killBackgroundProcesses(cleanPkg)
            }
            false
        }

        val pm = context.packageManager
        val launchIntent = pm.getLaunchIntentForPackage(cleanPkg)
            ?: pm.getLeanbackLaunchIntentForPackage(cleanPkg)

        if (launchIntent == null) {
            return LaunchResult(
                launched = false,
                killedFirst = killed,
                message = context.getString(R.string.launch_no_entry, cleanPkg),
            )
        }

        return runCatching {
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            context.startActivity(launchIntent)
            val prefix = context.getString(if (killed) R.string.launch_prefix_restarted else R.string.launch_prefix_launched)
            LaunchResult(
                launched = true,
                killedFirst = killed,
                message = "$prefix $cleanPkg",
            )
        }.getOrElse { err ->
            LaunchResult(
                launched = false,
                killedFirst = killed,
                message = context.getString(R.string.launch_failed, cleanPkg, err.message ?: err.javaClass.simpleName),
            )
        }
    }
}
