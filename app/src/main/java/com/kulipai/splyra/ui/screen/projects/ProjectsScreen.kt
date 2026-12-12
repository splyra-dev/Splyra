package com.kulipai.splyra.ui.screen.projects

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.R
import com.kulipai.splyra.logs.LogRepository
import com.kulipai.splyra.project.DeployedScriptItem
import com.kulipai.splyra.project.DeploymentRepository
import com.kulipai.splyra.project.ProjectMode
import com.kulipai.splyra.project.ProjectRepository
import com.kulipai.splyra.project.ProjectTemplate
import com.kulipai.splyra.project.SplyraProject
import com.kulipai.splyra.runtime.TargetAppLauncher
import com.kulipai.splyra.ui.SplyraAdaptiveTopBar
import com.kulipai.splyra.ui.SplyraTopBarActionButton
import com.kulipai.splyra.ui.components.GlassMenuItem
import com.kulipai.splyra.ui.components.LocalSplyraToast
import com.kulipai.splyra.ui.components.SplyraGlassMenuHost
import com.kulipai.splyra.ui.components.glassMenuAnchorTarget
import com.kulipai.splyra.ui.components.liquid.LiquidButtonGroup
import com.kulipai.splyra.ui.components.motion.SplyraBlurText
import com.kulipai.splyra.ui.components.motion.SplyraBlurTransitions
import com.kulipai.splyra.ui.components.rememberGlassMenuState
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import com.kyant.shapes.Capsule
import io.github.libxposed.service.XposedService
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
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
import top.yukonga.miuix.kmp.basic.Switch
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.basic.TextButton
import top.yukonga.miuix.kmp.basic.TextField
import top.yukonga.miuix.kmp.blur.layerBackdrop
import top.yukonga.miuix.kmp.blur.rememberLayerBackdrop
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.icon.extended.Add
import top.yukonga.miuix.kmp.icon.extended.Close2
import top.yukonga.miuix.kmp.icon.extended.Delete
import top.yukonga.miuix.kmp.icon.extended.Download
import top.yukonga.miuix.kmp.icon.extended.Edit
import top.yukonga.miuix.kmp.icon.extended.Folder
import top.yukonga.miuix.kmp.icon.extended.Import
import top.yukonga.miuix.kmp.icon.extended.More
import top.yukonga.miuix.kmp.icon.extended.Notes
import top.yukonga.miuix.kmp.icon.extended.Play
import top.yukonga.miuix.kmp.icon.extended.Refresh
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

private enum class ProjectsTabMode {
    LOCAL,
    DEPLOYED,
}

