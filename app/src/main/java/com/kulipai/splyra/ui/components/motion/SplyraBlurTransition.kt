// Adapted from mochi-compose (Copyright 2026, mochi-compose contributors, Apache-2.0)

package com.kulipai.splyra.ui.components.motion

import android.os.Build
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationSpec
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy as AlphaStrategy
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.layer.CompositingStrategy
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.LayoutModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.node.invalidateMeasurement
import androidx.compose.ui.node.requireDensity
import androidx.compose.ui.node.requireGraphicsContext
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import kotlin.math.ceil
import kotlin.math.ln
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.theme.MiuixTheme

private val BlurSupported: Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S

@Immutable
data class SplyraBlurTransition(
    val blur: Dp = 8.dp,
    val scale: Float = 0.90f,
    val slide: Float = 0f,
    val enter: AnimationSpec<Float> = ContentSpring,
    val exit: AnimationSpec<Float> = ContentSpring,
    val overflow: Dp = 0.dp,
    val exitScale: Float = scale,
)

private val ContentSpring: AnimationSpec<Float> =
    SplyraSprings.snappy(300, visibilityThreshold = 0.001f)

private val CounterSpring: AnimationSpec<Float> =
    splyraSpring(durationMillis = 450, bounce = 0.42, visibilityThreshold = 0.001f)

object SplyraBlurTransitions {
    val Replace: SplyraBlurTransition = SplyraBlurTransition()

    val Appear: SplyraBlurTransition = SplyraBlurTransition(blur = 10.dp, scale = 0.80f)

    val Subtle: SplyraBlurTransition = SplyraBlurTransition(
        blur = 3.dp,
        scale = 0.97f,
        enter = SplyraSprings.snappy(220, visibilityThreshold = 0.001f),
        exit = SplyraSprings.snappy(160, visibilityThreshold = 0.001f),
    )

    val Counter: SplyraBlurTransition = SplyraBlurTransition(
        blur = 5.dp,
        scale = 1f,
        slide = 0.55f,
        enter = CounterSpring,
        exit = ContentSpring,
    )
}

private class BlurSlot<T>(val key: T, initial: Float) {
    val p = Animatable(initial)
    var sign by mutableFloatStateOf(0f)
    var leaving by mutableStateOf(false)
    var job: Job? = null
    val active: Boolean by derivedStateOf { p.isRunning || p.value != 1f }
}

private class CrossfadeActivation {
    var active: Boolean = false
}

@Composable
fun <T> SplyraBlurCrossfade(
    targetState: T,
    modifier: Modifier = Modifier,
    transition: SplyraBlurTransition = SplyraBlurTransitions.Replace,
    direction: Int = 0,
    contentAlignment: Alignment = Alignment.Center,
    content: @Composable (T) -> Unit,
) {
    val initialState = remember { targetState }
    val activation = remember { CrossfadeActivation() }
    if (!activation.active && targetState != initialState) {
        activation.active = true
    }
    if (!activation.active) {
        Box(modifier, contentAlignment = contentAlignment) {
            content(targetState)
        }
        return
    }

    val slots = remember { mutableStateListOf(BlurSlot(initialState, 1f)) }
    val scope = rememberCoroutineScope()
    val dir by rememberUpdatedState(direction)
    val spec by rememberUpdatedState(transition)

    LaunchedEffect(targetState) {
        val d = dir.coerceIn(-1, 1).toFloat()
        for (s in slots.toList()) {
            if (s.key == targetState) continue
            s.sign = -d
            s.leaving = true
            s.job?.cancel()
            s.job = scope.launch {
                s.p.animateTo(0f, spec.exit) {
                    if (value < 0.01f) slots.remove(s)
                }
                slots.remove(s)
            }
        }
        val s = slots.firstOrNull { it.key == targetState } ?: BlurSlot(targetState, 0f).also {
            it.sign = d
            slots.add(it)
        }
        s.leaving = false
        s.job?.cancel()
        s.job = scope.launch { s.p.animateTo(1f, spec.enter) }
    }

    Layout(
        content = {
            for (s in slots) {
                key(s) {
                    BlurLayer(s, transition) { content(s.key) }
                }
            }
        },
        modifier = modifier,
    ) { measurables, constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val placeables = measurables.map { it.measure(loose) }
        val w: Int
        val h: Int
        if (placeables.all { it.width == placeables[0].width && it.height == placeables[0].height }) {
            w = placeables.firstOrNull()?.width ?: 0
            h = placeables.firstOrNull()?.height ?: 0
        } else {
            var sw = 0f
            var sh = 0f
            var sp = 0f
            placeables.forEachIndexed { i, pl ->
                val p = slots.getOrNull(i)?.p?.value?.coerceIn(0f, 1f) ?: 0f
                sw += pl.width * p
                sh += pl.height * p
                sp += p
            }
            w = if (sp > 0.001f) (sw / sp).roundToInt() else 0
            h = if (sp > 0.001f) (sh / sp).roundToInt() else 0
        }
        val lw = w.coerceIn(constraints.minWidth, constraints.maxWidth)
        val lh = h.coerceIn(constraints.minHeight, constraints.maxHeight)
        layout(lw, lh) {
            placeables.forEach { pl ->
                val o = contentAlignment.align(IntSize(pl.width, pl.height), IntSize(lw, lh), layoutDirection)
                pl.place(o)
            }
        }
    }
}

