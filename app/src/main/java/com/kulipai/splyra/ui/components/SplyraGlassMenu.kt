// Liquid-droplet morphing menu choreography & SDF blending adapted from mochi-compose
// (Copyright 2026, mochi-compose contributors, Apache-2.0)

package com.kulipai.splyra.ui.components

import android.graphics.RenderEffect as AndroidRenderEffect
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.annotation.RequiresApi
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.EaseInOut
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.RenderEffect
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.isSpecified
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.changedToUp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.layout.boundsInParent
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.R
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.runtime.DisposableEffect
import com.kulipai.splyra.ui.components.motion.smoothstep
import com.kulipai.splyra.ui.components.motion.splyraResponseSpring
import com.kulipai.splyra.ui.components.motion.MorphCloseSeconds
import com.kulipai.splyra.ui.components.motion.MorphOpenSeconds
import com.kulipai.splyra.ui.components.motion.SplyraFollowSpring
import com.kulipai.splyra.ui.components.motion.SplyraMorphFrame
import com.kulipai.splyra.ui.components.motion.morphClose
import com.kulipai.splyra.ui.components.motion.morphOpen
import com.kulipai.splyra.ui.components.motion.morphReopenProgress
import com.kulipai.splyra.ui.components.motion.rubberBandPull
import com.kulipai.splyra.ui.components.motion.rubberStretched
import com.kulipai.splyra.ui.components.motion.splyraCachedBlur
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.vibrancy
import com.kyant.backdrop.isRuntimeShaderSupported
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlinx.coroutines.flow.first
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Check
import top.yukonga.miuix.kmp.theme.MiuixTheme

data class GlassMenuItem(
    val id: String,
    val label: String,
    val icon: ImageVector? = null,
    val summary: String? = null,
    val enabled: Boolean = true,
    val selected: Boolean = false,
    val destructive: Boolean = false,
    val showDividerBefore: Boolean = false,
    val onClick: () -> Unit,
)

@Stable
class GlassMenuState {
    var visible by mutableStateOf(false)
        private set
    var anchorBounds by mutableStateOf(Rect.Zero)
        private set
    var horizontalAlignment by mutableStateOf(Alignment.End)
        private set
    var items by mutableStateOf<List<GlassMenuItem>>(emptyList())
        private set
    var activeAnchorKey by mutableStateOf<Any?>(null)
        private set
    var anchorIcon by mutableStateOf<ImageVector?>(null)
        private set
    var anchorIconTint by mutableStateOf(Color.Unspecified)
        private set
    var fromGlassButton by mutableStateOf(false)
        private set
    var isMorphingOrOpen by mutableStateOf(false)
        internal set
    var anchorRevealAlpha by mutableFloatStateOf(1f)
        internal set
    var externalDragWindowPos by mutableStateOf<Offset?>(null)
        internal set
    var hoveredIndex by mutableIntStateOf(-1)
        internal set
    var panelBoundsInWindow by mutableStateOf(Rect.Zero)
        internal set
    internal var onExternalFinishRequest: ((moved: Boolean, wasOpenBeforeDown: Boolean) -> Unit)? = null

    fun open(
        anchorBounds: Rect,
        items: List<GlassMenuItem>,
        horizontalAlignment: Alignment.Horizontal = Alignment.End,
        anchorKey: Any? = null,
        anchorIcon: ImageVector? = null,
        anchorIconTint: Color = Color.Unspecified,
    ) {
        if (items.isEmpty()) return
        val hasButton = anchorIcon != null && anchorKey != null
        this.anchorBounds = anchorBounds
        this.items = items
        this.horizontalAlignment = horizontalAlignment
        this.activeAnchorKey = anchorKey
        this.anchorIcon = anchorIcon
        this.anchorIconTint = anchorIconTint
        this.fromGlassButton = hasButton
        this.anchorRevealAlpha = if (hasButton) 0f else 1f
        this.externalDragWindowPos = null
        this.hoveredIndex = -1
        this.panelBoundsInWindow = Rect.Zero
        this.isMorphingOrOpen = true
        this.visible = true
    }

    fun updateExternalDrag(windowPos: Offset?) {
        externalDragWindowPos = windowPos
    }

    fun finishExternalDrag(moved: Boolean, wasOpenBeforeDown: Boolean) {
        val handler = onExternalFinishRequest
        if (handler != null) {
            handler(moved, wasOpenBeforeDown)
        } else {
            externalDragWindowPos = null
            hoveredIndex = -1
            if (wasOpenBeforeDown || moved) {
                dismiss()
            }
        }
    }

    fun dismiss() {
        visible = false
        externalDragWindowPos = null
        hoveredIndex = -1
    }

    internal fun markClosed() {
        if (!visible) {
            isMorphingOrOpen = false
            activeAnchorKey = null
            anchorIcon = null
            anchorIconTint = Color.Unspecified
            fromGlassButton = false
            anchorRevealAlpha = 1f
            externalDragWindowPos = null
            hoveredIndex = -1
            panelBoundsInWindow = Rect.Zero
            onExternalFinishRequest = null
        }
    }

    fun anchorAlphaFor(key: Any?): Float =
        if (key != null && isMorphingOrOpen && activeAnchorKey == key && fromGlassButton) {
            anchorRevealAlpha.coerceIn(0f, 1f)
        } else {
            1f
        }

    fun isAnchorHidden(key: Any?): Boolean = anchorAlphaFor(key) < 0.99f
}

@Composable
fun rememberGlassMenuState(): GlassMenuState = remember { GlassMenuState() }

fun Modifier.glassMenuAnchorTarget(
    state: GlassMenuState,
    anchorKey: Any,
): Modifier = graphicsLayer {
    alpha = state.anchorAlphaFor(anchorKey)
}

