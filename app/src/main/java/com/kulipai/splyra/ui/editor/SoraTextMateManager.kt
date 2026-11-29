package com.kulipai.splyra.ui.editor

import android.content.Context
import android.graphics.Typeface
import io.github.rosemoe.sora.lang.EmptyLanguage
import io.github.rosemoe.sora.langs.textmate.TextMateColorScheme
import io.github.rosemoe.sora.langs.textmate.TextMateLanguage
import io.github.rosemoe.sora.langs.textmate.registry.FileProviderRegistry
import io.github.rosemoe.sora.langs.textmate.registry.GrammarRegistry
import io.github.rosemoe.sora.langs.textmate.registry.ThemeRegistry
import io.github.rosemoe.sora.langs.textmate.registry.model.ThemeModel
import io.github.rosemoe.sora.langs.textmate.registry.provider.AssetsFileResolver
import io.github.rosemoe.sora.widget.CodeEditor
import org.eclipse.tm4e.core.registry.IThemeSource
import java.io.File

object SoraTextMateManager {
    private const val THEME_DARK = "darcula"
    private const val THEME_LIGHT = "quietlight"
    private const val LUA_SCOPE = "source.lua"

    @Volatile
    private var initialized = false

    @Volatile
    private var cachedMonoTypeface: Typeface? = null

    fun ensureInitialized(context: Context) {
        if (initialized) return
        synchronized(this) {
            if (initialized) return
            val assets = context.applicationContext.assets
            FileProviderRegistry.getInstance().addFileProvider(AssetsFileResolver(assets))

            val themeRegistry = ThemeRegistry.getInstance()
            for (themeName in listOf(THEME_DARK, THEME_LIGHT)) {
                val path = "textmate/$themeName.json"
                assets.open(path).use { stream ->
                    themeRegistry.loadTheme(
                        ThemeModel(
                            IThemeSource.fromInputStream(stream, path, null),
                            themeName,
                        ).apply {
                            isDark = (themeName == THEME_DARK)
                        },
                    )
                }
            }
            themeRegistry.setTheme(THEME_DARK)
            GrammarRegistry.getInstance().loadGrammars("textmate/languages.json")
            initialized = true
        }
    }

    fun monoTypeface(context: Context): Typeface {
        cachedMonoTypeface?.let { return it }
        return synchronized(this) {
            cachedMonoTypeface ?: runCatching {
                Typeface.createFromAsset(context.applicationContext.assets, "fonts/JetBrainsMono-Regular.ttf")
            }.getOrDefault(Typeface.MONOSPACE).also { cachedMonoTypeface = it }
        }
    }

    fun applyThemeAndLanguage(editor: CodeEditor, file: File?, isDark: Boolean) {
        ensureInitialized(editor.context)
        val themeName = if (isDark) THEME_DARK else THEME_LIGHT
        ThemeRegistry.getInstance().setTheme(themeName)

        val currentScheme = editor.colorScheme
        if (currentScheme !is TextMateColorScheme) {
            editor.colorScheme = TextMateColorScheme.create(ThemeRegistry.getInstance())
        } else {
            editor.colorScheme = currentScheme
        }

        val isLua = file?.name?.endsWith(".lua", ignoreCase = true) == true
        if (isLua) {
            if (editor.editorLanguage !is SplyraLuaLanguage) {
                editor.setEditorLanguage(SplyraLuaLanguage.create(editor.context))
            }
        } else {
            if (editor.editorLanguage !is EmptyLanguage) {
                editor.setEditorLanguage(EmptyLanguage())
            }
        }
    }
}
