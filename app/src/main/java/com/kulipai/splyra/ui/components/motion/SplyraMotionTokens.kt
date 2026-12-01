// Adapted from mochi-compose (Copyright 2026, mochi-compose contributors, Apache-2.0)

package com.kulipai.splyra.ui.components.motion

import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.SpringSpec
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.SuspendingPointerInputModifierNode
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.node.CompositionLocalConsumerModifierNode
import androidx.compose.ui.node.DelegatingNode
import androidx.compose.ui.node.LayoutModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.requireDensity
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.expm1
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sign
import kotlin.math.sqrt
import kotlin.math.tanh
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal fun splyraStiffnessFor(response: Float): Float =
    (2f * PI.toFloat() / response.coerceAtLeast(1e-3f)).pow(2)

internal fun splyraResponseSpring(
    response: Float,
    damping: Float,
    visibilityThreshold: Float = 0.0005f,
): SpringSpec<Float> = spring(
    dampingRatio = damping,
    stiffness = splyraStiffnessFor(response),
    visibilityThreshold = visibilityThreshold,
)

internal fun <T> splyraSpring(
    durationMillis: Int = 500,
    bounce: Double = 0.0,
    visibilityThreshold: T? = null,
): SpringSpec<T> {
    require(durationMillis > 0) { "durationMillis must be positive" }
    val b = bounce.coerceIn(-0.99999, 0.99)
    val d = durationMillis / 1000.0
    val stiffness = (2.0 * PI / d).let { it * it }.toFloat()
    val damping = if (b >= 0) (1.0 - b).toFloat() else (1.0 / (1.0 + b)).toFloat()
    return spring(dampingRatio = damping, stiffness = stiffness, visibilityThreshold = visibilityThreshold)
}

internal object SplyraSprings {
    fun <T> smooth(durationMillis: Int = 500, extraBounce: Double = 0.0, visibilityThreshold: T? = null): SpringSpec<T> =
        splyraSpring(durationMillis, 0.0 + extraBounce, visibilityThreshold)

    fun <T> crisp(durationMillis: Int = 300, extraBounce: Double = 0.0, visibilityThreshold: T? = null): SpringSpec<T> =
        splyraSpring(durationMillis, 0.1 + extraBounce, visibilityThreshold)

    fun <T> snappy(durationMillis: Int = 500, extraBounce: Double = 0.0, visibilityThreshold: T? = null): SpringSpec<T> =
        splyraSpring(durationMillis, 0.15 + extraBounce, visibilityThreshold)

    fun <T> bouncy(durationMillis: Int = 500, extraBounce: Double = 0.0, visibilityThreshold: T? = null): SpringSpec<T> =
        splyraSpring(durationMillis, 0.3 + extraBounce, visibilityThreshold)
}

internal object SplyraMotionTokens {
    val Present: FiniteAnimationSpec<Float> = splyraResponseSpring(0.42f, 0.86f)
    val Pop: FiniteAnimationSpec<Float> = splyraResponseSpring(0.36f, 0.78f)
    val Control: FiniteAnimationSpec<Float> = splyraResponseSpring(0.34f, 0.86f)
    val Settle: FiniteAnimationSpec<Float> = splyraResponseSpring(0.28f, 1f)
    val Bounce: FiniteAnimationSpec<Float> = splyraResponseSpring(0.34f, 0.55f)
    val Fade: FiniteAnimationSpec<Float> = tween(150, easing = FastOutSlowInEasing)
    val FadeOut: FiniteAnimationSpec<Float> = tween(120, easing = FastOutLinearInEasing)
}

internal fun smoothstep(edge0: Float, edge1: Float, x: Float): Float {
    val span = edge1 - edge0
    if (span == 0f) return if (x >= edge1) 1f else 0f
    val t = ((x - edge0) / span).coerceIn(0f, 1f)
    return t * t * (3f - 2f * t)
}

internal fun lerp(a: Float, b: Float, t: Float): Float = a + (b - a) * t

