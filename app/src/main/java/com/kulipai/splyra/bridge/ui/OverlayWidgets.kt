package com.kulipai.splyra.bridge.ui

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.Editable
import android.text.TextWatcher
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView
import com.kulipai.splyra.bridge.LuaFunctionRef
import java.util.Collections
import java.util.Locale
import java.util.WeakHashMap
import kotlin.math.roundToInt

/**
 * 纯原生 Android View 手绘现代暗夜/毛玻璃风基础控件工厂与链式属性修改器。
 * 不依赖任何 AppCompat / Material 主题属性，且全部控件均使用 BootClassLoader
 * 原生 android.widget.* 类（无自定义 View 子类），可在任意游戏/原生 App 进程内稳定渲染。
 */
internal object OverlayWidgets {

    private val switchControllers = Collections.synchronizedMap(WeakHashMap<View, SwitchRowController>())
    private val sliderControllers = Collections.synchronizedMap(WeakHashMap<View, SliderRowController>())

    fun makeNonFocusable(v: View) {
        v.isFocusable = false
        v.isFocusableInTouchMode = false
        if (v is ViewGroup) {
            v.descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        }
    }

    fun createColumn(ctx: Context): LinearLayout {
        return LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            makeNonFocusable(this)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }
    }

    fun createRow(ctx: Context): LinearLayout {
        return LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            makeNonFocusable(this)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }
    }

    fun createScroll(ctx: Context): ScrollView {
        return ScrollView(ctx).apply {
            isFillViewport = true
            isVerticalScrollBarEnabled = true
            makeNonFocusable(this)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }
    }

    fun createCard(ctx: Context, theme: UiTheme): LinearLayout {
        return LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            makeNonFocusable(this)
            background = roundedDrawable(ctx, theme.cardBg, 12f, 1f, theme.border)
            val p = dp(ctx, 10f)
            setPadding(p, p, p, p)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }
    }

    fun createSlot(ctx: Context): FrameLayout {
        return FrameLayout(ctx).apply {
            makeNonFocusable(this)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }
    }

    fun createText(ctx: Context, text: String, theme: UiTheme): TextView {
        return TextView(ctx).apply {
            this.text = text
            setTextColor(theme.textPrimary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            isFocusable = false
            isFocusableInTouchMode = false
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }
    }

    fun createButton(
        ctx: Context,
        text: String,
        theme: UiTheme,
        onClick: LuaFunctionRef?,
    ): TextView {
        val btn = TextView(ctx).apply {
            this.text = text
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
            background = roundedDrawable(ctx, theme.accent, 10f)
            setPadding(dp(ctx, 14f), dp(ctx, 9f), dp(ctx, 14f), dp(ctx, 9f))
            isClickable = true
            isFocusable = false
            isFocusableInTouchMode = false
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }
        btn.setOnTouchListener { v, event ->
            UiBridge.markFocusShield(1200L)
            when (event.action) {
                MotionEvent.ACTION_DOWN -> v.alpha = 0.72f
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> v.alpha = 1f
            }
            false
        }
        if (onClick != null) {
            btn.setOnClickListener {
                UiBridge.clearSafeInputFocus(it)
                UiBridge.invokeLuaSafe(onClick, "onClick", emptyArray())
            }
        }
        return btn
    }

    fun createSwitchRow(
        ctx: Context,
        title: String,
        initialChecked: Boolean,
        theme: UiTheme,
        onChange: LuaFunctionRef?,
    ): LinearLayout {
        val ctrl = SwitchRowController(ctx, title, initialChecked, theme, onChange)
        switchControllers[ctrl.root] = ctrl
        return ctrl.root
    }

    fun createSliderRow(
        ctx: Context,
        title: String,
        initialValue: Float,
        minVal: Float,
        maxVal: Float,
        stepVal: Float,
        theme: UiTheme,
        onChange: LuaFunctionRef?,
    ): LinearLayout {
        val ctrl = SliderRowController(ctx, title, initialValue, minVal, maxVal, stepVal, theme, onChange)
        sliderControllers[ctrl.root] = ctrl
        return ctrl.root
    }

    @SuppressLint("ClickableViewAccessibility")
    fun createInput(
        ctx: Context,
        hint: String,
        initialText: String,
        theme: UiTheme,
        onChange: LuaFunctionRef?,
    ): EditText {
        return EditText(ctx).apply {
            this.hint = hint
            if (initialText.isNotEmpty()) setText(initialText)
            setTextColor(theme.textPrimary)
            setHintTextColor(theme.textSecondary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            background = roundedDrawable(ctx, theme.inputBg, 8f, 1f, theme.border)
            setPadding(dp(ctx, 10f), dp(ctx, 8f), dp(ctx, 10f), dp(ctx, 8f))
            isSingleLine = true
            imeOptions = EditorInfo.IME_ACTION_DONE
            // 默认绝不抢占焦点，仅当用户触摸/点击输入框时解锁祖先链路并请求输入焦点与软键盘
            isFocusable = false
            isFocusableInTouchMode = false
            isClickable = true
            isLongClickable = true
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
            setOnTouchListener { _, ev ->
                if (ev.actionMasked == MotionEvent.ACTION_DOWN) {
                    UiBridge.requestSafeInputFocus(this)
                }
                false
            }
            setOnClickListener {
                UiBridge.requestSafeInputFocus(this)
            }
            setOnEditorActionListener { _, actionId, event ->
                if (actionId == EditorInfo.IME_ACTION_DONE ||
                    (event != null && event.keyCode == KeyEvent.KEYCODE_ENTER && event.action == KeyEvent.ACTION_DOWN)
                ) {
                    UiBridge.clearSafeInputFocus(this)
                    true
                } else {
                    false
                }
            }
            if (onChange != null) {
                addTextChangedListener(object : TextWatcher {
                    override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                    override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                    override fun afterTextChanged(s: Editable?) {
                        UiBridge.invokeLuaSafe(onChange, "onTextChanged", arrayOf(s?.toString() ?: ""))
                    }
                })
            }
        }
    }

    fun createDivider(ctx: Context, theme: UiTheme): View {
        return View(ctx).apply {
            setBackgroundColor(theme.divider)
            isFocusable = false
            isFocusableInTouchMode = false
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(ctx, 1f).coerceAtLeast(1),
            ).apply {
                val m = dp(ctx, 4f)
                setMargins(0, m, 0, m)
            }
        }
    }

    fun createSpacer(ctx: Context, sizeDp: Float): View {
        val px = dp(ctx, sizeDp)
        return View(ctx).apply {
            isFocusable = false
            isFocusableInTouchMode = false
            layoutParams = LinearLayout.LayoutParams(px, px)
        }
    }

    fun createTabBar(
        ctx: Context,
        titles: List<String>,
        theme: UiTheme,
        onSelect: (Int) -> Unit,
    ): HorizontalScrollView {
        return TabBarController(ctx, titles, theme, onSelect).root
    }

    fun updateTitleText(v: View, text: String): Boolean {
        switchControllers[v]?.let {
            it.titleView.text = text
            return true
        }
        sliderControllers[v]?.let {
            it.titleView.text = text
            return true
        }
        return false
    }

    fun updateSwitch(v: View, checked: Boolean) {
        switchControllers[v]?.setCheckedFromState(checked)
    }

    fun updateSlider(v: View, value: Float) {
        sliderControllers[v]?.setValueFromState(value)
    }

    // ==================== 通用链式修饰符 ====================

    fun applyPadding(v: View, l: Float, t: Float, r: Float, b: Float) {
        val c = v.context
        v.setPadding(dp(c, l), dp(c, t), dp(c, r), dp(c, b))
    }

    fun applyMargin(v: View, l: Float, t: Float, r: Float, b: Float) {
        val c = v.context
        val lp = (v.layoutParams as? ViewGroup.MarginLayoutParams)
            ?: LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        lp.setMargins(dp(c, l), dp(c, t), dp(c, r), dp(c, b))
        v.layoutParams = lp
    }

    fun applySize(v: View, widthDp: Float, heightDp: Float) {
        val c = v.context
        val lp = v.layoutParams ?: LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        )
        if (widthDp >= 0f) lp.width = dp(c, widthDp)
        else if (widthDp == -1f) lp.width = ViewGroup.LayoutParams.MATCH_PARENT
        else if (widthDp == -2f) lp.width = ViewGroup.LayoutParams.WRAP_CONTENT

        if (heightDp >= 0f) lp.height = dp(c, heightDp)
        else if (heightDp == -1f) lp.height = ViewGroup.LayoutParams.MATCH_PARENT
        else if (heightDp == -2f) lp.height = ViewGroup.LayoutParams.WRAP_CONTENT
        v.layoutParams = lp
    }

    fun applyWeight(v: View, weight: Float) {
        val lp = (v.layoutParams as? LinearLayout.LayoutParams)
            ?: LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT)
        lp.weight = weight
        v.layoutParams = lp
    }

    fun applySpacing(v: View, spacingDp: Float) {
        val ll = v as? LinearLayout ?: return
        val px = dp(v.context, spacingDp)
        if (px <= 0) return
        val d = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            setColor(Color.TRANSPARENT)
            if (ll.orientation == LinearLayout.VERTICAL) {
                setSize(1, px)
            } else {
                setSize(px, 1)
            }
        }
        ll.dividerDrawable = d
        ll.showDividers = LinearLayout.SHOW_DIVIDER_MIDDLE
    }

    fun applyBg(v: View, colorHex: String, radiusDp: Float, borderWidthDp: Float, borderHex: String?) {
        val fill = parseColorOrNull(colorHex) ?: return
        val stroke = parseColorOrNull(borderHex) ?: Color.TRANSPARENT
        v.background = roundedDrawable(v.context, fill, radiusDp, borderWidthDp, stroke)
    }

    fun applyTextColor(v: View, colorHex: String) {
        val color = parseColorOrNull(colorHex) ?: return
        when {
            v is TextView -> v.setTextColor(color)
            else -> {
                switchControllers[v]?.titleView?.setTextColor(color)
                sliderControllers[v]?.titleView?.setTextColor(color)
            }
        }
    }

    fun applyTextSize(v: View, sp: Float) {
        when {
            v is TextView -> v.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp)
            else -> {
                switchControllers[v]?.titleView?.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp)
                sliderControllers[v]?.titleView?.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp)
            }
        }
    }

    fun applyBold(v: View, bold: Boolean) {
        val tv = when {
            v is TextView -> v
            else -> switchControllers[v]?.titleView ?: sliderControllers[v]?.titleView
        } ?: return
        tv.setTypeface(null, if (bold) Typeface.BOLD else Typeface.NORMAL)
    }

    fun applyGravity(v: View, gravityStr: String) {
        val g = when (gravityStr.lowercase()) {
            "center" -> Gravity.CENTER
            "center_horizontal", "center_h" -> Gravity.CENTER_HORIZONTAL
            "center_vertical", "center_v" -> Gravity.CENTER_VERTICAL
            "left", "start" -> Gravity.START or Gravity.CENTER_VERTICAL
            "right", "end" -> Gravity.END or Gravity.CENTER_VERTICAL
            "top" -> Gravity.TOP
            "bottom" -> Gravity.BOTTOM
            else -> Gravity.START
        }
        when (v) {
            is TextView -> v.gravity = g
            is LinearLayout -> v.gravity = g
        }
    }
}

