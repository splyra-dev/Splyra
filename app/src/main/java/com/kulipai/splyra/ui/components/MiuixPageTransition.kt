package com.kulipai.splyra.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp
import androidx.compose.ui.util.fastRoundToInt
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.sin
import kotlin.math.sqrt

const val MIUIX_PAGE_TRANSITION_MS: Int = 450

/**
 * Step response of an underdamped spring (`response = 0.8`, `damping = 0.95`), matching
 * Miuix `NavProgrammaticEasing` (`NavTransitions.MiuixDefault`).
 */
@Immutable
private class MiuixSpringStepEasing(
    response: Float = 0.8f,
    damping: Float = 0.95f,
) : Easing {
    private val r: Float
    private val w: Float
    private val c2: Float

    init {
        val omega = 2.0 * PI / response
        val k = omega * omega
        val c = damping * 4.0 * PI / response
        w = (sqrt(4.0 * k - c * c) / 2.0).toFloat()
        r = (-c / 2.0).toFloat()
        c2 = r / w
    }

    override fun transform(fraction: Float): Float {
        val t = fraction.toDouble()
        val decay = exp(r * t)
        return (decay * (-cos(w * t) + c2 * sin(w * t)) + 1.0).toFloat()
    }
}

val MiuixNavEasing: Easing = MiuixSpringStepEasing()

@Composable
fun <T : Any> MiuixOverlaySlideContainer(
    activeOverlay: T?,
    modifier: Modifier = Modifier,
    backgroundContent: @Composable () -> Unit,
    overlayContent: @Composable (T) -> Unit,
) {
    var renderedOverlay by remember { mutableStateOf(activeOverlay) }
    val progress = remember { Animatable(if (activeOverlay != null) 1f else 0f) }

    if (activeOverlay != null) {
        renderedOverlay = activeOverlay
    }

    LaunchedEffect(activeOverlay) {
        if (activeOverlay != null) {
            progress.animateTo(
                targetValue = 1f,
                animationSpec = tween(
                    durationMillis = MIUIX_PAGE_TRANSITION_MS,
                    easing = MiuixNavEasing,
                ),
            )
        } else {
            progress.animateTo(
                targetValue = 0f,
                animationSpec = tween(
                    durationMillis = MIUIX_PAGE_TRANSITION_MS,
                    easing = MiuixNavEasing,
                ),
            )
            renderedOverlay = null
        }
    }

    Box(modifier = modifier.fillMaxSize()) {
        // Layer 1: Underlying main pager shell with MIUI 0.25x parallax & dim falloff
        Box(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer {
                    val p = progress.value.coerceIn(0f, 1f)
                    if (p > 0.001f) {
                        translationX = (-p * size.width * 0.25f).fastRoundToInt().toFloat()
                        alpha = 1f - 0.1f * p
                    }
                },
        ) {
            backgroundContent()
        }

        val currentProgress = progress.value
        if (currentProgress > 0.001f) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.18f * currentProgress.coerceIn(0f, 1f)))
                    .pointerInput(Unit) {
                        awaitPointerEventScope {
                            while (true) {
                                awaitPointerEvent(PointerEventPass.Initial).changes.forEach { it.consume() }
                            }
                        }
                    },
            )
        }

        // Layer 2: Secondary screen sliding in from the trailing (right) edge
        val overlay = renderedOverlay
        if (overlay != null) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        val p = progress.value.coerceIn(0f, 1f)
                        translationX = ((1f - p) * size.width).fastRoundToInt().toFloat()
                        shadowElevation = if (p in 0.001f..0.999f) 18.dp.toPx() else 0f
                    },
            ) {
                overlayContent(overlay)
            }
        }
    }
}
