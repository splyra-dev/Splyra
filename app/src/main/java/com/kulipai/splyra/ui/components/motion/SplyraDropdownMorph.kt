// Adapted from mochi-compose (Copyright 2026, mochi-compose contributors, Apache-2.0)

package com.kulipai.splyra.ui.components.motion

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.runtime.Immutable
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sign
import kotlin.math.sin
import kotlin.math.sqrt

internal const val MorphOpenSeconds = 0.45f
internal const val MorphCloseSeconds = 0.36f

private const val PlatterInControl = 0.41f
private const val DropletShare = 0.25f
private const val CornersDelay = 0.07f
private const val CornersReachPerWidth = 0.48f
private const val OpenContentBlur = 4f
private const val OpenBlurBump = 1.9f
private const val MaxContentBlur = 8f
private const val ContentOut = 0.085f
private const val GlyphUnderAt = 0.25f
private const val GlyphIn = 0.34f

private const val BlendRampSeconds = 0.12f
private val GlyphCurve = CubicBezierEasing(0.25f, 0.1f, 0.25f, 1f)
private val EaseIn = CubicBezierEasing(0.42f, 0f, 1f, 1f)
private val EaseOut = CubicBezierEasing(0f, 0f, 0.58f, 1f)
private val EaseInOut = CubicBezierEasing(0.42f, 0f, 0.58f, 1f)

internal const val MorphBlendDp = 28f
private const val RimDepthDp = 8f

private fun springAnalytical(stiffness: Float, ratio: Float, t: Float): Float {
    if (t <= 0f) return 0f
    val w = sqrt(stiffness)
    val zw = ratio * w
    val wd = w * sqrt((1f - ratio * ratio).coerceAtLeast(1e-4f))
    return 1f - exp(-zw * t) * (cos(wd * t) + zw / wd * sin(wd * t))
}

private fun openSpring(t: Float) = springAnalytical(400f, 0.754f, t)
private fun cornersLeft(t: Float) = 1f - springAnalytical(324f, 0.75f, t)
private fun dropletSpring(t: Float) = springAnalytical(165f, 0.8f, t)

internal fun riseAndFall(t: Float, peak: Float, sharpness: Float): Float {
    if (t <= 0f) return 0f
    val x = t / peak.coerceAtLeast(1e-4f)
    return x.pow(sharpness) * exp(sharpness * (1f - x))
}

private fun beyondRound(anchor: Rect) = Size(
    max(0f, anchor.width - anchor.height),
    max(0f, anchor.height - anchor.width),
)

private fun rectAt(center: Offset, w: Float, h: Float) = Rect(
    center.x - w * 0.5f,
    center.y - h * 0.5f,
    center.x + w * 0.5f,
    center.y + h * 0.5f,
)

@Immutable
internal class SplyraMorphFrame(
    val platter: Rect,
    val radius: Float,
    val droplet: Rect,
    val dropletRadius: Float,
    val blend: Float,
    val settled: Float,
    val reveal: Float,
    val blur: Float,
    val contentScale: Float,
    val glyphAlpha: Float,
    val glyphBlur: Float,
    val absorbed: Float,
)

private class MorphOpening(
    val platter: Rect,
    val radius: Float,
    val droplet: Rect,
    val progress: Float,
)

private fun opening(t: Float, anchor: Rect, card: Rect, cardRadius: Float, density: Float): MorphOpening {
    val progress = openSpring(t)
    val cw = card.width.coerceAtLeast(1f)
    val scale = lerp(PlatterInControl * min(anchor.width, anchor.height) / cw, 1f, progress)
    val height = lerp(card.width, card.height, progress)
    val toCard = card.center.y - anchor.center.y
    val distance = abs(toCard) / density.coerceAtLeast(1e-3f)
    val dip = sign(toCard) * (min(1f, distance / 30f) * 23f + 0.124f * distance) * density * riseAndFall(t, 0.098f, 3.3f)
    val beyond = beyondRound(anchor)
    val left = (1f - progress).coerceIn(0f, 1f)
    val center = Offset(
        lerp(anchor.center.x, card.center.x, progress),
        lerp(anchor.center.y, card.center.y, progress) + dip,
    )
    val platter = rectAt(
        center,
        max(0f, card.width * scale + beyond.width * left),
        max(0f, height * scale + beyond.height * left),
    )
    val corners = cardRadius + card.width * CornersReachPerWidth * cornersLeft(max(0f, t - CornersDelay))
    val extent = lerp(1f, DropletShare, progress)
    val blendPx = MorphBlendDp * density
    val inset = max(anchor.width, anchor.height) * DropletShare * 0.5f + blendPx + RimDepthDp * density
    val sunk = Offset(
        lerp(anchor.center.x, card.center.x, DropletShare),
        lerp(anchor.center.y, card.center.y, DropletShare),
    )
    val target = if (card.width <= inset * 2f || card.height <= inset * 2f) {
        card.center
    } else {
        Offset(
            sunk.x.coerceIn(card.left + inset, card.right - inset),
            sunk.y.coerceIn(card.top + inset, card.bottom - inset),
        )
    }
    val droplet = rectAt(
        Offset(lerp(anchor.center.x, target.x, progress), lerp(anchor.center.y, target.y, progress)),
        anchor.width * extent,
        anchor.height * extent,
    )
    return MorphOpening(platter, max(0f, min(height * 0.5f, corners) * scale), droplet, progress)
}

