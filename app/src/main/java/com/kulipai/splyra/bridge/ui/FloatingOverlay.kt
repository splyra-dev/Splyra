package com.kulipai.splyra.bridge.ui

import android.animation.ObjectAnimator
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Typeface
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.io.File
import kotlin.math.abs

/**
 * 单个可定制三态悬浮窗实例（BALL 图标球 <-> MINI 标题条 <-> EXPANDED 面板）。
 * - 零权限挂载在目标 Activity DecorView 上，随 onActivityResumed 自动迁移；
 * - 支持吸边动画、闲置半透明缩边、长按隐身、右下角拖拽缩放、自定义球体 View；
 * - 支持双按音量键急救重载置顶（rescue）。
 */
internal class FloatingOverlay(
    val id: String,
    ctx: Context,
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
) {
    enum class Mode { BALL, MINI, EXPANDED }

    private val mainHandler = Handler(Looper.getMainLooper())

    // 占满 DecorView 但不拦截空白区域点击的轻量宿主容器
    val hostContainer: FrameLayout = FrameLayout(ctx).apply {
        layoutParams = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        )
        elevation = dp(ctx, 24f).toFloat()
        clipChildren = false
        clipToPadding = false
    }

    val ballContainer: FrameLayout = FrameLayout(ctx)
    val panelContainer: LinearLayout = LinearLayout(ctx).apply {
        orientation = LinearLayout.VERTICAL
        elevation = dp(ctx, 18f).toFloat()
        alpha = panelAlpha.coerceIn(0.25f, 1.0f)
    }

    val tabHost: FrameLayout = FrameLayout(ctx)
    val bodyContainer: FrameLayout = FrameLayout(ctx)
    private val bodyScroll: ScrollView = OverlayWidgets.createScroll(ctx)
    val defaultContent: LinearLayout = OverlayWidgets.createColumn(ctx)

    private val titleTv: TextView
    private val miniBtn: TextView
    private val ballBtn: TextView
    private val hideBtn: TextView
    private val resizeHandle: TextView

    private val tabContents = ArrayList<Pair<String, LinearLayout>>()
    private var activeTabIndex = 0
    private var hasCustomBall = false

    @Volatile
    var mode: Mode = if (initialExpanded) Mode.EXPANDED else Mode.BALL
        private set
    @Volatile
    var hidden: Boolean = false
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
            ballContainer.animate().alpha(autoDimAlpha.coerceIn(0.15f, 1f)).setDuration(260).start()
            val pw = hostContainer.width
            if (snapEdge && pw > 0) {
                val bw = ballContainer.width.coerceAtLeast(dp(ballContainer.context, 48f))
                val tuck = bw * 0.35f
                val onLeft = ballContainer.x + bw / 2f < pw / 2f
                val targetX = if (onLeft) -tuck else (pw - bw + tuck)
                ObjectAnimator.ofFloat(ballContainer, View.X, targetX).setDuration(260).start()
            }
        }
    }

    init {
        val c = ctx
        // 1. 构造默认悬浮球
        buildDefaultBall(c)
        attachBallDragGesture(c)
        hostContainer.addView(ballContainer)

        // 2. 构造面板外壳
        panelContainer.background = roundedDrawable(c, theme.panelBg, theme.radiusDp, 1f, theme.border)

        val header = LinearLayout(c).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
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

        // 分页栏容器（默认隐藏，当存在 >= 2 个 Tab 时显示）
        tabHost.visibility = View.GONE
        panelContainer.addView(tabHost)

        // 主内容区（可滚动）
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

        // 右下角缩放抓手
        resizeHandle = TextView(c).apply {
            text = "◢"
            setTextColor(theme.textSecondary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            gravity = Gravity.END or Gravity.BOTTOM
            setPadding(dp(c, 10f), dp(c, 2f), dp(c, 6f), dp(c, 4f))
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

        hostContainer.addOnLayoutChangeListener { _, l, t, r, b, _, _, _, _ ->
            val w = r - l
            val h = b - t
            if (w > 0 && h > 0 && (w != lastParentWidth || h != lastParentHeight)) {
                lastParentWidth = w
                lastParentHeight = h
                applyStoredPositions()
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
            setOnClickListener { onClick() }
        }
    }

    private fun buildDefaultBall(ctx: Context) {
        ballContainer.removeAllViews()
        val sizePx = dp(ctx, 48f)
        ballContainer.layoutParams = FrameLayout.LayoutParams(sizePx, sizePx)
        ballContainer.background = roundedDrawable(ctx, theme.ballBg, 99f, 1.5f, theme.border)
        ballContainer.elevation = dp(ctx, 16f).toFloat()

        // 优先加载 Base64 / 本地图片图标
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
                layoutParams = FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                )
            }
            ballContainer.addView(tv)
        }
    }

    fun prepareCustomBallContainer(): LinearLayout {
        hasCustomBall = true
        val c = ballContainer.context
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
        val c = hostContainer.context
        val col = OverlayWidgets.createColumn(c).apply {
            val p = dp(c, 12f)
            setPadding(p, dp(c, 8f), p, dp(c, 12f))
        }
        OverlayWidgets.applySpacing(col, 8f)
        tabContents.add(title to col)
        return col
    }

    fun finalizeTabs() {
        if (tabContents.isEmpty()) return
        val c = hostContainer.context
        tabHost.removeAllViews()
        if (tabContents.size >= 1) {
            val bar = OverlayWidgets.createTabBar(c, tabContents.map { it.first }, theme) { idx ->
                switchTab(idx)
            }
            tabHost.addView(bar)
            tabHost.visibility = View.VISIBLE
            switchTab(activeTabIndex.coerceIn(0, tabContents.lastIndex))
        }
    }

    private fun switchTab(idx: Int) {
        if (idx !in tabContents.indices) return
        activeTabIndex = idx
        bodyScroll.removeAllViews()
        val target = tabContents[idx].second
        (target.parent as? ViewGroup)?.removeView(target)
        bodyScroll.addView(target)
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
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    cancelDim()
                    downRawX = ev.rawX
                    downRawY = ev.rawY
                    startX = v.x
                    startY = v.y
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
                        val pw = hostContainer.width.coerceAtLeast(1)
                        val ph = hostContainer.height.coerceAtLeast(1)
                        val nx = (startX + dx).coerceIn(0f, (pw - v.width).coerceAtLeast(0).toFloat())
                        val ny = (startY + dy).coerceIn(dp(ctx, 24f).toFloat(), (ph - v.height).coerceAtLeast(0).toFloat())
                        v.x = nx
                        v.y = ny
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    mainHandler.removeCallbacks(longPressRunnable)
                    if (longPressed) return@setOnTouchListener true
                    if (!dragging) {
                        setMode(Mode.EXPANDED)
                    } else {
                        val pw = hostContainer.width.coerceAtLeast(1)
                        val ph = hostContainer.height.coerceAtLeast(1)
                        var finalX = v.x
                        if (snapEdge) {
                            val pad = dp(ctx, 6f).toFloat()
                            finalX = if (v.x + v.width / 2f < pw / 2f) pad else (pw - v.width - pad).coerceAtLeast(0f)
                            ObjectAnimator.ofFloat(v, View.X, finalX).setDuration(180).start()
                        }
                        ballRx = (finalX / pw).coerceIn(0f, 0.98f)
                        ballRy = (v.y / ph).coerceIn(0.02f, 0.95f)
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
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downRawX = ev.rawX
                    downRawY = ev.rawY
                    startX = panelContainer.x
                    startY = panelContainer.y
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val pw = hostContainer.width.coerceAtLeast(1)
                    val ph = hostContainer.height.coerceAtLeast(1)
                    val nx = (startX + (ev.rawX - downRawX)).coerceIn(0f, (pw - panelContainer.width).coerceAtLeast(0).toFloat())
                    val ny = (startY + (ev.rawY - downRawY)).coerceIn(dp(ctx, 20f).toFloat(), (ph - panelContainer.height).coerceAtLeast(0).toFloat())
                    panelContainer.x = nx
                    panelContainer.y = ny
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
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = ev.rawX
                    downY = ev.rawY
                    startW = panelContainer.width
                    startH = panelContainer.height
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val pw = hostContainer.width.coerceAtLeast(minW)
                    val ph = hostContainer.height.coerceAtLeast(minH)
                    val nw = (startW + (ev.rawX - downX).toInt()).coerceIn(minW, pw - dp(ctx, 12f))
                    val nh = (startH + (ev.rawY - downY).toInt()).coerceIn(minH, ph - dp(ctx, 40f))
                    val lp = panelContainer.layoutParams
                    lp.width = nw
                    lp.height = nh
                    panelContainer.layoutParams = lp
                    true
                }
                else -> false
            }
        }
    }

    fun setMode(newMode: Mode) {
        mode = newMode
        hidden = false
        applyModeVisibility()
    }

    fun hideWithHint() {
        hidden = true
        applyModeVisibility()
        UiBridge.toast("悬浮窗已隐藏，快速连按两下音量键可重新呼出")
    }

    private fun applyModeVisibility() {
        cancelDim()
        if (hidden) {
            hostContainer.visibility = View.GONE
            return
        }
        hostContainer.visibility = View.VISIBLE
        when (mode) {
            Mode.BALL -> {
                ballContainer.visibility = View.VISIBLE
                panelContainer.visibility = View.GONE
                ballContainer.alpha = 1f
                scheduleDim()
            }
            Mode.MINI -> {
                ballContainer.visibility = View.GONE
                panelContainer.visibility = View.VISIBLE
                tabHost.visibility = View.GONE
                bodyContainer.visibility = View.GONE
                val lp = panelContainer.layoutParams
                lp.height = ViewGroup.LayoutParams.WRAP_CONTENT
                panelContainer.layoutParams = lp
                miniBtn.text = "+"
            }
            Mode.EXPANDED -> {
                ballContainer.visibility = View.GONE
                panelContainer.visibility = View.VISIBLE
                if (tabContents.isNotEmpty()) tabHost.visibility = View.VISIBLE
                bodyContainer.visibility = View.VISIBLE
                val lp = panelContainer.layoutParams
                lp.width = dp(panelContainer.context, panelWidthDp)
                lp.height = dp(panelContainer.context, panelHeightDp)
                panelContainer.layoutParams = lp
                miniBtn.text = "—"
            }
        }
        applyStoredPositions()
    }

    private fun applyStoredPositions() {
        val pw = hostContainer.width
        val ph = hostContainer.height
        if (pw <= 0 || ph <= 0) return

        val bw = ballContainer.width.coerceAtLeast(dp(ballContainer.context, 48f))
        val bh = ballContainer.height.coerceAtLeast(dp(ballContainer.context, 48f))
        ballContainer.x = (pw * ballRx).coerceIn(0f, (pw - bw).coerceAtLeast(0).toFloat())
        ballContainer.y = (ph * ballRy).coerceIn(dp(ballContainer.context, 24f).toFloat(), (ph - bh).coerceAtLeast(0).toFloat())

        val panW = panelContainer.width.coerceAtLeast(dp(panelContainer.context, panelWidthDp))
        val panH = panelContainer.height.coerceAtLeast(dp(panelContainer.context, 80f))
        panelContainer.x = (pw * panelRx).coerceIn(0f, (pw - panW).coerceAtLeast(0).toFloat())
        panelContainer.y = (ph * panelRy).coerceIn(dp(panelContainer.context, 24f).toFloat(), (ph - panH).coerceAtLeast(0).toFloat())
    }

    private fun scheduleDim() {
        mainHandler.removeCallbacks(dimRunnable)
        if (autoDimDelayMs > 0L && mode == Mode.BALL && !hidden) {
            mainHandler.postDelayed(dimRunnable, autoDimDelayMs)
        }
    }

    private fun cancelDim() {
        mainHandler.removeCallbacks(dimRunnable)
        ballContainer.animate().cancel()
        ballContainer.alpha = 1f
        if (hostContainer.width > 0 && mode == Mode.BALL) {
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

    fun attachToActivity(activity: Activity) {
        if (activity.isFinishing || activity.isDestroyed) return
        val decor = activity.window?.decorView as? ViewGroup ?: return
        val curParent = hostContainer.parent as? ViewGroup
        if (curParent === decor) {
            hostContainer.bringToFront()
            return
        }
        curParent?.removeView(hostContainer)
        decor.addView(
            hostContainer,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        hostContainer.bringToFront()
        hostContainer.post { applyStoredPositions() }
    }

    /**
     * 急救重载：强制取消隐藏、剥离旧父级并置顶重挂到当前 Activity DecorView、回正坐标并弹跳提示
     */
    fun rescue(activity: Activity) {
        hidden = false
        cancelDim()
        // 强制重新挂载到 DecorView 最顶层，避免被目标 App 后续 addView 的全屏图层/WebView/Surface 压住
        (hostContainer.parent as? ViewGroup)?.removeView(hostContainer)
        val decor = activity.window?.decorView as? ViewGroup ?: return
        decor.addView(
            hostContainer,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        hostContainer.bringToFront()
        ballRx = ballRx.coerceIn(0.02f, 0.85f)
        ballRy = ballRy.coerceIn(0.08f, 0.82f)
        panelRx = panelRx.coerceIn(0.03f, 0.70f)
        panelRy = panelRy.coerceIn(0.06f, 0.70f)
        applyModeVisibility()
        hostContainer.post {
            applyStoredPositions()
            val target = if (mode == Mode.BALL) ballContainer else panelContainer
            target.scaleX = 0.82f
            target.scaleY = 0.82f
            target.animate().scaleX(1f).scaleY(1f).setDuration(200).start()
        }
    }

    @Volatile
    var closed: Boolean = false
        private set

    fun detach() {
        closed = true
        cancelDim()
        (hostContainer.parent as? ViewGroup)?.removeView(hostContainer)
    }
}