internal fun rubberBand(overshoot: Float, dimension: Float, max: Float): Float {
    if (max <= 0f || dimension <= 0f || overshoot == 0f) return 0f
    val f = (1f - 1f / (abs(overshoot) * 0.55f / dimension + 1f)) * dimension
    return sign(overshoot) * f / (1f + f / max)
}

internal fun rubberBandPull(pointer: Offset?, bounds: Rect, max: Float): Offset {
    if (pointer == null || bounds == Rect.Zero) return Offset.Zero
    val dx = when {
        pointer.x < bounds.left -> pointer.x - bounds.left
        pointer.x > bounds.right -> pointer.x - bounds.right
        else -> 0f
    }
    val dy = when {
        pointer.y < bounds.top -> pointer.y - bounds.top
        pointer.y > bounds.bottom -> pointer.y - bounds.bottom
        else -> 0f
    }
    return Offset(rubberBand(dx, bounds.width, max), rubberBand(dy, bounds.height, max))
}

internal fun Rect.rubberStretched(pull: Offset): Rect {
    var l = left + pull.x * 0.6f
    var r = right + pull.x * 0.6f
    var t = top + pull.y * 0.6f
    var b = bottom + pull.y * 0.6f
    if (pull.x > 0f) r += pull.x * 0.4f else l += pull.x * 0.4f
    if (pull.y > 0f) b += pull.y * 0.4f else t += pull.y * 0.4f
    val nx = abs(pull.y) * 0.08f
    val ny = abs(pull.x) * 0.08f
    return Rect(l + nx, t + ny, r - nx, b - ny)
}

@Stable
internal class SplyraFollowSpring(var response: Float, var dampingRatio: Float) {
    var value: Offset = Offset.Zero
        private set
    var velocity: Offset = Offset.Zero
        private set
    private var lastNanos = 0L

    fun snapTo(v: Offset, resetClock: Boolean = true) {
        value = v
        velocity = Offset.Zero
        if (resetClock) lastNanos = 0L
    }

    fun step(target: Offset, dt: Float): Offset {
        val omega = (2f * PI.toFloat()) / response.coerceAtLeast(1e-3f)
        val zeta = dampingRatio
        var x = value
        var v = velocity
        val steps = (dt / (1f / 240f)).toInt().coerceAtLeast(1)
        val h = dt / steps
        repeat(steps) {
            val a = (target - x) * (omega * omega) - v * (2f * zeta * omega)
            v += a * h
            x += v * h
        }
        value = x
        velocity = v
        return x
    }

    suspend fun awaitFrameDelta(): Float = withFrameNanos { now ->
        val dt = if (lastNanos == 0L) 1f / 120f else ((now - lastNanos) / 1e9f).coerceIn(0f, 1f / 20f)
        lastNanos = now
        dt
    }

    suspend fun stepFrame(target: Offset): Offset = step(target, awaitFrameDelta())
}

@Immutable
internal data class GlassFlexSpec(
    val lift: Float,
    val threshold: Float,
    val response: Float,
    val damping: Float,
    val trackingResponse: Float,
    val trackingDamping: Float,
)

@Immutable
internal data class GlassFlexTarget(
    val scaleX: Float,
    val scaleY: Float,
    val drift: Offset,
)

private val FlexSmall = GlassFlexSpec(
    lift = 14f,
    threshold = 6000f,
    response = 0.4f,
    damping = 0.375f,
    trackingResponse = 0.262f,
    trackingDamping = 0.625f,
)

private val FlexUltraSmall = GlassFlexSpec(
    lift = 14f,
    threshold = 2000f,
    response = 0.4f,
    damping = 0.375f,
    trackingResponse = 0.262f,
    trackingDamping = 0.625f,
)

private val FlexLarge = GlassFlexSpec(
    lift = 4f,
    threshold = 24000f,
    response = 0.36f,
    damping = 0.6f,
    trackingResponse = 0.314f,
    trackingDamping = 0.625f,
)