private fun merged(platter: Rect, radius: Float, droplet: Rect, blend: Float): Boolean {
    val r = min(radius, min(platter.width, platter.height) * 0.5f)
    fun dist(p: Offset): Float {
        val qx = abs(p.x - platter.center.x) - (platter.width * 0.5f - r)
        val qy = abs(p.y - platter.center.y) - (platter.height * 0.5f - r)
        val ox = max(qx, 0f)
        val oy = max(qy, 0f)
        return sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0f) - r
    }
    val outermost = maxOf(
        dist(droplet.topLeft),
        dist(droplet.topRight),
        dist(droplet.bottomLeft),
        dist(droplet.bottomRight),
    )
    return -outermost - blend >= 0f
}

private fun insideGap(outer: Rect, outerR: Float, inner: Rect): Float {
    val r = min(outerR, min(outer.width, outer.height) * 0.5f)
    fun dist(p: Offset): Float {
        val qx = abs(p.x - outer.center.x) - (outer.width * 0.5f - r)
        val qy = abs(p.y - outer.center.y) - (outer.height * 0.5f - r)
        val ox = max(qx, 0f)
        val oy = max(qy, 0f)
        return sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0f) - r
    }
    return -maxOf(
        dist(inner.topLeft),
        dist(inner.topRight),
        dist(inner.bottomLeft),
        dist(inner.bottomRight),
    )
}

private fun containedBlend(blend: Float, platter: Rect, radius: Float, droplet: Rect): Float {
    if (blend <= 0f) return 0f
    val pill = min(droplet.width, droplet.height) * 0.5f
    val c = max(insideGap(droplet, pill, platter), insideGap(platter, radius, droplet))
    return min(blend, abs(c))
}

internal fun morphOpen(
    t: Float,
    anchor: Rect,
    card: Rect,
    cardRadius: Float,
    density: Float,
): SplyraMorphFrame {
    val o = opening(t, anchor, card, cardRadius, density)
    val settled = o.progress.coerceIn(0f, 1f)
    val blendPx = MorphBlendDp * density
    val ramp = EaseOut.transform((t / BlendRampSeconds).coerceIn(0f, 1f))
    val blend = if (merged(o.platter, o.radius, o.droplet, blendPx)) {
        0f
    } else {
        containedBlend(blendPx * ramp, o.platter, o.radius, o.droplet)
    }
    val under = min(1f, settled / GlyphUnderAt)
    val blur = sqrt(
        (OpenContentBlur * (1f - settled)).pow(2) +
            (OpenBlurBump * riseAndFall(t, 0.069f, 2.1f)).pow(2),
    )
    return SplyraMorphFrame(
        platter = o.platter,
        radius = o.radius,
        droplet = o.droplet,
        dropletRadius = min(o.droplet.width, o.droplet.height) * 0.5f,
        blend = blend,
        settled = settled,
        reveal = settled,
        blur = blur,
        contentScale = o.platter.width / card.width.coerceAtLeast(1f),
        glyphAlpha = 1f - under,
        glyphBlur = OpenContentBlur * under,
        absorbed = 0f,
    )
}

