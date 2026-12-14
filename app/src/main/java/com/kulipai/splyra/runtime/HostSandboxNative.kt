package com.kulipai.splyra.runtime

object HostSandboxNative {
    @Volatile
    private var loaded: Boolean = false

    @Synchronized
    fun ensureLoaded(): Boolean {
        if (loaded) return true
        return runCatching {
            System.loadLibrary("splyra")
            loaded = true
            true
        }.getOrDefault(false)
    }

    @JvmStatic
    external fun nativeInitSandbox(pluginDir: String, nativeLibDir: String): Boolean

    @JvmStatic
    external fun nativeRunSandboxBundle(codeBytes: ByteArray, resBytes: ByteArray?, entryName: String): String

    @JvmStatic
    external fun nativeEvalSandbox(code: String): String

    @JvmStatic
    external fun nativeResetSandbox(): String

    @JvmStatic
    external fun nativePollSandboxLogs(sinceSeq: Long): String

    @JvmStatic
    external fun nativeClearSandboxLogs()

    @JvmStatic
    external fun nativeSetSandboxKernelToken(tokenHex: String?): Boolean

    @JvmStatic
    external fun nativeSetSandboxKernelTarget(pkg: String?, targetUid: Int, targetPid: Int)

    @JvmStatic
    external fun nativeListPluginsJson(): String

    @JvmStatic
    external fun nativeProbePluginSo(soPath: String): String

    @JvmStatic
    external fun nativeCheckLuaSyntax(codeUtf8: ByteArray): ByteArray?
}
