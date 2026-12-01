// Grouped flex gesture integration adapted from mochi-compose
// (Copyright 2026, mochi-compose contributors, Apache-2.0)

package com.kulipai.splyra.ui.components.liquid

import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.isSpecified
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.util.fastCoerceAtMost
import androidx.compose.ui.util.lerp
import com.kulipai.splyra.ui.components.GlassMenuState
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
import com.kyant.backdrop.highlight.Highlight
import com.kyant.backdrop.isRuntimeShaderSupported
import com.kyant.shapes.Capsule
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.tanh

private fun GraphicsLayerScope.applyLiquidElasticDeform(
    interactiveHighlight: InteractiveHighlight,
    maxScaleDeltaPx: Float,
    pressBonusScalePx: Float,
) {
    val width = size.width.coerceAtLeast(1f)
    val height = size.height.coerceAtLeast(1f)
    val minDim = size.minDimension.coerceAtLeast(1f)
    val maxDim = size.maxDimension.coerceAtLeast(1f)

    val progress = interactiveHighlight.pressProgress
    val baseScale = lerp(1f, 1f + pressBonusScalePx / height, progress)

    val initialDerivative = 0.055f
    val offset = interactiveHighlight.offset
    translationX = minDim * tanh(initialDerivative * offset.x / minDim)
    translationY = minDim * tanh(initialDerivative * offset.y / minDim)

    val maxDragScale = maxScaleDeltaPx / height
    val offsetAngle = atan2(offset.y, offset.x)
    scaleX =
        baseScale +
            maxDragScale * abs(cos(offsetAngle) * offset.x / maxDim) *
            (width / height).fastCoerceAtMost(1f)
    scaleY =
        baseScale +
            maxDragScale * abs(sin(offsetAngle) * offset.y / maxDim) *
            (height / width).fastCoerceAtMost(1f)
}

