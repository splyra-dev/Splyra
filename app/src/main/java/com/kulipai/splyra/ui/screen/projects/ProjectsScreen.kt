package com.kulipai.splyra.ui.screen.projects

import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.project.ProjectRepository
import com.kulipai.splyra.project.ProjectTemplate
import com.kulipai.splyra.project.SplyraProject
import com.kulipai.splyra.runtime.TargetAppLauncher
import com.kulipai.splyra.ui.SplyraAdaptiveTopBar
import com.kulipai.splyra.ui.SplyraTopBarActionButton
import com.kulipai.splyra.ui.components.GlassMenuItem
import com.kulipai.splyra.ui.components.SplyraGlassMenuHost
import com.kulipai.splyra.ui.components.rememberGlassMenuState
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import com.kyant.shapes.Capsule
import io.github.libxposed.service.XposedService
import kotlinx.coroutines.Dispatchers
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
import top.yukonga.miuix.kmp.icon.extended.Add
import top.yukonga.miuix.kmp.icon.extended.Delete
import top.yukonga.miuix.kmp.icon.extended.Download
import top.yukonga.miuix.kmp.icon.extended.Edit
import top.yukonga.miuix.kmp.icon.extended.Folder
import top.yukonga.miuix.kmp.icon.extended.Import
import top.yukonga.miuix.kmp.icon.extended.More
import top.yukonga.miuix.kmp.icon.extended.Play
import top.yukonga.miuix.kmp.icon.extended.SelectAll
import top.yukonga.miuix.kmp.icon.extended.Share
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.utils.PressFeedbackType
import top.yukonga.miuix.kmp.utils.overScrollVertical
import top.yukonga.miuix.kmp.window.WindowDialog
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@Composable
fun ProjectsScreen(
    lsposedService: XposedService?,
    bottomBarClearance: Dp,
    refreshTick: Int,
    isPageActive: Boolean = true,
    onOpenProject: (SplyraProject) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var projects by remember { mutableStateOf<List<SplyraProject>>(emptyList()) }
    var selectionMode by rememberSaveable { mutableStateOf(false) }
    var selectedIds by rememberSaveable { mutableStateOf(emptySet<String>()) }
    var statusBanner by remember { mutableStateOf<String?>(null) }

    var showCreateDialog by remember { mutableStateOf(false) }
    var pendingDeleteProjects by remember { mutableStateOf<List<SplyraProject>?>(null) }
    val menuState = rememberGlassMenuState()

    fun reloadProjects() {
        projects = ProjectRepository.listProjects(context)
        selectedIds = selectedIds.intersect(projects.map { it.id }.toSet())
        if (selectedIds.isEmpty()) selectionMode = false
    }

    LaunchedEffect(refreshTick) {
        reloadProjects()
    }

    BackHandler(enabled = isPageActive && (selectionMode || menuState.visible)) {
        if (menuState.visible) {
            menuState.dismiss()
        } else {
            selectionMode = false
            selectedIds = emptySet()
        }
    }

    val importLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                val res = withContext(Dispatchers.IO) {
                    runCatching { ProjectRepository.importProjectSly(context, uri) }
                }
                res.onSuccess { imported ->
                    reloadProjects()
                    statusBanner = "已导入项目「${imported.name}」"
                }.onFailure { err ->
                    statusBanner = "导入失败: ${err.message ?: err.javaClass.simpleName}"
                }
            }
        }
    }

    fun shareProjects(targets: List<SplyraProject>) {
        if (targets.isEmpty()) return
        scope.launch {
            val uriRes = withContext(Dispatchers.IO) {
                runCatching { ProjectRepository.exportMultipleProjectsZip(context, targets) }
            }
            uriRes.onSuccess { uri ->
                val mime = if (targets.size == 1) "application/octet-stream" else "application/zip"
                val intent = Intent(Intent.ACTION_SEND).apply {
                    type = mime
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(Intent.createChooser(intent, "导出分享项目"))
            }.onFailure { err ->
                statusBanner = "导出失败: ${err.message}"
            }
        }
    }

    val scopedPackages = remember(lsposedService, refreshTick) {
        runCatching { lsposedService?.scope?.toList()?.sorted() ?: emptyList() }.getOrDefault(emptyList())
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
                Modifier.kyantLayerBackdrop(menuBackdrop).background(surfaceColor)
            } else {
                Modifier
            },
            containerColor = surfaceColor,
            topBar = {
                SplyraAdaptiveTopBar(
                    title = if (selectionMode) "已选 ${selectedIds.size} 项" else "项目",
                    subtitle = if (selectionMode) "点击卡片切换勾选" else "${projects.size} 个本地 LuaJIT 项目",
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
                                    selectedIds = if (selectedIds.size == projects.size) {
                                        emptySet()
                                    } else {
                                        projects.map { it.id }.toSet()
                                    }
                                },
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            SplyraTopBarActionButton(
                                icon = MiuixIcons.Share,
                                contentDescription = "批量分享",
                                backdrop = topBarKyantBackdrop,
                                onClick = {
                                    val targets = projects.filter { it.id in selectedIds }
                                    shareProjects(targets)
                                },
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            SplyraTopBarActionButton(
                                icon = MiuixIcons.Delete,
                                contentDescription = "批量删除",
                                backdrop = topBarKyantBackdrop,
                                onClick = {
                                    val targets = projects.filter { it.id in selectedIds }
                                    if (targets.isNotEmpty()) {
                                        pendingDeleteProjects = targets
                                    }
                                },
                                modifier = Modifier.padding(end = 12.dp),
                            )
                        } else {
                            SplyraTopBarActionButton(
                                icon = MiuixIcons.Import,
                                contentDescription = "导入 .sly",
                                backdrop = topBarKyantBackdrop,
                                onClick = {
                                    importLauncher.launch(arrayOf("*/*"))
                                },
                            )
                            Spacer(modifier = Modifier.width(6.dp))
                            SplyraTopBarActionButton(
                                icon = MiuixIcons.Add,
                                contentDescription = "新建项目",
                                backdrop = topBarKyantBackdrop,
                                onClick = { showCreateDialog = true },
                                modifier = Modifier.padding(end = 12.dp),
                            )
                        }
                    },
                )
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
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    if (!statusBanner.isNullOrBlank()) {
                        item(key = "status_banner") {
                            StatusBannerCard(
                                message = statusBanner.orEmpty(),
                                onDismiss = { statusBanner = null },
                                modifier = Modifier.padding(horizontal = 16.dp),
                            )
                        }
                    }

                    if (projects.isEmpty()) {
                        item(key = "empty_state") {
                            EmptyProjectsCard(
                                onCreateClick = { showCreateDialog = true },
                                onImportClick = { importLauncher.launch(arrayOf("*/*")) },
                                modifier = Modifier.padding(horizontal = 16.dp),
                            )
                        }
                    } else {
                        items(projects, key = { it.id }) { project ->
                            val isSelected = project.id in selectedIds
                            ProjectItemCard(
                                project = project,
                                selectionMode = selectionMode,
                                selected = isSelected,
                                onClick = {
                                    if (selectionMode) {
                                        selectedIds = if (isSelected) selectedIds - project.id else selectedIds + project.id
                                        if (selectedIds.isEmpty()) selectionMode = false
                                    } else {
                                        onOpenProject(project)
                                    }
                                },
                                onLongPress = {
                                    if (!selectionMode) {
                                        selectionMode = true
                                        selectedIds = setOf(project.id)
                                    } else {
                                        selectedIds = if (isSelected) selectedIds - project.id else selectedIds + project.id
                                        if (selectedIds.isEmpty()) selectionMode = false
                                    }
                                },
                                onMoreClick = { anchorBounds ->
                                    menuState.open(
                                        anchorBounds = anchorBounds,
                                        horizontalAlignment = Alignment.End,
                                        items = listOf(
                                            GlassMenuItem(
                                                id = "edit",
                                                label = "进入代码编辑",
                                                icon = MiuixIcons.Edit,
                                                onClick = { onOpenProject(project) },
                                            ),
                                            GlassMenuItem(
                                                id = "push",
                                                label = "推送并运行",
                                                icon = MiuixIcons.Play,
                                                onClick = {
                                                    scope.launch {
                                                        val pushRes = withContext(Dispatchers.IO) {
                                                            ProjectRepository.pushProjectToTarget(context, project, lsposedService)
                                                        }
                                                        statusBanner = if (!pushRes.success || project.targetPackage.isEmpty()) {
                                                            pushRes.message
                                                        } else {
                                                            val launchRes = TargetAppLauncher.restartAndLaunch(context, project.targetPackage)
                                                            "${pushRes.channel} 推送成功 · ${launchRes.message}"
                                                        }
                                                    }
                                                },
                                            ),
                                            GlassMenuItem(
                                                id = "build_apk",
                                                label = "打包独立 APK",
                                                summary = "即将支持",
                                                icon = MiuixIcons.Download,
                                                enabled = false,
                                                onClick = {},
                                            ),
                                            GlassMenuItem(
                                                id = "export",
                                                label = "导出分享 (.sly)",
                                                icon = MiuixIcons.Share,
                                                onClick = { shareProjects(listOf(project)) },
                                            ),
                                            GlassMenuItem(
                                                id = "delete",
                                                label = "删除项目",
                                                icon = MiuixIcons.Delete,
                                                destructive = true,
                                                showDividerBefore = true,
                                                onClick = { pendingDeleteProjects = listOf(project) },
                                            ),
                                        ),
                                    )
                                },
                                modifier = Modifier.padding(horizontal = 16.dp),
                            )
                        }
                    }
                }
            }
        }

        // Permanent floating liquid glass menu host (sibling outside Scaffold to avoid self-sampling)
        SplyraGlassMenuHost(
            state = menuState,
            backdrop = menuBackdrop,
        )
    }

    CreateProjectDialog(
        show = showCreateDialog,
        scopedPackages = scopedPackages,
        onDismiss = { showCreateDialog = false },
        onCreate = { name, pkg, desc, template ->
            val created = ProjectRepository.createProject(context, name, pkg, desc, template)
            showCreateDialog = false
            reloadProjects()
            statusBanner = "已创建项目「${created.name}」"
            onOpenProject(created)
        },
    )

    pendingDeleteProjects?.let { targets ->
        DeleteConfirmationDialog(
            projects = targets,
            onDismiss = { pendingDeleteProjects = null },
            onConfirmDelete = {
                val count = ProjectRepository.deleteProjects(targets)
                pendingDeleteProjects = null
                selectionMode = false
                selectedIds = emptySet()
                reloadProjects()
                statusBanner = "已永久删除 $count 个项目"
            },
        )
    }
}

