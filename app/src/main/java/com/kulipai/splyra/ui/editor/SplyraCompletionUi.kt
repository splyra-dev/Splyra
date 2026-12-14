package com.kulipai.splyra.ui.editor

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.TextView
import io.github.rosemoe.sora.lang.completion.CompletionItemKind
import io.github.rosemoe.sora.widget.component.DefaultCompletionLayout
import io.github.rosemoe.sora.widget.component.EditorCompletionAdapter
import io.github.rosemoe.sora.widget.schemes.EditorColorScheme

class SplyraCompletionLayout : DefaultCompletionLayout() {

    private var cardRoot: LinearLayout? = null
    private var lastBgColor: Int = Color.parseColor("#FFFFFF")
    private var lastStrokeColor: Int = Color.parseColor("#DDE1EB")

    override fun inflate(context: Context): View {
        val view = super.inflate(context)
        val density = context.resources.displayMetrics.density
        val pad = (4 * density).toInt()
        if (view is LinearLayout) {
            cardRoot = view
            view.setPadding(pad, pad, pad, pad)
            view.elevation = 6f * density
            view.clipToOutline = true
        }
        val listView = completionList
        listView.divider = null
        listView.dividerHeight = 0
        listView.selector = ColorDrawable(Color.TRANSPARENT)
        listView.clipToPadding = false
        listView.isVerticalScrollBarEnabled = true
        applyCardBackground(context)
        return view
    }

    override fun onApplyColorScheme(colorScheme: EditorColorScheme) {
        super.onApplyColorScheme(colorScheme)
        lastBgColor = colorScheme.getColor(EditorColorScheme.COMPLETION_WND_BACKGROUND)
        lastStrokeColor = colorScheme.getColor(EditorColorScheme.COMPLETION_WND_CORNER)
        cardRoot?.let { applyCardBackground(it.context) }
    }

    private fun applyCardBackground(context: Context) {
        val root = cardRoot ?: return
        val density = context.resources.displayMetrics.density
        root.background = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = 12f * density
            setColor(lastBgColor)
            setStroke((1f * density).toInt().coerceAtLeast(1), lastStrokeColor)
        }
    }
}

