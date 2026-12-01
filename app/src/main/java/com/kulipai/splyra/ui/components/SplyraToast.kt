// Adapted from mochi-compose (Copyright 2026, mochi-compose contributors, Apache-2.0)

package com.kulipai.splyra.ui.components

import android.os.SystemClock
import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp as colorLerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.R
import com.kulipai.splyra.ui.components.motion.SplyraBlurCrossfade
import com.kulipai.splyra.ui.components.motion.SplyraBlurText
import com.kulipai.splyra.ui.components.motion.SplyraBlurTransitions
import com.kulipai.splyra.ui.components.motion.SplyraMotionTokens
import com.kulipai.splyra.ui.components.motion.lerp
import com.kulipai.splyra.ui.components.motion.rubberBand
import com.kulipai.splyra.ui.components.motion.smoothstep
import com.kulipai.splyra.ui.components.motion.splyraPressDeform
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import com.kyant.shapes.Capsule
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Check
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.theme.MiuixTheme

enum class SplyraToastTone {
    Info,
    Success,
    Warning,
    Error,
}

@Immutable
class SplyraToastData internal constructor(
    val title: String,
    val subtitle: String?,
    val tone: SplyraToastTone,
    val icon: (@Composable (tint: Color) -> Unit)?,
    val durationMillis: Long,
    val onClick: (() -> Unit)?,
    internal val id: Long,
)

@Stable
class SplyraToastState internal constructor() {
    internal var current: SplyraToastData? by mutableStateOf(null)
    private var seq = 0L

    fun show(
        title: String,
        subtitle: String? = null,
        tone: SplyraToastTone = SplyraToastTone.Info,
        icon: (@Composable (tint: Color) -> Unit)? = null,
        durationMillis: Long = 2400L,
        onClick: (() -> Unit)? = null,
    ) {
        if (title.isBlank()) return
        current = SplyraToastData(title, subtitle, tone, icon, durationMillis, onClick, ++seq)
    }

    fun info(
        title: String,
        subtitle: String? = null,
        durationMillis: Long = 2400L,
        onClick: (() -> Unit)? = null,
    ) = show(title, subtitle, SplyraToastTone.Info, durationMillis = durationMillis, onClick = onClick)

    fun success(
        title: String,
        subtitle: String? = null,
        durationMillis: Long = 2400L,
        onClick: (() -> Unit)? = null,
    ) = show(title, subtitle, SplyraToastTone.Success, durationMillis = durationMillis, onClick = onClick)

    fun warning(
        title: String,
        subtitle: String? = null,
        durationMillis: Long = 2800L,
        onClick: (() -> Unit)? = null,
    ) = show(title, subtitle, SplyraToastTone.Warning, durationMillis = durationMillis, onClick = onClick)

    fun error(
        title: String,
        subtitle: String? = null,
        durationMillis: Long = 3200L,
        onClick: (() -> Unit)? = null,
    ) = show(title, subtitle, SplyraToastTone.Error, durationMillis = durationMillis, onClick = onClick)

    fun dismiss() {
        current = null
    }
}

val LocalSplyraToast = staticCompositionLocalOf<SplyraToastState> {
    error("LocalSplyraToast not provided")
}

@Composable
fun rememberSplyraToastState(): SplyraToastState = remember { SplyraToastState() }

@Composable
fun ProvideSplyraToast(
    state: SplyraToastState = rememberSplyraToastState(),
    content: @Composable () -> Unit,
) {
    CompositionLocalProvider(LocalSplyraToast provides state, content = content)
}

