package com.kulipai.splyra.ui.editor

import org.json.JSONArray
import org.json.JSONObject

object CodeFormatter {

    fun formatCode(fileName: String, source: String): Result<String> = runCatching {
        when (fileName.substringAfterLast('.', "").lowercase()) {
            "json" -> formatJson(source)
            "lua" -> formatLua(source)
            else -> throw IllegalArgumentException("当前仅支持 .lua 与 .json 文件格式化")
        }
    }

    private fun formatJson(source: String): String {
        val trimmed = source.trim()
        if (trimmed.isEmpty()) return ""
        return when {
            trimmed.startsWith("[") -> JSONArray(trimmed).toString(2) + "\n"
            else -> JSONObject(trimmed).toString(2) + "\n"
        }
    }

    private fun formatLua(source: String): String {
        val lines = source.replace("\r\n", "\n").replace("\r", "\n").split('\n')
        val out = ArrayList<String>(lines.size)
        var indent = 0
        val indentUnit = "    "
        var inLongComment = false

        for (rawLine in lines) {
            val trimmed = rawLine.trim()
            if (trimmed.isEmpty()) {
                out.add("")
                continue
            }

            if (inLongComment) {
                out.add(rawLine.trimEnd())
                if (trimmed.contains("]]")) inLongComment = false
                continue
            }
            if (trimmed.startsWith("--[[") && !trimmed.contains("]]")) {
                out.add(indentUnit.repeat(indent) + trimmed)
                inLongComment = true
                continue
            }

            val codeOnly = stripLuaStringsAndComments(trimmed)

            val leadsWithCloser =
                Regex("""^(end|until)\b""").containsMatchIn(codeOnly) ||
                    Regex("""^(else|elseif)\b""").containsMatchIn(codeOnly) ||
                    codeOnly.startsWith("}")

            if (leadsWithCloser && indent > 0) {
                indent--
            }

            out.add(indentUnit.repeat(indent) + trimmed)

            val opens = countLuaOpeners(codeOnly)
            val closes = countLuaClosers(codeOnly)
            val delta = opens - closes + if (leadsWithCloser) 1 else 0
            indent = (indent + delta).coerceAtLeast(0)
        }

        val joined = out.joinToString("\n").trimEnd('\n')
        return if (joined.isEmpty()) "" else "$joined\n"
    }

    private fun stripLuaStringsAndComments(line: String): String {
        val sb = StringBuilder(line.length)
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
            if (ch == '-' && i + 1 < line.length && line[i + 1] == '-') {
                break
            }
            if (ch == '\'' || ch == '"') {
                quote = ch
                sb.append(' ')
                i++
                continue
            }
            sb.append(ch)
            i++
        }
        return sb.toString().trim()
    }

    private fun countLuaOpeners(code: String): Int {
        var count = 0
        count += Regex("""\bfunction\b""").findAll(code).count()
        count += Regex("""\bthen\b""").findAll(code).count()
        count += Regex("""\bdo\b""").findAll(code).count()
        count += Regex("""\brepeat\b""").findAll(code).count()
        count += code.count { it == '{' }
        return count
    }

    private fun countLuaClosers(code: String): Int {
        var count = 0
        count += Regex("""\bend\b""").findAll(code).count()
        count += Regex("""\buntil\b""").findAll(code).count()
        count += code.count { it == '}' }
        return count
    }
}
