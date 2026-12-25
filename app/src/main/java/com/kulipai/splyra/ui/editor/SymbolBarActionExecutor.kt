package com.kulipai.splyra.ui.editor

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import io.github.rosemoe.sora.widget.CodeEditor
import io.github.rosemoe.sora.widget.SelectionMovement

object SymbolBarActionExecutor {

    fun executeOnEditor(
        editor: CodeEditor,
        action: SymbolAction,
        fileName: String,
        onFormatCode: () -> Unit = {},
        onAfterEdit: () -> Unit = {},
    ) {
        runCatching {
            when (action.type) {
                SymbolActionType.NONE -> return
                SymbolActionType.INSERT_TEXT -> {
                    if (action.text.isNotEmpty()) {
                        editor.insertText(action.text, action.resolveCursorOffset())
                    }
                }
                SymbolActionType.INSERT_PAIR -> {
                    val (open, close) = action.splitPair()
                    if (open.isEmpty() && close.isEmpty()) return
                    val cursor = editor.cursor
                    if (cursor.isSelected) {
                        val lLine = cursor.leftLine
                        val lCol = cursor.leftColumn
                        val rLine = cursor.rightLine
                        val rCol = cursor.rightColumn
                        val selected = editor.text.subContent(lLine, lCol, rLine, rCol).toString()
                        val wrapped = open + selected + close
                        editor.text.replace(lLine, lCol, rLine, rCol, wrapped)
                        val endPos = editor.text.indexer.getCharPosition(
                            editor.text.getCharIndex(lLine, lCol) + wrapped.length,
                        )
                        editor.setSelection(endPos.line, endPos.column)
                    } else {
                        editor.insertText(open + close, open.length)
                    }
                }
                SymbolActionType.INDENT -> editor.indentOrCommitTab()
                SymbolActionType.UNINDENT -> editor.unindentSelection()
                SymbolActionType.UNDO -> if (editor.canUndo()) editor.undo()
                SymbolActionType.REDO -> if (editor.canRedo()) editor.redo()
                SymbolActionType.CURSOR_LEFT -> editor.moveSelection(SelectionMovement.LEFT)
                SymbolActionType.CURSOR_RIGHT -> editor.moveSelection(SelectionMovement.RIGHT)
                SymbolActionType.CURSOR_UP -> editor.moveSelection(SelectionMovement.UP)
                SymbolActionType.CURSOR_DOWN -> editor.moveSelection(SelectionMovement.DOWN)
                SymbolActionType.LINE_START -> editor.moveSelection(SelectionMovement.LINE_START)
                SymbolActionType.LINE_END -> editor.moveSelection(SelectionMovement.LINE_END)
                SymbolActionType.DUPLICATE_LINE -> editor.duplicateLine()
                SymbolActionType.CUT_LINE -> editor.cutLine()
                SymbolActionType.DELETE_LINE -> deleteSelectedLines(editor)
                SymbolActionType.TOGGLE_COMMENT -> toggleComment(editor, fileName)
                SymbolActionType.NEWLINE_BELOW -> insertNewlineBelow(editor)
                SymbolActionType.FORMAT_CODE -> onFormatCode()
                SymbolActionType.SELECT_ALL -> editor.selectAll()
            }
        }
        onAfterEdit()
    }

    private fun deleteSelectedLines(editor: CodeEditor) {
        val text = editor.text
        val lineCount = text.lineCount
        if (lineCount <= 0) return
        val startLine = editor.cursor.leftLine.coerceIn(0, lineCount - 1)
        val endLine = editor.cursor.rightLine.coerceIn(startLine, lineCount - 1)
        if (endLine < lineCount - 1) {
            text.delete(startLine, 0, endLine + 1, 0)
            editor.setSelection(startLine.coerceIn(0, (text.lineCount - 1).coerceAtLeast(0)), 0)
        } else if (startLine > 0) {
            val prevLineLen = text.getColumnCount(startLine - 1)
            val endCol = text.getColumnCount(endLine)
            text.delete(startLine - 1, prevLineLen, endLine, endCol)
            editor.setSelection(startLine - 1, prevLineLen)
        } else {
            val endCol = text.getColumnCount(0)
            if (endCol > 0) text.delete(0, 0, 0, endCol)
            editor.setSelection(0, 0)
        }
    }

    private fun commentPrefixFor(fileName: String): String {
        val lower = fileName.lowercase()
        return when {
            lower.endsWith(".lua") -> "-- "
            lower.endsWith(".sh") || lower.endsWith(".py") || lower.endsWith(".yml") || lower.endsWith(".yaml") -> "# "
            else -> "// "
        }
    }

    private fun toggleComment(editor: CodeEditor, fileName: String) {
        val text = editor.text
        val lineCount = text.lineCount
        if (lineCount <= 0) return
        val startLine = editor.cursor.leftLine.coerceIn(0, lineCount - 1)
        val endLine = editor.cursor.rightLine.coerceIn(startLine, lineCount - 1)
        val prefix = commentPrefixFor(fileName)
        val barePrefix = prefix.trimEnd()

        val lines = (startLine..endLine).map { text.getLineString(it) }
        val nonBlank = lines.filter { it.isNotBlank() }
        val allCommented = nonBlank.isNotEmpty() && nonBlank.all { it.trimStart().startsWith(barePrefix) }

        text.beginBatchEdit()
        try {
            if (allCommented) {
                for (lineIdx in endLine downTo startLine) {
                    val content = text.getLineString(lineIdx)
                    val firstNonWs = content.indexOfFirst { !it.isWhitespace() }
                    if (firstNonWs < 0) continue
                    val rest = content.substring(firstNonWs)
                    val removeLen = when {
                        rest.startsWith(prefix) -> prefix.length
                        rest.startsWith(barePrefix) -> barePrefix.length
                        else -> 0
                    }
                    if (removeLen > 0) {
                        text.delete(lineIdx, firstNonWs, lineIdx, firstNonWs + removeLen)
                    }
                }
            } else {
                val minIndent = nonBlank.minOfOrNull { line ->
                    line.indexOfFirst { !it.isWhitespace() }.takeIf { it >= 0 } ?: 0
                } ?: 0
                for (lineIdx in endLine downTo startLine) {
                    val content = text.getLineString(lineIdx)
                    if (nonBlank.isNotEmpty() && content.isBlank()) continue
                    val insertCol = minIndent.coerceAtMost(content.length)
                    text.insert(lineIdx, insertCol, prefix)
                }
            }
        } finally {
            text.endBatchEdit()
        }
    }

