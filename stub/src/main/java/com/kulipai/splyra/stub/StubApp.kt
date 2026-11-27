package com.kulipai.splyra.stub

import android.app.Application
import android.os.Handler
import android.os.Looper
import com.kulipai.splyra.bridge.JavaBridge
import io.github.libxposed.service.XposedService
import io.github.libxposed.service.XposedServiceHelper
import java.util.concurrent.CopyOnWriteArrayList

/**
 * 独立模块 Application 入口：
 * 绑定 LibXposed 服务以获取激活状态与作用域，并通过 RemotePreferences 实现模块设置页与宿主进程配置同步。
 */
class StubApp : Application(), XposedServiceHelper.OnServiceListener {

    companion object {
        @Volatile
        var xposedService: XposedService? = null
            private set

        private val mainHandler = Handler(Looper.getMainLooper())
        private val listeners = CopyOnWriteArrayList<(XposedService?) -> Unit>()

        fun addServiceListener(listener: (XposedService?) -> Unit, notifyImmediately: Boolean = true) {
            listeners.addIfAbsent(listener)
            if (notifyImmediately) {
                listener(xposedService)
            }
        }

        fun removeServiceListener(listener: (XposedService?) -> Unit) {
            listeners.remove(listener)
        }

        private fun dispatchListeners(service: XposedService?) {
            val notify = Runnable {
                for (l in listeners) {
                    l(service)
                }
            }
            if (Looper.myLooper() == Looper.getMainLooper()) {
                notify.run()
            } else {
                mainHandler.post(notify)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        JavaBridge.remotePrefsResolver = { name ->
            try {
                xposedService?.getRemotePreferences(name)
            } catch (_: Throwable) {
                null
            }
        }
        try {
            XposedServiceHelper.registerListener(this)
        } catch (_: Throwable) {
        }
    }

    override fun onServiceBind(service: XposedService) {
        xposedService = service
        dispatchListeners(service)
        Thread({ syncLocalPrefsToRemote(service) }, "splyra-pref-sync").start()
    }

    private fun syncLocalPrefsToRemote(service: XposedService) {
        try {
            val local = getSharedPreferences("splyra_ui_state", MODE_PRIVATE).all
            if (local.isEmpty()) return
            val remote = service.getRemotePreferences("splyra_ui_state") ?: return
            val remoteAll = try {
                remote.all
            } catch (_: Throwable) {
                emptyMap<String, Any?>()
            }
            val editor = remote.edit()
            var changed = false
            for ((k, v) in local) {
                if (v is String && remoteAll[k] != v) {
                    editor.putString(k, v)
                    changed = true
                }
            }
            if (changed) {
                editor.commit()
            }
        } catch (_: Throwable) {
        }
    }

    override fun onServiceDied(service: XposedService) {
        if (xposedService === service) {
            xposedService = null
            dispatchListeners(null)
        }
    }
}