@Composable
fun BoxScope.SplyraGlassMenuHost(
    state: GlassMenuState,
    backdrop: Backdrop?,
) {
    val progress = remember { Animatable(0f) }
    var closeFrom by remember { mutableStateOf<Float?>(null) }
    val view = LocalView.current

    LaunchedEffect(state.visible) {
        if (state.visible) {
            runCatching { view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK) }
            val existingCloseFrom = closeFrom
            if (existingCloseFrom != null) {
                val mapped = morphReopenProgress(existingCloseFrom, progress.value)
                closeFrom = null
                progress.snapTo(mapped)
            } else {
                progress.snapTo(0f)
            }
            val remainingMs = ((1f - progress.value).coerceIn(0f, 1f) * MorphOpenSeconds * 1000f)
                .roundToInt()
                .coerceAtLeast(1)
            progress.animateTo(
                targetValue = 1f,
                animationSpec = tween(durationMillis = remainingMs, easing = LinearEasing),
            )
        } else if (state.isMorphingOrOpen || progress.value > 0.001f) {
            val from = progress.value.coerceIn(0.001f, 1f)
            closeFrom = from
            val closeMs = (MorphCloseSeconds * 1000f).roundToInt()
            progress.animateTo(
                targetValue = 0f,
                animationSpec = tween(durationMillis = closeMs, easing = LinearEasing),
            )
            closeFrom = null
            state.markClosed()
        }
    }

    val active = state.visible || state.isMorphingOrOpen || progress.value > 0.001f
    if (!active || state.items.isEmpty()) return

    val density = LocalDensity.current
    val layoutDirection = LocalLayoutDirection.current
    val windowInfo = LocalWindowInfo.current
    val systemBars = WindowInsets.systemBars
    val isDark = LocalSplyraDarkTheme.current
    val colors = MiuixTheme.colorScheme
    val touchSlop = LocalViewConfiguration.current.touchSlop
    val verticalPadPx = with(density) { 8.dp.toPx() }
    val scrollState = rememberScrollState()

    var hostOrigin by remember { mutableStateOf(Offset.Zero) }
    var panelDragPointer by remember { mutableStateOf<Offset?>(null) }
    var currentRubberPull by remember { mutableStateOf(Offset.Zero) }
    val platterBoundsRef = remember { object { var value = Rect.Zero } }
    var naturalContentSize by remember(state.items, windowInfo.containerSize) { mutableStateOf<IntSize?>(null) }
    var columnCoords by remember { mutableStateOf<LayoutCoordinates?>(null) }
    val itemLocalBounds = remember(state.items) { mutableStateMapOf<Int, Rect>() }
    val itemWindowBounds = remember(state.items) { mutableStateMapOf<Int, Rect>() }

    LaunchedEffect(state.visible, state.items) {
        if (state.visible) {
            scrollState.scrollTo(0)
        }
    }

    fun hitTestItem(windowPos: Offset): Int {
        val coords = columnCoords
        if (coords != null && coords.isAttached) {
            val local = coords.windowToLocal(windowPos)
            val w = coords.size.width.toFloat()
            val h = coords.size.height.toFloat()
            if (local.x < -18f || local.x > w + 18f || local.y < 0f || local.y > h) {
                return -1
            }
            val contentY = local.y + scrollState.value - verticalPadPx
            for ((idx, rect) in itemLocalBounds) {
                val item = state.items.getOrNull(idx) ?: continue
                if (!item.enabled) continue
                if (contentY in rect.top..rect.bottom) {
                    return idx
                }
            }
            return -1
        }
        val pb = state.panelBoundsInWindow
        if (pb != Rect.Zero &&
            (windowPos.x < pb.left || windowPos.x > pb.right || windowPos.y < pb.top || windowPos.y > pb.bottom)
        ) {
            return -1
        }
        for ((idx, rect) in itemWindowBounds) {
            val item = state.items.getOrNull(idx) ?: continue
            if (!item.enabled) continue
            if (windowPos.y in rect.top..rect.bottom &&
                windowPos.x in (rect.left - 18f)..(rect.right + 18f)
            ) {
                return idx
            }
        }
        return -1
    }

    DisposableEffect(state) {
        state.onExternalFinishRequest = { moved, wasOpenBeforeDown ->
            val hitIdx = state.externalDragWindowPos?.let(::hitTestItem) ?: state.hoveredIndex
            state.externalDragWindowPos = null
            state.hoveredIndex = -1
            if (!moved) {
                if (wasOpenBeforeDown) {
                    state.dismiss()
                }
            } else if (hitIdx in state.items.indices && state.items[hitIdx].enabled) {
                runCatching { view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP) }
                val action = state.items[hitIdx].onClick
                state.dismiss()
                action()
            } else {
                state.dismiss()
            }
        }
        onDispose {
            state.onExternalFinishRequest = null
        }
    }

    LaunchedEffect(state) {
        snapshotFlow { state.externalDragWindowPos }.collect { winPos ->
            if (winPos != null && state.visible) {
                state.hoveredIndex = hitTestItem(winPos)
            }
        }
    }

    LaunchedEffect(state.visible, state.items) {
        if (!state.visible) return@LaunchedEffect
        val edgeZonePx = with(density) { 48.dp.toPx() }
        val outerSlopPx = with(density) { 56.dp.toPx() }
        val horizSlopPx = with(density) { 36.dp.toPx() }
        val maxSpeedPx = with(density) { 420.dp.toPx() }
        while (state.visible) {
            snapshotFlow {
                state.visible && state.externalDragWindowPos != null && scrollState.maxValue > 0
            }.first { it }
            var lastNanos = 0L
            while (state.visible) {
                val winPos = state.externalDragWindowPos ?: break
                val coords = columnCoords
                if (coords == null || !coords.isAttached || scrollState.maxValue <= 0) break
                val local = coords.windowToLocal(winPos)
                val w = coords.size.width.toFloat()
                val h = coords.size.height.toFloat()
                val speedPxPerSec = if (local.x in -horizSlopPx..(w + horizSlopPx)) {
                    when {
                        local.y >= h - edgeZonePx && local.y <= h + outerSlopPx && scrollState.value < scrollState.maxValue -> {
                            ((local.y - (h - edgeZonePx)) / edgeZonePx).coerceIn(0.2f, 1.8f) * maxSpeedPx
                        }
                        local.y <= edgeZonePx && local.y >= -outerSlopPx && scrollState.value > 0 -> {
                            -((edgeZonePx - local.y) / edgeZonePx).coerceIn(0.2f, 1.8f) * maxSpeedPx
                        }
                        else -> 0f
                    }
                } else {
                    0f
                }
                if (speedPxPerSec == 0f) {
                    lastNanos = 0L
                    snapshotFlow { state.externalDragWindowPos }.first { it != winPos || !state.visible }
                    continue
                }
                val now = withFrameNanos { it }
                val dt = if (lastNanos == 0L) 1f / 60f else ((now - lastNanos) / 1_000_000_000f).coerceIn(0.001f, 0.05f)
                lastNanos = now
                scrollState.dispatchRawDelta(speedPxPerSec * dt)
                state.hoveredIndex = hitTestItem(winPos)
            }
        }
    }

    LaunchedEffect(state) {
        var prevHovered = -1
        snapshotFlow { state.hoveredIndex }.collect { nextHovered ->
            if (nextHovered != prevHovered && nextHovered >= 0) {
                runCatching { view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK) }
            }
            prevHovered = nextHovered
        }
    }

    // Elastic rubber-band drag pull spring (unifies internal panel drag and external button press-slide)
    LaunchedEffect(state.visible) {
        val rubberSpring = SplyraFollowSpring(0.24f, 0.86f)
        rubberSpring.snapTo(Offset.Zero)
        currentRubberPull = Offset.Zero
        panelDragPointer = null
        val maxPull = with(density) { 20.dp.toPx() }
        while (state.visible || currentRubberPull.getDistance() > 0.2f) {
            val pointer = if (state.visible) {
                panelDragPointer ?: state.externalDragWindowPos?.let { it - hostOrigin }
            } else {
                null
            }
            val target = if (pointer != null) {
                rubberBandPull(pointer, platterBoundsRef.value, maxPull)
            } else {
                Offset.Zero
            }
            if (target == Offset.Zero && currentRubberPull == Offset.Zero && pointer == null) {
                snapshotFlow {
                    (panelDragPointer ?: state.externalDragWindowPos) != null || !state.visible
                }.first { it }
                continue
            }
            rubberSpring.response = if (target == Offset.Zero) 0.34f else 0.24f
            rubberSpring.dampingRatio = if (target == Offset.Zero) 0.72f else 0.86f
            val next = rubberSpring.stepFrame(target)
            if (target == Offset.Zero && next.getDistance() < 0.2f && rubberSpring.velocity.getDistance() < 2f) {
                rubberSpring.snapTo(Offset.Zero)
                currentRubberPull = Offset.Zero
            } else {
                currentRubberPull = next
            }
        }
        currentRubberPull = Offset.Zero
    }

    val safeMarginPx = with(density) { 12.dp.toPx() }
    val menuGapPx = with(density) { 8.dp.toPx() }
    val compactThresholdPx = with(density) { 72.dp.toPx() }
    val panelRadiusPx = with(density) { 22.dp.toPx() }
    val windowW = windowInfo.containerSize.width.toFloat().coerceAtLeast(1f)
    val windowH = windowInfo.containerSize.height.toFloat().coerceAtLeast(1f)

    val safeLeft = systemBars.getLeft(density, layoutDirection).toFloat() + safeMarginPx - hostOrigin.x
    val safeTop = systemBars.getTop(density).toFloat() + safeMarginPx - hostOrigin.y
    val safeRight = (windowW - systemBars.getRight(density, layoutDirection).toFloat() - safeMarginPx - hostOrigin.x)
        .coerceAtLeast(safeLeft + 120f)
    val safeBottom = (windowH - systemBars.getBottom(density).toFloat() - safeMarginPx - hostOrigin.y)
        .coerceAtLeast(safeTop + 120f)

    val rawAnchor = state.anchorBounds
    val anchor = if (rawAnchor == Rect.Zero) {
        val cx = (safeLeft + safeRight) * 0.5f
        val cy = (safeTop + safeBottom) * 0.25f
        Rect(cx - 20f, cy - 20f, cx + 20f, cy + 20f)
    } else {
        rawAnchor.translate(-hostOrigin)
    }

    val startAnchor = if (anchor.width <= compactThresholdPx) {
        anchor
    } else {
        val pillW = min(anchor.width, with(density) { 52.dp.toPx() })
        val pillH = min(anchor.height, with(density) { 40.dp.toPx() })
        val sx = when (state.horizontalAlignment) {
            Alignment.Start -> anchor.left + with(density) { 12.dp.toPx() }
            Alignment.CenterHorizontally -> anchor.center.x - pillW * 0.5f
            else -> anchor.right - pillW - with(density) { 12.dp.toPx() }
        }
        val sy = anchor.center.y - pillH * 0.5f
        Rect(sx, sy, sx + pillW, sy + pillH)
    }

    val useButtonDroplet = state.fromGlassButton && anchor.width <= compactThresholdPx

    LaunchedEffect(closeFrom, useButtonDroplet) {
        val from = closeFrom
        if (from == null) {
            state.anchorRevealAlpha = if (useButtonDroplet) 0f else 1f
        } else {
            snapshotFlow { progress.value }.collect { v ->
                val ratio = (1f - v / from.coerceAtLeast(1e-3f)).coerceIn(0f, 1f)
                state.anchorRevealAlpha = if (useButtonDroplet) {
                    EaseInOut.transform(((ratio - 0.52f) / 0.38f).coerceIn(0f, 1f))
                } else {
                    1f
                }
            }
        }
    }

    val useLiquidShader = isRuntimeShaderSupported() && backdrop != null
    val supportsAgsl = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
    // Crystal-clear translucent liquid glass tint
    val tintSurfaceColor = if (isDark) {
        Color(0xFF18181E).copy(alpha = 0.34f)
    } else {
        Color.White.copy(alpha = 0.30f)
    }
    val fallbackContainerColor = colors.surfaceContainer.copy(alpha = 0.90f)
    val defaultColor = if (isDark) Color(0xFFF3F3F7) else Color(0xFF141418)
    val summaryColor = defaultColor.copy(alpha = 0.64f)
    val dividerColor = defaultColor.copy(alpha = 0.10f)
    val highlightPillColor = if (isDark) Color.White.copy(alpha = 0.14f) else Color.Black.copy(alpha = 0.08f)
    val highlightBorderColor = if (isDark) Color.White.copy(alpha = 0.16f) else Color.Black.copy(alpha = 0.06f)
    val resolvedDropletTint = if (state.anchorIconTint.isSpecified) state.anchorIconTint else defaultColor

    // Mochi asymmetric mercury highlight pill state (leading fast 0.18s / trailing slow 0.30s)
    var hlTop by remember { mutableFloatStateOf(0f) }
    var hlBot by remember { mutableFloatStateOf(0f) }
    var hlAlpha by remember { mutableFloatStateOf(0f) }
    var hlItemHeight by remember { mutableFloatStateOf(0f) }

    LaunchedEffect(state.visible, state.items) {
        val topSpring = SplyraFollowSpring(0.18f, 0.78f)
        val botSpring = SplyraFollowSpring(0.30f, 0.86f)
        var prevHovered = -1
        while (state.visible || hlAlpha > 0.005f) {
            val idx = if (state.visible) state.hoveredIndex else -1
            val targetRect = if (idx >= 0) itemLocalBounds[idx] else null
            if (targetRect == null) {
                prevHovered = -1
                if (hlAlpha <= 0.005f) {
                    hlAlpha = 0f
                    snapshotFlow { state.visible && state.hoveredIndex >= 0 && itemLocalBounds[state.hoveredIndex] != null }
                        .first { it }
                    continue
                }
                val dt = topSpring.awaitFrameDelta()
                hlAlpha = (hlAlpha - dt / 0.11f).coerceAtLeast(0f)
            } else {
                hlItemHeight = targetRect.height.coerceAtLeast(1f)
                if (prevHovered < 0) {
                    topSpring.snapTo(Offset(targetRect.top, 0f))
                    botSpring.snapTo(Offset(targetRect.bottom, 0f))
                    hlTop = targetRect.top
                    hlBot = targetRect.bottom
                }
                val movingDown = targetRect.top > topSpring.value.x
                if (movingDown) {
                    botSpring.response = 0.18f
                    botSpring.dampingRatio = 0.78f
                    topSpring.response = 0.30f
                    topSpring.dampingRatio = 0.86f
                } else {
                    topSpring.response = 0.18f
                    topSpring.dampingRatio = 0.78f
                    botSpring.response = 0.30f
                    botSpring.dampingRatio = 0.86f
                }
                val dt = topSpring.awaitFrameDelta()
                hlTop = topSpring.step(Offset(targetRect.top, 0f), dt).x
                hlBot = botSpring.step(Offset(targetRect.bottom, 0f), dt).x
                hlAlpha = (hlAlpha + dt / 0.09f).coerceAtMost(1f)
                prevHovered = idx
            }
        }
        hlAlpha = 0f
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .onGloballyPositioned { hostOrigin = it.positionInWindow() },
    ) {
        // Transparent outside-tap dismiss scrim — active ONLY while visible so closing never blocks clicks
        if (state.visible) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .pointerInput(state) {
                        awaitEachGesture {
                            val down = awaitFirstDown(requireUnconsumed = false)
                            down.consume()
                            while (true) {
                                val event = awaitPointerEvent(PointerEventPass.Initial)
                                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                val released = change.changedToUp()
                                change.consume()
                                if (!change.pressed) {
                                    if (released) state.dismiss()
                                    break
                                }
                            }
                        }
                    },
            )
        }

        val menuColumnContent: @Composable () -> Unit = {
            Column(
                modifier = Modifier
                    .width(IntrinsicSize.Max)
                    .widthIn(min = 156.dp, max = 268.dp)
                    .heightIn(max = 400.dp)
                    .onGloballyPositioned { coords ->
                        columnCoords = coords
                        state.panelBoundsInWindow = coords.boundsInWindow()
                    }
                    .pointerInput(state.items, state.visible) {
                        if (!state.visible) return@pointerInput
                        awaitEachGesture {
                            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Main)
                            val downWin = columnCoords?.localToWindow(down.position)
                            val startScroll = scrollState.value
                            val isScrollable = scrollState.maxValue > 0
                            panelDragPointer = if (isScrollable) null else downWin?.let { it - hostOrigin }
                            state.hoveredIndex = downWin?.let(::hitTestItem) ?: -1
                            var maxDist = 0f
                            var cancelledByScroll = false
                            try {
                                while (true) {
                                    val event = awaitPointerEvent(PointerEventPass.Main)
                                    val c = event.changes.firstOrNull { it.id == down.id } ?: break
                                    val winPos = columnCoords?.localToWindow(c.position)
                                    maxDist = max(maxDist, (c.position - down.position).getDistance())
                                    if (isScrollable &&
                                        (c.isConsumed || scrollState.isScrollInProgress || scrollState.value != startScroll || maxDist > touchSlop)
                                    ) {
                                        cancelledByScroll = true
                                        panelDragPointer = null
                                        state.hoveredIndex = -1
                                    }
                                    if (!c.pressed) {
                                        val allowClick = !cancelledByScroll &&
                                            (!isScrollable || (scrollState.value == startScroll && maxDist <= touchSlop))
                                        if (allowClick) {
                                            val hitIdx = winPos?.let(::hitTestItem) ?: -1
                                            if (hitIdx in state.items.indices && state.items[hitIdx].enabled) {
                                                runCatching { view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP) }
                                                val action = state.items[hitIdx].onClick
                                                state.dismiss()
                                                action()
                                            }
                                        }
                                        break
                                    }
                                    if (!cancelledByScroll) {
                                        panelDragPointer = if (isScrollable) null else winPos?.let { it - hostOrigin }
                                        state.hoveredIndex = winPos?.let(::hitTestItem) ?: -1
                                    }
                                }
                            } finally {
                                panelDragPointer = null
                                state.hoveredIndex = -1
                            }
                        }
                    }
                    .verticalScroll(scrollState)
                    .padding(vertical = 8.dp, horizontal = 6.dp)
                    .drawBehind {
                        if (hlAlpha > 0.005f && hlBot > hlTop + 1f) {
                            val itemH = hlItemHeight.coerceAtLeast(1f)
                            val stretch = (((hlBot - hlTop) - itemH) / itemH).coerceIn(0f, 1f)
                            val inset = stretch * 6.dp.toPx()
                            val r = 14.dp.toPx()
                            val left = inset
                            val right = (size.width - inset).coerceAtLeast(left + 2f)
                            val rectSize = Size(right - left, hlBot - hlTop)
                            drawRoundRect(
                                color = highlightPillColor.copy(alpha = highlightPillColor.alpha * hlAlpha),
                                topLeft = Offset(left, hlTop),
                                size = rectSize,
                                cornerRadius = CornerRadius(r),
                            )
                            drawRoundRect(
                                color = highlightBorderColor.copy(alpha = highlightBorderColor.alpha * hlAlpha),
                                topLeft = Offset(left, hlTop),
                                size = rectSize,
                                cornerRadius = CornerRadius(r),
                                style = Stroke(width = 0.75.dp.toPx()),
                            )
                        }
                    },
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                state.items.forEachIndexed { index, item ->
                    if (item.showDividerBefore && index > 0) {
                        HorizontalDivider(
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
                            color = dividerColor,
                        )
                    }
                    GlassPopupMenuRow(
                        item = item,
                        isHovered = state.hoveredIndex == index,
                        contentColor = when {
                            item.destructive -> colors.error
                            item.selected -> colors.primary
                            else -> defaultColor
                        },
                        summaryColor = summaryColor,
                        modifier = Modifier.onGloballyPositioned { coords ->
                            itemLocalBounds[index] = coords.boundsInParent()
                            itemWindowBounds[index] = coords.boundsInWindow()
                        },
                        onAccessibilityClick = {
                            runCatching { view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP) }
                            state.dismiss()
                            item.onClick()
                        },
                    )
                }
            }
        }

        SubcomposeLayout(modifier = Modifier.fillMaxSize()) { constraints ->
            val targetSize = naturalContentSize ?: run {
                val probe = subcompose("probe", menuColumnContent)
                    .first()
                    .measure(constraints.copy(minWidth = 0, minHeight = 0))
                IntSize(probe.width, probe.height).also { naturalContentSize = it }
            }

            val mWidth = targetSize.width.toFloat().coerceAtLeast(with(density) { 156.dp.toPx() })
            val mHeight = targetSize.height.toFloat().coerceAtLeast(with(density) { 56.dp.toPx() })

            val wantedLeft = when (state.horizontalAlignment) {
                Alignment.Start -> anchor.left
                Alignment.CenterHorizontally -> (anchor.left + anchor.right - mWidth) * 0.5f
                else -> anchor.right - mWidth
            }
            val clampedLeft = wantedLeft.coerceIn(
                safeLeft,
                (safeRight - mWidth).coerceAtLeast(safeLeft),
            )

            val spaceBelow = safeBottom - (anchor.bottom + menuGapPx)
            val spaceAbove = (anchor.top - menuGapPx) - safeTop
            val openBelow = mHeight <= spaceBelow || spaceBelow >= spaceAbove

            val wantedTop = if (openBelow) {
                anchor.bottom + menuGapPx
            } else {
                anchor.top - mHeight - menuGapPx
            }
            val clampedTop = wantedTop.coerceIn(
                safeTop,
                (safeBottom - mHeight).coerceAtLeast(safeTop),
            )

            val targetRect = Rect(clampedLeft, clampedTop, clampedLeft + mWidth, clampedTop + mHeight)

            // Fixed sweep region covering anchor, menu, overshoot, dip & rubber-band margin
            val hostW = constraints.maxWidth.toFloat().coerceAtLeast(1f)
            val hostH = constraints.maxHeight.toFloat().coerceAtLeast(1f)
            val sweepPadPx = with(density) { 44.dp.toPx() }
            val union = Rect(
                left = min(startAnchor.left, targetRect.left),
                top = min(startAnchor.top, targetRect.top),
                right = max(startAnchor.right, targetRect.right),
                bottom = max(startAnchor.bottom, targetRect.bottom),
            )
            val sweep = Rect(
                left = (union.left - sweepPadPx).coerceIn(0f, max(0f, hostW - 2f)),
                top = (union.top - sweepPadPx).coerceIn(0f, max(0f, hostH - 2f)),
                right = (union.right + sweepPadPx).coerceIn(min(2f, hostW), hostW),
                bottom = (union.bottom + sweepPadPx).coerceIn(min(2f, hostH), hostH),
            )

            val overlayPlaceables = subcompose("overlay") {
                val frameState = remember(startAnchor, targetRect, panelRadiusPx, density, useButtonDroplet) {
                    derivedStateOf {
                        val v = progress.value
                        val from = closeFrom
                        val baseFrame = if (from == null) {
                            morphOpen(
                                t = v.coerceIn(0f, 1f) * MorphOpenSeconds,
                                anchor = startAnchor,
                                card = targetRect,
                                cardRadius = panelRadiusPx,
                                density = density.density,
                            )
                        } else {
                            val elapsedClose = (1f - v / from.coerceAtLeast(1e-3f)).coerceIn(0f, 1f) * MorphCloseSeconds
                            morphClose(
                                t = elapsedClose,
                                startT = if (from >= 1f) null else from * MorphOpenSeconds,
                                anchor = startAnchor,
                                card = targetRect,
                                cardRadius = panelRadiusPx,
                                density = density.density,
                            )
                        }
                        val k = baseFrame.settled
                        val pull = currentRubberPull
                        val stretched = if (pull != Offset.Zero) {
                            baseFrame.platter.rubberStretched(Offset(pull.x * k, pull.y * k))
                        } else {
                            baseFrame.platter
                        }
                        val surfaceAlpha = if (useButtonDroplet) {
                            if (from == null) 1f else (1f - baseFrame.absorbed).coerceIn(0f, 1f)
                        } else {
                            if (from == null) {
                                smoothstep(0f, 0.14f, baseFrame.settled)
                            } else {
                                smoothstep(0f, 0.42f, baseFrame.settled)
                            }
                        }
                        platterBoundsRef.value = stretched
                        Triple(baseFrame, stretched, surfaceAlpha)
                    }
                }

                val clipShape = remember { DynamicMenuClipShape() }

                Box(modifier = Modifier.fillMaxSize()) {
                    // 1) Fixed-sweep metaball liquid glass / solid / fallback background layer
                    when {
                        supportsAgsl && useLiquidShader && backdrop != null -> {
                            val glassShader = remember { MenuGlassShaderHolder() }
                            Box(
                                modifier = Modifier
                                    .offset {
                                        IntOffset(sweep.left.roundToInt(), sweep.top.roundToInt())
                                    }
                                    .size(
                                        width = with(density) { sweep.width.toDp() },
                                        height = with(density) { sweep.height.toDp() },
                                    )
                                    .graphicsLayer {
                                        clip = false
                                        val (f, stretched, surfAlpha) = frameState.value
                                        renderEffect = glassShader.buildRenderEffect(
                                            sweep = sweep,
                                            platter = stretched,
                                            platterRadius = f.radius,
                                            droplet = f.droplet,
                                            dropletRadius = f.dropletRadius,
                                            blend = f.blend,
                                            settled = f.settled,
                                            allowDroplet = useButtonDroplet,
                                            surfaceAlpha = surfAlpha,
                                            density = density.density,
                                            isDark = isDark,
                                        )
                                    }
                                    .drawBackdrop(
                                        backdrop = backdrop,
                                        shape = { RectangleShape },
                                        effects = {
                                            vibrancy()
                                            blur(8.5f.dp.toPx())
                                        },
                                        highlight = null,
                                        shadow = null,
                                        onDrawSurface = {
                                            drawRect(tintSurfaceColor)
                                        },
                                    ),
                            )
                        }

                        supportsAgsl -> {
                            val solidShader = remember { MenuSolidShaderHolder() }
                            Canvas(
                                modifier = Modifier
                                    .offset {
                                        IntOffset(sweep.left.roundToInt(), sweep.top.roundToInt())
                                    }
                                    .size(
                                        width = with(density) { sweep.width.toDp() },
                                        height = with(density) { sweep.height.toDp() },
                                    ),
                            ) {
                                val (f, stretched, surfAlpha) = frameState.value
                                val brush = solidShader.updateAndGetBrush(
                                    platter = stretched.translate(-sweep.topLeft),
                                    platterRadius = f.radius,
                                    droplet = f.droplet.translate(-sweep.topLeft),
                                    dropletRadius = f.dropletRadius,
                                    blend = f.blend,
                                    settled = f.settled,
                                    allowDroplet = useButtonDroplet,
                                    surfaceAlpha = surfAlpha,
                                    fillColor = fallbackContainerColor,
                                    density = density.density,
                                    isDark = isDark,
                                )
                                drawRect(brush = brush)
                            }
                        }

                        else -> {
                            Canvas(modifier = Modifier.fillMaxSize()) {
                                val (f, stretched, surfAlpha) = frameState.value
                                val r = min(f.radius, min(stretched.width, stretched.height) * 0.5f).coerceAtLeast(0f)
                                if (stretched.width > 1f && stretched.height > 1f && surfAlpha > 0.005f) {
                                    drawRoundRect(
                                        color = Color.Black.copy(alpha = (if (isDark) 0.24f else 0.12f) * f.settled * surfAlpha),
                                        topLeft = stretched.topLeft + Offset(0f, 6.dp.toPx()),
                                        size = stretched.size,
                                        cornerRadius = CornerRadius(r),
                                    )
                                    drawRoundRect(
                                        color = fallbackContainerColor.copy(alpha = fallbackContainerColor.alpha * surfAlpha),
                                        topLeft = stretched.topLeft,
                                        size = stretched.size,
                                        cornerRadius = CornerRadius(r),
                                    )
                                    drawRoundRect(
                                        color = Color.White.copy(alpha = (if (isDark) 0.16f else 0.45f) * surfAlpha),
                                        topLeft = stretched.topLeft,
                                        size = stretched.size,
                                        cornerRadius = CornerRadius(r),
                                        style = Stroke(width = 1.dp.toPx()),
                                    )
                                }
                            }
                        }
                    }

                    // 2) Button droplet glyph clone (shrinks into platter on open, cross-fades back on close)
                    val iconVector = state.anchorIcon
                    if (iconVector != null && useButtonDroplet) {
                        Box(
                            modifier = Modifier
                                .offset {
                                    IntOffset(startAnchor.left.roundToInt(), startAnchor.top.roundToInt())
                                }
                                .size(
                                    width = with(density) { startAnchor.width.toDp() },
                                    height = with(density) { startAnchor.height.toDp() },
                                )
                                .graphicsLayer {
                                    val (f, _, _) = frameState.value
                                    val d = f.droplet
                                    translationX = d.center.x - startAnchor.center.x
                                    translationY = d.center.y - startAnchor.center.y
                                    scaleX = (d.width / startAnchor.width.coerceAtLeast(1f)).coerceAtLeast(0.05f)
                                    scaleY = (d.height / startAnchor.height.coerceAtLeast(1f)).coerceAtLeast(0.05f)
                                    val closeFade = if (closeFrom == null) 1f else (1f - f.absorbed).coerceIn(0f, 1f)
                                    alpha = f.glyphAlpha * closeFade
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                imageVector = iconVector,
                                contentDescription = null,
                                modifier = Modifier.size(19.dp),
                                tint = resolvedDropletTint,
                            )
                        }
                    }

                    // 3) Clipped menu content at fixed targetRect size, transformed solely in graphicsLayer
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .graphicsLayer {
                                val (f, stretched, _) = frameState.value
                                clip = true
                                shape = clipShape.prepare(stretched, f.radius)
                            },
                    ) {
                        Box(
                            modifier = Modifier
                                .offset {
                                    IntOffset(targetRect.left.roundToInt(), targetRect.top.roundToInt())
                                }
                                .size(
                                    width = with(density) { targetSize.width.toDp() },
                                    height = with(density) { targetSize.height.toDp() },
                                )
                                .graphicsLayer {
                                    val (f, stretched, _) = frameState.value
                                    val s = f.contentScale.coerceIn(0.15f, 1.35f)
                                    scaleX = s
                                    scaleY = s
                                    translationX = stretched.center.x - targetRect.center.x
                                    translationY = stretched.center.y - targetRect.center.y
                                    alpha = f.reveal
                                }
                                .splyraCachedBlur(
                                    continuous = true,
                                    radius = { frameState.value.first.blur.dp },
                                ),
                        ) {
                            menuColumnContent()
                        }
                    }
                }
            }

            val measuredOverlay = overlayPlaceables.first().measure(constraints)
            layout(constraints.maxWidth, constraints.maxHeight) {
                measuredOverlay.place(0, 0)
            }
        }
    }
}

