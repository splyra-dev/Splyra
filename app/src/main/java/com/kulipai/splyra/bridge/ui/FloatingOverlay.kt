package com.kulipai.splyra.bridge.ui

import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.MutableContextWrapper
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.io.File
import java.lang.ref.WeakReference
import kotlin.math.abs

/**
 * 单个可定制三态悬浮窗实例（BALL 图标球 <-> MINI 标题条 <-> EXPANDED 面板）。
 *
 * 挂载模式（均无需 SYSTEM_ALERT_WINDOW 权限）：
 * - decor（默认）：挂载在目标 Activity DecorView 顶层，零额外窗口、全量采用标准框架控件、
 *   严格禁用所有子控件焦点抢占，并适配 SurfaceView 透明区域以防横屏/拖拽被裁剪；
 * - window（可选）：使用应用内子窗口 TYPE_APPLICATION_PANEL + FLAG_NOT_FOCUSABLE | FLAG_NOT_TOUCH_MODAL，
 *   尺寸严格包裹悬浮球/面板，完全隔离于目标 DecorView 与 Activity.dispatchTouchEvent 之外。
 */
internal class FloatingOverlay(
    val id: String,
    initialActivity: Activity,
    var theme: UiTheme,
    var titleText: String,
    var iconSpec: String,
    var iconBase64: String?,
    var panelWidthDp: Float,
    var panelHeightDp: Float,
    var panelAlpha: Float,
    var snapEdge: Boolean,
    var autoDimAlpha: Float,
    var autoDimDelayMs: Long,
    var resizable: Boolean,
    initialExpanded: Boolean,
    mountModeStr: String?,
) {
    enum class Mode { BALL, MINI, EXPANDED }
    enum class MountMode { WINDOW, DECOR }

    val uiContext: MutableContextWrapper = MutableContextWrapper(initialActivity)
    private var mountMode: MountMode = if (mountModeStr?.equals("window", ignoreCase = true) == true) {
        MountMode.WINDOW
    } else {
        MountMode.DECOR
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    private var attachedActivityRef: WeakReference<Activity>? = null
    private var wmAttached = false
    private var pendingWindowAttach = false
    private var wmActivityRef: WeakReference<Activity>? = null
    private var activeEditRef: WeakReference<EditText>? = null
    private val unlockedFocusAncestors = ArrayList<ViewGroup>()
    private var snapAnim: ValueAnimator? = null
    private var tuckAnim: ValueAnimator? = null

    private val baseWmFlags =
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
            WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED

    @SuppressLint("RtlHardcoded")
    private val wmParams = WindowManager.LayoutParams(
        WindowManager.LayoutParams.WRAP_CONTENT,
        WindowManager.LayoutParams.WRAP_CONTENT,
        WindowManager.LayoutParams.TYPE_APPLICATION_PANEL,
        baseWmFlags,
        PixelFormat.TRANSLUCENT,
    ).apply {
        gravity = Gravity.TOP or Gravity.LEFT
    }

    val hostContainer: FrameLayout = FrameLayout(uiContext).apply {
        layoutParams = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        )
        elevation = if (mountMode == MountMode.DECOR) dp(uiContext, 24f).toFloat() else 0f
        clipChildren = false
        clipToPadding = false
        // 在 DECOR 模式下清除 PFLAG_SKIP_DRAW：View.onDraw 仍为空实现（零绘制开销），
        // 但可让 ViewRootImpl.gatherTransparentRegion 在悬浮窗可见时屏蔽 SurfaceView 的旧透明区域裁剪
        setWillNotDraw(mountMode != MountMode.DECOR)
        OverlayWidgets.makeNonFocusable(this)
    }

    val ballContainer: FrameLayout = FrameLayout(uiContext).apply {
        OverlayWidgets.makeNonFocusable(this)
    }

    val panelContainer: LinearLayout = LinearLayout(uiContext).apply {
        orientation = LinearLayout.VERTICAL
        elevation = dp(uiContext, 18f).toFloat()
        alpha = panelAlpha.coerceIn(0.25f, 1.0f)
        OverlayWidgets.makeNonFocusable(this)
    }

    val tabHost: FrameLayout = FrameLayout(uiContext).apply {
        OverlayWidgets.makeNonFocusable(this)
    }
    val bodyContainer: FrameLayout = FrameLayout(uiContext).apply {
        OverlayWidgets.makeNonFocusable(this)
    }
    private val bodyScroll: ScrollView = OverlayWidgets.createScroll(uiContext)
    val defaultContent: LinearLayout = OverlayWidgets.createColumn(uiContext)

    private val titleTv: TextView
    private val miniBtn: TextView
    private val ballBtn: TextView
    private val hideBtn: TextView
    private val resizeHandle: TextView

    private val tabContents = ArrayList<Pair<String, LinearLayout>>()
    private var activeTabIndex = 0

    @Volatile
    var mode: Mode = if (initialExpanded) Mode.EXPANDED else Mode.BALL
        private set

    @Volatile
    var hidden: Boolean = false
        private set

    @Volatile
    var closed: Boolean = false
        private set

    // 相对屏幕宽高比例（跨 Activity、横竖屏自适应）
    var ballRx: Float = 0.02f
    var ballRy: Float = 0.28f
    var panelRx: Float = 0.08f
    var panelRy: Float = 0.16f

    private var lastParentWidth = 0
    private var lastParentHeight = 0

    private val dimRunnable = Runnable {
        if (mode == Mode.BALL && !hidden && autoDimDelayMs > 0L) {
            val targetAlpha = autoDimAlpha.coerceIn(0.15f, 1f)
            val (pw, _) = parentBounds()
            val bw = ballWidthPx()
            val tuck = (bw * 0.35f).toInt()
            if (mountMode == MountMode.WINDOW && wmAttached) {
                hostContainer.animate().alpha(targetAlpha).setDuration(260).start()
                if (snapEdge && pw > 0) {
                    val onLeft = (wmParams.x + bw / 2) < pw / 2
                    val targetX = if (onLeft) -tuck else (pw - bw + tuck)
                    tuckAnim?.cancel()
                    tuckAnim = ValueAnimator.ofInt(wmParams.x, targetX).apply {
                        duration = 260
                        addUpdateListener {
                            wmParams.x = it.animatedValue as Int
                            updateWindowLayoutSafe()
                        }
                        start()
                    }
                }
            } else {
                ballContainer.animate().alpha(targetAlpha).setDuration(260).start()
                if (snapEdge && pw > 0) {
                    val onLeft = ballContainer.x + bw / 2f < pw / 2f
                    val targetX = if (onLeft) -tuck.toFloat() else (pw - bw + tuck).toFloat()
                    ObjectAnimator.ofFloat(ballContainer, View.X, targetX).setDuration(260).start()
                }
            }
        }
    }

    init {
        val c = uiContext
        buildDefaultBall(c)
        attachBallDragGesture(c)
        hostContainer.addView(ballContainer)

        panelContainer.background = roundedDrawable(c, theme.panelBg, theme.radiusDp, 1f, theme.border)

        val header = LinearLayout(c).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            OverlayWidgets.makeNonFocusable(this)
            background = topRoundedDrawable(c, theme.headerBg, theme.radiusDp)
            setPadding(dp(c, 12f), dp(c, 8f), dp(c, 8f), dp(c, 8f))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }

        titleTv = TextView(c).apply {
            text = titleText
            setTextColor(theme.textPrimary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            setTypeface(typeface, Typeface.BOLD)
            isFocusable = false
            isFocusableInTouchMode = false
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        header.addView(titleTv)

        miniBtn = makeHeaderAction(c, "—") {
            setMode(if (mode == Mode.MINI) Mode.EXPANDED else Mode.MINI)
        }
        ballBtn = makeHeaderAction(c, "●") {
            setMode(Mode.BALL)
        }
        hideBtn = makeHeaderAction(c, "×") {
            hideWithHint()
        }
        header.addView(miniBtn)
        header.addView(ballBtn)
        header.addView(hideBtn)

        attachHeaderDragGesture(c, header)
        panelContainer.addView(header)

        tabHost.visibility = View.GONE
        panelContainer.addView(tabHost)

        val p = dp(c, 12f)
        defaultContent.setPadding(p, dp(c, 10f), p, dp(c, 12f))
        OverlayWidgets.applySpacing(defaultContent, 8f)
        bodyScroll.addView(defaultContent)
        bodyContainer.addView(
            bodyScroll,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )

        val bodyLp = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            0,
            1f,
        )
        panelContainer.addView(bodyContainer, bodyLp)

        resizeHandle = TextView(c).apply {
            text = "◢"
            setTextColor(theme.textSecondary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            gravity = Gravity.END or Gravity.BOTTOM
            setPadding(dp(c, 10f), dp(c, 2f), dp(c, 6f), dp(c, 4f))
            isFocusable = false
            isFocusableInTouchMode = false
            visibility = if (resizable) View.VISIBLE else View.GONE
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.END or Gravity.BOTTOM,
            )
        }
        attachResizeGesture(c, resizeHandle)
        bodyContainer.addView(resizeHandle)

        panelContainer.layoutParams = FrameLayout.LayoutParams(
            dp(c, panelWidthDp),
            dp(c, panelHeightDp),
        )
        hostContainer.addView(panelContainer)

        // 点击空白外部区域时自动收回输入框焦点与 FLAG_NOT_FOCUSABLE
        hostContainer.setOnTouchListener { _, ev ->
            if (ev.actionMasked == MotionEvent.ACTION_OUTSIDE) {
                setInputEditing(null, false)
            }
            false
        }

        hostContainer.addOnLayoutChangeListener { _, l, t, r, b, _, _, _, _ ->
            if (mountMode == MountMode.DECOR) {
                val w = r - l
                val h = b - t
                if (w > 0 && h > 0 && (w != lastParentWidth || h != lastParentHeight)) {
                    lastParentWidth = w
                    lastParentHeight = h
                    hostContainer.post { applyModeVisibility() }
                }
            }
        }

        applyModeVisibility()
    }

    private fun makeHeaderAction(ctx: Context, symbol: String, onClick: () -> Unit): TextView {
        return TextView(ctx).apply {
            text = symbol
            setTextColor(theme.textSecondary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
            val s = dp(ctx, 28f)
            layoutParams = LinearLayout.LayoutParams(s, s).apply {
                leftMargin = dp(ctx, 2f)
            }
            background = roundedDrawable(ctx, Color.TRANSPARENT, 8f)
            isClickable = true
            isFocusable = false
            isFocusableInTouchMode = false
            setOnClickListener {
                UiBridge.markFocusShield(1200L)
                setInputEditing(null, false)
                onClick()
            }
        }
    }

    private fun buildDefaultBall(ctx: Context) {
        ballContainer.removeAllViews()
        val sizePx = dp(ctx, 48f)
        ballContainer.layoutParams = FrameLayout.LayoutParams(sizePx, sizePx)
        ballContainer.background = roundedDrawable(ctx, theme.ballBg, 99f, 1.5f, theme.border)
        ballContainer.elevation = dp(ctx, 16f).toFloat()

        val bmp = when {
            !iconBase64.isNullOrBlank() -> try {
                val clean = iconBase64!!.substringAfter(",")
                val bytes = Base64.decode(clean, Base64.DEFAULT)
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            } catch (_: Throwable) {
                null
            }
            iconSpec.startsWith("/") && File(iconSpec).exists() -> try {
                BitmapFactory.decodeFile(iconSpec)
            } catch (_: Throwable) {
                null
            }
            else -> null
        }

        if (bmp != null) {
            val iv = ImageView(ctx).apply {
                setImageBitmap(bmp)
                scaleType = ImageView.ScaleType.CENTER_CROP
                val pad = dp(ctx, 6f)
                setPadding(pad, pad, pad, pad)
                isFocusable = false
                layoutParams = FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                )
            }
            ballContainer.addView(iv)
        } else {
            val tv = TextView(ctx).apply {
                text = iconSpec.ifBlank { "⚡" }
                setTextColor(theme.ballText)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, if (iconSpec.length <= 2) 20f else 13f)
                setTypeface(typeface, Typeface.BOLD)
                gravity = Gravity.CENTER
                isFocusable = false
                layoutParams = FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                )
            }
            ballContainer.addView(tv)
        }
    }

    fun prepareCustomBallContainer(): LinearLayout {
        val c = uiContext
        ballContainer.removeAllViews()
        ballContainer.layoutParams = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        )
        ballContainer.background = roundedDrawable(c, theme.ballBg, 99f, 1.5f, theme.border)
        val inner = OverlayWidgets.createRow(c).apply {
            setPadding(dp(c, 10f), dp(c, 6f), dp(c, 10f), dp(c, 6f))
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }
        ballContainer.addView(inner)
        return inner
    }

    fun createTab(title: String): LinearLayout {
        val col = OverlayWidgets.createColumn(uiContext).apply {
            val p = dp(uiContext, 12f)
            setPadding(p, dp(uiContext, 8f), p, dp(uiContext, 12f))
        }
        OverlayWidgets.applySpacing(col, 8f)
        tabContents.add(title to col)
        return col
    }

    fun finalizeTabs() {
        if (tabContents.isEmpty()) return
        tabHost.removeAllViews()
        val bar = OverlayWidgets.createTabBar(uiContext, tabContents.map { it.first }, theme) { idx ->
            switchTab(idx)
        }
        tabHost.addView(bar)
        tabHost.visibility = View.VISIBLE
        switchTab(activeTabIndex.coerceIn(0, tabContents.lastIndex))
    }

    private fun switchTab(idx: Int) {
        if (idx !in tabContents.indices) return
        setInputEditing(null, false)
        activeTabIndex = idx
        bodyScroll.removeAllViews()
        val target = tabContents[idx].second
        (target.parent as? ViewGroup)?.removeView(target)
        bodyScroll.addView(target)
    }

    private fun parentBounds(): Pair<Int, Int> {
        val act = attachedActivityRef?.get()
        val decor = act?.window?.decorView
        if (decor != null && decor.width > 0 && decor.height > 0) {
            return decor.width to decor.height
        }
        if (mountMode == MountMode.DECOR && hostContainer.width > 0 && hostContainer.height > 0) {
            return hostContainer.width to hostContainer.height
        }
        val dm = uiContext.resources.displayMetrics
        return dm.widthPixels.coerceAtLeast(1) to dm.heightPixels.coerceAtLeast(1)
    }

    private fun ballWidthPx(): Int {
        val measured = ballContainer.width
        if (measured > 0) return measured
        return ballContainer.layoutParams?.width?.takeIf { it > 0 } ?: dp(uiContext, 48f)
    }

    private fun ballHeightPx(): Int {
        val measured = ballContainer.height
        if (measured > 0) return measured
        return ballContainer.layoutParams?.height?.takeIf { it > 0 } ?: dp(uiContext, 48f)
    }

    private fun clampCoord(v: Float, minVal: Float, maxVal: Float): Float {
        return if (maxVal <= minVal) minVal else v.coerceIn(minVal, maxVal)
    }

    private fun effectivePanelWidthPx(pw: Int): Int {
        val desired = dp(uiContext, panelWidthDp)
        val maxW = (pw - dp(uiContext, 16f)).coerceAtLeast(dp(uiContext, 180f))
        return desired.coerceAtMost(maxW)
    }

    private fun effectivePanelHeightPx(ph: Int): Int {
        val desired = dp(uiContext, panelHeightDp)
        val maxH = (ph - dp(uiContext, 48f)).coerceAtLeast(dp(uiContext, 160f))
        return desired.coerceAtMost(maxH)
    }

    private fun restoreUnlockedFocusAncestors() {
        for (vg in unlockedFocusAncestors) {
            vg.descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        }
        unlockedFocusAncestors.clear()
        hostContainer.descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
    }

    private fun unlockFocusAncestors(target: View) {
        restoreUnlockedFocusAncestors()
        var cur: View? = target.parent as? View
        while (cur != null) {
            if (cur is ViewGroup) {
                cur.descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
                unlockedFocusAncestors.add(cur)
                if (cur === hostContainer) break
            }
            cur = cur.parent as? View
        }
        hostContainer.descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
    }

    fun setInputEditing(target: EditText?, editing: Boolean) {
        if (editing && target != null) {
            val existing = activeEditRef?.get()
            if (existing != null && existing !== target) {
                existing.clearFocus()
                existing.isFocusable = false
                existing.isFocusableInTouchMode = false
            }

            UiBridge.markFocusShield(5000L)
            UiBridge.setInputFocusActive(true)
            activeEditRef = WeakReference(target)
            unlockFocusAncestors(target)
            target.isFocusable = true
            target.isFocusableInTouchMode = true
            target.isCursorVisible = true

            if (mountMode == MountMode.WINDOW && wmAttached) {
                wmParams.flags = (baseWmFlags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()) or
                    WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH
                wmParams.softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_PAN
                updateWindowLayoutSafe()
            }

            target.requestFocus()
            val showIme = Runnable {
                if (activeEditRef?.get() !== target || !target.isAttachedToWindow) return@Runnable
                if (!target.isFocused) {
                    target.requestFocus()
                }
                val imm = target.context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                val shown = imm?.showSoftInput(target, 0) ?: false
                if (!shown && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    target.windowInsetsController?.show(WindowInsets.Type.ime())
                }
            }
            target.post(showIme)
            if (mountMode == MountMode.WINDOW) {
                target.postDelayed(showIme, 80L)
            }
        } else {
            val prev = activeEditRef?.get() ?: target
            activeEditRef = null
            if (prev != null) {
                val imm = prev.context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                imm?.hideSoftInputFromWindow(prev.windowToken, 0)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && prev.isFocused) {
                    prev.windowInsetsController?.hide(WindowInsets.Type.ime())
                }
                prev.clearFocus()
                prev.isFocusable = false
                prev.isFocusableInTouchMode = false
            }
            restoreUnlockedFocusAncestors()
            if (mountMode == MountMode.WINDOW && wmAttached) {
                wmParams.flags = baseWmFlags
                updateWindowLayoutSafe()
            }
            UiBridge.setInputFocusActive(false)
            UiBridge.markFocusShield(800L)
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun attachBallDragGesture(ctx: Context) {
        val slop = ViewConfiguration.get(ctx).scaledTouchSlop
        var downRawX = 0f
        var downRawY = 0f
        var startX = 0f
        var startY = 0f
        var dragging = false
        var longPressed = false

        val longPressRunnable = Runnable {
            if (!dragging) {
                longPressed = true
                hideWithHint()
            }
        }

        ballContainer.setOnTouchListener { v, ev ->
            UiBridge.markFocusShield(1200L)
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    cancelDim()
                    downRawX = ev.rawX
                    downRawY = ev.rawY
                    if (mountMode == MountMode.WINDOW && wmAttached) {
                        startX = wmParams.x.toFloat()
                        startY = wmParams.y.toFloat()
                    } else {
                        startX = v.x
                        startY = v.y
                    }
                    dragging = false
                    longPressed = false
                    mainHandler.postDelayed(longPressRunnable, 650L)
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = ev.rawX - downRawX
                    val dy = ev.rawY - downRawY
                    if (!dragging && (abs(dx) > slop || abs(dy) > slop)) {
                        dragging = true
                        mainHandler.removeCallbacks(longPressRunnable)
                    }
                    if (dragging) {
                        val (pw, ph) = parentBounds()
                        val bw = ballWidthPx()
                        val bh = ballHeightPx()
                        val nx = clampCoord(startX + dx, 0f, (pw - bw).toFloat())
                        val ny = clampCoord(startY + dy, dp(ctx, 16f).toFloat(), (ph - bh).toFloat())
                        if (mountMode == MountMode.WINDOW && wmAttached) {
                            wmParams.x = nx.toInt()
                            wmParams.y = ny.toInt()
                            updateWindowLayoutSafe()
                        } else {
                            v.x = nx
                            v.y = ny
                        }
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    mainHandler.removeCallbacks(longPressRunnable)
                    if (longPressed) return@setOnTouchListener true
                    if (!dragging) {
                        setMode(Mode.EXPANDED)
                    } else {
                        val (pw, ph) = parentBounds()
                        val bw = ballWidthPx()
                        val pad = dp(ctx, 6f)
                        if (mountMode == MountMode.WINDOW && wmAttached) {
                            var finalX = wmParams.x
                            if (snapEdge) {
                                finalX = if (wmParams.x + bw / 2 < pw / 2) pad else (pw - bw - pad).coerceAtLeast(0)
                                snapAnim?.cancel()
                                snapAnim = ValueAnimator.ofInt(wmParams.x, finalX).apply {
                                    duration = 180
                                    addUpdateListener {
                                        wmParams.x = it.animatedValue as Int
                                        updateWindowLayoutSafe()
                                    }
                                    start()
                                }
                            }
                            ballRx = (finalX.toFloat() / pw).coerceIn(0f, 0.98f)
                            ballRy = (wmParams.y.toFloat() / ph).coerceIn(0.02f, 0.95f)
                        } else {
                            var finalX = v.x
                            if (snapEdge) {
                                finalX = if (v.x + bw / 2f < pw / 2f) pad.toFloat() else (pw - bw - pad).coerceAtLeast(0).toFloat()
                                ObjectAnimator.ofFloat(v, View.X, finalX).setDuration(180).start()
                            }
                            ballRx = (finalX / pw).coerceIn(0f, 0.98f)
                            ballRy = (v.y / ph).coerceIn(0.02f, 0.95f)
                        }
                        scheduleDim()
                    }
                    true
                }
                else -> false
            }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun attachHeaderDragGesture(ctx: Context, header: View) {
        var downRawX = 0f
        var downRawY = 0f
        var startX = 0f
        var startY = 0f

        header.setOnTouchListener { _, ev ->
            UiBridge.markFocusShield(1200L)
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downRawX = ev.rawX
                    downRawY = ev.rawY
                    if (mountMode == MountMode.WINDOW && wmAttached) {
                        startX = wmParams.x.toFloat()
                        startY = wmParams.y.toFloat()
                    } else {
                        startX = panelContainer.x
                        startY = panelContainer.y
                    }
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val (pw, ph) = parentBounds()
                    val panW = panelContainer.width.takeIf { it > 0 } ?: effectivePanelWidthPx(pw)
                    val panH = panelContainer.height.takeIf { it > 0 } ?: dp(ctx, 48f)
                    val nx = clampCoord(startX + (ev.rawX - downRawX), 0f, (pw - panW).toFloat())
                    val ny = clampCoord(startY + (ev.rawY - downRawY), dp(ctx, 16f).toFloat(), (ph - panH).toFloat())
                    if (mountMode == MountMode.WINDOW && wmAttached) {
                        wmParams.x = nx.toInt()
                        wmParams.y = ny.toInt()
                        updateWindowLayoutSafe()
                    } else {
                        panelContainer.x = nx
                        panelContainer.y = ny
                    }
                    panelRx = (nx / pw).coerceIn(0f, 0.95f)
                    panelRy = (ny / ph).coerceIn(0.02f, 0.95f)
                    true
                }
                else -> false
            }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun attachResizeGesture(ctx: Context, handle: View) {
        var downX = 0f
        var downY = 0f
        var startW = 0
        var startH = 0
        val minW = dp(ctx, 210f)
        val minH = dp(ctx, 180f)

        handle.setOnTouchListener { _, ev ->
            UiBridge.markFocusShield(1200L)
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = ev.rawX
                    downY = ev.rawY
                    startW = panelContainer.width.coerceAtLeast(minW)
                    startH = panelContainer.height.coerceAtLeast(minH)
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val (pw, ph) = parentBounds()
                    val safeMinW = minW.coerceAtMost(pw.coerceAtLeast(1))
                    val safeMinH = minH.coerceAtMost(ph.coerceAtLeast(1))
                    val nw = (startW + (ev.rawX - downX).toInt()).coerceIn(safeMinW, (pw - dp(ctx, 12f)).coerceAtLeast(safeMinW))
                    val nh = (startH + (ev.rawY - downY).toInt()).coerceIn(safeMinH, (ph - dp(ctx, 40f)).coerceAtLeast(safeMinH))
                    val lp = panelContainer.layoutParams
                    lp.width = nw
                    lp.height = nh
                    panelContainer.layoutParams = lp
                    val density = ctx.resources.displayMetrics.density.coerceAtLeast(1f)
                    panelWidthDp = nw / density
                    panelHeightDp = nh / density
                    if (mountMode == MountMode.WINDOW && wmAttached && mode == Mode.EXPANDED) {
                        wmParams.width = nw
                        wmParams.height = nh
                        updateWindowLayoutSafe()
                    }
                    true
                }
                else -> false
            }
        }
    }

    fun setMode(newMode: Mode) {
        UiBridge.markFocusShield(1200L)
        if (newMode != Mode.EXPANDED) {
            setInputEditing(null, false)
        }
        mode = newMode
        hidden = false
        applyModeVisibility()
    }

    fun hideWithHint() {
        setInputEditing(null, false)
        hidden = true
        applyModeVisibility()
        UiBridge.toast("悬浮窗已隐藏，快速连按两下音量键可重新呼出")
    }

    private fun applyModeVisibility() {
        cancelDim(reposition = false)
        if (hidden) {
            hostContainer.visibility = View.GONE
            if (mountMode == MountMode.WINDOW && wmAttached) {
                wmParams.width = 0
                wmParams.height = 0
                updateWindowLayoutSafe()
            }
            return
        }
        hostContainer.visibility = View.VISIBLE
        hostContainer.alpha = 1f
        when (mode) {
            Mode.BALL -> {
                ballContainer.visibility = View.VISIBLE
                panelContainer.visibility = View.GONE
                ballContainer.alpha = 1f
                if (mountMode == MountMode.WINDOW) {
                    wmParams.width = WindowManager.LayoutParams.WRAP_CONTENT
                    wmParams.height = WindowManager.LayoutParams.WRAP_CONTENT
                }
                scheduleDim()
            }
            Mode.MINI -> {
                ballContainer.visibility = View.GONE
                panelContainer.visibility = View.VISIBLE
                tabHost.visibility = View.GONE
                bodyContainer.visibility = View.GONE
                val (pw, _) = parentBounds()
                val panW = effectivePanelWidthPx(pw)
                val lp = panelContainer.layoutParams
                lp.width = panW
                lp.height = ViewGroup.LayoutParams.WRAP_CONTENT
                panelContainer.layoutParams = lp
                if (mountMode == MountMode.WINDOW) {
                    wmParams.width = panW
                    wmParams.height = WindowManager.LayoutParams.WRAP_CONTENT
                }
                miniBtn.text = "+"
            }
            Mode.EXPANDED -> {
                ballContainer.visibility = View.GONE
                panelContainer.visibility = View.VISIBLE
                if (tabContents.isNotEmpty()) tabHost.visibility = View.VISIBLE
                bodyContainer.visibility = View.VISIBLE
                val (pw, ph) = parentBounds()
                val panW = effectivePanelWidthPx(pw)
                val panH = effectivePanelHeightPx(ph)
                val lp = panelContainer.layoutParams
                lp.width = panW
                lp.height = panH
                panelContainer.layoutParams = lp
                if (mountMode == MountMode.WINDOW) {
                    wmParams.width = panW
                    wmParams.height = panH
                }
                miniBtn.text = "—"
            }
        }
        applyStoredPositions()
    }

    private fun applyStoredPositions() {
        val (pw, ph) = parentBounds()
        if (pw <= 0 || ph <= 0) return

        val bw = ballWidthPx()
        val bh = ballHeightPx()
        val minY = dp(uiContext, 16f).toFloat()
        val bx = clampCoord(pw * ballRx, 0f, (pw - bw).toFloat())
        val by = clampCoord(ph * ballRy, minY, (ph - bh).toFloat())

        val panW = effectivePanelWidthPx(pw)
        val panH = if (mode == Mode.MINI) {
            panelContainer.height.takeIf { it > 0 } ?: dp(uiContext, 48f)
        } else {
            effectivePanelHeightPx(ph)
        }
        val px = clampCoord(pw * panelRx, 0f, (pw - panW).toFloat())
        val py = clampCoord(ph * panelRy, minY, (ph - panH).toFloat())

        if (mountMode == MountMode.WINDOW) {
            ballContainer.x = 0f
            ballContainer.y = 0f
            panelContainer.x = 0f
            panelContainer.y = 0f
            if (!hidden) {
                if (mode == Mode.BALL) {
                    wmParams.x = bx.toInt()
                    wmParams.y = by.toInt()
                } else {
                    wmParams.x = px.toInt()
                    wmParams.y = py.toInt()
                }
                if (wmAttached) updateWindowLayoutSafe()
            }
        } else {
            ballContainer.x = bx
            ballContainer.y = by
            panelContainer.x = px
            panelContainer.y = py
        }
    }

    private fun updateWindowLayoutSafe() {
        if (!wmAttached) return
        val act = wmActivityRef?.get() ?: return
        if (act.isFinishing || act.isDestroyed) return
        try {
            if (hostContainer.isAttachedToWindow) {
                act.windowManager.updateViewLayout(hostContainer, wmParams)
            }
        } catch (_: Throwable) {
        }
    }

    private fun scheduleDim() {
        mainHandler.removeCallbacks(dimRunnable)
        if (autoDimDelayMs > 0L && mode == Mode.BALL && !hidden) {
            mainHandler.postDelayed(dimRunnable, autoDimDelayMs)
        }
    }

    private fun cancelDim(reposition: Boolean = true) {
        mainHandler.removeCallbacks(dimRunnable)
        snapAnim?.cancel()
        tuckAnim?.cancel()
        hostContainer.animate().cancel()
        hostContainer.alpha = 1f
        ballContainer.animate().cancel()
        ballContainer.alpha = 1f
        if (reposition && mode == Mode.BALL) {
            applyStoredPositions()
        }
    }

    fun copyStateFrom(prev: FloatingOverlay) {
        this.mode = prev.mode
        this.hidden = prev.hidden
        this.ballRx = prev.ballRx
        this.ballRy = prev.ballRy
        this.panelRx = prev.panelRx
        this.panelRy = prev.panelRy
        this.activeTabIndex = prev.activeTabIndex
        applyModeVisibility()
    }

    private fun detachWindowOnly() {
        pendingWindowAttach = false
        val prevAct = wmActivityRef?.get() ?: attachedActivityRef?.get()
        val shouldRemoveFromWm = wmAttached || (hostContainer.parent != null && hostContainer.parent !is ViewGroup)
        wmActivityRef = null
        wmAttached = false
        if (shouldRemoveFromWm && prevAct != null) {
            runCatching { prevAct.windowManager.removeViewImmediate(hostContainer) }
        }
        (hostContainer.parent as? ViewGroup)?.removeView(hostContainer)
    }

    private fun attachDecorFallback(activity: Activity) {
        try {
            detachWindowOnly()
            if (hostContainer.parent != null) {
                val p = hostContainer.parent
                if (p is ViewGroup) {
                    p.removeView(hostContainer)
                } else {
                    runCatching { activity.windowManager.removeViewImmediate(hostContainer) }
                }
            }
            if (hostContainer.parent != null) {
                Log.w("Splyra", "decor fallback skipped: hostContainer still has parent ${hostContainer.parent}")
                return
            }
            mountMode = MountMode.DECOR
            hostContainer.setWillNotDraw(false)
            hostContainer.elevation = dp(uiContext, 24f).toFloat()
            hostContainer.layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            val decor = activity.window?.decorView as? ViewGroup ?: return
            decor.addView(
                hostContainer,
                ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                ),
            )
            hostContainer.bringToFront()
            applyModeVisibility()
            hostContainer.post { applyStoredPositions() }
        } catch (t: Throwable) {
            Log.w("Splyra", "decor fallback failed: $t")
        }
    }

    private fun attachWindowNow(activity: Activity) {
        pendingWindowAttach = false
        if (closed || activity.isFinishing || activity.isDestroyed) return
        if (attachedActivityRef?.get() !== activity) return
        val decor = activity.window?.decorView ?: return
        val token = decor.windowToken
        if (token == null) {
            if (!pendingWindowAttach) {
                pendingWindowAttach = true
                decor.post { attachWindowNow(activity) }
            }
            return
        }

        if (wmAttached && wmActivityRef?.get() === activity && (hostContainer.isAttachedToWindow || hostContainer.parent != null)) {
            applyStoredPositions()
            return
        }

        detachWindowOnly()
        hostContainer.setWillNotDraw(true)
        hostContainer.elevation = 0f
        applyModeVisibility()
        wmParams.token = token
        wmParams.flags = baseWmFlags
        hostContainer.layoutParams = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        )

        try {
            activity.windowManager.addView(hostContainer, wmParams)
            wmAttached = true
            wmActivityRef = WeakReference(activity)
            applyModeVisibility()
        } catch (t: Throwable) {
            Log.w("Splyra", "window addView failed, fallback to decor: $t")
            attachDecorFallback(activity)
        }
    }

    fun attachToActivity(activity: Activity) {
        if (closed || activity.isFinishing || activity.isDestroyed) return
        uiContext.baseContext = activity
        attachedActivityRef = WeakReference(activity)

        if (mountMode == MountMode.WINDOW) {
            attachWindowNow(activity)
            return
        }

        val decor = activity.window?.decorView as? ViewGroup ?: return
        val curParent = hostContainer.parent as? ViewGroup
        if (curParent === decor) {
            hostContainer.setWillNotDraw(false)
            hostContainer.bringToFront()
            hostContainer.requestLayout()
            hostContainer.post { applyStoredPositions() }
            return
        }
        detachWindowOnly()
        hostContainer.setWillNotDraw(false)
        hostContainer.elevation = dp(uiContext, 24f).toFloat()
        hostContainer.layoutParams = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        )
        decor.addView(
            hostContainer,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        hostContainer.bringToFront()
        applyModeVisibility()
        hostContainer.post { applyStoredPositions() }
    }

    fun onActivityDestroyed(activity: Activity) {
        if (wmActivityRef?.get() === activity) {
            detachWindowOnly()
        } else {
            val decor = activity.window?.decorView as? ViewGroup
            if (decor != null && hostContainer.parent === decor) {
                decor.removeView(hostContainer)
            }
        }
        if (uiContext.baseContext === activity) {
            uiContext.baseContext = activity.applicationContext
        }
    }

    /**
     * 急救重载：强制取消隐藏、清除输入焦点、剥离旧窗口/父级并置顶重挂到当前 Activity、回正坐标并弹跳提示
     */
    fun rescue(activity: Activity) {
        if (closed || activity.isFinishing || activity.isDestroyed) return
        UiBridge.markFocusShield(1800L)
        setInputEditing(null, false)
        hidden = false
        cancelDim(reposition = false)
        uiContext.baseContext = activity
        attachedActivityRef = WeakReference(activity)

        detachWindowOnly()

        ballRx = ballRx.coerceIn(0.02f, 0.85f)
        ballRy = ballRy.coerceIn(0.08f, 0.82f)
        panelRx = panelRx.coerceIn(0.03f, 0.70f)
        panelRy = panelRy.coerceIn(0.06f, 0.70f)

        if (mountMode == MountMode.WINDOW) {
            attachWindowNow(activity)
        } else {
            val decor = activity.window?.decorView as? ViewGroup ?: return
            hostContainer.setWillNotDraw(false)
            hostContainer.elevation = dp(uiContext, 24f).toFloat()
            hostContainer.layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            decor.addView(
                hostContainer,
                ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                ),
            )
            hostContainer.bringToFront()
            applyModeVisibility()
        }

        hostContainer.post {
            applyStoredPositions()
            val target = if (mode == Mode.BALL) ballContainer else panelContainer
            target.scaleX = 0.82f
            target.scaleY = 0.82f
            target.animate().scaleX(1f).scaleY(1f).setDuration(200).start()
        }
    }

    fun detach() {
        closed = true
        setInputEditing(null, false)
        cancelDim(reposition = false)
        detachWindowOnly()
        attachedActivityRef?.get()?.let { act ->
            if (uiContext.baseContext === act) {
                uiContext.baseContext = act.applicationContext
            }
        }
        attachedActivityRef = null
    }
}
