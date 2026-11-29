package com.kulipai.splyra.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.platform.LocalContext
import top.yukonga.miuix.kmp.theme.ColorSchemeMode
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.theme.ThemeController
import top.yukonga.miuix.kmp.theme.ThemePaletteStyle

enum class SplyraUiStyle {
    FUSION,
    MIUIX,
    MATERIAL3,
}

val LocalSplyraUiStyle = staticCompositionLocalOf { SplyraUiStyle.FUSION }
val LocalSplyraDarkTheme = staticCompositionLocalOf { false }
val LocalSplyraDynamicColorActive = staticCompositionLocalOf { false }

@Composable
fun SplyraTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    dynamicColor: Boolean = true,
    uiStyle: SplyraUiStyle = SplyraUiStyle.FUSION,
    content: @Composable () -> Unit,
) {
    val useDynamic = dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
    val context = LocalContext.current

    val materialColorScheme = if (useDynamic) {
        if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
    } else {
        if (darkTheme) SplyraPinkDarkColorScheme else SplyraPinkLightColorScheme
    }

    val miuixController = remember(darkTheme, useDynamic) {
        if (useDynamic) {
            ThemeController(
                colorSchemeMode = ColorSchemeMode.MonetSystem,
                keyColor = null,
                isDark = darkTheme,
            )
        } else {
            ThemeController(
                colorSchemeMode = ColorSchemeMode.MonetSystem,
                keyColor = SplyraLogoPink,
                paletteStyle = ThemePaletteStyle.TonalSpot,
                isDark = darkTheme,
            )
        }
    }

    MaterialTheme(
        colorScheme = materialColorScheme,
        typography = Typography,
    ) {
        MiuixTheme(controller = miuixController) {
            CompositionLocalProvider(
                LocalSplyraUiStyle provides uiStyle,
                LocalSplyraDarkTheme provides darkTheme,
                LocalSplyraDynamicColorActive provides useDynamic,
                content = content,
            )
        }
    }
}