@Composable
fun ProjectsScreen(
    lsposedService: XposedService?,
    mediaTreeUri: Uri?,
    bottomBarClearance: Dp,
    refreshTick: Int,
    isPageActive: Boolean = true,
    onOpenProject: (SplyraProject) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var activeTab by rememberSaveable { mutableStateOf(ProjectsTabMode.LOCAL) }
    var projects by remember { mutableStateOf<List<SplyraProject>>(emptyList()) }
    var deployments by remember { mutableStateOf<List<DeployedScriptItem>>(emptyList()) }
    var selectionMode by rememberSaveable { mutableStateOf(false) }
    var selectedIds by rememberSaveable { mutableStateOf(emptySet<String>()) }
    val toast = LocalSplyraToast.current

    var showCreateDialog by remember { mutableStateOf(false) }
    var pendingBuildProject by remember { mutableStateOf<SplyraProject?>(null) }
    var pendingDeleteProjects by remember { mutableStateOf<List<SplyraProject>?>(null) }
    var pendingRemoveDeployment by remember { mutableStateOf<DeployedScriptItem?>(null) }
    var confirmClearAllDeployments by remember { mutableStateOf(false) }
    val menuState = rememberGlassMenuState()

    fun reloadProjects() {
        projects = ProjectRepository.listProjects(context)
        selectedIds = selectedIds.intersect(projects.map { it.id }.toSet())
        if (selectedIds.isEmpty()) selectionMode = false
    }

    fun reloadDeployments() {
        scope.launch {
            deployments = withContext(Dispatchers.IO) {
                DeploymentRepository.listDeployments(context, lsposedService)
            }
        }
    }

    val toggleJobs = remember { mutableMapOf<String, Job>() }

    fun toggleDeploymentPause(item: DeployedScriptItem, nextPaused: Boolean) {
        deployments = deployments.map { current ->
            if (current.deploymentKey == item.deploymentKey) {
                current.copy(isPaused = nextPaused)
            } else {
                current
            }
        }
        toggleJobs[item.deploymentKey]?.cancel()
        toggleJobs[item.deploymentKey] = scope.launch {
            val ok = withContext(Dispatchers.IO) {
                DeploymentRepository.setPaused(context, lsposedService, item, nextPaused)
            }
            if (!ok) {
                deployments = deployments.map { current ->
                    if (current.deploymentKey == item.deploymentKey) {
                        current.copy(isPaused = !nextPaused)
                    } else {
                        current
                    }
                }
                toast.error(context.getString(R.string.projects_toggle_pause_failed))
            } else {
                toast.info(
                    if (nextPaused) {
                        context.getString(R.string.projects_paused_hint, item.appLabel)
                    } else {
                        context.getString(R.string.projects_resumed_hint, item.appLabel)
                    },
                )
            }
        }
    }

    fun toggleProjectLog(project: SplyraProject) {
        val nextEnabled = !project.logEnabled
        scope.launch {
            withContext(Dispatchers.IO) {
                ProjectRepository.setProjectLogEnabled(context, project, nextEnabled)
                DeploymentRepository.setLogEnabledForProject(context, lsposedService, project, nextEnabled)
            }
            reloadProjects()
            reloadDeployments()
            toast.info(
                context.getString(
                    if (nextEnabled) R.string.projects_log_toggled_on else R.string.projects_log_toggled_off,
                    project.name,
                ),
            )
        }
    }

    fun toggleDeploymentLog(item: DeployedScriptItem, matchedProject: SplyraProject?) {
        val nextEnabled = !item.logEnabled
        scope.launch {
            withContext(Dispatchers.IO) {
                matchedProject?.let { ProjectRepository.setProjectLogEnabled(context, it, nextEnabled) }
                DeploymentRepository.setLogEnabled(context, lsposedService, item, nextEnabled)
            }
            reloadProjects()
            reloadDeployments()
            toast.info(
                context.getString(
                    if (nextEnabled) R.string.projects_log_toggled_on else R.string.projects_log_toggled_off,
                    item.projectName ?: item.appLabel,
                ),
            )
        }
    }

    LaunchedEffect(refreshTick, lsposedService, mediaTreeUri) {
        reloadProjects()
        deployments = withContext(Dispatchers.IO) {
            DeploymentRepository.listDeployments(context, lsposedService)
        }
    }

    fun findDeployedForProject(project: SplyraProject): DeployedScriptItem? {
        if (project.targetPackage.isBlank()) return null
        val slot = ProjectRepository.sanitizeSlotId(project.id)
        return deployments.firstOrNull { !it.isGlobalDefault && it.projectId == project.id }
            ?: deployments.firstOrNull {
                !it.isGlobalDefault && it.slotId == slot && it.packageName == project.targetPackage
            }
            ?: deployments.firstOrNull {
                !it.isGlobalDefault &&
                    it.slotId == null &&
                    it.packageName == project.targetPackage &&
                    (it.matchedLocalProjectId == project.id || it.projectName == project.name)
            }
    }

    LaunchedEffect(isPageActive) {
        if (!isPageActive) {
            menuState.dismiss()
        }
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
                    toast.success(context.getString(R.string.projects_import_done, imported.name))
                }.onFailure { err ->
                    toast.error(context.getString(R.string.projects_import_failed, err.message ?: err.javaClass.simpleName))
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
                context.startActivity(Intent.createChooser(intent, context.getString(R.string.projects_export_chooser)))
            }.onFailure { err ->
                toast.error(context.getString(R.string.projects_export_failed, err.message ?: ""))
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
                val activeCount = deployments.count { !it.isPaused }
                SplyraAdaptiveTopBar(
                    title = when {
                        selectionMode -> context.getString(R.string.projects_selected_count, selectedIds.size)
                        else -> context.getString(R.string.projects_title)
                    },
                    subtitle = when {
                        selectionMode -> context.getString(R.string.projects_selection_hint)
                        activeTab == ProjectsTabMode.LOCAL -> context.getString(R.string.projects_count_local, projects.size, deployments.size)
                        else -> context.getString(R.string.projects_count_deployed, deployments.size, activeCount)
                    },
                    scrollBehavior = scrollBehavior,
                    isContentScrolled = isContentScrolled,
                    backdrop = topBarBackdrop,
                    navigationIcon = {
                        if (selectionMode) {
                            SplyraTopBarActionButton(
                                icon = MiuixIcons.Basic.Close,
                                contentDescription = stringResource(R.string.projects_exit_selection),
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
                            LiquidButtonGroup(
                                backdrop = topBarKyantBackdrop,
                                modifier = Modifier.padding(end = 12.dp),
                            ) {
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.SelectAll,
                                    contentDescription = stringResource(R.string.projects_select_toggle),
                                    backdrop = topBarKyantBackdrop,
                                    onClick = {
                                        selectedIds = if (selectedIds.size == projects.size) {
                                            emptySet()
                                        } else {
                                            projects.map { it.id }.toSet()
                                        }
                                    },
                                )
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.Share,
                                    contentDescription = stringResource(R.string.projects_batch_share),
                                    backdrop = topBarKyantBackdrop,
                                    onClick = {
                                        val targets = projects.filter { it.id in selectedIds }
                                        shareProjects(targets)
                                    },
                                )
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.Delete,
                                    contentDescription = stringResource(R.string.projects_batch_delete),
                                    backdrop = topBarKyantBackdrop,
                                    onClick = {
                                        val targets = projects.filter { it.id in selectedIds }
                                        if (targets.isNotEmpty()) {
                                            pendingDeleteProjects = targets
                                        }
                                    },
                                )
                            }
                        } else if (activeTab == ProjectsTabMode.DEPLOYED) {
                            if (deployments.isNotEmpty()) {
                                LiquidButtonGroup(
                                    backdrop = topBarKyantBackdrop,
                                    modifier = Modifier.padding(end = 12.dp),
                                ) {
                                    SplyraTopBarActionButton(
                                        icon = MiuixIcons.Refresh,
                                        contentDescription = stringResource(R.string.projects_refresh_deployed),
                                        backdrop = topBarKyantBackdrop,
                                        onClick = {
                                            reloadDeployments()
                                            toast.success(context.getString(R.string.projects_refreshed))
                                        },
                                    )
                                    SplyraTopBarActionButton(
                                        icon = MiuixIcons.Delete,
                                        contentDescription = stringResource(R.string.projects_clear_all),
                                        backdrop = topBarKyantBackdrop,
                                        onClick = { confirmClearAllDeployments = true },
                                    )
                                }
                            } else {
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.Refresh,
                                    contentDescription = stringResource(R.string.projects_refresh_deployed),
                                    backdrop = topBarKyantBackdrop,
                                    onClick = {
                                        reloadDeployments()
                                        toast.success(context.getString(R.string.projects_refreshed))
                                    },
                                    modifier = Modifier.padding(end = 12.dp),
                                )
                            }
                        } else {
                            LiquidButtonGroup(
                                backdrop = topBarKyantBackdrop,
                                modifier = Modifier.padding(end = 12.dp),
                            ) {
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.Import,
                                    contentDescription = stringResource(R.string.projects_import_sly),
                                    backdrop = topBarKyantBackdrop,
                                    onClick = {
                                        importLauncher.launch(arrayOf("*/*"))
                                    },
                                )
                                SplyraTopBarActionButton(
                                    icon = MiuixIcons.Add,
                                    contentDescription = stringResource(R.string.projects_new),
                                    backdrop = topBarKyantBackdrop,
                                    onClick = { showCreateDialog = true },
                                )
                            }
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
                    if (!selectionMode) {
                        item(key = "projects_tab_switcher") {
                            ProjectsSegmentedSwitcher(
                                activeTab = activeTab,
                                localCount = projects.size,
                                deployedCount = deployments.size,
                                onSelectTab = { next ->
                                    activeTab = next
                                    if (next == ProjectsTabMode.DEPLOYED) {
                                        reloadDeployments()
                                    }
                                },
                                modifier = Modifier.padding(horizontal = 16.dp),
                            )
                        }
                    }

                    if (activeTab == ProjectsTabMode.LOCAL) {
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
                                val deployedItem = remember(deployments, project.id, project.targetPackage, project.name) {
                                    findDeployedForProject(project)
                                }
                                ProjectItemCard(
                                    project = project,
                                    deployedItem = deployedItem,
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
                                        val items = buildList {
                                            add(
                                                GlassMenuItem(
                                                    id = "edit",
                                                    label = context.getString(R.string.projects_menu_edit),
                                                    icon = MiuixIcons.Edit,
                                                    onClick = { onOpenProject(project) },
                                                ),
                                            )
                                            add(
                                                GlassMenuItem(
                                                    id = "push",
                                                    label = context.getString(R.string.projects_menu_push),
                                                    icon = MiuixIcons.Play,
                                                    onClick = {
                                                        scope.launch {
                                                            val pushRes = withContext(Dispatchers.IO) {
                                                                ProjectRepository.pushProjectToTarget(context, project, lsposedService)
                                                            }
                                                            reloadDeployments()
                                                            if (!pushRes.success || project.targetPackage.isEmpty()) {
                                                                toast.warning(pushRes.message)
                                                            } else {
                                                                val launchRes = TargetAppLauncher.restartAndLaunch(context, project.targetPackage)
                                                                toast.success(context.getString(R.string.projects_push_ok, pushRes.channel, launchRes.message))
                                                            }
                                                        }
                                                    },
                                                ),
                                            )
                                            if (deployedItem != null) {
                                                val nextPaused = !deployedItem.isPaused
                                                add(
                                                    GlassMenuItem(
                                                        id = "toggle_pause_deployed",
                                                        label = context.getString(if (nextPaused) R.string.projects_menu_pause else R.string.projects_menu_resume),
                                                        icon = if (nextPaused) MiuixIcons.Close2 else MiuixIcons.Play,
                                                        onClick = { toggleDeploymentPause(deployedItem, nextPaused) },
                                                    ),
                                                )
                                                add(
                                                    GlassMenuItem(
                                                        id = "remove_deployed",
                                                        label = context.getString(R.string.projects_menu_clear_deployed),
                                                        icon = MiuixIcons.Delete,
                                                        onClick = { pendingRemoveDeployment = deployedItem },
                                                    ),
                                                )
                                            }
                                            add(
                                                GlassMenuItem(
                                                    id = "toggle_log",
                                                    label = context.getString(R.string.projects_menu_log_file),
                                                    summary = context.getString(
                                                        if (project.logEnabled) R.string.projects_log_on else R.string.projects_log_off,
                                                    ),
                                                    icon = MiuixIcons.Regular.Notes,
                                                    selected = project.logEnabled,
                                                    onClick = { toggleProjectLog(project) },
                                                ),
                                            )
                                            add(
                                                GlassMenuItem(
                                                    id = "build_apk",
                                                    label = context.getString(R.string.projects_menu_build_apk),
                                                    icon = MiuixIcons.Download,
                                                    onClick = { pendingBuildProject = project },
                                                ),
                                            )
                                            add(
                                                GlassMenuItem(
                                                    id = "export",
                                                    label = context.getString(R.string.projects_menu_export),
                                                    icon = MiuixIcons.Share,
                                                    onClick = { shareProjects(listOf(project)) },
                                                ),
                                            )
                                            add(
                                                GlassMenuItem(
                                                    id = "delete",
                                                    label = context.getString(R.string.projects_menu_delete),
                                                    icon = MiuixIcons.Delete,
                                                    destructive = true,
                                                    showDividerBefore = true,
                                                    onClick = { pendingDeleteProjects = listOf(project) },
                                                ),
                                            )
                                        }
                                        menuState.open(
                                            anchorBounds = anchorBounds,
                                            horizontalAlignment = Alignment.End,
                                            anchorKey = "project_${project.id}",
                                            items = items,
                                        )
                                    },
                                    modifier = Modifier.padding(horizontal = 16.dp),
                                )
                            }
                        }
                    } else {
                        if (deployments.isEmpty()) {
                            item(key = "empty_deployed") {
                                EmptyDeploymentsCard(
                                    onBackToProjects = { activeTab = ProjectsTabMode.LOCAL },
                                    modifier = Modifier.padding(horizontal = 16.dp),
                                )
                            }
                        } else {
                            items(
                                deployments,
                                key = { "dep_${it.deploymentKey}" },
                            ) { item ->
                                DeployedScriptCard(
                                    item = item,
                                    onTogglePause = { nextPaused ->
                                        toggleDeploymentPause(item, nextPaused)
                                    },
                                    onMoreClick = { anchorBounds ->
                                        val menuItems = buildList {
                                            if (!item.isGlobalDefault) {
                                                add(
                                                    GlassMenuItem(
                                                        id = "restart_target",
                                                        label = context.getString(R.string.projects_menu_restart_target),
                                                        icon = MiuixIcons.Play,
                                                        onClick = {
                                                            scope.launch {
                                                                val res = TargetAppLauncher.restartAndLaunch(context, item.packageName)
                                                                if (res.launched) {
                                                                    toast.success(res.message)
                                                                } else {
                                                                    toast.warning(res.message)
                                                                }
                                                            }
                                                        },
                                                    ),
                                                )
                                            }
                                            val matchedProject = item.matchedLocalProjectId?.let { id ->
                                                projects.firstOrNull { it.id == id }
                                            }
                                            if (item.slotId != null) {
                                                add(
                                                    GlassMenuItem(
                                                        id = "toggle_log_deployed",
                                                        label = context.getString(R.string.projects_menu_log_file),
                                                        summary = context.getString(
                                                            if (item.logEnabled) R.string.projects_log_on else R.string.projects_log_off,
                                                        ),
                                                        icon = MiuixIcons.Regular.Notes,
                                                        selected = item.logEnabled,
                                                        onClick = { toggleDeploymentLog(item, matchedProject) },
                                                    ),
                                                )
                                            }
                                            if (matchedProject != null) {
                                                add(
                                                    GlassMenuItem(
                                                        id = "open_local_project",
                                                        label = context.getString(R.string.projects_menu_open_project, matchedProject.name),
                                                        icon = MiuixIcons.Edit,
                                                        onClick = { onOpenProject(matchedProject) },
                                                    ),
                                                )
                                            }
                                            add(
                                                GlassMenuItem(
                                                    id = "remove_deployment",
                                                    label = context.getString(R.string.projects_menu_purge),
                                                    icon = MiuixIcons.Delete,
                                                    destructive = true,
                                                    showDividerBefore = isNotEmpty(),
                                                    onClick = { pendingRemoveDeployment = item },
                                                ),
                                            )
                                        }
                                        menuState.open(
                                            anchorBounds = anchorBounds,
                                            horizontalAlignment = Alignment.End,
                                            anchorKey = "deployed_${item.deploymentKey}",
                                            items = menuItems,
                                        )
                                    },
                                    modifier = Modifier
                                        .animateItem()
                                        .padding(horizontal = 16.dp),
                                )
                            }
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
            toast.success(context.getString(R.string.projects_created, created.name))
            onOpenProject(created)
        },
    )

    pendingDeleteProjects?.let { targets ->
        DeleteConfirmationDialog(
            projects = targets,
            onDismiss = { pendingDeleteProjects = null },
            onConfirmDelete = {
                pendingDeleteProjects = null
                selectionMode = false
                selectedIds = emptySet()
                scope.launch {
                    val (count, purged) = withContext(Dispatchers.IO) {
                        val removedDeps = DeploymentRepository.removeDeploymentsForProjects(context, lsposedService, targets)
                        val deletedProjs = ProjectRepository.deleteProjects(targets)
                        deletedProjs to removedDeps
                    }
                    reloadProjects()
                    reloadDeployments()
                    if (purged > 0) {
                        toast.success(context.getString(R.string.projects_deleted_with_deploy_count, count, purged))
                    } else {
                        toast.success(context.getString(R.string.projects_deleted_count, count))
                    }
                }
            },
        )
    }

    pendingRemoveDeployment?.let { target ->
        val colors = MiuixTheme.colorScheme
        WindowDialog(
            show = true,
            title = stringResource(R.string.projects_purge_title),
            summary = stringResource(
                R.string.projects_purge_summary,
                target.channels.joinToString(" / ") { it.label },
                target.appLabel,
                target.packageName,
            ),
            onDismissRequest = { pendingRemoveDeployment = null },
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    text = stringResource(R.string.action_cancel),
                    onClick = { pendingRemoveDeployment = null },
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    text = stringResource(R.string.projects_purge_confirm),
                    onClick = {
                        pendingRemoveDeployment = null
                        scope.launch {
                            withContext(Dispatchers.IO) {
                                DeploymentRepository.removeDeployment(context, lsposedService, target)
                            }
                            reloadDeployments()
                            toast.success(context.getString(R.string.projects_purged, target.appLabel))
                        }
                    },
                    colors = ButtonDefaults.textButtonColors(
                        color = colors.error,
                        textColor = colors.onError,
                    ),
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }

    if (confirmClearAllDeployments) {
        val colors = MiuixTheme.colorScheme
        WindowDialog(
            show = true,
            title = stringResource(R.string.projects_clear_all_title),
            summary = stringResource(R.string.projects_clear_all_summary, deployments.size),
            onDismissRequest = { confirmClearAllDeployments = false },
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    text = stringResource(R.string.action_cancel),
                    onClick = { confirmClearAllDeployments = false },
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    text = stringResource(R.string.projects_clear_all_confirm),
                    onClick = {
                        confirmClearAllDeployments = false
                        scope.launch {
                            val cleared = withContext(Dispatchers.IO) {
                                DeploymentRepository.clearAllDeployments(context, lsposedService)
                            }
                            reloadDeployments()
                            toast.success(context.getString(R.string.projects_cleared_count, cleared))
                        }
                    },
                    colors = ButtonDefaults.textButtonColors(
                        color = colors.error,
                        textColor = colors.onError,
                    ),
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }

    StandaloneBuildDialog(
        show = pendingBuildProject != null,
        project = pendingBuildProject,
        onDismiss = { pendingBuildProject = null },
    )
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
                text = stringResource(R.string.projects_empty_title),
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
                color = colors.onSurfaceContainer,
            )
            Text(
                text = stringResource(R.string.projects_empty_desc),
                fontSize = 13.sp,
                color = colors.onSurfaceVariantSummary,
            )
            Spacer(modifier = Modifier.height(4.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TextButton(
                    text = stringResource(R.string.projects_new),
                    onClick = onCreateClick,
                    colors = ButtonDefaults.textButtonColorsPrimary(),
                    minHeight = 38.dp,
                    insideMargin = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                )
                TextButton(
                    text = stringResource(R.string.projects_import_sly),
                    onClick = onImportClick,
                    minHeight = 38.dp,
                    insideMargin = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                )
            }
        }
    }
}

