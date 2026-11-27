package com.kulipai.splyra.bridge

import android.app.Application
import android.os.Build
import android.util.Log
import io.github.libxposed.api.XposedInterface
import io.github.libxposed.api.XposedModule
import io.github.libxposed.api.XposedModuleInterface
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 隔离所有依赖 LibXposed API 102 类型的模块生命周期入口，确保 `JavaBridge` 不含任何 libxposed.api 类型引用，
 * 避免独立模块 UI 进程在反射枚举 `JavaBridge` 时触发 `NoClassDefFoundError`。
 */
internal object XposedLifecycleBridge {
    private const val TAG = "Splyra"
    private val lifecycleHooked = AtomicBoolean(false)

    @JvmStatic
    fun attachModule(module: XposedModule) {
        JavaHooker.xposed = module
        val cl = Thread.currentThread().contextClassLoader ?: module.javaClass.classLoader
        JavaBridge.onModuleAttached(cl)
        hookApplicationLifecycleViaXposed(module)
    }

    @JvmStatic
    fun onPackageLoaded(param: XposedModuleInterface.PackageLoadedParam) {
        val defaultCl = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            param.defaultClassLoader
        } else {
            null
        }
        JavaBridge.dispatchPackageLoaded(param.packageName, param.isFirstPackage, defaultCl, param.applicationInfo)
    }

    @JvmStatic
    fun onPackageReady(param: XposedModuleInterface.PackageReadyParam) {
        val defaultCl = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            param.defaultClassLoader
        } else {
            null
        }
        val factory: Any? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            param.appComponentFactory
        } else {
            null
        }
        JavaBridge.dispatchPackageReady(
            param.packageName,
            param.isFirstPackage,
            param.classLoader,
            defaultCl,
            param.applicationInfo,
            factory,
        )
    }

    @JvmStatic
    fun onSystemServerStarting(param: XposedModuleInterface.SystemServerStartingParam) {
        JavaBridge.dispatchSystemServerStarting(param.classLoader)
    }

    private fun hookApplicationLifecycleViaXposed(xp: XposedInterface) {
        if (!lifecycleHooked.compareAndSet(false, true)) return
        try {
            val callAppCreate = Application::class.java.getDeclaredMethod("onCreate")
            xp.hook(callAppCreate)
                .setPriority(XposedInterface.PRIORITY_HIGHEST)
                .setExceptionMode(XposedInterface.ExceptionMode.PROTECTIVE)
                .intercept { chain ->
                    val app = chain.thisObject as? Application
                    if (app != null) {
                        JavaBridge.ensureActivityLifecycleTracker(app)
                    }
                    val res = chain.proceed()
                    if (app != null) {
                        JavaBridge.dispatchApplicationCreate(app)
                    }
                    res
                }
        } catch (t: Throwable) {
            Log.w(TAG, "Hook Application.onCreate fallback failed: $t")
        }
    }
}