    private fun insertNewlineBelow(editor: CodeEditor) {
        val text = editor.text
        val lineCount = text.lineCount
        if (lineCount <= 0) return
        val line = editor.cursor.rightLine.coerceIn(0, lineCount - 1)
        val lineText = text.getLineString(line)
        val indent = lineText.takeWhile { it == ' ' || it == '\t' }
        editor.setSelection(line, text.getColumnCount(line))
        val toInsert = "\n$indent"
        editor.insertText(toInsert, toInsert.length)
    }

    /**
     * Pure helper for single/multi-line TextField inputs (e.g., Sandbox Console).
     * Returns null if the action does not apply to a plain text field.
     */
    fun executeOnTextField(value: TextFieldValue, action: SymbolAction): TextFieldValue? {
        val current = value.text
        val start = value.selection.min.coerceIn(0, current.length)
        val end = value.selection.max.coerceIn(start, current.length)
        return when (action.type) {
            SymbolActionType.NONE -> value
            SymbolActionType.INSERT_TEXT -> {
                if (action.text.isEmpty()) return value
                val next = buildString(current.length + action.text.length) {
                    append(current, 0, start)
                    append(action.text)
                    append(current, end, current.length)
                }
                val cursor = (start + action.resolveCursorOffset()).coerceIn(0, next.length)
                TextFieldValue(next, TextRange(cursor))
            }
            SymbolActionType.INSERT_PAIR -> {
                val (open, close) = action.splitPair()
                if (open.isEmpty() && close.isEmpty()) return value
                val selected = current.substring(start, end)
                val inserted = open + selected + close
                val next = buildString(current.length + open.length + close.length) {
                    append(current, 0, start)
                    append(inserted)
                    append(current, end, current.length)
                }
                val cursor = if (selected.isNotEmpty()) {
                    start + inserted.length
                } else {
                    start + open.length
                }
                TextFieldValue(next, TextRange(cursor.coerceIn(0, next.length)))
            }
            SymbolActionType.INDENT -> {
                val indent = "    "
                val next = current.substring(0, start) + indent + current.substring(end)
                TextFieldValue(next, TextRange(start + indent.length))
            }
            SymbolActionType.UNINDENT -> {
                val lineStart = current.lastIndexOf('\n', (start - 1).coerceAtLeast(0)).let {
                    if (start == 0) 0 else if (it < 0) 0 else it + 1
                }
                var remove = 0
                while (remove < 4 && lineStart + remove < current.length && current[lineStart + remove] == ' ') {
                    remove++
                }
                if (remove == 0 && lineStart < current.length && current[lineStart] == '\t') {
                    remove = 1
                }
                if (remove == 0) return value
                val next = current.removeRange(lineStart, lineStart + remove)
                val newStart = (start - remove).coerceAtLeast(lineStart)
                val newEnd = (end - remove).coerceAtLeast(newStart)
                TextFieldValue(next, TextRange(newStart, newEnd))
            }
            SymbolActionType.CURSOR_LEFT -> {
                val target = (start - 1).coerceAtLeast(0)
                value.copy(selection = TextRange(target))
            }
            SymbolActionType.CURSOR_RIGHT -> {
                val target = (end + 1).coerceAtMost(current.length)
                value.copy(selection = TextRange(target))
            }
            SymbolActionType.LINE_START -> {
                val lineStart = if (start == 0) 0 else current.lastIndexOf('\n', start - 1).let { if (it < 0) 0 else it + 1 }
                value.copy(selection = TextRange(lineStart))
            }
            SymbolActionType.LINE_END -> {
                val nl = current.indexOf('\n', end)
                val lineEnd = if (nl < 0) current.length else nl
                value.copy(selection = TextRange(lineEnd))
            }
            SymbolActionType.SELECT_ALL -> value.copy(selection = TextRange(0, current.length))
            SymbolActionType.DELETE_LINE -> {
                val lineStart = if (start == 0) 0 else current.lastIndexOf('\n', start - 1).let { if (it < 0) 0 else it + 1 }
                val nl = current.indexOf('\n', end)
                val lineEnd = if (nl < 0) current.length else nl + 1
                val next = current.removeRange(lineStart, lineEnd)
                val cursor = lineStart.coerceIn(0, next.length)
                TextFieldValue(next, TextRange(cursor))
            }
            SymbolActionType.CURSOR_UP,
            SymbolActionType.CURSOR_DOWN,
            SymbolActionType.UNDO,
            SymbolActionType.REDO,
            SymbolActionType.DUPLICATE_LINE,
            SymbolActionType.CUT_LINE,
            SymbolActionType.TOGGLE_COMMENT,
            SymbolActionType.NEWLINE_BELOW,
            SymbolActionType.FORMAT_CODE,
            -> null
        }
    }
}
