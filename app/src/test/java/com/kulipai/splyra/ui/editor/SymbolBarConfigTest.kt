package com.kulipai.splyra.ui.editor

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SymbolBarConfigTest {

    @Test
    fun defaultConfig_hasTwoValidGroupsWithUniqueIds() {
        val cfg = SymbolBarDefaults.defaultConfig()
        assertEquals(2, cfg.groups.size)
        assertEquals(SymbolBarDefaults.DEFAULT_GROUP_ID, cfg.activeGroupId)
        assertEquals(21, cfg.groups[0].items.size)
        assertEquals(17, cfg.groups[1].items.size)

        val groupIds = cfg.groups.map { it.id }.toSet()
        assertEquals(cfg.groups.size, groupIds.size)
        assertTrue(groupIds.contains(cfg.activeGroupId))

        for (g in cfg.groups) {
            val itemIds = g.items.map { it.id }.toSet()
            assertEquals(g.items.size, itemIds.size)
        }
    }

    @Test
    fun jsonCodec_roundTripsSpecialCharactersAndOffsets() {
        val original = SymbolBarConfig(
            activeGroupId = "custom_1",
            groups = listOf(
                SymbolBarGroup(
                    id = "custom_1",
                    name = "自定义 \"A\" \\ B",
                    items = listOf(
                        SymbolBarItem(
                            id = "k1",
                            label = "→",
                            tapAction = SymbolAction(SymbolActionType.INDENT),
                            longPressAction = SymbolAction(SymbolActionType.UNINDENT),
                        ),
                        SymbolBarItem(
                            id = "k2",
                            label = "fn",
                            tapAction = SymbolAction(SymbolActionType.INSERT_TEXT, "function ()\n\treturn \"x\"\nend", 10),
                            longPressAction = SymbolAction(SymbolActionType.INSERT_PAIR, "()"),
                        ),
                    ),
                ),
            ),
        )
        val encoded = SymbolBarJsonCodec.encode(original)
        val decoded = SymbolBarJsonCodec.decode(encoded)
        assertNotNull(decoded)
        assertEquals(original, decoded)
    }

    @Test
    fun jsonCodec_rejectsMalformedOrEmptyConfigs() {
        assertNull(SymbolBarJsonCodec.decode(null))
        assertNull(SymbolBarJsonCodec.decode(""))
        assertNull(SymbolBarJsonCodec.decode("{invalid json"))
        assertNull(SymbolBarJsonCodec.decode("""{"groups":[]}"""))
        assertNull(SymbolBarJsonCodec.decode("""{"version":1}"""))
    }

    @Test
    fun jsonCodec_deduplicatesIdsAndFallbacksUnknownActions() {
        val raw = """
            {
              "activeGroupId": "missing",
              "groups": [
                {
                  "id": "g",
                  "name": "G1",
                  "items": [
                    {"id": "x", "label": "A", "tap": {"type": "UNKNOWN_OP", "text": "a"}, "long": {"type": "BAD"}},
                    {"id": "x", "label": "", "tap": {"type": "INDENT"}},
                    {"id": "x", "label": "B", "tap": {"type": "INDENT"}}
                  ]
                },
                {
                  "id": "g",
                  "name": "G2",
                  "items": []
                }
              ]
            }
        """.trimIndent()
        val decoded = SymbolBarJsonCodec.decode(raw)
        assertNotNull(decoded)
        assertEquals("g", decoded!!.activeGroupId)
        assertEquals(2, decoded.groups.size)
        assertEquals("g_1", decoded.groups[1].id)
        assertEquals(2, decoded.groups[0].items.size)
        assertEquals("x", decoded.groups[0].items[0].id)
        assertEquals("x_1", decoded.groups[0].items[1].id)
        assertEquals(SymbolActionType.INSERT_TEXT, decoded.groups[0].items[0].tapAction.type)
        assertEquals(SymbolActionType.NONE, decoded.groups[0].items[0].longPressAction.type)
    }

    @Test
    fun symbolAction_splitPairAndCursorOffsetEdgeCases() {
        val pair = SymbolAction(SymbolActionType.INSERT_PAIR, "{}")
        assertEquals("{" to "}", pair.splitPair())
        assertEquals(1, pair.resolveCursorOffset())

        val single = SymbolAction(SymbolActionType.INSERT_PAIR, "\"")
        assertEquals("\"" to "\"", single.splitPair())

        val custom = SymbolAction(SymbolActionType.INSERT_TEXT, "require(\"\")", 9)
        assertEquals(9, custom.resolveCursorOffset())

        val outOfBounds = SymbolAction(SymbolActionType.INSERT_TEXT, "abc", 99)
        assertEquals(3, outOfBounds.resolveCursorOffset())
    }

    @Test
    fun executeOnTextField_supportsCoreActionsAndSelectionWrapping() {
        // Insert text with cursor offset
        val r1 = SymbolBarActionExecutor.executeOnTextField(
            TextFieldValue("local x = ", TextRange(10)),
            SymbolAction(SymbolActionType.INSERT_TEXT, "require(\"\")", 9),
        )
        assertEquals("local x = require(\"\")", r1!!.text)
        assertEquals(TextRange(19), r1.selection)

        // Pair wraps selected text
        val r2 = SymbolBarActionExecutor.executeOnTextField(
            TextFieldValue("print hello", TextRange(6, 11)),
            SymbolAction(SymbolActionType.INSERT_PAIR, "()"),
        )
        assertEquals("print (hello)", r2!!.text)
        assertEquals(TextRange(13), r2.selection)

        // Pair with empty selection places cursor inside
        val r3 = SymbolBarActionExecutor.executeOnTextField(
            TextFieldValue("fn", TextRange(2)),
            SymbolAction(SymbolActionType.INSERT_PAIR, "[]"),
        )
        assertEquals("fn[]", r3!!.text)
        assertEquals(TextRange(3), r3.selection)

        // Indent & unindent
        val r4 = SymbolBarActionExecutor.executeOnTextField(
            TextFieldValue("abc", TextRange(0)),
            SymbolAction(SymbolActionType.INDENT),
        )
        assertEquals("    abc", r4!!.text)
        val r5 = SymbolBarActionExecutor.executeOnTextField(
            r4,
            SymbolAction(SymbolActionType.UNINDENT),
        )
        assertEquals("abc", r5!!.text)

        // Cursor navigation & select all
        val r6 = SymbolBarActionExecutor.executeOnTextField(
            TextFieldValue("a\nbcd\ne", TextRange(4)),
            SymbolAction(SymbolActionType.LINE_START),
        )
        assertEquals(TextRange(2), r6!!.selection)

        val r7 = SymbolBarActionExecutor.executeOnTextField(
            r6,
            SymbolAction(SymbolActionType.LINE_END),
        )
        assertEquals(TextRange(5), r7!!.selection)

        val r8 = SymbolBarActionExecutor.executeOnTextField(
            TextFieldValue("a\nbcd\ne", TextRange(3)),
            SymbolAction(SymbolActionType.DELETE_LINE),
        )
        assertEquals("a\ne", r8!!.text)
        assertEquals(TextRange(2), r8.selection)

        val r9 = SymbolBarActionExecutor.executeOnTextField(
            TextFieldValue("hello", TextRange(1)),
            SymbolAction(SymbolActionType.SELECT_ALL),
        )
        assertEquals(TextRange(0, 5), r9!!.selection)

        assertNull(
            SymbolBarActionExecutor.executeOnTextField(
                TextFieldValue("hello", TextRange(0)),
                SymbolAction(SymbolActionType.FORMAT_CODE),
            ),
        )
    }
}
