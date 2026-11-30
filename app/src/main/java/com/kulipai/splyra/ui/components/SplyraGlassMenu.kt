package com.kulipai.splyra.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.changedToUp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.util.fastRoundToInt
import com.kulipai.splyra.R
import com.kulipai.splyra.ui.components.liquid.InteractiveHighlight
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
import com.kyant.backdrop.highlight.Highlight
import com.kyant.backdrop.isRuntimeShaderSupported
import com.kyant.backdrop.shadow.Shadow
import com.kyant.shapes.RoundedRectangle
import kotlinx.coroutines.launch
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Check
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.utils.MiuixIndication
import kotlin.math.tanh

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

    fun open(
        anchorBounds: Rect,
        items: List<GlassMenuItem>,
        horizontalAlignment: Alignment.Horizontal = Alignment.End,
    ) {
        if (items.isEmpty()) return
        this.anchorBounds = anchorBounds
        this.items = items
        this.horizontalAlignment = horizontalAlignment
        this.visible = true
    }

    fun dismiss() {
        visible = false
    }
}

@Composable
fun rememberGlassMenuState(): GlassMenuState = remember { GlassMenuState() }

@Composable
fun BoxScope.SplyraGlassMenuHost(
    state: GlassMenuState,
    backdrop: Backdrop?,
) {
    val scaleAnim = remember { Animatable(0.68f) }
    val alphaAnim = remember { Animatable(0f) }

    LaunchedEffect(state.visible) {
        if (state.visible) {
            launch {
                scaleAnim.snapTo(0.68f)
                scaleAnim.animateTo(
                    targetValue = 1f,
                    animationSpec = spring(dampingRatio = 0.62f, stiffness = 420f),
                )
            }
            launch {
                alphaAnim.animateTo(
                    targetValue = 1f,
                    animationSpec = tween(durationMillis = 140),
                )
            }
        } else if (alphaAnim.value > 0f) {
            launch {
                scaleAnim.animateTo(
                    targetValue = 0.78f,
                    animationSpec = spring(dampingRatio = 0.85f, stiffness = 560f),
                )
            }
            launch {
                alphaAnim.animateTo(
                    targetValue = 0f,
                    animationSpec = tween(durationMillis = 110),
                )
            }
        }
    }

    val active = state.visible || alphaAnim.value > 0.01f
    if (!active || state.items.isEmpty()) return

    val density = LocalDensity.current
    val layoutDirection = LocalLayoutDirection.current
    val windowInfo = LocalWindowInfo.current
    val systemBars = WindowInsets.systemBars
    val isDark = LocalSplyraDarkTheme.current
    val colors = MiuixTheme.colorScheme

    val animationScope = rememberCoroutineScope()
    val interactiveHighlight = remember(animationScope) {
        InteractiveHighlight(animationScope = animationScope)
    }

    var hostOrigin by remember { mutableStateOf(Offset.Zero) }
    var menuSize by remember { mutableStateOf(IntSize.Zero) }

    val safeMarginPx = with(density) { 12.dp.toPx() }
    val gapPx = with(density) { 6.dp.toPx() }
    val windowW = windowInfo.containerSize.width.toFloat().coerceAtLeast(1f)
    val windowH = windowInfo.containerSize.height.toFloat().coerceAtLeast(1f)

    val safeLeft = systemBars.getLeft(density, layoutDirection).toFloat() + safeMarginPx
    val safeTop = systemBars.getTop(density).toFloat() + safeMarginPx
    val safeRight = (windowW - systemBars.getRight(density, layoutDirection).toFloat() - safeMarginPx)
        .coerceAtLeast(safeLeft + 120f)
    val safeBottom = (windowH - systemBars.getBottom(density).toFloat() - safeMarginPx)
        .coerceAtLeast(safeTop + 120f)

    val anchor = state.anchorBounds
    val mWidth = menuSize.width.toFloat().coerceAtLeast(with(density) { 168.dp.toPx() })
    val mHeight = menuSize.height.toFloat().coerceAtLeast(with(density) { 120.dp.toPx() })

    val wantedLeft = when (state.horizontalAlignment) {
        Alignment.Start -> anchor.left
        Alignment.CenterHorizontally -> (anchor.left + anchor.right - mWidth) * 0.5f
        else -> anchor.right - mWidth
    }
    val clampedLeft = wantedLeft.coerceIn(
        safeLeft,
        (safeRight - mWidth).coerceAtLeast(safeLeft),
    )

    val spaceBelow = safeBottom - (anchor.bottom + gapPx)
    val spaceAbove = (anchor.top - gapPx) - safeTop
    val openBelow = mHeight <= spaceBelow || spaceBelow >= spaceAbove
    val wantedTop = if (openBelow) {
        anchor.bottom + gapPx
    } else {
        anchor.top - mHeight - gapPx
    }
    val clampedTop = wantedTop.coerceIn(
        safeTop,
        (safeBottom - mHeight).coerceAtLeast(safeTop),
    )

    val localX = (clampedLeft - hostOrigin.x).fastRoundToInt()
    val localY = (clampedTop - hostOrigin.y).fastRoundToInt()

    val pivotX = if (mWidth > 1f) {
        ((anchor.center.x - clampedLeft) / mWidth).coerceIn(0.08f, 0.92f)
    } else {
        0.9f
    }
    val pivotY = if (openBelow) 0f else 1f

    val useLiquidShader = isRuntimeShaderSupported() && backdrop != null
    val tintSurfaceColor = if (isDark) {
        Color(0xFF1A1A20).copy(alpha = 0.48f)
    } else {
        Color.White.copy(alpha = 0.44f)
    }
    val fallbackContainerColor = colors.surfaceContainer.copy(alpha = 0.92f)

    Box(
        modifier = Modifier
            .fillMaxSize()
            .onGloballyPositioned { hostOrigin = it.positionInWindow() },
    ) {
        // Fullscreen outside-tap dismiss scrim (transparent so backdrop stays crisp)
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

        val panelShapeModifier = if (useLiquidShader && backdrop != null) {
            Modifier.drawBackdrop(
                backdrop = backdrop,
                shape = { RoundedRectangle(22.dp) },
                effects = {
                    vibrancy()
                    blur(10f.dp.toPx())
                    lens(14f.dp.toPx(), 28f.dp.toPx(), depthEffect = true)
                },
                highlight = { Highlight.Default },
                shadow = {
                    Shadow(
                        radius = 24.dp,
                        color = Color.Black.copy(alpha = if (isDark) 0.36f else 0.16f),
                    )
                },
                layerBlock = {
                    transformOrigin = TransformOrigin(pivotX, pivotY)
                    val s = scaleAnim.value.coerceAtLeast(0.01f)
                    val progress = interactiveHighlight.pressProgress
                    val pressBump = 1f + 0.012f * progress
                    scaleX = s * pressBump
                    scaleY = s * pressBump
                    alpha = alphaAnim.value

                    val minDim = size.minDimension.coerceAtLeast(1f)
                    val maxDrag = 4.dp.toPx()
                    val off = interactiveHighlight.offset
                    translationX = maxDrag * tanh(0.04f * off.x / minDim)
                    translationY = maxDrag * tanh(0.04f * off.y / minDim)
                },
                onDrawSurface = {
                    drawRect(tintSurfaceColor)
                },
            )
        } else {
            val shape = RoundedRectangle(22.dp)
            Modifier
                .graphicsLayer {
                    transformOrigin = TransformOrigin(pivotX, pivotY)
                    val s = scaleAnim.value.coerceAtLeast(0.01f)
                    scaleX = s
                    scaleY = s
                    alpha = alphaAnim.value
                    shadowElevation = 18.dp.toPx()
                }
                .clip(shape)
                .background(fallbackContainerColor)
                .border(
                    width = 1.dp,
                    color = Color.White.copy(alpha = if (isDark) 0.16f else 0.45f),
                    shape = shape,
                )
        }

        Column(
            modifier = Modifier
                .offset { IntOffset(localX, localY) }
                .onSizeChanged { menuSize = it }
                .width(IntrinsicSize.Max)
                .widthIn(min = 148.dp, max = 264.dp)
                .heightIn(max = 400.dp)
                .then(panelShapeModifier)
                .then(interactiveHighlight.gestureModifier)
                .verticalScroll(rememberScrollState())
                .padding(vertical = 8.dp, horizontal = 6.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            val defaultColor = if (isDark) Color(0xFFF3F3F7) else Color(0xFF141418)
            val summaryColor = defaultColor.copy(alpha = 0.62f)
            val dividerColor = defaultColor.copy(alpha = 0.10f)

            state.items.forEachIndexed { index, item ->
                if (item.showDividerBefore && index > 0) {
                    HorizontalDivider(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
                        color = dividerColor,
                    )
                }
                GlassPopupMenuRow(
                    item = item,
                    contentColor = when {
                        item.destructive -> colors.error
                        item.selected -> colors.primary
                        else -> defaultColor
                    },
                    summaryColor = summaryColor,
                    onClick = {
                        state.dismiss()
                        item.onClick()
                    },
                )
            }
        }
    }
}

@Composable
private fun GlassPopupMenuRow(
    item: GlassMenuItem,
    contentColor: Color,
    summaryColor: Color,
    onClick: () -> Unit,
) {
    val interactionSource = remember { MutableInteractionSource() }
    val resolvedTint = if (item.enabled) contentColor else contentColor.copy(alpha = 0.38f)

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedRectangle(14.dp))
            .clickable(
                enabled = item.enabled,
                interactionSource = interactionSource,
                indication = MiuixIndication(),
                onClick = onClick,
            )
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
