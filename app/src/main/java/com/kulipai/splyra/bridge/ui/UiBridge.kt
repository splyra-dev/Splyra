package com.kulipai.splyra.bridge.ui

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.annotation.Keep
import com.kulipai.splyra.bridge.JavaBridge
import com.kulipai.splyra.bridge.LuaFunctionRef
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Splyra 悬浮窗管理器（通过 Java.use("com.kulipai.splyra.bridge.ui.UiBridge") 供 require("Ui") 调用）。
 * - 零权限默认采用 "decor" 模式（全量原生控件、无自定义 View 子类、全控件禁用焦点抢占），可选 "window" 子窗口模式
 * - 自动绑定当前活跃 Activity（MutableContextWrapper），绝不使用 Application Context 构造 View
 * - 可选开启抗焦点检测保护盾（antiFocus，默认关闭），按需拦截 onWindowFocusChanged / hasWindowFocus
 * - 按 ID 热替换（REPL 改完脚本秒刷 UI，保留原展开状态与位置）
 * - 连按两下音量键急救重载置顶（防止卡在其他图层无法点击）
 */
@Keep
object UiBridge {
    private const val TAG = "Splyra"
    private const val PREF_NAME = "splyra_ui_state"

    private val mainHandler = Handler(Looper.getMainLooper())
    private val overlays = ConcurrentHashMap<String, FloatingOverlay>()
    private val pendingReadyCallbacks = CopyOnWriteArrayList<LuaFunctionRef>()

    @Volatile
    private var activeInspector: ViewInspectorOverlay? = null

    @Volatile
    private var inspectorRequested = false

    @Volatile
    private var volumeRescueEnabled = true

    @Volatile
    private var antiFocusEnabled = false

    @Volatile
    private var focusShieldUntilMs = 0L

    @Volatile
    private var inputFocusActive = false

    internal fun isAntiFocusEnabled(): Boolean = antiFocusEnabled

    internal fun isVolumeRescueEnabled(): Boolean = volumeRescueEnabled

    internal fun hasOverlays(): Boolean = overlays.isNotEmpty()

    internal fun isOwnOverlayHost(view: View): Boolean =
        overlays.values.any { it.hostContainer === view } || activeInspector?.hostContainer === view

    internal fun postRescueAllOnMain(act: Activity) {
        mainHandler.post { rescueAllOnMain(act) }
    }

    internal fun invokeLuaSafe(fn: LuaFunctionRef, methodName: String, args: Array<Any?>) {
        try {
            fn.invoke(methodName, args)
        } catch (t: Throwable) {
            Log.e(TAG, "Ui Lua callback error ($methodName): $t")
        }
    }

    private fun resolveActiveActivity(): Activity {
        return JavaBridge.getTopActivity()
            ?: throw IllegalStateException("No Activity available yet (waiting for onActivityResumed)")
    }

    private fun resolveWidgetContext(): Context {
        return JavaBridge.getTopActivity()
            ?: JavaBridge.getApplication()
            ?: throw IllegalStateException("No Android Context available yet")
    }

    // ==================== 抗焦点检测保护盾（antiFocus） ====================

    internal fun markFocusShield(durationMs: Long = 1200L) {
        val until = SystemClock.uptimeMillis() + durationMs.coerceAtLeast(200L)
        if (until > focusShieldUntilMs) {
            focusShieldUntilMs = until
        }
    }

    internal fun setInputFocusActive(active: Boolean) {
        inputFocusActive = active
    }

    internal fun isWithinFocusShield(): Boolean {
        return inputFocusActive || SystemClock.uptimeMillis() <= focusShieldUntilMs
    }

    private fun findOverlayForView(view: View?): FloatingOverlay? {
        var cur: View? = view
        while (cur != null) {
            for (ov in overlays.values) {
                if (ov.hostContainer === cur) return ov
            }
            cur = cur.parent as? View
        }
        return null
    }

    internal fun requestSafeInputFocus(et: EditText) {
        val ov = findOverlayForView(et)
        if (ov != null) {
            ov.setInputEditing(et, true)
        } else {
            markFocusShield(5000L)
            var cur: View? = et.parent as? View
            while (cur != null) {
                if (cur is ViewGroup) {
                    cur.descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
                }
                cur = cur.parent as? View
            }
            et.isFocusable = true
            et.isFocusableInTouchMode = true
            et.requestFocus()
            et.post {
                val imm = et.context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                imm?.showSoftInput(et, 0)
            }
        }
    }

