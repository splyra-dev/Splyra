package com.kulipai.splyra.ui.screen.home

import android.net.Uri
import android.os.Build
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.BuildConfig
import com.kulipai.splyra.ui.SplyraAdaptiveTopBar
import com.kulipai.splyra.ui.theme.LocalSplyraDynamicColorActive
import com.kyant.shapes.Capsule
import io.github.libxposed.service.XposedService
import top.yukonga.miuix.kmp.basic.BasicComponent
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.Card
import top.yukonga.miuix.kmp.basic.CardDefaults
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.MiuixScrollBehavior
import top.yukonga.miuix.kmp.basic.Scaffold
import top.yukonga.miuix.kmp.basic.SmallTitle
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.basic.TextButton
import top.yukonga.miuix.kmp.blur.layerBackdrop
import top.yukonga.miuix.kmp.blur.rememberLayerBackdrop
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Check
import top.yukonga.miuix.kmp.icon.extended.Close2
import top.yukonga.miuix.kmp.icon.extended.Refresh
import top.yukonga.miuix.kmp.icon.extended.Unlock
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.utils.PressFeedbackType
import top.yukonga.miuix.kmp.utils.overScrollVertical

private data class HomeServiceSnapshot(
    val bound: Boolean,
    val frameworkName: String,
    val frameworkVersion: String,
    val apiVersion: Int,
    val hasRemote: Boolean,
    val remoteFileCount: Int?,
    val scopeList: List<String>,
)

