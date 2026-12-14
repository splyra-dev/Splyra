package com.kulipai.splyra.ui.editor

import io.github.rosemoe.sora.lang.completion.CompletionItemKind

enum class StringContextKind {
    REQUIRE,
    JAVA_CLASS,
    SYSCALL,
    NATIVE_LIB,
}

data class StringContext(
    val kind: StringContextKind,
    val prefix: String,
)

data class InferredField(
    val name: String,
    val type: String,
    val kind: CompletionItemKind,
    val params: List<String> = emptyList(),
)

data class LocalVarInfo(
    val name: String,
    val inferredType: String,
    val kind: CompletionItemKind,
    val params: List<String> = emptyList(),
    val doc: String = "",
)

data class SignatureCandidate(
    val label: String,
    val params: List<String>,
    val returnType: String,
    val doc: String,
)

data class SignatureHelpInfo(
    val functionName: String,
    val ownerName: String?,
    val activeParamIndex: Int,
    val signatures: List<SignatureCandidate>,
)

data class DocumentSymbols(
    val variables: LinkedHashMap<String, LocalVarInfo>,
    val tableFields: LinkedHashMap<String, LinkedHashMap<String, InferredField>>,
    val aliases: LinkedHashMap<String, String>,
    val localFunctions: LinkedHashMap<String, LocalVarInfo>,
) {
    fun resolveFieldsFor(receiver: String): List<InferredField> {
        val seen = HashSet<String>()
        var cur: String? = receiver
        while (cur != null && seen.add(cur)) {
            val direct = tableFields[cur]
            if (!direct.isNullOrEmpty()) {
                return direct.values.toList()
            }
            cur = aliases[cur]
        }
        return emptyList()
    }

    fun resolveTypeFor(receiver: String): String? {
        val seen = HashSet<String>()
        var cur: String? = receiver
        while (cur != null && seen.add(cur)) {
            val info = variables[cur]
            if (info != null && info.inferredType.isNotEmpty() && info.inferredType != "table" && info.inferredType != "any") {
                return info.inferredType
            }
            cur = aliases[cur]
        }
        return null
    }
}

object LuaContextAnalyzer {

    private val REQUIRE_STR_REGEX = Regex("""\brequire\s*\(?\s*["']([A-Za-z0-9_./\\-]*)$""")
    private val JAVA_CLASS_STR_REGEX = Regex(
        """(?:\bJava\.(?:use|tryUse|useAny|tryUseAny|findClass)|\b[A-Za-z_]\w*\.(?:use|tryUse|useAny|tryUseAny)|\bbindClass)\s*\(?\s*["']([A-Za-z0-9_.$\[\]]*)$""",
    )
    private val SYSCALL_STR_REGEX = Regex(
        """(?:\bSyscall\.(?:hook|raw)|\b[A-Za-z_]\w*\.(?:traceSyscall|hookSyscall|syscallNr|hook|raw)|\btraceSyscall|\bhookSyscall|\bsyscallNr)\s*\(\s*["']([A-Za-z0-9_]*)$""",
    )
    private val NATIVE_LIB_STR_REGEX = Regex(
        """(?:\b(?:Kernel|Native)\.(?:module|waitModule|onLoad|findModule|base|dumpModule)|\b[A-Za-z_]\w*\.(?:module|waitModule|onLoad|findModule|base))\s*\(\s*["']([A-Za-z0-9_.+-]*)$""",
    )

    fun detectStringContext(lineBeforeCursor: String): StringContext? {
        REQUIRE_STR_REGEX.find(lineBeforeCursor)?.let {
            return StringContext(StringContextKind.REQUIRE, it.groupValues[1])
        }
        JAVA_CLASS_STR_REGEX.find(lineBeforeCursor)?.let {
            return StringContext(StringContextKind.JAVA_CLASS, it.groupValues[1])
        }
        SYSCALL_STR_REGEX.find(lineBeforeCursor)?.let {
            return StringContext(StringContextKind.SYSCALL, it.groupValues[1])
        }
        NATIVE_LIB_STR_REGEX.find(lineBeforeCursor)?.let {
            return StringContext(StringContextKind.NATIVE_LIB, it.groupValues[1])
        }
        return null
    }

