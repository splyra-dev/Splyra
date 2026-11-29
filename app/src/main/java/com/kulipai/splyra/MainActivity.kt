package com.kulipai.splyra

import android.app.Activity
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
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

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val nativeBanner = runCatching { stringFromZig() }.getOrElse { "Unavailable: ${it.message}" }
        setContent {
            SplyraTheme {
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
