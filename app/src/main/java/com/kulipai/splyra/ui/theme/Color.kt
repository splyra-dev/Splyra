package com.kulipai.splyra.ui.theme

import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color

// Brand palette extracted from ic_launcher_foreground (#D99ECA) and ic_launcher_background (#190A17)
val SplyraLogoPink = Color(0xFFD99ECA)
val SplyraLogoPlum = Color(0xFF190A17)

val SplyraPinkLightColorScheme = lightColorScheme(
    primary = Color(0xFF8B4A7E),
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFFFFD7F2),
    onPrimaryContainer = Color(0xFF390733),
    secondary = Color(0xFF6F5768),
    onSecondary = Color(0xFFFFFFFF),
    secondaryContainer = Color(0xFFF9D9EE),
    onSecondaryContainer = Color(0xFF271524),
    tertiary = Color(0xFF815342),
    onTertiary = Color(0xFFFFFFFF),
    tertiaryContainer = Color(0xFFFFDBCE),
    onTertiaryContainer = Color(0xFF321206),
    background = Color(0xFFFFF8FA),
    onBackground = Color(0xFF201A1E),
    surface = Color(0xFFFFF8FA),
    onSurface = Color(0xFF201A1E),
    surfaceVariant = Color(0xFFEEDEE7),
    onSurfaceVariant = Color(0xFF4E444B),
    outline = Color(0xFF80747B),
    outlineVariant = Color(0xFFD1C2CB),
)

val SplyraPinkDarkColorScheme = darkColorScheme(
    primary = SplyraLogoPink,
    onPrimary = Color(0xFF45193E),
    primaryContainer = Color(0xFF5F3058),
    onPrimaryContainer = Color(0xFFFFD7F2),
    secondary = Color(0xFFDDBED2),
    onSecondary = Color(0xFF3F293A),
    secondaryContainer = Color(0xFF563F50),
    onSecondaryContainer = Color(0xFFF9D9EE),
    tertiary = Color(0xFFF5B8A3),
    onTertiary = Color(0xFF4C2618),
    tertiaryContainer = Color(0xFF663B2C),
    onTertiaryContainer = Color(0xFFFFDBCE),
    background = Color(0xFF140D13),
    onBackground = Color(0xFFECE0E6),
    surface = Color(0xFF140D13),
    onSurface = Color(0xFFECE0E6),
    surfaceVariant = Color(0xFF4E444B),
    onSurfaceVariant = Color(0xFFD1C2CB),
    outline = Color(0xFF9A8D95),
    outlineVariant = Color(0xFF4E444B),
)
