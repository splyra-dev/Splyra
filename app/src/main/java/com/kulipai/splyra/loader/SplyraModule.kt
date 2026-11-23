package com.kulipai.splyra.loader

import android.util.Log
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
        private const val TARGET_PACKAGE = "com.ad2001."

        private const val DEBUG_LUA_PATH = "/data/local/tmp/a.lua"
    }

    private external fun nativeStartEngine(scriptBytes: ByteArray)

    override fun onModuleLoaded(param: XposedModuleInterface.ModuleLoadedParam) {
        super.onModuleLoaded(param)
        Log.d(TAG, "onModuleLoaded ${param.processName}")
        if (!param.processName.startsWith(TARGET_PACKAGE)) return
        try {

            System.loadLibrary("splyra")


            val mainPkg = param.processName.substringBefore(":")
            val scriptBytes = try {
                openRemoteFile("scripts/$mainPkg.lua").use { pfd ->
                    java.io.FileInputStream(pfd.fileDescriptor).readBytes()
                }
            } catch (_: Exception) {
                Log.d(TAG, "DEBUG MODE>>")

                read(DEBUG_LUA_PATH)
            }

            nativeStartEngine(scriptBytes)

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
//        Log.d(TAG, "onPackageLoaded")




    }

    override fun onPackageReady(param: XposedModuleInterface.PackageReadyParam) {
        super.onPackageReady(param)
//        Log.d(TAG, "onPackageReady")

    }

    override fun onSystemServerStarting(param: XposedModuleInterface.SystemServerStartingParam) {
        super.onSystemServerStarting(param)
//        Log.d(TAG, "onSystemServerStarting")

    }
}