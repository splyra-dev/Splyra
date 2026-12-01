// Liquid metaball fusion & elastic group mechanics adapted from mochi-compose
// (Copyright 2026, mochi-compose contributors, Apache-2.0)

package com.kulipai.splyra.ui.components.liquid

import android.graphics.RenderEffect as AndroidRenderEffect
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.RenderEffect
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.isSpecified
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.kulipai.splyra.ui.components.motion.SplyraFollowSpring
import com.kulipai.splyra.ui.components.motion.glassFlexSpec
import com.kulipai.splyra.ui.components.motion.glassFlexTarget
import com.kulipai.splyra.ui.components.motion.proximityFuse
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.vibrancy
import com.kyant.backdrop.isRuntimeShaderSupported
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

private const val MAX_FUSION_SLOTS = 8
private val GroupGlassMargin = 24.dp

@Stable
internal class LiquidButtonSlot {
    var coords: LayoutCoordinates? by mutableStateOf(null)
    var flexX by mutableFloatStateOf(1f)
    var flexY by mutableFloatStateOf(1f)
    var shift by mutableStateOf(Offset.Zero)
    var attractOffset by mutableStateOf(Offset.Zero)
    var pressAmount by mutableFloatStateOf(0f)
    var held by mutableStateOf(false)
    var finger by mutableStateOf(Offset.Zero)
    var down by mutableStateOf(Offset.Zero)
    var cornerRadiusPx: Float? = null
    var enabled by mutableStateOf(true)
    var visibleAlpha by mutableFloatStateOf(1f)
    var surfaceColor by mutableStateOf(Color.Unspecified)
    var showBorder by mutableStateOf(true)
    var unitPx = 1f
    private var flexLift = 1f
    private var flexLoop: Job? = null

    fun width(): Float = (coords?.takeIf { it.isAttached }?.size?.width ?: 1).toFloat().coerceAtLeast(1f)
    fun height(): Float = (coords?.takeIf { it.isAttached }?.size?.height ?: 1).toFloat().coerceAtLeast(1f)

    fun startFlex(scope: CoroutineScope) {
        if (flexLoop?.isActive == true) return
        flexLoop = scope.launch {
            val f = SplyraFollowSpring(1f, 1f)
            val o = SplyraFollowSpring(1f, 1f)
            f.snapTo(Offset(flexX, flexY))
            o.snapTo(shift)
            while (true) {
                val dt = f.awaitFrameDelta()
                val w = width()
                val h = height()
                val u = unitPx.coerceAtLeast(1f)
                val spec = glassFlexSpec(w / u, h / u)
                flexLift = (max(w, h) + spec.lift * u) / max(w, h).coerceAtLeast(1f)
                f.response = if (held) spec.trackingResponse else spec.response
                f.dampingRatio = if (held) spec.trackingDamping else spec.damping
                o.response = f.response
                o.dampingRatio = f.dampingRatio

                val target = if (held) glassFlexTarget(spec, w, h, down, finger, u) else null
                val s = f.step(if (target == null) Offset(1f, 1f) else Offset(target.scaleX, target.scaleY), dt)
                val nextShift = o.step(target?.drift ?: Offset.Zero, dt)
                flexX = s.x
                flexY = s.y
                shift = nextShift
                pressAmount = (((s.x + s.y) * 0.5f - 1f) / (flexLift - 1f).coerceAtLeast(1e-3f)).coerceIn(0f, 1f)

                val settled = !held &&
                    abs(s.x - 1f) < 0.0005f &&
                    abs(s.y - 1f) < 0.0005f &&
                    f.velocity.getDistance() < 0.01f &&
                    nextShift.getDistance() < 0.05f &&
                    o.velocity.getDistance() < 1f
                if (settled) {
                    flexX = 1f
                    flexY = 1f
                    shift = Offset.Zero
                    pressAmount = 0f
                    break
                }
            }
        }
    }

    fun rectIn(group: LayoutCoordinates): Rect? {
        val c = coords?.takeIf { it.isAttached } ?: return null
        val r = group.localBoundingBoxOf(c, clipBounds = false)
        val w = r.width
        val h = r.height
        val center = r.center + shift
        val halfW = w * flexX * 0.5f
        val halfH = h * flexY * 0.5f
        return Rect(center.x - halfW, center.y - halfH, center.x + halfW, center.y + halfH)
    }

