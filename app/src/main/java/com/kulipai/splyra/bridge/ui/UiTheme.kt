package com.kulipai.splyra.bridge.ui

import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.util.TypedValue
import kotlin.math.roundToInt

/**
 * 悬浮窗主题配色体系（纯原生 GradientDrawable，无第三方主题依赖，适配任意宿主 App）
 */
internal data class UiTheme(
    val name: String,
    val panelBg: Int,
    val headerBg: Int,
    val cardBg: Int,
    val textPrimary: Int,
    val textSecondary: Int,
    val accent: Int,
    val accentSoft: Int,
    val switchOffTrack: Int,
    val divider: Int,
    val inputBg: Int,
    val border: Int,
    val ballBg: Int,
    val ballText: Int,
    val radiusDp: Float = 16f,
) {
    companion object {
        fun preset(name: String?): UiTheme {
            return when (name?.lowercase()) {
                "light" -> UiTheme(
                    name = "light",
                    panelBg = 0xF2F8FAFC.toInt(),
                    headerBg = 0xFFE2E8F0.toInt(),
                    cardBg = 0xFFFFFFFF.toInt(),
                    textPrimary = 0xFF0F172A.toInt(),
                    textSecondary = 0xFF475569.toInt(),
                    accent = 0xFF2563EB.toInt(),
                    accentSoft = 0x262563EB,
                    switchOffTrack = 0xFFCBD5E1.toInt(),
                    divider = 0xFFE2E8F0.toInt(),
                    inputBg = 0xFFF1F5F9.toInt(),
                    border = 0xFFCBD5E1.toInt(),
                    ballBg = 0xFF2563EB.toInt(),
                    ballText = 0xFFFFFFFF.toInt(),
                )
                "glass" -> UiTheme(
                    name = "glass",
                    panelBg = 0xCC131726.toInt(),
                    headerBg = 0xE01B2138.toInt(),
                    cardBg = 0x4D2A3352.toInt(),
                    textPrimary = 0xFFF8FAFC.toInt(),
                    textSecondary = 0xFFB8C4E0.toInt(),
                    accent = 0xFF8B5CF6.toInt(),
                    accentSoft = 0x3D8B5CF6,
                    switchOffTrack = 0xFF3A4466.toInt(),
                    divider = 0x33FFFFFF,
                    inputBg = 0x55101422,
                    border = 0x44A78BFA,
                    ballBg = 0xE67C3AED.toInt(),
                    ballText = 0xFFFFFFFF.toInt(),
                )
                "cyber" -> UiTheme(
                    name = "cyber",
                    panelBg = 0xEB0B0F1A.toInt(),
                    headerBg = 0xF5111829.toInt(),
                    cardBg = 0xCC141E33.toInt(),
                    textPrimary = 0xFFE2F8FF.toInt(),
                    textSecondary = 0xFF7DD3FC.toInt(),
                    accent = 0xFF06B6D4.toInt(),
                    accentSoft = 0x3306B6D4,
                    switchOffTrack = 0xFF27364F.toInt(),
                    divider = 0x3306B6D4,
                    inputBg = 0xFF080D18.toInt(),
                    border = 0x8006B6D4.toInt(),
                    ballBg = 0xE60891B2.toInt(),
                    ballText = 0xFFFFFFFF.toInt(),
                )
                else -> UiTheme( // default: "dark"
                    name = "dark",
                    panelBg = 0xEB181825.toInt(),
                    headerBg = 0xF51E1E2E.toInt(),
                    cardBg = 0xCC26263A.toInt(),
                    textPrimary = 0xFFCDD6F4.toInt(),
                    textSecondary = 0xFFA6ADC8.toInt(),
                    accent = 0xFF7C3AED.toInt(),
                    accentSoft = 0x337C3AED,
                    switchOffTrack = 0xFF45475A.toInt(),
                    divider = 0xFF313244.toInt(),
                    inputBg = 0xFF11111B.toInt(),
                    border = 0xFF45475A.toInt(),
                    ballBg = 0xF07C3AED.toInt(),
                    ballText = 0xFFFFFFFF.toInt(),
                )
            }
        }
    }

    fun withOverrides(accentHex: String?, bgHex: String?, radiusDp: Float?): UiTheme {
        val newAccent = parseColorOrNull(accentHex) ?: accent
        val newSoft = (newAccent and 0x00FFFFFF) or 0x33000000
        val newBg = parseColorOrNull(bgHex) ?: panelBg
        return copy(
            panelBg = newBg,
            accent = newAccent,
            accentSoft = newSoft,
            ballBg = if (accentHex != null) ((newAccent and 0x00FFFFFF) or 0xF0000000.toInt()) else ballBg,
            radiusDp = radiusDp ?: this.radiusDp,
        )
    }
}

internal fun dp(ctx: Context, v: Float): Int {
    return TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        v,
        ctx.resources.displayMetrics,
    ).roundToInt()
}

internal fun parseColorOrNull(hex: String?): Int? {
    if (hex.isNullOrBlank()) return null
    return try {
        Color.parseColor(hex.trim())
    } catch (_: Throwable) {
        null
    }
}

internal fun roundedDrawable(
    ctx: Context,
    fillColor: Int,
    radiusDp: Float,
    strokeWidthDp: Float = 0f,
    strokeColor: Int = Color.TRANSPARENT,
): GradientDrawable {
    return GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        setColor(fillColor)
        cornerRadius = dp(ctx, radiusDp).toFloat()
        if (strokeWidthDp > 0f && strokeColor != Color.TRANSPARENT) {
            setStroke(dp(ctx, strokeWidthDp).coerceAtLeast(1), strokeColor)
        }
    }
}

internal fun topRoundedDrawable(
    ctx: Context,
    fillColor: Int,
    radiusDp: Float,
): GradientDrawable {
    val r = dp(ctx, radiusDp).toFloat()
    return GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        setColor(fillColor)
        cornerRadii = floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f)
    }
}
