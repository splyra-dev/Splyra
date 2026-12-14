package com.kulipai.splyra.ui.editor

import com.kulipai.splyra.runtime.HostSandboxNative
import io.github.rosemoe.sora.lang.diagnostic.DiagnosticDetail
import io.github.rosemoe.sora.lang.diagnostic.DiagnosticRegion

data class LuaSyntaxIssue(
    val line: Int,
    val startOffset: Int,
    val endOffset: Int,
    val message: String,
    val rawError: String,
)

object LuaSyntaxChecker {

    private val LUAJIT_LINE_ERR = Regex("""^(?:\[string\s+"[^"]+"\]|[^:\n]+):(\d+):\s*(.+)$""")

    fun check(
        code: String,
        nativeChecker: ((ByteArray) -> ByteArray?)? = defaultNativeChecker(),
    ): LuaSyntaxIssue? {
        if (code.isBlank()) return null

        if (nativeChecker != null) {
            val rawBytes = runCatching {
                nativeChecker(code.toByteArray(Charsets.UTF_8))
            }.getOrNull()
            return if (rawBytes == null || rawBytes.isEmpty()) {
                null
            } else {
                parseLuaJitError(code, rawBytes.toString(Charsets.UTF_8))
            }
        }

        return checkFallbackKotlin(code)
    }

    private fun defaultNativeChecker(): ((ByteArray) -> ByteArray?)? {
        if (!HostSandboxNative.ensureLoaded()) return null
        return { bytes -> HostSandboxNative.nativeCheckLuaSyntax(bytes) }
    }

    fun parseLuaJitError(code: String, rawError: String): LuaSyntaxIssue {
        val trimmed = rawError.trim().ifEmpty { "syntax error" }
        val firstLine = trimmed.lineSequence().firstOrNull().orEmpty().trim()
        val m = LUAJIT_LINE_ERR.find(firstLine)
        val parsedLine = m?.groupValues?.get(1)?.toIntOrNull()?.coerceAtLeast(1) ?: 1
        val message = m?.groupValues?.get(2)?.trim()?.ifEmpty { trimmed } ?: trimmed
        val (startOffset, endOffset) = lineCharRange(code, parsedLine)
        return LuaSyntaxIssue(
            line = parsedLine,
            startOffset = startOffset,
            endOffset = endOffset,
            message = message,
            rawError = trimmed,
        )
    }

    fun toDiagnosticRegion(issue: LuaSyntaxIssue): DiagnosticRegion {
        val start = issue.startOffset.coerceAtLeast(0)
        val end = issue.endOffset.coerceAtLeast(start)
        return DiagnosticRegion(
            start,
            end,
            DiagnosticRegion.SEVERITY_ERROR,
            0L,
            DiagnosticDetail(
                briefMessage = "L${issue.line}: ${issue.message}",
                detailedMessage = issue.rawError,
            ),
        )
    }

    fun lineCharRange(code: String, oneBasedLine: Int): Pair<Int, Int> {
        if (code.isEmpty()) return 0 to 0
        var line = 1
        var lineStart = 0
        val len = code.length

        while (line < oneBasedLine && lineStart < len) {
            val nl = code.indexOf('\n', lineStart)
            if (nl < 0) {
                lineStart = len
                break
            }
            lineStart = nl + 1
            line++
        }

        if (lineStart >= len) {
            val lastNl = code.lastIndexOf('\n')
            val fallbackStart = if (lastNl >= 0) (lastNl + 1).coerceAtMost(len) else 0
            val fallbackEnd = len
            return if (fallbackStart < fallbackEnd) fallbackStart to fallbackEnd else (len - 1).coerceAtLeast(0) to len
        }

        var lineEnd = code.indexOf('\n', lineStart)
        if (lineEnd < 0) lineEnd = len
        if (lineEnd > lineStart && code[lineEnd - 1] == '\r') {
            lineEnd--
        }

        var trimmedStart = lineStart
        while (trimmedStart < lineEnd && (code[trimmedStart] == ' ' || code[trimmedStart] == '\t')) {
            trimmedStart++
        }
        var trimmedEnd = lineEnd
        while (trimmedEnd > trimmedStart && (code[trimmedEnd - 1] == ' ' || code[trimmedEnd - 1] == '\t')) {
            trimmedEnd--
        }

        if (trimmedStart < trimmedEnd) {
            return trimmedStart to trimmedEnd
        }
        if (lineStart < lineEnd) {
            return lineStart to lineEnd
        }
        return lineStart to (lineStart + 1).coerceAtMost(len)
    }

