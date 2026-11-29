package com.kulipai.splyra.ui.components.liquid

import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.isSpecified
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.util.fastCoerceAtMost
import androidx.compose.ui.util.lerp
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
    content: @Composable BoxScope.() -> Unit,
) {
    val animationScope = rememberCoroutineScope()
    val isDark = LocalSplyraDarkTheme.current
    val interactiveHighlight = remember(animationScope) {
        InteractiveHighlight(animationScope = animationScope)
    }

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

    Box(
        modifier = modifier
            .size(size)
            .alpha(if (enabled) 1f else 0.38f)
            .then(shapeModifier)
            .clickable(
                enabled = enabled,
                interactionSource = null,
                indication = if (activeGesture) null else LocalIndication.current,
                role = Role.Button,
                onClick = onClick,
            )
            .then(
                if (activeGesture) {
                    Modifier
                        .then(interactiveHighlight.modifier)
                        .then(interactiveHighlight.gestureModifier)
                } else {
                    Modifier
                },
            ),
        contentAlignment = Alignment.Center,
        content = content,
    )
}