    internal fun clearSafeInputFocus(anyView: View) {
        val ov = findOverlayForView(anyView)
        ov?.setInputEditing(anyView as? EditText, false)
    }

    private fun rescueAllOnMain(act: Activity) {
        if (overlays.isEmpty()) return
        markFocusShield(1800L)
        for (ov in overlays.values) {
            try {
                ov.rescue(act)
            } catch (t: Throwable) {
                Log.w(TAG, "rescue overlay '${ov.id}' failed: $t")
            }
        }
        toast("Splyra 悬浮窗已重载置顶")
    }

    // ==================== 由 JavaBridge ActivityLifecycleCallbacks 调用 ====================

    @JvmStatic
    fun onActivityResumed(activity: Activity) {
        mainHandler.post {
            if (activity.isFinishing || activity.isDestroyed) return@post
            val existingBeforeCallbacks = overlays.values.toHashSet()
            if (pendingReadyCallbacks.isNotEmpty()) {
                val batch = pendingReadyCallbacks.toList()
                pendingReadyCallbacks.clear()
                for (fn in batch) {
                    invokeLuaSafe(fn, "onActivityReady", emptyArray())
                }
            }
            if (overlays.isEmpty()) return@post
            if (antiFocusEnabled) {
                try {
                    UiXposedHooks.ensureActivityFocusChangedHook(activity)
                } catch (_: Throwable) {
                }
            }
            for (ov in overlays.values) {
                if (ov !in existingBeforeCallbacks) continue
                try {
                    ov.attachToActivity(activity)
                } catch (t: Throwable) {
                    Log.w(TAG, "attach overlay '${ov.id}' failed: $t")
                }
            }
            activeInspector?.let { ins ->
                try {
                    ins.attachToActivity(activity)
                } catch (t: Throwable) {
                    Log.w(TAG, "attach ViewInspector failed: $t")
                }
            }
        }
    }

    @JvmStatic
    fun onActivityDestroyed(activity: Activity) {
        for (ov in overlays.values) {
            try {
                ov.onActivityDestroyed(activity)
            } catch (_: Throwable) {
            }
        }
        try {
            activeInspector?.onActivityDestroyed(activity)
        } catch (_: Throwable) {
        }
    }

    // ==================== 供 Lua require("Ui") 调用的构建与控制接口 ====================

    @JvmStatic
    fun isMainThread(): Boolean {
        return Looper.myLooper() == Looper.getMainLooper()
    }

    @JvmStatic
    fun hasTopActivity(): Boolean {
        val act = JavaBridge.getTopActivity()
        return act != null && !act.isFinishing && !act.isDestroyed
    }

    @JvmStatic
    fun whenActivityReady(fn: LuaFunctionRef) {
        if (hasTopActivity()) {
            mainHandler.post { invokeLuaSafe(fn, "onActivityReady", emptyArray()) }
        } else {
            pendingReadyCallbacks.add(fn)
        }
    }

    @JvmStatic
    fun setVolumeRescue(enabled: Boolean) {
        volumeRescueEnabled = enabled
    }

    @JvmStatic
    fun setAntiFocus(enabled: Boolean) {
        antiFocusEnabled = enabled
        if (enabled) {
            JavaBridge.getTopActivity()?.let { act ->
                mainHandler.post {
                    try {
                        UiXposedHooks.ensureActivityFocusChangedHook(act)
                    } catch (_: Throwable) {
                    }
                }
            }
        }
    }

    @JvmStatic
    fun rescueAll() {
        mainHandler.post {
            val act = JavaBridge.getTopActivity() ?: return@post
            rescueAllOnMain(act)
        }
    }

