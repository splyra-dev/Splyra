package com.kulipai.splyra.ui.components

import androidx.compose.foundation.layout.BoxScope
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.vector.ImageVector
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.blur.Backdrop
import top.yukonga.miuix.kmp.glass.GlassPopup
import top.yukonga.miuix.kmp.glass.GlassPopupDefaults
import top.yukonga.miuix.kmp.glass.GlassPopupItem
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme

data class GlassMenuItem(
    val id: String,
    val label: String,
    val icon: ImageVector? = null,
    val summary: String? = null,
    val enabled: Boolean = true,
    val selected: Boolean = false,
    val destructive: Boolean = false,
    val showDividerBefore: Boolean = false,
    val onClick: () -> Unit,
)

@Stable
class GlassMenuState {
    var visible by mutableStateOf(false)
        private set
    var anchorBounds by mutableStateOf(Rect.Zero)
        private set
    var horizontalAlignment by mutableStateOf(Alignment.End)
        private set
    var items by mutableStateOf<List<GlassMenuItem>>(emptyList())
        private set

    fun open(
        anchorBounds: Rect,
        items: List<GlassMenuItem>,
        horizontalAlignment: Alignment.Horizontal = Alignment.End,
    ) {
        if (items.isEmpty()) return
        this.anchorBounds = anchorBounds
        this.items = items
        this.horizontalAlignment = horizontalAlignment
        this.visible = true
    }

    fun dismiss() {
        visible = false
    }
}

@Composable
fun rememberGlassMenuState(): GlassMenuState = remember { GlassMenuState() }

@Composable
fun BoxScope.SplyraGlassMenuHost(
    state: GlassMenuState,
    backdrop: Backdrop?,
) {
    val glassMaterial = if (isRuntimeShaderSupported() && backdrop != null) {
        GlassPopupDefaults.material()
    } else {
        null
    }
    val visuals = GlassPopupDefaults.visuals(material = glassMaterial)
    val errorColor = MiuixTheme.colorScheme.error
    val defaultColor = MiuixTheme.colorScheme.onSurfaceContainer

    GlassPopup(
        show = state.visible,
        onDismissRequest = { state.dismiss() },
        anchorBounds = state.anchorBounds,
        backdrop = if (isRuntimeShaderSupported()) backdrop else null,
        horizontalAlignment = state.horizontalAlignment,
        visuals = visuals,
    ) {
        state.items.forEachIndexed { index, item ->
            if (item.showDividerBefore && index > 0) {
                HorizontalDivider()
            }
            GlassPopupItem(
                text = item.label,
                icon = item.icon,
                summary = item.summary,
                enabled = item.enabled,
                selected = item.selected,
                contentColor = if (item.destructive) errorColor else defaultColor,
                onClick = {
                    state.dismiss()
                    item.onClick()
                },
            )
        }
    }
}