    fun analyzeDocument(text: String, maxLineInclusive: Int? = null): DocumentSymbols {
        val variables = LinkedHashMap<String, LocalVarInfo>()
        val tableFields = LinkedHashMap<String, LinkedHashMap<String, InferredField>>()
        val aliases = LinkedHashMap<String, String>()
        val localFunctions = LinkedHashMap<String, LocalVarInfo>()

        val lines = text.split('\n')
        val limit = if (maxLineInclusive != null) (maxLineInclusive + 1).coerceAtMost(lines.size) else lines.size

        var openTableVar: String? = null
        var braceDepth = 0

        val requireAssignRegex = Regex("""^(?:local\s+)?([A-Za-z_]\w*)\s*=\s*require\s*\(?\s*["']([A-Za-z0-9_./-]+)["']\s*\)?""")
        val fnDeclRegex = Regex("""^(?:local\s+)?function\s+([A-Za-z_]\w*)(?:([.:])([A-Za-z_]\w*))?\s*\(([^)]*)\)""")
        val varAssignRegex = Regex("""^(?:local\s+)?([A-Za-z_]\w*)\s*=\s*(.+)$""")
        val memberAssignRegex = Regex("""^([A-Za-z_]\w*)\.([A-Za-z_]\w*)\s*=\s*(.+)$""")
        val callExprRegex = Regex("""^([A-Za-z_]\w*)(?:[.:]([A-Za-z_]\w*))?\s*\(""")
        val bareIdentRegex = Regex("""^([A-Za-z_]\w*)$""")

        fun addField(owner: String, field: InferredField) {
            val map = tableFields.getOrPut(owner) { LinkedHashMap() }
            map[field.name] = field
        }

        fun extractTableFieldsFromSnippet(owner: String, snippet: String) {
            val cleaned = stripInlineComment(snippet)
            val entries = splitTopLevelComma(cleaned)
            for (entry in entries) {
                val trimmed = entry.trim()
                if (trimmed.isEmpty()) continue
                val eqIdx = findTopLevelEquals(trimmed)
                if (eqIdx <= 0) continue
                val rawKey = trimmed.substring(0, eqIdx).trim()
                val rawVal = trimmed.substring(eqIdx + 1).trim()
                val key = when {
                    rawKey.matches(Regex("""^[A-Za-z_]\w*$""")) -> rawKey
                    rawKey.startsWith("[\"") && rawKey.endsWith("\"]") -> rawKey.substring(2, rawKey.length - 2)
                    rawKey.startsWith("['") && rawKey.endsWith("']") -> rawKey.substring(2, rawKey.length - 2)
                    else -> continue
                }
                val (valType, fnParams) = inferExprType(rawVal, variables)
                val fieldKind = if (valType == "function") CompletionItemKind.Method else CompletionItemKind.Field
                addField(owner, InferredField(key, valType, fieldKind, fnParams))
            }
        }

        for (i in 0 until limit) {
            val line = stripInlineComment(lines[i]).trim()
            if (line.isEmpty()) continue

            if (openTableVar != null) {
                val closeIdx = findClosingBraceOnLine(line, braceDepth)
                if (closeIdx != null) {
                    val inside = line.substring(0, closeIdx)
                    extractTableFieldsFromSnippet(openTableVar, inside)
                    openTableVar = null
                    braceDepth = 0
                } else {
                    extractTableFieldsFromSnippet(openTableVar, line)
                    braceDepth += deltaBraces(line)
                    if (braceDepth <= 0) {
                        openTableVar = null
                        braceDepth = 0
                    }
                }
                continue
            }

            // 1. local K = require("Kernel")
            requireAssignRegex.find(line)?.let { m ->
                val varName = m.groupValues[1]
                val rawMod = m.groupValues[2].substringAfterLast('.').substringAfterLast('/')
                variables[varName] = LocalVarInfo(
                    name = varName,
                    inferredType = rawMod,
                    kind = CompletionItemKind.Module,
                    doc = "require(\"${m.groupValues[2]}\")",
                )
                continue
            }

            // 2. function / local function
            fnDeclRegex.find(line)?.let { m ->
                val base = m.groupValues[1]
                val sep = m.groupValues[2]
                val member = m.groupValues[3]
                val params = parseParamList(m.groupValues[4])
                if (sep.isEmpty()) {
                    val info = LocalVarInfo(
                        name = base,
                        inferredType = "function",
                        kind = CompletionItemKind.Function,
                        params = params,
                        doc = "局部函数 ($base)",
                    )
                    localFunctions[base] = info
                    variables[base] = info
                } else {
                    addField(base, InferredField(member, "function", CompletionItemKind.Method, params))
                }
                continue
            }

            // 3. owner.field = expr
            memberAssignRegex.find(line)?.let { m ->
                val owner = m.groupValues[1]
                val field = m.groupValues[2]
                val rhs = m.groupValues[3].trim()
                val (valType, params) = inferExprType(rhs, variables)
                val kind = if (valType == "function") CompletionItemKind.Method else CompletionItemKind.Field
                addField(owner, InferredField(field, valType, kind, params))
                continue
            }

            // 4. local var = expr / var = expr
            varAssignRegex.find(line)?.let { m ->
                val varName = m.groupValues[1]
                val rhs = m.groupValues[2].trim()

                // 4a. Table literal { ... }
                if (rhs.startsWith("{")) {
                    variables[varName] = LocalVarInfo(varName, "table", CompletionItemKind.Variable, doc = "局部表")
                    tableFields.getOrPut(varName) { LinkedHashMap() }
                    val closePos = findMatchingClosingBrace(rhs)
                    if (closePos >= 0) {
                        val inner = rhs.substring(1, closePos)
                        extractTableFieldsFromSnippet(varName, inner)
                    } else {
                        extractTableFieldsFromSnippet(varName, rhs.substring(1))
                        openTableVar = varName
                        braceDepth = deltaBraces(rhs).coerceAtLeast(1)
                    }
                    continue
                }

                // 4b. Simple alias: local data = user
                bareIdentRegex.find(rhs)?.let { id ->
                    val target = id.groupValues[1]
                    if (target != varName && target !in setOf("true", "false", "nil")) {
                        aliases[varName] = target
                        val targetInfo = variables[target]
                        variables[varName] = LocalVarInfo(
                            name = varName,
                            inferredType = targetInfo?.inferredType ?: "any",
                            kind = targetInfo?.kind ?: CompletionItemKind.Variable,
                            params = targetInfo?.params.orEmpty(),
                            doc = "别名 -> $target",
                        )
                        continue
                    }
                }

                // 4c. Known API call return type: local m = Kernel.module("libc.so")
                callExprRegex.find(rhs)?.let { callMatch ->
                    val recv = callMatch.groupValues[1]
                    val fn = callMatch.groupValues[2]
                    val retType = if (fn.isNotEmpty()) {
                        val recvType = resolveReceiverType(recv, variables, aliases)
                        SplyraLuaCompletionCatalog.findFunctions(recvType, fn)
                            .firstOrNull { it.returnType.isNotEmpty() }
                            ?.returnType.orEmpty()
                    } else {
                        SplyraLuaCompletionCatalog.findFunctions(null, recv)
                            .firstOrNull { it.returnType.isNotEmpty() }
                            ?.returnType.orEmpty()
                    }
                    if (retType.isNotEmpty()) {
                        variables[varName] = LocalVarInfo(
                            name = varName,
                            inferredType = retType,
                            kind = CompletionItemKind.Variable,
                            doc = retType,
                        )
                        continue
                    }
                }

                // 4d. Literal / expression type inference
                val (inferred, fnParams) = inferExprType(rhs, variables)
                variables[varName] = LocalVarInfo(
                    name = varName,
                    inferredType = inferred,
                    kind = if (inferred == "function") CompletionItemKind.Function else CompletionItemKind.Variable,
                    params = fnParams,
                    doc = inferred,
                )
            }
        }

        return DocumentSymbols(
            variables = variables,
            tableFields = tableFields,
            aliases = aliases,
            localFunctions = localFunctions,
        )
    }