@Composable
private fun StatusBannerCard(
    message: String,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    Card(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 16.dp,
        colors = CardDefaults.defaultColors(
            color = colors.primaryContainer,
            contentColor = colors.onPrimaryContainer,
        ),
        insideMargin = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        onClick = onDismiss,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = message,
                fontSize = 13.sp,
                color = colors.onPrimaryContainer,
                modifier = Modifier.weight(1f),
            )
            Spacer(modifier = Modifier.width(8.dp))
            Text(
                text = "关闭",
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onPrimaryContainer.copy(alpha = 0.8f),
            )
        }
    }
}

@Composable
private fun EmptyProjectsCard(
    onCreateClick: () -> Unit,
    onImportClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    Card(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 20.dp,
        insideMargin = PaddingValues(24.dp),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Icon(
                imageVector = MiuixIcons.Folder,
                contentDescription = null,
                modifier = Modifier.size(40.dp),
                tint = colors.primary,
            )
            Text(
                text = "暂无本地项目",
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
                color = colors.onSurfaceContainer,
            )
            Text(
                text = "新建一个标准 LuaJIT Hook 工程，或从文件管理器导入已有 .sly 分享包",
                fontSize = 13.sp,
                color = colors.onSurfaceVariantSummary,
            )
            Spacer(modifier = Modifier.height(4.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TextButton(
                    text = "新建项目",
                    onClick = onCreateClick,
                    colors = ButtonDefaults.textButtonColorsPrimary(),
                    minHeight = 38.dp,
                    insideMargin = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                )
                TextButton(
                    text = "导入 .sly",
                    onClick = onImportClick,
                    minHeight = 38.dp,
                    insideMargin = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                )
            }
        }
    }
}

