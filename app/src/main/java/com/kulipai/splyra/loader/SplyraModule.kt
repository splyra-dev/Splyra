package com.kulipai.splyra.loader

import android.os.ParcelFileDescriptor
import android.util.Log
import com.kulipai.splyra.bridge.JavaBridge
import com.kulipai.splyra.bridge.XposedLifecycleBridge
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
        private const val FLAG_ENABLE_REPL = 1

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

    @Volatile
    private var remoteUnsupported = false

    private external fun nativeStartEngine(scriptBytes: ByteArray, processName: String)

    private external fun nativeStartEngineBundle(codeFd: Int, resFd: Int, processName: String)

    private external fun nativeStartEngineEmbeddedApk(apkFd: Int, processName: String, flags: Int): Boolean

    private external fun nativeStartEngineBundleBytes(
        codeBytes: ByteArray,
        resBytes: ByteArray?,
        processName: String,
        flags: Int,
    ): Boolean

    private fun hasRemoteMarker(name: String): Boolean {
        if (remoteUnsupported) return false
        return try {
            openRemoteFile(name).use { it.statSize > 0L }
        } catch (_: java.io.FileNotFoundException) {
            false
        } catch (e: UnsupportedOperationException) {
            if (!remoteUnsupported) {
                remoteUnsupported = true
                Log.w(TAG, "RemoteFile unsupported by framework: ${e.message}")
            }
            false
        } catch (e: Exception) {
            Log.w(TAG, "Failed to check RemoteFile marker '$name': $e")
            false
        }
    }

    private fun openRemoteFd(name: String): Int {
        if (remoteUnsupported) return -1
        return try {
            val pfd: ParcelFileDescriptor? = openRemoteFile(name)
            if (pfd == null) return -1
            if (pfd.statSize == 0L) {
                pfd.close()
                return -1
            }
            pfd.detachFd()
        } catch (_: java.io.FileNotFoundException) {
            -1
        } catch (e: UnsupportedOperationException) {
            if (!remoteUnsupported) {
                remoteUnsupported = true
                Log.w(TAG, "RemoteFile unsupported by framework: ${e.message}")
            }
            -1
        } catch (e: Exception) {
            Log.w(TAG, "Failed to open RemoteFile '$name': $e")
            -1
        }
    }

    private fun openLocalFd(path: String): Int {
        val f = File(path)
        if (!f.isFile || !f.canRead() || f.length() <= 0L) return -1
        return try {
            ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY).detachFd()
        } catch (e: Exception) {
            Log.w(TAG, "Failed to open bundle '$path': $e")
            -1
        }
    }

    private fun readRemoteScript(vararg names: String): Pair<String, ByteArray>? {
        if (remoteUnsupported) return null
        for (name in names) {
            try {
                val pfd: ParcelFileDescriptor? = openRemoteFile(name)
                if (pfd == null) continue
                pfd.use {
                    val bytes = java.io.FileInputStream(it.fileDescriptor).readBytes()
                    return name to bytes
                }
            } catch (_: java.io.FileNotFoundException) {
                // 未配置该包名的 RemoteFile，继续尝试下一候选
            } catch (e: UnsupportedOperationException) {
                if (!remoteUnsupported) {
                    remoteUnsupported = true
                    Log.w(TAG, "RemoteFile unsupported by framework: ${e.message}")
                }
                return null
            } catch (e: Exception) {
                Log.w(TAG, "Failed to read RemoteFile '$name': $e")
            }
        }
        return null
    }

    private fun tryStartRemoteBundle(codeName: String, resName: String, processName: String): Boolean {
        val codeFd = openRemoteFd(codeName)
        if (codeFd < 0) return false
        val resFd = openRemoteFd(resName)
        Log.i(TAG, "Loaded bundle (RemoteFile:$codeName)")
        nativeStartEngineBundle(codeFd, resFd, processName)
        return true
    }

    private fun tryStartLocalBundle(label: String, codePath: String, resPath: String, processName: String): Boolean {
        val codeFd = openLocalFd(codePath)
        if (codeFd < 0) return false
        val resFd = openLocalFd(resPath)
        Log.i(TAG, "Loaded bundle ($label:$codePath)")
        nativeStartEngineBundle(codeFd, resFd, processName)
        return true
    }

    private fun tryStartEmbeddedStandalone(processName: String): Boolean {
        val apkPath = try {
            moduleApplicationInfo.sourceDir
        } catch (_: Throwable) {
            null
        } ?: return false

        return try {
            java.util.zip.ZipFile(apkPath).use { zip ->
                val metaEntry = zip.getEntry("assets/splyra_standalone.json")
                val metaText = metaEntry?.let { entry ->
                    zip.getInputStream(entry).use { it.readBytes().toString(Charsets.UTF_8) }
                }
                val codeEntry = zip.getEntry("assets/splyra_code.sly")
                if (codeEntry == null) {
                    if (metaText != null) {
                        Log.w(TAG, "Standalone stub has no embedded assets/splyra_code.sly; package project with splyra build")
                        return true
                    }
                    return false
                }

                val debugRepl = metaText != null && Regex(""""debugRepl"\s*:\s*true""").containsMatchIn(metaText)
                val sessionLog = metaText != null && Regex(""""sessionLog"\s*:\s*true""").containsMatchIn(metaText)
                JavaBridge.enableSessionLogFile = sessionLog
                val flags = if (debugRepl) FLAG_ENABLE_REPL else 0

                val resEntry = zip.getEntry("assets/splyra_res.sly")
                val bothStored = codeEntry.method == java.util.zip.ZipEntry.STORED &&
                    (resEntry == null || resEntry.method == java.util.zip.ZipEntry.STORED)

                if (bothStored) {
                    val apkFd = ParcelFileDescriptor.open(File(apkPath), ParcelFileDescriptor.MODE_READ_ONLY).detachFd()
                    if (nativeStartEngineEmbeddedApk(apkFd, processName, flags)) {
                        Log.i(TAG, "Loaded embedded standalone bundle (mmap, repl=$debugRepl, logFile=$sessionLog)")
                        return true
                    }
                }

                val codeBytes = zip.getInputStream(codeEntry).use { it.readBytes() }
                val resBytes = resEntry?.let { zip.getInputStream(it).use { s -> s.readBytes() } }
                if (nativeStartEngineBundleBytes(codeBytes, resBytes, processName, flags)) {
                    Log.i(TAG, "Loaded embedded standalone bundle (bytes, repl=$debugRepl, logFile=$sessionLog)")
                    return true
                }
                false
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to load embedded standalone bundle: $e", e)
            false
        }
    }

    override fun onModuleLoaded(param: XposedModuleInterface.ModuleLoadedParam) {
        super.onModuleLoaded(param)
        Log.d(TAG, "onModuleLoaded ${param.processName}")

        try {

            System.loadLibrary("splyra")
            XposedLifecycleBridge.attachModule(this)

            // 0. Standalone 内嵌模式：锁死内置 .sly 资源与安全收口策略，不回退外部脚本
            if (tryStartEmbeddedStandalone(param.processName)) {
                engineStarted = true
                return
            }


            val mainPkg = param.processName.substringBefore(":")
            val mediaDir = "/storage/emulated/0/Android/media/$mainPkg/.splyra"

            // 0.5 软暂停检查：用户关闭持久化运行开关时跳过自动注入，保留部署文件与资源缓存
            val pausedByRemote = hasRemoteMarker("splyra_disabled_$mainPkg")
            val pausedByMedia = File("$mediaDir/.disabled").exists()
            if (pausedByRemote || pausedByMedia) {
                Log.i(TAG, "Auto-run paused for $mainPkg (remote=$pausedByRemote, media=$pausedByMedia); skipping script load")
                return
            }

            // 1. Tier 1: LSPosed RemoteFile (per-package bundle / script)
            if (tryStartRemoteBundle("splyra_code_$mainPkg.sly", "splyra_res_$mainPkg.sly", param.processName)) {
                engineStarted = true
                return
            }
            var resolved = readRemoteScript("splyra_$mainPkg.luac", "splyra_$mainPkg.lua")?.let { (n, b) ->
                "RemoteFile:$n" to b
            }

            // 2. Tier 2: Android/media/<pkg>/.splyra/ (per-package bundle / script)
            if (resolved == null) {
                if (tryStartLocalBundle("Media", "$mediaDir/code.sly", "$mediaDir/res.sly", param.processName)) {
                    engineStarted = true
                    return
                }
                resolved = readFirstExistingWithPath(
                    "$mediaDir/script.luac",
                    "$mediaDir/script.lua",
                )
            }

            // 3. Tier 3: /data/local/tmp/ (per-package bundle / script)
            if (resolved == null) {
                if (tryStartLocalBundle(
                        "Tmp",
                        "/data/local/tmp/splyra_code_$mainPkg.sly",
                        "/data/local/tmp/splyra_res_$mainPkg.sly",
                        param.processName,
                    )
                ) {
                    engineStarted = true
                    return
                }
                resolved = readFirstExistingWithPath(
                    "/data/local/tmp/splyra_$mainPkg.luac",
                    "/data/local/tmp/splyra_$mainPkg.lua",
                )
            }

            // 4. 全局默认兜底 (仅当无任何按包部署脚本/项目时触发)
            if (resolved == null) {
                if (tryStartRemoteBundle("splyra_default.sly", "splyra_default_res.sly", param.processName)) {
                    engineStarted = true
                    return
                }
                resolved = readRemoteScript("splyra_default.luac", "splyra_default.lua")?.let { (n, b) ->
                    "RemoteFile:$n" to b
                }
            }
            if (resolved == null) {
                if (tryStartLocalBundle("Tmp", "/data/local/tmp/a.sly", "/data/local/tmp/a_res.sly", param.processName)) {
                    engineStarted = true
                    return
                }
                resolved = readFirstExistingWithPath(
                    DEBUG_LUAC_PATH,
                    DEBUG_LUA_PATH,
                )
            }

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
        XposedLifecycleBridge.onPackageLoaded(param)
    }

    override fun onPackageReady(param: XposedModuleInterface.PackageReadyParam) {
        super.onPackageReady(param)
        if (!engineStarted) return
        XposedLifecycleBridge.onPackageReady(param)
    }

    override fun onSystemServerStarting(param: XposedModuleInterface.SystemServerStartingParam) {
        super.onSystemServerStarting(param)
        if (!engineStarted) return
        XposedLifecycleBridge.onSystemServerStarting(param)
    }
}