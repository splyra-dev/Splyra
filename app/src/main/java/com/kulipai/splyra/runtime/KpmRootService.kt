package com.kulipai.splyra.runtime

import android.content.Intent
import android.os.Binder
import android.os.IBinder
import android.os.Parcel
import com.topjohnwu.superuser.ipc.RootService

class KpmRootService : RootService() {

    companion object {
        const val DESCRIPTOR = "com.kulipai.splyra.runtime.IKpmAdmin"
        const val TX_STATUS = IBinder.FIRST_CALL_TRANSACTION
        const val TX_GRANT = IBinder.FIRST_CALL_TRANSACTION + 1
        const val TX_REVOKE = IBinder.FIRST_CALL_TRANSACTION + 2
        const val TX_CLEAR_ALL = IBinder.FIRST_CALL_TRANSACTION + 3
    }

    private val binder = object : Binder() {
        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            if (code == INTERFACE_TRANSACTION) {
                reply?.writeString(DESCRIPTOR)
                return true
            }
            when (code) {
                TX_STATUS -> {
                    data.enforceInterface(DESCRIPTOR)
                    val res = if (KpmNative.ensureLoaded()) KpmNative.nativeAdminStatus() else null
                    reply?.writeNoException()
                    reply?.writeString(res)
                    return true
                }
                TX_GRANT -> {
                    data.enforceInterface(DESCRIPTOR)
                    val uid = data.readInt()
                    val token = if (KpmNative.ensureLoaded()) KpmNative.nativeAdminGrant(uid) else null
                    reply?.writeNoException()
                    reply?.writeString(token)
                    return true
                }
                TX_REVOKE -> {
                    data.enforceInterface(DESCRIPTOR)
                    val uid = data.readInt()
                    val ok = if (KpmNative.ensureLoaded()) KpmNative.nativeAdminRevoke(uid) else false
                    reply?.writeNoException()
                    reply?.writeInt(if (ok) 1 else 0)
                    return true
                }
                TX_CLEAR_ALL -> {
                    data.enforceInterface(DESCRIPTOR)
                    val ok = if (KpmNative.ensureLoaded()) KpmNative.nativeAdminClearAll() else false
                    reply?.writeNoException()
                    reply?.writeInt(if (ok) 1 else 0)
                    return true
                }
                else -> return super.onTransact(code, data, reply, flags)
            }
        }
    }

    override fun onBind(intent: Intent): IBinder = binder
}