/**
 * 自绘现代圆角胶囊开关行控制器（包装标准 LinearLayout，不向宿主控件树暴露自定义 View 子类）
 */
internal class SwitchRowController(
    ctx: Context,
    title: String,
    initialChecked: Boolean,
    private val theme: UiTheme,
    private val onChange: LuaFunctionRef?,
) {

    val titleView: TextView
    private val track: FrameLayout
    private val thumb: View
    private var checked: Boolean = initialChecked
    private var suppressCallback = false

    private val trackW = dp(ctx, 44f)
    private val trackH = dp(ctx, 24f)
    private val thumbSize = dp(ctx, 18f)
    private val thumbPad = dp(ctx, 3f)

    val root: LinearLayout = LinearLayout(ctx).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        OverlayWidgets.makeNonFocusable(this)
        val pv = dp(ctx, 6f)
        setPadding(dp(ctx, 2f), pv, dp(ctx, 2f), pv)
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
    }

    init {
        titleView = TextView(ctx).apply {
            text = title
            setTextColor(theme.textPrimary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            isFocusable = false
            isFocusableInTouchMode = false
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        root.addView(titleView)

        track = FrameLayout(ctx).apply {
            OverlayWidgets.makeNonFocusable(this)
            layoutParams = LinearLayout.LayoutParams(trackW, trackH)
        }
        thumb = View(ctx).apply {
            isFocusable = false
            isFocusableInTouchMode = false
            background = roundedDrawable(ctx, Color.WHITE, 99f)
            layoutParams = FrameLayout.LayoutParams(thumbSize, thumbSize).apply {
                gravity = Gravity.CENTER_VERTICAL or Gravity.START
                leftMargin = thumbPad
            }
        }
        track.addView(thumb)
        root.addView(track)

        updateVisual(animate = false)

        root.isClickable = true
        root.setOnClickListener {
            UiBridge.markFocusShield(1200L)
            UiBridge.clearSafeInputFocus(it)
            setChecked(!checked, notify = true, animate = true)
        }
    }

    fun setChecked(newVal: Boolean, notify: Boolean = false, animate: Boolean = true) {
        if (checked == newVal) return
        checked = newVal
        updateVisual(animate)
        if (notify && !suppressCallback && onChange != null) {
            UiBridge.invokeLuaSafe(onChange, "onChange", arrayOf(checked))
        }
    }

    fun setCheckedFromState(newVal: Boolean) {
        suppressCallback = true
        try {
            setChecked(newVal, notify = false, animate = true)
        } finally {
            suppressCallback = false
        }
    }

    private fun updateVisual(animate: Boolean) {
        val trackColor = if (checked) theme.accent else theme.switchOffTrack
        track.background = roundedDrawable(root.context, trackColor, 99f)
        val targetX = if (checked) (trackW - thumbSize - thumbPad * 2).toFloat() else 0f
        if (animate) {
            ValueAnimator.ofFloat(thumb.translationX, targetX).apply {
                duration = 140
                addUpdateListener { thumb.translationX = it.animatedValue as Float }
                start()
            }
        } else {
            thumb.translationX = targetX
        }
    }
}

/**
 * 滑块数值行控制器（包装标准 LinearLayout + 原生 SeekBar）
 */
internal class SliderRowController(
    ctx: Context,
    title: String,
    initialValue: Float,
    private val minVal: Float,
    private val maxVal: Float,
    private val stepVal: Float,
    theme: UiTheme,
    private val onChange: LuaFunctionRef?,
) {

    val titleView: TextView
    private val valueView: TextView
    private val seekBar: SeekBar
    private val totalSteps: Int
    private var suppressCallback = false

    val root: LinearLayout = LinearLayout(ctx).apply {
        orientation = LinearLayout.VERTICAL
        OverlayWidgets.makeNonFocusable(this)
        setPadding(dp(ctx, 2f), dp(ctx, 4f), dp(ctx, 2f), dp(ctx, 4f))
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
    }

    init {
        val range = (maxVal - minVal).coerceAtLeast(0.0001f)
        totalSteps = if (stepVal > 0f) {
            (range / stepVal).roundToInt().coerceIn(1, 10000)
        } else {
            1000
        }

        val topRow = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            OverlayWidgets.makeNonFocusable(this)
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        }
        titleView = TextView(ctx).apply {
            text = title
            setTextColor(theme.textPrimary)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            isFocusable = false
            isFocusableInTouchMode = false
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        valueView = TextView(ctx).apply {
            setTextColor(theme.accent)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setTypeface(typeface, Typeface.BOLD)
            isFocusable = false
            isFocusableInTouchMode = false
        }
        topRow.addView(titleView)
        topRow.addView(valueView)
        root.addView(topRow)

        seekBar = SeekBar(ctx).apply {
            max = totalSteps
            isFocusable = false
            isFocusableInTouchMode = false
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(ctx, 2f)
            }
        }
        root.addView(seekBar)

        setValueFromState(initialValue)

        seekBar.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(sb: SeekBar?, progress: Int, fromUser: Boolean) {
                val cur = progressToValue(progress)
                valueView.text = formatNum(cur)
                if (fromUser && !suppressCallback && onChange != null) {
                    UiBridge.invokeLuaSafe(onChange, "onChange", arrayOf(cur.toDouble()))
                }
            }
            override fun onStartTrackingTouch(sb: SeekBar?) {}
            override fun onStopTrackingTouch(sb: SeekBar?) {}
        })
    }

    private fun progressToValue(p: Int): Float {
        if (stepVal > 0f) {
            return (minVal + p * stepVal).coerceIn(minVal, maxVal)
        }
        return minVal + (maxVal - minVal) * (p.toFloat() / totalSteps.toFloat())
    }

    private fun valueToProgress(v: Float): Int {
        val clamped = v.coerceIn(minVal, maxVal)
        if (stepVal > 0f) {
            return ((clamped - minVal) / stepVal).roundToInt().coerceIn(0, totalSteps)
        }
        return (((clamped - minVal) / (maxVal - minVal).coerceAtLeast(0.0001f)) * totalSteps)
            .roundToInt().coerceIn(0, totalSteps)
    }

    private fun formatNum(v: Float): String {
        val rounded = v.roundToInt().toFloat()
        return if (kotlin.math.abs(v - rounded) < 0.001f) {
            rounded.toInt().toString()
        } else {
            String.format(Locale.US, "%.2f", v)
        }
    }

    fun setValueFromState(v: Float) {
        suppressCallback = true
        try {
            val p = valueToProgress(v)
            seekBar.progress = p
            valueView.text = formatNum(progressToValue(p))
        } finally {
            suppressCallback = false
        }
    }
}