    fun resolveSignatureHelp(fullText: String, cursorLine: Int, cursorCol: Int): SignatureHelpInfo? {
        val cursorOffset = lineColToOffset(fullText, cursorLine, cursorCol)
        if (cursorOffset <= 0 || cursorOffset > fullText.length) return null

        val callCtx = findEnclosingCall(fullText, cursorOffset) ?: return null
        val symbols = analyzeDocument(fullText, cursorLine)

        val candidates = mutableListOf<SignatureCandidate>()
        if (callCtx.ownerName != null) {
            val resolvedType = symbols.resolveTypeFor(callCtx.ownerName) ?: callCtx.ownerName
            val items = SplyraLuaCompletionCatalog.findFunctions(resolvedType, callCtx.functionName)
            for (item in items) {
                candidates.add(
                    SignatureCandidate(
                        label = "${callCtx.functionName}(${item.params.joinToString(", ")})",
                        params = item.params,
                        returnType = item.returnType.ifEmpty { item.detailType },
                        doc = item.doc,
                    ),
                )
            }
            if (candidates.isEmpty()) {
                val fieldMatch = symbols.resolveFieldsFor(callCtx.ownerName)
                    .firstOrNull { it.name == callCtx.functionName && it.type == "function" }
                if (fieldMatch != null) {
                    candidates.add(
                        SignatureCandidate(
                            label = "${fieldMatch.name}(${fieldMatch.params.joinToString(", ")})",
                            params = fieldMatch.params,
                            returnType = "any",
                            doc = "${callCtx.ownerName}.${fieldMatch.name}",
                        ),
                    )
                }
            }
        } else {
            val items = SplyraLuaCompletionCatalog.findFunctions(null, callCtx.functionName)
            for (item in items) {
                candidates.add(
                    SignatureCandidate(
                        label = "${item.name}(${item.params.joinToString(", ")})",
                        params = item.params,
                        returnType = item.returnType.ifEmpty { item.detailType },
                        doc = item.doc,
                    ),
                )
            }
            val localFn = symbols.localFunctions[callCtx.functionName]
            if (localFn != null) {
                candidates.add(
                    SignatureCandidate(
                        label = "${localFn.name}(${localFn.params.joinToString(", ")})",
                        params = localFn.params,
                        returnType = "any",
                        doc = localFn.doc,
                    ),
                )
            }
        }

        if (candidates.isEmpty()) return null
        return SignatureHelpInfo(
            functionName = callCtx.functionName,
            ownerName = callCtx.ownerName,
            activeParamIndex = callCtx.activeParamIndex,
            signatures = candidates,
        )
    }

