package com.kulipai.splyra.ui.screen.settings

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.net.Uri
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.BuildConfig
import com.kulipai.splyra.logs.LogRepository
import com.kulipai.splyra.runtime.RootAppController
import com.kulipai.splyra.settings.AppLanguage
import com.kulipai.splyra.settings.AppThemeMode
import com.kulipai.splyra.settings.BackupManager
import com.kulipai.splyra.settings.PrivilegeMode
import com.kulipai.splyra.settings.SplyraSettings
import com.kulipai.splyra.settings.StorageChannelMode
import com.kulipai.splyra.ui.SplyraAdaptiveTopBar
import com.kulipai.splyra.ui.components.GlassMenuItem
import com.kulipai.splyra.ui.components.SplyraGlassMenuHost
import com.kulipai.splyra.ui.components.rememberGlassMenuState
import com.kulipai.splyra.ui.theme.SplyraUiStyle
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.yukonga.miuix.kmp.basic.BasicComponent
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.Card
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.MiuixScrollBehavior
import top.yukonga.miuix.kmp.basic.Scaffold
import top.yukonga.miuix.kmp.basic.SmallTitle
import top.yukonga.miuix.kmp.basic.Switch
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.basic.TextButton
import top.yukonga.miuix.kmp.blur.layerBackdrop
import top.yukonga.miuix.kmp.blur.rememberLayerBackdrop
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.utils.overScrollVertical
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@Composable
fun SettingsScreen(
    mediaTreeUri: Uri?,
    bottomBarClearance: Dp,
    isPageActive: Boolean = true,
    onAuthorizeMedia: () -> Unit,
    onClearMediaAuth: () -> Unit,
    onBackupRestored: () -> Unit,
    onOpenAbout: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val settings by SplyraSettings.state.collectAsState()

    var statusBanner by remember { mutableStateOf<String?>(null) }
    var isProbingRoot by remember { mutableStateOf(false) }
    val menuState = rememberGlassMenuState()

    LaunchedEffect(statusBanner) {
        if (!statusBanner.isNullOrBlank()) {
            delay(2800L)
            statusBanner = null
        }
    }

    BackHandler(enabled = isPageActive && menuState.visible) {
        menuState.dismiss()
    }

    val backupLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("application/zip"),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                val res = withContext(Dispatchers.IO) {
                    runCatching { BackupManager.exportBackupToUri(context, uri) }
                }
                res.onSuccess { summary ->
                    statusBanner = "已备份 ${summary.projectCount} 个项目、${summary.fileCount} 个文件，共 ${LogRepository.formatSize(summary.totalBytes)}"
                }.onFailure { err ->
                    statusBanner = "备份失败：${err.message ?: err.javaClass.simpleName}"
                }
            }
        }
    }

    val restoreLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                val res = withContext(Dispatchers.IO) {
                    runCatching { BackupManager.restoreBackupFromUri(context, uri) }
                }
                res.onSuccess { summary ->
                    RootAppController.syncPrivilegeController(context)
                    onBackupRestored()
                    val cfg = if (summary.restoredSettings) "与设置" else ""
                    statusBanner = "已恢复 ${summary.projectCount} 个项目$cfg"
                }.onFailure { err ->
                    statusBanner = "恢复失败：${err.message ?: err.javaClass.simpleName}"
                }
            }
        }
    }

    fun probeAndUpdateRoot(autoSwitchMode: Boolean) {
        if (isProbingRoot) return
        isProbingRoot = true
        scope.launch {
            val res = withContext(Dispatchers.IO) { RootAppController.probeRoot() }
            SplyraSettings.setRootStatus(context, res.granted, res.detail)
            if (res.granted && autoSwitchMode) {
                SplyraSettings.setPrivilegeMode(context, PrivilegeMode.ROOT)
            } else if (!res.granted && settings.privilegeMode == PrivilegeMode.ROOT) {
                SplyraSettings.setPrivilegeMode(context, PrivilegeMode.ROOTLESS)
            }
            RootAppController.syncPrivilegeController(context)
            statusBanner = if (res.granted) {
                "Root 权限已授予：${res.detail}"
            } else {
                res.detail
            }
            isProbingRoot = false
        }
    }

    val scrollBehavior = MiuixScrollBehavior()
    val listState = rememberLazyListState()
    val isContentScrolled by remember(listState) {
        derivedStateOf { listState.canScrollBackward }
    }
    val surfaceColor = MiuixTheme.colorScheme.surface
    val shaderSupported = isRuntimeShaderSupported()
    val topBarBackdrop = if (shaderSupported) rememberLayerBackdrop(backgroundColor = surfaceColor) else null
    val menuBackdrop = if (shaderSupported) rememberKyantLayerBackdrop() else null

    Box(modifier = Modifier.fillMaxSize()) {
        Scaffold(
            modifier = if (menuBackdrop != null) {
                Modifier
                    .kyantLayerBackdrop(menuBackdrop)
                    .background(surfaceColor)
            } else {
                Modifier
            },
            containerColor = surfaceColor,
            topBar = {
                SplyraAdaptiveTopBar(
                    title = "设置",
                    subtitle = "外观、存储通道、权限与关于",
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
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    item(key = "sec_appearance") {
                        SmallTitle(text = "外观与语言")
                    }

                    item(key = "card_appearance") {
                        val dynamicSupported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                        var langBounds by remember { mutableStateOf(Rect.Zero) }
                        var styleBounds by remember { mutableStateOf(Rect.Zero) }
                        var themeBounds by remember { mutableStateOf(Rect.Zero) }

                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            cornerRadius = 18.dp,
                        ) {
                            Box(modifier = Modifier.onGloballyPositioned { langBounds = it.boundsInWindow() }) {
                                BasicComponent(
                                    title = "应用语言",
                                    summary = settings.language.label,
                                    onClick = {
                                        menuState.open(
                                            anchorBounds = langBounds,
                                            horizontalAlignment = Alignment.End,
                                            items = AppLanguage.entries.map { lang ->
                                                GlassMenuItem(
                                                    id = "lang_${lang.name}",
                                                    label = lang.label,
                                                    selected = settings.language == lang,
                                                    onClick = {
                                                        SplyraSettings.setLanguage(context, lang)
                                                        statusBanner = "已切换语言为「${lang.label}」"
                                                        context.findActivity()?.recreate()
                                                    },
                                                )
                                            },
                                        )
                                    },
                                )
                            }
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))

                            Box(modifier = Modifier.onGloballyPositioned { styleBounds = it.boundsInWindow() }) {
                                BasicComponent(
                                    title = "界面风格",
                                    summary = uiStyleLabel(settings.uiStyle),
                                    onClick = {
                                        menuState.open(
                                            anchorBounds = styleBounds,
                                            horizontalAlignment = Alignment.End,
                                            items = SplyraUiStyle.entries.map { style ->
                                                GlassMenuItem(
                                                    id = "style_${style.name}",
                                                    label = uiStyleLabel(style),
                                                    summary = uiStyleSummary(style),
                                                    selected = settings.uiStyle == style,
                                                    onClick = {
                                                        SplyraSettings.setUiStyle(context, style)
                                                        statusBanner = "已切换风格：${uiStyleLabel(style)}"
                                                    },
                                                )
                                            },
                                        )
                                    },
                                )
                            }
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))

                            Box(modifier = Modifier.onGloballyPositioned { themeBounds = it.boundsInWindow() }) {
                                BasicComponent(
                                    title = "主题模式",
                                    summary = settings.themeMode.label,
                                    onClick = {
                                        menuState.open(
                                            anchorBounds = themeBounds,
                                            horizontalAlignment = Alignment.End,
                                            items = AppThemeMode.entries.map { mode ->
                                                GlassMenuItem(
                                                    id = "theme_${mode.name}",
                                                    label = mode.label,
                                                    selected = settings.themeMode == mode,
                                                    onClick = {
                                                        SplyraSettings.setThemeMode(context, mode)
                                                    },
                                                )
                                            },
                                        )
                                    },
                                )
                            }
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))

                            BasicComponent(
                                title = "动态取色",
                                summary = if (dynamicSupported) {
                                    "跟随系统壁纸取色，关闭后使用默认粉色主题"
                                } else {
                                    "系统版本不支持，使用默认粉色主题"
                                },
                                endActions = {
                                    Switch(
                                        checked = settings.dynamicColor && dynamicSupported,
                                        enabled = dynamicSupported,
                                        onCheckedChange = { checked ->
                                            SplyraSettings.setDynamicColor(context, checked)
                                        },
                                    )
                                },
                                onClick = if (dynamicSupported) {
                                    { SplyraSettings.setDynamicColor(context, !settings.dynamicColor) }
                                } else {
                                    null
                                },
                            )
                        }
                    }

                    item(key = "sec_storage") {
                        SmallTitle(text = "目录与存储")
                    }

                    item(key = "card_storage") {
                        var channelBounds by remember { mutableStateOf(Rect.Zero) }
                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            cornerRadius = 18.dp,
                        ) {
                            Box(modifier = Modifier.onGloballyPositioned { channelBounds = it.boundsInWindow() }) {
                                BasicComponent(
                                    title = "脚本推送通道",
                                    summary = "${settings.storageChannel.label} · ${settings.storageChannel.summary}",
                                    onClick = {
                                        menuState.open(
                                            anchorBounds = channelBounds,
                                            horizontalAlignment = Alignment.End,
                                            items = StorageChannelMode.entries.map { mode ->
                                                GlassMenuItem(
                                                    id = "chan_${mode.name}",
                                                    label = mode.label,
                                                    summary = mode.summary,
                                                    selected = settings.storageChannel == mode,
                                                    onClick = {
                                                        SplyraSettings.setStorageChannel(context, mode)
                                                        statusBanner = "推送通道已切换为「${mode.label}」"
                                                    },
                                                )
                                            },
                                        )
                                    },
                                )
                            }
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))

                            BasicComponent(
                                title = "Android/media 授权",
                                summary = if (mediaTreeUri != null) {
                                    "已授权：$mediaTreeUri"
                                } else {
                                    "未授权，免 Root 写入脚本与读取会话日志依赖此目录"
                                },
                                bottomAction = {
                                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                        TextButton(
                                            text = if (mediaTreeUri == null) "授权目录" else "重新授权",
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
                                },
                            )
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                            BasicComponent(
                                title = "本地项目目录",
                                summary = "${context.filesDir.absolutePath}/projects",
                            )
                        }
                    }

                    item(key = "sec_priv") {
                        SmallTitle(text = "权限管理")
                    }

                    item(key = "card_priv") {
                        var privBounds by remember { mutableStateOf(Rect.Zero) }
                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            cornerRadius = 18.dp,
                        ) {
                            Box(modifier = Modifier.onGloballyPositioned { privBounds = it.boundsInWindow() }) {
                                BasicComponent(
                                    title = "运行模式",
                                    summary = "${settings.privilegeMode.label} · 控制目标应用强停与重启行为",
                                    onClick = {
                                        menuState.open(
                                            anchorBounds = privBounds,
                                            horizontalAlignment = Alignment.End,
                                            items = PrivilegeMode.entries.map { mode ->
                                                GlassMenuItem(
                                                    id = "priv_${mode.name}",
                                                    label = mode.label,
                                                    selected = settings.privilegeMode == mode,
                                                    onClick = {
                                                        if (mode == PrivilegeMode.ROOT && !settings.rootGranted) {
                                                            probeAndUpdateRoot(autoSwitchMode = true)
                                                        } else {
                                                            SplyraSettings.setPrivilegeMode(context, mode)
                                                            RootAppController.syncPrivilegeController(context)
                                                            statusBanner = "已切换为「${mode.label}」"
                                                        }
                                                    },
                                                )
                                            },
                                        )
                                    },
                                )
                            }
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))

                            BasicComponent(
                                title = if (isProbingRoot) "正在检测 su 权限…" else "Root 权限检测",
                                summary = if (settings.rootGranted) {
                                    "已授予：${settings.rootDetail}"
                                } else {
                                    settings.rootDetail.ifBlank { "点击触发 su 权限授权探测，解锁强停目标应用与系统重启" }
                                },
                                onClick = { probeAndUpdateRoot(autoSwitchMode = true) },
                            )
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))

                            BasicComponent(
                                title = "Shizuku 支持",
                                summary = "即将接入，免 Root 强停目标应用",
                            )
                        }
                    }

                    item(key = "sec_backup") {
                        SmallTitle(text = "备份与恢复")
                    }

                    item(key = "card_backup") {
                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            cornerRadius = 18.dp,
                        ) {
                            BasicComponent(
                                title = "备份数据",
                                summary = "将本地项目与偏好设置导出为压缩包",
                                onClick = {
                                    val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
                                    backupLauncher.launch("splyra-backup-$stamp.zip")
                                },
                            )
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                            BasicComponent(
                                title = "恢复数据",
                                summary = "从历史备份压缩包导入项目与设置",
                                onClick = {
                                    restoreLauncher.launch(arrayOf("application/zip", "application/octet-stream"))
                                },
                            )
                        }
                    }

                    item(key = "sec_other") {
                        SmallTitle(text = "其他")
                    }

                    item(key = "card_about_entry") {
                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            cornerRadius = 18.dp,
                        ) {
                            BasicComponent(
                                title = "关于 Splyra",
                                summary = "v${BuildConfig.VERSION_NAME}",
                                onClick = onOpenAbout,
                            )
                        }
                    }
                }

                AnimatedVisibility(
                    visible = !statusBanner.isNullOrBlank(),
                    enter = fadeIn() + expandVertically(),
                    exit = fadeOut() + shrinkVertically(),
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .padding(
                            top = innerPadding.calculateTopPadding() + 6.dp,
                            start = 16.dp,
                            end = 16.dp,
                        ),
                ) {
                    val colors = MiuixTheme.colorScheme
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.primaryContainer.copy(alpha = 0.94f))
                            .clickable { statusBanner = null }
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = statusBanner.orEmpty(),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            color = colors.onPrimaryContainer,
                            modifier = Modifier.weight(1f),
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Icon(
                            imageVector = MiuixIcons.Basic.Close,
                            contentDescription = "关闭",
                            modifier = Modifier.size(16.dp),
                            tint = colors.onPrimaryContainer,
                        )
                    }
                }
            }
        }

        SplyraGlassMenuHost(
            state = menuState,
            backdrop = menuBackdrop,
        )
    }
}

private fun uiStyleLabel(style: SplyraUiStyle): String = when (style) {
    SplyraUiStyle.FUSION -> "融合液态玻璃"
    SplyraUiStyle.MIUIX -> "Miuix 极简"
    SplyraUiStyle.MATERIAL3 -> "Material You"
}

private fun uiStyleSummary(style: SplyraUiStyle): String = when (style) {
    SplyraUiStyle.FUSION -> "液态玻璃底栏与悬浮菜单"
    SplyraUiStyle.MIUIX -> "紧凑清晰原生澎湃观感"
    SplyraUiStyle.MATERIAL3 -> "标准 Material 3 色彩层次"
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
