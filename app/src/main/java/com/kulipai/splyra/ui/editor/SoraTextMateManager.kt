package com.kulipai.splyra.ui.editor

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import io.github.rosemoe.sora.lang.EmptyLanguage
import io.github.rosemoe.sora.langs.textmate.TextMateColorScheme
import io.github.rosemoe.sora.langs.textmate.registry.FileProviderRegistry
import io.github.rosemoe.sora.langs.textmate.registry.GrammarRegistry
import io.github.rosemoe.sora.langs.textmate.registry.ThemeRegistry
import io.github.rosemoe.sora.langs.textmate.registry.model.ThemeModel
import io.github.rosemoe.sora.langs.textmate.registry.provider.AssetsFileResolver
import io.github.rosemoe.sora.widget.CodeEditor
import io.github.rosemoe.sora.widget.component.EditorAutoCompletion
import io.github.rosemoe.sora.widget.schemes.EditorColorScheme
import org.eclipse.tm4e.core.registry.IThemeSource
import java.io.File

object SoraTextMateManager {
    private const val THEME_DARK = "darcula"
    private const val THEME_LIGHT = "quietlight"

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

    fun applyThemeAndLanguage(
        editor: CodeEditor,
        file: File?,
        isDark: Boolean,
        projectDir: File? = null,
    ) {
        ensureInitialized(editor.context)
        val themeName = if (isDark) THEME_DARK else THEME_LIGHT
        ThemeRegistry.getInstance().setTheme(themeName)

        val currentScheme = editor.colorScheme
        val scheme = if (currentScheme !is TextMateColorScheme) {
            TextMateColorScheme.create(ThemeRegistry.getInstance()).also { editor.colorScheme = it }
        } else {
            editor.colorScheme = currentScheme
            currentScheme
        }

        tuneEditorPopupAndDiagnosticColors(scheme, isDark)
        runCatching { editor.getComponent(EditorAutoCompletion::class.java).applyColorScheme() }

        val isLua = file?.name?.endsWith(".lua", ignoreCase = true) == true
        if (isLua) {
            val lang = editor.editorLanguage
            if (lang !is SplyraLuaLanguage) {
                editor.setEditorLanguage(SplyraLuaLanguage.create(editor.context, projectDir))
            } else {
                lang.projectDir = projectDir
            }
        } else {
            if (editor.editorLanguage !is EmptyLanguage) {
                editor.setEditorLanguage(EmptyLanguage())
            }
        }
    }

    private fun tuneEditorPopupAndDiagnosticColors(scheme: EditorColorScheme, isDark: Boolean) {
        if (isDark) {
            scheme.setColor(EditorColorScheme.COMPLETION_WND_BACKGROUND, Color.parseColor("#1E212B"))
            scheme.setColor(EditorColorScheme.COMPLETION_WND_CORNER, Color.parseColor("#353B4B"))
            scheme.setColor(EditorColorScheme.COMPLETION_WND_ITEM_CURRENT, Color.parseColor("#2B3345"))
            scheme.setColor(EditorColorScheme.COMPLETION_WND_TEXT_PRIMARY, Color.parseColor("#E6EAF2"))
            scheme.setColor(EditorColorScheme.COMPLETION_WND_TEXT_SECONDARY, Color.parseColor("#9BA3B4"))
            scheme.setColor(EditorColorScheme.COMPLETION_WND_TEXT_MATCHED, Color.parseColor("#8AB4F8"))
            scheme.setColor(EditorColorScheme.PROBLEM_ERROR, Color.parseColor("#F87171"))
            scheme.setColor(EditorColorScheme.PROBLEM_WARNING, Color.parseColor("#FBBF24"))
        } else {
            scheme.setColor(EditorColorScheme.COMPLETION_WND_BACKGROUND, Color.parseColor("#FAFAFC"))
            scheme.setColor(EditorColorScheme.COMPLETION_WND_CORNER, Color.parseColor("#D8DCE6"))
            scheme.setColor(EditorColorScheme.COMPLETION_WND_ITEM_CURRENT, Color.parseColor("#E4E8F2"))
            scheme.setColor(EditorColorScheme.COMPLETION_WND_TEXT_PRIMARY, Color.parseColor("#1F2329"))
            scheme.setColor(EditorColorScheme.COMPLETION_WND_TEXT_SECONDARY, Color.parseColor("#646D7A"))
            scheme.setColor(EditorColorScheme.COMPLETION_WND_TEXT_MATCHED, Color.parseColor("#3B5BDB"))
            scheme.setColor(EditorColorScheme.PROBLEM_ERROR, Color.parseColor("#E53935"))
            scheme.setColor(EditorColorScheme.PROBLEM_WARNING, Color.parseColor("#D97706"))
        }
    }
}