@Composable
fun SplyraToastHost(
    state: SplyraToastState,
    modifier: Modifier = Modifier,
) {
    var shown by remember { mutableStateOf<SplyraToastData?>(null) }
    val presence = remember { Animatable(0f) }
    val departure = remember { Animatable(0f) }
    val drag = remember { Animatable(0f) }
    var held by remember { mutableStateOf(false) }
    val view = LocalView.current

    LaunchedEffect(state.current) {
        val t = state.current
        if (t != null) {
            shown = t
            runCatching { view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK) }
            coroutineScope {
                launch { drag.animateTo(0f, ToastDragResetSpring) }
                launch { departure.animateTo(0f, tween(160)) }
                launch { presence.animateTo(1f, SplyraMotionTokens.Present) }
            }
            var left = t.durationMillis
            var done = false
            while (!done && left > 0L) {
                if (held) {
                    snapshotFlow { held }.first { !it }
                    left = left.coerceAtLeast(800L)
                }
                val startMs = SystemClock.uptimeMillis()
                val interrupted = withTimeoutOrNull(left) {
                    snapshotFlow { held }.first { it }
                }
                if (interrupted == null) {
                    done = true
                } else {
                    val elapsed = (SystemClock.uptimeMillis() - startMs).coerceAtLeast(0L)
                    left = (left - elapsed).coerceAtLeast(800L)
                }
            }
            if (state.current?.id == t.id) state.current = null
        } else if (shown != null) {
            departure.animateTo(1f, tween(190, easing = FastOutLinearInEasing))
            shown = null
            presence.snapTo(0f)
            departure.snapTo(0f)
            drag.snapTo(0f)
        }
    }

    val toast = shown ?: return
    val isDark = LocalSplyraDarkTheme.current
    val miuixColors = MiuixTheme.colorScheme
    val containerColor = if (isDark) Color(0xFFF3F4F8) else Color(0xFF17181E)
    val preferredContent = if (isDark) Color(0xFF121318) else Color(0xFFF7F8FC)
    val contentColor = remember(containerColor, preferredContent) {
        toastContentColor(containerColor, preferredContent)
    }
    val secondaryColor = contentColor.copy(alpha = 0.78f)
    val borderColor = if (isDark) Color.Black.copy(alpha = 0.08f) else Color.White.copy(alpha = 0.14f)
    fun accentFor(tone: SplyraToastTone): Color = when (tone) {
        SplyraToastTone.Info -> if (isDark) miuixColors.primary else Color(0xFF6BA6FF)
        SplyraToastTone.Success -> if (isDark) Color(0xFF1A9E56) else Color(0xFF4ADE80)
        SplyraToastTone.Warning -> if (isDark) Color(0xFFD97706) else Color(0xFFFBBF24)
        SplyraToastTone.Error -> if (isDark) Color(0xFFDC2626) else Color(0xFFF87171)
    }

    val density = LocalDensity.current
    val snapDrag = remember { Channel<Float>(Channel.CONFLATED) }
    LaunchedEffect(snapDrag) {
        for (y in snapDrag) drag.snapTo(y)
    }
    val scope = rememberCoroutineScope()
    val islandW = with(density) { IslandWidth.toPx() }
    val islandH = with(density) { IslandHeight.toPx() }
    val closeLabel = stringResource(R.string.action_close)
    val capsuleShape = remember { Capsule() }

    DisposableEffect(toast.id) { onDispose { held = false } }

    Box(
        modifier
            .fillMaxSize()
            .statusBarsPadding()
            .padding(top = 6.dp),
        contentAlignment = Alignment.TopCenter,
    ) {
        Layout(
            content = {
                Row(
                    Modifier
                        .widthIn(max = 360.dp)
                        .height(IntrinsicSize.Min)
                        .padding(end = 18.dp, top = 8.dp, bottom = 8.dp)
                        .graphicsLayer { alpha = smoothstep(0.12f, 0.6f, presence.value) },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    SplyraBlurCrossfade(
                        targetState = toast.tone to toast.icon,
                        modifier = Modifier.fillMaxHeight(),
                        transition = SplyraBlurTransitions.Replace,
                        contentAlignment = Alignment.Center,
                    ) { (slotTone, customIcon) ->
                        Box(
                            Modifier
                                .padding(start = 10.dp, end = 10.dp)
                                .fillMaxHeight()
                                .defaultMinSize(minHeight = 28.dp)
                                .aspectRatio(1f, matchHeightConstraintsFirst = true),
                            contentAlignment = Alignment.Center,
                        ) {
                            if (customIcon != null) {
                                customIcon(contentColor)
                            } else {
                                ToastToneGlyph(tone = slotTone, accent = accentFor(slotTone))
                            }
                        }
                    }
                    Column(modifier = Modifier.weight(1f, fill = false)) {
                        SplyraBlurText(
                            text = toast.title,
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = contentColor,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            transition = SplyraBlurTransitions.Replace,
                            contentAlignment = Alignment.CenterStart,
                        )
                        SplyraBlurCrossfade(
                            targetState = toast.subtitle,
                            transition = SplyraBlurTransitions.Subtle,
                            contentAlignment = Alignment.CenterStart,
                        ) { subtitle ->
                            if (!subtitle.isNullOrBlank()) {
                                top.yukonga.miuix.kmp.basic.Text(
                                    text = subtitle,
                                    fontSize = 11.5.sp,
                                    color = secondaryColor,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            },
            modifier = Modifier
                .splyraPressDeform(scale = 1.04f, follow = 4.dp)
                .graphicsLayer {
                    val p = presence.value.coerceIn(0f, 1f)
                    val exit = departure.value.coerceIn(0f, 1f)
                    val scale = lerp(0.96f, 1f, p) * (1f - 0.035f * exit)
                    scaleX = scale
                    scaleY = scale
                    transformOrigin = TransformOrigin(0.5f, 0f)
                    translationY = drag.value - (10.dp.toPx() * (1f - p) + 18.dp.toPx() * exit)
                    alpha = smoothstep(0f, 0.2f, p) * (1f - exit)
                }
                .drawBehind {
                    val radius = size.minDimension / 2f
                    val shadowBase = Color.Black.copy(alpha = if (isDark) 0.14f else 0.10f)
                    val spread = 8.dp.toPx()
                    val yShift = 4.dp.toPx()
                    drawRoundRect(
                        color = shadowBase.copy(alpha = shadowBase.alpha * 0.45f),
                        topLeft = Offset(-spread, -spread * 0.4f + yShift),
                        size = Size(size.width + spread * 2f, size.height + spread * 1.8f),
                        cornerRadius = CornerRadius(radius + spread),
                    )
                    drawRoundRect(
                        color = shadowBase,
                        topLeft = Offset(-spread * 0.45f, -spread * 0.15f + yShift * 0.6f),
                        size = Size(size.width + spread * 0.9f, size.height + spread * 0.9f),
                        cornerRadius = CornerRadius(radius + spread * 0.45f),
                    )
                }
                .clip(capsuleShape)
                .background(containerColor)
                .border(0.75.dp, borderColor, capsuleShape)
                .semantics(mergeDescendants = true) {
                    liveRegion = LiveRegionMode.Polite
                    val action = toast.onClick
                    if (action != null) {
                        role = Role.Button
                        onClick {
                            action()
                            state.dismiss()
                            true
                        }
                    } else {
                        onClick(label = closeLabel) {
                            state.dismiss()
                            true
                        }
                    }
                }
                .pointerInput(toast.id) {
                    val dismissPx = 24.dp.toPx()
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        held = true
                        val tracker = VelocityTracker()
                        var dy = 0f
                        var lastShownDy = 0f
                        var moved = false
                        var completed = false
                        try {
                            tracker.addPosition(down.uptimeMillis, down.position)
                            while (true) {
                                val c = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                                tracker.addPosition(c.uptimeMillis, c.position)
                                dy += c.position.y - c.previousPosition.y
                                if (!moved && abs(dy) > viewConfiguration.touchSlop) moved = true
                                val shownDy = if (dy < 0f) {
                                    dy
                                } else {
                                    rubberBand(dy, size.height.coerceAtLeast(1) * 3f, 14.dp.toPx())
                                }
                                lastShownDy = shownDy
                                snapDrag.trySend(shownDy)
                                c.consume()
                                if (!c.pressed) break
                            }
                            completed = true
                        } finally {
                            held = false
                            if (!completed) {
                                scope.launch { drag.snapTo(0f) }
                            }
                        }
                        val v = tracker.calculateVelocity().y
                        if (moved && (dy < -dismissPx || v < -600f)) {
                            val away = lastShownDy - size.height * 1.5f
                            scope.launch {
                                drag.snapTo(lastShownDy)
                                drag.animateTo(away, SplyraMotionTokens.Settle, initialVelocity = v.coerceAtMost(0f))
                            }
                            state.dismiss()
                        } else if (!moved) {
                            toast.onClick?.invoke()
                            state.dismiss()
                        } else {
                            scope.launch {
                                drag.snapTo(lastShownDy)
                                drag.animateTo(0f, SplyraMotionTokens.Control, initialVelocity = v)
                            }
                        }
                    }
                },
        ) { ms, c ->
            val p = ms.first().measure(Constraints(maxWidth = c.maxWidth))
            val k = presence.value.coerceAtLeast(0f)
            val w = lerp(islandW, p.width.toFloat(), k).roundToInt().coerceAtLeast(1)
            val h = lerp(islandH, p.height.toFloat(), k).roundToInt().coerceAtLeast(1)
            layout(w, h) { p.place((w - p.width) / 2, (h - p.height) / 2) }
        }
    }
}

@Composable
private fun ToastToneGlyph(
    tone: SplyraToastTone,
    accent: Color,
) {
    Box(
        modifier = Modifier
            .size(26.dp)
            .clip(CircleShape)
            .background(accent.copy(alpha = 0.16f)),
        contentAlignment = Alignment.Center,
    ) {
        when (tone) {
            SplyraToastTone.Success -> Icon(
                imageVector = MiuixIcons.Basic.Check,
                contentDescription = null,
                modifier = Modifier.size(15.dp),
                tint = accent,
            )

            SplyraToastTone.Error -> Icon(
                imageVector = MiuixIcons.Basic.Close,
                contentDescription = null,
                modifier = Modifier.size(14.dp),
                tint = accent,
            )

            SplyraToastTone.Warning -> Canvas(modifier = Modifier.size(14.dp)) {
                val stroke = 2.dp.toPx()
                val cx = size.width / 2f
                drawLine(
                    color = accent,
                    start = Offset(cx, size.height * 0.16f),
                    end = Offset(cx, size.height * 0.60f),
                    strokeWidth = stroke,
                    cap = StrokeCap.Round,
                )
                drawCircle(
                    color = accent,
                    radius = stroke * 0.62f,
                    center = Offset(cx, size.height * 0.84f),
                )
            }

            SplyraToastTone.Info -> Canvas(modifier = Modifier.size(14.dp)) {
                val stroke = 1.9.dp.toPx()
                val cx = size.width / 2f
                drawCircle(
                    color = accent,
                    radius = stroke * 0.60f,
                    center = Offset(cx, size.height * 0.22f),
                )
                drawLine(
                    color = accent,
                    start = Offset(cx, size.height * 0.44f),
                    end = Offset(cx, size.height * 0.86f),
                    strokeWidth = stroke,
                    cap = StrokeCap.Round,
                )
            }
        }
    }
}

private fun toastContentColor(container: Color, preferred: Color): Color {
    fun contrast(a: Color, b: Color): Float {
        val x = a.luminance()
        val y = b.luminance()
        return (maxOf(x, y) + 0.05f) / (minOf(x, y) + 0.05f)
    }
    val base = preferred.copy(alpha = 1f)
    if (contrast(base, container) >= 12f) return base
    val extreme = if (contrast(Color.White, container) >= contrast(Color.Black, container)) Color.White else Color.Black
    if (contrast(extreme, container) < 12f) return extreme
    var low = 0f
    var high = 1f
    repeat(16) {
        val mid = (low + high) / 2f
        if (contrast(colorLerp(base, extreme, mid), container) >= 12f) high = mid else low = mid
    }
    return colorLerp(base, extreme, high)
}

private val IslandWidth = 120.dp
private val IslandHeight = 36.dp
private val ToastDragResetSpring = spring<Float>(dampingRatio = 1f, stiffness = 500f, visibilityThreshold = 0.5f)
