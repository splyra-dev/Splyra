package com.kulipai.splyra.ui.editor

import android.content.Context
import android.os.Bundle
import io.github.rosemoe.sora.lang.completion.CompletionItemKind
import io.github.rosemoe.sora.lang.completion.CompletionPublisher
import io.github.rosemoe.sora.lang.completion.SimpleCompletionItem
import io.github.rosemoe.sora.langs.textmate.TextMateLanguage
import io.github.rosemoe.sora.langs.textmate.registry.GrammarRegistry
import io.github.rosemoe.sora.langs.textmate.registry.ThemeRegistry
import io.github.rosemoe.sora.text.CharPosition
import io.github.rosemoe.sora.text.ContentReference
import org.eclipse.tm4e.core.grammar.IGrammar
import org.eclipse.tm4e.languageconfiguration.internal.model.LanguageConfiguration

class SplyraLuaLanguage(
    grammar: IGrammar,
    languageConfiguration: LanguageConfiguration?,
    grammarRegistry: GrammarRegistry,
    themeRegistry: ThemeRegistry,
) : TextMateLanguage(grammar, languageConfiguration, grammarRegistry, themeRegistry, true) {

    override fun requireAutoComplete(
        content: ContentReference,
        position: CharPosition,
        publisher: CompletionPublisher,
        extraArguments: Bundle,
    ) {
        if (!isAutoCompleteEnabled) return

        val line = content.getLine(position.line)
        val col = position.column.coerceIn(0, line.length)
        val beforeCursor = line.subSequence(0, col).toString()

        // 1. require("...") module completion
        val requireMatch = Regex("""require\s*\(\s*["']([A-Za-z0-9_.]*)$""").find(beforeCursor)
        if (requireMatch != null) {
            val prefix = requireMatch.groupValues[1]
            for (mod in SplyraLuaCompletionCatalog.getModuleNames()) {
                if (mod.startsWith(prefix, ignoreCase = true)) {
                    publisher.addItem(
                        SimpleCompletionItem(mod, "Splyra / LuaJIT 模块", prefix.length, mod)
                            .kind(CompletionItemKind.Module),
                    )
                }
            }
            publisher.updateList(true)
            return
        }

        // 2. Member completion: Module.method or alias:method
        val memberMatch = Regex("""([A-Za-z_][A-Za-z0-9_]*)[.:]([A-Za-z0-9_]*)$""").find(beforeCursor)
        if (memberMatch != null) {
            val receiver = memberMatch.groupValues[1]
            val prefix = memberMatch.groupValues[2]
            val resolvedModule = resolveModuleName(receiver, content)
            val members = SplyraLuaCompletionCatalog.getMembersFor(resolvedModule)
            if (members.isNotEmpty()) {
                for (item in members) {
                    if (prefix.isEmpty() || item.name.startsWith(prefix, ignoreCase = true)) {
                        publisher.addItem(
                            SimpleCompletionItem(item.signature, item.doc, prefix.length, item.insertText)
                                .kind(item.kind),
                        )
                    }
                }
                publisher.updateList(true)
                return
            }
        }

        // 3. Top-level identifier: Splyra lifecycle hooks, modules, keywords + local document symbols
        val identMatch = Regex("""([A-Za-z_][A-Za-z0-9_]*)$""").find(beforeCursor)
        val prefix = identMatch?.groupValues?.get(1).orEmpty()
        if (prefix.isNotEmpty()) {
            val emittedNames = HashSet<String>()
            for (item in SplyraLuaCompletionCatalog.getTopLevelItems()) {
                if (item.name.startsWith(prefix, ignoreCase = true) && emittedNames.add(item.name)) {
                    publisher.addItem(
                        SimpleCompletionItem(item.signature, item.doc, prefix.length, item.insertText)
                            .kind(item.kind),
                    )
                }
            }
        }

        // Also contribute live identifiers collected by TextMate analyzer from the current file
        super.requireAutoComplete(content, position, publisher, extraArguments)
        publisher.updateList(true)
    }

    private fun resolveModuleName(receiver: String, content: ContentReference): String {
        val known = SplyraLuaCompletionCatalog.getModuleNames()
        if (receiver in known) return receiver

        val escaped = Regex.escape(receiver)
        val aliasRegex = Regex("""\b$escaped\s*=\s*require\s*\(\s*["']([A-Za-z0-9_.]+)["']\s*\)""")
        val lineCount = content.lineCount.coerceAtMost(120)
        for (i in 0 until lineCount) {
            val m = aliasRegex.find(content.getLine(i))
            if (m != null) {
                val target = m.groupValues[1]
                if (target in known) return target
            }
        }
        return receiver
    }

    companion object {
        private const val LUA_SCOPE = "source.lua"

        fun create(context: Context): TextMateLanguage {
            SoraTextMateManager.ensureInitialized(context)
            SplyraLuaCompletionCatalog.ensureLoaded(context)
            val grammarRegistry = GrammarRegistry.getInstance()
            val themeRegistry = ThemeRegistry.getInstance()
            val grammar = grammarRegistry.findGrammar(LUA_SCOPE)
                ?: return TextMateLanguage.create(LUA_SCOPE, true)
            val langCfg = grammarRegistry.findLanguageConfiguration(grammar.scopeName)
            return SplyraLuaLanguage(grammar, langCfg, grammarRegistry, themeRegistry)
        }
    }
}
