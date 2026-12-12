package com.kulipai.splyra.ui.screen.settings

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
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
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardOptions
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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.BuildConfig
import com.kulipai.splyra.R
import com.kulipai.splyra.logs.LogRepository
import com.kulipai.splyra.project.DeploymentRepository
import com.kulipai.splyra.runtime.KpmBridgeController
import com.kulipai.splyra.runtime.KpmStatus
import com.kulipai.splyra.runtime.PluginInfo
import com.kulipai.splyra.runtime.PluginManager
import com.kulipai.splyra.runtime.RootAppController
import com.kulipai.splyra.settings.AppLanguage
import com.kulipai.splyra.settings.AppThemeMode
import com.kulipai.splyra.settings.BackupManager
import com.kulipai.splyra.settings.PrivilegeMode
import com.kulipai.splyra.settings.SplyraSettings
import com.kulipai.splyra.settings.StorageChannelMode
import com.kulipai.splyra.ui.SplyraAdaptiveTopBar
import com.kulipai.splyra.ui.components.GlassMenuItem
import com.kulipai.splyra.ui.components.LocalSplyraToast
import com.kulipai.splyra.ui.components.SplyraGlassMenuHost
import com.kulipai.splyra.ui.components.motion.SplyraBlurText
import com.kulipai.splyra.ui.components.motion.SplyraBlurTransitions
import com.kulipai.splyra.ui.components.rememberGlassMenuState
// Temporarily disabled: UI style switching will be revisited later
// import com.kulipai.splyra.ui.theme.SplyraUiStyle
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import io.github.libxposed.service.XposedService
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
import top.yukonga.miuix.kmp.basic.TextField
import top.yukonga.miuix.kmp.blur.layerBackdrop
import top.yukonga.miuix.kmp.blur.rememberLayerBackdrop
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.utils.overScrollVertical
import top.yukonga.miuix.kmp.window.WindowDialog
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@Composable
fun SettingsScreen(
    lsposedService: XposedService? = null,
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

    val toast = LocalSplyraToast.current
    var isProbingRoot by remember { mutableStateOf(false) }
    var isProbingKpm by remember { mutableStateOf(false) }
    var kpmStatus by remember { mutableStateOf<KpmStatus?>(null) }
    var showMaxLogDialog by remember { mutableStateOf(false) }
    var showPluginsDialog by remember { mutableStateOf(false) }
    var pluginsList by remember { mutableStateOf<List<PluginInfo>>(emptyList()) }
    var isLoadingPlugins by remember { mutableStateOf(false) }
    val menuState = rememberGlassMenuState()

    fun refreshPlugins() {
        isLoadingPlugins = true
        scope.launch {
            val list = withContext(Dispatchers.IO) {
                PluginManager.listPlugins(context)
            }
            pluginsList = list
            isLoadingPlugins = false
        }
    }

    LaunchedEffect(isPageActive) {
        if (isPageActive) {
            refreshPlugins()
        }
    }

    val importPluginLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                val res = withContext(Dispatchers.IO) {
                    PluginManager.importPluginFromUri(context, uri)
                }
                res.onSuccess { info ->
                    refreshPlugins()
                    toast.success(context.getString(R.string.settings_plugins_import_ok, info.moduleName))
                }.onFailure { err ->
                    toast.error(context.getString(R.string.settings_plugins_import_fail, err.message ?: ""))
                }
            }
        }
    }

    fun refreshKpmStatus() {
        if (isProbingKpm) return
        if (!RootAppController.isAvailable()) {
            kpmStatus = KpmStatus(loaded = false, error = "root_unavailable")
            return
        }
        isProbingKpm = true
        scope.launch {
            val status = withContext(Dispatchers.IO) {
                KpmBridgeController.queryStatus(context)
            }
            kpmStatus = status
            isProbingKpm = false
        }
    }

    LaunchedEffect(settings.privilegeMode, settings.rootGranted, isPageActive) {
        if (isPageActive && settings.privilegeMode == PrivilegeMode.ROOT && settings.rootGranted) {
            refreshKpmStatus()
        } else if (settings.privilegeMode != PrivilegeMode.ROOT || !settings.rootGranted) {
            kpmStatus = null
        }
    }

    fun applyMaxLogLimit(limit: Int) {
        val clamped = limit.coerceIn(0, 10000)
        SplyraSettings.setMaxLogFiles(context, clamped)
        scope.launch {
            withContext(Dispatchers.IO) {
                DeploymentRepository.syncRuntimeConfig(context, lsposedService)
            }
        }
        val label = if (clamped <= 0) {
            context.getString(R.string.settings_max_log_files_unlimited)
        } else {
            context.getString(R.string.settings_max_log_files_count, clamped)
        }
        toast.success(context.getString(R.string.settings_max_log_files_saved, label))
    }

    LaunchedEffect(isPageActive) {
        if (!isPageActive) {
            menuState.dismiss()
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
                    toast.success(
                        context.getString(
                            R.string.settings_backup_done,
                            summary.projectCount,
                            summary.fileCount,
                            LogRepository.formatSize(summary.totalBytes),
                        ),
                    )
                }.onFailure { err ->
                    toast.error(
                        context.getString(
                            R.string.settings_backup_failed,
                            err.message ?: err.javaClass.simpleName,
                        ),
                    )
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
                    val cfg = if (summary.restoredSettings) context.getString(R.string.settings_restore_done_with_settings) else ""
                    toast.success(context.getString(R.string.settings_restore_done, summary.projectCount, cfg))
                }.onFailure { err ->
                    toast.error(
                        context.getString(
                            R.string.settings_restore_failed,
                            err.message ?: err.javaClass.simpleName,
                        ),
                    )
                }
            }
        }
    }

    fun probeAndUpdateRoot(autoSwitchMode: Boolean) {
        if (isProbingRoot) return
        isProbingRoot = true
        scope.launch {
            val res = withContext(Dispatchers.IO) { RootAppController.probeRoot(context) }
            SplyraSettings.setRootStatus(context, res.granted, res.detail)
            if (res.granted && autoSwitchMode) {
                SplyraSettings.setPrivilegeMode(context, PrivilegeMode.ROOT)
            } else if (!res.granted && settings.privilegeMode == PrivilegeMode.ROOT) {
                SplyraSettings.setPrivilegeMode(context, PrivilegeMode.ROOTLESS)
            }
            RootAppController.syncPrivilegeController(context)
            if (res.granted) {
                toast.success(context.getString(R.string.settings_root_granted_banner, res.detail))
                refreshKpmStatus()
            } else {
                kpmStatus = null
                toast.warning(res.detail)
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
                    title = stringResource(R.string.settings_title),
                    subtitle = stringResource(R.string.settings_subtitle),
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
                        SmallTitle(text = stringResource(R.string.settings_section_appearance))
                    }

                    item(key = "card_appearance") {
                        val dynamicSupported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                        var langBounds by remember { mutableStateOf(Rect.Zero) }
                        // Temporarily disabled: UI style switching will be revisited later
                        // var styleBounds by remember { mutableStateOf(Rect.Zero) }
                        var themeBounds by remember { mutableStateOf(Rect.Zero) }

                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            cornerRadius = 18.dp,
                        ) {
                            Box(modifier = Modifier.onGloballyPositioned { langBounds = it.boundsInWindow() }) {
                                BasicComponent(
                                    title = stringResource(R.string.settings_app_language),
                                    endActions = {
                                        SplyraBlurText(
                                            text = stringResource(settings.language.labelRes),
                                            fontSize = 13.sp,
                                            color = MiuixTheme.colorScheme.onSurfaceVariantSummary,
                                            maxLines = 1,
                                            transition = SplyraBlurTransitions.Replace,
                                            contentAlignment = Alignment.CenterEnd,
                                        )
                                    },
                                    onClick = {
                                        menuState.open(
                                            anchorBounds = langBounds,
                                            horizontalAlignment = Alignment.End,
                                            items = AppLanguage.entries.map { lang ->
                                                val localizedLabel = lang.displayLabel(context)
                                                GlassMenuItem(
                                                    id = "lang_${lang.name}",
                                                    label = localizedLabel,
                                                    selected = settings.language == lang,
                                                    onClick = {
                                                        SplyraSettings.setLanguage(context, lang)
                                                        toast.success(
                                                            context.getString(
                                                                R.string.settings_language_switched,
                                                                localizedLabel,
                                                            ),
                                                        )
                                                        context.findActivity()?.recreate()
                                                    },
                                                )
                                            },
                                        )
                                    },
                                )
                            }
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))

                            /*
                            // Temporarily disabled: UI style switching will be revisited later
                            Box(modifier = Modifier.onGloballyPositioned { styleBounds = it.boundsInWindow() }) {
                                BasicComponent(
                                    title = stringResource(R.string.settings_ui_style_title),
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
                                                        toast.success(context.getString(R.string.settings_ui_style_switched, uiStyleLabel(style)))
                                                    },
                                                )
                                            },
                                        )
                                    },
                                )
                            }
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                            */

                            Box(modifier = Modifier.onGloballyPositioned { themeBounds = it.boundsInWindow() }) {
                                BasicComponent(
                                    title = stringResource(R.string.settings_theme_title),
                                    endActions = {
                                        SplyraBlurText(
                                            text = settings.themeMode.displayLabel(context),
                                            fontSize = 13.sp,
                                            color = MiuixTheme.colorScheme.onSurfaceVariantSummary,
                                            maxLines = 1,
                                            transition = SplyraBlurTransitions.Replace,
                                            contentAlignment = Alignment.CenterEnd,
                                        )
                                    },
                                    onClick = {
                                        menuState.open(
                                            anchorBounds = themeBounds,
                                            horizontalAlignment = Alignment.End,
                                            items = AppThemeMode.entries.map { mode ->
                                                GlassMenuItem(
                                                    id = "theme_${mode.name}",
                                                    label = mode.displayLabel(context),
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
                                title = stringResource(R.string.settings_dynamic_color_title),
                                summary = if (dynamicSupported) {
                                    stringResource(R.string.settings_dynamic_color_summary)
                                } else {
                                    stringResource(R.string.settings_dynamic_color_unsupported)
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
                        SmallTitle(text = stringResource(R.string.settings_section_storage))
                    }

                    item(key = "card_storage") {
                        var channelBounds by remember { mutableStateOf(Rect.Zero) }
                        var maxLogBounds by remember { mutableStateOf(Rect.Zero) }
                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            cornerRadius = 18.dp,
                        ) {
                            Box(modifier = Modifier.onGloballyPositioned { channelBounds = it.boundsInWindow() }) {
                                BasicComponent(
                                    title = stringResource(R.string.settings_push_channel_title),
                                    summary = settings.storageChannel.displaySummary(context),
                                    endActions = {
                                        SplyraBlurText(
                                            text = settings.storageChannel.displayLabel(context),
                                            fontSize = 13.sp,
                                            color = MiuixTheme.colorScheme.onSurfaceVariantSummary,
                                            maxLines = 1,
                                            transition = SplyraBlurTransitions.Replace,
                                            contentAlignment = Alignment.CenterEnd,
                                        )
                                    },
                                    onClick = {
                                        menuState.open(
                                            anchorBounds = channelBounds,
                                            horizontalAlignment = Alignment.End,
                                            items = StorageChannelMode.entries.map { mode ->
                                                GlassMenuItem(
                                                    id = "chan_${mode.name}",
                                                    label = mode.displayLabel(context),
                                                    summary = mode.displaySummary(context),
                                                    selected = settings.storageChannel == mode,
                                                    onClick = {
                                                        SplyraSettings.setStorageChannel(context, mode)
                                                        toast.success(context.getString(R.string.settings_push_channel_switched, mode.displayLabel(context)))
                                                    },
                                                )
                                            },
                                        )
                                    },
                                )
                            }
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))

                            BasicComponent(
                                title = stringResource(R.string.settings_media_auth_title),
                                summary = if (mediaTreeUri != null) {
                                    stringResource(R.string.settings_media_auth_granted, mediaTreeUri.toString())
                                } else {
                                    stringResource(R.string.settings_media_auth_missing)
                                },
                                bottomAction = {
                                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                        TextButton(
                                            text = stringResource(
                                                if (mediaTreeUri == null) R.string.settings_media_auth_grant
                                                else R.string.settings_media_auth_regrant,
                                            ),
                                            onClick = onAuthorizeMedia,
                                            colors = ButtonDefaults.textButtonColorsPrimary(),
                                            minHeight = 36.dp,
                                            insideMargin = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                                        )
                                        if (mediaTreeUri != null) {
                                            TextButton(
                                                text = stringResource(R.string.settings_media_auth_clear),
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
                                title = stringResource(R.string.settings_project_dir_title),
                                summary = "${context.filesDir.absolutePath}/projects",
                            )
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                            Box(modifier = Modifier.onGloballyPositioned { maxLogBounds = it.boundsInWindow() }) {
                                val currentLimit = settings.maxLogFiles
                                val currentLabel = if (currentLimit <= 0) {
                                    stringResource(R.string.settings_max_log_files_unlimited)
                                } else {
                                    stringResource(R.string.settings_max_log_files_count, currentLimit)
                                }
                                BasicComponent(
                                    title = stringResource(R.string.settings_max_log_files_title),
                                    summary = if (currentLimit <= 0) {
                                        stringResource(R.string.settings_max_log_files_unlimited_summary)
                                    } else {
                                        stringResource(R.string.settings_max_log_files_summary, currentLimit)
                                    },
                                    endActions = {
                                        SplyraBlurText(
                                            text = currentLabel,
                                            fontSize = 13.sp,
                                            color = MiuixTheme.colorScheme.onSurfaceVariantSummary,
                                            maxLines = 1,
                                            transition = SplyraBlurTransitions.Replace,
                                            contentAlignment = Alignment.CenterEnd,
                                        )
                                    },
                                    onClick = {
                                        val presets = listOf(10, 20, 30, 50, 100, 200, 0)
                                        val items = presets.map { v ->
                                            val itemLabel = if (v <= 0) {
                                                context.getString(R.string.settings_max_log_files_unlimited)
                                            } else {
                                                context.getString(R.string.settings_max_log_files_count, v)
                                            }
                                            GlassMenuItem(
                                                id = "maxlog_$v",
                                                label = itemLabel,
                                                selected = currentLimit == v,
                                                onClick = { applyMaxLogLimit(v) },
                                            )
                                        } + GlassMenuItem(
                                            id = "maxlog_custom",
                                            label = context.getString(R.string.settings_max_log_files_custom),
                                            selected = currentLimit !in presets,
                                            showDividerBefore = true,
                                            onClick = { showMaxLogDialog = true },
                                        )
                                        menuState.open(
                                            anchorBounds = maxLogBounds,
                                            horizontalAlignment = Alignment.End,
                                            items = items,
                                        )
                                    },
                                )
                            }
                        }
                    }

                    item(key = "sec_priv") {
                        SmallTitle(text = stringResource(R.string.settings_section_privilege))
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
                                    title = stringResource(R.string.settings_privilege_title),
                                    summary = stringResource(
                                        R.string.settings_privilege_summary,
                                        settings.privilegeMode.displayLabel(context),
                                    ),
                                    endActions = {
                                        SplyraBlurText(
                                            text = settings.privilegeMode.displayLabel(context),
                                            fontSize = 13.sp,
                                            color = MiuixTheme.colorScheme.onSurfaceVariantSummary,
                                            maxLines = 1,
                                            transition = SplyraBlurTransitions.Replace,
                                            contentAlignment = Alignment.CenterEnd,
                                        )
                                    },
                                    onClick = {
                                        menuState.open(
                                            anchorBounds = privBounds,
                                            horizontalAlignment = Alignment.End,
                                            items = PrivilegeMode.entries.map { mode ->
                                                GlassMenuItem(
                                                    id = "priv_${mode.name}",
                                                    label = mode.displayLabel(context),
                                                    selected = settings.privilegeMode == mode,
                                                    onClick = {
                                                        if (mode == PrivilegeMode.ROOT && !settings.rootGranted) {
                                                            probeAndUpdateRoot(autoSwitchMode = true)
                                                        } else {
                                                            SplyraSettings.setPrivilegeMode(context, mode)
                                                            RootAppController.syncPrivilegeController(context)
                                                            toast.success(context.getString(R.string.settings_privilege_switched, mode.displayLabel(context)))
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
                                title = stringResource(
                                    if (isProbingRoot) R.string.settings_root_probing else R.string.settings_root_title,
                                ),
                                summary = if (settings.rootGranted) {
                                    stringResource(R.string.settings_root_granted, settings.rootDetail)
                                } else {
                                    settings.rootDetail.ifBlank { stringResource(R.string.settings_root_hint) }
                                },
                                onClick = { probeAndUpdateRoot(autoSwitchMode = true) },
                            )
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))

                            BasicComponent(
                                title = stringResource(R.string.settings_shizuku_title),
                                summary = stringResource(R.string.settings_shizuku_summary),
                            )
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))

                            val rootReadyForKpm = settings.privilegeMode == PrivilegeMode.ROOT && settings.rootGranted
                            val curKpm = kpmStatus
                            val kpmSummary = when {
                                !rootReadyForKpm -> stringResource(R.string.settings_kpm_need_root)
                                isProbingKpm -> stringResource(R.string.settings_kpm_probing)
                                curKpm?.loaded == true -> stringResource(
                                    R.string.settings_kpm_loaded,
                                    curKpm.version.ifBlank { "?" },
                                    curKpm.kpver.ifBlank { "?" },
                                    curKpm.sessions,
                                    curKpm.rules,
                                    curKpm.hits,
                                )
                                else -> stringResource(R.string.settings_kpm_not_loaded)
                            }
                            BasicComponent(
                                title = stringResource(R.string.settings_kpm_title),
                                summary = kpmSummary,
                                onClick = if (rootReadyForKpm) {
                                    { refreshKpmStatus() }
                                } else {
                                    null
                                },
                                bottomAction = {
                                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                        if (rootReadyForKpm) {
                                            TextButton(
                                                text = stringResource(R.string.settings_kpm_refresh),
                                                onClick = { refreshKpmStatus() },
                                                colors = ButtonDefaults.textButtonColorsPrimary(),
                                                minHeight = 36.dp,
                                                insideMargin = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                                            )
                                        }
                                        if (rootReadyForKpm && curKpm?.loaded == true) {
                                            TextButton(
                                                text = stringResource(R.string.settings_kpm_clear),
                                                onClick = {
                                                    scope.launch {
                                                        val cleared = withContext(Dispatchers.IO) {
                                                            KpmBridgeController.clearAll(context)
                                                        }
                                                        if (cleared) {
                                                            toast.success(context.getString(R.string.settings_kpm_cleared))
                                                        } else {
                                                            toast.warning(context.getString(R.string.settings_kpm_clear_failed))
                                                        }
                                                        refreshKpmStatus()
                                                    }
                                                },
                                                minHeight = 36.dp,
                                                insideMargin = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                                            )
                                        }
                                        TextButton(
                                            text = stringResource(R.string.settings_kpm_download),
                                            onClick = {
                                                runCatching {
                                                    context.startActivity(
                                                        Intent(
                                                            Intent.ACTION_VIEW,
                                                            Uri.parse("https://github.com/splyra-dev/splyra-kpm/releases"),
                                                        ),
                                                    )
                                                }
                                            },
                                            minHeight = 36.dp,
                                            insideMargin = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                                        )
                                    }
                                },
                            )
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                            val installedPluginsCount = pluginsList.count { it.installed }
                            BasicComponent(
                                title = stringResource(R.string.settings_plugins_title),
                                summary = stringResource(R.string.settings_plugins_summary, installedPluginsCount),
                                onClick = {
                                    showPluginsDialog = true
                                    refreshPlugins()
                                },
                            )
                        }
                    }

                    item(key = "sec_backup") {
                        SmallTitle(text = stringResource(R.string.settings_section_backup))
                    }

                    item(key = "card_backup") {
                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            cornerRadius = 18.dp,
                        ) {
                            BasicComponent(
                                title = stringResource(R.string.settings_backup_title),
                                summary = stringResource(R.string.settings_backup_summary),
                                onClick = {
                                    val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
                                    backupLauncher.launch("splyra-backup-$stamp.zip")
                                },
                            )
                            HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                            BasicComponent(
                                title = stringResource(R.string.settings_restore_title),
                                summary = stringResource(R.string.settings_restore_summary),
                                onClick = {
                                    restoreLauncher.launch(arrayOf("application/zip", "application/octet-stream"))
                                },
                            )
                        }
                    }

                    item(key = "sec_other") {
                        SmallTitle(text = stringResource(R.string.settings_section_other))
                    }

                    item(key = "card_about_entry") {
                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            cornerRadius = 18.dp,
                        ) {
                            BasicComponent(
                                title = stringResource(R.string.settings_about_title),
                                summary = "v${BuildConfig.VERSION_NAME}",
                                onClick = onOpenAbout,
                            )
                        }
                    }
                }
            }
        }

        SplyraGlassMenuHost(
            state = menuState,
            backdrop = menuBackdrop,
        )
    }

    if (showMaxLogDialog) {
        var inputText by remember(showMaxLogDialog) { mutableStateOf(settings.maxLogFiles.toString()) }
        WindowDialog(
            show = true,
            title = stringResource(R.string.settings_max_log_files_dialog_title),
            summary = stringResource(R.string.settings_max_log_files_dialog_summary),
            onDismissRequest = { showMaxLogDialog = false },
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                TextField(
                    value = inputText,
                    onValueChange = { raw ->
                        if (raw.all { it.isDigit() } && raw.length <= 5) {
                            inputText = raw
                        }
                    },
                    label = stringResource(R.string.settings_max_log_files_hint),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(modifier = Modifier.height(2.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    TextButton(
                        text = stringResource(R.string.action_cancel),
                        onClick = { showMaxLogDialog = false },
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(
                        text = stringResource(R.string.editor_save),
                        onClick = {
                            val parsed = inputText.trim().toIntOrNull()
                            if (parsed == null || parsed < 0 || parsed > 10000) {
                                toast.warning(context.getString(R.string.settings_max_log_files_invalid))
                            } else {
                                showMaxLogDialog = false
                                applyMaxLogLimit(parsed)
                            }
                        },
                        colors = ButtonDefaults.textButtonColorsPrimary(),
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
    }

    if (showPluginsDialog) {
        val colors = MiuixTheme.colorScheme
        WindowDialog(
            show = true,
            title = stringResource(R.string.settings_plugins_dialog_title),
            summary = stringResource(R.string.settings_plugins_dialog_summary),
            onDismissRequest = { showPluginsDialog = false },
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (pluginsList.isEmpty()) {
                    Text(
                        text = stringResource(R.string.settings_plugins_empty),
                        fontSize = 13.sp,
                        color = colors.onSurfaceVariantSummary,
                    )
                } else {
                    pluginsList.forEach { plugin ->
                        val statusText = when {
                            plugin.loaded -> stringResource(R.string.settings_plugins_loaded)
                            plugin.installed -> stringResource(R.string.settings_plugins_installed)
                            else -> stringResource(R.string.settings_plugins_not_installed)
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.surfaceContainer)
                                .padding(horizontal = 12.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = "${plugin.moduleName} (${plugin.pluginId}) · v${plugin.version}",
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.onSurface,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = "$statusText · ABI v${plugin.abiVersion}" +
                                        (if (plugin.source.isNotBlank()) " · ${plugin.source}" else ""),
                                    fontSize = 11.sp,
                                    color = if (plugin.installed) colors.primary else colors.onSurfaceVariantSummary,
                                )
                                if (plugin.error.isNotBlank()) {
                                    Text(
                                        text = plugin.error,
                                        fontSize = 11.sp,
                                        color = colors.error,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            if (plugin.source == "user" && plugin.installed) {
                                TextButton(
                                    text = stringResource(R.string.settings_plugins_remove),
                                    onClick = {
                                        scope.launch {
                                            val ok = withContext(Dispatchers.IO) {
                                                PluginManager.removePlugin(context, plugin)
                                            }
                                            if (ok) {
                                                refreshPlugins()
                                                toast.info(context.getString(R.string.settings_plugins_removed, plugin.moduleName))
                                            } else {
                                                toast.error(context.getString(R.string.settings_plugins_remove_fail))
                                            }
                                        }
                                    },
                                    minHeight = 30.dp,
                                    insideMargin = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                                )
                            }
                        }
                    }
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    TextButton(
                        text = stringResource(R.string.settings_plugins_import),
                        onClick = { importPluginLauncher.launch(arrayOf("*/*")) },
                        colors = ButtonDefaults.textButtonColorsPrimary(),
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(
                        text = stringResource(R.string.settings_plugins_refresh),
                        onClick = { refreshPlugins() },
                        enabled = !isLoadingPlugins,
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(
                        text = stringResource(R.string.editor_sandbox_close),
                        onClick = { showPluginsDialog = false },
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
    }
}

/*
// Temporarily disabled: UI style switching will be revisited later
private fun uiStyleLabel(style: SplyraUiStyle): String = when (style) {
    SplyraUiStyle.FUSION -> context.getString(R.string.ui_style_fusion_label)
    SplyraUiStyle.MIUIX -> context.getString(R.string.ui_style_miux_label)
    SplyraUiStyle.MATERIAL3 -> "Material You"
}

private fun uiStyleSummary(style: SplyraUiStyle): String = when (style) {
    SplyraUiStyle.FUSION -> context.getString(R.string.ui_style_fusion_summary)
    SplyraUiStyle.MIUIX -> context.getString(R.string.ui_style_miux_summary)
    SplyraUiStyle.MATERIAL3 -> context.getString(R.string.ui_style_material3_summary)
}
*/

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