@Composable
fun LiquidButton(
    onClick: () -> Unit,
    backdrop: Backdrop?,
    modifier: Modifier = Modifier,
    isInteractive: Boolean = true,
    tint: Color = Color.Unspecified,
    surfaceColor: Color = Color.Unspecified,
    content: @Composable RowScope.() -> Unit,
) {
    val animationScope = rememberCoroutineScope()
    val isDark = LocalSplyraDarkTheme.current
    val interactiveHighlight = remember(animationScope) {
        InteractiveHighlight(animationScope = animationScope)
    }

    val useLiquidShader = isRuntimeShaderSupported() && backdrop != null
    val fallbackFill = when {
        tint.isSpecified -> tint.copy(alpha = 0.88f)
        surfaceColor.isSpecified -> surfaceColor
        isDark -> Color.White.copy(alpha = 0.14f)
        else -> Color.Black.copy(alpha = 0.08f)
    }
    val defaultSurfaceTint = if (surfaceColor.isSpecified) {
        surfaceColor
    } else if (isDark) {
        Color.White.copy(alpha = 0.08f)
    } else {
        Color.White.copy(alpha = 0.28f)
    }

    val shapeModifier = if (useLiquidShader && backdrop != null) {
        Modifier.drawBackdrop(
            backdrop = backdrop,
            shape = { Capsule() },
            effects = {
                vibrancy()
                blur(2f.dp.toPx())
                lens(12f.dp.toPx(), 24f.dp.toPx())
            },
            highlight = { Highlight.Default },
            layerBlock = if (isInteractive) {
                {
                    applyLiquidElasticDeform(
                        interactiveHighlight = interactiveHighlight,
                        maxScaleDeltaPx = 4f.dp.toPx(),
                        pressBonusScalePx = 4f.dp.toPx(),
                    )
                }
            } else {
                null
            },
            onDrawSurface = {
                if (tint.isSpecified) {
                    drawRect(tint, blendMode = BlendMode.Hue)
                    drawRect(tint.copy(alpha = 0.72f))
                } else {
                    drawRect(defaultSurfaceTint)
                }
            },
        )
    } else {
        Modifier
            .graphicsLayer {
                if (isInteractive) {
                    applyLiquidElasticDeform(
                        interactiveHighlight = interactiveHighlight,
                        maxScaleDeltaPx = 4f.dp.toPx(),
                        pressBonusScalePx = 4f.dp.toPx(),
                    )
                }
            }
            .clip(Capsule())
            .background(fallbackFill)
            .border(0.75.dp, Color.White.copy(alpha = if (isDark) 0.18f else 0.35f), Capsule())
    }

    Row(
        modifier = modifier
            .then(shapeModifier)
            .clickable(
                interactionSource = null,
                indication = if (isInteractive) null else LocalIndication.current,
                role = Role.Button,
                onClick = onClick,
            )
            .then(
                if (isInteractive) {
                    Modifier
                        .then(interactiveHighlight.modifier)
                        .then(interactiveHighlight.gestureModifier)
                } else {
                    Modifier
                },
            )
            .height(48.dp)
            .padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

@Composable
fun LiquidIconButton(
    onClick: () -> Unit,
    backdrop: Backdrop?,
    modifier: Modifier = Modifier,
    size: Dp = 40.dp,
    enabled: Boolean = true,
    isInteractive: Boolean = true,
    showBorder: Boolean = true,
    surfaceColor: Color = Color.Unspecified,
    hidden: Boolean = false,
    visibleAlpha: Float = 1f,
    pressSlideMenuState: GlassMenuState? = null,
    onPressOpenMenu: (() -> Unit)? = null,
    content: @Composable BoxScope.() -> Unit,
) {
    val effectiveAlpha = if (hidden) 0f else visibleAlpha.coerceIn(0f, 1f)
    val group = LocalLiquidButtonGroup.current
    if (group != null) {
        GroupedLiquidIconButton(
            group = group,
            onClick = onClick,
            modifier = modifier,
            size = size,
            enabled = enabled,
            isInteractive = isInteractive,
            showBorder = showBorder,
            surfaceColor = surfaceColor,
            visibleAlpha = effectiveAlpha,
            pressSlideMenuState = pressSlideMenuState,
            onPressOpenMenu = onPressOpenMenu,
            content = content,
        )
        return
    }

    val animationScope = rememberCoroutineScope()
    val isDark = LocalSplyraDarkTheme.current
    val interactiveHighlight = remember(animationScope) {
        InteractiveHighlight(animationScope = animationScope)
    }
    val viewConfig = LocalViewConfiguration.current
    val currentOnClick by rememberUpdatedState(onClick)
    val currentMenuState by rememberUpdatedState(pressSlideMenuState)
    val currentOnPressOpenMenu by rememberUpdatedState(onPressOpenMenu)
    val currentEffectiveAlpha by rememberUpdatedState(effectiveAlpha)
    var buttonCoords by remember { mutableStateOf<LayoutCoordinates?>(null) }

    val pressSlideEnabled = pressSlideMenuState != null && onPressOpenMenu != null
    val activeGesture = enabled && isInteractive
    val useLiquidShader = isRuntimeShaderSupported() && backdrop != null
    val resolvedSurface = when {
        surfaceColor.isSpecified -> surfaceColor
        isDark -> Color.White.copy(alpha = 0.12f)
        else -> Color.White.copy(alpha = 0.42f)
    }
    val fallbackFill = when {
        surfaceColor.isSpecified -> surfaceColor
        isDark -> Color.White.copy(alpha = 0.14f)
        else -> Color.Black.copy(alpha = 0.08f)
    }

    val shapeModifier = if (useLiquidShader && backdrop != null) {
        Modifier.drawBackdrop(
            backdrop = backdrop,
            shape = { Capsule() },
            effects = {
                vibrancy()
                blur(3f.dp.toPx())
                lens(10f.dp.toPx(), 18f.dp.toPx(), chromaticAberration = true)
            },
            highlight = {
                Highlight.Default.copy(alpha = 0.45f + 0.55f * interactiveHighlight.pressProgress)
            },
            layerBlock = if (activeGesture) {
                {
                    applyLiquidElasticDeform(
                        interactiveHighlight = interactiveHighlight,
                        maxScaleDeltaPx = 4.5f.dp.toPx(),
                        pressBonusScalePx = 5f.dp.toPx(),
                    )
                }
            } else {
                null
            },
            onDrawSurface = {
                drawRect(resolvedSurface)
            },
        )
    } else {
        Modifier
            .graphicsLayer {
                if (activeGesture) {
                    applyLiquidElasticDeform(
                        interactiveHighlight = interactiveHighlight,
                        maxScaleDeltaPx = 4.5f.dp.toPx(),
                        pressBonusScalePx = 5f.dp.toPx(),
                    )
                }
            }
            .clip(Capsule())
            .background(fallbackFill)
            .let { base ->
                if (showBorder) {
                    base.border(0.75.dp, Color.White.copy(alpha = if (isDark) 0.18f else 0.40f), Capsule())
                } else {
                    base
                }
            }
    }

    val inputModifier = if (pressSlideEnabled) {
        Modifier
            .semantics {
                role = Role.Button
                if (!enabled) disabled()
                onClick {
                    if (enabled) {
                        currentOnPressOpenMenu?.invoke() ?: currentOnClick()
                        true
                    } else {
                        false
                    }
                }
            }
            .pointerInput(enabled, pressSlideEnabled) {
                if (!enabled) return@pointerInput
                val touchSlop = viewConfig.touchSlop
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Main)
                    val menuState = currentMenuState ?: return@awaitEachGesture
                    val openMenu = currentOnPressOpenMenu ?: return@awaitEachGesture
                    val wasOpenBeforeDown = menuState.visible
                    if (!wasOpenBeforeDown) {
                        openMenu()
                    }
                    val downWin = buttonCoords?.localToWindow(down.position) ?: down.position
                    menuState.updateExternalDrag(downWin)
                    down.consume()
                    var moved = false
                    var finished = false
                    try {
                        while (true) {
                            val event = awaitPointerEvent(PointerEventPass.Main)
                            val c = event.changes.firstOrNull { it.id == down.id } ?: break
                            if ((c.position - down.position).getDistance() > touchSlop) {
                                moved = true
                            }
                            val winPos = buttonCoords?.localToWindow(c.position) ?: c.position
                            menuState.updateExternalDrag(winPos)
                            c.consume()
                            if (!c.pressed) {
                                finished = true
                                menuState.finishExternalDrag(
                                    moved = moved,
                                    wasOpenBeforeDown = wasOpenBeforeDown,
                                )
                                break
                            }
                        }
                    } finally {
                        if (!finished) {
                            menuState.updateExternalDrag(null)
                        }
                    }
                }
            }
    } else {
        Modifier
            .clickable(
                enabled = enabled && effectiveAlpha > 0.01f,
                interactionSource = null,
                indication = if (activeGesture) null else LocalIndication.current,
                role = Role.Button,
                onClick = onClick,
            )
            .then(
                if (activeGesture && effectiveAlpha > 0.01f) {
                    Modifier
                        .then(interactiveHighlight.modifier)
                        .then(interactiveHighlight.gestureModifier)
                } else {
                    Modifier
                },
            )
    }

    Box(
        modifier = modifier
            .size(size)
            .onGloballyPositioned { buttonCoords = it }
            .graphicsLayer {
                alpha = (if (enabled) 1f else 0.38f) * currentEffectiveAlpha
            }
            .then(shapeModifier)
            .then(inputModifier),
        contentAlignment = Alignment.Center,
        content = content,
    )
}