@Composable
private fun ProjectItemCard(
    project: SplyraProject,
    selectionMode: Boolean,
    selected: Boolean,
    onClick: () -> Unit,
    onLongPress: () -> Unit,
    onMoreClick: (Rect) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    val cardColors = if (selected) {
        CardDefaults.defaultColors(
            color = colors.primaryContainer,
            contentColor = colors.onPrimaryContainer,
        )
    } else {
        CardDefaults.defaultColors()
    }
    val primaryTextColor = if (selected) colors.onPrimaryContainer else colors.onSurfaceContainer
    val secondaryTextColor = if (selected) colors.onPrimaryContainer.copy(alpha = 0.78f) else colors.onSurfaceVariantSummary
    val timeText = remember(project.lastModified) {
        SimpleDateFormat("MM-dd HH:mm", Locale.getDefault()).format(Date(project.lastModified))
    }
    var moreBtnBounds by remember { mutableStateOf(Rect.Zero) }

    Card(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 18.dp,
        colors = cardColors,
        pressFeedbackType = PressFeedbackType.Sink,
        insideMargin = PaddingValues(horizontal = 18.dp, vertical = 16.dp),
        onClick = onClick,
        onLongPress = onLongPress,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (selectionMode) {
                Checkbox(
                    state = ToggleableState(selected),
                    onClick = onClick,
                )
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = project.name,
                        fontSize = 17.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = primaryTextColor,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Box(
                        modifier = Modifier
                            .clip(Capsule())
                            .background(colors.primary.copy(alpha = if (selected) 0.22f else 0.14f))
                            .padding(horizontal = 8.dp, vertical = 2.dp),
                    ) {
                        Text(
                            text = "v${project.version}",
                            fontSize = 11.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = if (selected) colors.onPrimaryContainer else colors.primary,
                            maxLines = 1,
                        )
                    }
                }

                Text(
                    text = if (project.targetPackage.isNotEmpty()) {
                        "目标: ${project.targetPackage}"
                    } else {
                        "未绑定目标包名（可在 splyra.json 设置）"
                    },
                    fontSize = 13.sp,
                    color = secondaryTextColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )

                if (project.description.isNotEmpty()) {
                    Text(
                        text = project.description,
                        fontSize = 12.sp,
                        color = secondaryTextColor,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                Text(
                    text = "${project.entry} · ${project.fileCount} 个文件 · 更新于 $timeText",
                    fontSize = 11.sp,
                    color = secondaryTextColor.copy(alpha = 0.85f),
                    maxLines = 1,
                )
            }

            if (!selectionMode) {
                IconButton(
                    onClick = { onMoreClick(moreBtnBounds) },
                    minHeight = 36.dp,
                    minWidth = 36.dp,
                    modifier = Modifier.onGloballyPositioned { moreBtnBounds = it.boundsInWindow() },
                ) {
                    Icon(
                        imageVector = MiuixIcons.More,
                        contentDescription = "项目操作",
                        modifier = Modifier.size(20.dp),
                        tint = secondaryTextColor,
                    )
                }
            }
        }
    }
}