@Composable
fun SplyraBlurVisibility(
    visible: Boolean,
    modifier: Modifier = Modifier,
    transition: SplyraBlurTransition = SplyraBlurTransitions.Appear,
    contentAlignment: Alignment = Alignment.Center,
    content: @Composable () -> Unit,
) {
    SplyraBlurCrossfade(
        targetState = visible,
        modifier = modifier,
        transition = transition,
        contentAlignment = contentAlignment,
    ) { isVisible ->
        if (isVisible) content()
    }
}

@Composable
fun SplyraBlurText(
    text: String,
    modifier: Modifier = Modifier,
    color: Color = MiuixTheme.colorScheme.onSurface,
    fontSize: TextUnit = TextUnit.Unspecified,
    fontWeight: FontWeight? = null,
    fontFamily: FontFamily? = null,
    maxLines: Int = Int.MAX_VALUE,
    overflow: TextOverflow = TextOverflow.Clip,
    transition: SplyraBlurTransition = SplyraBlurTransitions.Replace,
    contentAlignment: Alignment = Alignment.CenterStart,
) {
    SplyraBlurCrossfade(
        targetState = text,
        modifier = modifier,
        transition = transition,
        contentAlignment = contentAlignment,
    ) { value ->
        Text(
            text = value,
            color = color,
            fontSize = fontSize,
            fontWeight = fontWeight,
            fontFamily = fontFamily,
            maxLines = maxLines,
            overflow = overflow,
        )
    }
}

private fun <T> layerBlur(s: BlurSlot<T>, transition: SplyraBlurTransition): Dp {
    val p = s.p.value.coerceIn(0f, 1f)
    val hidden = 1f - p
    return if (smoothstep(0f, 1f, p) < 0.02f) 0.dp else transition.blur * hidden
}

@Composable
private fun <T> BlurLayer(
    s: BlurSlot<T>,
    transition: SplyraBlurTransition,
    content: @Composable () -> Unit,
) {
    val blurRadius = remember(s, transition) { { layerBlur(s, transition) } }
    Layout(
        content = content,
        modifier = Modifier
            .then(BlurSlotTransformElement(s, transition))
            .splyraCachedBlur(overflow = transition.overflow, radius = blurRadius),
    ) { measurables, constraints ->
        val pls = measurables.map { it.measure(constraints) }
        val w = pls.maxOfOrNull { it.width } ?: 0
        val h = pls.maxOfOrNull { it.height } ?: 0
        layout(w, h) { pls.forEach { it.place(0, 0) } }
    }
}

private class BlurSlotTransformElement<T>(
    val slot: BlurSlot<T>,
    val transition: SplyraBlurTransition,
) : ModifierNodeElement<BlurSlotTransformNode<T>>() {
    override fun create(): BlurSlotTransformNode<T> = BlurSlotTransformNode(slot, transition)

    override fun update(node: BlurSlotTransformNode<T>) {
        node.slot = slot
        node.transition = transition
    }

    override fun hashCode(): Int = slot.hashCode() * 31 + transition.hashCode()

    override fun equals(other: Any?): Boolean =
        other is BlurSlotTransformElement<*> && other.slot === slot && other.transition == transition

    override fun InspectorInfo.inspectableProperties() {
        name = "splyraBlurSlotTransform"
    }
}

private class BlurSlotTransformNode<T>(
    var slot: BlurSlot<T>,
    var transition: SplyraBlurTransition,
) : Modifier.Node(),
    LayoutModifierNode {
    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val pl = measurable.measure(constraints)
        return layout(pl.width, pl.height) {
            val s = slot
            if (!s.active) {
                pl.place(0, 0)
            } else {
                pl.placeWithLayer(0, 0) {
                    val tr = transition
                    val p = s.p.value.coerceIn(0f, 1f)
                    val a = smoothstep(0f, 1f, p)
                    splyraBlurAlpha(a, layerBlur(s, tr))
                    if (tr.overflow > 0.dp && a < 1f) {
                        compositingStrategy = AlphaStrategy.ModulateAlpha
                    }
                    val raw = s.p.value
                    val hiddenScale = if (s.leaving) tr.exitScale else tr.scale
                    val k = hiddenScale + (1f - hiddenScale) * raw
                    scaleX = k
                    scaleY = k
                    translationY = s.sign * (1f - raw) * tr.slide * size.height
                }
            }
        }
    }
}

