package com.kulipai.splyra.runtime

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import androidx.core.content.getSystemService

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
                message = "未设置目标应用包名",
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
                message = "已推送，但未找到 $cleanPkg 的可启动入口（请确认已安装且含 Launcher Activity）",
            )
        }

        return runCatching {
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            context.startActivity(launchIntent)
            val prefix = if (killed) "已强停并重启" else "已推送并拉起"
            LaunchResult(
                launched = true,
                killedFirst = killed,
                message = "$prefix $cleanPkg",
            )
        }.getOrElse { err ->
            LaunchResult(
                launched = false,
                killedFirst = killed,
                message = "拉起 $cleanPkg 失败: ${err.message ?: err.javaClass.simpleName}",
            )
        }
    }
}