    private data class EnclosingCall(
        val ownerName: String?,
        val functionName: String,
        val activeParamIndex: Int,
    )

    private fun findEnclosingCall(text: String, cursorOffset: Int): EnclosingCall? {
        var parenDepth = 0
        var braceDepth = 0
        var bracketDepth = 0
        var commasAtCurrentCall = 0

        var i = cursorOffset - 1
        while (i >= 0) {
            val ch = text[i]
            if (ch == '"' || ch == '\'') {
                i = skipStringBackward(text, i, ch)
                continue
            }
            when (ch) {
                ')' -> parenDepth++
                '}' -> braceDepth++
                ']' -> bracketDepth++
                '(' -> {
                    if (parenDepth == 0 && braceDepth == 0 && bracketDepth == 0) {
                        val callee = extractCalleeBeforeParen(text, i) ?: return null
                        return EnclosingCall(callee.first, callee.second, commasAtCurrentCall)
                    }
                    if (parenDepth > 0) parenDepth--
                }
                '{' -> if (braceDepth > 0) braceDepth-- else return null
                '[' -> if (bracketDepth > 0) bracketDepth-- else return null
                ',' -> if (parenDepth == 0 && braceDepth == 0 && bracketDepth == 0) {
                    commasAtCurrentCall++
                }
                '\n' -> {
                    // Stop if we hit a declaration keyword line header outside nested braces
                }
            }
            i--
        }
        return null
    }