/**
 * 水平可滚动现代胶囊分页栏控制器（包装标准 HorizontalScrollView）
 */
internal class TabBarController(
    ctx: Context,
    titles: List<String>,
    private val theme: UiTheme,
    private val onSelect: (Int) -> Unit,
) {

    private val buttons = ArrayList<TextView>()
    private var selectedIndex = 0

    val root: HorizontalScrollView = HorizontalScrollView(ctx).apply {
        isHorizontalScrollBarEnabled = false
        OverlayWidgets.makeNonFocusable(this)
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        )
    }

    init {
        val row = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            OverlayWidgets.makeNonFocusable(this)
            setPadding(dp(ctx, 10f), dp(ctx, 6f), dp(ctx, 10f), dp(ctx, 6f))
        }
        titles.forEachIndexed { idx, label ->
            val tv = TextView(ctx).apply {
                text = label
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                setTypeface(typeface, Typeface.BOLD)
                setPadding(dp(ctx, 12f), dp(ctx, 6f), dp(ctx, 12f), dp(ctx, 6f))
                isClickable = true
                isFocusable = false
                isFocusableInTouchMode = false
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply {
                    rightMargin = dp(ctx, 6f)
                }
                setOnClickListener {
                    UiBridge.markFocusShield(1200L)
                    UiBridge.clearSafeInputFocus(this)
                    select(idx)
                }
            }
            buttons.add(tv)
            row.addView(tv)
        }
        root.addView(row)
        refreshStyles()
    }

    fun select(idx: Int) {
        if (idx !in buttons.indices) return
        selectedIndex = idx
        refreshStyles()
        onSelect(idx)
    }

    private fun refreshStyles() {
        val ctx = root.context
        buttons.forEachIndexed { i, tv ->
            val active = (i == selectedIndex)
            tv.background = roundedDrawable(
                ctx,
                if (active) theme.accent else theme.cardBg,
                99f,
                if (active) 0f else 1f,
                theme.border,
            )
            tv.setTextColor(if (active) Color.WHITE else theme.textSecondary)
        }
    }
}