private const val FlexShoulder = 2f
private const val FlexDecayLength = 2f
private val FlexAtShoulder = tanh(FlexShoulder)
private val FlexShoulderSlope = 1f - FlexAtShoulder * FlexAtShoulder

private fun flexCap(longDp: Float): Float =
    lerp(0.12f, 0.02f, ((longDp - 44f) / (160f - 44f)).coerceIn(0f, 1f))

private fun flexAmount(t: Float, i: Float, threshold: Float, cap: Float): Float {
    val raw = (t * t - i * i).coerceAtLeast(0f) / threshold + i * i / (4f * threshold)
    val normalized = raw / cap.coerceAtLeast(1e-4f)
    if (normalized <= FlexShoulder) return cap * tanh(normalized)
    return cap * (FlexAtShoulder - FlexShoulderSlope * FlexDecayLength * expm1(-(normalized - FlexShoulder) / FlexDecayLength))
}

internal fun glassFlexSpec(widthDp: Float, heightDp: Float): GlassFlexSpec {
    val long = max(widthDp, heightDp)
    if (long < 120f) return FlexUltraSmall
    val a = ((min(widthDp, heightDp) - 44f) / (160f - 44f)).coerceIn(0f, 1f)
    val b = ((long - 44f) / (160f - 44f)).coerceIn(0f, 1f)
    return GlassFlexSpec(
        lift = lerp(FlexSmall.lift, FlexLarge.lift, a),
        threshold = lerp(FlexSmall.threshold, FlexLarge.threshold, a),
        response = lerp(FlexSmall.response, FlexLarge.response, b),
        damping = lerp(FlexSmall.damping, FlexLarge.damping, b),
        trackingResponse = lerp(FlexSmall.trackingResponse, FlexLarge.trackingResponse, b),
        trackingDamping = lerp(FlexSmall.trackingDamping, FlexLarge.trackingDamping, b),
    )
}

internal fun glassFlexTarget(
    spec: GlassFlexSpec,
    widthPx: Float,
    heightPx: Float,
    down: Offset,
    finger: Offset,
    unitPx: Float,
): GlassFlexTarget {
    val u = unitPx.coerceAtLeast(1e-3f)
    val d = max(widthPx, heightPx).coerceAtLeast(1f)
    val s = (d + spec.lift * u) / d
    val t = (finger - down) / u
    val i = Offset(finger.x.coerceIn(0f, widthPx) - down.x, finger.y.coerceIn(0f, heightPx) - down.y) / u
    val cap = flexCap(d / u)
    val ex = flexAmount(t.x, i.x, spec.threshold, cap)
    val ey = flexAmount(t.y, i.y, spec.threshold, cap)
    val short = min(widthPx, heightPx)
    return GlassFlexTarget(
        scaleX = s + ex - ey,
        scaleY = s - ex + ey,
        drift = Offset(ex * sign(t.x) * short, ey * sign(t.y) * short),
    )
}

internal fun proximityFuse(a: Rect, b: Rect, reachPx: Float): Float {
    if (reachPx <= 0f) return 0f
    val dx = max(0f, max(a.left - b.right, b.left - a.right))
    val dy = max(0f, max(a.top - b.bottom, b.top - a.bottom))
    return 1f - smoothstep(0f, reachPx, sqrt(dx * dx + dy * dy))
}

internal fun Modifier.splyraPressDeform(
    scale: Float = 0.96f,
    follow: Dp = 3.dp,
): Modifier = this then SplyraPressDeformElement(scale, follow)

private data class SplyraPressDeformElement(
    val scale: Float,
    val follow: Dp,
) : ModifierNodeElement<SplyraPressDeformNode>() {
    override fun create(): SplyraPressDeformNode = SplyraPressDeformNode(scale, follow)

    override fun update(node: SplyraPressDeformNode) {
        node.scale = scale
        node.follow = follow
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "splyraPressDeform"
        properties["scale"] = scale
        properties["follow"] = follow
    }
}