fun GraphicsLayerScope.splyraBlurAlpha(alpha: Float, blur: Dp) {
    this.alpha = alpha
    val active = BlurSupported && blur.toPx() >= 0.75f
    compositingStrategy = if (active && alpha < 1f) AlphaStrategy.ModulateAlpha else AlphaStrategy.Auto
}

fun Modifier.splyraCachedBlur(
    continuous: Boolean = false,
    overflow: Dp = 0.dp,
    radius: () -> Dp,
): Modifier {
    if (!BlurSupported) return this
    return this then CachedBlurElement(radius, continuous, overflow) then BlurContentLayerElement(radius)
}

private class BlurContentLayerElement(val radius: () -> Dp) : ModifierNodeElement<BlurContentLayerNode>() {
    override fun create(): BlurContentLayerNode = BlurContentLayerNode(radius)

    override fun update(node: BlurContentLayerNode) {
        if (node.radius !== radius) {
            node.radius = radius
            node.invalidateActive()
        }
    }

    override fun hashCode(): Int = radius.hashCode()

    override fun equals(other: Any?): Boolean = other is BlurContentLayerElement && other.radius === radius

    override fun InspectorInfo.inspectableProperties() {
        name = "splyraBlurContentLayer"
    }
}

private class BlurContentLayerNode(var radius: () -> Dp) :
    Modifier.Node(),
    LayoutModifierNode {
    private var cachedDensity by mutableFloatStateOf(1f)
    private var activeState: State<Boolean>? = null

    fun invalidateActive() {
        activeState = null
        invalidateMeasurement()
    }

    private fun isActive(density: Density): Boolean {
        val d = density.density
        if (cachedDensity != d) cachedDensity = d
        val st = activeState ?: derivedStateOf {
            val dp = this@BlurContentLayerNode.radius()
            val px = if (dp.value.isFinite()) dp.value * cachedDensity else 0f
            BlurSupported && px >= 0.75f
        }.also { activeState = it }
        return st.value
    }

    override fun onDetach() {
        activeState = null
    }

    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val p = measurable.measure(constraints)
        val density = this
        return layout(p.width, p.height) {
            if (isActive(density)) {
                p.placeWithLayer(0, 0) {}
            } else {
                p.place(0, 0)
            }
        }
    }
}

private class CachedBlurElement(
    val radius: () -> Dp,
    val continuous: Boolean,
    val overflow: Dp,
) : ModifierNodeElement<CachedBlurNode>() {
    override fun create(): CachedBlurNode = CachedBlurNode(radius, continuous, overflow)

    override fun update(node: CachedBlurNode) {
        val radiusChanged = node.radius !== radius
        val structuralChanged = node.continuous != continuous || node.overflow != overflow
        node.radius = radius
        node.continuous = continuous
        node.overflow = overflow
        if (radiusChanged || structuralChanged) {
            node.invalidatePlan()
        }
    }

    override fun hashCode(): Int = (radius.hashCode() * 31 + continuous.hashCode()) * 31 + overflow.hashCode()

    override fun equals(other: Any?): Boolean =
        other is CachedBlurElement &&
            other.radius === radius &&
            other.continuous == continuous &&
            other.overflow == overflow

    override fun InspectorInfo.inspectableProperties() {
        name = "splyraCachedBlur"
        properties["continuous"] = continuous
        properties["overflow"] = overflow
    }
}

private data class BlurPlan(val radius: Float, val k: Int, val low: Float, val sharedEffect: BlurEffect? = null)

