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

        private fun readFirstExisting(vararg paths: String): ByteArray? {
            for (path in paths) {
                if (File(path).exists()) {
                    return read(path)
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

    private fun readRemoteScript(mainPkg: String): ByteArray? {
        for (name in arrayOf("scripts/$mainPkg.luac", "scripts/$mainPkg.lua")) {
            try {
                openRemoteFile(name).use { pfd ->
                    return java.io.FileInputStream(pfd.fileDescriptor).readBytes()
                }
            } catch (_: Exception) {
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
            val scriptBytes = readRemoteScript(mainPkg) ?: run {
                Log.d(TAG, "DEBUG MODE>>")
                readFirstExisting(
                    "/data/local/tmp/splyra_$mainPkg.luac",
                    "/data/local/tmp/splyra_$mainPkg.lua",
                    DEBUG_LUAC_PATH,
                    DEBUG_LUA_PATH,
                ) ?: byteArrayOf()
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