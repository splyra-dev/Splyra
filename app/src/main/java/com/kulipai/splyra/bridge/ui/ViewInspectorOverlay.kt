package com.kulipai.splyra.bridge.ui

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.util.Log
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.kulipai.splyra.bridge.JavaBridge
import com.kulipai.splyra.bridge.LuaFunctionRef
import java.io.File
import java.io.FileOutputStream
import java.lang.ref.WeakReference
import java.util.Locale

/**
 * 三层专业级屏幕控件吸管遮罩（100% 标准框架 View + GradientDrawable，零自定义 View 子类、零额外权限）：
 * - Pick 层：全屏透明拾取，实时蓝色高亮框 + 顶部/底部防遮挡悬浮提示条
 * - Layer 1 「精准控制」：可拖拽悬浮面板，支持 父控件 / 子控件 / 上一个 / 下一个 / 兄妹与扁平视图树切换
 * - Layer 2 「View 详情页」：全字段双栏属性表（点击任意行复制） + 移除/显隐/转图片PNG/复制 Hook 片段/调用堆栈
 * - Layer 3 「调用堆栈」：创建调用栈展示、框架栈过滤、复制与一键开启 `Ui.trackViewCreation`
 */
internal class ViewInspectorOverlay(
    private val once: Boolean,
    private val logSelection: Boolean,
    private val onSelect: LuaFunctionRef?,
    private val onClosedCallback: (() -> Unit)? = null,
) {
    companion object {
        private const val TAG = "Splyra"

        private val FRAMEWORK_PREFIXES = arrayOf(
            "android.",
            "androidx.",
            "com.android.",
            "java.",
            "javax.",
            "dalvik.",
            "sun.",
            "libcore.",
            "kotlin.",
            "kotlinx.",
            "com.kulipai.splyra.",
            "LSPHooker_",
            "de.robv.",
        )

        private const val BG_CARD = 0xEB0E1117.toInt()
        private const val BG_SHEET = 0xF50A0D12.toInt()
        private const val BG_BTN = 0xFF141820.toInt()
        private const val BORDER_LINE = 0xFF2A313D.toInt()
        private const val TEXT_MAIN = 0xFFE5E7EB.toInt()
        private const val TEXT_DIM = 0xFF9CA3AF.toInt()
        private const val TEXT_AMBER = 0xFFFBBF24.toInt()
        private const val TEXT_GREEN = 0xFF4ADE80.toInt()
        private const val TEXT_BLUE = 0xFF60A5FA.toInt()
        private const val TEXT_PURPLE = 0xFFC084FC.toInt()
    }

    private var activityRef: WeakReference<Activity>? = null
    private var decorRef: WeakReference<ViewGroup>? = null
    private var currentViewRef: WeakReference<View>? = null
    private var closed = false

    private var flatTreeMode = false
    private var filterFrameworkFrames = false

    val hostContainer: FrameLayout
    private val highlightBox: View
    private val liveBanner: TextView

    // Layer 1: 「精准控制」
    private val precisionPanel: LinearLayout
    private val precisionHeader: LinearLayout
    private val precisionSuperTv: TextView
    private val precisionSummaryTv: TextView
    private val precisionStatusTv: TextView
    private val navIndexTv: TextView

    // Layer 2: 「View 详情页」
    private val detailSheet: LinearLayout
    private val detailRowsContainer: LinearLayout
    private val hideToggleBtn: TextView

    // Layer 3: 「调用堆栈」
    private val stackSheet: LinearLayout
    private val stackFilterBtn: TextView
    private val stackBodyContainer: LinearLayout

    init {
        val ctx = JavaBridge.getTopActivity() ?: JavaBridge.getApplication()
            ?: throw IllegalStateException("No Android Context available for ViewInspector")

        hostContainer = FrameLayout(ctx).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            elevation = dp(ctx, 32f).toFloat()
            isClickable = true
            clipChildren = false
            clipToPadding = false
            OverlayWidgets.makeNonFocusable(this)
        }

        // 高亮框
        highlightBox = View(ctx).apply {
            visibility = View.GONE
            background = GradientDrawable().apply {
                setColor(0x332563EB)
                setStroke(dp(ctx, 2f), 0xFF3B82F6.toInt())
                cornerRadius = dp(ctx, 3f).toFloat()
            }
            OverlayWidgets.makeNonFocusable(this)
        }
        hostContainer.addView(highlightBox, FrameLayout.LayoutParams(0, 0))

        // 实时顶部/底部提示条
        liveBanner = TextView(ctx).apply {
            setTextColor(0xFFE2F8FF.toInt())
            textSize = 11.5f
            typeface = Typeface.MONOSPACE
            setPadding(dp(ctx, 10f), dp(ctx, 7f), dp(ctx, 10f), dp(ctx, 7f))
            background = GradientDrawable().apply {
                setColor(0xEB0F172A.toInt())
                setStroke(dp(ctx, 1f), 0xCC3B82F6.toInt())
                cornerRadius = dp(ctx, 10f).toFloat()
            }
            text = "🎯 拖动或点击任意屏幕控件进行吸取"
            OverlayWidgets.makeNonFocusable(this)
        }
        val bannerLp = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        ).apply {
            gravity = Gravity.TOP
            val m = dp(ctx, 12f)
            setMargins(m, dp(ctx, 38f), m, m)
        }
        hostContainer.addView(liveBanner, bannerLp)

        // ==================== Layer 1: 「精准控制」 ====================
        precisionHeader = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(ctx, 14f), dp(ctx, 10f), dp(ctx, 10f), dp(ctx, 10f))
            OverlayWidgets.makeNonFocusable(this)
        }
        val precisionTitle = TextView(ctx).apply {
            text = "精准控制"
            textSize = 14f
            setTextColor(TEXT_MAIN)
            setTypeface(null, Typeface.BOLD)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            OverlayWidgets.makeNonFocusable(this)
        }
        val precisionClose = TextView(ctx).apply {
            text = "✕"
            textSize = 15f
            setTextColor(TEXT_DIM)
            gravity = Gravity.CENTER
            setPadding(dp(ctx, 10f), dp(ctx, 2f), dp(ctx, 10f), dp(ctx, 2f))
            setOnClickListener { UiBridge.stopInspector() }
            OverlayWidgets.makeNonFocusable(this)
        }
        precisionHeader.addView(precisionTitle)
        precisionHeader.addView(precisionClose)

        precisionSuperTv = TextView(ctx).apply {
            textSize = 12f
            typeface = Typeface.MONOSPACE
            setTextColor(TEXT_AMBER)
            OverlayWidgets.makeNonFocusable(this)
        }
        precisionSummaryTv = TextView(ctx).apply {
            textSize = 12f
            typeface = Typeface.MONOSPACE
            setTextColor(Color.WHITE)
            setPadding(0, dp(ctx, 3f), 0, dp(ctx, 6f))
            OverlayWidgets.makeNonFocusable(this)
        }
        precisionStatusTv = TextView(ctx).apply {
            textSize = 11.5f
            typeface = Typeface.MONOSPACE
            gravity = Gravity.END
            setTextColor(TEXT_GREEN)
            OverlayWidgets.makeNonFocusable(this)
        }

        val infoBlock = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(ctx, 12f), dp(ctx, 10f), dp(ctx, 12f), dp(ctx, 10f))
            isClickable = true
            setOnClickListener { openDetailSheet() }
            addView(precisionSuperTv)
            addView(precisionSummaryTv)
            addView(precisionStatusTv)
            OverlayWidgets.makeNonFocusable(this)
        }

        fun makeDividerH(): View = View(ctx).apply {
            setBackgroundColor(BORDER_LINE)
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(ctx, 0.8f).coerceAtLeast(1))
        }

        fun makeDividerV(): View = View(ctx).apply {
            setBackgroundColor(BORDER_LINE)
            layoutParams = LinearLayout.LayoutParams(dp(ctx, 0.8f).coerceAtLeast(1), ViewGroup.LayoutParams.MATCH_PARENT)
        }

        fun makeGridBtn(label: String, color: Int = TEXT_MAIN, weight: Float = 1f, onClick: () -> Unit): TextView {
            return TextView(ctx).apply {
                text = label
                textSize = 13f
                setTextColor(color)
                gravity = Gravity.CENTER
                setPadding(dp(ctx, 6f), dp(ctx, 11f), dp(ctx, 6f), dp(ctx, 11f))
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, weight)
                isClickable = true
                setOnClickListener { onClick() }
                OverlayWidgets.makeNonFocusable(this)
            }
        }

        val row1 = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(makeGridBtn("父控件") { navigateToParent() })
            addView(makeDividerV())
            addView(makeGridBtn("子控件") { navigateToFirstChild() })
            OverlayWidgets.makeNonFocusable(this)
        }

        navIndexTv = TextView(ctx).apply {
            text = "1 / 1"
            textSize = 13f
            setTextColor(TEXT_MAIN)
            typeface = Typeface.MONOSPACE
            gravity = Gravity.CENTER
            setPadding(dp(ctx, 6f), dp(ctx, 11f), dp(ctx, 6f), dp(ctx, 11f))
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            isClickable = true
            setOnClickListener {
                flatTreeMode = !flatTreeMode
                val cur = currentViewRef?.get() ?: return@setOnClickListener
                updateNavCounter(cur)
                UiBridge.toast(if (flatTreeMode) "已切换为: 全局视图树顺序" else "已切换为: 同级兄弟顺序")
            }
            OverlayWidgets.makeNonFocusable(this)
        }

        val row2 = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(makeGridBtn("上一个") { navigateStep(-1) })
            addView(makeDividerV())
            addView(navIndexTv)
            addView(makeDividerV())
            addView(makeGridBtn("下一个") { navigateStep(1) })
            OverlayWidgets.makeNonFocusable(this)
        }

        val row3 = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(makeGridBtn("详情", TEXT_BLUE) { openDetailSheet() })
            addView(makeDividerV())
            addView(makeGridBtn("调用堆栈", TEXT_PURPLE) { openStackSheet() })
            addView(makeDividerV())
            addView(makeGridBtn("继续吸取", TEXT_GREEN) {
                precisionPanel.visibility = View.GONE
                liveBanner.visibility = View.VISIBLE
                liveBanner.text = "🎯 拖动或点击任意屏幕控件进行吸取"
            })
            OverlayWidgets.makeNonFocusable(this)
        }

        precisionPanel = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
            isClickable = true
            elevation = dp(ctx, 12f).toFloat()
            background = GradientDrawable().apply {
                setColor(BG_CARD)
                setStroke(dp(ctx, 1f), BORDER_LINE)
                cornerRadius = dp(ctx, 10f).toFloat()
            }
            addView(precisionHeader)
            addView(makeDividerH())
            addView(infoBlock)
            addView(makeDividerH())
            addView(row1)
            addView(makeDividerH())
            addView(row2)
            addView(makeDividerH())
            addView(row3)
            OverlayWidgets.makeNonFocusable(this)
        }
        val precLp = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        ).apply {
            gravity = Gravity.BOTTOM
            val m = dp(ctx, 20f)
            setMargins(m, m, m, dp(ctx, 32f))
        }
        hostContainer.addView(precisionPanel, precLp)
        installPrecisionDrag()

        // ==================== Layer 2: 「View 详情页」 ====================
        val detailHeader = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(ctx, 14f), dp(ctx, 36f), dp(ctx, 12f), dp(ctx, 12f))
            setBackgroundColor(0xFF070A0E.toInt())
            OverlayWidgets.makeNonFocusable(this)
        }
        val detailTitle = TextView(ctx).apply {
            text = "View"
            textSize = 16f
            setTextColor(Color.WHITE)
            setTypeface(null, Typeface.BOLD)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            OverlayWidgets.makeNonFocusable(this)
        }
        val detailClose = TextView(ctx).apply {
            text = "✕"
            textSize = 17f
            setTextColor(TEXT_MAIN)
            setPadding(dp(ctx, 10f), dp(ctx, 4f), dp(ctx, 10f), dp(ctx, 4f))
            setOnClickListener { detailSheet.visibility = View.GONE }
            OverlayWidgets.makeNonFocusable(this)
        }
        detailHeader.addView(detailTitle)
        detailHeader.addView(detailClose)

        detailRowsContainer = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            OverlayWidgets.makeNonFocusable(this)
        }
        val detailScroll = ScrollView(ctx).apply {
            isFillViewport = true
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
            addView(detailRowsContainer)
            OverlayWidgets.makeNonFocusable(this)
        }

        fun makeActionCell(label: String, weight: Float = 1f, textColor: Int = TEXT_MAIN, onClick: () -> Unit): TextView {
            return TextView(ctx).apply {
                text = label
                textSize = 13.5f
                setTextColor(textColor)
                gravity = Gravity.CENTER
                setPadding(dp(ctx, 8f), dp(ctx, 13f), dp(ctx, 8f), dp(ctx, 13f))
                setBackgroundColor(BG_BTN)
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, weight)
                isClickable = true
                setOnClickListener { onClick() }
                OverlayWidgets.makeNonFocusable(this)
            }
        }

        hideToggleBtn = makeActionCell("隐藏控件") { toggleViewVisibility() }
        val actRow1 = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(makeActionCell("移除控件", textColor = 0xFFFCA5A5.toInt()) { removeCurrentView() })
            addView(makeDividerV())
            addView(hideToggleBtn)
            OverlayWidgets.makeNonFocusable(this)
        }
        val actRow2 = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(makeActionCell("控件转图片", textColor = TEXT_BLUE) { exportViewToPng() })
            addView(makeDividerV())
            addView(makeActionCell("复制 Hook 片段", textColor = TEXT_GREEN) { copyHookSnippet() })
            OverlayWidgets.makeNonFocusable(this)
        }
        val stackActionBtn = TextView(ctx).apply {
            text = "调用堆栈"
            textSize = 13.5f
            setTextColor(TEXT_PURPLE)
            gravity = Gravity.CENTER
            setPadding(dp(ctx, 8f), dp(ctx, 13f), dp(ctx, 8f), dp(ctx, 13f))
            setBackgroundColor(BG_BTN)
            isClickable = true
            setOnClickListener { openStackSheet() }
            OverlayWidgets.makeNonFocusable(this)
        }

        detailSheet = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
            isClickable = true
            setBackgroundColor(BG_SHEET)
            addView(detailHeader)
            addView(makeDividerH())
            addView(detailScroll)
            addView(makeDividerH())
            addView(actRow1)
            addView(makeDividerH())
            addView(actRow2)
            addView(makeDividerH())
            addView(stackActionBtn)
            setPadding(0, 0, 0, dp(ctx, 20f))
            OverlayWidgets.makeNonFocusable(this)
        }
        hostContainer.addView(
            detailSheet,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )

        // ==================== Layer 3: 「调用堆栈」 ====================
        val stackHeader = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(ctx, 12f), dp(ctx, 12f), dp(ctx, 12f), dp(ctx, 12f))
            setBackgroundColor(0xFF070A0E.toInt())
            OverlayWidgets.makeNonFocusable(this)
        }
        val stackCopyBtn = TextView(ctx).apply {
            text = "📋 复制"
            textSize = 13f
            setTextColor(TEXT_BLUE)
            setPadding(dp(ctx, 8f), dp(ctx, 4f), dp(ctx, 10f), dp(ctx, 4f))
            setOnClickListener { copyCurrentStackText() }
            OverlayWidgets.makeNonFocusable(this)
        }
        val stackTitle = TextView(ctx).apply {
            text = "调用堆栈"
            textSize = 15.5f
            setTextColor(Color.WHITE)
            setTypeface(null, Typeface.BOLD)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            OverlayWidgets.makeNonFocusable(this)
        }
        stackFilterBtn = TextView(ctx).apply {
            text = "过滤: 关"
            textSize = 12.5f
            setTextColor(TEXT_DIM)
            setPadding(dp(ctx, 8f), dp(ctx, 4f), dp(ctx, 10f), dp(ctx, 4f))
            setOnClickListener {
                filterFrameworkFrames = !filterFrameworkFrames
                renderStackBody()
            }
            OverlayWidgets.makeNonFocusable(this)
        }
        val stackCloseBtn = TextView(ctx).apply {
            text = "✕"
            textSize = 16f
            setTextColor(TEXT_MAIN)
            setPadding(dp(ctx, 8f), dp(ctx, 4f), dp(ctx, 6f), dp(ctx, 4f))
            setOnClickListener { stackSheet.visibility = View.GONE }
            OverlayWidgets.makeNonFocusable(this)
        }
        stackHeader.addView(stackCopyBtn)
        stackHeader.addView(stackTitle)
        stackHeader.addView(stackFilterBtn)
        stackHeader.addView(stackCloseBtn)

        stackBodyContainer = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(ctx, 12f), dp(ctx, 10f), dp(ctx, 12f), dp(ctx, 16f))
            OverlayWidgets.makeNonFocusable(this)
        }
        val stackScroll = ScrollView(ctx).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
            addView(stackBodyContainer)
            OverlayWidgets.makeNonFocusable(this)
        }

        val stackCard = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            background = GradientDrawable().apply {
                setColor(0xF70B0E14.toInt())
                setStroke(dp(ctx, 1f), BORDER_LINE)
                cornerRadius = dp(ctx, 10f).toFloat()
            }
            addView(stackHeader)
            addView(makeDividerH())
            addView(stackScroll)
            OverlayWidgets.makeNonFocusable(this)
        }
        val stackCardLp = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        ).apply {
            val mh = dp(ctx, 14f)
            setMargins(mh, dp(ctx, 56f), mh, dp(ctx, 48f))
        }
        stackSheet = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
            isClickable = true
            setBackgroundColor(0x99000000.toInt())
            addView(stackCard, stackCardLp)
            OverlayWidgets.makeNonFocusable(this)
        }
        hostContainer.addView(
            stackSheet,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )

        installTouchPicker()
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun installPrecisionDrag() {
        var downX = 0f
        var downY = 0f
        var startLeft = 0
        var startTop = 0
        precisionHeader.setOnTouchListener { _, ev ->
            val lp = precisionPanel.layoutParams as? FrameLayout.LayoutParams ?: return@setOnTouchListener false
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    val decor = decorRef?.get()
                    if (lp.gravity != (Gravity.TOP or Gravity.LEFT)) {
                        val pLoc = IntArray(2)
                        val dLoc = IntArray(2)
                        precisionPanel.getLocationOnScreen(pLoc)
                        decor?.getLocationOnScreen(dLoc)
                        lp.gravity = Gravity.TOP or Gravity.LEFT
                        lp.leftMargin = pLoc[0] - dLoc[0]
                        lp.topMargin = pLoc[1] - dLoc[1]
                        lp.rightMargin = 0
                        lp.bottomMargin = 0
                        lp.width = precisionPanel.width
                        precisionPanel.layoutParams = lp
                    }
                    downX = ev.rawX
                    downY = ev.rawY
                    startLeft = lp.leftMargin
                    startTop = lp.topMargin
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (ev.rawX - downX).toInt()
                    val dy = (ev.rawY - downY).toInt()
                    lp.leftMargin = startLeft + dx
                    lp.topMargin = startTop + dy
                    precisionPanel.layoutParams = lp
                    true
                }
                else -> true
            }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun installTouchPicker() {
        hostContainer.setOnTouchListener { _, ev ->
            if (detailSheet.visibility == View.VISIBLE || stackSheet.visibility == View.VISIBLE) {
                return@setOnTouchListener true
            }
            val decor = decorRef?.get() ?: return@setOnTouchListener true
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
                    if (ev.actionMasked == MotionEvent.ACTION_DOWN && precisionPanel.visibility == View.VISIBLE) {
                        precisionPanel.visibility = View.GONE
                    }
                    liveBanner.visibility = View.VISIBLE
                    updateBannerPosition(ev.rawY)
                    val hit = hitTestView(decor, ev.rawX, ev.rawY)
                    if (hit != null) {
                        highlightPickedView(hit)
                        val info = JavaBridge.inspectViewMeta(hit)
                        liveBanner.text = buildBannerText(info)
                    } else {
                        highlightBox.visibility = View.GONE
                        liveBanner.text = "🎯 未命中目标 View (${ev.rawX.toInt()}, ${ev.rawY.toInt()})"
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    val hit = hitTestView(decor, ev.rawX, ev.rawY) ?: currentViewRef?.get()
                    if (hit != null) {
                        selectPickedView(hit, fireCallback = true)
                        if (once) {
                            UiBridge.stopInspector()
                        } else {
                            liveBanner.visibility = View.GONE
                            precisionPanel.visibility = View.VISIBLE
                        }
                    }
                    true
                }
                else -> true
            }
        }
    }

    private fun updateBannerPosition(rawY: Float) {
        val decor = decorRef?.get() ?: return
        val h = decor.height
        if (h <= 0) return
        val lp = liveBanner.layoutParams as? FrameLayout.LayoutParams ?: return
        val desiredGravity = if (rawY < h * 0.35f) Gravity.BOTTOM else Gravity.TOP
        if (lp.gravity != desiredGravity) {
            lp.gravity = desiredGravity
            val m = dp(hostContainer.context, 12f)
            if (desiredGravity == Gravity.BOTTOM) {
                lp.setMargins(m, m, m, dp(hostContainer.context, 28f))
            } else {
                lp.setMargins(m, dp(hostContainer.context, 38f), m, m)
            }
            liveBanner.layoutParams = lp
        }
    }

    private fun buildBannerText(info: JavaBridge.ViewInspectInfo): String {
        val sb = StringBuilder(96)
        sb.append("🎯 ").append(info.className)
        if (info.idName != null) sb.append("  ").append(info.idName)
        sb.append('\n').append('[').append(info.x).append(',').append(info.y)
            .append(' ').append(info.width).append('x').append(info.height).append(']')
        if (info.text != null) sb.append("  text=\"").append(info.text).append('"')
        if (info.onClickClass != null) sb.append("\nonClick=").append(info.onClickClass)
        return sb.toString()
    }

    private fun highlightPickedView(view: View) {
        currentViewRef = WeakReference(view)
        val decor = decorRef?.get() ?: return
        val vLoc = IntArray(2)
        val dLoc = IntArray(2)
        runCatching {
            view.getLocationOnScreen(vLoc)
            decor.getLocationOnScreen(dLoc)
        }
        val left = vLoc[0] - dLoc[0]
        val top = vLoc[1] - dLoc[1]
        val w = view.width.coerceAtLeast(2)
        val h = view.height.coerceAtLeast(2)

        val lp = (highlightBox.layoutParams as? FrameLayout.LayoutParams)
            ?: FrameLayout.LayoutParams(w, h)
        lp.width = w
        lp.height = h
        lp.gravity = Gravity.TOP or Gravity.LEFT
        lp.leftMargin = left
        lp.topMargin = top
        highlightBox.layoutParams = lp
        highlightBox.visibility = View.VISIBLE
    }

    private fun selectPickedView(view: View, fireCallback: Boolean) {
        highlightPickedView(view)
        val info = JavaBridge.inspectViewMeta(view)
        liveBanner.text = buildBannerText(info)
        precisionSuperTv.text = info.superClassName ?: info.className
        precisionSummaryTv.text = info.viewToString
        val typeName = if (info.isViewGroup) "ViewGroup" else "View"
        val childStr = if (info.isViewGroup) info.childCount.toString() else "-"
        precisionStatusTv.text = "type: $typeName, child: $childStr   详情 ›"
        updateNavCounter(view)

        if (detailSheet.visibility == View.VISIBLE) {
            populateDetailSheet(view, info)
        }
        if (stackSheet.visibility == View.VISIBLE) {
            renderStackBody()
        }
        if (logSelection) {
            Log.i(TAG, "[ViewInspector]\n${info.toSummaryText()}")
        }
        if (fireCallback && onSelect != null) {
            UiBridge.invokeLuaSafe(onSelect, "onSelect", arrayOf(info.toJson(), view))
        }
    }

    // ==================== 导航辅助 ====================

    private fun collectNavigationList(current: View): List<View> {
        if (!flatTreeMode) {
            val parent = current.parent as? ViewGroup ?: return listOf(current)
            val list = ArrayList<View>(parent.childCount)
            for (i in 0 until parent.childCount) {
                val c = parent.getChildAt(i) ?: continue
                if (c === hostContainer || UiBridge.isOwnOverlayHost(c)) continue
                list.add(c)
            }
            return if (list.isEmpty()) listOf(current) else list
        }
        val decor = decorRef?.get() ?: return listOf(current)
        val flat = ArrayList<View>(64)
        fun walk(v: View) {
            if (v === hostContainer || UiBridge.isOwnOverlayHost(v)) return
            flat.add(v)
            if (v is ViewGroup) {
                for (i in 0 until v.childCount) {
                    val c = v.getChildAt(i) ?: continue
                    walk(c)
                }
            }
        }
        walk(decor)
        return if (flat.isEmpty()) listOf(current) else flat
    }

    private fun updateNavCounter(current: View) {
        val list = collectNavigationList(current)
        val idx = list.indexOfFirst { it === current }.let { if (it >= 0) it + 1 else 1 }
        navIndexTv.text = if (flatTreeMode) "树 $idx/${list.size}" else "$idx / ${list.size}"
    }

    private fun navigateToParent() {
        val cur = currentViewRef?.get() ?: return
        val parent = cur.parent as? View
        if (parent == null || parent === decorRef?.get()?.parent) {
            UiBridge.toast("已到顶层父控件")
            return
        }
        selectPickedView(parent, fireCallback = true)
    }

    private fun navigateToFirstChild() {
        val cur = currentViewRef?.get() as? ViewGroup ?: run {
            UiBridge.toast("当前控件不是 ViewGroup，无子控件")
            return
        }
        for (i in 0 until cur.childCount) {
            val child = cur.getChildAt(i) ?: continue
            if (child !== hostContainer && !UiBridge.isOwnOverlayHost(child)) {
                selectPickedView(child, fireCallback = true)
                return
            }
        }
        UiBridge.toast("当前 ViewGroup 无可用子控件")
    }

    private fun navigateStep(delta: Int) {
        val cur = currentViewRef?.get() ?: return
        val list = collectNavigationList(cur)
        if (list.size <= 1) {
            UiBridge.toast(if (flatTreeMode) "没有更多控件" else "当前层仅此 1 个兄弟控件")
            return
        }
        val idx = list.indexOfFirst { it === cur }.coerceAtLeast(0)
        val nextIdx = (idx + delta + list.size) % list.size
        selectPickedView(list[nextIdx], fireCallback = true)
    }

    // ==================== Layer 2 「View 详情页」 ====================

    private fun openDetailSheet() {
        val cur = currentViewRef?.get() ?: return
        val info = JavaBridge.inspectViewMeta(cur)
        populateDetailSheet(cur, info)
        detailSheet.visibility = View.VISIBLE
    }

    private fun populateDetailSheet(view: View, info: JavaBridge.ViewInspectInfo) {
        val ctx = hostContainer.context
        detailRowsContainer.removeAllViews()
        hideToggleBtn.text = if (view.visibility == View.VISIBLE) "隐藏控件" else "显示控件"

        fun addPropRow(key: String, value: String, copyVal: String = value) {
            val row = LinearLayout(ctx).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(ctx, 14f), dp(ctx, 10f), dp(ctx, 14f), dp(ctx, 10f))
                isClickable = true
                setOnClickListener {
                    UiBridge.copyText(copyVal)
                    UiBridge.toast("已复制 $key: $copyVal")
                }
                OverlayWidgets.makeNonFocusable(this)
            }
            val kTv = TextView(ctx).apply {
                text = key
                textSize = 12.5f
                setTextColor(TEXT_DIM)
                layoutParams = LinearLayout.LayoutParams(dp(ctx, 92f), ViewGroup.LayoutParams.WRAP_CONTENT)
                OverlayWidgets.makeNonFocusable(this)
            }
            val vTv = TextView(ctx).apply {
                text = value
                textSize = 12.5f
                typeface = Typeface.MONOSPACE
                setTextColor(TEXT_MAIN)
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                OverlayWidgets.makeNonFocusable(this)
            }
            row.addView(kTv)
            row.addView(vTv)
            detailRowsContainer.addView(row)
            detailRowsContainer.addView(
                View(ctx).apply {
                    setBackgroundColor(BORDER_LINE)
                    layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1)
                },
            )
        }

        val clsDisplay = if (info.superClassName != null) "${info.className}\n(${info.superClassName})" else info.className
        addPropRow("class", clsDisplay, info.className)
        addPropRow("width", info.pxAndDp(info.width))
        addPropRow("height", info.pxAndDp(info.height))
        addPropRow("bounds", "[${info.x},${info.y} - ${info.x + info.width},${info.y + info.height}]")

        val idVal = info.idFullName ?: info.idName ?: "NO_ID"
        val idDisplay = if (info.idHex != null && info.idFullName != null) "$idVal (${info.idHex})" else idVal
        addPropRow("id", idDisplay, idVal)

        if (info.layoutRes != null) {
            addPropRow("layoutRes", info.layoutRes)
        }
        addPropRow(
            "state",
            "${info.visibility}  enabled=${info.enabled}  clickable=${info.clickable}  alpha=${String.format(Locale.US, "%.2f", info.alpha)}",
        )

        val liLines = ArrayList<String>(4)
        if (info.listenerInfoStr != null) liLines.add(info.listenerInfoStr)
        if (info.onClickClass != null) liLines.add("onClick: ${info.onClickClass}")
        if (info.onLongClickClass != null) liLines.add("onLongClick: ${info.onLongClickClass}")
        if (info.onTouchClass != null) liLines.add("onTouch: ${info.onTouchClass}")
        if (info.onFocusClass != null) liLines.add("onFocus: ${info.onFocusClass}")
        if (info.onCheckedClass != null) liLines.add("onChecked: ${info.onCheckedClass}")
        if (info.onItemClickClass != null) liLines.add("onItemClick: ${info.onItemClickClass}")
        if (liLines.isNotEmpty()) {
            addPropRow("listenerInfo", liLines.joinToString("\n"), info.hookTargetClass())
        }

        val padStr = "left: ${info.pxAndDp(info.padLeft)}\ntop: ${info.pxAndDp(info.padTop)}\nright: ${info.pxAndDp(info.padRight)}\nbottom: ${info.pxAndDp(info.padBottom)}"
        addPropRow("padding", padStr)

        if (info.marginLeft != null && info.marginTop != null && info.marginRight != null && info.marginBottom != null) {
            val mStr = "left: ${info.pxAndDp(info.marginLeft)}\ntop: ${info.pxAndDp(info.marginTop)}\nright: ${info.pxAndDp(info.marginRight)}\nbottom: ${info.pxAndDp(info.marginBottom)}"
            addPropRow("margin", mStr)
        }

        if (info.text != null) addPropRow("text", info.text)
        if (info.hint != null) addPropRow("hint", info.hint)
        if (info.contentDesc != null) addPropRow("contentDesc", info.contentDesc)
        if (info.textSizePx != null) addPropRow("textSize", info.pxAndSp(info.textSizePx))
        if (info.textColorHex != null) addPropRow("textColor", info.textColorHex)
        if (info.hintColorHex != null) addPropRow("hintColor", info.hintColorHex)
        if (info.scaleType != null) addPropRow("scaleType", info.scaleType)
        if (info.drawableDesc != null) addPropRow("drawable", info.drawableDesc)
        if (info.backgroundDesc != null) addPropRow("background", info.backgroundDesc)
        if (info.tagStr != null) addPropRow("tag", info.tagStr)
        addPropRow("path", info.path)
    }

    private fun removeCurrentView() {
        val cur = currentViewRef?.get() ?: return
        val parent = cur.parent as? ViewGroup ?: run {
            UiBridge.toast("无法移除：无 ViewGroup 父容器")
            return
        }
        val idx = parent.indexOfChild(cur)
        val removed = runCatching {
            parent.removeView(cur)
            true
        }.getOrDefault(false)
        if (!removed) {
            UiBridge.toast("移除控件失败")
            return
        }
        UiBridge.toast("已从父容器移除控件")
        val nextTarget: View = when {
            parent.childCount > 0 -> parent.getChildAt(idx.coerceAtMost(parent.childCount - 1)) ?: parent
            else -> parent
        }
        detailSheet.visibility = View.GONE
        selectPickedView(nextTarget, fireCallback = true)
    }

    private fun toggleViewVisibility() {
        val cur = currentViewRef?.get() ?: return
        cur.visibility = if (cur.visibility == View.VISIBLE) View.GONE else View.VISIBLE
        cur.post {
            val info = JavaBridge.inspectViewMeta(cur)
            selectPickedView(cur, fireCallback = false)
            if (detailSheet.visibility == View.VISIBLE) {
                populateDetailSheet(cur, info)
            }
            UiBridge.toast(if (cur.visibility == View.VISIBLE) "控件已设为 VISIBLE" else "控件已设为 GONE")
        }
    }

    private fun exportViewToPng() {
        val cur = currentViewRef?.get() ?: return
        val w = cur.width
        val h = cur.height
        if (w <= 0 || h <= 0) {
            UiBridge.toast("控件尺寸为 0，无法导出图片")
            return
        }
        runCatching {
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            cur.draw(canvas)
            val ctx = hostContainer.context
            val dir = ctx.getExternalFilesDir(null) ?: ctx.filesDir
            if (!dir.exists()) dir.mkdirs()
            val outFile = File(dir, "splyra_view_${System.currentTimeMillis()}.png")
            FileOutputStream(outFile).use { fos ->
                bmp.compress(Bitmap.CompressFormat.PNG, 100, fos)
            }
            bmp.recycle()
            UiBridge.copyText(outFile.absolutePath)
            Log.i(TAG, "[ViewInspector] exported PNG: ${outFile.absolutePath}")
            UiBridge.toast("已保存 PNG 并复制路径:\n${outFile.absolutePath}")
        }.onFailure { err ->
            Log.w(TAG, "[ViewInspector] export PNG failed: $err")
            UiBridge.toast("导出图片失败: ${err.message}")
        }
    }

    private fun copyHookSnippet() {
        val cur = currentViewRef?.get() ?: return
        val info = JavaBridge.inspectViewMeta(cur)
        val targetCls = info.hookTargetClass()
        val snippet = buildString {
            append("-- Splyra ViewInspector Quick Snippet\n")
            if (info.idName != null) append("-- ID: ").append(info.idFullName ?: info.idName).append('\n')
            append("local Java = require(\"Java\")\n")
            if (info.onClickClass != null) {
                append("Java.use(\"").append(info.onClickClass).append("\").onClick:hook(function(chain)\n")
                append("    print(\"clicked ").append(info.idName ?: info.simpleName).append("\")\n")
                append("    return chain:proceed()\n")
                append("end)\n")
            } else {
                append("local insts = Java.choose(\"").append(targetCls).append("\", 10)\n")
                append("print(\"found:\", #insts)\n")
            }
        }
        UiBridge.copyText(snippet)
        UiBridge.toast("已复制 Hook / choose 代码片段")
    }

    // ==================== Layer 3 「调用堆栈」 ====================

    private fun openStackSheet() {
        renderStackBody()
        stackSheet.visibility = View.VISIBLE
    }

    private fun buildStackLines(forCopy: Boolean): List<String> {
        val cur = currentViewRef?.get() ?: return listOf("(no active View)")
        val frames = UiBridge.getViewCreationStack(cur)
        if (frames != null && frames.isNotEmpty()) {
            val out = ArrayList<String>(frames.size)
            for (el in frames) {
                val cls = el.className
                if (filterFrameworkFrames && FRAMEWORK_PREFIXES.any { cls.startsWith(it) }) {
                    continue
                }
                val file = el.fileName ?: "UnknownSource"
                val line = if (el.lineNumber >= 0) ":${el.lineNumber}" else ""
                out.add("    at ${el.className}.${el.methodName}($file$line)")
            }
            if (out.isEmpty()) {
                out.add("(过滤后无应用层栈帧，请关闭过滤查看完整创建调用栈)")
            }
            return out
        }

        val info = JavaBridge.inspectViewMeta(cur)
        val lines = ArrayList<String>(10)
        lines.add("[暂未采集到该 View 的创建调用栈]")
        if (!UiBridge.isTrackViewCreationEnabled()) {
            lines.add("原因：为保持零性能损耗，View.<init> 创建栈追踪默认关闭。")
            lines.add("解决：点击下方「开启创建堆栈追踪」或运行 Ui.trackViewCreation(true)，再打开新页面/弹窗即可完整记录。")
        } else {
            lines.add("提示：该控件早于开启追踪之前创建，仅新建控件会记录创建调用栈。")
        }
        if (!forCopy) lines.add("")
        lines.add("—— 运行时来源上下文 ——")
        lines.add("Class: ${info.className}")
        if (info.layoutRes != null) lines.add("layoutRes: ${info.layoutRes}")
        activityRef?.get()?.javaClass?.name?.let { lines.add("Activity: $it") }
        runCatching { cur.context.javaClass.name }.getOrNull()?.let { lines.add("Context: $it") }
        if (info.onClickClass != null) lines.add("onClick: ${info.onClickClass}")
        lines.add("Path: ${info.path}")
        return lines
    }

    private fun renderStackBody() {
        val ctx = hostContainer.context
        stackFilterBtn.text = if (filterFrameworkFrames) "过滤: 开" else "过滤: 关"
        stackFilterBtn.setTextColor(if (filterFrameworkFrames) TEXT_GREEN else TEXT_DIM)
        stackBodyContainer.removeAllViews()

        val cur = currentViewRef?.get()
        val hasFrames = cur != null && UiBridge.getViewCreationStack(cur) != null
        val lines = buildStackLines(forCopy = false)

        for (line in lines) {
            val tv = TextView(ctx).apply {
                text = line
                textSize = 11.5f
                typeface = Typeface.MONOSPACE
                val isHighlightFrame = line.startsWith("    at ") &&
                    FRAMEWORK_PREFIXES.none { line.trimStart().removePrefix("at ").startsWith(it) }
                setTextColor(
                    when {
                        line.startsWith("[") -> TEXT_AMBER
                        isHighlightFrame -> TEXT_GREEN
                        line.startsWith("——") -> TEXT_BLUE
                        else -> TEXT_MAIN
                    },
                )
                setPadding(0, dp(ctx, 2.5f), 0, dp(ctx, 2.5f))
                OverlayWidgets.makeNonFocusable(this)
            }
            stackBodyContainer.addView(tv)
        }

        if (!hasFrames) {
            val enabledNow = UiBridge.isTrackViewCreationEnabled()
            val trackBtn = TextView(ctx).apply {
                text = if (enabledNow) "✓ 创建堆栈追踪已开启（新创建控件可用）" else "⚡ 开启创建堆栈追踪 (Ui.trackViewCreation)"
                textSize = 13f
                setTextColor(if (enabledNow) TEXT_GREEN else Color.WHITE)
                setTypeface(null, Typeface.BOLD)
                gravity = Gravity.CENTER
                setPadding(dp(ctx, 12f), dp(ctx, 11f), dp(ctx, 12f), dp(ctx, 11f))
                background = GradientDrawable().apply {
                    setColor(if (enabledNow) 0xFF143326.toInt() else 0xFF1D4ED8.toInt())
                    cornerRadius = dp(ctx, 8f).toFloat()
                }
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = dp(ctx, 14f)
                }
                isClickable = true
                setOnClickListener {
                    UiBridge.setTrackViewCreation(true)
                    renderStackBody()
                    UiBridge.toast("已开启 View 创建堆栈追踪，新打开页面的控件将记录完整栈")
                }
                OverlayWidgets.makeNonFocusable(this)
            }
            stackBodyContainer.addView(trackBtn)
        }
    }

    private fun copyCurrentStackText() {
        val text = buildStackLines(forCopy = true).joinToString("\n")
        UiBridge.copyText(text)
        UiBridge.toast("已复制调用堆栈")
    }

    // ==================== 命中测试与生命周期 ====================

    private fun hitTestView(root: View, rawX: Float, rawY: Float): View? {
        if (root === hostContainer || UiBridge.isOwnOverlayHost(root)) return null
        if (root.visibility != View.VISIBLE || root.width <= 0 || root.height <= 0) return null

        val loc = IntArray(2)
        root.getLocationOnScreen(loc)
        val x = rawX.toInt()
        val y = rawY.toInt()
        if (x < loc[0] || y < loc[1] || x >= loc[0] + root.width || y >= loc[1] + root.height) {
            return null
        }

        if (root is ViewGroup) {
            for (i in root.childCount - 1 downTo 0) {
                val child = root.getChildAt(i) ?: continue
                val hit = hitTestView(child, rawX, rawY)
                if (hit != null) return hit
            }
        }
        return root
    }

    fun attachToActivity(act: Activity) {
        if (closed || act.isFinishing || act.isDestroyed) return
        val decor = runCatching { act.window?.decorView as? ViewGroup }.getOrNull() ?: return
        if (decorRef?.get() === decor && hostContainer.parent === decor) {
            hostContainer.bringToFront()
            return
        }
        (hostContainer.parent as? ViewGroup)?.removeView(hostContainer)
        activityRef = WeakReference(act)
        decorRef = WeakReference(decor)
        decor.addView(
            hostContainer,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        hostContainer.bringToFront()
    }

    fun onActivityDestroyed(act: Activity) {
        if (activityRef?.get() === act) {
            (hostContainer.parent as? ViewGroup)?.removeView(hostContainer)
            decorRef = null
            activityRef = null
        }
    }

    fun detach() {
        closed = true
        (hostContainer.parent as? ViewGroup)?.removeView(hostContainer)
        decorRef = null
        activityRef = null
        currentViewRef = null
        onClosedCallback?.invoke()
    }
}