internal fun morphClose(
    t: Float,
    startT: Float?,
    anchor: Rect,
    card: Rect,
    cardRadius: Float,
    density: Float,
): SplyraMorphFrame {
    val o = startT?.let { opening(it, anchor, card, cardRadius, density) }
    val from = o?.platter ?: card
    val fromRadius = o?.radius ?: cardRadius
    val fromDroplet = o?.droplet ?: rectAt(
        Offset(lerp(anchor.center.x, from.center.x, DropletShare), lerp(anchor.center.y, from.center.y, DropletShare)),
        anchor.width * DropletShare,
        anchor.height * DropletShare,
    )
    val ringing = 1f - EaseIn.transform(((t / MorphCloseSeconds - 0.80f) / 0.20f).coerceIn(0f, 1f))
    val progress = 1f + (dropletSpring(t) - 1f) * ringing
    val toCard = from.center.y - anchor.center.y
    val away = sign(toCard)
    val dist = abs(toCard) / density.coerceAtLeast(1e-3f)
    val dip = min(0.21f * dist, 22f) * density * riseAndFall(t, 0.055f, 2.4f)
    val lift = min(0.25f * dist, 19f) * density * riseAndFall(t, 0.130f, 4.9f)
    val maxFrom = max(from.width, from.height).coerceAtLeast(1f)
    val scale = lerp(1f, PlatterInControl * min(anchor.width, anchor.height) / maxFrom, progress)
    val beyond = beyondRound(anchor)
    val pc = progress.coerceIn(0f, 1f)
    val platter = rectAt(
        Offset(
            lerp(from.center.x, anchor.center.x, progress),
            lerp(from.center.y, anchor.center.y, progress) + away * dip * ringing,
        ),
        max(0f, from.width * scale + beyond.width * pc),
        max(0f, lerp(from.height, from.width, progress) * scale + beyond.height * pc),
    )
    val radius = max(0f, lerp(fromRadius, from.width * 0.5f, progress) * scale)
    val droplet = rectAt(
        Offset(
            lerp(fromDroplet.center.x, anchor.center.x, progress),
            lerp(fromDroplet.center.y, anchor.center.y, progress) - away * lift * ringing,
        ),
        lerp(fromDroplet.width, anchor.width, progress),
        lerp(fromDroplet.height, anchor.height, progress),
    )
    val absorbed = EaseInOut.transform(((t / MorphCloseSeconds - 0.52f) / 0.38f).coerceIn(0f, 1f))
    val blend = containedBlend(
        MorphBlendDp * density * min(1f, t / 0.05f) * (1f - absorbed),
        platter,
        radius,
        droplet,
    )
    val out = EaseOut.transform((t / ContentOut).coerceIn(0f, 1f))
    val reveal = (o?.progress?.coerceIn(0f, 1f) ?: 1f) * (1f - out)
    return SplyraMorphFrame(
        platter = platter,
        radius = radius,
        droplet = droplet,
        dropletRadius = min(droplet.width, droplet.height) * 0.5f,
        blend = blend,
        settled = (1f - progress).coerceIn(0f, 1f),
        reveal = reveal,
        blur = MaxContentBlur * (1f - reveal),
        contentScale = min(platter.width / card.width.coerceAtLeast(1f), platter.height / card.height.coerceAtLeast(1f)),
        glyphAlpha = lerp(0.2f, 1f, GlyphCurve.transform((t / GlyphIn).coerceIn(0f, 1f))),
        glyphBlur = 0f,
        absorbed = absorbed,
    )
}

internal fun morphReopenProgress(closeFrom: Float, value: Float): Float {
    val t = (1f - value / closeFrom.coerceAtLeast(1e-3f)).coerceIn(0f, 1f) * MorphCloseSeconds
    val ringing = 1f - EaseIn.transform(((t / MorphCloseSeconds - 0.80f) / 0.20f).coerceIn(0f, 1f))
    val closing = 1f + (dropletSpring(t) - 1f) * ringing
    val opened = if (closeFrom >= 1f) 1f else openSpring(closeFrom * MorphOpenSeconds).coerceIn(0f, 1f)
    val settled = (1f - closing).coerceIn(0f, 1f) * opened
    var lo = 0f
    var hi = 0.2f
    if (openSpring(hi) < settled) return hi / MorphOpenSeconds
    repeat(20) {
        val mid = (lo + hi) * 0.5f
        if (openSpring(mid) < settled) lo = mid else hi = mid
    }
    return (hi / MorphOpenSeconds).coerceIn(0f, 1f)
}