    @JvmStatic
    fun createOverlay(
        id: String,
        title: String,
        themeName: String?,
        accentHex: String?,
        bgHex: String?,
        radiusDp: Float,
        iconSpec: String?,
        iconBase64: String?,
        widthDp: Float,
        heightDp: Float,
        alpha: Float,
        snapEdge: Boolean,
        autoDimAlpha: Float,
        autoDimDelayMs: Long,
        resizable: Boolean,
        startExpanded: Boolean,
        mountModeStr: String?,
    ): Any {
        if (volumeRescueEnabled) {
            try {
                UiXposedHooks.ensureVolumeRescueHook()
            } catch (_: Throwable) {
            }
        }
        val act = resolveActiveActivity()
        if (antiFocusEnabled) {
            try {
                UiXposedHooks.ensureActivityFocusChangedHook(act)
            } catch (_: Throwable) {
            }
        }
        val baseTheme = UiTheme.preset(themeName)
        val finalTheme = baseTheme.withOverrides(
            accentHex = accentHex,
            bgHex = bgHex,
            radiusDp = if (radiusDp > 0f) radiusDp else null,
        )

        val ov = FloatingOverlay(
            id = id,
            initialActivity = act,
            theme = finalTheme,
            titleText = title.ifEmpty { "Splyra" },
            iconSpec = iconSpec ?: "⚡",
            iconBase64 = iconBase64,
            panelWidthDp = if (widthDp > 0f) widthDp else 300f,
            panelHeightDp = if (heightDp > 0f) heightDp else 380f,
            panelAlpha = if (alpha > 0f) alpha else 0.95f,
            snapEdge = snapEdge,
            autoDimAlpha = if (autoDimAlpha > 0f) autoDimAlpha else 0.38f,
            autoDimDelayMs = autoDimDelayMs,
            resizable = resizable,
            initialExpanded = startExpanded,
            mountModeStr = mountModeStr,
        )

        val prev = overlays.put(id, ov)
        if (prev != null) {
            ov.copyStateFrom(prev)
            prev.detach()
        }
        return ov
    }

    @JvmStatic
    fun mountOverlay(ovObj: Any) {
        val ov = ovObj as FloatingOverlay
        ov.finalizeTabs()
        val act = JavaBridge.getTopActivity()
        if (act != null) {
            ov.attachToActivity(act)
        }
    }

    @JvmStatic
    fun getOverlayDefaultBody(ovObj: Any): ViewGroup {
        return (ovObj as FloatingOverlay).defaultContent
    }

    @JvmStatic
    fun getOverlayCustomBall(ovObj: Any): ViewGroup {
        return (ovObj as FloatingOverlay).prepareCustomBallContainer()
    }

    @JvmStatic
    fun addOverlayTab(ovObj: Any, title: String): ViewGroup {
        return (ovObj as FloatingOverlay).createTab(title)
    }

    @JvmStatic
    fun setOverlayMode(ovObj: Any, modeStr: String) {
        val ov = ovObj as FloatingOverlay
        mainHandler.post {
            when (modeStr.lowercase()) {
                "ball" -> ov.setMode(FloatingOverlay.Mode.BALL)
                "mini" -> ov.setMode(FloatingOverlay.Mode.MINI)
                "expanded", "open", "show" -> ov.setMode(FloatingOverlay.Mode.EXPANDED)
                "hide" -> ov.hideWithHint()
            }
        }
    }

    @JvmStatic
    fun closeOverlay(id: String) {
        val ov = overlays.remove(id) ?: return
        mainHandler.post { ov.detach() }
    }

    @JvmStatic
    fun closeAllOverlays() {
        val list = overlays.values.toList()
        overlays.clear()
        pendingReadyCallbacks.clear()
        inspectorRequested = false
        val ins = activeInspector
        activeInspector = null
        runCatching { UiXposedHooks.setTrackViewCreation(false) }
        mainHandler.post {
            ins?.detach()
            for (ov in list) ov.detach()
        }
    }

    @JvmStatic
    fun startInspector(
        once: Boolean,
        logSelection: Boolean,
        onSelect: LuaFunctionRef?,
    ): Boolean = startInspector(once, logSelection, false, onSelect)

    @JvmStatic
    fun startInspector(
        once: Boolean,
        logSelection: Boolean,
        trackCreation: Boolean,
        onSelect: LuaFunctionRef?,
    ): Boolean {
        inspectorRequested = true
        if (trackCreation) {
            setTrackViewCreation(true)
        }
        val act = JavaBridge.getTopActivity()
        mainHandler.post {
            if (!inspectorRequested) return@post
            activeInspector?.detach()
            val inspector = ViewInspectorOverlay(
                once = once,
                logSelection = logSelection,
                onSelect = onSelect,
            )
            activeInspector = inspector
            val targetAct = JavaBridge.getTopActivity() ?: act
            if (targetAct != null) {
                inspector.attachToActivity(targetAct)
            }
        }
        return true
    }

    @JvmStatic
    fun stopInspector(): Boolean {
        val wasActive = inspectorRequested || activeInspector != null
        inspectorRequested = false
        val ins = activeInspector
        activeInspector = null
        if (ins != null) {
            mainHandler.post { ins.detach() }
        }
        return wasActive
    }

    @JvmStatic
    fun isInspectorActive(): Boolean = inspectorRequested || activeInspector != null

