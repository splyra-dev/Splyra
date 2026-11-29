package com.kulipai.splyra.ui.screen.placeholder

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.kulipai.splyra.ui.SplyraAdaptiveTopBar
import top.yukonga.miuix.kmp.basic.BasicComponent
import top.yukonga.miuix.kmp.basic.Card
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.basic.MiuixScrollBehavior
import top.yukonga.miuix.kmp.basic.Scaffold
import top.yukonga.miuix.kmp.basic.SmallTitle
import top.yukonga.miuix.kmp.blur.layerBackdrop
import top.yukonga.miuix.kmp.blur.rememberLayerBackdrop
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.utils.overScrollVertical

@Composable
fun LogsPlaceholderScreen(bottomBarClearance: Dp) {
    PlaceholderTabScreen(
        title = "日志",
        subtitle = "Android/media 会话日志查看与管理",
        sectionTitle = "即将接入的能力",
        items = listOf(
            "会话日志读取" to "通过 SAF Android/media 免 Root 读取各目标包下 splyra_logs/ 会话日志",
            "筛选与检索" to "支持按目标包名、日志级别与关键字快速定位 Hook 输出与 Lua 异常栈",
            "导出与清理" to "一键分享日志文件、批量清理历史会话归档",
        ),
        bottomBarClearance = bottomBarClearance,
    )
}

@Composable
fun SettingsPlaceholderScreen(bottomBarClearance: Dp) {
    PlaceholderTabScreen(
        title = "设置",
        subtitle = "外观、存储通道、权限与备份恢复",
        sectionTitle = "即将接入的能力",
        items = listOf(
            "语言与界面风格" to "切换应用语言，并在融合 / Miuix / Material 风格与深浅色、动态色/粉色主题之间选择",
            "传输目录与权限策略" to "切换 RemoteFile (Tier 1) / Android/media SAF (Tier 2) 与 Root / 免 Root 模式",
            "签名证书与 Stub 模板" to "管理调试/自定义 .jks 证书与 Splyra-stub.apk 独立打包模板",
            "备份、恢复与关于" to "项目配置导出导入、仓库索引、开源许可与版本信息",
        ),
        bottomBarClearance = bottomBarClearance,
    )
}

@Composable
private fun PlaceholderTabScreen(
    title: String,
    subtitle: String,
    sectionTitle: String,
    items: List<Pair<String, String>>,
    bottomBarClearance: Dp,
) {
    val scrollBehavior = MiuixScrollBehavior()
    val listState = rememberLazyListState()
    val isContentScrolled by remember(listState) {
        derivedStateOf { listState.canScrollBackward }
    }
    val surfaceColor = MiuixTheme.colorScheme.surface
    val topBarBackdrop = if (isRuntimeShaderSupported()) {
        rememberLayerBackdrop(backgroundColor = surfaceColor)
    } else {
        null
    }

    Scaffold(
        containerColor = surfaceColor,
        topBar = {
            SplyraAdaptiveTopBar(
                title = title,
                subtitle = subtitle,
                scrollBehavior = scrollBehavior,
                isContentScrolled = isContentScrolled,
                backdrop = topBarBackdrop,
            )
        },
    ) { innerPadding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .let { base -> if (topBarBackdrop != null) base.layerBackdrop(topBarBackdrop) else base },
        ) {
            LazyColumn(
                state = listState,
                modifier = Modifier
                    .fillMaxSize()
                    .overScrollVertical(
                        onOffsetChanged = { scrollBehavior.state.overscrollOffset = it },
                    )
                    .nestedScroll(scrollBehavior.nestedScrollConnection),
                overscrollEffect = null,
                contentPadding = PaddingValues(
                    top = innerPadding.calculateTopPadding() + 8.dp,
                    bottom = innerPadding.calculateBottomPadding() + bottomBarClearance,
                ),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                item(key = "section_title") {
                    SmallTitle(text = sectionTitle)
                }
                item(key = "roadmap_card") {
                    Card(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                        cornerRadius = 18.dp,
                    ) {
                        items.forEachIndexed { index, (itemTitle, itemSummary) ->
                            BasicComponent(
                                title = itemTitle,
                                summary = itemSummary,
                            )
                            if (index < items.lastIndex) {
                                HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                            }
                        }
                    }
                }
            }
        }
    }
}
