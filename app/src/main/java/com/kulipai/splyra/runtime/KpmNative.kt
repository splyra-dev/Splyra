package com.kulipai.splyra.runtime

object KpmNative {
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
    external fun nativeAdminStatus(): String?

    @JvmStatic
    external fun nativeAdminGrant(uid: Int): String?

    @JvmStatic
    external fun nativeAdminGrantProxy(controllerUid: Int, targetUid: Int, controllerTgid: Int): String?

    @JvmStatic
    external fun nativeAdminRevoke(uid: Int): Boolean

    @JvmStatic
    external fun nativeAdminClearAll(): Boolean
}
