package com.kulipai.splyra.ui.editor

import android.content.Context
import android.content.SharedPreferences
import androidx.annotation.StringRes
import com.kulipai.splyra.R
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.UUID

enum class SymbolActionType(
    @StringRes val labelRes: Int,
    val requiresText: Boolean = false,
) {
    NONE(R.string.symbol_action_none),
    INSERT_TEXT(R.string.symbol_action_insert_text, requiresText = true),
    INSERT_PAIR(R.string.symbol_action_insert_pair, requiresText = true),
    INDENT(R.string.symbol_action_indent),
    UNINDENT(R.string.symbol_action_unindent),
    UNDO(R.string.symbol_action_undo),
    REDO(R.string.symbol_action_redo),
    CURSOR_LEFT(R.string.symbol_action_cursor_left),
    CURSOR_RIGHT(R.string.symbol_action_cursor_right),
    CURSOR_UP(R.string.symbol_action_cursor_up),
    CURSOR_DOWN(R.string.symbol_action_cursor_down),
    LINE_START(R.string.symbol_action_line_start),
    LINE_END(R.string.symbol_action_line_end),
    DUPLICATE_LINE(R.string.symbol_action_duplicate_line),
    CUT_LINE(R.string.symbol_action_cut_line),
    DELETE_LINE(R.string.symbol_action_delete_line),
    TOGGLE_COMMENT(R.string.symbol_action_toggle_comment),
    NEWLINE_BELOW(R.string.symbol_action_newline_below),
    FORMAT_CODE(R.string.symbol_action_format_code),
    SELECT_ALL(R.string.symbol_action_select_all),
    ;

    companion object {
        fun fromName(raw: String?): SymbolActionType? =
            entries.firstOrNull { it.name == raw }
    }
}

data class SymbolAction(
    val type: SymbolActionType = SymbolActionType.INSERT_TEXT,
    val text: String = "",
    val cursorOffset: Int = -1,
) {
    fun resolveCursorOffset(actualText: String = text): Int {
        return if (type == SymbolActionType.INSERT_PAIR) {
            actualText.length / 2
        } else if (cursorOffset in 0..actualText.length) {
            cursorOffset
        } else {
            actualText.length
        }
    }

    fun splitPair(raw: String = text): Pair<String, String> {
        if (raw.isEmpty()) return "" to ""
        if (raw.length == 1) return raw to raw
        val mid = raw.length / 2
        return raw.substring(0, mid) to raw.substring(mid)
    }
}

data class SymbolBarItem(
    val id: String,
    val label: String,
    val tapAction: SymbolAction,
    val longPressAction: SymbolAction = SymbolAction(SymbolActionType.NONE),
)

data class SymbolBarGroup(
    val id: String,
    val name: String,
    val items: List<SymbolBarItem>,
)

data class SymbolBarConfig(
    val activeGroupId: String,
    val groups: List<SymbolBarGroup>,
) {
    fun activeGroup(): SymbolBarGroup =
        groups.firstOrNull { it.id == activeGroupId } ?: groups.first()
}

object SymbolBarDefaults {
    const val DEFAULT_GROUP_ID = "default"
    const val EDIT_GROUP_ID = "edit"

