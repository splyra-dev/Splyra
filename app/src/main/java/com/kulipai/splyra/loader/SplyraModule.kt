package com.kulipai.splyra.loader

import android.util.Log
import com.kulipai.splyra.bridge.JavaBridge
import io.github.libxposed.api.XposedModule
import io.github.libxposed.api.XposedModuleInterface
import java.io.File


fun read(path: String): ByteArray {
    val file = File(path)
    if (file.exists()) {
        try {
            if (file.canRead()) {
                val text = file.readBytes()
                if (text.isNotEmpty() || file.length() == 0L) {
                    return text
                }
            }
        } catch (e: Exception) {
            Log.w("Splyra", "Failed to read script $path: $e")
        }
    }

    return byteArrayOf()
}

class SplyraModule : XposedModule() {

    companion object {
        private const val TAG = "Splyra"

        private const val DEBUG_LUA_PATH = "/data/local/tmp/a.lua"
        private const val DEBUG_LUAC_PATH = "/data/local/tmp/a.luac"

        private fun readFirstExistingWithPath(vararg paths: String): Pair<String, ByteArray>? {
            for (path in paths) {
                if (File(path).exists()) {
                    return path to read(path)
                }
            }
            return null
        }

        @JvmStatic
        private external fun nativeInvokeMainCallback(callbackId: Int)

        @JvmStatic
        fun postMainCallback(callbackId: Int) {
            val looper = android.os.Looper.getMainLooper()
            if (looper != null) {
                android.os.Handler(looper).post { nativeInvokeMainCallback(callbackId) }
                return
            }
            // 若在 onModuleLoaded 极早期 MainLooper 尚未创建，后台等待就绪后再投递主线程执行
            Thread {
                var mainLooper = android.os.Looper.getMainLooper()
                while (mainLooper == null) {
                    try {
                        Thread.sleep(10)
                    } catch (_: InterruptedException) {
                        return@Thread
                    }
                    mainLooper = android.os.Looper.getMainLooper()
                }
                android.os.Handler(mainLooper).post { nativeInvokeMainCallback(callbackId) }
            }.start()
        }
    }

    @Volatile
    private var engineStarted = false

    private external fun nativeStartEngine(scriptBytes: ByteArray, processName: String)

    private fun readRemoteScript(vararg names: String): Pair<String, ByteArray>? {
        for (name in names) {
            try {
                val pfd: android.os.ParcelFileDescriptor? = openRemoteFile(name)
                if (pfd == null) continue
                pfd.use {
                    val bytes = java.io.FileInputStream(it.fileDescriptor).readBytes()
                    return name to bytes
                }
            } catch (_: java.io.FileNotFoundException) {
                // 未配置该包名的 RemoteFile，继续尝试下一候选
            } catch (e: UnsupportedOperationException) {
                Log.w(TAG, "RemoteFile unsupported by framework: ${e.message}")
                return null
            } catch (e: Exception) {
                Log.w(TAG, "Failed to read RemoteFile '$name': $e")
            }
        }
        return null
    }

    override fun onModuleLoaded(param: XposedModuleInterface.ModuleLoadedParam) {
        super.onModuleLoaded(param)
        Log.d(TAG, "onModuleLoaded ${param.processName}")

        try {

            System.loadLibrary("splyra")
            JavaBridge.attachModule(this)


            val mainPkg = param.processName.substringBefore(":")
            val resolved = readRemoteScript("splyra_$mainPkg.luac", "splyra_$mainPkg.lua")?.let { (n, b) ->
                "RemoteFile:$n" to b
            } ?: readFirstExistingWithPath(
                "/data/local/tmp/splyra_$mainPkg.luac",
                "/data/local/tmp/splyra_$mainPkg.lua",
            ) ?: readRemoteScript("splyra_default.luac", "splyra_default.lua")?.let { (n, b) ->
                "RemoteFile:$n" to b
            } ?: readFirstExistingWithPath(
                DEBUG_LUAC_PATH,
                DEBUG_LUA_PATH,
            )

            val scriptBytes = if (resolved != null) {
                Log.i(TAG, "Loaded script (${resolved.first}): ${resolved.second.size}B")
                resolved.second
            } else {
                Log.d(TAG, "No startup script configured for $mainPkg (REPL only)")
                byteArrayOf()
            }

            nativeStartEngine(scriptBytes, param.processName)
            engineStarted = true

//            Log.d(TAG, "Native library loaded in ${param.processName}")

        } catch (e: Throwable) {
            Log.e(TAG, "Failed to initialize Splyra native engine in ${param.processName}", e)
        }


    }

    override fun onHotReloading(param: XposedModuleInterface.HotReloadingParam): Boolean {
        Log.d(TAG, "onHotReloading")

        return super.onHotReloading(param)

    }


    override fun onHotReloaded(param: XposedModuleInterface.HotReloadedParam) {
        super.onHotReloaded(param)
        Log.d(TAG, "onHotReloaded")

    }


    override fun onPackageLoaded(param: XposedModuleInterface.PackageLoadedParam) {
        super.onPackageLoaded(param)
        if (!engineStarted) return
        JavaBridge.onPackageLoaded(param)
    }

    override fun onPackageReady(param: XposedModuleInterface.PackageReadyParam) {
        super.onPackageReady(param)
        if (!engineStarted) return
        JavaBridge.onPackageReady(param)
    }

    override fun onSystemServerStarting(param: XposedModuleInterface.SystemServerStartingParam) {
        super.onSystemServerStarting(param)
        if (!engineStarted) return
        JavaBridge.onSystemServerStarting(param)
    }
}