@Composable
private fun ProjectsSegmentedSwitcher(
    activeTab: ProjectsTabMode,
    localCount: Int,
    deployedCount: Int,
    onSelectTab: (ProjectsTabMode) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(Capsule())
            .background(colors.surfaceContainerHighest.copy(alpha = 0.72f))
            .padding(4.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        listOf(
            ProjectsTabMode.LOCAL to stringResource(R.string.projects_tab_local, localCount),
            ProjectsTabMode.DEPLOYED to stringResource(R.string.projects_tab_deployed, deployedCount),
        ).forEach { (tab, label) ->
            val selected = tab == activeTab
            Box(
                modifier = Modifier
                    .weight(1f)
                    .clip(Capsule())
                    .background(if (selected) colors.surface else colors.surface.copy(alpha = 0f))
                    .clickable { onSelectTab(tab) }
                    .padding(vertical = 8.dp),
                contentAlignment = Alignment.Center,
            ) {
                SplyraBlurText(
                    text = label,
                    fontSize = 13.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                    color = if (selected) colors.primary else colors.onSurfaceVariantSummary,
                    maxLines = 1,
                    transition = SplyraBlurTransitions.Subtle,
                )
            }
        }
    }
}

@Composable
private fun EmptyDeploymentsCard(
    onBackToProjects: () -> Unit,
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
                imageVector = MiuixIcons.Play,
                contentDescription = null,
                modifier = Modifier.size(38.dp),
                tint = colors.primary,
            )
            Text(
                text = stringResource(R.string.projects_deployed_empty_title),
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
                color = colors.onSurfaceContainer,
            )
            Text(
                text = stringResource(R.string.projects_deployed_empty_desc),
                fontSize = 13.sp,
                color = colors.onSurfaceVariantSummary,
            )
            Spacer(modifier = Modifier.height(4.dp))
            TextButton(
                text = stringResource(R.string.projects_view_local),
                onClick = onBackToProjects,
                colors = ButtonDefaults.textButtonColorsPrimary(),
                minHeight = 38.dp,
                insideMargin = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DeployedScriptCard(
    item: DeployedScriptItem,
    onTogglePause: (Boolean) -> Unit,
    onMoreClick: (Rect) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    var moreBtnBounds by remember { mutableStateOf(Rect.Zero) }
    val sizeText = remember(item.totalBytes) { LogRepository.formatSize(item.totalBytes) }
    val payloadLabel = when {
        item.isBundle && item.hasResBundle -> "Bundle (code + res)"
        item.isBundle -> "Bundle (code)"
        else -> stringResource(R.string.projects_single_script)
    }

    Card(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 18.dp,
        insideMargin = PaddingValues(horizontal = 18.dp, vertical = 14.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = item.appLabel,
                            fontSize = 16.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.onSurfaceContainer,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        Box(
                            modifier = Modifier
                                .clip(Capsule())
                                .background(
                                    if (item.isPaused) {
                                        colors.surfaceContainerHighest
                                    } else {
                                        colors.primaryContainer
                                    },
                                )
                                .padding(horizontal = 8.dp, vertical = 2.dp),
                        ) {
                            SplyraBlurText(
                                text = stringResource(if (item.isPaused) R.string.projects_state_paused else R.string.projects_state_running),
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = if (item.isPaused) colors.onSurfaceVariantSummary else colors.onPrimaryContainer,
                                maxLines = 1,
                                transition = SplyraBlurTransitions.Replace,
                            )
                        }
                    }

                    if (!item.isGlobalDefault) {
                        Text(
                            text = item.packageName,
                            fontSize = 12.sp,
                            color = colors.onSurfaceVariantSummary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }

                if (!item.isGlobalDefault) {
                    Switch(
                        checked = !item.isPaused,
                        onCheckedChange = { enabled -> onTogglePause(!enabled) },
                    )
                }

                IconButton(
                    onClick = { onMoreClick(moreBtnBounds) },
                    minHeight = 34.dp,
                    minWidth = 34.dp,
                    modifier = Modifier.onGloballyPositioned { moreBtnBounds = it.boundsInWindow() },
                ) {
                    Icon(
                        imageVector = MiuixIcons.More,
                        contentDescription = stringResource(R.string.projects_deploy_actions),
                        modifier = Modifier.size(19.dp),
                        tint = colors.onSurfaceVariantSummary,
                    )
                }
            }

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                item.channels.forEach { channel ->
                    Box(
                        modifier = Modifier
                            .clip(Capsule())
                            .background(colors.primary.copy(alpha = 0.12f))
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                    ) {
                        Text(
                            text = channel.label,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Medium,
                            color = colors.primary,
                        )
                    }
                }
                if (!item.projectName.isNullOrBlank()) {
                    val verSuffix = item.projectVersion?.let { " v$it" }.orEmpty()
                    Box(
                        modifier = Modifier
                            .clip(Capsule())
                            .background(colors.surfaceContainerHighest)
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                    ) {
                        Text(
                            text = "${stringResource(R.string.projects_item_project)}: ${item.projectName}$verSuffix",
                            fontSize = 11.sp,
                            color = colors.onSurfaceVariantSummary,
                            maxLines = 1,
                        )
                    }
                }
                Box(
                    modifier = Modifier
                        .clip(Capsule())
                        .background(colors.surfaceContainerHighest)
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                ) {
                    Text(
                        text = "$payloadLabel · $sizeText",
                        fontSize = 11.sp,
                        color = colors.onSurfaceVariantSummary,
                        maxLines = 1,
                    )
                }
                if (item.slotId != null && !item.logEnabled) {
                    Box(
                        modifier = Modifier
                            .clip(Capsule())
                            .background(colors.errorContainer.copy(alpha = 0.72f))
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                    ) {
                        Text(
                            text = stringResource(R.string.projects_log_disabled_badge),
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Medium,
                            color = colors.onErrorContainer,
                            maxLines = 1,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ProjectItemCard(
    project: SplyraProject,
    deployedItem: DeployedScriptItem?,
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
                    if (deployedItem != null) {
                        Box(
                            modifier = Modifier
                                .clip(Capsule())
                                .background(
                                    if (deployedItem.isPaused) {
                                        colors.surfaceContainerHighest
                                    } else {
                                        colors.primaryContainer
                                    },
                                )
                                .padding(horizontal = 8.dp, vertical = 2.dp),
                        ) {
                            Text(
                                text = stringResource(if (deployedItem.isPaused) R.string.projects_state_paused else R.string.projects_state_running),
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = if (deployedItem.isPaused) {
                                    colors.onSurfaceVariantSummary
                                } else {
                                    colors.onPrimaryContainer
                                },
                                maxLines = 1,
                            )
                        }
                    }
                    if (project.mode == ProjectMode.SANDBOX) {
                        Box(
                            modifier = Modifier
                                .clip(Capsule())
                                .background(colors.primaryContainer)
                                .padding(horizontal = 8.dp, vertical = 2.dp),
                        ) {
                            Text(
                                text = stringResource(R.string.projects_sandbox_badge),
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.onPrimaryContainer,
                                maxLines = 1,
                            )
                        }
                    }
                    if (!project.logEnabled) {
                        Box(
                            modifier = Modifier
                                .clip(Capsule())
                                .background(colors.errorContainer.copy(alpha = 0.72f))
                                .padding(horizontal = 8.dp, vertical = 2.dp),
                        ) {
                            Text(
                                text = stringResource(R.string.projects_log_disabled_badge),
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.onErrorContainer,
                                maxLines = 1,
                            )
                        }
                    }
                }

                Text(
                    text = if (project.targetPackage.isNotEmpty()) {
                        "${stringResource(R.string.projects_item_target)}: ${project.targetPackage}"
                    } else if (project.mode == ProjectMode.SANDBOX) {
                        stringResource(R.string.projects_sandbox_target)
                    } else {
                        stringResource(R.string.projects_no_target_pkg)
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
                    text = stringResource(R.string.projects_item_meta, project.entry, project.fileCount, timeText),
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
                        contentDescription = stringResource(R.string.projects_item_actions),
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

    val context = LocalContext.current
    val colors = MiuixTheme.colorScheme

    WindowDialog(
        show = show,
        title = stringResource(R.string.projects_new_title),
        summary = stringResource(R.string.projects_new_summary),
        onDismissRequest = onDismiss,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            TextField(
                value = name,
                onValueChange = { name = it },
                label = stringResource(R.string.projects_field_name),
                modifier = Modifier.fillMaxWidth(),
            )
            TextField(
                value = targetPkg,
                onValueChange = { targetPkg = it },
                label = stringResource(
                    if (template == ProjectTemplate.SANDBOX) {
                        R.string.projects_field_package_optional
                    } else {
                        R.string.projects_field_package
                    },
                ),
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
                label = stringResource(R.string.projects_field_desc),
                modifier = Modifier.fillMaxWidth(),
            )
            Text(
                text = stringResource(R.string.projects_field_template),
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
                        text = t.title(context),
                        onClick = {
                            if (t == ProjectTemplate.SANDBOX && targetPkg == scopedPackages.firstOrNull().orEmpty()) {
                                targetPkg = ""
                            } else if (t != ProjectTemplate.SANDBOX && targetPkg.isBlank()) {
                                targetPkg = scopedPackages.firstOrNull().orEmpty()
                            }
                            template = t
                        },
                        colors = if (selected) ButtonDefaults.textButtonColorsPrimary() else ButtonDefaults.textButtonColors(),
                        minHeight = 34.dp,
                        insideMargin = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                    )
                }
            }
            Text(
                text = template.summary(context),
                fontSize = 12.sp,
                color = colors.onSurfaceVariantSummary,
            )
            Spacer(modifier = Modifier.height(4.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    text = stringResource(R.string.action_cancel),
                    onClick = onDismiss,
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    text = stringResource(R.string.projects_create_open),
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
    val joiner = stringResource(R.string.projects_delete_joiner)
    val summary = if (projects.size == 1) {
        stringResource(R.string.projects_delete_one_summary, projects.first().name)
    } else {
        stringResource(
            R.string.projects_delete_many_summary,
            projects.size,
            projects.joinToString(joiner) { it.name },
        )
    }
    WindowDialog(
        show = true,
        title = stringResource(R.string.projects_delete_title),
        summary = summary,
        onDismissRequest = onDismiss,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            TextButton(
                text = stringResource(R.string.action_cancel),
                onClick = onDismiss,
                modifier = Modifier.weight(1f),
            )
            TextButton(
                text = stringResource(R.string.projects_delete_confirm),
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
