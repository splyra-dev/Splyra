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
import io.github.rosemoe.sora.text.Content
import io.github.rosemoe.sora.text.ContentReference
import org.eclipse.tm4e.core.grammar.IGrammar
import org.eclipse.tm4e.languageconfiguration.internal.model.LanguageConfiguration
import java.io.File

class SplyraCompletionItem(
    label: CharSequence,
    val typeHint: String,
    val docSummary: String,
    prefixLength: Int,
    commitText: String,
    kind: CompletionItemKind,
    sortOrder: String = label.toString(),
    val cursorBackOffset: Int = 0,
) : SimpleCompletionItem(label, docSummary, prefixLength, commitText) {
    init {
        kind(kind)
        detail = typeHint
        sortText = sortOrder
        filterText = label.toString()
        extra = this
    }

    override fun performCompletion(editor: io.github.rosemoe.sora.widget.CodeEditor, content: Content, line: Int, column: Int) {
        val origCommit = commitText
        val lineText = content.getLineString(line)
        val hasOpenParenAhead = column < lineText.length && lineText[column] == '('
        var movedToExistingCall = false
        if (origCommit.endsWith("()") && hasOpenParenAhead) {
            commitText = origCommit.dropLast(2)
            movedToExistingCall = true
        } else if (origCommit.endsWith("(") && hasOpenParenAhead) {
            commitText = origCommit.dropLast(1)
            movedToExistingCall = true
        }
        super.performCompletion(editor, content, line, column)
        commitText = origCommit
        if (!movedToExistingCall && cursorBackOffset > 0) {
            val cur = editor.cursor
            val targetCol = (cur.leftColumn - cursorBackOffset).coerceAtLeast(0)
            editor.setSelection(cur.leftLine, targetCol)
        }
    }
}