private class CachedBlurNode(
    radius: () -> Dp,
    var continuous: Boolean,
    var overflow: Dp,
) : Modifier.Node(),
    DrawModifierNode {
    var radius: () -> Dp = radius
    private var cachedDensity by mutableFloatStateOf(1f)
    private var plan: State<BlurPlan?>? = null
    private var inner: GraphicsLayer? = null
    private var outer: GraphicsLayer? = null
    private var effect: BlurEffect? = null
    private var effectLow: Float = -1f

    fun invalidatePlan() {
        plan = null
        invalidateDraw()
    }

    private fun planState(density: Density): State<BlurPlan?> {
        val d = density.density
        if (cachedDensity != d) cachedDensity = d
        return plan ?: derivedStateOf {
            val dp = this@CachedBlurNode.radius()
            val px = if (dp.value.isFinite()) dp.value * cachedDensity else 0f
            if (continuous) continuousPlan(px) else steppedPlan(px)
        }.also { plan = it }
    }

    override fun ContentDrawScope.draw() {
        val p = planState(requireDensity()).value
        if (p == null || size.width < 1f || size.height < 1f) {
            release()
            drawContent()
            return
        }
        val k = p.k
        val over = ceil(overflow.toPx() / k).toInt().coerceAtLeast(0)
        val shift = over.toFloat() * k
        val w = ceil(size.width / k).toInt() + over * 2
        val h = ceil(size.height / k).toInt() + over * 2

        val ctx = requireGraphicsContext()
        val i = inner ?: ctx.createGraphicsLayer().also { inner = it }
        val wantInnerStrategy = if (continuous && k > 1) CompositingStrategy.Offscreen else CompositingStrategy.Auto
        if (i.compositingStrategy != wantInnerStrategy) {
            i.compositingStrategy = wantInnerStrategy
        }
        val e = p.sharedEffect ?: if (p.low == effectLow && effect != null) {
            effect!!
        } else {
            BlurEffect(p.low, p.low, TileMode.Decal).also {
                effect = it
                effectLow = p.low
            }
        }
        if (i.renderEffect !== e) {
            i.renderEffect = e
        }
        i.record(IntSize(w, h)) {
            translate(over.toFloat(), over.toFloat()) {
                if (k == 1) {
                    this@draw.drawContent()
                } else {
                    scale(1f / k, pivot = Offset.Zero) { this@draw.drawContent() }
                }
            }
        }
        if (continuous || k == 1) {
            releaseCache()
            translate(-shift, -shift) {
                if (k == 1) drawLayer(i) else scale(k.toFloat(), pivot = Offset.Zero) { drawLayer(i) }
            }
            return
        }
        val o = outer ?: ctx.createGraphicsLayer().also {
            it.compositingStrategy = CompositingStrategy.Offscreen
            outer = it
        }
        val pad = ceil(3f * blurSigma(p.radius) / k).roundToInt() + 1
        o.record(IntSize(w + pad * 2, h + pad * 2)) {
            translate(pad.toFloat(), pad.toFloat()) { drawLayer(i) }
        }
        withTransform({
            translate(-pad.toFloat() * k - shift, -pad.toFloat() * k - shift)
            scale(k.toFloat(), k.toFloat(), pivot = Offset.Zero)
        }) { drawLayer(o) }
    }

    private fun releaseCache() {
        val o = outer ?: return
        if (isAttached) requireGraphicsContext().releaseGraphicsLayer(o)
        outer = null
    }

    private fun release() {
        val ctx = if (isAttached) requireGraphicsContext() else return
        inner?.let { ctx.releaseGraphicsLayer(it) }
        outer?.let { ctx.releaseGraphicsLayer(it) }
        inner = null
        outer = null
    }

    override fun onDetach() {
        release()
        plan = null
        effect = null
        effectLow = -1f
    }
}

private const val StepRatio = 1.5f
private val LnStepRatio = ln(StepRatio)
private const val MaxBlurLevel = 10
private val SteppedPlans: Array<BlurPlan?> = arrayOfNulls(MaxBlurLevel + 1)

private fun steppedPlan(px: Float): BlurPlan? {
    if (!BlurSupported || px < 0.75f) return null
    val level = (ln(px) / LnStepRatio).roundToInt().coerceIn(0, MaxBlurLevel)
    return SteppedPlans[level] ?: run {
        val r = StepRatio.pow(level)
        val k = blurDownsample(r)
        val low = lowRadius(r, k)
        BlurPlan(r, k, low, BlurEffect(low, low, TileMode.Decal)).also { SteppedPlans[level] = it }
    }
}

private fun continuousPlan(px: Float): BlurPlan? {
    if (!BlurSupported || px < 0.75f) return null
    val k = blurDownsample(px)
    val low = (lowRadius(px, k) * 4f).roundToInt() / 4f
    return BlurPlan(px, k, low)
}

private fun blurSigma(r: Float): Float = 0.57735f * r + 0.5f

private fun lowRadius(r: Float, k: Int): Float {
    if (k == 1) return r
    val sigma = blurSigma(r)
    val interp = k / 2.45f
    val low = sqrt((sigma * sigma - interp * interp).coerceAtLeast(0f)) / k
    return ((low - 0.5f) / 0.57735f).coerceAtLeast(0.5f)
}

private fun blurDownsample(r: Float): Int {
    val sigma = blurSigma(r)
    return when {
        sigma >= 10f -> 8
        sigma >= 5f -> 4
        sigma >= 2.5f -> 2
        else -> 1
    }
}