    fun defaultLuaGroup(): SymbolBarGroup = SymbolBarGroup(
        id = DEFAULT_GROUP_ID,
        name = "默认",
        items = listOf(
            SymbolBarItem("d_indent", "→", SymbolAction(SymbolActionType.INDENT), SymbolAction(SymbolActionType.UNINDENT)),
            SymbolBarItem("d_paren", "()", SymbolAction(SymbolActionType.INSERT_PAIR, "()"), SymbolAction(SymbolActionType.INSERT_TEXT, "(")),
            SymbolBarItem("d_brace", "{}", SymbolAction(SymbolActionType.INSERT_PAIR, "{}"), SymbolAction(SymbolActionType.INSERT_TEXT, "{")),
            SymbolBarItem("d_bracket", "[]", SymbolAction(SymbolActionType.INSERT_PAIR, "[]"), SymbolAction(SymbolActionType.INSERT_TEXT, "[")),
            SymbolBarItem("d_dquote", "\"\"", SymbolAction(SymbolActionType.INSERT_PAIR, "\"\""), SymbolAction(SymbolActionType.INSERT_TEXT, "\"")),
            SymbolBarItem("d_squote", "''", SymbolAction(SymbolActionType.INSERT_PAIR, "''"), SymbolAction(SymbolActionType.INSERT_TEXT, "'")),
            SymbolBarItem("d_eq", "=", SymbolAction(SymbolActionType.INSERT_TEXT, "="), SymbolAction(SymbolActionType.INSERT_TEXT, "==")),
            SymbolBarItem("d_colon", ":", SymbolAction(SymbolActionType.INSERT_TEXT, ":"), SymbolAction(SymbolActionType.INSERT_TEXT, "::")),
            SymbolBarItem("d_dot", ".", SymbolAction(SymbolActionType.INSERT_TEXT, "."), SymbolAction(SymbolActionType.INSERT_TEXT, "..")),
            SymbolBarItem("d_comma", ",", SymbolAction(SymbolActionType.INSERT_TEXT, ","), SymbolAction(SymbolActionType.INSERT_TEXT, ";")),
            SymbolBarItem("d_under", "_", SymbolAction(SymbolActionType.INSERT_TEXT, "_"), SymbolAction(SymbolActionType.INSERT_TEXT, "~=")),
            SymbolBarItem("d_slash", "/", SymbolAction(SymbolActionType.INSERT_TEXT, "/"), SymbolAction(SymbolActionType.INSERT_TEXT, "\\")),
            SymbolBarItem("d_plus", "+", SymbolAction(SymbolActionType.INSERT_TEXT, "+"), SymbolAction(SymbolActionType.INSERT_TEXT, "-")),
            SymbolBarItem("d_star", "*", SymbolAction(SymbolActionType.INSERT_TEXT, "*"), SymbolAction(SymbolActionType.INSERT_TEXT, "%")),
            SymbolBarItem("d_lt", "<", SymbolAction(SymbolActionType.INSERT_TEXT, "<"), SymbolAction(SymbolActionType.INSERT_TEXT, "<=")),
            SymbolBarItem("d_gt", ">", SymbolAction(SymbolActionType.INSERT_TEXT, ">"), SymbolAction(SymbolActionType.INSERT_TEXT, ">=")),
            SymbolBarItem("d_comment", "--", SymbolAction(SymbolActionType.TOGGLE_COMMENT), SymbolAction(SymbolActionType.INSERT_TEXT, "-- ")),
            SymbolBarItem("d_local", "local", SymbolAction(SymbolActionType.INSERT_TEXT, "local "), SymbolAction(SymbolActionType.INSERT_TEXT, "return ")),
            SymbolBarItem("d_func", "func", SymbolAction(SymbolActionType.INSERT_TEXT, "function ()\n    \nend", 9), SymbolAction(SymbolActionType.INSERT_TEXT, "function ")),
            SymbolBarItem("d_end", "end", SymbolAction(SymbolActionType.INSERT_TEXT, "end"), SymbolAction(SymbolActionType.NEWLINE_BELOW)),
            SymbolBarItem("d_req", "req", SymbolAction(SymbolActionType.INSERT_TEXT, "require(\"\")", 9), SymbolAction(SymbolActionType.INSERT_TEXT, "local  = require(\"\")", 6)),
        ),
    )

    fun defaultEditGroup(): SymbolBarGroup = SymbolBarGroup(
        id = EDIT_GROUP_ID,
        name = "编辑",
        items = listOf(
            SymbolBarItem("e_left", "←", SymbolAction(SymbolActionType.CURSOR_LEFT), SymbolAction(SymbolActionType.LINE_START)),
            SymbolBarItem("e_right", "→", SymbolAction(SymbolActionType.CURSOR_RIGHT), SymbolAction(SymbolActionType.LINE_END)),
            SymbolBarItem("e_up", "↑", SymbolAction(SymbolActionType.CURSOR_UP)),
            SymbolBarItem("e_down", "↓", SymbolAction(SymbolActionType.CURSOR_DOWN)),
            SymbolBarItem("e_home", "⇤", SymbolAction(SymbolActionType.LINE_START)),
            SymbolBarItem("e_end", "⇥", SymbolAction(SymbolActionType.LINE_END)),
            SymbolBarItem("e_undo", "↩", SymbolAction(SymbolActionType.UNDO), SymbolAction(SymbolActionType.REDO)),
            SymbolBarItem("e_redo", "↪", SymbolAction(SymbolActionType.REDO)),
            SymbolBarItem("e_indent", "缩进", SymbolAction(SymbolActionType.INDENT), SymbolAction(SymbolActionType.UNINDENT)),
            SymbolBarItem("e_unindent", "反缩进", SymbolAction(SymbolActionType.UNINDENT)),
            SymbolBarItem("e_comment", "注释", SymbolAction(SymbolActionType.TOGGLE_COMMENT)),
            SymbolBarItem("e_dup", "复制行", SymbolAction(SymbolActionType.DUPLICATE_LINE)),
            SymbolBarItem("e_cut", "剪切行", SymbolAction(SymbolActionType.CUT_LINE)),
            SymbolBarItem("e_del", "删除行", SymbolAction(SymbolActionType.DELETE_LINE)),
            SymbolBarItem("e_newline", "新行", SymbolAction(SymbolActionType.NEWLINE_BELOW)),
            SymbolBarItem("e_fmt", "格式化", SymbolAction(SymbolActionType.FORMAT_CODE)),
            SymbolBarItem("e_all", "全选", SymbolAction(SymbolActionType.SELECT_ALL)),
        ),
    )

