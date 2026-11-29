package com.kulipai.splyra

import android.app.Activity
import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import com.kulipai.splyra.runtime.RootAppController
import com.kulipai.splyra.settings.AppThemeMode
import com.kulipai.splyra.settings.SplyraSettings
import com.kulipai.splyra.ui.SplyraAppShell
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import com.kulipai.splyra.ui.theme.SplyraTheme

class MainActivity : ComponentActivity() {

    companion object {
        init {
            System.loadLibrary("splyra")
        }
    }

    external fun stringFromZig(): String

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(SplyraSettings.wrapLocaleContext(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        SplyraSettings.init(this)
        RootAppController.syncPrivilegeController(this)
        enableEdgeToEdge()
        val nativeBanner = runCatching { stringFromZig() }.getOrElse { "Unavailable: ${it.message}" }
        setContent {
            val settings by SplyraSettings.state.collectAsState()
            val systemDark = isSystemInDarkTheme()
            val resolvedDark = when (settings.themeMode) {
                AppThemeMode.FOLLOW_SYSTEM -> systemDark
                AppThemeMode.LIGHT -> false
                AppThemeMode.DARK -> true
            }

            SplyraTheme(
                darkTheme = resolvedDark,
                dynamicColor = settings.dynamicColor,
                uiStyle = settings.uiStyle,
            ) {
                val view = LocalView.current
                val isDark = LocalSplyraDarkTheme.current
                if (!view.isInEditMode) {
                    SideEffect {
                        val window = (view.context as? Activity)?.window ?: return@SideEffect
                        val controller = WindowCompat.getInsetsController(window, view)
                        controller.isAppearanceLightStatusBars = !isDark
                        controller.isAppearanceLightNavigationBars = !isDark
                    }
                }
                SplyraAppShell(nativeBanner = nativeBanner)
            }
        }
    }
}
