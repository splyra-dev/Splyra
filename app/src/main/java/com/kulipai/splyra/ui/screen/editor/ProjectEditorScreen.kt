package com.kulipai.splyra.ui.screen.editor

import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.kulipai.splyra.project.ProjectFileNode
import com.kulipai.splyra.project.ProjectRepository
import com.kulipai.splyra.project.SplyraProject
import com.kulipai.splyra.runtime.TargetAppLauncher
import com.kulipai.splyra.ui.components.FileTypeIcon
import com.kulipai.splyra.ui.components.GlassMenuItem
import com.kulipai.splyra.ui.components.SplyraEditorIcons
import com.kulipai.splyra.ui.components.SplyraGlassMenuHost
import com.kulipai.splyra.ui.components.liquid.LiquidIconButton
import com.kulipai.splyra.ui.components.rememberGlassMenuState
import com.kulipai.splyra.ui.editor.CodeFormatter
import com.kulipai.splyra.ui.editor.SoraTextMateManager
import com.kulipai.splyra.ui.editor.SplyraLuaCompletionCatalog
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import io.github.libxposed.service.XposedService
import io.github.rosemoe.sora.event.ContentChangeEvent
import io.github.rosemoe.sora.text.Content
import io.github.rosemoe.sora.widget.CodeEditor
import io.github.rosemoe.sora.widget.EditorSearcher.SearchOptions
import io.github.rosemoe.sora.widget.component.EditorAutoCompletion
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.IconButton
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.basic.TextButton
import top.yukonga.miuix.kmp.basic.TextField
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.icon.basic.Sidebar
import top.yukonga.miuix.kmp.icon.extended.Add
import top.yukonga.miuix.kmp.icon.extended.AddFolder
import top.yukonga.miuix.kmp.icon.extended.Back
import top.yukonga.miuix.kmp.icon.extended.Delete
import top.yukonga.miuix.kmp.icon.extended.Edit
import top.yukonga.miuix.kmp.icon.extended.ExpandLess
import top.yukonga.miuix.kmp.icon.extended.ExpandMore
import top.yukonga.miuix.kmp.icon.extended.Folder
import top.yukonga.miuix.kmp.icon.extended.FolderFill
import top.yukonga.miuix.kmp.icon.extended.Import
import top.yukonga.miuix.kmp.icon.extended.More
import top.yukonga.miuix.kmp.icon.extended.Play
import top.yukonga.miuix.kmp.icon.extended.Redo
import top.yukonga.miuix.kmp.icon.extended.Refresh
import top.yukonga.miuix.kmp.icon.extended.Rename
import top.yukonga.miuix.kmp.icon.extended.Search
import top.yukonga.miuix.kmp.icon.extended.Share
import top.yukonga.miuix.kmp.icon.extended.Undo
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.window.WindowDialog
import java.io.File

private class OpenFileTab(
    val file: File,
    val relativePath: String,
    val content: Content,
    isDirty: Boolean = false,
) {
    var isDirty by mutableStateOf(isDirty)
}

private data class QuickSymbol(
    val label: String,
    val insertText: String,
    val cursorOffset: Int = insertText.length,
)

private val QUICK_SYMBOLS = listOf(
    QuickSymbol("Tab", "    "),
    QuickSymbol("()", "()", 1),
    QuickSymbol("{}", "{}", 1),
    QuickSymbol("[]", "[]", 1),
    QuickSymbol("\"\"", "\"\"", 1),
    QuickSymbol("''", "''", 1),
    QuickSymbol("=", "="),
    QuickSymbol(":", ":"),
    QuickSymbol(".", "."),
    QuickSymbol(",", ","),
    QuickSymbol(";", ";"),
    QuickSymbol("_", "_"),
    QuickSymbol("..", ".."),
    QuickSymbol("~=", "~="),
    QuickSymbol("--", "-- "),
    QuickSymbol("->", "->"),
    QuickSymbol("local", "local "),
    QuickSymbol("func", "function "),
    QuickSymbol("end", "end"),
    QuickSymbol("req", "require(\"\")", 9),
)