private class SplyraPressDeformNode(
    var scale: Float,
    var follow: Dp,
) : DelegatingNode(),
    CompositionLocalConsumerModifierNode,
    LayoutModifierNode {

    private var pressScale by mutableFloatStateOf(1f)
    private var shiftX by mutableFloatStateOf(0f)
    private var shiftY by mutableFloatStateOf(0f)
    private var animating = false
    private var held = false
    private var finger = Offset.Zero
    private var w = 1f
    private var h = 1f
    private var loop: Job? = null
    private var releaseJob: Job? = null

    init {
        delegate(
            SuspendingPointerInputModifierNode {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    releaseJob?.cancel()
                    finger = down.position
                    held = true
                    startLoop()
                    try {
                        while (true) {
                            val event = awaitPointerEvent(PointerEventPass.Final)
                            val c = event.changes.firstOrNull { it.id == down.id } ?: break
                            finger = c.position
                            if (!c.pressed) break
                            if (c.isConsumed && c.positionChanged()) {
                                // Yield smoothly if an outer drag/scroll takes over
                            }
                        }
                    } finally {
                        releaseJob = coroutineScope.launch {
                            delay(24L)
                            held = false
                        }
                    }
                }
            },
        )
    }

    private fun shiftTarget(): Offset {
        if (!held) return Offset.Zero
        val f = follow.value * requireDensity().density
        val dx = (finger.x - w / 2f) / (w / 2f).coerceAtLeast(1f)
        val dy = (finger.y - h / 2f) / (h / 2f).coerceAtLeast(1f)
        return Offset(f * tanh(dx), f * tanh(dy))
    }

    private fun startLoop() {
        if (loop?.isActive == true) return
        loop = coroutineScope.launch {
            val scaleFactor = currentCoroutineContext()[MotionDurationScale]?.scaleFactor ?: 1f
            if (scaleFactor <= 0f) {
                held = false
                pressScale = 1f
                shiftX = 0f
                shiftY = 0f
                animating = false
                return@launch
            }
            animating = true
            try {
                val s = SplyraFollowSpring(0.24f, 0.62f)
                val o = SplyraFollowSpring(0.3f, 0.7f)
                s.snapTo(Offset(pressScale, 0f))
                o.snapTo(Offset(shiftX, shiftY))
                while (true) {
                    val dt = s.awaitFrameDelta()
                    val nextPress = s.step(Offset(if (held) scale else 1f, 0f), dt)
                    val nextShift = o.step(shiftTarget(), dt)
                    pressScale = nextPress.x
                    shiftX = nextShift.x
                    shiftY = nextShift.y
                    val rest = !held &&
                        abs(nextPress.x - 1f) < 0.0005f &&
                        abs(s.velocity.x) < 0.01f &&
                        nextShift.getDistance() < 0.05f &&
                        o.velocity.getDistance() < 1f
                    if (rest) break
                }
            } finally {
                pressScale = 1f
                shiftX = 0f
                shiftY = 0f
                animating = false
            }
        }
    }

    override fun onDetach() {
        releaseJob?.cancel()
        releaseJob = null
        loop?.cancel()
        loop = null
        held = false
        pressScale = 1f
        shiftX = 0f
        shiftY = 0f
        animating = false
    }

    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val p = measurable.measure(constraints)
        w = p.width.toFloat().coerceAtLeast(1f)
        h = p.height.toFloat().coerceAtLeast(1f)
        return layout(p.width, p.height) {
            if (!animating && pressScale == 1f && shiftX == 0f && shiftY == 0f) {
                p.place(0, 0)
            } else {
                p.placeWithLayer(0, 0) {
                    val sx0 = shiftX
                    val sy0 = shiftY
                    val stretchX = 1f + abs(sx0) / w * 0.5f
                    val stretchY = 1f + abs(sy0) / h * 0.5f
                    scaleX = pressScale * stretchX
                    scaleY = pressScale * stretchY
                    translationX = sx0
                    translationY = sy0
                    transformOrigin = TransformOrigin.Center
                }
            }
        }
    }
}