    fun cornerFor(rect: Rect): Float =
        (cornerRadiusPx?.let { it * min(flexX, flexY) } ?: (min(rect.width, rect.height) * 0.5f))
            .coerceAtMost(min(rect.width, rect.height) * 0.5f)
}

@Stable
internal class LiquidButtonGroupState {
    val slots = mutableStateListOf<LiquidButtonSlot>()
    var coords: LayoutCoordinates? by mutableStateOf(null)
    var marginPx = 0f
    var fusePx = 0f
    var reachPx = 0f
    var attractPx = 0f

    internal data class ResolvedSlot(
        val slot: LiquidButtonSlot,
        val rect: Rect,
        val radius: Float,
        val fuseWithPrimary: Float,
    )

    internal data class GroupFrame(
        val ordered: List<ResolvedSlot>,
        val glowCenter: Offset,
        val glowRadius: Float,
        val glowIntensity: Float,
    )

    private var cachedStamp = Long.MIN_VALUE
    private var cachedFrame: GroupFrame? = null

    private fun computeStamp(g: LayoutCoordinates): Long {
        var h = g.size.hashCode().toLong()
        h = h * 31L + marginPx.toRawBits()
        h = h * 31L + fusePx.toRawBits()
        h = h * 31L + reachPx.toRawBits()
        h = h * 31L + attractPx.toRawBits()
        for (i in 0 until slots.size) {
            val s = slots[i]
            val c = s.coords?.takeIf { it.isAttached }
            h = h * 31L + System.identityHashCode(s)
            if (c != null) {
                val pos = g.localPositionOf(c, Offset.Zero)
                h = h * 31L + c.size.hashCode()
                h = h * 31L + pos.x.toRawBits()
                h = h * 31L + pos.y.toRawBits()
            }
            h = h * 31L + s.flexX.toRawBits()
            h = h * 31L + s.flexY.toRawBits()
            h = h * 31L + s.shift.x.toRawBits()
            h = h * 31L + s.shift.y.toRawBits()
            h = h * 31L + s.pressAmount.toRawBits()
            h = h * 31L + s.visibleAlpha.toRawBits()
            h = h * 31L + s.finger.x.toRawBits()
            h = h * 31L + s.finger.y.toRawBits()
            h = h * 31L + s.surfaceColor.value.hashCode()
        }
        return h
    }

    fun resolveFrame(): GroupFrame? {
        val g = coords?.takeIf { it.isAttached } ?: return null
        if (slots.isEmpty()) return null
        val stamp = computeStamp(g)
        cachedFrame?.let { if (stamp == cachedStamp) return it }

        val raw = ArrayList<Pair<LiquidButtonSlot, Rect>>(slots.size)
        val pressed = ArrayList<Pair<LiquidButtonSlot, Rect>>(2)
        for (i in 0 until slots.size) {
            val s = slots[i]
            if (s.visibleAlpha <= 0.01f) {
                if (s.attractOffset != Offset.Zero) s.attractOffset = Offset.Zero
                continue
            }
            val r = s.rectIn(g) ?: continue
            val pair = s to r
            raw.add(pair)
            if (s.pressAmount > 0.01f) pressed.add(pair)
        }
        if (raw.isEmpty()) return null

        val shifted = ArrayList<Pair<LiquidButtonSlot, Rect>>(raw.size)
        for (i in 0 until raw.size) {
            val (s, r) = raw[i]
            var delta = Offset.Zero
            if (pressed.isNotEmpty()) {
                for (j in 0 until pressed.size) {
                    val (p, pr) = pressed[j]
                    if (p === s) continue
                    val k = proximityFuse(r, pr, reachPx) * p.pressAmount
                    if (k <= 0f) continue
                    val dir = pr.center - r.center
                    val len = dir.getDistance().coerceAtLeast(1f)
                    delta += dir / len * (attractPx * k)
                }
            }
            if (s.attractOffset != delta) {
                s.attractOffset = delta
            }
            shifted.add(if (delta == Offset.Zero) (s to r) else (s to r.translate(delta)))
        }

        // Order primary pressed button first so smin connects smoothly to each neighbor
        var primaryIdx = 0
        var bestPress = -1f
        for (i in 0 until shifted.size) {
            val p = shifted[i].first.pressAmount
            if (p > bestPress) {
                bestPress = p
                primaryIdx = i
            }
        }
        val primary = shifted[primaryIdx]
        val ordered = ArrayList<ResolvedSlot>(min(shifted.size, MAX_FUSION_SLOTS))
        val marginOffset = Offset(marginPx, marginPx)
        val pRect = primary.second.translate(marginOffset)
        ordered.add(
            ResolvedSlot(
                slot = primary.first,
                rect = pRect,
                radius = primary.first.cornerFor(pRect),
                fuseWithPrimary = 0f,
            ),
        )

        for (i in 0 until shifted.size) {
            if (i == primaryIdx) continue
            if (ordered.size >= MAX_FUSION_SLOTS) break
            val (s, r) = shifted[i]
            val shiftedRect = r.translate(marginOffset)
            val fuseK = if (primary.first.pressAmount > 0.01f) {
                fusePx * proximityFuse(shiftedRect, pRect, reachPx) * primary.first.pressAmount
            } else {
                0f
            }
            ordered.add(
                ResolvedSlot(
                    slot = s,
                    rect = shiftedRect,
                    radius = s.cornerFor(shiftedRect),
                    fuseWithPrimary = fuseK,
                ),
            )
        }

        val pSlot = primary.first
        val pCoords = pSlot.coords?.takeIf { it.isAttached }
        val glowCenter = if (pCoords != null) {
            g.localBoundingBoxOf(pCoords, clipBounds = false).topLeft + marginOffset + pSlot.shift + pSlot.finger
        } else {
            pRect.center
        }
        val glowRadius = max(pRect.width, pRect.height) * 1.4f
        val glowIntensity = if (pSlot.held || pSlot.pressAmount > 0.02f) {
            (0.18f * pSlot.pressAmount).coerceIn(0f, 0.22f)
        } else {
            0f
        }

        return GroupFrame(ordered, glowCenter, glowRadius, glowIntensity).also {
            cachedStamp = stamp
            cachedFrame = it
        }
    }
}