@Composable
private fun GroupedLiquidIconButton(
    group: LiquidButtonGroupState,
    onClick: () -> Unit,
    modifier: Modifier,
    size: Dp,
    enabled: Boolean,
    isInteractive: Boolean,
    showBorder: Boolean,
    surfaceColor: Color,
    visibleAlpha: Float,
    pressSlideMenuState: GlassMenuState?,
    onPressOpenMenu: (() -> Unit)?,
    content: @Composable BoxScope.() -> Unit,
) {
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    val viewConfig = LocalViewConfiguration.current
    val currentOnClick by rememberUpdatedState(onClick)
    val currentMenuState by rememberUpdatedState(pressSlideMenuState)
    val currentOnPressOpenMenu by rememberUpdatedState(onPressOpenMenu)
    val slot = remember { LiquidButtonSlot() }

    slot.enabled = enabled
    slot.visibleAlpha = visibleAlpha.coerceIn(0f, 1f)
    slot.surfaceColor = surfaceColor
    slot.showBorder = showBorder
    slot.unitPx = density.density

    DisposableEffect(group, slot) {
        group.slots += slot
        onDispose { group.slots -= slot }
    }

    val pressSlideEnabled = pressSlideMenuState != null && onPressOpenMenu != null
    val activeGesture = enabled && isInteractive
    Box(
        modifier = modifier
            .size(size)
            .semantics {
                role = Role.Button
                if (!enabled || (visibleAlpha < 0.01f && !pressSlideEnabled)) disabled()
                onClick {
                    if (enabled && (visibleAlpha >= 0.01f || pressSlideEnabled)) {
                        if (pressSlideEnabled) {
                            currentOnPressOpenMenu?.invoke()
                        } else {
                            currentOnClick()
                        }
                        true
                    } else {
                        false
                    }
                }
            }
            .onPlaced { slot.coords = it }
            .pointerInput(activeGesture, pressSlideEnabled, slot) {
                if (!activeGesture) return@pointerInput
                val cancelSlop = 48.dp.toPx()
                val touchSlop = viewConfig.touchSlop
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Main)
                    val menuState = if (pressSlideEnabled) currentMenuState else null
                    val openMenu = if (pressSlideEnabled) currentOnPressOpenMenu else null
                    val isPressSlide = menuState != null && openMenu != null
                    if (!isPressSlide && slot.visibleAlpha < 0.01f) return@awaitEachGesture

                    val wasOpenBeforeDown = menuState?.visible == true
                    if (isPressSlide && !wasOpenBeforeDown) {
                        openMenu()
                    }
                    if (isPressSlide) {
                        val downWin = slot.coords?.localToWindow(down.position) ?: down.position
                        menuState.updateExternalDrag(downWin)
                    }

                    down.consume()
                    slot.down = down.position
                    slot.finger = down.position
                    slot.held = true
                    slot.startFlex(scope)
                    var moved = false
                    var clicked = false
                    var finishedSlide = false
                    try {
                        while (true) {
                            val e = awaitPointerEvent(PointerEventPass.Main)
                            val c = e.changes.firstOrNull { it.id == down.id } ?: break
                            slot.finger = c.position
                            if (isPressSlide) {
                                if ((c.position - down.position).getDistance() > touchSlop) {
                                    moved = true
                                }
                                val winPos = slot.coords?.localToWindow(c.position) ?: c.position
                                menuState.updateExternalDrag(winPos)
                            }
                            if (!c.pressed) {
                                if (isPressSlide) {
                                    finishedSlide = true
                                    menuState.finishExternalDrag(
                                        moved = moved,
                                        wasOpenBeforeDown = wasOpenBeforeDown,
                                    )
                                } else {
                                    val p = c.position
                                    clicked = p.x > -cancelSlop &&
                                        p.y > -cancelSlop &&
                                        p.x < this.size.width + cancelSlop &&
                                        p.y < this.size.height + cancelSlop
                                }
                                c.consume()
                                break
                            }
                            c.consume()
                        }
                    } finally {
                        slot.held = false
                        if (isPressSlide && !finishedSlide) {
                            menuState.updateExternalDrag(null)
                        }
                    }
                    if (clicked) currentOnClick()
                }
            }
            .graphicsLayer {
                scaleX = slot.flexX
                scaleY = slot.flexY
                translationX = slot.shift.x + slot.attractOffset.x
                translationY = slot.shift.y + slot.attractOffset.y
                alpha = (if (enabled) 1f else 0.38f) * slot.visibleAlpha
            },
        contentAlignment = Alignment.Center,
        content = content,
    )
}