@Composable
fun HomeScreen(
    lsposedService: XposedService?,
    mediaTreeUri: Uri?,
    safMessage: String?,
    nativeBanner: String,
    refreshTick: Int,
    bottomBarClearance: Dp,
    onRefresh: () -> Unit,
    onAuthorizeMedia: () -> Unit,
    onClearMediaAuth: () -> Unit,
) {
    val snapshot = remember(lsposedService, refreshTick) {
        if (lsposedService == null) {
            HomeServiceSnapshot(
                bound = false,
                frameworkName = "",
                frameworkVersion = "",
                apiVersion = 0,
                hasRemote = false,
                remoteFileCount = null,
                scopeList = emptyList(),
            )
        } else {
            val props = runCatching { lsposedService.frameworkProperties }.getOrDefault(0L)
            val hasRemote = (props and XposedService.PROP_CAP_REMOTE) != 0L
            val remoteCount = if (hasRemote) {
                runCatching { lsposedService.listRemoteFiles().size }.getOrNull()
            } else {
                null
            }
            val scopeList = runCatching { lsposedService.scope.toList().sorted() }.getOrDefault(emptyList())
            val fwName = runCatching { lsposedService.frameworkName }.getOrDefault("LSPosed")
            val fwVer = runCatching { lsposedService.frameworkVersion }.getOrDefault("")
            val apiVer = runCatching { lsposedService.apiVersion }.getOrDefault(102)
            HomeServiceSnapshot(
                bound = true,
                frameworkName = fwName,
                frameworkVersion = fwVer,
                apiVersion = apiVer,
                hasRemote = hasRemote,
                remoteFileCount = remoteCount,
                scopeList = scopeList,
            )
        }
    }

    var scopeExpanded by rememberSaveable { mutableStateOf(false) }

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

    val isDynamicActive = LocalSplyraDynamicColorActive.current
    val nativeReady = !nativeBanner.startsWith("Unavailable", ignoreCase = true) &&
        !nativeBanner.contains("failed", ignoreCase = true)
    val primaryAbi = remember { Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a" }

    Scaffold(
        containerColor = surfaceColor,
        topBar = {
            SplyraAdaptiveTopBar(
                title = "Splyra",
                subtitle = "LuaJIT Hook Workspace",
                scrollBehavior = scrollBehavior,
                isContentScrolled = isContentScrolled,
                backdrop = topBarBackdrop,
                actionIcon = MiuixIcons.Refresh,
                actionContentDescription = "刷新状态",
                onActionClick = onRefresh,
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
                item(key = "hero") {
                    HeroActivationCard(
                        snapshot = snapshot,
                        hasMediaAuth = mediaTreeUri != null,
                        onClick = onRefresh,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }

                item(key = "metrics") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        MetricCard(
                            value = snapshot.scopeList.size.toString(),
                            title = "已启用作用域",
                            subtitle = if (snapshot.bound) {
                                "RemoteFile ${if (snapshot.hasRemote) "可用" else "不可用"}"
                            } else {
                                "点击查看状态"
                            },
                            onClick = { scopeExpanded = !scopeExpanded },
                            modifier = Modifier.weight(1f),
                        )
                        MetricCard(
                            value = if (nativeReady) "LuaJIT" else "异常",
                            title = "Zig + LuaJIT",
                            subtitle = "$primaryAbi · ${if (nativeReady) "引擎就绪" else "加载失败"}",
                            onClick = onRefresh,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }

                item(key = "scope_expandable") {
                    AnimatedVisibility(
                        visible = scopeExpanded,
                        enter = expandVertically() + fadeIn(),
                        exit = shrinkVertically() + fadeOut(),
                    ) {
                        ScopeDetailCard(
                            snapshot = snapshot,
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                    }
                }

                item(key = "transport_title") {
                    SmallTitle(text = "运行通道")
                }

                item(key = "transport_card") {
                    TransportCard(
                        snapshot = snapshot,
                        mediaTreeUri = mediaTreeUri,
                        safMessage = safMessage,
                        onAuthorizeMedia = onAuthorizeMedia,
                        onClearMediaAuth = onClearMediaAuth,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }

                item(key = "env_title") {
                    SmallTitle(text = "版本与环境")
                }

                item(key = "env_card") {
                    EnvironmentInfoCard(
                        snapshot = snapshot,
                        nativeBanner = nativeBanner,
                        isDynamicActive = isDynamicActive,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun HeroActivationCard(
    snapshot: HomeServiceSnapshot,
    hasMediaAuth: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    val containerColor: Color
    val contentColor: Color
    val statusIcon: ImageVector
    val title: String
    val badge: String
    val subtitle: String

    when {
        snapshot.bound -> {
            containerColor = colors.primary
            contentColor = colors.onPrimary
            statusIcon = MiuixIcons.Basic.Check
            title = "已激活"
            badge = "${snapshot.frameworkName} · API ${snapshot.apiVersion}"
            subtitle = buildString {
                if (snapshot.frameworkVersion.isNotBlank()) {
                    append(snapshot.frameworkVersion)
                    append(" · ")
                }
                append("作用域 ${snapshot.scopeList.size} 个应用")
            }
        }

        hasMediaAuth -> {
            containerColor = colors.tertiaryContainer
            contentColor = colors.onTertiaryContainer
            statusIcon = MiuixIcons.Unlock
            title = "免 Root 通道就绪"
            badge = "SAF Tier 2"
            subtitle = "Android/media 已授权 · 可直接推送脚本与读取日志"
        }

        else -> {
            containerColor = colors.errorContainer
            contentColor = colors.onErrorContainer
            statusIcon = MiuixIcons.Close2
            title = "未激活"
            badge = "待配置"
            subtitle = "请在 LSPosed 启用 Splyra 模块，或授权下方 Android/media 通道"
        }
    }

    Card(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 20.dp,
        colors = CardDefaults.defaultColors(color = containerColor, contentColor = contentColor),
        pressFeedbackType = PressFeedbackType.Sink,
        insideMargin = PaddingValues(horizontal = 20.dp, vertical = 18.dp),
        onClick = onClick,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Icon(
                imageVector = statusIcon,
                contentDescription = title,
                modifier = Modifier.size(32.dp),
                tint = contentColor,
            )
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = title,
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold,
                        color = contentColor,
                    )
                    Box(
                        modifier = Modifier
                            .clip(Capsule())
                            .background(contentColor.copy(alpha = 0.16f))
                            .padding(horizontal = 10.dp, vertical = 3.dp),
                    ) {
                        Text(
                            text = badge,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = contentColor,
                            maxLines = 1,
                        )
                    }
                }
                Text(
                    text = subtitle,
                    fontSize = 13.sp,
                    color = contentColor.copy(alpha = 0.86f),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
private fun MetricCard(
    value: String,
    title: String,
    subtitle: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    Card(
        modifier = modifier,
        cornerRadius = 18.dp,
        pressFeedbackType = PressFeedbackType.Sink,
        insideMargin = PaddingValues(16.dp),
        onClick = onClick,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                text = value,
                fontSize = 24.sp,
                fontWeight = FontWeight.Bold,
                color = colors.primary,
                maxLines = 1,
            )
            Text(
                text = title,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onSurfaceContainer,
                maxLines = 1,
            )
            Text(
                text = subtitle,
                fontSize = 12.sp,
                color = colors.onSurfaceVariantSummary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun ScopeDetailCard(
    snapshot: HomeServiceSnapshot,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    Card(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 18.dp,
    ) {
        if (!snapshot.bound) {
            BasicComponent(
                title = "尚未绑定 XposedService",
                summary = "在 LSPosed / Vector / NPatch 中勾选 Splyra 后重启即可读取实时作用域",
            )
        } else if (snapshot.scopeList.isEmpty()) {
            BasicComponent(
                title = "当前作用域为空",
                summary = "请在 LSPosed 作用域中勾选至少一个目标应用",
            )
        } else {
            snapshot.scopeList.forEachIndexed { index, pkg ->
                BasicComponent(
                    title = pkg,
                    summary = "已加入 ${snapshot.frameworkName} 作用域",
                )
                if (index < snapshot.scopeList.lastIndex) {
                    HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                }
            }
        }
    }
}

@Composable
private fun TransportCard(
    snapshot: HomeServiceSnapshot,
    mediaTreeUri: Uri?,
    safMessage: String?,
    onAuthorizeMedia: () -> Unit,
    onClearMediaAuth: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    Card(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 18.dp,
    ) {
        BasicComponent(
            title = "Tier 1 · LibXposed RemoteFile",
            summary = when {
                !snapshot.bound -> "未连接 XposedService（需在框架内启用模块）"
                snapshot.hasRemote -> "受支持（${snapshot.remoteFileCount ?: 0} 个远程文件）"
                else -> "当前框架不支持 RemoteFile，将自动回退 Android/media"
            },
        )
        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
        BasicComponent(
            title = "Tier 2 · Android/media 免 Root (SAF)",
            summary = if (mediaTreeUri != null) {
                "已授权: $mediaTreeUri"
            } else {
                "未授权（一次性授权 Android/media 后即可免 Root 写入脚本与读取日志）"
            },
            bottomAction = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (!safMessage.isNullOrBlank()) {
                        Text(
                            text = safMessage,
                            fontSize = 12.sp,
                            color = colors.primary,
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        TextButton(
                            text = if (mediaTreeUri == null) "授权 Android/media" else "重新授权",
                            onClick = onAuthorizeMedia,
                            colors = ButtonDefaults.textButtonColorsPrimary(),
                            minHeight = 36.dp,
                            insideMargin = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                        )
                        if (mediaTreeUri != null) {
                            TextButton(
                                text = "清除授权",
                                onClick = onClearMediaAuth,
                                minHeight = 36.dp,
                                insideMargin = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                            )
                        }
                    }
                }
            },
        )
    }
}

@Composable
private fun EnvironmentInfoCard(
    snapshot: HomeServiceSnapshot,
    nativeBanner: String,
    isDynamicActive: Boolean,
    modifier: Modifier = Modifier,
) {
    val frameworkDisplay = if (snapshot.bound) {
        buildString {
            append(snapshot.frameworkName)
            if (snapshot.frameworkVersion.isNotBlank()) {
                append(' ').append(snapshot.frameworkVersion)
            }
            append(" (API ").append(snapshot.apiVersion).append(')')
        }
    } else {
        "未检测到 XposedService"
    }

    val infoRows = listOf(
        "Splyra 版本" to "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
        "框架与 API" to frameworkDisplay,
        "Native 引擎探针" to nativeBanner,
        "Android 系统" to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
        "设备型号" to "${Build.MANUFACTURER} ${Build.MODEL}",
        "设备架构" to Build.SUPPORTED_ABIS.joinToString(", "),
        "当前主题配色" to if (isDynamicActive) "系统动态取色 (Material You)" else "Splyra 默认粉 (#D99ECA)",
    )

    Card(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 18.dp,
    ) {
        infoRows.forEachIndexed { index, (label, value) ->
            BasicComponent(
                title = label,
                summary = value,
            )
            if (index < infoRows.lastIndex) {
                HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
            }
        }
    }
}