@Composable
fun ProjectEditorScreen(
    projectId: String,
    lsposedService: XposedService?,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val isDark = LocalSplyraDarkTheme.current
    val colors = MiuixTheme.colorScheme

    var project by remember(projectId) { mutableStateOf(ProjectRepository.findProject(context, projectId)) }
    val activeProject = project
    if (activeProject == null) {
        LaunchedEffect(Unit) { onBack() }
        return
    }

    val drawerState = rememberDrawerState(initialValue = DrawerValue.Closed)
    val initialExpandedDirs = remember { setOf("src", "src/utils", "assets", "dex", "libs") }
    var expandedDirs by remember(projectId) { mutableStateOf(initialExpandedDirs) }
    var fileTree by remember(projectId) {
        mutableStateOf<List<ProjectFileNode>>(emptyList())
    }
    var editorMounted by remember(projectId) { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        withContext(Dispatchers.IO) {
            runCatching { SplyraLuaCompletionCatalog.ensureLoaded(context) }
        }
    }

    LaunchedEffect(projectId) {
        launch(Dispatchers.IO) {
            val loadedTree = ProjectRepository.listFileTree(activeProject.dir, expandedDirs)
            withContext(Dispatchers.Main) {
                fileTree = loadedTree
            }
        }
        delay(220L)
        editorMounted = true
    }

    // Synchronous initial tab creation prevents 1-frame empty screen / white flash before Sora mounts
    val openTabs = remember(projectId) {
        mutableStateListOf<OpenFileTab>().apply {
            ProjectRepository.findDefaultEntryFile(activeProject)?.let { file ->
                val rel = file.relativeTo(activeProject.dir).invariantSeparatorsPath
                val text = runCatching { file.readText(Charsets.UTF_8) }.getOrDefault("")
                add(OpenFileTab(file = file, relativePath = rel, content = Content(text), isDirty = false))
            }
        }
    }
    var activeTabIndex by remember(projectId) { mutableIntStateOf(if (openTabs.isNotEmpty()) 0 else -1) }
    var drawerSearchQuery by remember(projectId) { mutableStateOf("") }

    var canUndo by remember { mutableStateOf(false) }
    var canRedo by remember { mutableStateOf(false) }
    var statusMessage by remember { mutableStateOf<String?>(null) }

    var wordWrap by rememberSaveable { mutableStateOf(false) }
    var editorFontSize by rememberSaveable { mutableFloatStateOf(14f) }

    var showSearchBar by remember { mutableStateOf(false) }
    var searchQuery by remember { mutableStateOf("") }
    var replaceQuery by remember { mutableStateOf("") }

    var editorRef by remember { mutableStateOf<CodeEditor?>(null) }
    var appliedTabPath by remember(projectId) { mutableStateOf<String?>(null) }
    var isApplyingProgrammaticChange by remember { mutableStateOf(false) }

    val menuState = rememberGlassMenuState()
    val shaderSupported = isRuntimeShaderSupported()
    val menuBackdrop = if (shaderSupported) rememberKyantLayerBackdrop() else null

    // File tree dialogs state
    var showCreateFileParent by remember { mutableStateOf<String?>(null) }
    var showCreateFolderParent by remember { mutableStateOf<String?>(null) }
    var renameTargetNode by remember { mutableStateOf<ProjectFileNode?>(null) }
    var deleteConfirmNode by remember { mutableStateOf<ProjectFileNode?>(null) }
    var importTargetDir by remember { mutableStateOf<File>(File(activeProject.dir, "assets")) }

    fun refreshTree() {
        project = ProjectRepository.findProject(context, projectId)
        val p = project ?: return
        fileTree = ProjectRepository.listFileTree(p.dir, expandedDirs)
    }

    fun openFileInTab(file: File) {
        val p = project ?: return
        if (!file.isFile) return
        if (!ProjectRepository.isEditableTextFile(file)) {
            val kb = (file.length() / 1024f).coerceAtLeast(0.1f)
            statusMessage = "${file.name} (${String.format("%.1f", kb)} KB) 为二进制/资源文件，可通过打包自动打入 res.sly"
            return
        }
        val rel = file.relativeTo(p.dir).invariantSeparatorsPath
        val existingIdx = openTabs.indexOfFirst { it.file.absolutePath == file.absolutePath }
        if (existingIdx >= 0) {
            activeTabIndex = existingIdx
            return
        }
        val text = runCatching { file.readText(Charsets.UTF_8) }.getOrDefault("")
        openTabs.add(OpenFileTab(file = file, relativePath = rel, content = Content(text), isDirty = false))
        activeTabIndex = openTabs.lastIndex
    }

    fun saveTab(tab: OpenFileTab): Boolean {
        return runCatching {
            tab.file.parentFile?.mkdirs()
            tab.file.writeText(tab.content.toString(), Charsets.UTF_8)
            tab.isDirty = false
            true
        }.onFailure { err ->
            statusMessage = "保存 ${tab.file.name} 失败: ${err.message}"
        }.getOrDefault(false)
    }

    fun saveAllDirtyTabs(showFeedback: Boolean = false): Int {
        var saved = 0
        for (tab in openTabs) {
            if (tab.isDirty && saveTab(tab)) {
                saved++
            }
        }
        if (saved > 0) refreshTree()
        if (showFeedback) {
            statusMessage = if (saved > 0) "已保存 $saved 个文件" else "所有文件均已是最新"
        }
        return saved
    }

    fun closeTabsByIndices(indicesToRemove: List<Int>) {
        if (indicesToRemove.isEmpty()) return
        val currentActiveFile = openTabs.getOrNull(activeTabIndex)?.file?.absolutePath
        for (idx in indicesToRemove.sortedDescending()) {
            if (idx in openTabs.indices) {
                val tab = openTabs[idx]
                if (tab.isDirty) saveTab(tab)
                openTabs.removeAt(idx)
            }
        }
        activeTabIndex = when {
            openTabs.isEmpty() -> -1
            currentActiveFile != null -> {
                val keptIdx = openTabs.indexOfFirst { it.file.absolutePath == currentActiveFile }
                if (keptIdx >= 0) keptIdx else activeTabIndex.coerceIn(0, openTabs.lastIndex)
            }
            else -> activeTabIndex.coerceIn(0, openTabs.lastIndex)
        }
        if (activeTabIndex == -1) {
            appliedTabPath = null
            canUndo = false
            canRedo = false
        }
    }

    // Auto-dismiss bottom status toast after 3.2 seconds
    LaunchedEffect(statusMessage) {
        if (!statusMessage.isNullOrBlank()) {
            delay(3200)
            statusMessage = null
        }
    }

    BackHandler {
        when {
            menuState.visible -> menuState.dismiss()
            drawerState.isOpen -> scope.launch { drawerState.close() }
            showSearchBar -> {
                showSearchBar = false
                editorRef?.searcher?.stopSearch()
            }
            else -> {
                saveAllDirtyTabs(showFeedback = false)
                onBack()
            }
        }
    }

    val importFileLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                val res = withContext(Dispatchers.IO) {
                    ProjectRepository.importExternalFile(context, uri, importTargetDir)
                }
                res.onSuccess { imported ->
                    refreshTree()
                    if (ProjectRepository.isEditableTextFile(imported)) {
                        openFileInTab(imported)
                    }
                    statusMessage = "已导入 ${imported.name} 到 ${importTargetDir.name}/"
                }.onFailure { err ->
                    statusMessage = "导入资源失败: ${err.message}"
                }
            }
        }
    }

    val activeTab = openTabs.getOrNull(activeTabIndex)
    val currentActiveTab by rememberUpdatedState(activeTab)

    LaunchedEffect(editorRef, activeTab?.file?.absolutePath, isDark) {
        val ed = editorRef ?: return@LaunchedEffect
        val tab = activeTab ?: return@LaunchedEffect
        isApplyingProgrammaticChange = true
        try {
            SoraTextMateManager.applyThemeAndLanguage(ed, tab.file, isDark)
            if (appliedTabPath != tab.file.absolutePath || ed.text !== tab.content) {
                ed.setText(tab.content, true, null)
                appliedTabPath = tab.file.absolutePath
            }
            canUndo = ed.canUndo()
            canRedo = ed.canRedo()
        } finally {
            isApplyingProgrammaticChange = false
        }
    }

    LaunchedEffect(editorRef, wordWrap, editorFontSize) {
        val ed = editorRef ?: return@LaunchedEffect
        ed.isWordwrap = wordWrap
        ed.setTextSize(editorFontSize)
    }

    LaunchedEffect(showSearchBar, searchQuery, appliedTabPath) {
        val ed = editorRef ?: return@LaunchedEffect
        if (showSearchBar && searchQuery.isNotEmpty()) {
            runCatching { ed.searcher.search(searchQuery, SearchOptions(true, false)) }
        } else {
            runCatching { ed.searcher.stopSearch() }
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            editorRef?.release()
            editorRef = null
        }
    }

    val anyDirty = openTabs.any { it.isDirty }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.surface),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .let { base ->
                    if (menuBackdrop != null) {
                        base.kyantLayerBackdrop(menuBackdrop).background(colors.surface)
                    } else {
                        base
                    }
                },
        ) {
            ModalNavigationDrawer(
                drawerState = drawerState,
                gesturesEnabled = drawerState.isOpen,
                drawerContent = {
                    ModalDrawerSheet(
                        modifier = Modifier.width(288.dp),
                        drawerContainerColor = colors.surfaceContainer,
                        drawerContentColor = colors.onSurfaceContainer,
                    ) {
                        EditorFileDrawerContent(
                            project = activeProject,
                            fileTree = fileTree,
                            expandedDirs = expandedDirs,
                            searchQuery = drawerSearchQuery,
                            onSearchQueryChange = { drawerSearchQuery = it },
                            activeFilePath = activeTab?.file?.absolutePath,
                            onToggleDir = { rel ->
                                expandedDirs = if (rel in expandedDirs) expandedDirs - rel else expandedDirs + rel
                                refreshTree()
                            },
                            onOpenFile = { node ->
                                openFileInTab(node.file)
                                if (ProjectRepository.isEditableTextFile(node.file)) {
                                    scope.launch { drawerState.close() }
                                }
                            },
                            onNodeMore = { node, bounds ->
                                val nodeItems = buildList {
                                    if (node.isDirectory) {
                                        add(
                                            GlassMenuItem(
                                                id = "new_file",
                                                label = "在此新建文件",
                                                icon = MiuixIcons.Add,
                                                onClick = { showCreateFileParent = node.relativePath },
                                            ),
                                        )
                                        add(
                                            GlassMenuItem(
                                                id = "new_folder",
                                                label = "在此新建子目录",
                                                icon = MiuixIcons.AddFolder,
                                                onClick = { showCreateFolderParent = node.relativePath },
                                            ),
                                        )
                                        add(
                                            GlassMenuItem(
                                                id = "import_here",
                                                label = "导入外部文件",
                                                icon = MiuixIcons.Import,
                                                onClick = {
                                                    importTargetDir = node.file
                                                    importFileLauncher.launch(arrayOf("*/*"))
                                                },
                                            ),
                                        )
                                    }
                                    add(
                                        GlassMenuItem(
                                            id = "rename",
                                            label = "重命名",
                                            icon = MiuixIcons.Rename,
                                            showDividerBefore = node.isDirectory,
                                            onClick = { renameTargetNode = node },
                                        ),
                                    )
                                    add(
                                        GlassMenuItem(
                                            id = "delete",
                                            label = "删除",
                                            icon = MiuixIcons.Delete,
                                            destructive = true,
                                            showDividerBefore = true,
                                            onClick = { deleteConfirmNode = node },
                                        ),
                                    )
                                }
                                menuState.open(
                                    anchorBounds = bounds,
                                    horizontalAlignment = Alignment.End,
                                    items = nodeItems,
                                )
                            },
                            onCreateFileRoot = { showCreateFileParent = "" },
                            onCreateFolderRoot = { showCreateFolderParent = "" },
                            onImportAsset = {
                                importTargetDir = File(activeProject.dir, "assets")
                                importFileLauncher.launch(arrayOf("*/*"))
                            },
                            onRefreshTree = { refreshTree() },
                        )
                    }
                },
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(colors.surface)
                        .navigationBarsPadding()
                        .imePadding(),
                ) {
                    // 1. Top Toolbar
                    EditorTopToolbar(
                        projectName = activeProject.name,
                        subtitle = activeTab?.relativePath ?: activeProject.targetPackage.ifEmpty { "未选择文件" },
                        canUndo = canUndo,
                        canRedo = canRedo,
                        anyDirty = anyDirty,
                        onOpenDrawer = { scope.launch { drawerState.open() } },
                        onUndo = {
                            editorRef?.let { ed ->
                                if (ed.canUndo()) {
                                    ed.undo()
                                    canUndo = ed.canUndo()
                                    canRedo = ed.canRedo()
                                }
                            }
                        },
                        onRedo = {
                            editorRef?.let { ed ->
                                if (ed.canRedo()) {
                                    ed.redo()
                                    canUndo = ed.canUndo()
                                    canRedo = ed.canRedo()
                                }
                            }
                        },
                        onSave = { saveAllDirtyTabs(showFeedback = true) },
                        onPushRun = {
                            saveAllDirtyTabs(showFeedback = false)
                            val targetProject = ProjectRepository.findProject(context, projectId) ?: activeProject
                            scope.launch {
                                val pushRes = withContext(Dispatchers.IO) {
                                    ProjectRepository.pushProjectToTarget(context, targetProject, lsposedService)
                                }
                                if (!pushRes.success || targetProject.targetPackage.isEmpty()) {
                                    statusMessage = pushRes.message
                                } else {
                                    val launchRes = TargetAppLauncher.restartAndLaunch(context, targetProject.targetPackage)
                                    statusMessage = "${pushRes.channel} 推送成功 · ${launchRes.message}"
                                }
                            }
                        },
                        onOpenMore = { moreBounds ->
                            menuState.open(
                                anchorBounds = moreBounds,
                                horizontalAlignment = Alignment.End,
                                items = listOf(
                                    GlassMenuItem(
                                        id = "search",
                                        label = if (showSearchBar) "隐藏搜索与替换" else "搜索与替换",
                                        icon = MiuixIcons.Search,
                                        selected = showSearchBar,
                                        onClick = {
                                            showSearchBar = !showSearchBar
                                            if (!showSearchBar) editorRef?.searcher?.stopSearch()
                                        },
                                    ),
                                    GlassMenuItem(
                                        id = "format",
                                        label = "格式化代码",
                                        icon = MiuixIcons.Edit,
                                        onClick = {
                                            val tab = activeTab
                                            val ed = editorRef
                                            if (tab != null && ed != null) {
                                                CodeFormatter.formatCode(tab.file.name, ed.text.toString())
                                                    .onSuccess { formatted ->
                                                        if (formatted != ed.text.toString()) {
                                                            ed.setText(formatted)
                                                            tab.isDirty = true
                                                            statusMessage = "已格式化 ${tab.file.name}"
                                                        } else {
                                                            statusMessage = "代码格式已整洁"
                                                        }
                                                    }
                                                    .onFailure { err ->
                                                        statusMessage = err.message ?: "格式化失败"
                                                    }
                                            }
                                        },
                                    ),
                                    GlassMenuItem(
                                        id = "wordwrap",
                                        label = "自动换行",
                                        summary = if (wordWrap) "已开启" else "已关闭",
                                        selected = wordWrap,
                                        onClick = { wordWrap = !wordWrap },
                                    ),
                                    GlassMenuItem(
                                        id = "font_up",
                                        label = "增大字号 (${editorFontSize.toInt()}sp)",
                                        enabled = editorFontSize < 24f,
                                        onClick = { editorFontSize = (editorFontSize + 1f).coerceAtMost(24f) },
                                    ),
                                    GlassMenuItem(
                                        id = "font_down",
                                        label = "减小字号 (${editorFontSize.toInt()}sp)",
                                        enabled = editorFontSize > 10f,
                                        onClick = { editorFontSize = (editorFontSize - 1f).coerceAtLeast(10f) },
                                    ),
                                    GlassMenuItem(
                                        id = "save_all",
                                        label = "保存全部文件",
                                        icon = SplyraEditorIcons.Save,
                                        showDividerBefore = true,
                                        onClick = { saveAllDirtyTabs(showFeedback = true) },
                                    ),
                                    GlassMenuItem(
                                        id = "export_sly",
                                        label = "导出分享 (.sly)",
                                        icon = MiuixIcons.Share,
                                        onClick = {
                                            saveAllDirtyTabs(showFeedback = false)
                                            scope.launch {
                                                val uriRes = withContext(Dispatchers.IO) {
                                                    runCatching { ProjectRepository.exportProjectSly(context, activeProject) }
                                                }
                                                uriRes.onSuccess { uri ->
                                                    val shareIntent = Intent(Intent.ACTION_SEND).apply {
                                                        type = "application/octet-stream"
                                                        putExtra(Intent.EXTRA_STREAM, uri)
                                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                                    }
                                                    context.startActivity(Intent.createChooser(shareIntent, "分享 ${activeProject.name}.sly"))
                                                }.onFailure { err ->
                                                    statusMessage = "导出失败: ${err.message}"
                                                }
                                            }
                                        },
                                    ),
                                    GlassMenuItem(
                                        id = "exit_editor",
                                        label = "返回项目列表",
                                        icon = MiuixIcons.Back,
                                        showDividerBefore = true,
                                        onClick = {
                                            saveAllDirtyTabs(showFeedback = false)
                                            onBack()
                                        },
                                    ),
                                ),
                            )
                        },
                    )

                    HorizontalDivider()

                    // 2. Open File Tab Bar
                    if (openTabs.isNotEmpty()) {
                        EditorFileTabBar(
                            tabs = openTabs,
                            activeIndex = activeTabIndex,
                            onSelectTab = { idx -> activeTabIndex = idx },
                            onLongPressTab = { idx, tabBounds ->
                                val targetTab = openTabs.getOrNull(idx) ?: return@EditorFileTabBar
                                menuState.open(
                                    anchorBounds = tabBounds,
                                    horizontalAlignment = Alignment.Start,
                                    items = listOf(
                                        GlassMenuItem(
                                            id = "close_current",
                                            label = "关闭「${targetTab.file.name}」",
                                            icon = MiuixIcons.Basic.Close,
                                            onClick = { closeTabsByIndices(listOf(idx)) },
                                        ),
                                        GlassMenuItem(
                                            id = "close_others",
                                            label = "关闭其他标签",
                                            enabled = openTabs.size > 1,
                                            onClick = { closeTabsByIndices(openTabs.indices.filter { it != idx }) },
                                        ),
                                        GlassMenuItem(
                                            id = "close_left",
                                            label = "关闭左侧标签",
                                            enabled = idx > 0,
                                            onClick = { closeTabsByIndices((0 until idx).toList()) },
                                        ),
                                        GlassMenuItem(
                                            id = "close_right",
                                            label = "关闭右侧标签",
                                            enabled = idx < openTabs.lastIndex,
                                            onClick = { closeTabsByIndices(((idx + 1)..openTabs.lastIndex).toList()) },
                                        ),
                                        GlassMenuItem(
                                            id = "close_all",
                                            label = "关闭全部标签",
                                            icon = MiuixIcons.Delete,
                                            destructive = true,
                                            showDividerBefore = true,
                                            onClick = { closeTabsByIndices(openTabs.indices.toList()) },
                                        ),
                                    ),
                                )
                            },
                            onCloseTab = { idx -> closeTabsByIndices(listOf(idx)) },
                        )
                        HorizontalDivider()
                    }

                    // 2b. Optional inline Search & Replace bar
                    if (showSearchBar) {
                        EditorSearchReplaceBar(
                            query = searchQuery,
                            onQueryChange = { searchQuery = it },
                            replacement = replaceQuery,
                            onReplacementChange = { replaceQuery = it },
                            onPrev = { editorRef?.searcher?.gotoPrevious() },
                            onNext = { editorRef?.searcher?.gotoNext() },
                            onReplace = {
                                if (searchQuery.isNotEmpty()) {
                                    editorRef?.searcher?.replaceCurrentMatch(replaceQuery)
                                }
                            },
                            onReplaceAll = {
                                if (searchQuery.isNotEmpty()) {
                                    editorRef?.searcher?.replaceAll(replaceQuery)
                                }
                            },
                            onClose = {
                                showSearchBar = false
                                editorRef?.searcher?.stopSearch()
                            },
                        )
                        HorizontalDivider()
                    }

                    // 3. Sora Editor Viewport
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxWidth()
                            .background(colors.surface),
                    ) {
                        if (activeTab == null) {
                            Column(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .padding(24.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.Center,
                            ) {
                                Text(
                                    text = "尚未打开文件",
                                    fontSize = 17.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.onSurface,
                                )
                                Spacer(modifier = Modifier.height(6.dp))
                                Text(
                                    text = "从左侧边缘右滑，或点击左上角目录按钮打开文件树",
                                    fontSize = 13.sp,
                                    color = colors.onSurfaceVariantSummary,
                                )
                                Spacer(modifier = Modifier.height(14.dp))
                                TextButton(
                                    text = "打开文件树",
                                    onClick = { scope.launch { drawerState.open() } },
                                    colors = ButtonDefaults.textButtonColorsPrimary(),
                                )
                            }
                        } else if (!editorMounted) {
                            val previewFont = remember(context) {
                                FontFamily(SoraTextMateManager.monoTypeface(context))
                            }
                            val previewSnippet = remember(activeTab.file.absolutePath) {
                                activeTab.content.toString().lineSequence().take(40).joinToString("\n")
                            }
                            Box(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .background(colors.surface)
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                            ) {
                                Text(
                                    text = previewSnippet,
                                    fontFamily = previewFont,
                                    fontSize = editorFontSize.sp,
                                    lineHeight = (editorFontSize * 1.45f).sp,
                                    color = colors.onSurface.copy(alpha = 0.85f),
                                )
                            }
                        } else {
                            AndroidView(
                                modifier = Modifier.fillMaxSize(),
                                factory = { ctx ->
                                    SoraTextMateManager.ensureInitialized(ctx)
                                    val initialTab = activeTab
                                    CodeEditor(ctx).apply {
                                        // Paint SurfaceView / View background immediately to prevent opening white flash
                                        setBackgroundColor(colors.surface.toArgb())
                                        typefaceText = SoraTextMateManager.monoTypeface(ctx)
                                        typefaceLineNumber = SoraTextMateManager.monoTypeface(ctx)
                                        setTextSize(editorFontSize)
                                        setTabWidth(4)
                                        isWordwrap = wordWrap
                                        isLineNumberEnabled = true
                                        isHighlightBracketPair = true

                                        isApplyingProgrammaticChange = true
                                        try {
                                            SoraTextMateManager.applyThemeAndLanguage(this, initialTab.file, isDark)
                                            setText(initialTab.content, true, null)
                                            appliedTabPath = initialTab.file.absolutePath
                                        } finally {
                                            isApplyingProgrammaticChange = false
                                        }

                                        subscribeEvent(ContentChangeEvent::class.java) { event, _ ->
                                            if (!isApplyingProgrammaticChange) {
                                                currentActiveTab?.isDirty = true
                                                if (event.action == ContentChangeEvent.ACTION_INSERT) {
                                                    val ch = event.changedText.toString()
                                                    if (ch.endsWith(".") || ch.endsWith(":")) {
                                                        post {
                                                            runCatching {
                                                                getComponent(EditorAutoCompletion::class.java).requireCompletion()
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                            canUndo = this.canUndo()
                                            canRedo = this.canRedo()
                                        }
                                        editorRef = this
                                    }
                                },
                            )
                        }

                        // Dedicated narrow left-edge drag zone
                        Box(
                            modifier = Modifier
                                .align(Alignment.CenterStart)
                                .width(20.dp)
                                .fillMaxHeight()
                                .pointerInput(Unit) {
                                    detectHorizontalDragGestures { _, dragAmount ->
                                        if (dragAmount > 14f && !drawerState.isOpen) {
                                            scope.launch { drawerState.open() }
                                        }
                                    }
                                },
                        )

                        if (!statusMessage.isNullOrBlank()) {
                            Row(
                                modifier = Modifier
                                    .align(Alignment.BottomCenter)
                                    .fillMaxWidth()
                                    .padding(horizontal = 12.dp, vertical = 8.dp)
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(colors.primaryContainer)
                                    .clickable { statusMessage = null }
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(
                                    text = statusMessage.orEmpty(),
                                    fontSize = 12.sp,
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

                    HorizontalDivider()

                    // 4. Bottom Quick Symbol Bar
                    QuickSymbolBar(
                        onInsertSymbol = { sym ->
                            editorRef?.let { ed ->
                                if (activeTab != null) {
                                    ed.insertText(sym.insertText, sym.cursorOffset)
                                }
                            }
                        },
                    )
                }
            }
        }

        // Permanent Liquid Glass Floating Menu Host above Drawer + Editor
        SplyraGlassMenuHost(
            state = menuState,
            backdrop = menuBackdrop,
        )
    }

    // Create File Dialog (text input requires modal dialog)
    showCreateFileParent?.let { parentRel ->
        NameInputDialog(
            title = "新建文件",
            summary = if (parentRel.isEmpty()) "位于项目根目录" else "位于 $parentRel/",
            label = "文件名（如 hook.lua / config.json）",
            initialValue = "",
            confirmText = "创建",
            onDismiss = { showCreateFileParent = null },
            onConfirm = { inputName ->
                ProjectRepository.createFile(activeProject.dir, parentRel, inputName)
                    .onSuccess { created ->
                        if (parentRel.isNotEmpty()) expandedDirs = expandedDirs + parentRel
                        refreshTree()
                        openFileInTab(created)
                        showCreateFileParent = null
                        scope.launch { drawerState.close() }
                    }
                    .onFailure { err ->
                        statusMessage = err.message ?: "创建文件失败"
                        showCreateFileParent = null
                    }
            },
        )
    }

    // Create Folder Dialog
    showCreateFolderParent?.let { parentRel ->
        NameInputDialog(
            title = "新建目录",
            summary = if (parentRel.isEmpty()) "位于项目根目录" else "位于 $parentRel/",
            label = "目录名",
            initialValue = "",
            confirmText = "创建",
            onDismiss = { showCreateFolderParent = null },
            onConfirm = { inputName ->
                ProjectRepository.createFolder(activeProject.dir, parentRel, inputName)
                    .onSuccess { created ->
                        val createdRel = created.relativeTo(activeProject.dir).invariantSeparatorsPath
                        expandedDirs = expandedDirs + createdRel
                        if (parentRel.isNotEmpty()) expandedDirs = expandedDirs + parentRel
                        refreshTree()
                        showCreateFolderParent = null
                    }
                    .onFailure { err ->
                        statusMessage = err.message ?: "创建目录失败"
                        showCreateFolderParent = null
                    }
            },
        )
    }

    // Rename Dialog
    renameTargetNode?.let { node ->
        NameInputDialog(
            title = "重命名",
            summary = node.relativePath,
            label = "新名称",
            initialValue = node.name,
            confirmText = "重命名",
            onDismiss = { renameTargetNode = null },
            onConfirm = { newName ->
                ProjectRepository.renameFile(activeProject.dir, node.file, newName)
                    .onSuccess {
                        val closedIndex = openTabs.indexOfFirst { it.file.absolutePath == node.file.absolutePath }
                        if (closedIndex >= 0) closeTabsByIndices(listOf(closedIndex))
                        refreshTree()
                        renameTargetNode = null
                    }
                    .onFailure { err ->
                        statusMessage = err.message ?: "重命名失败"
                        renameTargetNode = null
                    }
            },
        )
    }

    // Delete File Confirmation Dialog (safety confirmation)
    deleteConfirmNode?.let { node ->
        WindowDialog(
            show = true,
            title = "确认删除",
            summary = if (node.isDirectory) {
                "确定要删除目录「${node.relativePath}」及其全部子文件吗？"
            } else {
                "确定要删除文件「${node.relativePath}」吗？"
            },
            onDismissRequest = { deleteConfirmNode = null },
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    text = "取消",
                    onClick = { deleteConfirmNode = null },
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    text = "确认删除",
                    onClick = {
                        val targetPath = node.file.absolutePath
                        val tabIdx = openTabs.indexOfFirst { it.file.absolutePath == targetPath }
                        if (tabIdx >= 0) {
                            openTabs.removeAt(tabIdx)
                            if (openTabs.isEmpty()) {
                                activeTabIndex = -1
                                appliedTabPath = null
                            } else if (activeTabIndex >= openTabs.size) {
                                activeTabIndex = openTabs.lastIndex
                            }
                        }
                        ProjectRepository.deleteFileNode(node.file)
                        deleteConfirmNode = null
                        refreshTree()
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
}

@Composable
private fun EditorTopToolbar(
    projectName: String,
    subtitle: String,
    canUndo: Boolean,
    canRedo: Boolean,
    anyDirty: Boolean,
    onOpenDrawer: () -> Unit,
    onUndo: () -> Unit,
    onRedo: () -> Unit,
    onSave: () -> Unit,
    onPushRun: () -> Unit,
    onOpenMore: (Rect) -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    var moreBtnBounds by remember { mutableStateOf(Rect.Zero) }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.surface)
            .statusBarsPadding()
            .height(52.dp)
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        LiquidIconButton(
            onClick = onOpenDrawer,
            backdrop = null,
            size = 36.dp,
            showBorder = false,
            surfaceColor = Color.Transparent,
        ) {
            Icon(
                imageVector = MiuixIcons.Basic.Sidebar,
                contentDescription = "文件管理",
                modifier = Modifier.size(20.dp),
                tint = colors.onSurface,
            )
        }
        Column(
            modifier = Modifier
                .weight(1f)
                .padding(horizontal = 6.dp),
        ) {
            Text(
                text = projectName,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = subtitle,
                fontSize = 11.sp,
                color = colors.onSurfaceVariantSummary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }

        LiquidIconButton(
            onClick = onUndo,
            backdrop = null,
            size = 34.dp,
            enabled = canUndo,
            showBorder = false,
            surfaceColor = Color.Transparent,
        ) {
            Icon(
                imageVector = MiuixIcons.Undo,
                contentDescription = "撤销",
                modifier = Modifier.size(18.dp),
                tint = colors.onSurface,
            )
        }
        LiquidIconButton(
            onClick = onRedo,
            backdrop = null,
            size = 34.dp,
            enabled = canRedo,
            showBorder = false,
            surfaceColor = Color.Transparent,
        ) {
            Icon(
                imageVector = MiuixIcons.Redo,
                contentDescription = "重做",
                modifier = Modifier.size(18.dp),
                tint = colors.onSurface,
            )
        }
        LiquidIconButton(
            onClick = onSave,
            backdrop = null,
            size = 34.dp,
            showBorder = false,
            surfaceColor = Color.Transparent,
        ) {
            Icon(
                imageVector = SplyraEditorIcons.Save,
                contentDescription = "保存",
                modifier = Modifier.size(18.dp),
                tint = if (anyDirty) colors.primary else colors.onSurface,
            )
        }
        LiquidIconButton(
            onClick = onPushRun,
            backdrop = null,
            size = 34.dp,
            showBorder = false,
            surfaceColor = colors.primary.copy(alpha = 0.14f),
        ) {
            Icon(
                imageVector = MiuixIcons.Play,
                contentDescription = "推送运行",
                modifier = Modifier.size(18.dp),
                tint = colors.primary,
            )
        }
        LiquidIconButton(
            onClick = { onOpenMore(moreBtnBounds) },
            backdrop = null,
            size = 34.dp,
            showBorder = false,
            surfaceColor = Color.Transparent,
            modifier = Modifier.onGloballyPositioned { moreBtnBounds = it.boundsInWindow() },
        ) {
            Icon(
                imageVector = MiuixIcons.More,
                contentDescription = "更多选项",
                modifier = Modifier.size(18.dp),
                tint = colors.onSurface,
            )
        }
    }
}

@Composable
private fun EditorFileTabBar(
    tabs: List<OpenFileTab>,
    activeIndex: Int,
    onSelectTab: (Int) -> Unit,
    onLongPressTab: (Int, Rect) -> Unit,
    onCloseTab: (Int) -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    LazyRow(
        modifier = Modifier
            .fillMaxWidth()
            .height(38.dp)
            .background(colors.surfaceContainer),
        contentPadding = PaddingValues(horizontal = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        itemsIndexed(tabs, key = { _, tab -> tab.file.absolutePath }) { index, tab ->
            val selected = index == activeIndex
            var tabBounds by remember { mutableStateOf(Rect.Zero) }

            Row(
                modifier = Modifier
                    .fillMaxHeight()
                    .padding(vertical = 4.dp)
                    .onGloballyPositioned { tabBounds = it.boundsInWindow() }
                    .clip(RoundedCornerShape(10.dp))
                    .background(if (selected) colors.primary.copy(alpha = 0.16f) else colors.surfaceContainerHigh.copy(alpha = 0.45f))
                    .combinedClickable(
                        onClick = { onSelectTab(index) },
                        onLongClick = { onLongPressTab(index, tabBounds) },
                    )
                    .padding(start = 8.dp, end = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                FileTypeIcon(
                    fileName = tab.file.name,
                    modifier = Modifier.size(15.dp),
                )
                if (tab.isDirty) {
                    Box(
                        modifier = Modifier
                            .size(6.dp)
                            .clip(CircleShape)
                            .background(colors.primary),
                    )
                }
                Text(
                    text = tab.file.name,
                    fontSize = 12.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (selected) colors.primary else colors.onSurfaceContainer,
                    maxLines = 1,
                )
                Icon(
                    imageVector = MiuixIcons.Basic.Close,
                    contentDescription = "关闭标签",
                    modifier = Modifier
                        .size(14.dp)
                        .clickable { onCloseTab(index) },
                    tint = if (selected) colors.primary else colors.onSurfaceVariantSummary,
                )
            }
        }
    }
}

@Composable
private fun EditorSearchReplaceBar(
    query: String,
    onQueryChange: (String) -> Unit,
    replacement: String,
    onReplacementChange: (String) -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onReplace: () -> Unit,
    onReplaceAll: () -> Unit,
    onClose: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.surfaceContainer)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            TextField(
                value = query,
                onValueChange = onQueryChange,
                label = "查找",
                useLabelAsPlaceholder = true,
                modifier = Modifier.weight(1f),
            )
            IconButton(onClick = onPrev, minWidth = 34.dp, minHeight = 34.dp) {
                Icon(
                    imageVector = MiuixIcons.ExpandLess,
                    contentDescription = "上一个",
                    modifier = Modifier.size(18.dp),
                    tint = colors.onSurface,
                )
            }
            IconButton(onClick = onNext, minWidth = 34.dp, minHeight = 34.dp) {
                Icon(
                    imageVector = MiuixIcons.ExpandMore,
                    contentDescription = "下一个",
                    modifier = Modifier.size(18.dp),
                    tint = colors.onSurface,
                )
            }
            IconButton(onClick = onClose, minWidth = 34.dp, minHeight = 34.dp) {
                Icon(
                    imageVector = MiuixIcons.Basic.Close,
                    contentDescription = "关闭搜索",
                    modifier = Modifier.size(18.dp),
                    tint = colors.onSurfaceVariantSummary,
                )
            }
        }
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            TextField(
                value = replacement,
                onValueChange = onReplacementChange,
                label = "替换为",
                useLabelAsPlaceholder = true,
                modifier = Modifier.weight(1f),
            )
            TextButton(
                text = "替换",
                onClick = onReplace,
                minHeight = 34.dp,
                insideMargin = PaddingValues(horizontal = 10.dp, vertical = 6.dp),
            )
            TextButton(
                text = "全部",
                onClick = onReplaceAll,
                colors = ButtonDefaults.textButtonColorsPrimary(),
                minHeight = 34.dp,
                insideMargin = PaddingValues(horizontal = 10.dp, vertical = 6.dp),
            )
        }
    }
}

@Composable
private fun QuickSymbolBar(
    onInsertSymbol: (QuickSymbol) -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    LazyRow(
        modifier = Modifier
            .fillMaxWidth()
            .height(44.dp)
            .background(colors.surfaceContainer),
        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        items(QUICK_SYMBOLS, key = { it.label }) { sym ->
            Box(
                modifier = Modifier
                    .fillMaxHeight()
                    .clip(RoundedCornerShape(8.dp))
                    .background(colors.surfaceContainerHighest)
                    .clickable { onInsertSymbol(sym) }
                    .padding(horizontal = 11.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = sym.label,
                    fontSize = 13.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.Medium,
                    color = colors.onSurfaceContainer,
                )
            }
        }
    }
}

@Composable
private fun EditorFileDrawerContent(
    project: SplyraProject,
    fileTree: List<ProjectFileNode>,
    expandedDirs: Set<String>,
    searchQuery: String,
    onSearchQueryChange: (String) -> Unit,
    activeFilePath: String?,
    onToggleDir: (String) -> Unit,
    onOpenFile: (ProjectFileNode) -> Unit,
    onNodeMore: (ProjectFileNode, Rect) -> Unit,
    onCreateFileRoot: () -> Unit,
    onCreateFolderRoot: () -> Unit,
    onImportAsset: () -> Unit,
    onRefreshTree: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val displayedNodes = remember(fileTree, searchQuery, project.dir.absolutePath) {
        val q = searchQuery.trim()
        if (q.isEmpty()) {
            fileTree
        } else {
            val allNodes = mutableListOf<ProjectFileNode>()
            project.dir.walkTopDown()
                .onEnter { it.name !in setOf(".git", ".splyra", "__pycache__", "dist", "build") }
                .filter { f -> f != project.dir && f.name !in setOf(".DS_Store", ".gitkeep", ".gitignore", "keystore.properties") }
                .sortedWith(compareBy<File>({ !it.isDirectory }, { it.name.lowercase() }))
                .forEach { f ->
                    val rel = f.relativeTo(project.dir).invariantSeparatorsPath
                    if (f.name.contains(q, ignoreCase = true) || rel.contains(q, ignoreCase = true)) {
                        allNodes.add(
                            ProjectFileNode(
                                file = f,
                                relativePath = rel,
                                name = f.name,
                                isDirectory = f.isDirectory,
                                depth = 0,
                            ),
                        )
                    }
                }
            allNodes
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = project.name,
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
                color = colors.onSurfaceContainer,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = project.targetPackage.ifEmpty { "未绑定目标包名" },
                fontSize = 12.sp,
                color = colors.onSurfaceVariantSummary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            TextField(
                value = searchQuery,
                onValueChange = onSearchQueryChange,
                label = "搜索文件名或路径",
                useLabelAsPlaceholder = true,
                leadingIcon = {
                    Icon(
                        imageVector = MiuixIcons.Search,
                        contentDescription = null,
                        modifier = Modifier.size(16.dp).padding(start = 10.dp),
                        tint = colors.onSurfaceVariantSummary,
                    )
                },
                trailingIcon = if (searchQuery.isNotEmpty()) {
                    {
                        IconButton(onClick = { onSearchQueryChange("") }, minWidth = 28.dp, minHeight = 28.dp) {
                            Icon(
                                imageVector = MiuixIcons.Basic.Close,
                                contentDescription = "清除搜索",
                                modifier = Modifier.size(14.dp),
                                tint = colors.onSurfaceVariantSummary,
                            )
                        }
                    }
                } else {
                    null
                },
                modifier = Modifier.fillMaxWidth(),
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                DrawerHeaderAction(
                    icon = MiuixIcons.Add,
                    label = "文件",
                    onClick = onCreateFileRoot,
                    modifier = Modifier.weight(1f),
                )
                DrawerHeaderAction(
                    icon = MiuixIcons.AddFolder,
                    label = "目录",
                    onClick = onCreateFolderRoot,
                    modifier = Modifier.weight(1f),
                )
                DrawerHeaderAction(
                    icon = MiuixIcons.Import,
                    label = "导入",
                    onClick = onImportAsset,
                    modifier = Modifier.weight(1f),
                )
                IconButton(onClick = onRefreshTree, minWidth = 34.dp, minHeight = 34.dp) {
                    Icon(
                        imageVector = MiuixIcons.Refresh,
                        contentDescription = "刷新",
                        modifier = Modifier.size(18.dp),
                        tint = colors.onSurfaceContainer,
                    )
                }
            }
        }

        HorizontalDivider()

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(vertical = 8.dp),
        ) {
            items(displayedNodes, key = { it.relativePath }) { node ->
                val isSelected = !node.isDirectory && node.file.absolutePath == activeFilePath
                val isExpanded = node.isDirectory && node.relativePath in expandedDirs
                var rowBounds by remember { mutableStateOf(Rect.Zero) }
                var moreBounds by remember { mutableStateOf(Rect.Zero) }

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 8.dp, vertical = 2.dp)
                        .onGloballyPositioned { rowBounds = it.boundsInWindow() }
                        .clip(RoundedCornerShape(10.dp))
                        .background(if (isSelected) colors.primary.copy(alpha = 0.14f) else colors.surfaceContainer)
                        .combinedClickable(
                            onClick = {
                                if (node.isDirectory) onToggleDir(node.relativePath) else onOpenFile(node)
                            },
                            onLongClick = { onNodeMore(node, rowBounds) },
                        )
                        .padding(
                            start = (10 + node.depth * 14).dp,
                            end = 6.dp,
                            top = 8.dp,
                            bottom = 8.dp,
                        ),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (node.isDirectory) {
                        Icon(
                            imageVector = if (isExpanded) MiuixIcons.FolderFill else MiuixIcons.Folder,
                            contentDescription = null,
                            modifier = Modifier.size(18.dp),
                            tint = colors.primary,
                        )
                    } else {
                        FileTypeIcon(
                            fileName = node.name,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = node.name,
                            fontSize = 14.sp,
                            fontWeight = if (isSelected || node.isDirectory) FontWeight.Medium else FontWeight.Normal,
                            color = if (isSelected) colors.primary else colors.onSurfaceContainer,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (searchQuery.isNotBlank()) {
                            Text(
                                text = node.relativePath,
                                fontSize = 11.sp,
                                color = colors.onSurfaceVariantSummary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    Icon(
                        imageVector = MiuixIcons.More,
                        contentDescription = "文件操作",
                        modifier = Modifier
                            .size(18.dp)
                            .onGloballyPositioned { moreBounds = it.boundsInWindow() }
                            .clickable { onNodeMore(node, moreBounds) },
                        tint = colors.onSurfaceVariantSummary,
                    )
                }
            }
        }
    }
}

@Composable
private fun DrawerHeaderAction(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    Row(
        modifier = modifier
            .height(34.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(colors.surfaceContainerHighest)
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = label,
            modifier = Modifier.size(15.dp),
            tint = colors.primary,
        )
        Spacer(modifier = Modifier.width(4.dp))
        Text(
            text = label,
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
            color = colors.onSurfaceContainer,
            maxLines = 1,
        )
    }
}

@Composable
private fun NameInputDialog(
    title: String,
    summary: String,
    label: String,
    initialValue: String,
    confirmText: String,
    onDismiss: () -> Unit,
    onConfirm: (String) -> Unit,
) {
    var value by remember(initialValue) { mutableStateOf(initialValue) }
    WindowDialog(
        show = true,
        title = title,
        summary = summary,
        onDismissRequest = onDismiss,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            TextField(
                value = value,
                onValueChange = { value = it },
                label = label,
                modifier = Modifier.fillMaxWidth(),
            )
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
                    text = confirmText,
                    onClick = { onConfirm(value) },
                    colors = ButtonDefaults.textButtonColorsPrimary(),
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}