internal val LocalLiquidButtonGroup = staticCompositionLocalOf<LiquidButtonGroupState?> { null }

@Composable
fun LiquidButtonGroup(
    backdrop: Backdrop?,
    modifier: Modifier = Modifier,
    spacing: Dp = 6.dp,
    surfaceColor: Color = Color.Unspecified,
    content: @Composable RowScope.() -> Unit,
) {
    val density = LocalDensity.current
    val isDark = LocalSplyraDarkTheme.current
    val groupState = remember { LiquidButtonGroupState() }

    with(density) {
        groupState.marginPx = GroupGlassMargin.toPx()
        groupState.fusePx = 20.dp.toPx()
        groupState.reachPx = 22.dp.toPx()
        groupState.attractPx = 3.dp.toPx()
    }

    val resolvedDefaultSurface = when {
        surfaceColor.isSpecified -> surfaceColor
        isDark -> Color.White.copy(alpha = 0.12f)
        else -> Color.White.copy(alpha = 0.42f)
    }

    val useGlassMetaball = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
        isRuntimeShaderSupported() &&
        backdrop != null
    val useSolidMetaball = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !useGlassMetaball

    Box(modifier = modifier) {
        val expandedModifier = Modifier
            .matchParentSize()
            .layout { measurable, constraints ->
                val m = groupState.marginPx.toInt()
                val placeable = measurable.measure(
                    Constraints.fixed(
                        width = (constraints.maxWidth + m * 2).coerceAtLeast(1),
                        height = (constraints.maxHeight + m * 2).coerceAtLeast(1),
                    ),
                )
                layout(constraints.maxWidth, constraints.maxHeight) {
                    placeable.place(-m, -m)
                }
            }

        when {
            useGlassMetaball && backdrop != null -> {
                val glassHolder = remember { GroupGlassShaderHolder() }
                Box(
                    modifier = expandedModifier
                        .graphicsLayer {
                            clip = false
                            val frame = groupState.resolveFrame()
                            renderEffect = if (frame != null && frame.ordered.isNotEmpty()) {
                                glassHolder.buildRenderEffect(
                                    frame = frame,
                                    density = density.density,
                                    isDark = isDark,
                                )
                            } else {
                                null
                            }
                        }
                        .drawBackdrop(
                            backdrop = backdrop,
                            shape = { RectangleShape },
                            effects = {
                                vibrancy()
                                blur(3.dp.toPx())
                            },
                            highlight = null,
                            shadow = null,
                            onDrawSurface = {
                                drawRect(resolvedDefaultSurface)
                            },
                        ),
                )
            }

            useSolidMetaball -> {
                val solidHolder = remember { GroupSolidShaderHolder() }
                Canvas(modifier = expandedModifier) {
                    val frame = groupState.resolveFrame() ?: return@Canvas
                    if (frame.ordered.isEmpty()) return@Canvas
                    val brush = solidHolder.updateAndGetBrush(
                        frame = frame,
                        defaultSurface = resolvedDefaultSurface,
                        density = density.density,
                        isDark = isDark,
                    )
                    drawRect(brush = brush)
                }
            }

            else -> {
                Canvas(modifier = expandedModifier) {
                    val frame = groupState.resolveFrame() ?: return@Canvas
                    val borderColor = Color.White.copy(alpha = if (isDark) 0.18f else 0.40f)
                    val fallbackSurface = if (surfaceColor.isSpecified) {
                        surfaceColor
                    } else if (isDark) {
                        Color.White.copy(alpha = 0.14f)
                    } else {
                        Color.Black.copy(alpha = 0.08f)
                    }
                    val strokeW = 0.75.dp.toPx()
                    frame.ordered.forEach { item ->
                        val c = if (item.slot.surfaceColor.isSpecified) item.slot.surfaceColor else fallbackSurface
                        val fill = c.copy(alpha = c.alpha * item.slot.visibleAlpha * (if (item.slot.enabled) 1f else 0.38f))
                        if (fill.alpha > 0f) {
                            drawRoundRect(
                                color = fill,
                                topLeft = item.rect.topLeft,
                                size = item.rect.size,
                                cornerRadius = CornerRadius(item.radius),
                            )
                        }
                        if (item.slot.showBorder && item.slot.visibleAlpha > 0.01f) {
                            drawRoundRect(
                                color = borderColor.copy(alpha = borderColor.alpha * item.slot.visibleAlpha),
                                topLeft = item.rect.topLeft,
                                size = item.rect.size,
                                cornerRadius = CornerRadius(item.radius),
                                style = Stroke(width = strokeW),
                            )
                        }
                    }
                }
            }
        }

        Row(
            modifier = Modifier.onPlaced { groupState.coords = it },
            horizontalArrangement = Arrangement.spacedBy(spacing),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            CompositionLocalProvider(LocalLiquidButtonGroup provides groupState) {
                content()
            }
        }
    }
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private class GroupGlassShaderHolder {
    private val shader = RuntimeShader(METABALL_GLASS_AGSL)
    private val rectFloats = FloatArray(MAX_FUSION_SLOTS * 4)
    private val paramFloats = FloatArray(MAX_FUSION_SLOTS * 4)

    fun buildRenderEffect(
        frame: LiquidButtonGroupState.GroupFrame,
        density: Float,
        isDark: Boolean,
    ): RenderEffect {
        val count = min(frame.ordered.size, MAX_FUSION_SLOTS)
        rectFloats.fill(0f)
        paramFloats.fill(0f)
        for (i in 0 until count) {
            val item = frame.ordered[i]
            val r = item.rect
            val idx = i * 4
            rectFloats[idx] = r.center.x
            rectFloats[idx + 1] = r.center.y
            rectFloats[idx + 2] = (r.width * 0.5f).coerceAtLeast(1f)
            rectFloats[idx + 3] = (r.height * 0.5f).coerceAtLeast(1f)
            paramFloats[idx] = item.radius.coerceAtLeast(1f)
            paramFloats[idx + 1] = item.fuseWithPrimary
            paramFloats[idx + 2] = (if (item.slot.enabled) 1f else 0.38f) * item.slot.visibleAlpha
            paramFloats[idx + 3] = if (item.slot.showBorder) 1f else 0f
        }
        shader.setFloatUniform("uCount", count.toFloat())
        shader.setFloatUniform("uRects", rectFloats)
        shader.setFloatUniform("uParams", paramFloats)
        shader.setFloatUniform("uDensity", density)
        shader.setFloatUniform("uDark", if (isDark) 1f else 0f)
        shader.setFloatUniform(
            "uGlow",
            frame.glowCenter.x,
            frame.glowCenter.y,
            frame.glowRadius.coerceAtLeast(1f),
            frame.glowIntensity,
        )
        return AndroidRenderEffect.createRuntimeShaderEffect(shader, "content").asComposeRenderEffect()
    }
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private class GroupSolidShaderHolder {
    private val shader = RuntimeShader(METABALL_SOLID_AGSL)
    private val rectFloats = FloatArray(MAX_FUSION_SLOTS * 4)
    private val paramFloats = FloatArray(MAX_FUSION_SLOTS * 4)
    private val colorFloats = FloatArray(MAX_FUSION_SLOTS * 4)
    private val brush = object : ShaderBrush() {
        override fun createShader(size: Size): Shader = shader
    }

    fun updateAndGetBrush(
        frame: LiquidButtonGroupState.GroupFrame,
        defaultSurface: Color,
        density: Float,
        isDark: Boolean,
    ): ShaderBrush {
        val count = min(frame.ordered.size, MAX_FUSION_SLOTS)
        rectFloats.fill(0f)
        paramFloats.fill(0f)
        colorFloats.fill(0f)
        for (i in 0 until count) {
            val item = frame.ordered[i]
            val r = item.rect
            val idx = i * 4
            rectFloats[idx] = r.center.x
            rectFloats[idx + 1] = r.center.y
            rectFloats[idx + 2] = (r.width * 0.5f).coerceAtLeast(1f)
            rectFloats[idx + 3] = (r.height * 0.5f).coerceAtLeast(1f)
            paramFloats[idx] = item.radius.coerceAtLeast(1f)
            paramFloats[idx + 1] = item.fuseWithPrimary
            paramFloats[idx + 2] = (if (item.slot.enabled) 1f else 0.38f) * item.slot.visibleAlpha
            paramFloats[idx + 3] = if (item.slot.showBorder) 1f else 0f

            val base = if (item.slot.surfaceColor.isSpecified) item.slot.surfaceColor else defaultSurface
            colorFloats[idx] = base.red
            colorFloats[idx + 1] = base.green
            colorFloats[idx + 2] = base.blue
            colorFloats[idx + 3] = base.alpha
        }
        shader.setFloatUniform("uCount", count.toFloat())
        shader.setFloatUniform("uRects", rectFloats)
        shader.setFloatUniform("uParams", paramFloats)
        shader.setFloatUniform("uColors", colorFloats)
        shader.setFloatUniform("uDensity", density)
        shader.setFloatUniform("uDark", if (isDark) 1f else 0f)
        shader.setFloatUniform(
            "uGlow",
            frame.glowCenter.x,
            frame.glowCenter.y,
            frame.glowRadius.coerceAtLeast(1f),
            frame.glowIntensity,
        )
        return brush
    }
}

private const val METABALL_SDF_COMMON = """
uniform float uCount;
uniform float4 uRects[8];   // cx, cy, hx, hy
uniform float4 uParams[8];  // radius, fuseK, alphaMult, showBorder
uniform float uDensity;
uniform float uDark;
uniform float4 uGlow;       // gx, gy, gRadius, gIntensity

float sdRoundRect(float2 p, float2 c, float2 h, float r) {
    float2 q = abs(p - c) - h + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float sminPoly(float a, float b, float k) {
    if (k <= 0.5) return min(a, b);
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

float groupSdf(float2 p, out float outAlpha, out float outBorder) {
    float d = 1e5;
    outAlpha = 1.0;
    outBorder = 1.0;
    for (int i = 0; i < 8; i++) {
        if (float(i) >= uCount) break;
        float di = sdRoundRect(p, uRects[i].xy, uRects[i].zw, uParams[i].x);
        if (i == 0) {
            d = di;
            outAlpha = uParams[0].z;
            outBorder = uParams[0].w;
        } else {
            float k = uParams[i].y;
            float nextD = sminPoly(d, di, k);
            if (di < d) {
                outAlpha = mix(outAlpha, uParams[i].z, smoothstep(0.0, max(k, 1.0), d - di));
                outBorder = mix(outBorder, uParams[i].w, smoothstep(0.0, max(k, 1.0), d - di));
            }
            d = nextD;
        }
    }
    return d;
}
"""

private const val METABALL_GLASS_AGSL = """
uniform shader content;
""" + METABALL_SDF_COMMON + """
half4 main(float2 coord) {
    float alphaMult;
    float borderFlag;
    float d = groupSdf(coord, alphaMult, borderFlag);
    float edgeSoft = max(1.0, uDensity * 0.75);
    float cov = clamp(1.0 - smoothstep(-edgeSoft * 0.5, edgeSoft * 0.5, d), 0.0, 1.0) * alphaMult;

    // Soft outer shadow when d > 0
    if (cov <= 0.001) {
        float shadowR = 8.0 * uDensity;
        if (d > shadowR) return half4(0.0);
        float sh = pow(clamp(1.0 - d / shadowR, 0.0, 1.0), 2.2) * (uDark > 0.5 ? 0.26 : 0.10);
        return half4(0.0, 0.0, 0.0, half(sh));
    }

    // SDF gradient for rim refraction & directional glass highlight
    float eps = max(0.75, uDensity * 0.6);
    float aDummy;
    float bDummy;
    float2 grad = float2(
        groupSdf(coord + float2(eps, 0.0), aDummy, bDummy) - groupSdf(coord - float2(eps, 0.0), aDummy, bDummy),
        groupSdf(coord + float2(0.0, eps), aDummy, bDummy) - groupSdf(coord - float2(0.0, eps), aDummy, bDummy)
    );
    float gLen = max(length(grad), 1e-4);
    float2 n = grad / gLen;

    float depth = max(-d, 0.0);
    float bevelW = 10.0 * uDensity;
    float t = clamp(depth / bevelW, 0.0, 1.0);
    float lensCurve = (1.0 - sqrt(clamp(t * (2.0 - t), 0.0, 1.0)));
    float refractPx = lensCurve * 7.5 * uDensity;
    float dispPx = lensCurve * 1.4 * uDensity;

    float2 sampleBase = coord - n * refractPx;
    float3 baseRgb;
    baseRgb.r = content.eval(sampleBase - n * dispPx).rgb.r;
    baseRgb.g = content.eval(sampleBase).rgb.g;
    baseRgb.b = content.eval(sampleBase + n * dispPx).rgb.b;

    // Specular rim bevel highlight along top-left & bottom-right glass edge
    float rim = (1.0 - smoothstep(0.0, 1.7 * uDensity, depth)) * (0.45 + 0.55 * borderFlag);
    float dirLight = clamp(abs(dot(n, normalize(float2(-0.7, -0.7)))) * 0.85 + 0.15, 0.0, 1.0);
    float rimStrength = rim * dirLight * (uDark > 0.5 ? 0.28 : 0.62);
    baseRgb = clamp(baseRgb + float3(rimStrength), 0.0, 1.0);

    // Fingertip radial press glow
    if (uGlow.w > 0.001) {
        float distGlow = distance(coord, uGlow.xy);
        float glowK = (1.0 - smoothstep(0.0, uGlow.z, distGlow)) * uGlow.w;
        baseRgb = clamp(baseRgb + float3(glowK), 0.0, 1.0);
    }

    return half4(half3(baseRgb * cov), half(cov));
}
"""

private const val METABALL_SOLID_AGSL = METABALL_SDF_COMMON + """
uniform float4 uColors[8];

half4 main(float2 coord) {
    float d = 1e5;
    float4 col = float4(0.0);
    float alphaMult = 1.0;
    float borderFlag = 1.0;
    for (int i = 0; i < 8; i++) {
        if (float(i) >= uCount) break;
        float di = sdRoundRect(coord, uRects[i].xy, uRects[i].zw, uParams[i].x);
        if (i == 0) {
            d = di;
            col = uColors[0];
            alphaMult = uParams[0].z;
            borderFlag = uParams[0].w;
        } else {
            float k = uParams[i].y;
            float nextD = sminPoly(d, di, k);
            float w = k > 0.5 ? clamp(0.5 + 0.5 * (d - di) / k, 0.0, 1.0) : (di < d ? 1.0 : 0.0);
            col = mix(col, uColors[i], w);
            alphaMult = mix(alphaMult, uParams[i].z, w);
            borderFlag = mix(borderFlag, uParams[i].w, w);
            d = nextD;
        }
    }

    float edgeSoft = max(1.0, uDensity * 0.75);
    float cov = clamp(1.0 - smoothstep(-edgeSoft * 0.5, edgeSoft * 0.5, d), 0.0, 1.0);
    if (cov <= 0.001) return half4(0.0);

    float depth = max(-d, 0.0);
    float borderAlpha = (1.0 - smoothstep(0.0, 1.2 * uDensity, depth)) * borderFlag * (uDark > 0.5 ? 0.16 : 0.32);

    float glowAdd = 0.0;
    if (uGlow.w > 0.001) {
        float distGlow = distance(coord, uGlow.xy);
        glowAdd = (1.0 - smoothstep(0.0, uGlow.z, distGlow)) * uGlow.w * 0.7;
    }

    float outAlpha = clamp(col.a * alphaMult + borderAlpha * alphaMult + glowAdd * cov, 0.0, 1.0) * cov;
    float3 outRgb = clamp(col.rgb * col.a * alphaMult + float3(borderAlpha * alphaMult + glowAdd), 0.0, 1.0) * cov;
    return half4(half3(outRgb), half(outAlpha));
}
"""