class SplyraCompletionAdapter(
    private val monoTypeface: Typeface,
) : EditorCompletionAdapter() {

    private class RowHolder(
        val container: LinearLayout,
        val badge: TextView,
        val label: TextView,
        val detail: TextView,
    )

    override fun getItemHeight(): Int = dp(38)

    override fun getView(
        position: Int,
        convertView: View?,
        parent: ViewGroup,
        isCurrentCursorPosition: Boolean,
    ): View {
        val ctx = context
        val holder: RowHolder
        val rowView: LinearLayout
        if (convertView is LinearLayout && convertView.tag is RowHolder) {
            rowView = convertView
            holder = convertView.tag as RowHolder
        } else {
            rowView = LinearLayout(ctx).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                layoutParams = ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    itemHeight,
                )
                setPadding(dp(8), dp(4), dp(10), dp(4))
            }

            val badge = TextView(ctx).apply {
                typeface = Typeface.create(monoTypeface, Typeface.BOLD)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                gravity = Gravity.CENTER
                layoutParams = LinearLayout.LayoutParams(dp(22), dp(22)).apply {
                    marginEnd = dp(8)
                }
            }

            val label = TextView(ctx).apply {
                typeface = monoTypeface
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            }

            val detail = TextView(ctx).apply {
                typeface = monoTypeface
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                maxLines = 1
                maxWidth = dp(96)
                ellipsize = TextUtils.TruncateAt.END
                gravity = Gravity.END
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply {
                    marginStart = dp(8)
                }
            }

            rowView.addView(badge)
            rowView.addView(label)
            rowView.addView(detail)
            holder = RowHolder(rowView, badge, label, detail)
            rowView.tag = holder
        }

        val item = getItem(position)
        val kind = item.kind ?: CompletionItemKind.Text
        val typeHint = (item as? SplyraCompletionItem)?.typeHint
            ?: item.detail?.toString().orEmpty()

        val primaryColor = getThemeColor(EditorColorScheme.COMPLETION_WND_TEXT_PRIMARY)
        val secondaryColor = getThemeColor(EditorColorScheme.COMPLETION_WND_TEXT_SECONDARY)
        val selectedBg = getThemeColor(EditorColorScheme.COMPLETION_WND_ITEM_CURRENT)
        val bgColor = getThemeColor(EditorColorScheme.COMPLETION_WND_BACKGROUND)
        val isDarkBg = isDarkColor(bgColor)

        rowView.background = if (isCurrentCursorPosition) {
            GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = 8f * ctx.resources.displayMetrics.density
                setColor(selectedBg)
            }
        } else {
            null
        }

        val (badgeLetter, badgeFg, badgeBg) = badgeStyleFor(kind, isDarkBg)
        holder.badge.text = badgeLetter
        holder.badge.setTextColor(badgeFg)
        holder.badge.background = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = 6f * ctx.resources.displayMetrics.density
            setColor(badgeBg)
        }

        holder.label.text = item.label
        holder.label.setTextColor(primaryColor)

        holder.detail.text = typeHint
        holder.detail.visibility = if (typeHint.isNotEmpty()) View.VISIBLE else View.GONE
        holder.detail.setTextColor(secondaryColor)

        return rowView
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            context.resources.displayMetrics,
        ).toInt()

    private fun isDarkColor(color: Int): Boolean {
        val r = Color.red(color)
        val g = Color.green(color)
        val b = Color.blue(color)
        val luma = 0.299 * r + 0.587 * g + 0.114 * b
        return luma < 128.0
    }

    private data class BadgeStyle(val letter: String, val fg: Int, val bg: Int)

    private fun badgeStyleFor(kind: CompletionItemKind, dark: Boolean): BadgeStyle {
        val accentIndigo = if (dark) Color.parseColor("#93B4FF") else Color.parseColor("#475896")
        val bgIndigo = if (dark) Color.parseColor("#2A354E") else Color.parseColor("#E3E7F4")

        val accentTeal = if (dark) Color.parseColor("#6EE7B7") else Color.parseColor("#1D7A5F")
        val bgTeal = if (dark) Color.parseColor("#1E3A34") else Color.parseColor("#DEF3EB")

        val accentAmber = if (dark) Color.parseColor("#FCD34D") else Color.parseColor("#9A5B13")
        val bgAmber = if (dark) Color.parseColor("#3E321C") else Color.parseColor("#FAF0DB")

        val accentPurple = if (dark) Color.parseColor("#C4B5FD") else Color.parseColor("#6B46C1")
        val bgPurple = if (dark) Color.parseColor("#32294B") else Color.parseColor("#ECE6FA")

        val accentSlate = if (dark) Color.parseColor("#9CA3AF") else Color.parseColor("#4B5563")
        val bgSlate = if (dark) Color.parseColor("#2B2F3A") else Color.parseColor("#E5E7EB")

        return when (kind) {
            CompletionItemKind.Method, CompletionItemKind.Function -> BadgeStyle("F", accentIndigo, bgIndigo)
            CompletionItemKind.Field, CompletionItemKind.Property -> BadgeStyle("F", accentIndigo, bgIndigo)
            CompletionItemKind.Class, CompletionItemKind.Struct -> BadgeStyle("C", accentIndigo, bgIndigo)
            CompletionItemKind.Module -> BadgeStyle("M", accentTeal, bgTeal)
            CompletionItemKind.Variable, CompletionItemKind.Identifier -> BadgeStyle("V", accentTeal, bgTeal)
            CompletionItemKind.Keyword -> BadgeStyle("K", accentPurple, bgPurple)
            CompletionItemKind.Event -> BadgeStyle("E", accentAmber, bgAmber)
            CompletionItemKind.Constant, CompletionItemKind.EnumMember -> BadgeStyle("N", accentAmber, bgAmber)
            CompletionItemKind.File, CompletionItemKind.Folder -> BadgeStyle("P", accentSlate, bgSlate)
            else -> BadgeStyle("T", accentSlate, bgSlate)
        }
    }
}