    @JvmStatic
    fun setTrackViewCreation(enabled: Boolean): Boolean {
        return runCatching { UiXposedHooks.setTrackViewCreation(enabled) }.getOrDefault(false)
    }

    @JvmStatic
    fun isTrackViewCreationEnabled(): Boolean {
        return runCatching { UiXposedHooks.isTrackViewCreationEnabled() }.getOrDefault(false)
    }

    internal fun getViewCreationStack(view: View): Array<StackTraceElement>? {
        return runCatching { UiXposedHooks.getCreationStack(view) }.getOrNull()
    }

    private class PageHost(
        val activity: Activity,
        val theme: UiTheme,
        val scrollView: ScrollView,
        val content: LinearLayout,
    )

    @JvmStatic
    fun createPage(
        themeName: String?,
        accentHex: String?,
        bgHex: String?,
    ): Any? {
        val act = JavaBridge.getTopActivity()
        if (act == null) {
            Log.w(TAG, "Ui.Page: no attached Activity")
            return null
        }
        val finalTheme = UiTheme.preset(themeName).withOverrides(
            accentHex = accentHex,
            bgHex = bgHex,
            radiusDp = null,
        )
        val scroll = ScrollView(act).apply {
            isFillViewport = true
            setBackgroundColor(finalTheme.panelBg)
            clipToPadding = false
        }
        val padH = dp(act, 16f)
        val padTop = dp(act, 16f)
        val padBottom = dp(act, 28f)
        val content = LinearLayout(act).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(padH, padTop, padH, padBottom)
        }
        scroll.addView(
            content,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            scroll.setOnApplyWindowInsetsListener { v, insets ->
                val bars = insets.getInsets(
                    WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()
                )
                v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                insets
            }
        } else {
            @Suppress("DEPRECATION")
            scroll.setOnApplyWindowInsetsListener { v, insets ->
                @Suppress("DEPRECATION")
                v.setPadding(
                    insets.systemWindowInsetLeft,
                    insets.systemWindowInsetTop,
                    insets.systemWindowInsetRight,
                    insets.systemWindowInsetBottom,
                )
                insets
            }
        }
        return PageHost(act, finalTheme, scroll, content)
    }

    @JvmStatic
    fun getPageBody(pageObj: Any): ViewGroup {
        return (pageObj as PageHost).content
    }

    @JvmStatic
    fun mountPage(pageObj: Any) {
        val page = pageObj as PageHost
        val attach = Runnable {
            if (page.activity.isFinishing || page.activity.isDestroyed) return@Runnable
            page.activity.window?.apply {
                statusBarColor = page.theme.panelBg
                navigationBarColor = page.theme.panelBg
            }
            page.activity.setContentView(page.scrollView)
            page.scrollView.requestApplyInsets()
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            attach.run()
        } else {
            page.activity.runOnUiThread(attach)
        }
    }

    // ==================== 控件工厂与异步安全更新 ====================

    private fun ctxOf(ovObj: Any?): Context {
        return (ovObj as? FloatingOverlay)?.uiContext
            ?: (ovObj as? PageHost)?.activity
            ?: resolveWidgetContext()
    }

    private fun themeOf(ovObj: Any?): UiTheme {
        return (ovObj as? FloatingOverlay)?.theme
            ?: (ovObj as? PageHost)?.theme
            ?: UiTheme.preset("dark")
    }

    @JvmStatic
    fun addView(parent: ViewGroup, child: View) {
        (child.parent as? ViewGroup)?.removeView(child)
        parent.addView(child)
    }

    @JvmStatic
    fun clearViews(parent: ViewGroup) {
        parent.removeAllViews()
    }

    @JvmStatic
    fun createColumn(ovObj: Any?): ViewGroup = OverlayWidgets.createColumn(ctxOf(ovObj))

    @JvmStatic
    fun createRow(ovObj: Any?): ViewGroup = OverlayWidgets.createRow(ctxOf(ovObj))

    @JvmStatic
    fun createScroll(ovObj: Any?): ViewGroup = OverlayWidgets.createScroll(ctxOf(ovObj))

    @JvmStatic
    fun createCard(ovObj: Any?): ViewGroup = OverlayWidgets.createCard(ctxOf(ovObj), themeOf(ovObj))

    @JvmStatic
    fun createSlot(ovObj: Any?): ViewGroup = OverlayWidgets.createSlot(ctxOf(ovObj))

    @JvmStatic
    fun createText(ovObj: Any?, text: String): View = OverlayWidgets.createText(ctxOf(ovObj), text, themeOf(ovObj))

    @JvmStatic
    fun createButton(ovObj: Any?, text: String, onClick: LuaFunctionRef?): View {
        return OverlayWidgets.createButton(ctxOf(ovObj), text, themeOf(ovObj), onClick)
    }

    @JvmStatic
    fun createSwitch(ovObj: Any?, title: String, checked: Boolean, onChange: LuaFunctionRef?): View {
        return OverlayWidgets.createSwitchRow(ctxOf(ovObj), title, checked, themeOf(ovObj), onChange)
    }

    @JvmStatic
    fun createSlider(
        ovObj: Any?,
        title: String,
        value: Double,
        minVal: Double,
        maxVal: Double,
        stepVal: Double,
        onChange: LuaFunctionRef?,
    ): View {
        return OverlayWidgets.createSliderRow(
            ctxOf(ovObj),
            title,
            value.toFloat(),
            minVal.toFloat(),
            maxVal.toFloat(),
            stepVal.toFloat(),
            themeOf(ovObj),
            onChange,
        )
    }

    @JvmStatic
    fun createInput(ovObj: Any?, hint: String, initialText: String, onChange: LuaFunctionRef?): View {
        return OverlayWidgets.createInput(ctxOf(ovObj), hint, initialText, themeOf(ovObj), onChange)
    }

    @JvmStatic
    fun createDivider(ovObj: Any?): View = OverlayWidgets.createDivider(ctxOf(ovObj), themeOf(ovObj))

    @JvmStatic
    fun createSpacer(ovObj: Any?, sizeDp: Double): View = OverlayWidgets.createSpacer(ctxOf(ovObj), sizeDp.toFloat())

    @JvmStatic
    fun updateText(v: View, text: String) {
        val task = Runnable {
            if (OverlayWidgets.updateTitleText(v, text)) return@Runnable
            when (v) {
                is EditText -> if (v.text.toString() != text) v.setText(text)
                is TextView -> v.text = text
            }
        }
        if (isMainThread()) task.run() else mainHandler.post(task)
    }

    @JvmStatic
    fun getInputText(v: View): String {
        return if (v is TextView) v.text?.toString() ?: "" else ""
    }

    @JvmStatic
    fun updateSwitch(v: View, checked: Boolean) {
        val task = Runnable { OverlayWidgets.updateSwitch(v, checked) }
        if (isMainThread()) task.run() else mainHandler.post(task)
    }

    @JvmStatic
    fun updateSlider(v: View, value: Double) {
        val task = Runnable { OverlayWidgets.updateSlider(v, value.toFloat()) }
        if (isMainThread()) task.run() else mainHandler.post(task)
    }

    @JvmStatic
    fun applyPadding(v: View, l: Double, t: Double, r: Double, b: Double) {
        OverlayWidgets.applyPadding(v, l.toFloat(), t.toFloat(), r.toFloat(), b.toFloat())
    }

    @JvmStatic
    fun applyMargin(v: View, l: Double, t: Double, r: Double, b: Double) {
        OverlayWidgets.applyMargin(v, l.toFloat(), t.toFloat(), r.toFloat(), b.toFloat())
    }

    @JvmStatic
    fun applySize(v: View, w: Double, h: Double) {
        OverlayWidgets.applySize(v, w.toFloat(), h.toFloat())
    }

    @JvmStatic
    fun applyWeight(v: View, w: Double) {
        OverlayWidgets.applyWeight(v, w.toFloat())
    }

    @JvmStatic
    fun applySpacing(v: View, dpVal: Double) {
        OverlayWidgets.applySpacing(v, dpVal.toFloat())
    }

    @JvmStatic
    fun applyBg(v: View, colorHex: String, radiusDp: Double, borderW: Double, borderHex: String?) {
        OverlayWidgets.applyBg(v, colorHex, radiusDp.toFloat(), borderW.toFloat(), borderHex)
    }

    @JvmStatic
    fun applyTextColor(v: View, colorHex: String) {
        OverlayWidgets.applyTextColor(v, colorHex)
    }

    @JvmStatic
    fun applyTextSize(v: View, sp: Double) {
        OverlayWidgets.applyTextSize(v, sp.toFloat())
    }

    @JvmStatic
    fun applyBold(v: View, bold: Boolean) {
        OverlayWidgets.applyBold(v, bold)
    }

    @JvmStatic
    fun applyGravity(v: View, g: String) {
        OverlayWidgets.applyGravity(v, g)
    }

    @JvmStatic
    fun applyAlpha(v: View, a: Double) {
        val task = Runnable { v.alpha = a.toFloat().coerceIn(0f, 1f) }
        if (isMainThread()) task.run() else mainHandler.post(task)
    }

    @JvmStatic
    fun applyVisible(v: View, visible: Boolean) {
        val task = Runnable { v.visibility = if (visible) View.VISIBLE else View.GONE }
        if (isMainThread()) task.run() else mainHandler.post(task)
    }

    @JvmStatic
    fun applyEnabled(v: View, enabled: Boolean) {
        val task = Runnable {
            v.isEnabled = enabled
            v.alpha = if (enabled) 1f else 0.45f
        }
        if (isMainThread()) task.run() else mainHandler.post(task)
    }

    @JvmStatic
    fun applyOnClick(v: View, fn: LuaFunctionRef) {
        v.isClickable = true
        v.isFocusable = false
        v.isFocusableInTouchMode = false
        v.setOnClickListener {
            markFocusShield(1200L)
            clearSafeInputFocus(it)
            invokeLuaSafe(fn, "onClick", emptyArray())
        }
    }

    // ==================== 定时轮询器（供 LogView / 数值锁定） ====================

    @JvmStatic
    fun scheduleWhileAttached(ovObj: Any?, v: View, intervalMs: Long, fn: LuaFunctionRef) {
        val ov = ovObj as? FloatingOverlay
        val period = intervalMs.coerceAtLeast(100L)
        val runner = object : Runnable {
            override fun run() {
                if (ov != null && ov.closed) return
                if (v.isAttachedToWindow) {
                    invokeLuaSafe(fn, "onTick", emptyArray())
                }
                if (v.parent != null && (ov == null || !ov.closed)) {
                    mainHandler.postDelayed(this, period)
                }
            }
        }
        mainHandler.postDelayed(runner, period)
    }

    // ==================== 状态持久化 & 工具（Toast / Clipboard） ====================

    @JvmStatic
    fun loadPref(key: String): String? {
        val ctx = JavaBridge.getApplication() ?: JavaBridge.getTopActivity()
        if (JavaBridge.isModuleUiMode()) {
            // 模块自身设置页进程：优先读取本地持久化 SharedPreferences（同步绑定前/未激活同样可读），缺失时回退远端
            val localVal = try {
                ctx?.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)?.getString(key, null)
            } catch (_: Throwable) {
                null
            }
            if (localVal != null) return localVal
            return try {
                JavaBridge.getRemoteSharedPrefs(PREF_NAME)?.getString(key, null)
            } catch (_: Throwable) {
                null
            }
        }
        // 目标宿主进程：优先读取框架同步下来的 RemotePreferences，缺失时回退本地私有存储
        val remoteVal = try {
            JavaBridge.getRemoteSharedPrefs(PREF_NAME)?.getString(key, null)
        } catch (_: Throwable) {
            null
        }
        if (remoteVal != null) return remoteVal
        return try {
            ctx?.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)?.getString(key, null)
        } catch (_: Throwable) {
            null
        }
    }

    @JvmStatic
    fun savePref(key: String, encoded: String) {
        val ctx = JavaBridge.getApplication() ?: JavaBridge.getTopActivity()
        if (ctx != null) {
            try {
                ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .putString(key, encoded)
                    .apply()
            } catch (_: Throwable) {
            }
        }
        if (JavaBridge.isModuleUiMode()) {
            try {
                JavaBridge.getRemoteSharedPrefs(PREF_NAME)
                    ?.edit()
                    ?.putString(key, encoded)
                    ?.apply()
            } catch (_: Throwable) {
            }
        }
    }

    @JvmStatic
    fun toast(msg: String) {
        mainHandler.post {
            markFocusShield(1500L)
            val ctx = JavaBridge.getTopActivity() ?: JavaBridge.getApplication() ?: return@post
            try {
                Toast.makeText(ctx, msg, Toast.LENGTH_SHORT).show()
            } catch (_: Throwable) {
            }
        }
    }

    @JvmStatic
    fun copyText(text: String): Boolean {
        val ctx = JavaBridge.getTopActivity() ?: JavaBridge.getApplication() ?: return false
        return try {
            val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
            cm.setPrimaryClip(ClipData.newPlainText("Splyra", text))
            true
        } catch (_: Throwable) {
            false
        }
    }
}
