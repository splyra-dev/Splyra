package com.kulipai.splyra.bridge.ui

import android.app.Activity
import android.os.SystemClock
import android.util.Log
import android.view.KeyEvent
import android.view.View
import com.kulipai.splyra.bridge.JavaHooker
import io.github.libxposed.api.XposedInterface
import java.util.Collections
import java.util.WeakHashMap
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 隔离所有 LibXposed API 102 Hook 逻辑，防止 `UiBridge` 在无 libxposed.api 依赖的模块独立 UI 进程中触发 NoClassDefFoundError。
 */
internal object UiXposedHooks {
    private const val TAG = "Splyra"
    private const val DOUBLE_PRESS_WINDOW_MS = 450L

    private val volumeHookInstalled = AtomicBoolean(false)
    private val baseFocusHooksInstalled = AtomicBoolean(false)
    private val viewCreationHookInstalled = AtomicBoolean(false)
    private val hookedFocusChangedClasses = ConcurrentHashMap<Class<*>, Boolean>()

    @Volatile
    private var trackViewCreationEnabled = false

    private val viewCreationStacks = Collections.synchronizedMap(WeakHashMap<View, Throwable>())

    @Volatile
    private var lastVolKeyCode = 0

    @Volatile
    private var lastVolKeyTimeMs = 0L

    private fun ensureBaseFocusHooks() {
        if (!baseFocusHooksInstalled.compareAndSet(false, true)) return
        val xp = JavaHooker.xposed ?: return
        try {
            val mHasFocus = Activity::class.java.getDeclaredMethod("hasWindowFocus")
            xp.hook(mHasFocus)
                .setPriority(XposedInterface.PRIORITY_HIGHEST)
                .setExceptionMode(XposedInterface.ExceptionMode.PROTECTIVE)
                .intercept { chain ->
                    val orig = chain.proceed()
                    if (orig == false && UiBridge.isAntiFocusEnabled() && UiBridge.hasOverlays() && UiBridge.isWithinFocusShield()) {
                        val act = chain.thisObject as? Activity
                        if (act != null && !act.isFinishing && !act.isDestroyed) {
                            return@intercept true
                        }
                    }
                    orig
                }
        } catch (t: Throwable) {
            Log.w(TAG, "Hook Activity.hasWindowFocus failed: $t")
        }
    }

    fun ensureActivityFocusChangedHook(activity: Activity) {
        if (!UiBridge.isAntiFocusEnabled()) return
        ensureBaseFocusHooks()
        val xp = JavaHooker.xposed ?: return

        // 找到具体声明 onWindowFocusChanged(boolean) 的最派生类，保证重写且未调 super 的宿主同样被保护
        var cls: Class<*>? = activity.javaClass
        while (cls != null) {
            val targetMethod = try {
                cls.getDeclaredMethod("onWindowFocusChanged", java.lang.Boolean.TYPE)
            } catch (_: NoSuchMethodException) {
                null
            }
            if (targetMethod != null) {
                if (hookedFocusChangedClasses.putIfAbsent(cls, true) == null) {
                    try {
                        xp.hook(targetMethod)
                            .setPriority(XposedInterface.PRIORITY_HIGHEST)
                            .setExceptionMode(XposedInterface.ExceptionMode.PROTECTIVE)
                            .intercept { chain ->
                                val hasFocus = chain.getArg(0) as? Boolean ?: true
                                if (UiBridge.isAntiFocusEnabled() && !hasFocus && UiBridge.hasOverlays() && UiBridge.isWithinFocusShield()) {
                                    val act = chain.thisObject as? Activity
                                    if (act != null && !act.isFinishing && !act.isDestroyed) {
                                        return@intercept null
                                    }
                                }
                                chain.proceed()
                            }
                    } catch (t: Throwable) {
                        Log.w(TAG, "Hook ${cls.name}.onWindowFocusChanged failed: $t")
                    }
                }
                break
            }
            if (cls == Activity::class.java) break
            cls = cls.superclass
        }
    }

    fun ensureVolumeRescueHook() {
        if (!volumeHookInstalled.compareAndSet(false, true)) return
        val xp = JavaHooker.xposed ?: return
        try {
            val m = Activity::class.java.getDeclaredMethod("dispatchKeyEvent", KeyEvent::class.java)
            xp.hook(m)
                .setPriority(XposedInterface.PRIORITY_HIGHEST)
                .setExceptionMode(XposedInterface.ExceptionMode.PROTECTIVE)
                .intercept { chain ->
                    val act = chain.thisObject as? Activity
                    val ev = chain.getArg(0) as? KeyEvent
                    if (UiBridge.isVolumeRescueEnabled() && act != null && ev != null &&
                        ev.action == KeyEvent.ACTION_DOWN && ev.repeatCount == 0
                    ) {
                        val code = ev.keyCode
                        if (code == KeyEvent.KEYCODE_VOLUME_UP || code == KeyEvent.KEYCODE_VOLUME_DOWN) {
                            val now = SystemClock.uptimeMillis()
                            if (code == lastVolKeyCode && (now - lastVolKeyTimeMs) <= DOUBLE_PRESS_WINDOW_MS) {
                                lastVolKeyTimeMs = 0L
                                if (UiBridge.hasOverlays()) {
                                    UiBridge.postRescueAllOnMain(act)
                                }
                            } else {
                                lastVolKeyCode = code
                                lastVolKeyTimeMs = now
                            }
                        }
                    }
                    chain.proceed()
                }
        } catch (t: Throwable) {
            Log.w(TAG, "Install volume-key rescue hook failed: $t")
        }
    }

    fun isTrackViewCreationEnabled(): Boolean = trackViewCreationEnabled

    fun setTrackViewCreation(enabled: Boolean): Boolean {
        trackViewCreationEnabled = enabled
        if (enabled) {
            ensureViewCreationStackHook()
        }
        return trackViewCreationEnabled
    }

    fun getCreationStack(view: View): Array<StackTraceElement>? = viewCreationStacks[view]?.stackTrace

    private fun ensureViewCreationStackHook() {
        if (!viewCreationHookInstalled.compareAndSet(false, true)) return
        val xp = JavaHooker.xposed ?: return
        try {
            val ctors = View::class.java.declaredConstructors
            for (ctor in ctors) {
                xp.hook(ctor)
                    .setPriority(XposedInterface.PRIORITY_LOWEST)
                    .setExceptionMode(XposedInterface.ExceptionMode.PROTECTIVE)
                    .intercept { chain ->
                        val res = chain.proceed()
                        if (trackViewCreationEnabled) {
                            val v = chain.thisObject as? View
                            if (v != null && !UiBridge.isOwnOverlayHost(v) && !viewCreationStacks.containsKey(v)) {
                                viewCreationStacks[v] = Throwable()
                            }
                        }
                        res
                    }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "Install View creation stack hook failed: $t")
        }
    }
}
