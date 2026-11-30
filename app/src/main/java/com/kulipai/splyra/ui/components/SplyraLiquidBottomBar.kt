package com.kulipai.splyra.ui.components

import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.ui.components.liquid.LiquidBottomTab
import com.kulipai.splyra.ui.components.liquid.LiquidBottomTabs
import com.kulipai.splyra.R
import com.kulipai.splyra.ui.navigation.SplyraTab
import com.kyant.backdrop.Backdrop
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
fun SplyraLiquidBottomBar(
    tabs: List<SplyraTab>,
    selectedIndex: Int,
    onSelectIndex: (Int) -> Unit,
    backdrop: Backdrop,
    modifier: Modifier = Modifier,
) {
    val activeColor = MiuixTheme.colorScheme.primary
    val inactiveColor = MiuixTheme.colorScheme.onSurfaceVariantSummary

    LiquidBottomTabs(
        selectedTabIndex = { selectedIndex },
        onTabSelected = onSelectIndex,
        backdrop = backdrop,
        tabsCount = tabs.size,
        accentColor = activeColor,
        modifier = modifier,
    ) {
        tabs.forEachIndexed { index, tab ->
            val selected = index == selectedIndex
            val tint = if (selected) activeColor else inactiveColor
            val tabLabel = stringResource(tab.labelRes)

            LiquidBottomTab(
                onClick = { onSelectIndex(index) },
            ) {
                Icon(
                    imageVector = tab.icon(selected),
                    contentDescription = tabLabel,
                    modifier = Modifier.size(22.dp),
                    tint = tint,
                )
                Text(
                    text = tabLabel,
                    fontSize = 11.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                    color = tint,
                    maxLines = 1,
                )
            }
        }
    }
}

private fun SplyraTab.icon(selected: Boolean): ImageVector = when (this) {
    SplyraTab.HOME -> if (selected) SplyraTabIcons.HomeFilled else SplyraTabIcons.HomeOutlined
    SplyraTab.PROJECTS -> if (selected) SplyraTabIcons.ProjectsFilled else SplyraTabIcons.ProjectsOutlined
    SplyraTab.REPO -> if (selected) SplyraTabIcons.RepoFilled else SplyraTabIcons.RepoOutlined
    SplyraTab.LOGS -> if (selected) SplyraTabIcons.LogsFilled else SplyraTabIcons.LogsOutlined
    SplyraTab.SETTINGS -> if (selected) SplyraTabIcons.SettingsFilled else SplyraTabIcons.SettingsOutlined
}
