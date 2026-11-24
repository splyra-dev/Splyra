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
        } catch (_: Exception) {
        }
    }

    return byteArrayOf()
}

class SplyraModule : XposedModule() {

    companion object {
        private const val TAG = "Splyra"

        private const val DEBUG_LUA_PATH = "/data/local/tmp/a.lua"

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

    override fun onModuleLoaded(param: XposedModuleInterface.ModuleLoadedParam) {
        super.onModuleLoaded(param)
        Log.d(TAG, "onModuleLoaded ${param.processName}")

        try {

            System.loadLibrary("splyra")
            JavaBridge.attachModule(this)


            val mainPkg = param.processName.substringBefore(":")
            val scriptBytes = try {
                openRemoteFile("scripts/$mainPkg.lua").use { pfd ->
                    java.io.FileInputStream(pfd.fileDescriptor).readBytes()
                }
            } catch (_: Exception) {
                Log.d(TAG, "DEBUG MODE>>")

                val pkgDebugPath = "/data/local/tmp/splyra_$mainPkg.lua"
                if (File(pkgDebugPath).exists()) {
                    read(pkgDebugPath)
                } else {
                    read(DEBUG_LUA_PATH)
                }
            }

            nativeStartEngine(scriptBytes, param.processName)
            engineStarted = true

//            Log.d(TAG, "Native library loaded in ${param.processName}")

        } catch (e: Throwable) {
            Log.d(TAG, "Failed to load native library $e")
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