class SplyraLuaLanguage(
    grammar: IGrammar,
    languageConfiguration: LanguageConfiguration?,
    grammarRegistry: GrammarRegistry,
    themeRegistry: ThemeRegistry,
    @Volatile var projectDir: File? = null,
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

        // 1. Context-aware string completion: require("..."), Java.use("..."), syscall/module names
        val strCtx = LuaContextAnalyzer.detectStringContext(beforeCursor)
        if (strCtx != null) {
            emitStringCompletions(strCtx, publisher)
            publisher.updateList(true)
            return
        }

        val fullText = content.reference.toString()
        val symbols = LuaContextAnalyzer.analyzeDocument(fullText, position.line)

        // 2. Member completion: receiver.field or receiver:method
        val memberMatch = Regex("""([A-Za-z_][A-Za-z0-9_]*)([.:])([A-Za-z0-9_]*)$""").find(beforeCursor)
        if (memberMatch != null) {
            val receiver = memberMatch.groupValues[1]
            val sep = memberMatch.groupValues[2]
            val prefix = memberMatch.groupValues[3]
            val emitted = HashSet<String>()

            // 2a. Local table literal / alias fields (e.g., data.na -> name  string)
            val localFields = symbols.resolveFieldsFor(receiver)
            for (field in localFields.sortedBy { scoreMatch(it.name, prefix) }) {
                if (!matchesPrefixOrSub(field.name, prefix) || !emitted.add(field.name)) continue
                val insert = if (field.kind == CompletionItemKind.Method) {
                    "${field.name}()"
                } else {
                    field.name
                }
                val sigLabel = if (field.kind == CompletionItemKind.Method) {
                    "${field.name}(${field.params.joinToString(", ")})"
                } else {
                    field.name
                }
                publisher.addItem(
                    SplyraCompletionItem(
                        label = sigLabel,
                        typeHint = field.type,
                        docSummary = "$receiver.${field.name}",
                        prefixLength = prefix.length,
                        commitText = insert,
                        kind = field.kind,
                        sortOrder = "${scoreMatch(field.name, prefix)}_${field.name}",
                        cursorBackOffset = if (field.kind == CompletionItemKind.Method && field.params.isNotEmpty()) 1 else 0,
                    ),
                )
            }

            // 2b. Catalog members via alias/inferred type (e.g., local K = require("Kernel"), local m = Kernel.module(...))
            val resolvedType = symbols.resolveTypeFor(receiver) ?: receiver
            val catalogMembers = SplyraLuaCompletionCatalog.getMembersForType(resolvedType)
            val sortedCatalog = catalogMembers.sortedWith(
                compareBy<LuaApiItem>(
                    { scoreMatch(it.name, prefix) },
                    { if (sep == ":" && it.isMethodSyntax) 0 else if (sep == "." && !it.isMethodSyntax) 0 else 1 },
                    { it.name },
                ),
            )
            for (item in sortedCatalog) {
                if (!matchesPrefixOrSub(item.name, prefix) || !emitted.add(item.name)) continue
                publisher.addItem(
                    SplyraCompletionItem(
                        label = item.signature,
                        typeHint = item.detailType.ifEmpty { item.returnType },
                        docSummary = item.doc,
                        prefixLength = prefix.length,
                        commitText = item.insertText,
                        kind = item.kind,
                        sortOrder = "${scoreMatch(item.name, prefix)}_${item.name}",
                        cursorBackOffset = if (item.params.isNotEmpty() && item.insertText.endsWith("()")) 1 else 0,
                    ),
                )
            }
            if (emitted.isNotEmpty()) {
                publisher.updateList(true)
                return
            }
        }

        // 3. Top-level identifier: local vars + local funcs + Splyra modules/hooks/keywords
        val identMatch = Regex("""([A-Za-z_][A-Za-z0-9_]*)$""").find(beforeCursor)
        val prefix = identMatch?.groupValues?.get(1).orEmpty()
        if (prefix.isNotEmpty()) {
            val emittedNames = HashSet<String>()

            // Local variables & functions first
            for (lv in symbols.variables.values) {
                if (matchesPrefixOrSub(lv.name, prefix) && emittedNames.add(lv.name)) {
                    val label = if (lv.kind == CompletionItemKind.Function) {
                        "${lv.name}(${lv.params.joinToString(", ")})"
                    } else {
                        lv.name
                    }
                    val commit = if (lv.kind == CompletionItemKind.Function) {
                        "${lv.name}()"
                    } else {
                        lv.name
                    }
                    publisher.addItem(
                        SplyraCompletionItem(
                            label = label,
                            typeHint = lv.inferredType,
                            docSummary = lv.doc,
                            prefixLength = prefix.length,
                            commitText = commit,
                            kind = lv.kind,
                            sortOrder = "0_${scoreMatch(lv.name, prefix)}_${lv.name}",
                            cursorBackOffset = if (lv.kind == CompletionItemKind.Function && lv.params.isNotEmpty()) 1 else 0,
                        ),
                    )
                }
            }

            for (item in SplyraLuaCompletionCatalog.getTopLevelItems()) {
                if (matchesPrefixOrSub(item.name, prefix) && emittedNames.add(item.name)) {
                    publisher.addItem(
                        SplyraCompletionItem(
                            label = item.signature,
                            typeHint = item.detailType,
                            docSummary = item.doc,
                            prefixLength = prefix.length,
                            commitText = item.insertText,
                            kind = item.kind,
                            sortOrder = "1_${scoreMatch(item.name, prefix)}_${item.name}",
                            cursorBackOffset = if (item.params.isNotEmpty() && item.insertText.endsWith("()")) 1 else 0,
                        ),
                    )
                }
            }
        }

        // Fallback identifiers discovered by TextMate
        super.requireAutoComplete(content, position, publisher, extraArguments)
        publisher.updateList(true)
    }

    private fun emitStringCompletions(ctx: StringContext, publisher: CompletionPublisher) {
        val prefix = ctx.prefix
        when (ctx.kind) {
            StringContextKind.REQUIRE -> {
                val seen = HashSet<String>()
                for (mod in SplyraLuaCompletionCatalog.getModuleNames()) {
                    if (matchesPrefixOrSub(mod, prefix) && seen.add(mod)) {
                        publisher.addItem(
                            SplyraCompletionItem(
                                label = mod,
                                typeHint = "module",
                                docSummary = "Splyra 内置模块",
                                prefixLength = prefix.length,
                                commitText = mod,
                                kind = CompletionItemKind.Module,
                                sortOrder = "0_${scoreMatch(mod, prefix)}_$mod",
                            ),
                        )
                    }
                }
                for (localMod in scanProjectLuaModules()) {
                    if (matchesPrefixOrSub(localMod, prefix) && seen.add(localMod)) {
                        publisher.addItem(
                            SplyraCompletionItem(
                                label = localMod,
                                typeHint = "file",
                                docSummary = "当前项目 Lua 模块",
                                prefixLength = prefix.length,
                                commitText = localMod,
                                kind = CompletionItemKind.File,
                                sortOrder = "1_${scoreMatch(localMod, prefix)}_$localMod",
                            ),
                        )
                    }
                }
            }

            StringContextKind.JAVA_CLASS -> {
                val candidates = SplyraLuaCompletionCatalog.commonJavaClasses.filter { cls ->
                    if (prefix.isEmpty()) true
                    else if ('.' in prefix) cls.contains(prefix, ignoreCase = true)
                    else {
                        val simple = cls.substringAfterLast('.')
                        simple.startsWith(prefix, ignoreCase = true) || cls.startsWith(prefix, ignoreCase = true)
                    }
                }.sortedBy { cls ->
                    val simple = cls.substringAfterLast('.')
                    when {
                        cls.startsWith(prefix, ignoreCase = true) -> 0
                        simple.startsWith(prefix, ignoreCase = true) -> 1
                        else -> 2
                    }
                }
                for (cls in candidates) {
                    publisher.addItem(
                        SplyraCompletionItem(
                            label = cls,
                            typeHint = "Class",
                            docSummary = "Android / Java 类",
                            prefixLength = prefix.length,
                            commitText = cls,
                            kind = CompletionItemKind.Class,
                            sortOrder = cls,
                        ),
                    )
                }
            }

            StringContextKind.SYSCALL -> {
                for ((name, desc) in SplyraLuaCompletionCatalog.commonArm64Syscalls) {
                    if (!matchesPrefixOrSub(name, prefix)) continue
                    publisher.addItem(
                        SplyraCompletionItem(
                            label = name,
                            typeHint = desc.substringBefore(" ·"),
                            docSummary = desc,
                            prefixLength = prefix.length,
                            commitText = name,
                            kind = CompletionItemKind.Constant,
                            sortOrder = "${scoreMatch(name, prefix)}_$name",
                        ),
                    )
                }
            }

            StringContextKind.NATIVE_LIB -> {
                for (lib in SplyraLuaCompletionCatalog.commonNativeLibs) {
                    if (!matchesPrefixOrSub(lib, prefix)) continue
                    publisher.addItem(
                        SplyraCompletionItem(
                            label = lib,
                            typeHint = ".so",
                            docSummary = "常见原生共享库",
                            prefixLength = prefix.length,
                            commitText = lib,
                            kind = CompletionItemKind.File,
                            sortOrder = "${scoreMatch(lib, prefix)}_$lib",
                        ),
                    )
                }
            }
        }
    }

    private fun scanProjectLuaModules(): List<String> {
        val dir = projectDir ?: return emptyList()
        val srcDir = File(dir, "src")
        val baseDir = if (srcDir.isDirectory) srcDir else dir
        if (!baseDir.isDirectory) return emptyList()
        return runCatching {
            baseDir.walkTopDown()
                .maxDepth(4)
                .filter { it.isFile && it.extension.equals("lua", ignoreCase = true) }
                .mapNotNull { file ->
                    val rel = file.relativeTo(baseDir).invariantSeparatorsPath
                    if (rel == "main.lua") null
                    else rel.removeSuffix(".lua").replace('/', '.')
                }
                .distinct()
                .sorted()
                .toList()
        }.getOrDefault(emptyList())
    }

    private fun matchesPrefixOrSub(candidate: String, prefix: String): Boolean {
        if (prefix.isEmpty()) return true
        return candidate.startsWith(prefix, ignoreCase = true) ||
            candidate.contains(prefix, ignoreCase = true)
    }

    private fun scoreMatch(candidate: String, prefix: String): Int {
        if (prefix.isEmpty()) return 0
        return when {
            candidate.startsWith(prefix, ignoreCase = false) -> 0
            candidate.startsWith(prefix, ignoreCase = true) -> 1
            else -> 2
        }
    }

    companion object {
        private const val LUA_SCOPE = "source.lua"

        fun create(context: Context, projectDir: File? = null): TextMateLanguage {
            SoraTextMateManager.ensureInitialized(context)
            SplyraLuaCompletionCatalog.ensureLoaded(context)
            val grammarRegistry = GrammarRegistry.getInstance()
            val themeRegistry = ThemeRegistry.getInstance()
            val grammar = grammarRegistry.findGrammar(LUA_SCOPE)
                ?: return TextMateLanguage.create(LUA_SCOPE, true)
            val langCfg = grammarRegistry.findLanguageConfiguration(grammar.scopeName)
            return SplyraLuaLanguage(grammar, langCfg, grammarRegistry, themeRegistry, projectDir)
        }
    }
}