@Composable
private fun CreateProjectDialog(
    show: Boolean,
    scopedPackages: List<String>,
    onDismiss: () -> Unit,
    onCreate: (name: String, targetPkg: String, desc: String, template: ProjectTemplate) -> Unit,
) {
    var name by remember(show) { mutableStateOf("") }
    var targetPkg by remember(show) { mutableStateOf(scopedPackages.firstOrNull().orEmpty()) }
    var description by remember(show) { mutableStateOf("") }
    var template by remember(show) { mutableStateOf(ProjectTemplate.BASIC) }

    val colors = MiuixTheme.colorScheme

    WindowDialog(
        show = show,
        title = "新建 Splyra 项目",
        summary = "生成标准化多文件目录（src/、assets/、dex/、libs/、splyra.json）",
        onDismissRequest = onDismiss,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            TextField(
                value = name,
                onValueChange = { name = it },
                label = "项目名称（例如 MyHook）",
                modifier = Modifier.fillMaxWidth(),
            )
            TextField(
                value = targetPkg,
                onValueChange = { targetPkg = it },
                label = "目标应用包名（可留空）",
                modifier = Modifier.fillMaxWidth(),
            )
            if (scopedPackages.isNotEmpty()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    scopedPackages.take(6).forEach { pkg ->
                        val picked = targetPkg == pkg
                        TextButton(
                            text = pkg,
                            onClick = { targetPkg = pkg },
                            colors = if (picked) ButtonDefaults.textButtonColorsPrimary() else ButtonDefaults.textButtonColors(),
                            minHeight = 30.dp,
                            insideMargin = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                        )
                    }
                }
            }
            TextField(
                value = description,
                onValueChange = { description = it },
                label = "模块简介（可选）",
                modifier = Modifier.fillMaxWidth(),
            )
            Text(
                text = "起手模板",
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onSurfaceVariantSummary,
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ProjectTemplate.entries.forEach { t ->
                    val selected = t == template
                    TextButton(
                        text = t.title,
                        onClick = { template = t },
                        colors = if (selected) ButtonDefaults.textButtonColorsPrimary() else ButtonDefaults.textButtonColors(),
                        minHeight = 34.dp,
                        insideMargin = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                    )
                }
            }
            Text(
                text = template.summary,
                fontSize = 12.sp,
                color = colors.onSurfaceVariantSummary,
            )
            Spacer(modifier = Modifier.height(4.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    text = "取消",
                    onClick = onDismiss,
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    text = "创建并打开",
                    onClick = { onCreate(name, targetPkg, description, template) },
                    colors = ButtonDefaults.textButtonColorsPrimary(),
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

@Composable
private fun DeleteConfirmationDialog(
    projects: List<SplyraProject>,
    onDismiss: () -> Unit,
    onConfirmDelete: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val summary = if (projects.size == 1) {
        "确定要永久删除项目「${projects.first().name}」及其全部源码与资源文件吗？此操作不可撤销。"
    } else {
        "确定要永久删除选中的 ${projects.size} 个项目（${projects.joinToString("、") { it.name }}）吗？此操作不可撤销。"
    }
    WindowDialog(
        show = true,
        title = "确认删除",
        summary = summary,
        onDismissRequest = onDismiss,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            TextButton(
                text = "取消",
                onClick = onDismiss,
                modifier = Modifier.weight(1f),
            )
            TextButton(
                text = "确认删除",
                onClick = onConfirmDelete,
                colors = ButtonDefaults.textButtonColors(
                    color = colors.error,
                    textColor = colors.onError,
                ),
                modifier = Modifier.weight(1f),
            )
        }
    }
}
