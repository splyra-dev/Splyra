package com.kulipai.splyra.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.addOutline
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * 3D tactile tilt & specular gloss modifier inspired by KernelSU Manager's status card.
 *
 * Uses [PointerEventPass.Initial] without consuming events so parent scrolling (`LazyColumn`)
 * and `Card.onClick` continue functioning cleanly. Holding for ~260ms engages deeper 3D
 * long-press elevation with subtle haptic feedback and continuous finger-tracked tilt.
 */
fun Modifier.splyraCard3DTilt(
    maxTiltDeg: Float = 8.5f,
    pressScale: Float = 0.975f,
    cornerRadius: Dp = 20.dp,
    enableHapticOnLongPress: Boolean = true,
): Modifier = composed {
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current
    val viewConfig = LocalViewConfiguration.current

    val rotXAnim = remember { Animatable(0f) }
    val rotYAnim = remember { Animatable(0f) }
    val scaleAnim = remember { Animatable(1f) }
    val glossAnim = remember { Animatable(0f) }

    var touchPos by remember { mutableStateOf(Offset.Zero) }
    var lastTapDownPos by remember { mutableStateOf(Offset.Zero) }
    var isLongPressActive by remember { mutableStateOf(false) }
    var depthBoost by remember { mutableFloatStateOf(1f) }

    val tiltSpec = spring<Float>(
        dampingRatio = 0.58f,
        stiffness = 360f,
    )
    val scaleSpec = spring<Float>(
        dampingRatio = Spring.DampingRatioMediumBouncy,
        stiffness = 420f,
    )
    val cameraDist = 12f * density.density
    val cardShape = remember(cornerRadius) { RoundedCornerShape(cornerRadius) }

    fun applyTargetTilt(pos: Offset, width: Float, height: Float, boost: Float, scale: Float, gloss: Float) {
        if (width <= 1f || height <= 1f) return
        val nx = ((pos.x / width) * 2f - 1f).coerceIn(-1f, 1f)
        val ny = ((pos.y / height) * 2f - 1f).coerceIn(-1f, 1f)
        val targetRotX = -ny * maxTiltDeg * boost
        val targetRotY = nx * maxTiltDeg * boost
        touchPos = pos
        scope.launch {
            launch { rotXAnim.animateTo(targetRotX, tiltSpec) }
            launch { rotYAnim.animateTo(targetRotY, tiltSpec) }
            launch { scaleAnim.animateTo(scale, scaleSpec) }
            launch { glossAnim.animateTo(gloss, scaleSpec) }
        }
    }

    fun resetTilt() {
        isLongPressActive = false
        depthBoost = 1f
        scope.launch {
            launch { rotXAnim.animateTo(0f, tiltSpec) }
            launch { rotYAnim.animateTo(0f, tiltSpec) }
            launch { scaleAnim.animateTo(1f, scaleSpec) }
            launch { glossAnim.animateTo(0f, scaleSpec) }
        }
    }

    this
        .pointerInput(maxTiltDeg, pressScale, enableHapticOnLongPress) {
            val touchSlop = viewConfig.touchSlop
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                val width = size.width.toFloat()
                val height = size.height.toFloat()
                lastTapDownPos = down.position
                isLongPressActive = false
                depthBoost = 1f

                applyTargetTilt(
                    pos = down.position,
                    width = width,
                    height = height,
                    boost = 1f,
                    scale = pressScale,
                    gloss = 0.72f,
                )

                var currentPos = down.position
                var cancelledForScroll = false
                val holdJob: Job = scope.launch {
                    delay(250L)
                    if (!cancelledForScroll) {
                        isLongPressActive = true
                        depthBoost = 1.24f
                        if (enableHapticOnLongPress) {
                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        }
                        applyTargetTilt(
                            pos = currentPos,
                            width = width,
                            height = height,
                            boost = depthBoost,
                            scale = (pressScale - 0.012f).coerceAtLeast(0.93f),
                            gloss = 1f,
                        )
                    }
                }

                while (true) {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    val change = event.changes.firstOrNull { it.id == down.id }
                    if (change == null || !change.pressed || change.changedToUpIgnoreConsumed()) {
                        break
                    }
                    currentPos = change.position
                    val distanceFromStart = (currentPos - lastTapDownPos).getDistance()
                    if (!isLongPressActive && distanceFromStart > touchSlop) {
                        cancelledForScroll = true
                        holdJob.cancel()
                        resetTilt()
                        break
                    }
                    if (isLongPressActive) {
                        applyTargetTilt(
                            pos = currentPos,
                            width = width,
                            height = height,
                            boost = depthBoost,
                            scale = (pressScale - 0.012f).coerceAtLeast(0.93f),
                            gloss = 1f,
                        )
                    }
                }

                holdJob.cancel()
                resetTilt()
            }
        }
        .graphicsLayer {
            rotationX = rotXAnim.value
            rotationY = rotYAnim.value
            scaleX = scaleAnim.value
            scaleY = scaleAnim.value
            cameraDistance = cameraDist
        }
        .drawWithContent {
            drawContent()
            val gloss = glossAnim.value
            if (gloss > 0.01f && size.minDimension > 1f) {
                val radius = size.maxDimension * 0.85f
                val outline = cardShape.createOutline(size, layoutDirection, this)
                val clip = Path().apply { addOutline(outline) }
                clipPath(clip) {
                    drawRect(
                        brush = Brush.radialGradient(
                            colors = listOf(
                                Color.White.copy(alpha = 0.16f * gloss),
                                Color.White.copy(alpha = 0.05f * gloss),
                                Color.Transparent,
                            ),
                            center = touchPos,
                            radius = radius.coerceAtLeast(1f),
                        ),
                        blendMode = BlendMode.Plus,
                    )
                }
            }
        }
}