    /**
     * Pure-Kotlin structural fallback used only when libsplyra.so is unavailable (e.g. JVM unit tests).
     */
    internal fun checkFallbackKotlin(code: String): LuaSyntaxIssue? {
        data class OpenToken(val symbol: String, val line: Int)
        val stack = ArrayDeque<OpenToken>()
        var i = 0
        var line = 1
        val n = code.length

        fun matchLongBracketEquals(pos: Int): Int? {
            if (pos >= n || code[pos] != '[') return null
            var eq = 0
            var j = pos + 1
            while (j < n && code[j] == '=') {
                eq++
                j++
            }
            return if (j < n && code[j] == '[') eq else null
        }

        fun findClosingLongBracket(startPos: Int, eqCount: Int): Int? {
            var p = startPos
            while (p < n) {
                val ch = code[p]
                if (ch == '\n') line++
                if (ch == ']') {
                    var k = p + 1
                    var matched = 0
                    while (matched < eqCount && k < n && code[k] == '=') {
                        matched++
                        k++
                    }
                    if (matched == eqCount && k < n && code[k] == ']') {
                        return k + 1
                    }
                }
                p++
            }
            return null
        }

        while (i < n) {
            val ch = code[i]
            if (ch == '\n') {
                line++
                i++
                continue
            }
            // Comment
            if (ch == '-' && i + 1 < n && code[i + 1] == '-') {
                val longEq = if (i + 2 < n) matchLongBracketEquals(i + 2) else null
                if (longEq != null) {
                    val endPos = findClosingLongBracket(i + 4 + longEq, longEq)
                    if (endPos == null) {
                        val (s, e) = lineCharRange(code, line)
                        return LuaSyntaxIssue(line, s, e, "unfinished long comment near <eof>", "unfinished long comment near <eof>")
                    }
                    i = endPos
                } else {
                    val nl = code.indexOf('\n', i + 2)
                    i = if (nl < 0) n else nl
                }
                continue
            }
            // Long string
            val longStrEq = matchLongBracketEquals(i)
            if (longStrEq != null) {
                val openLine = line
                val endPos = findClosingLongBracket(i + 2 + longStrEq, longStrEq)
                if (endPos == null) {
                    val (s, e) = lineCharRange(code, openLine)
                    return LuaSyntaxIssue(openLine, s, e, "unfinished long string near <eof>", "unfinished long string near <eof>")
                }
                i = endPos
                continue
            }
            // Short string
            if (ch == '\'' || ch == '"') {
                val quote = ch
                val openLine = line
                i++
                var closed = false
                while (i < n) {
                    val c = code[i]
                    if (c == '\n') break
                    if (c == '\\' && i + 1 < n) {
                        if (code[i + 1] == '\n') line++
                        i += 2
                        continue
                    }
                    if (c == quote) {
                        closed = true
                        i++
                        break
                    }
                    i++
                }
                if (!closed) {
                    val (s, e) = lineCharRange(code, openLine)
                    return LuaSyntaxIssue(openLine, s, e, "unfinished string near <eof>", "unfinished string near <eof>")
                }
                continue
            }
            // Brackets
            if (ch == '(' || ch == '[' || ch == '{') {
                stack.addLast(OpenToken(ch.toString(), line))
                i++
                continue
            }
            if (ch == ')' || ch == ']' || ch == '}') {
                val expected = when (ch) {
                    ')' -> "("
                    ']' -> "["
                    else -> "{"
                }
                val top = stack.lastOrNull()
                if (top == null || top.symbol != expected) {
                    val (s, e) = lineCharRange(code, line)
                    val msg = "unexpected symbol near '$ch'"
                    return LuaSyntaxIssue(line, s, e, msg, "L$line: $msg")
                }
                stack.removeLast()
                i++
                continue
            }
            // Word tokens (simple block check)
            if (ch.isLetter() || ch == '_') {
                val start = i
                while (i < n && (code[i].isLetterOrDigit() || code[i] == '_')) i++
                val word = code.substring(start, i)
                when (word) {
                    "function", "if", "for", "while", "repeat" -> stack.addLast(OpenToken(word, line))
                    "end" -> {
                        val top = stack.lastOrNull()
                        if (top == null || top.symbol !in setOf("function", "if", "for", "while")) {
                            val (s, e) = lineCharRange(code, line)
                            val msg = "<eof> expected near 'end'"
                            return LuaSyntaxIssue(line, s, e, msg, "L$line: $msg")
                        }
                        stack.removeLast()
                    }
                    "until" -> {
                        val top = stack.lastOrNull()
                        if (top == null || top.symbol != "repeat") {
                            val (s, e) = lineCharRange(code, line)
                            val msg = "unexpected symbol near 'until'"
                            return LuaSyntaxIssue(line, s, e, msg, "L$line: $msg")
                        }
                        stack.removeLast()
                    }
                }
                continue
            }
            i++
        }

        if (stack.isNotEmpty()) {
            val unclosed = stack.last()
            val closer = when (unclosed.symbol) {
                "(" -> ")"
                "[" -> "]"
                "{" -> "}"
                "repeat" -> "until"
                else -> "end"
            }
            val (s, e) = lineCharRange(code, line)
            val msg = "'$closer' expected (to close '${unclosed.symbol}' at line ${unclosed.line})"
            return LuaSyntaxIssue(line, s, e, msg, "L$line: $msg")
        }
        return null
    }
}