    private fun skipStringBackward(text: String, closeIdx: Int, quote: Char): Int {
        var i = closeIdx - 1
        while (i >= 0) {
            if (text[i] == quote) {
                var backslashes = 0
                var k = i - 1
                while (k >= 0 && text[k] == '\\') {
                    backslashes++
                    k--
                }
                if (backslashes % 2 == 0) {
                    return i - 1
                }
            }
            i--
        }
        return -1
    }

    private fun extractCalleeBeforeParen(text: String, openParenIdx: Int): Pair<String?, String>? {
        var end = openParenIdx
        while (end > 0 && text[end - 1].isWhitespace()) end--
        if (end <= 0) return null

        var start = end
        while (start > 0 && (text[start - 1].isLetterOrDigit() || text[start - 1] == '_')) {
            start--
        }
        if (start == end) return null
        val fnName = text.substring(start, end)
        if (fnName in LUA_KEYWORDS) return null

        // Check for optional `function` keyword right before (`function foo(` is declaration, not call)
        val beforeFn = text.substring(0, start).trimEnd()
        if (beforeFn.endsWith("function") &&
            (beforeFn.length == 8 || !beforeFn[beforeFn.length - 9].let { it.isLetterOrDigit() || it == '_' })
        ) {
            return null
        }

        if (start > 0 && (text[start - 1] == '.' || text[start - 1] == ':')) {
            val recvEnd = start - 1
            var recvStart = recvEnd
            while (recvStart > 0 && (text[recvStart - 1].isLetterOrDigit() || text[recvStart - 1] == '_')) {
                recvStart--
            }
            if (recvStart < recvEnd) {
                return text.substring(recvStart, recvEnd) to fnName
            }
        }
        return null to fnName
    }

    private fun resolveReceiverType(
        receiver: String,
        variables: Map<String, LocalVarInfo>,
        aliases: Map<String, String>,
    ): String {
        val seen = HashSet<String>()
        var cur: String? = receiver
        while (cur != null && seen.add(cur)) {
            val v = variables[cur]
            if (v != null && v.inferredType.isNotEmpty() && v.inferredType != "any" && v.inferredType != "table") {
                return v.inferredType
            }
            cur = aliases[cur]
        }
        return receiver
    }

    private fun inferExprType(
        rhs: String,
        variables: Map<String, LocalVarInfo>,
    ): Pair<String, List<String>> {
        val t = rhs.trim()
        return when {
            t.startsWith("\"") || t.startsWith("'") || t.startsWith("[[") -> "string" to emptyList()
            t == "true" || t == "false" -> "boolean" to emptyList()
            t == "nil" -> "nil" to emptyList()
            t.startsWith("{") -> "table" to emptyList()
            t.startsWith("function") -> {
                val pm = Regex("""^function\s*\(([^)]*)\)""").find(t)
                "function" to parseParamList(pm?.groupValues?.get(1).orEmpty())
            }
            t.matches(Regex("""^-?(?:0x[0-9A-Fa-f]+|\d+(?:\.\d+)?)(?:[uU]?[lL]{0,2})?$""")) -> "number" to emptyList()
            t in variables -> variables[t]!!.inferredType to variables[t]!!.params
            else -> "any" to emptyList()
        }
    }

    private fun parseParamList(raw: String): List<String> =
        if (raw.isBlank()) emptyList() else raw.split(',').map { it.trim() }.filter { it.isNotEmpty() }

    private fun lineColToOffset(text: String, targetLine: Int, targetCol: Int): Int {
        var line = 0
        var i = 0
        val n = text.length
        while (line < targetLine && i < n) {
            val nl = text.indexOf('\n', i)
            if (nl < 0) return n
            i = nl + 1
            line++
        }
        return (i + targetCol).coerceIn(0, n)
    }

