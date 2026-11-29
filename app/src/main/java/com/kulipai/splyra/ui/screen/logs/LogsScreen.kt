package com.kulipai.splyra.ui.screen.logs

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.getSystemService
import com.kulipai.splyra.logs.LogRepository
import com.kulipai.splyra.logs.LogSource
import com.kulipai.splyra.logs.SessionLogEntry
import com.kulipai.splyra.ui.SplyraAdaptiveTopBar
import com.kulipai.splyra.ui.SplyraTopBarActionButton
import com.kulipai.splyra.ui.components.GlassMenuItem
import com.kulipai.splyra.ui.components.SplyraGlassMenuHost
import com.kulipai.splyra.ui.components.SplyraTabIcons
import com.kulipai.splyra.ui.components.liquid.LiquidIconButton
import com.kulipai.splyra.ui.components.rememberGlassMenuState
import com.kulipai.splyra.ui.components.splyraCard3DTilt
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import com.kyant.shapes.Capsule
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.Card
import top.yukonga.miuix.kmp.basic.CardDefaults
import top.yukonga.miuix.kmp.basic.Checkbox
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.IconButton
import top.yukonga.miuix.kmp.basic.MiuixScrollBehavior
import top.yukonga.miuix.kmp.basic.Scaffold
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.basic.TextButton
import top.yukonga.miuix.kmp.basic.TextField
import top.yukonga.miuix.kmp.blur.layerBackdrop
import top.yukonga.miuix.kmp.blur.rememberLayerBackdrop
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.icon.extended.Delete
import top.yukonga.miuix.kmp.icon.extended.Edit
import top.yukonga.miuix.kmp.icon.extended.More
import top.yukonga.miuix.kmp.icon.extended.Refresh
import top.yukonga.miuix.kmp.icon.extended.Search
import top.yukonga.miuix.kmp.icon.extended.SelectAll
import top.yukonga.miuix.kmp.icon.extended.Share
import top.yukonga.miuix.kmp.icon.extended.Unlock
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.utils.PressFeedbackType
import top.yukonga.miuix.kmp.utils.overScrollVertical
import top.yukonga.miuix.kmp.window.WindowDialog