    fun defaultConfig(): SymbolBarConfig = SymbolBarConfig(
        activeGroupId = DEFAULT_GROUP_ID,
        groups = listOf(defaultLuaGroup(), defaultEditGroup()),
    )

    fun defaultGroupById(groupId: String): SymbolBarGroup? = when (groupId) {
        DEFAULT_GROUP_ID -> defaultLuaGroup()
        EDIT_GROUP_ID -> defaultEditGroup()
        else -> null
    }

    fun newId(prefix: String = "sym"): String = "${prefix}_${UUID.randomUUID().toString().take(8)}"
}

/**
 * Pure-Kotlin JSON codec for [SymbolBarConfig] (no dependency on Android org.json stubs,
 * safe for both device runtime and JVM unit tests).
 */
object SymbolBarJsonCodec {
    fun encode(config: SymbolBarConfig): String {
        val sb = StringBuilder(1024)
        sb.append("{\"version\":1,\"activeGroupId\":")
        appendJsonString(sb, config.activeGroupId)
        sb.append(",\"groups\":[")
        config.groups.forEachIndexed { gIdx, group ->
            if (gIdx > 0) sb.append(',')
            sb.append("{\"id\":")
            appendJsonString(sb, group.id)
            sb.append(",\"name\":")
            appendJsonString(sb, group.name)
            sb.append(",\"items\":[")
            group.items.forEachIndexed { iIdx, item ->
                if (iIdx > 0) sb.append(',')
                sb.append("{\"id\":")
                appendJsonString(sb, item.id)
                sb.append(",\"label\":")
                appendJsonString(sb, item.label)
                sb.append(",\"tap\":")
                appendAction(sb, item.tapAction)
                sb.append(",\"long\":")
                appendAction(sb, item.longPressAction)
                sb.append('}')
            }
            sb.append("]}")
        }
        sb.append("]}")
        return sb.toString()
    }

    fun decode(raw: String?): SymbolBarConfig? {
        if (raw.isNullOrBlank()) return null
        val parsed = runCatching { Parser(raw).parseValue() }.getOrNull() ?: return null
        val root = parsed as? Map<*, *> ?: return null
        val rawGroups = root["groups"] as? List<*> ?: return null
        val seenGroupIds = HashSet<String>()
        val groups = ArrayList<SymbolBarGroup>(rawGroups.size)

        rawGroups.forEachIndexed { gIdx, gObj ->
            val gMap = gObj as? Map<*, *> ?: return@forEachIndexed
            var gid = (gMap["id"] as? String)?.trim().orEmpty()
            if (gid.isEmpty()) gid = "group_$gIdx"
            if (!seenGroupIds.add(gid)) {
                var suffix = 1
                while (!seenGroupIds.add("${gid}_$suffix")) suffix++
                gid = "${gid}_$suffix"
            }
            val gName = (gMap["name"] as? String)?.trim().orEmpty().ifEmpty { "Group ${gIdx + 1}" }
            val rawItems = gMap["items"] as? List<*> ?: emptyList<Any?>()
            val seenItemIds = HashSet<String>()
            val items = ArrayList<SymbolBarItem>(rawItems.size)
            rawItems.forEachIndexed { iIdx, iObj ->
                val iMap = iObj as? Map<*, *> ?: return@forEachIndexed
                val label = (iMap["label"] as? String).orEmpty()
                if (label.isEmpty()) return@forEachIndexed
                var iid = (iMap["id"] as? String)?.trim().orEmpty()
                if (iid.isEmpty()) iid = "${gid}_item_$iIdx"
                if (!seenItemIds.add(iid)) {
                    var suffix = 1
                    while (!seenItemIds.add("${iid}_$suffix")) suffix++
                    iid = "${iid}_$suffix"
                }
                val tap = parseAction(iMap["tap"] as? Map<*, *>, SymbolActionType.INSERT_TEXT)
                val long = parseAction(iMap["long"] as? Map<*, *>, SymbolActionType.NONE)
                items.add(SymbolBarItem(id = iid, label = label, tapAction = tap, longPressAction = long))
            }
            groups.add(SymbolBarGroup(id = gid, name = gName, items = items))
        }

        if (groups.isEmpty()) return null
        val requestedActive = (root["activeGroupId"] as? String).orEmpty()
        val activeId = if (groups.any { it.id == requestedActive }) requestedActive else groups.first().id
        return SymbolBarConfig(activeGroupId = activeId, groups = groups)
    }