    private fun stripInlineComment(line: String): String {
        var i = 0
        var quote: Char? = null
        while (i < line.length) {
            val ch = line[i]
            if (quote != null) {
                if (ch == '\\' && i + 1 < line.length) {
                    i += 2
                    continue
                }
                if (ch == quote) quote = null
                i++
                continue
            }
            if (ch == '\'' || ch == '"') {
                quote = ch
                i++
                continue
            }
            if (ch == '-' && i + 1 < line.length && line[i + 1] == '-') {
                return line.substring(0, i)
            }
            i++
        }
        return line
    }

    private fun splitTopLevelComma(s: String): List<String> {
        val res = mutableListOf<String>()
        val sb = StringBuilder()
        var paren = 0
        var brace = 0
        var bracket = 0
        var quote: Char? = null
        var i = 0
        while (i < s.length) {
            val ch = s[i]
            if (quote != null) {
                sb.append(ch)
                if (ch == '\\' && i + 1 < s.length) {
                    sb.append(s[i + 1])
                    i += 2
                    continue
                }
                if (ch == quote) quote = null
                i++
                continue
            }
            when (ch) {
                '\'', '"' -> quote = ch
                '(' -> paren++
                ')' -> if (paren > 0) paren--
                '{' -> brace++
                '}' -> if (brace > 0) brace--
                '[' -> bracket++
                ']' -> if (bracket > 0) bracket--
                ',' -> if (paren == 0 && brace == 0 && bracket == 0) {
                    res.add(sb.toString())
                    sb.clear()
                    i++
                    continue
                }
            }
            sb.append(ch)
            i++
        }
        if (sb.isNotEmpty()) res.add(sb.toString())
        return res
    }

    private fun findTopLevelEquals(s: String): Int {
        var bracket = 0
        var quote: Char? = null
        var i = 0
        while (i < s.length) {
            val ch = s[i]
            if (quote != null) {
                if (ch == '\\' && i + 1 < s.length) {
                    i += 2
                    continue
                }
                if (ch == quote) quote = null
                i++
                continue
            }
            when (ch) {
                '\'', '"' -> quote = ch
                '[' -> bracket++
                ']' -> if (bracket > 0) bracket--
                '=' -> if (bracket == 0) return i
            }
            i++
        }
        return -1
    }

    private fun findMatchingClosingBrace(s: String): Int {
        var depth = 0
        var quote: Char? = null
        var i = 0
        while (i < s.length) {
            val ch = s[i]
            if (quote != null) {
                if (ch == '\\' && i + 1 < s.length) {
                    i += 2
                    continue
                }
                if (ch == quote) quote = null
                i++
                continue
            }
            when (ch) {
                '\'', '"' -> quote = ch
                '{' -> depth++
                '}' -> {
                    depth--
                    if (depth == 0) return i
                }
            }
            i++
        }
        return -1
    }

    private fun findClosingBraceOnLine(line: String, currentDepth: Int): Int? {
        var depth = currentDepth
        var quote: Char? = null
        var i = 0
        while (i < line.length) {
            val ch = line[i]
            if (quote != null) {
                if (ch == '\\' && i + 1 < line.length) {
                    i += 2
                    continue
                }
                if (ch == quote) quote = null
                i++
                continue
            }
            when (ch) {
                '\'', '"' -> quote = ch
                '{' -> depth++
                '}' -> {
                    depth--
                    if (depth <= 0) return i
                }
            }
            i++
        }
        return null
    }

    private fun deltaBraces(line: String): Int {
        var delta = 0
        var quote: Char? = null
        var i = 0
        while (i < line.length) {
            val ch = line[i]
            if (quote != null) {
                if (ch == '\\' && i + 1 < line.length) {
                    i += 2
                    continue
                }
                if (ch == quote) quote = null
                i++
                continue
            }
            when (ch) {
                '\'', '"' -> quote = ch
                '{' -> delta++
                '}' -> delta--
            }
            i++
        }
        return delta
    }

    private val LUA_KEYWORDS = setOf(
        "and", "break", "do", "else", "elseif", "end", "false", "for",
        "function", "goto", "if", "in", "local", "nil", "not", "or",
        "repeat", "return", "then", "true", "until", "while",
    )
}