@Composable
fun LogsScreen(
    mediaTreeUri: Uri?,
    refreshTick: Int,
    bottomBarClearance: Dp,
    isPageActive: Boolean = true,
    onAuthorizeMedia: () -> Unit,
    onOpenLog: (SessionLogEntry) -> Unit,
    onOpenLogcat: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var logs by remember { mutableStateOf(LogRepository.getCachedLogs() ?: emptyList()) }
    var hasLoadedOnce by remember { mutableStateOf(LogRepository.getCachedLogs() != null) }
    var isLoading by remember { mutableStateOf(LogRepository.getCachedLogs() == null) }
    var manualReloadTick by remember { mutableIntStateOf(0) }

    var selectedPackage by rememberSaveable { mutableStateOf<String?>(null) }
    var showSearchBar by rememberSaveable { mutableStateOf(false) }
    var searchQuery by rememberSaveable { mutableStateOf("") }

    var selectionMode by rememberSaveable { mutableStateOf(false) }
    var selectedIds by rememberSaveable { mutableStateOf(emptySet<String>()) }

    var pendingDeleteLogs by remember { mutableStateOf<List<SessionLogEntry>?>(null) }
    var statusBanner by remember { mutableStateOf<String?>(null) }
    val menuState = rememberGlassMenuState()
    var moreAnchorBounds by remember { mutableStateOf(Rect.Zero) }
    val searchFocusRequester = remember { FocusRequester() }
    val keyboardController = LocalSoftwareKeyboardController.current

    LaunchedEffect(showSearchBar) {
        if (showSearchBar) {
            delay(80L)
            runCatching { searchFocusRequester.requestFocus() }
            keyboardController?.show()
        } else {
            keyboardController?.hide()
        }
    }

    LaunchedEffect(mediaTreeUri, refreshTick, manualReloadTick) {
        isLoading = true
        val loaded = withContext(Dispatchers.IO) {
            LogRepository.listAllLogs(context)
        }
        logs = loaded
        hasLoadedOnce = true
        selectedIds = selectedIds.intersect(loaded.map { it.id }.toSet())
        if (selectedIds.isEmpty()) selectionMode = false
        if (selectedPackage != null && loaded.none { it.packageName == selectedPackage }) {
            selectedPackage = null
        }
        isLoading = false
    }

    LaunchedEffect(statusBanner) {
        if (!statusBanner.isNullOrBlank()) {
            delay(2800L)
            statusBanner = null
        }
    }

    BackHandler(enabled = isPageActive && (selectionMode || menuState.visible || showSearchBar)) {
        when {
            menuState.visible -> menuState.dismiss()
            selectionMode -> {
                selectionMode = false
                selectedIds = emptySet()
            }
            else -> {
                showSearchBar = false
                searchQuery = ""
            }
        }
    }

    val packageCounts = remember(logs) {
        logs.groupingBy { it.packageName }.eachCount()
    }
    val packages = remember(packageCounts) {
        packageCounts.keys.sorted()
    }
    val filteredLogs = remember(logs, selectedPackage, searchQuery) {
        val q = searchQuery.trim()
        logs.filter { entry ->
            val pkgOk = selectedPackage == null || entry.packageName == selectedPackage
            val qOk = q.isEmpty() ||
                entry.packageName.contains(q, ignoreCase = true) ||
                entry.fileName.contains(q, ignoreCase = true) ||
                entry.formattedTime.contains(q, ignoreCase = true) ||
                (entry.pid?.contains(q, ignoreCase = true) == true)
            pkgOk && qOk
        }
    }

    fun shareLogs(targets: List<SessionLogEntry>) {
        if (targets.isEmpty()) return
        scope.launch {
            val uriRes = withContext(Dispatchers.IO) {
                runCatching { LogRepository.exportLogsToShareUri(context, targets) }
            }
            uriRes.onSuccess { uri ->
                val mime = if (targets.size == 1) "text/plain" else "application/zip"
                val intent = Intent(Intent.ACTION_SEND).apply {
                    type = mime
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(Intent.createChooser(intent, "分享 Splyra 日志"))
            }.onFailure { err ->
                statusBanner = "导出日志失败: ${err.message ?: err.javaClass.simpleName}"
            }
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
    val topBarKyantBackdrop = if (shaderSupported) rememberKyantLayerBackdrop() else null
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
                Column(modifier = Modifier.fillMaxWidth()) {
                    SplyraAdaptiveTopBar(
                        title = if (selectionMode) "已选 ${selectedIds.size} 份" else "日志",
                        subtitle = if (selectionMode) {
                            "点击卡片切换勾选"
                        } else {
                            "${logs.size} 份会话日志 · ${packages.size} 个应用"
                        },
                        scrollBehavior = scrollBehavior,
                        isContentScrolled = isContentScrolled,
                        backdrop = topBarBackdrop,
                        navigationIcon = {
                            if (selectionMode) {
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.Basic.Close,
                                    contentDescription = "退出多选",
                                    backdrop = topBarKyantBackdrop,
                                    onClick = {
                                        selectionMode = false
                                        selectedIds = emptySet()
                                    },
                                    modifier = Modifier.padding(start = 12.dp),
                                )
                            }
                        },
                        actions = {
                            if (selectionMode) {
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.SelectAll,
                                    contentDescription = "全选/反选",
                                    backdrop = topBarKyantBackdrop,
                                    onClick = {
                                        val visibleIds = filteredLogs.map { it.id }.toSet()
                                        selectedIds = if (selectedIds.containsAll(visibleIds) && visibleIds.isNotEmpty()) {
                                            selectedIds - visibleIds
                                        } else {
                                            selectedIds + visibleIds
                                        }
                                    },
                                )
                                Spacer(modifier = Modifier.width(6.dp))
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.Share,
                                    contentDescription = "批量分享",
                                    backdrop = topBarKyantBackdrop,
                                    onClick = {
                                        shareLogs(logs.filter { it.id in selectedIds })
                                    },
                                )
                                Spacer(modifier = Modifier.width(6.dp))
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.Delete,
                                    contentDescription = "批量删除",
                                    backdrop = topBarKyantBackdrop,
                                    onClick = {
                                        val targets = logs.filter { it.id in selectedIds }
                                        if (targets.isNotEmpty()) {
                                            pendingDeleteLogs = targets
                                        }
                                    },
                                    modifier = Modifier.padding(end = 12.dp),
                                )
                            } else {
                                LiquidIconButton(
                                    onClick = {
                                        manualReloadTick++
                                        statusBanner = "正在扫描会话日志…"
                                    },
                                    backdrop = topBarKyantBackdrop,
                                ) {
                                    Icon(
                                        imageVector = MiuixIcons.Refresh,
                                        contentDescription = "刷新日志列表",
                                        modifier = Modifier.size(19.dp),
                                        tint = MiuixTheme.colorScheme.onSurface,
                                    )
                                }
                                Spacer(modifier = Modifier.width(6.dp))
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.Search,
                                    contentDescription = "筛选检索",
                                    backdrop = topBarKyantBackdrop,
                                    onClick = { showSearchBar = !showSearchBar },
                                )
                                Spacer(modifier = Modifier.width(6.dp))
                                Box(
                                    modifier = Modifier
                                        .padding(end = 12.dp)
                                        .onGloballyPositioned { moreAnchorBounds = it.boundsInWindow() },
                                ) {
                                    SplyraTopBarActionButton(
                                        icon = MiuixIcons.More,
                                        contentDescription = "更多日志操作",
                                        backdrop = topBarKyantBackdrop,
                                        onClick = {
                                            menuState.open(
                                                anchorBounds = moreAnchorBounds,
                                                horizontalAlignment = Alignment.End,
                                                items = listOf(
                                                    GlassMenuItem(
                                                        id = "batch_manage",
                                                        label = "批量管理",
                                                        summary = "勾选导出或删除多份日志",
                                                        icon = MiuixIcons.SelectAll,
                                                        enabled = filteredLogs.isNotEmpty(),
                                                        onClick = { selectionMode = true },
                                                    ),
                                                    GlassMenuItem(
                                                        id = "view_logcat",
                                                        label = "查看应用 Logcat",
                                                        summary = "实时诊断 Splyra 自身运行日志",
                                                        icon = SPLYRA_NOTES_ICON,
                                                        onClick = onOpenLogcat,
                                                    ),
                                                    GlassMenuItem(
                                                        id = "auth_media",
                                                        label = if (mediaTreeUri == null) "授权 Android/media" else "重新授权 Android/media",
                                                        summary = "免 Root 读取宿主包 splyra_logs/",
                                                        icon = MiuixIcons.Unlock,
                                                        onClick = onAuthorizeMedia,
                                                    ),
                                                    GlassMenuItem(
                                                        id = "clear_filtered",
                                                        label = if (selectedPackage == null) "清空全部日志" else "清空当前应用日志",
                                                        summary = "删除列表中可见的 ${filteredLogs.size} 份日志",
                                                        icon = MiuixIcons.Delete,
                                                        enabled = filteredLogs.isNotEmpty(),
                                                        destructive = true,
                                                        showDividerBefore = true,
                                                        onClick = { pendingDeleteLogs = filteredLogs },
                                                    ),
                                                ),
                                            )
                                        },
                                    )
                                }
                            }
                        },
                    )
                    AnimatedVisibility(
                        visible = showSearchBar,
                        enter = expandVertically() + fadeIn(),
                        exit = shrinkVertically() + fadeOut(),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .background(surfaceColor.copy(alpha = 0.96f))
                                .padding(horizontal = 16.dp, vertical = 8.dp),
                        ) {
                            TextField(
                                value = searchQuery,
                                onValueChange = { searchQuery = it },
                                label = "按包名、日志文件名或 PID 筛选",
                                singleLine = true,
                                modifier = Modifier.focusRequester(searchFocusRequester),
                                trailingIcon = if (searchQuery.isNotEmpty()) {
                                    {
                                        IconButton(onClick = { searchQuery = "" }) {
                                            Icon(
                                                imageVector = MiuixIcons.Basic.Close,
                                                contentDescription = "清除筛选",
                                                modifier = Modifier.size(16.dp),
                                            )
                                        }
                                    }
                                } else {
                                    null
                                },
                            )
                        }
                    }
                }
            },
        ) { innerPadding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .let { base -> if (topBarBackdrop != null) base.layerBackdrop(topBarBackdrop) else base }
                    .let { base ->
                        if (topBarKyantBackdrop != null) {
                            base.kyantLayerBackdrop(topBarKyantBackdrop).background(surfaceColor)
                        } else {
                            base
                        }
                    },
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
                    if (mediaTreeUri == null) {
                        item(key = "saf_banner") {
                            SafLogsPromptCard(
                                onAuthorizeMedia = onAuthorizeMedia,
                                onOpenLogcat = onOpenLogcat,
                                modifier = Modifier.padding(horizontal = 16.dp),
                            )
                        }
                    }

                    if (packages.isNotEmpty()) {
                        item(key = "pkg_chips") {
                            PackageFilterStrip(
                                totalCount = logs.size,
                                packages = packages,
                                packageCounts = packageCounts,
                                selectedPackage = selectedPackage,
                                onSelectPackage = { selectedPackage = it },
                            )
                        }
                    }

                    if (filteredLogs.isNotEmpty()) {
                        item(key = "stats_strip") {
                            val totalBytes = filteredLogs.sumOf { it.sizeBytes }
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 20.dp),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    text = "共 ${filteredLogs.size} 份 · ${LogRepository.formatSize(totalBytes)}",
                                    fontSize = 12.sp,
                                    color = MiuixTheme.colorScheme.onSurfaceVariantSummary,
                                )
                                Text(
                                    text = "点击查看 Logcat ↗",
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = MiuixTheme.colorScheme.primary,
                                    modifier = Modifier
                                        .clip(Capsule())
                                        .clickable(onClick = onOpenLogcat)
                                        .padding(horizontal = 8.dp, vertical = 2.dp),
                                )
                            }
                        }
                    }

                    if (!isLoading && hasLoadedOnce && filteredLogs.isEmpty()) {
                        item(key = "empty") {
                            EmptyLogsCard(
                                hasSearch = searchQuery.isNotBlank() || selectedPackage != null,
                                hasSaf = mediaTreeUri != null,
                                onResetFilters = {
                                    searchQuery = ""
                                    selectedPackage = null
                                },
                                onAuthorizeMedia = onAuthorizeMedia,
                                onOpenLogcat = onOpenLogcat,
                                modifier = Modifier.padding(horizontal = 16.dp),
                            )
                        }
                    } else {
                        items(filteredLogs, key = { it.id }) { entry ->
                            val isSelected = entry.id in selectedIds
                            SessionLogCard(
                                entry = entry,
                                selectionMode = selectionMode,
                                isSelected = isSelected,
                                onClick = {
                                    if (selectionMode) {
                                        selectedIds = if (isSelected) selectedIds - entry.id else selectedIds + entry.id
                                        if (selectedIds.isEmpty()) selectionMode = false
                                    } else {
                                        onOpenLog(entry)
                                    }
                                },
                                onLongClick = {
                                    if (!selectionMode) {
                                        selectionMode = true
                                        selectedIds = setOf(entry.id)
                                    }
                                },
                                onMoreClick = { anchor ->
                                    menuState.open(
                                        anchorBounds = anchor,
                                        horizontalAlignment = Alignment.End,
                                        items = listOf(
                                            GlassMenuItem(
                                                id = "view",
                                                label = "查看日志正文",
                                                icon = SPLYRA_NOTES_ICON,
                                                onClick = { onOpenLog(entry) },
                                            ),
                                            GlassMenuItem(
                                                id = "share",
                                                label = "分享导出 (.log)",
                                                icon = MiuixIcons.Share,
                                                onClick = { shareLogs(listOf(entry)) },
                                            ),
                                            GlassMenuItem(
                                                id = "copy_path",
                                                label = "复制日志路径",
                                                icon = MiuixIcons.Edit,
                                                onClick = {
                                                    val cb = context.getSystemService<ClipboardManager>()
                                                    cb?.setPrimaryClip(ClipData.newPlainText("log_path", entry.displayPath))
                                                    statusBanner = "已复制路径: ${entry.fileName}"
                                                },
                                            ),
                                            GlassMenuItem(
                                                id = "delete",
                                                label = "删除日志",
                                                icon = MiuixIcons.Delete,
                                                destructive = true,
                                                showDividerBefore = true,
                                                onClick = { pendingDeleteLogs = listOf(entry) },
                                            ),
                                        ),
                                    )
                                },
                                modifier = Modifier.padding(horizontal = 16.dp),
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
                            contentDescription = "关闭提示",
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

    pendingDeleteLogs?.let { targets ->
        val summary = if (targets.size == 1) {
            "确定要永久删除「${targets.first().fileName}」吗？此操作无法撤销。"
        } else {
            "确定要永久删除选中的 ${targets.size} 份会话日志吗？此操作无法撤销。"
        }
        WindowDialog(
            show = true,
            title = if (targets.size == 1) "删除日志" else "批量删除日志",
            summary = summary,
            onDismissRequest = { pendingDeleteLogs = null },
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    text = "取消",
                    onClick = { pendingDeleteLogs = null },
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    text = "删除",
                    onClick = {
                        pendingDeleteLogs = null
                        scope.launch {
                            val deleted = withContext(Dispatchers.IO) {
                                LogRepository.deleteLogs(context, targets)
                            }
                            selectionMode = false
                            selectedIds = emptySet()
                            manualReloadTick++
                            statusBanner = "已删除 $deleted 份日志文件"
                        }
                    },
                    colors = ButtonDefaults.textButtonColors(
                        color = MiuixTheme.colorScheme.error,
                        textColor = MiuixTheme.colorScheme.onError,
                    ),
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

private val SPLYRA_NOTES_ICON get() = SplyraTabIcons.LogsOutlined

@Composable
private fun PackageFilterStrip(
    totalCount: Int,
    packages: List<String>,
    packageCounts: Map<String, Int>,
    selectedPackage: String?,
    onSelectPackage: (String?) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        FilterChipPill(
            label = "全部 ($totalCount)",
            selected = selectedPackage == null,
            onClick = { onSelectPackage(null) },
        )
        for (pkg in packages) {
            FilterChipPill(
                label = "$pkg (${packageCounts[pkg] ?: 0})",
                selected = selectedPackage == pkg,
                onClick = {
                    onSelectPackage(if (selectedPackage == pkg) null else pkg)
                },
            )
        }
    }
}

@Composable
private fun FilterChipPill(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val bg = if (selected) colors.primary else colors.surfaceContainer
    val fg = if (selected) colors.onPrimary else colors.onSurfaceContainer
    Box(
        modifier = Modifier
            .clip(Capsule())
            .background(bg)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 7.dp),
    ) {
        Text(
            text = label,
            fontSize = 12.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            color = fg,
            maxLines = 1,
        )
    }
}

@Composable
private fun SafLogsPromptCard(
    onAuthorizeMedia: () -> Unit,
    onOpenLogcat: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    Card(
        modifier = modifier
            .fillMaxWidth()
            .splyraCard3DTilt(maxTiltDeg = 5.5f, cornerRadius = 18.dp),
        cornerRadius = 18.dp,
        colors = CardDefaults.defaultColors(
            color = colors.secondaryContainer,
            contentColor = colors.onSecondaryContainer,
        ),
        insideMargin = PaddingValues(16.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = "授权 Android/media 读取目标应用日志",
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onSecondaryContainer,
            )
            Text(
                text = "目标应用运行后会自动把会话日志落盘到 Android/media/<pkg>/splyra_logs/*.log，一次性授权即可免 Root 查看与清理。",
                fontSize = 12.sp,
                color = colors.onSecondaryContainer.copy(alpha = 0.85f),
            )
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TextButton(
                    text = "立即授权",
                    onClick = onAuthorizeMedia,
                    colors = ButtonDefaults.textButtonColorsPrimary(),
                    minHeight = 36.dp,
                    insideMargin = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                )
                TextButton(
                    text = "查看应用 Logcat",
                    onClick = onOpenLogcat,
                    minHeight = 36.dp,
                    insideMargin = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                )
            }
        }
    }
}

@Composable
private fun EmptyLogsCard(
    hasSearch: Boolean,
    hasSaf: Boolean,
    onResetFilters: () -> Unit,
    onAuthorizeMedia: () -> Unit,
    onOpenLogcat: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    Card(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 18.dp,
        insideMargin = PaddingValues(20.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(
                text = if (hasSearch) "没有匹配的会话日志" else "暂无捕获的会话日志",
                fontSize = 16.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onSurfaceContainer,
            )
            Text(
                text = when {
                    hasSearch -> "可以尝试清除关键字或切换包名筛选。"
                    hasSaf -> "启动已注入脚本的目标应用后，splyra_logs/*.log 会自动显示在这里。"
                    else -> "先授权 Android/media 目录，或者查看 Splyra 自身的 Logcat 输出。"
                },
                fontSize = 13.sp,
                color = colors.onSurfaceVariantSummary,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (hasSearch) {
                    TextButton(
                        text = "重置筛选",
                        onClick = onResetFilters,
                        colors = ButtonDefaults.textButtonColorsPrimary(),
                        minHeight = 36.dp,
                    )
                } else if (!hasSaf) {
                    TextButton(
                        text = "授权 Android/media",
                        onClick = onAuthorizeMedia,
                        colors = ButtonDefaults.textButtonColorsPrimary(),
                        minHeight = 36.dp,
                    )
                }
                TextButton(
                    text = "打开 Logcat",
                    onClick = onOpenLogcat,
                    minHeight = 36.dp,
                )
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SessionLogCard(
    entry: SessionLogEntry,
    selectionMode: Boolean,
    isSelected: Boolean,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    onMoreClick: (Rect) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    val containerColor = if (isSelected) colors.primaryContainer else colors.surfaceContainer
    val titleColor = if (isSelected) colors.onPrimaryContainer else colors.onSurfaceContainer
    val subColor = if (isSelected) colors.onPrimaryContainer.copy(alpha = 0.78f) else colors.onSurfaceVariantSummary
    var moreBounds by remember { mutableStateOf(Rect.Zero) }

    Card(
        modifier = modifier
            .fillMaxWidth()
            .splyraCard3DTilt(
                maxTiltDeg = 4.5f,
                pressScale = 0.985f,
                cornerRadius = 18.dp,
            )
            .clip(RoundedCornerShape(18.dp))
            .combinedClickable(
                onClick = onClick,
                onLongClick = onLongClick,
            ),
        cornerRadius = 18.dp,
        colors = CardDefaults.defaultColors(
            color = containerColor,
            contentColor = titleColor,
        ),
        pressFeedbackType = PressFeedbackType.None,
        insideMargin = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (selectionMode) {
                Checkbox(
                    state = if (isSelected) ToggleableState.On else ToggleableState.Off,
                    onClick = onClick,
                )
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = entry.packageName,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = titleColor,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    val badgeBg = if (entry.source == LogSource.SAF_MEDIA) {
                        colors.primary.copy(alpha = 0.14f)
                    } else {
                        colors.tertiaryContainer
                    }
                    val badgeFg = if (entry.source == LogSource.SAF_MEDIA) {
                        colors.primary
                    } else {
                        colors.onTertiaryContainer
                    }
                    Box(
                        modifier = Modifier
                            .clip(Capsule())
                            .background(badgeBg)
                            .padding(horizontal = 8.dp, vertical = 2.dp),
                    ) {
                        Text(
                            text = if (entry.source == LogSource.SAF_MEDIA) "SAF" else "本地",
                            fontSize = 10.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = badgeFg,
                        )
                    }
                }

                Text(
                    text = entry.fileName,
                    fontSize = 12.sp,
                    color = subColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )

                Row(
                    modifier = Modifier.horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    MetaTag(text = entry.formattedTime, fg = subColor, bg = titleColor.copy(alpha = 0.06f))
                    MetaTag(text = LogRepository.formatSize(entry.sizeBytes), fg = subColor, bg = titleColor.copy(alpha = 0.06f))
                    entry.pid?.let { pid ->
                        MetaTag(text = "PID $pid", fg = subColor, bg = titleColor.copy(alpha = 0.06f))
                    }
                    entry.subProcess?.let { proc ->
                        MetaTag(text = ":$proc", fg = colors.primary, bg = colors.primary.copy(alpha = 0.10f))
                    }
                }
            }

            if (!selectionMode) {
                IconButton(
                    onClick = { onMoreClick(moreBounds) },
                    modifier = Modifier.onGloballyPositioned { moreBounds = it.boundsInWindow() },
                ) {
                    Icon(
                        imageVector = MiuixIcons.More,
                        contentDescription = "日志选项",
                        modifier = Modifier.size(20.dp),
                        tint = subColor,
                    )
                }
            }
        }
    }
}

@Composable
private fun MetaTag(
    text: String,
    fg: Color,
    bg: Color,
) {
    Box(
        modifier = Modifier
            .clip(Capsule())
            .background(bg)
            .padding(horizontal = 8.dp, vertical = 2.dp),
    ) {
        Text(
            text = text,
            fontSize = 11.sp,
            color = fg,
            maxLines = 1,
        )
    }
}