    private fun parseAction(map: Map<*, *>?, fallback: SymbolActionType): SymbolAction {
        if (map == null) return SymbolAction(fallback)
        val type = SymbolActionType.fromName(map["type"] as? String) ?: fallback
        val text = (map["text"] as? String).orEmpty()
        val offset = when (val o = map["cursorOffset"]) {
            is Number -> o.toInt()
            else -> -1
        }
        return SymbolAction(type = type, text = text, cursorOffset = offset)
    }

    private fun appendAction(sb: StringBuilder, action: SymbolAction) {
        sb.append("{\"type\":")
        appendJsonString(sb, action.type.name)
        if (action.text.isNotEmpty() || action.type.requiresText) {
            sb.append(",\"text\":")
            appendJsonString(sb, action.text)
        }
        if (action.cursorOffset >= 0) {
            sb.append(",\"cursorOffset\":").append(action.cursorOffset)
        }
        sb.append('}')
    }

    private fun appendJsonString(sb: StringBuilder, s: String) {
        sb.append('"')
        for (ch in s) {
            when (ch) {
                '"' -> sb.append("\\\"")
                '\\' -> sb.append("\\\\")
                '\b' -> sb.append("\\b")
                '\u000C' -> sb.append("\\f")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                else -> {
                    if (ch.code < 0x20) {
                        sb.append("\\u")
                        sb.append(ch.code.toString(16).padStart(4, '0'))
                    } else {
                        sb.append(ch)
                    }
                }
            }
        }
        sb.append('"')
    }

    private class Parser(private val src: String) {
        private var pos = 0

        private fun skipWs() {
            while (pos < src.length && src[pos].isWhitespace()) pos++
        }

        fun parseValue(): Any? {
            skipWs()
            if (pos >= src.length) error("Unexpected EOF")
            return when (src[pos]) {
                '{' -> parseObject()
                '[' -> parseArray()
                '"' -> parseString()
                't' -> parseLiteral("true", true)
                'f' -> parseLiteral("false", false)
                'n' -> parseLiteral("null", null)
                '-', in '0'..'9' -> parseNumber()
                else -> error("Unexpected char '${src[pos]}' at $pos")
            }
        }

        private fun parseObject(): Map<String, Any?> {
            pos++ // '{'
            val map = LinkedHashMap<String, Any?>()
            skipWs()
            if (pos < src.length && src[pos] == '}') {
                pos++
                return map
            }
            while (true) {
                skipWs()
                if (pos >= src.length || src[pos] != '"') error("Expected string key at $pos")
                val key = parseString()
                skipWs()
                if (pos >= src.length || src[pos] != ':') error("Expected ':' at $pos")
                pos++
                val value = parseValue()
                map[key] = value
                skipWs()
                if (pos >= src.length) error("Unterminated object")
                when (src[pos]) {
                    ',' -> pos++
                    '}' -> {
                        pos++
                        return map
                    }
                    else -> error("Expected ',' or '}' at $pos")
                }
            }
        }

