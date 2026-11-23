package com.kulipai.splyra.cli

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import com.kulipai.splyra.app.App
import io.github.libxposed.service.XposedService
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class CliReceiver : BroadcastReceiver() {

    companion object {
        private const val TAG = "Splyra"
        const val ACTION_INFO = "com.kulipai.splyra.ACTION_INFO"
        const val ACTION_RELOAD = "com.kulipai.splyra.ACTION_RELOAD"
        const val ACTION_SCOPE = "com.kulipai.splyra.ACTION_SCOPE"
    }

    override fun onReceive(context: Context, intent: Intent) {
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

                val info = buildString {
                    appendLine("--- splyra Module & LSPosed Info ---")
                    appendLine("API Version : ${service.apiVersion}")
                    appendLine("Framework   : ${service.frameworkName} ${service.frameworkVersion} (code: ${service.frameworkVersionCode})")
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

                for (target in matchedTargets) {
                    service.hotReloadModule(target, null) { param, result ->
                        Log.i(TAG, "[CLI] Hot reload finished: ${param.processName} -> $result")
                    }
                }

                setResultCode(0)
                setResultData("SUCCESS: Triggered hot reload for ${matchedTargets.map { it.processName }}")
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

            else -> {
                setResultCode(1)
                setResultData("Unknown action: ${intent.action}")
            }
        }
    }
}
