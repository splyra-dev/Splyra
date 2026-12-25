package com.kulipai.splyra.ui.editor

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
fun QuickSymbolBar(
    config: SymbolBarConfig,
    onAction: (SymbolAction) -> Unit,
    onOpenCustomizer: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    val haptic = LocalHapticFeedback.current
    val activeGroup = config.activeGroup()

    LazyRow(
        modifier = modifier
            .fillMaxWidth()
            .height(44.dp)
            .background(colors.surfaceContainer),
        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        items(activeGroup.items, key = { "${activeGroup.id}_${it.id}" }) { item ->
            SymbolKeyButton(
                item = item,
                modifier = Modifier.fillMaxHeight(),
                onTap = { onAction(item.tapAction) },
                onLongPress = {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    onAction(item.longPressAction)
                },
            )
        }
        item(key = "__customize__") {
            CustomizeKeyButton(
                modifier = Modifier.fillMaxHeight(),
                onClick = onOpenCustomizer,
            )
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SymbolKeyButton(
    item: SymbolBarItem,
    modifier: Modifier = Modifier,
    onTap: () -> Unit,
    onLongPress: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val hasLongPress = item.longPressAction.type != SymbolActionType.NONE
    val hintText = remember(item.longPressAction) {
        when {
            !hasLongPress -> null
            item.longPressAction.type == SymbolActionType.INSERT_TEXT &&
                item.longPressAction.text.length in 1..2 &&
                item.longPressAction.text.none { it.isWhitespace() } -> item.longPressAction.text
            else -> null
        }
    }

    Box(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .background(colors.surfaceContainerHighest)
            .focusProperties { canFocus = false }
            .combinedClickable(
                onClick = onTap,
                onLongClick = if (hasLongPress) onLongPress else null,
            )
            .padding(horizontal = 11.dp),
        contentAlignment = Alignment.Center,
    ) {
        if (hintText != null) {
            Text(
                text = hintText,
                fontSize = 8.sp,
                lineHeight = 8.sp,
                fontFamily = FontFamily.Monospace,
                color = colors.onSurfaceVariantSummary.copy(alpha = 0.58f),
                maxLines = 1,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(top = 2.dp, end = 2.dp),
            )
        } else if (hasLongPress) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(top = 4.dp, end = 4.dp)
                    .size(3.5.dp)
                    .clip(CircleShape)
                    .background(colors.primary.copy(alpha = 0.55f)),
            )
        }

        Text(
            text = item.label,
            fontSize = 13.sp,
            fontFamily = FontFamily.Monospace,
            fontWeight = FontWeight.Medium,
            color = colors.onSurfaceContainer,
            maxLines = 1,
            overflow = TextOverflow.Clip,
        )
    }
}

@Composable
private fun CustomizeKeyButton(
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .background(colors.surfaceContainerHighest.copy(alpha = 0.72f))
            .focusProperties { canFocus = false }
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = "···",
            fontSize = 15.sp,
            fontWeight = FontWeight.Bold,
            color = colors.primary,
            maxLines = 1,
        )
    }
}