private class DynamicMenuClipShape : Shape {
    private var rect = Rect.Zero
    private var radius = 0f

    fun prepare(r: Rect, cornerRadius: Float): Shape {
        rect = r
        radius = cornerRadius
        return this
    }

    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        if (rect.width <= 0.5f || rect.height <= 0.5f) {
            return Outline.Rectangle(Rect.Zero)
        }
        val cr = min(radius, min(rect.width, rect.height) * 0.5f).coerceAtLeast(0f)
        return Outline.Rounded(RoundRect(rect, CornerRadius(cr)))
    }
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private class MenuGlassShaderHolder {
    private val shader = RuntimeShader(MENU_MORPH_GLASS_AGSL)

    fun buildRenderEffect(
        sweep: Rect,
        platter: Rect,
        platterRadius: Float,
        droplet: Rect,
        dropletRadius: Float,
        blend: Float,
        settled: Float,
        allowDroplet: Boolean,
        surfaceAlpha: Float,
        density: Float,
        isDark: Boolean,
    ): RenderEffect {
        val lp = platter.translate(-sweep.topLeft)
        val ld = droplet.translate(-sweep.topLeft)
        val pr = min(platterRadius, min(lp.width, lp.height) * 0.5f).coerceAtLeast(0.5f)
        val dr = min(dropletRadius, min(ld.width, ld.height) * 0.5f).coerceAtLeast(0.5f)
        val useDroplet = if (
            allowDroplet &&
            ld.width > 1f &&
            ld.height > 1f &&
            !(blend <= 0.01f && settled >= 0.9f)
        ) {
            1f
        } else {
            0f
        }

        shader.setFloatUniform("uSweepSize", sweep.width.coerceAtLeast(2f), sweep.height.coerceAtLeast(2f))
        shader.setFloatUniform(
            "uPlatter",
            lp.center.x,
            lp.center.y,
            (lp.width * 0.5f).coerceAtLeast(0.5f),
            (lp.height * 0.5f).coerceAtLeast(0.5f),
        )
        shader.setFloatUniform("uPlatterR", pr)
        shader.setFloatUniform(
            "uDroplet",
            ld.center.x,
            ld.center.y,
            (ld.width * 0.5f).coerceAtLeast(0.5f),
            (ld.height * 0.5f).coerceAtLeast(0.5f),
        )
        shader.setFloatUniform("uDropletR", dr)
        shader.setFloatUniform("uBlend", blend.coerceAtLeast(0f))
        shader.setFloatUniform("uUseDroplet", useDroplet)
        shader.setFloatUniform("uSettled", settled.coerceIn(0f, 1f))
        shader.setFloatUniform("uSurfaceAlpha", surfaceAlpha.coerceIn(0f, 1f))
        shader.setFloatUniform("uDensity", density)
        shader.setFloatUniform("uDark", if (isDark) 1f else 0f)
        return AndroidRenderEffect.createRuntimeShaderEffect(shader, "content").asComposeRenderEffect()
    }
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private class MenuSolidShaderHolder {
    private val shader = RuntimeShader(MENU_MORPH_SOLID_AGSL)
    private val brush = object : ShaderBrush() {
        override fun createShader(size: Size): Shader = shader
    }

    fun updateAndGetBrush(
        platter: Rect,
        platterRadius: Float,
        droplet: Rect,
        dropletRadius: Float,
        blend: Float,
        settled: Float,
        allowDroplet: Boolean,
        surfaceAlpha: Float,
        fillColor: Color,
        density: Float,
        isDark: Boolean,
    ): ShaderBrush {
        val pr = min(platterRadius, min(platter.width, platter.height) * 0.5f).coerceAtLeast(0.5f)
        val dr = min(dropletRadius, min(droplet.width, droplet.height) * 0.5f).coerceAtLeast(0.5f)
        val useDroplet = if (allowDroplet && droplet.width > 1f && droplet.height > 1f) 1f else 0f

        shader.setFloatUniform(
            "uPlatter",
            platter.center.x,
            platter.center.y,
            (platter.width * 0.5f).coerceAtLeast(0.5f),
            (platter.height * 0.5f).coerceAtLeast(0.5f),
        )
        shader.setFloatUniform("uPlatterR", pr)
        shader.setFloatUniform(
            "uDroplet",
            droplet.center.x,
            droplet.center.y,
            (droplet.width * 0.5f).coerceAtLeast(0.5f),
            (droplet.height * 0.5f).coerceAtLeast(0.5f),
        )
        shader.setFloatUniform("uDropletR", dr)
        shader.setFloatUniform("uBlend", blend.coerceAtLeast(0f))
        shader.setFloatUniform("uUseDroplet", useDroplet)
        shader.setFloatUniform("uSettled", settled.coerceIn(0f, 1f))
        shader.setFloatUniform("uSurfaceAlpha", surfaceAlpha.coerceIn(0f, 1f))
        shader.setFloatUniform("uFillColor", fillColor.red, fillColor.green, fillColor.blue, fillColor.alpha)
        shader.setFloatUniform("uDensity", density)
        shader.setFloatUniform("uDark", if (isDark) 1f else 0f)
        return brush
    }
}

private const val MENU_MORPH_SDF_COMMON = """
uniform float4 uPlatter;    // cx, cy, hx, hy
uniform float uPlatterR;
uniform float4 uDroplet;    // cx, cy, hx, hy
uniform float uDropletR;
uniform float uBlend;
uniform float uUseDroplet;
uniform float uSettled;
uniform float uSurfaceAlpha;
uniform float uDensity;
uniform float uDark;

float sdRoundRect(float2 p, float2 c, float2 h, float r) {
    float rr = min(r, min(h.x, h.y));
    float2 q = abs(p - c) - h + rr;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rr;
}

float sminPoly(float a, float b, float k) {
    if (k <= 0.5) return min(a, b);
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

float morphSdf(float2 p) {
    float dp = sdRoundRect(p, uPlatter.xy, uPlatter.zw, uPlatterR);
    if (uUseDroplet < 0.5) return dp;
    float dd = sdRoundRect(p, uDroplet.xy, uDroplet.zw, uDropletR);
    return sminPoly(dp, dd, uBlend);
}
"""

private const val MENU_MORPH_GLASS_AGSL = """
uniform shader content;
uniform float2 uSweepSize;
""" + MENU_MORPH_SDF_COMMON + """
half4 main(float2 coord) {
    float d = morphSdf(coord);
    float eps = max(0.75, uDensity * 0.6);
    float2 grad = float2(
        morphSdf(coord + float2(eps, 0.0)) - morphSdf(coord - float2(eps, 0.0)),
        morphSdf(coord + float2(0.0, eps)) - morphSdf(coord - float2(0.0, eps))
    );
    float gLen = max(length(grad), 1e-4);
    float2 n = grad / gLen;
    if (uBlend > 0.5 && uUseDroplet > 0.5) {
        d /= clamp(gLen / (2.0 * eps), 0.40, 1.0);
    }

    float edgeSoft = max(1.0, uDensity * 0.75);
    float cov = clamp(1.0 - smoothstep(-edgeSoft * 0.5, edgeSoft * 0.5, d), 0.0, 1.0);

    // Dual-layer soft ambient + key shadow outside the fused droplet-platter silhouette
    if (cov <= 0.001) {
        if (uSettled <= 0.005 || uSurfaceAlpha <= 0.005) return half4(0.0);
        float ambR = 18.0 * uDensity;
        float keyR = 12.0 * uDensity;
        float shAmb = d < ambR ? pow(clamp(1.0 - d / ambR, 0.0, 1.0), 2.4) * (uDark > 0.5 ? 0.24 : 0.10) : 0.0;
        float dKey = morphSdf(coord - float2(0.0, 5.5 * uDensity));
        float shKey = dKey < keyR ? pow(clamp(1.0 - max(dKey, 0.0) / keyR, 0.0, 1.0), 2.2) * (uDark > 0.5 ? 0.22 : 0.09) : 0.0;
        float sh = clamp((shAmb + shKey) * uSettled * uSurfaceAlpha, 0.0, 0.45);
        return half4(0.0, 0.0, 0.0, half(sh));
    }

    float depth = max(-d, 0.0);
    float bevelW = 14.0 * uDensity;
    float t = clamp(depth / bevelW, 0.0, 1.0);
    float lensCurve = (1.0 - sqrt(clamp(t * (2.0 - t), 0.0, 1.0)));
    float refractPx = lensCurve * 11.0 * uDensity;
    float dispPx = lensCurve * 1.8 * uDensity;

    float2 uvMin = float2(0.5);
    float2 uvMax = max(uSweepSize - float2(0.5), uvMin);
    float2 sampleBase = clamp(coord - n * refractPx, uvMin, uvMax);

    float3 rgb;
    rgb.r = content.eval(clamp(sampleBase - n * dispPx, uvMin, uvMax)).rgb.r;
    rgb.g = content.eval(sampleBase).rgb.g;
    rgb.b = content.eval(clamp(sampleBase + n * dispPx, uvMin, uvMax)).rgb.b;

    // Specular glass rim highlight tracing the entire fused silhouette
    float rim = 1.0 - smoothstep(0.0, 1.8 * uDensity, depth);
    float dirLight = clamp(abs(dot(n, normalize(float2(-0.7, -0.7)))) * 0.85 + 0.15, 0.0, 1.0);
    float rimStrength = rim * dirLight * (uDark > 0.5 ? 0.30 : 0.65);
    rgb = clamp(rgb + float3(rimStrength), 0.0, 1.0);

    float outA = cov * clamp(uSurfaceAlpha, 0.0, 1.0);
    return half4(half3(rgb * outA), half(outA));
}
"""

private const val MENU_MORPH_SOLID_AGSL = MENU_MORPH_SDF_COMMON + """
uniform float4 uFillColor;

half4 main(float2 coord) {
    float d = morphSdf(coord);
    float edgeSoft = max(1.0, uDensity * 0.75);
    float cov = clamp(1.0 - smoothstep(-edgeSoft * 0.5, edgeSoft * 0.5, d), 0.0, 1.0);

    if (cov <= 0.001) {
        if (uSettled <= 0.005 || uSurfaceAlpha <= 0.005) return half4(0.0);
        float shR = 14.0 * uDensity;
        if (d > shR) return half4(0.0);
        float sh = pow(clamp(1.0 - d / shR, 0.0, 1.0), 2.3) * (uDark > 0.5 ? 0.28 : 0.12) * uSettled * uSurfaceAlpha;
        return half4(0.0, 0.0, 0.0, half(sh));
    }

    float surfA = clamp(uSurfaceAlpha, 0.0, 1.0);
    float depth = max(-d, 0.0);
    float rim = (1.0 - smoothstep(0.0, 1.3 * uDensity, depth)) * (uDark > 0.5 ? 0.18 : 0.42);
    float outAlpha = clamp(uFillColor.a + rim * (1.0 - uFillColor.a), 0.0, 1.0) * cov * surfA;
    float3 outRgb = clamp(uFillColor.rgb * uFillColor.a + float3(rim), 0.0, 1.0) * cov * surfA;
    return half4(half3(outRgb), half(outAlpha));
}
"""

@Composable
private fun GlassPopupMenuRow(
    item: GlassMenuItem,
    isHovered: Boolean,
    contentColor: Color,
    summaryColor: Color,
    modifier: Modifier = Modifier,
    onAccessibilityClick: () -> Unit,
) {
    val resolvedTint = if (item.enabled) contentColor else contentColor.copy(alpha = 0.38f)
    val pressScale by animateFloatAsState(
        targetValue = if (isHovered && item.enabled) 0.97f else 1f,
        animationSpec = splyraResponseSpring(0.22f, 0.85f),
        label = "menuRowScale",
    )

    Row(
        modifier = modifier
            .fillMaxWidth()
            .graphicsLayer {
                scaleX = pressScale
                scaleY = pressScale
            }
            .semantics(mergeDescendants = true) {
                role = Role.Button
                if (item.selected) selected = true
                if (!item.enabled) disabled()
                onClick(label = item.label) {
                    if (item.enabled) {
                        onAccessibilityClick()
                        true
                    } else {
                        false
                    }
                }
            }
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (item.icon != null) {
            Icon(
                imageVector = item.icon,
                contentDescription = item.label,
                modifier = Modifier.size(19.dp),
                tint = resolvedTint,
            )
            Spacer(modifier = Modifier.width(10.dp))
        }
        Column(
            modifier = Modifier.weight(1f, fill = false),
            verticalArrangement = Arrangement.spacedBy(1.dp),
        ) {
            Text(
                text = item.label,
                fontSize = 14.sp,
                fontWeight = if (item.selected || item.destructive) FontWeight.SemiBold else FontWeight.Medium,
                color = resolvedTint,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (!item.summary.isNullOrBlank()) {
                Text(
                    text = item.summary,
                    fontSize = 11.sp,
                    color = if (item.enabled) summaryColor else summaryColor.copy(alpha = 0.5f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (item.selected) {
            Spacer(modifier = Modifier.width(8.dp))
            Icon(
                imageVector = MiuixIcons.Basic.Check,
                contentDescription = stringResource(R.string.menu_enabled),
                modifier = Modifier.size(16.dp),
                tint = contentColor,
            )
        }
    }
}