        private fun parseArray(): List<Any?> {
            pos++ // '['
            val list = ArrayList<Any?>()
            skipWs()
            if (pos < src.length && src[pos] == ']') {
                pos++
                return list
            }
            while (true) {
                list.add(parseValue())
                skipWs()
                if (pos >= src.length) error("Unterminated array")
                when (src[pos]) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return list
                    }
                    else -> error("Expected ',' or ']' at $pos")
                }
            }
        }

        private fun parseString(): String {
            pos++ // '"'
            val sb = StringBuilder()
            while (pos < src.length) {
                val ch = src[pos++]
                when (ch) {
                    '"' -> return sb.toString()
                    '\\' -> {
                        if (pos >= src.length) error("Unterminated escape")
                        when (val esc = src[pos++]) {
                            '"' -> sb.append('"')
                            '\\' -> sb.append('\\')
                            '/' -> sb.append('/')
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                if (pos + 4 > src.length) error("Invalid \\u escape")
                                val hex = src.substring(pos, pos + 4)
                                pos += 4
                                sb.append(hex.toInt(16).toChar())
                            }
                            else -> error("Invalid escape '\\$esc'")
                        }
                    }
                    else -> sb.append(ch)
                }
            }
            error("Unterminated string")
        }

        private fun parseLiteral(literal: String, value: Any?): Any? {
            if (!src.startsWith(literal, pos)) error("Expected $literal at $pos")
            pos += literal.length
            return value
        }

        private fun parseNumber(): Number {
            val start = pos
            if (src[pos] == '-') pos++
            if (pos >= src.length || !src[pos].isDigit()) error("Invalid number at $start")
            while (pos < src.length && src[pos].isDigit()) pos++
            var isFloat = false
            if (pos < src.length && src[pos] == '.') {
                isFloat = true
                pos++
                if (pos >= src.length || !src[pos].isDigit()) error("Invalid fraction at $pos")
                while (pos < src.length && src[pos].isDigit()) pos++
            }
            if (pos < src.length && (src[pos] == 'e' || src[pos] == 'E')) {
                isFloat = true
                pos++
                if (pos < src.length && (src[pos] == '+' || src[pos] == '-')) pos++
                if (pos >= src.length || !src[pos].isDigit()) error("Invalid exponent at $pos")
                while (pos < src.length && src[pos].isDigit()) pos++
            }
            val token = src.substring(start, pos)
            return if (isFloat) token.toDouble() else token.toLong()
        }
    }
}

object SymbolBarRepository {
    private const val PREFS_NAME = "splyra_editor_prefs"
    private const val KEY_CONFIG = "custom_symbol_bar_v1"

    @Volatile
    private var initialized = false

    private val _state = MutableStateFlow(SymbolBarDefaults.defaultConfig())
    val state: StateFlow<SymbolBarConfig> = _state.asStateFlow()

    private fun prefs(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun init(context: Context) {
        if (initialized) return
        synchronized(this) {
            if (initialized) return
            val raw = prefs(context).getString(KEY_CONFIG, null)
            _state.value = SymbolBarJsonCodec.decode(raw) ?: SymbolBarDefaults.defaultConfig()
            initialized = true
        }
    }

    fun current(context: Context): SymbolBarConfig {
        init(context)
        return _state.value
    }

    fun save(context: Context, config: SymbolBarConfig) {
        init(context)
        val safeConfig = if (config.groups.isEmpty()) {
            SymbolBarDefaults.defaultConfig()
        } else if (config.groups.any { it.id == config.activeGroupId }) {
            config
        } else {
            config.copy(activeGroupId = config.groups.first().id)
        }
        _state.value = safeConfig
        prefs(context).edit()
            .putString(KEY_CONFIG, SymbolBarJsonCodec.encode(safeConfig))
            .apply()
    }

    fun setActiveGroup(context: Context, groupId: String) {
        val cur = current(context)
        if (cur.activeGroupId == groupId) return
        if (cur.groups.none { it.id == groupId }) return
        save(context, cur.copy(activeGroupId = groupId))
    }

    fun resetAll(context: Context) {
        save(context, SymbolBarDefaults.defaultConfig())
    }

    fun resetGroup(context: Context, groupId: String) {
        val cur = current(context)
        val defaultGroup = SymbolBarDefaults.defaultGroupById(groupId) ?: SymbolBarDefaults.defaultLuaGroup()
        val updatedGroups = cur.groups.map { g ->
            if (g.id == groupId) defaultGroup.copy(id = g.id, name = if (SymbolBarDefaults.defaultGroupById(groupId) != null) defaultGroup.name else g.name)
            else g
        }
        save(context, cur.copy(groups = updatedGroups))
    }

    fun exportJson(context: Context): String = SymbolBarJsonCodec.encode(current(context))

    fun importJson(context: Context, raw: String): Boolean {
        val decoded = SymbolBarJsonCodec.decode(raw) ?: return false
        save(context, decoded)
        return true
    }
}
