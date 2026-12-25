package com.kulipai.splyra.ui.screen.editor

import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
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
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.kulipai.splyra.R
import com.kulipai.splyra.project.DeploymentRepository
import com.kulipai.splyra.project.ProjectFileNode
import com.kulipai.splyra.project.ProjectMode
import com.kulipai.splyra.project.ProjectRepository
import com.kulipai.splyra.project.SplyraProject
import com.kulipai.splyra.runtime.HostSandboxRunner
import com.kulipai.splyra.runtime.SandboxConsoleState
import com.kulipai.splyra.runtime.SandboxLogLine
import com.kulipai.splyra.runtime.TargetAppLauncher
import com.kulipai.splyra.ui.components.FileTypeIcon
import com.kulipai.splyra.ui.screen.projects.StandaloneBuildDialog
import com.kulipai.splyra.ui.components.GlassMenuItem
import com.kulipai.splyra.ui.components.GlassMenuState
import com.kulipai.splyra.ui.components.LocalSplyraToast
import com.kulipai.splyra.ui.components.SplyraEditorIcons
import com.kulipai.splyra.ui.components.SplyraGlassMenuHost
import com.kulipai.splyra.ui.components.SplyraSheet
import com.kulipai.splyra.ui.components.glassMenuAnchorTarget
import com.kulipai.splyra.ui.components.liquid.LiquidButtonGroup
import com.kulipai.splyra.ui.components.liquid.LiquidIconButton
import com.kulipai.splyra.ui.components.motion.SplyraBlurText
import com.kulipai.splyra.ui.components.motion.SplyraBlurTransitions
import com.kulipai.splyra.ui.components.rememberGlassMenuState
import com.kulipai.splyra.ui.editor.CodeFormatter
import com.kulipai.splyra.ui.editor.LuaContextAnalyzer
import com.kulipai.splyra.ui.editor.LuaSyntaxChecker
import com.kulipai.splyra.ui.editor.LuaSyntaxIssue
import com.kulipai.splyra.ui.editor.QuickSymbolBar
import com.kulipai.splyra.ui.editor.SignatureHelpInfo
import com.kulipai.splyra.ui.editor.SoraTextMateManager
import com.kulipai.splyra.ui.editor.SplyraCompletionAdapter
import com.kulipai.splyra.ui.editor.SplyraCompletionLayout
import com.kulipai.splyra.ui.editor.SplyraLuaCompletionCatalog
import com.kulipai.splyra.ui.editor.SymbolBarActionExecutor
import com.kulipai.splyra.ui.editor.SymbolBarCustomizerScreen
import com.kulipai.splyra.ui.editor.SymbolBarRepository
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import io.github.libxposed.service.XposedService
import io.github.rosemoe.sora.event.ContentChangeEvent
import io.github.rosemoe.sora.event.SelectionChangeEvent
import io.github.rosemoe.sora.text.Content
import io.github.rosemoe.sora.widget.CodeEditor
import io.github.rosemoe.sora.widget.EditorSearcher.SearchOptions
import io.github.rosemoe.sora.widget.component.EditorAutoCompletion
import io.github.rosemoe.sora.widget.component.EditorDiagnosticTooltipWindow
import io.github.rosemoe.sora.widget.style.DiagnosticIndicatorStyle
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
import top.yukonga.miuix.kmp.icon.extended.Download
import top.yukonga.miuix.kmp.icon.extended.Edit
import top.yukonga.miuix.kmp.icon.extended.Folder
import top.yukonga.miuix.kmp.icon.extended.FolderFill
import top.yukonga.miuix.kmp.icon.extended.Import
import top.yukonga.miuix.kmp.icon.extended.More
import top.yukonga.miuix.kmp.icon.extended.Notes
import top.yukonga.miuix.kmp.icon.extended.Play
import top.yukonga.miuix.kmp.icon.extended.Redo
import top.yukonga.miuix.kmp.icon.extended.Refresh
import top.yukonga.miuix.kmp.icon.extended.Rename
import top.yukonga.miuix.kmp.icon.extended.Search
import top.yukonga.miuix.kmp.icon.extended.Share
import top.yukonga.miuix.kmp.icon.extended.Undo
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme
import java.io.File

private class OpenFileTab(
    val file: File,
    val relativePath: String,
    var content: Content,
    lastSavedText: String = content.toString(),
    isDirty: Boolean = false,
) {
    var isDirty by mutableStateOf(isDirty)
    var lastSavedText: String = lastSavedText
}

@Composable
fun ProjectEditorScreen(
    projectId: String,
    lsposedService: XposedService?,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current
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
    val toast = LocalSplyraToast.current

    var wordWrap by rememberSaveable { mutableStateOf(false) }

    var showSearchBar by remember { mutableStateOf(false) }
    var searchQuery by remember { mutableStateOf("") }
    var replaceQuery by remember { mutableStateOf("") }

    var editorRef by remember { mutableStateOf<CodeEditor?>(null) }
    var appliedTabPath by remember(projectId) { mutableStateOf<String?>(null) }
    var isApplyingProgrammaticChange by remember { mutableStateOf(false) }

    val editorPrefs = remember(context) {
        context.applicationContext.getSharedPreferences("splyra_editor_prefs", android.content.Context.MODE_PRIVATE)
    }
    var syntaxCheckEnabled by remember {
        mutableStateOf(editorPrefs.getBoolean("syntax_check_enabled", false))
    }
    var signatureHelpEnabled by remember {
        mutableStateOf(editorPrefs.getBoolean("signature_help_enabled", false))
    }

    var syntaxIssue by remember { mutableStateOf<LuaSyntaxIssue?>(null) }
    val latestSyntaxIssueRef = remember { java.util.concurrent.atomic.AtomicReference<LuaSyntaxIssue?>(null) }
    var syntaxRevision by remember { mutableIntStateOf(0) }
    var cursorPos by remember { mutableStateOf(0 to 0) }
    var signatureHelp by remember { mutableStateOf<SignatureHelpInfo?>(null) }
    var dismissedSigCallKey by remember { mutableStateOf<String?>(null) }

    val menuState = rememberGlassMenuState()
    val shaderSupported = isRuntimeShaderSupported()
    val menuBackdrop = if (shaderSupported) rememberKyantLayerBackdrop() else null

    // File tree dialogs state
    var showCreateFileParent by remember { mutableStateOf<String?>(null) }
    var showCreateFolderParent by remember { mutableStateOf<String?>(null) }
    var renameTargetNode by remember { mutableStateOf<ProjectFileNode?>(null) }
    var deleteConfirmNode by remember { mutableStateOf<ProjectFileNode?>(null) }
    var showBuildApkDialog by remember { mutableStateOf(false) }
    var showSymbolBarCustomizer by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        SymbolBarRepository.init(context)
    }
    val symbolBarConfig by SymbolBarRepository.state.collectAsState()
    var importTargetDir by remember { mutableStateOf<File>(File(activeProject.dir, "assets")) }
    val sandboxState by HostSandboxRunner.state.collectAsState()
    var showSandboxConsole by remember(projectId) { mutableStateOf(activeProject.mode == ProjectMode.SANDBOX) }
    var sandboxEvalValue by remember(projectId) { mutableStateOf(TextFieldValue("")) }
    var sandboxInputFocused by remember(projectId) { mutableStateOf(false) }
    var sandboxConsoleHeightDp by rememberSaveable(projectId) { mutableFloatStateOf(220f) }
    var sandboxConsoleExpanded by rememberSaveable(projectId) { mutableStateOf(false) }
    var workspaceHeightDp by remember { mutableFloatStateOf(520f) }
    val sandboxHistory = remember(projectId) { mutableStateListOf<String>() }
    var sandboxHistoryIndex by remember(projectId) { mutableIntStateOf(-1) }
    val density = LocalDensity.current

    LaunchedEffect(showSandboxConsole) {
        if (!showSandboxConsole) {
            sandboxInputFocused = false
            return@LaunchedEffect
        }
        while (true) {
            HostSandboxRunner.pollLogs()
            kotlinx.coroutines.delay(500L)
        }
    }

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
            toast.info(context.getString(R.string.editor_binary_hint, file.name, String.format("%.1f", kb)))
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

    fun syncActiveTabContent(commitComposing: Boolean = false) {
        val ed = editorRef ?: return
        val tab = openTabs.getOrNull(activeTabIndex) ?: return
        if (appliedTabPath != tab.file.absolutePath) return
        if (commitComposing && ed.hasComposingText()) {
            runCatching { ed.restartInput() }
        }
        if (ed.text !== tab.content) {
            tab.content = ed.text
            tab.isDirty = true
        }
    }

    fun saveTab(tab: OpenFileTab): Boolean {
        if (appliedTabPath == tab.file.absolutePath) {
            syncActiveTabContent(commitComposing = true)
        }
        val text = tab.content.toString()
        return runCatching {
            val parent = tab.file.parentFile
            parent?.mkdirs()
            val tmpFile = if (parent != null) File(parent, ".${tab.file.name}.splyra.tmp") else null
            if (tmpFile != null) {
                tmpFile.writeText(text, Charsets.UTF_8)
                if (!tmpFile.renameTo(tab.file)) {
                    tmpFile.delete()
                    tab.file.writeText(text, Charsets.UTF_8)
                }
            } else {
                tab.file.writeText(text, Charsets.UTF_8)
            }
            tab.lastSavedText = text
            tab.isDirty = false
            if (syntaxCheckEnabled) {
                syntaxRevision++
            }
            true
        }.onFailure { err ->
            toast.error(context.getString(R.string.editor_save_failed, tab.file.name, err.message ?: ""))
        }.getOrDefault(false)
    }

    fun saveAllDirtyTabs(showFeedback: Boolean = false): Int {
        syncActiveTabContent(commitComposing = true)
        var saved = 0
        for (tab in openTabs) {
            val currentText = tab.content.toString()
            if ((tab.isDirty || currentText != tab.lastSavedText) && saveTab(tab)) {
                saved++
            }
        }
        if (saved > 0) refreshTree()
        if (showFeedback) {
            if (saved > 0) {
                toast.success(context.getString(R.string.editor_saved_count, saved))
            } else {
                toast.info(context.getString(R.string.editor_all_up_to_date))
            }
        }
        return saved
    }

    fun runInHostSandbox(targetProject: SplyraProject) {
        saveAllDirtyTabs(showFeedback = false)
        showSandboxConsole = true
        scope.launch {
            val ok = HostSandboxRunner.runProject(context, targetProject)
            if (ok) {
                toast.success(context.getString(R.string.editor_sandbox_run_ok))
            } else {
                val err = HostSandboxRunner.state.value.lastError.ifBlank { "unknown error" }
                toast.error(context.getString(R.string.editor_sandbox_run_fail, err))
            }
        }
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

    BackHandler(enabled = !showSymbolBarCustomizer) {
        when {
            menuState.visible -> menuState.dismiss()
            drawerState.isOpen -> scope.launch { drawerState.close() }
            showSearchBar -> {
                showSearchBar = false
                runCatching { editorRef?.searcher?.stopSearch() }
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
                    toast.success(context.getString(R.string.editor_imported, imported.name, importTargetDir.name))
                }.onFailure { err ->
                    toast.error(context.getString(R.string.editor_import_failed, err.message ?: ""))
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
            SoraTextMateManager.applyThemeAndLanguage(ed, tab.file, isDark, activeProject.dir)
            if (appliedTabPath != tab.file.absolutePath || ed.text !== tab.content) {
                ed.setText(tab.content, true, null)
                appliedTabPath = tab.file.absolutePath
            }
            canUndo = ed.canUndo()
            canRedo = ed.canRedo()
            syntaxRevision++
        } finally {
            isApplyingProgrammaticChange = false
        }
    }

    LaunchedEffect(activeTab?.file?.absolutePath, syntaxRevision, syntaxCheckEnabled) {
        val tab = activeTab
        if (!syntaxCheckEnabled || tab == null || !tab.file.name.endsWith(".lua", ignoreCase = true)) {
            latestSyntaxIssueRef.set(null)
            syntaxIssue = null
            editorRef?.let { ed ->
                runCatching {
                    ed.getComponent(EditorDiagnosticTooltipWindow::class.java).apply {
                        dismiss()
                        isEnabled = false
                    }
                }
                ed.invalidateDiagnostics()
                ed.invalidate()
            }
            return@LaunchedEffect
        }
        editorRef?.let { ed ->
            runCatching {
                ed.getComponent(EditorDiagnosticTooltipWindow::class.java).isEnabled = true
            }
        }
        delay(120L)
        val snapshot = editorRef?.takeIf { appliedTabPath == tab.file.absolutePath }?.text?.toString()
            ?: tab.content.toString()
        val issue = withContext(Dispatchers.Default) {
            LuaSyntaxChecker.check(snapshot)
        }
        val prevIssue = latestSyntaxIssueRef.getAndSet(issue)
        syntaxIssue = issue
        editorRef?.let { ed ->
            if (issue == null || prevIssue?.line != issue.line || prevIssue.message != issue.message) {
                runCatching { ed.getComponent(EditorDiagnosticTooltipWindow::class.java).dismiss() }
            }
            ed.invalidateDiagnostics()
            ed.invalidate()
        }
    }

    LaunchedEffect(activeTab?.file?.absolutePath, cursorPos, syntaxRevision, signatureHelpEnabled) {
        val tab = activeTab
        if (!signatureHelpEnabled || tab == null || !tab.file.name.endsWith(".lua", ignoreCase = true)) {
            signatureHelp = null
            return@LaunchedEffect
        }
        delay(60L)
        val snapshot = editorRef?.takeIf { appliedTabPath == tab.file.absolutePath }?.text?.toString()
            ?: tab.content.toString()
        val (line, col) = cursorPos
        val sig = withContext(Dispatchers.Default) {
            LuaContextAnalyzer.resolveSignatureHelp(snapshot, line, col)
        }
        val callKey = sig?.let { "${it.ownerName.orEmpty()}.${it.functionName}" }
        if (callKey == null || callKey != dismissedSigCallKey) {
            if (callKey == null) dismissedSigCallKey = null
            signatureHelp = sig
        } else {
            signatureHelp = null
        }
    }

    LaunchedEffect(editorRef, wordWrap) {
        val ed = editorRef ?: return@LaunchedEffect
        ed.isWordwrap = wordWrap
    }

    LaunchedEffect(showSearchBar, searchQuery, appliedTabPath) {
        val ed = editorRef ?: return@LaunchedEffect
        if (showSearchBar && searchQuery.isNotEmpty()) {
            runCatching { ed.searcher.search(searchQuery, SearchOptions(true, false)) }
        } else {
            runCatching { ed.searcher.stopSearch() }
        }
    }

    val isDrawerActive = drawerState.isOpen || drawerState.targetValue == DrawerValue.Open
    var prevShowSearchBar by remember { mutableStateOf(showSearchBar) }
    LaunchedEffect(showSearchBar) {
        val wasOpen = prevShowSearchBar
        prevShowSearchBar = showSearchBar
        if (wasOpen && !showSearchBar && !isDrawerActive && !showSymbolBarCustomizer &&
            showCreateFileParent == null && showCreateFolderParent == null &&
            renameTargetNode == null && deleteConfirmNode == null && !showBuildApkDialog
        ) {
            focusManager.clearFocus(force = true)
            editorRef?.let { ed -> ed.post { runCatching { ed.requestFocus() } } }
        }
    }

    LaunchedEffect(drawerState) {
        var wasDrawerOpen = false
        snapshotFlow { drawerState.currentValue to drawerState.targetValue }.collect { (cur, target) ->
            if (cur == DrawerValue.Open || target == DrawerValue.Open) {
                wasDrawerOpen = true
            } else if (wasDrawerOpen && target == DrawerValue.Closed) {
                focusManager.clearFocus(force = true)
                if (cur == DrawerValue.Closed) {
                    wasDrawerOpen = false
                    if (!showSearchBar && !showSymbolBarCustomizer && showCreateFileParent == null && showCreateFolderParent == null &&
                        renameTargetNode == null && deleteConfirmNode == null && !showBuildApkDialog
                    ) {
                        editorRef?.let { ed -> ed.post { runCatching { ed.requestFocus() } } }
                    }
                }
            }
        }
    }

    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE || event == Lifecycle.Event.ON_STOP) {
                saveAllDirtyTabs(showFeedback = false)
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            saveAllDirtyTabs(showFeedback = false)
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
                            searchFocusable = isDrawerActive,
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
                                                label = context.getString(R.string.editor_new_file_here),
                                                icon = MiuixIcons.Add,
                                                onClick = { showCreateFileParent = node.relativePath },
                                            ),
                                        )
                                        add(
                                            GlassMenuItem(
                                                id = "new_folder",
                                                label = context.getString(R.string.editor_new_dir_here),
                                                icon = MiuixIcons.AddFolder,
                                                onClick = { showCreateFolderParent = node.relativePath },
                                            ),
                                        )
                                        add(
                                            GlassMenuItem(
                                                id = "import_here",
                                                label = context.getString(R.string.editor_import_file),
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
                                            label = context.getString(R.string.editor_rename),
                                            icon = MiuixIcons.Rename,
                                            showDividerBefore = node.isDirectory,
                                            onClick = { renameTargetNode = node },
                                        ),
                                    )
                                    add(
                                        GlassMenuItem(
                                            id = "delete",
                                            label = context.getString(R.string.editor_delete),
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
                        subtitle = activeTab?.relativePath ?: activeProject.targetPackage.ifEmpty { stringResource(R.string.editor_no_file_selected) },
                        canUndo = canUndo,
                        canRedo = canRedo,
                        anyDirty = anyDirty,
                        moreVisibleAlpha = menuState.anchorAlphaFor("editor_more"),
                        pressSlideMenuState = menuState,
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
                            if (targetProject.mode == ProjectMode.SANDBOX) {
                                runInHostSandbox(targetProject)
                            } else {
                                scope.launch {
                                    val pushRes = withContext(Dispatchers.IO) {
                                        ProjectRepository.pushProjectToTarget(context, targetProject, lsposedService)
                                    }
                                    if (!pushRes.success || targetProject.targetPackage.isEmpty()) {
                                        toast.warning(pushRes.message)
                                    } else {
                                        val launchRes = TargetAppLauncher.restartAndLaunch(context, targetProject.targetPackage)
                                        toast.success(context.getString(R.string.projects_push_ok, pushRes.channel, launchRes.message))
                                    }
                                }
                            }
                        },
                        onOpenMore = { moreBounds ->
                            menuState.open(
                                anchorBounds = moreBounds,
                                horizontalAlignment = Alignment.End,
                                anchorKey = "editor_more",
                                anchorIcon = MiuixIcons.More,
                                anchorIconTint = colors.onSurface,
                                items = listOf(
                                    GlassMenuItem(
                                        id = "search",
                                        label = context.getString(if (showSearchBar) R.string.editor_hide_search else R.string.editor_show_search),
                                        icon = MiuixIcons.Search,
                                        selected = showSearchBar,
                                        onClick = {
                                            showSearchBar = !showSearchBar
                                            if (!showSearchBar) runCatching { editorRef?.searcher?.stopSearch() }
                                        },
                                    ),
                                    GlassMenuItem(
                                        id = "format",
                                        label = context.getString(R.string.editor_format),
                                        icon = MiuixIcons.Edit,
                                        onClick = {
                                            val tab = activeTab
                                            val ed = editorRef
                                            if (tab != null && ed != null) {
                                                val currentText = ed.text.toString()
                                                CodeFormatter.formatCode(tab.file.name, currentText)
                                                    .onSuccess { formatted ->
                                                        if (formatted != currentText) {
                                                            if (ed.text !== tab.content) {
                                                                tab.content = ed.text
                                                            }
                                                            ed.text.replace(0, ed.text.length, formatted)
                                                            tab.isDirty = true
                                                            canUndo = ed.canUndo()
                                                            canRedo = ed.canRedo()
                                                            toast.success(context.getString(R.string.editor_formatted, tab.file.name))
                                                        } else {
                                                            toast.info(context.getString(R.string.editor_format_ok))
                                                        }
                                                    }
                                                    .onFailure { err ->
                                                        toast.error(err.message ?: context.getString(R.string.editor_format_failed))
                                                    }
                                            }
                                        },
                                    ),
                                    GlassMenuItem(
                                        id = "symbol_bar",
                                        label = context.getString(R.string.editor_customize_symbol_bar),
                                        icon = MiuixIcons.Edit,
                                        onClick = { showSymbolBarCustomizer = true },
                                    ),
                                    GlassMenuItem(
                                        id = "wordwrap",
                                        label = context.getString(R.string.editor_word_wrap),
                                        summary = context.getString(if (wordWrap) R.string.editor_on else R.string.editor_off),
                                        icon = SplyraEditorIcons.WordWrap,
                                        selected = wordWrap,
                                        onClick = { wordWrap = !wordWrap },
                                    ),
                                    GlassMenuItem(
                                        id = "syntax_check",
                                        label = context.getString(R.string.editor_syntax_check),
                                        summary = context.getString(if (syntaxCheckEnabled) R.string.editor_on else R.string.editor_off),
                                        icon = MiuixIcons.Edit,
                                        selected = syntaxCheckEnabled,
                                        onClick = {
                                            val next = !syntaxCheckEnabled
                                            syntaxCheckEnabled = next
                                            editorPrefs.edit().putBoolean("syntax_check_enabled", next).apply()
                                            if (next) syntaxRevision++
                                        },
                                    ),
                                    GlassMenuItem(
                                        id = "signature_help",
                                        label = context.getString(R.string.editor_signature_help),
                                        summary = context.getString(if (signatureHelpEnabled) R.string.editor_on else R.string.editor_off),
                                        icon = MiuixIcons.Regular.Notes,
                                        selected = signatureHelpEnabled,
                                        onClick = {
                                            val next = !signatureHelpEnabled
                                            signatureHelpEnabled = next
                                            editorPrefs.edit().putBoolean("signature_help_enabled", next).apply()
                                            if (!next) {
                                                dismissedSigCallKey = null
                                                signatureHelp = null
                                            }
                                        },
                                    ),
                                    GlassMenuItem(
                                        id = "log_file",
                                        label = context.getString(R.string.projects_menu_log_file),
                                        summary = context.getString(
                                            if (activeProject.logEnabled) R.string.projects_log_on else R.string.projects_log_off,
                                        ),
                                        icon = MiuixIcons.Regular.Notes,
                                        selected = activeProject.logEnabled,
                                        onClick = {
                                            val targetProj = ProjectRepository.findProject(context, projectId) ?: activeProject
                                            val nextEnabled = !targetProj.logEnabled
                                            scope.launch {
                                                val updated = withContext(Dispatchers.IO) {
                                                    val saved = ProjectRepository.setProjectLogEnabled(context, targetProj, nextEnabled)
                                                    DeploymentRepository.setLogEnabledForProject(context, lsposedService, saved, nextEnabled)
                                                    saved
                                                }
                                                project = updated
                                                val manifestTab = openTabs.firstOrNull { it.relativePath == "splyra.json" }
                                                if (manifestTab != null && !manifestTab.isDirty) {
                                                    val newText = runCatching {
                                                        File(updated.dir, "splyra.json").readText(Charsets.UTF_8)
                                                    }.getOrNull()
                                                    if (newText != null) {
                                                        isApplyingProgrammaticChange = true
                                                        try {
                                                            manifestTab.content.replace(0, manifestTab.content.length, newText)
                                                            manifestTab.lastSavedText = newText
                                                            manifestTab.isDirty = false
                                                            if (activeTab?.file?.absolutePath == manifestTab.file.absolutePath) {
                                                                editorRef?.setText(manifestTab.content, true, null)
                                                            }
                                                        } finally {
                                                            isApplyingProgrammaticChange = false
                                                        }
                                                    }
                                                }
                                                refreshTree()
                                                toast.info(
                                                    context.getString(
                                                        if (nextEnabled) R.string.projects_log_toggled_on else R.string.projects_log_toggled_off,
                                                        updated.name,
                                                    ),
                                                )
                                            }
                                        },
                                    ),
                                ) + (if (activeProject.mode == ProjectMode.SANDBOX) {
                                    listOf(
                                        GlassMenuItem(
                                            id = "run_sandbox",
                                            label = context.getString(R.string.editor_run_sandbox),
                                            icon = MiuixIcons.Play,
                                            onClick = {
                                                val targetProject = ProjectRepository.findProject(context, projectId) ?: activeProject
                                                runInHostSandbox(targetProject)
                                            },
                                        ),
                                        GlassMenuItem(
                                            id = "toggle_sandbox_console",
                                            label = context.getString(R.string.editor_sandbox_console),
                                            icon = MiuixIcons.Regular.Notes,
                                            selected = showSandboxConsole,
                                            onClick = { showSandboxConsole = !showSandboxConsole },
                                        ),
                                    )
                                } else {
                                    emptyList()
                                }) + listOf(
                                    GlassMenuItem(
                                        id = "save_all",
                                        label = context.getString(R.string.editor_save_all),
                                        icon = SplyraEditorIcons.Save,
                                        showDividerBefore = true,
                                        onClick = { saveAllDirtyTabs(showFeedback = true) },
                                    ),
                                    GlassMenuItem(
                                        id = "build_apk",
                                        label = context.getString(R.string.projects_menu_build_apk),
                                        icon = MiuixIcons.Download,
                                        onClick = {
                                            saveAllDirtyTabs(showFeedback = false)
                                            showBuildApkDialog = true
                                        },
                                    ),
                                    GlassMenuItem(
                                        id = "export_sly",
                                        label = context.getString(R.string.projects_menu_export),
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
                                                    context.startActivity(Intent.createChooser(shareIntent, context.getString(R.string.editor_share_chooser, activeProject.name)))
                                                }.onFailure { err ->
                                                    toast.error(context.getString(R.string.projects_export_failed, err.message ?: ""))
                                                }
                                            }
                                        },
                                    ),
                                    GlassMenuItem(
                                        id = "exit_editor",
                                        label = context.getString(R.string.editor_back_to_list),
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
                                            label = context.getString(R.string.editor_close_tab, targetTab.file.name),
                                            icon = MiuixIcons.Basic.Close,
                                            onClick = { closeTabsByIndices(listOf(idx)) },
                                        ),
                                        GlassMenuItem(
                                            id = "close_others",
                                            label = context.getString(R.string.editor_close_others),
                                            enabled = openTabs.size > 1,
                                            onClick = { closeTabsByIndices(openTabs.indices.filter { it != idx }) },
                                        ),
                                        GlassMenuItem(
                                            id = "close_left",
                                            label = context.getString(R.string.editor_close_left),
                                            enabled = idx > 0,
                                            onClick = { closeTabsByIndices((0 until idx).toList()) },
                                        ),
                                        GlassMenuItem(
                                            id = "close_right",
                                            label = context.getString(R.string.editor_close_right),
                                            enabled = idx < openTabs.lastIndex,
                                            onClick = { closeTabsByIndices(((idx + 1)..openTabs.lastIndex).toList()) },
                                        ),
                                        GlassMenuItem(
                                            id = "close_all",
                                            label = context.getString(R.string.editor_close_all),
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
                            onPrev = {
                                if (searchQuery.isNotEmpty()) {
                                    runCatching {
                                        val searcher = editorRef?.searcher ?: return@runCatching
                                        if (searcher.hasQuery()) searcher.gotoPrevious()
                                    }
                                }
                            },
                            onNext = {
                                if (searchQuery.isNotEmpty()) {
                                    runCatching {
                                        val searcher = editorRef?.searcher ?: return@runCatching
                                        if (searcher.hasQuery()) searcher.gotoNext()
                                    }
                                }
                            },
                            onReplace = {
                                if (searchQuery.isNotEmpty()) {
                                    runCatching {
                                        val searcher = editorRef?.searcher ?: return@runCatching
                                        if (searcher.hasQuery()) searcher.replaceCurrentMatch(replaceQuery)
                                    }
                                }
                            },
                            onReplaceAll = {
                                if (searchQuery.isNotEmpty()) {
                                    runCatching {
                                        val searcher = editorRef?.searcher ?: return@runCatching
                                        if (searcher.hasQuery()) searcher.replaceAll(replaceQuery)
                                    }
                                }
                            },
                            onClose = {
                                showSearchBar = false
                                runCatching { editorRef?.searcher?.stopSearch() }
                            },
                        )
                        HorizontalDivider()
                    }

                    // 3. Sora Editor Viewport + Resizable Sandbox Split
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxWidth()
                            .onSizeChanged { size ->
                                val hDp = with(density) { size.height.toDp().value }
                                if (hDp > 0f) workspaceHeightDp = hDp
                            },
                    ) {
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
                                    text = stringResource(R.string.editor_no_open_file),
                                    fontSize = 17.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.onSurface,
                                )
                                Spacer(modifier = Modifier.height(6.dp))
                                Text(
                                    text = stringResource(R.string.editor_no_open_file_desc),
                                    fontSize = 13.sp,
                                    color = colors.onSurfaceVariantSummary,
                                )
                                Spacer(modifier = Modifier.height(14.dp))
                                TextButton(
                                    text = stringResource(R.string.editor_open_tree),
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
                                    fontSize = 14.sp,
                                    lineHeight = (14f * 1.45f).sp,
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
                                        setTextSize(14f)
                                        setTabWidth(4)
                                        isWordwrap = wordWrap
                                        isLineNumberEnabled = true
                                        isHighlightBracketPair = true

                                        isApplyingProgrammaticChange = true
                                        try {
                                            SoraTextMateManager.applyThemeAndLanguage(this, initialTab.file, isDark, activeProject.dir)
                                            setText(initialTab.content, true, null)
                                            appliedTabPath = initialTab.file.absolutePath
                                        } finally {
                                            isApplyingProgrammaticChange = false
                                        }

                                        getComponent(EditorAutoCompletion::class.java).apply {
                                            setLayout(SplyraCompletionLayout())
                                            setAdapter(SplyraCompletionAdapter(SoraTextMateManager.monoTypeface(ctx)))
                                            setCompletionWndPositionMode(EditorAutoCompletion.WINDOW_POS_MODE_FULL_WIDTH_ALWAYS)
                                            setMaxHeight((240 * ctx.resources.displayMetrics.density).toInt())
                                        }
                                        diagnosticIndicatorStyle = DiagnosticIndicatorStyle.WAVY_LINE
                                        runCatching {
                                            getComponent(EditorDiagnosticTooltipWindow::class.java).isEnabled = syntaxCheckEnabled
                                        }
                                        registerDiagnosticProvider { container ->
                                            latestSyntaxIssueRef.get()?.let { container.addDiagnostic(LuaSyntaxChecker.toDiagnosticRegion(it)) }
                                        }

                                        subscribeEvent(ContentChangeEvent::class.java) { event, _ ->
                                            if (!isApplyingProgrammaticChange) {
                                                currentActiveTab?.isDirty = true
                                                if (event.action == ContentChangeEvent.ACTION_INSERT) {
                                                    val ch = event.changedText.toString()
                                                    val shouldTrigger = ch.endsWith(".") || ch.endsWith(":") ||
                                                        (
                                                            (ch.endsWith("\"") || ch.endsWith("'")) &&
                                                                run {
                                                                    val curLine = this.cursor.leftLine
                                                                    val curCol = this.cursor.leftColumn
                                                                    val lineStr = this.text.getLineString(curLine)
                                                                    val before = lineStr.substring(0, curCol.coerceIn(0, lineStr.length))
                                                                    LuaContextAnalyzer.detectStringContext(before) != null
                                                                }
                                                            )
                                                    if (shouldTrigger) {
                                                        post {
                                                            runCatching {
                                                                getComponent(EditorAutoCompletion::class.java).requireCompletion()
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                            syntaxRevision++
                                            cursorPos = this.cursor.leftLine to this.cursor.leftColumn
                                            canUndo = this.canUndo()
                                            canRedo = this.canRedo()
                                        }
                                        subscribeEvent(SelectionChangeEvent::class.java) { event, _ ->
                                            cursorPos = event.left.line to event.left.column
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

                        // Floating live parameter signature help card
                        signatureHelp?.let { sig ->
                            SignatureHelpOverlayCard(
                                info = sig,
                                isDark = isDark,
                                modifier = Modifier
                                    .align(Alignment.BottomCenter)
                                    .padding(horizontal = 12.dp, vertical = 6.dp),
                                onDismiss = {
                                    dismissedSigCallKey = "${sig.ownerName.orEmpty()}.${sig.functionName}"
                                    signatureHelp = null
                                },
                            )
                        }
                    }

                        if (activeProject.mode == ProjectMode.SANDBOX && showSandboxConsole) {
                            val minConsoleHeight = 132f
                            val maxConsoleHeight = (workspaceHeightDp * 0.80f).coerceAtLeast(180f)
                            val effectiveConsoleHeight = (
                                if (sandboxConsoleExpanded) workspaceHeightDp * 0.65f else sandboxConsoleHeightDp
                                ).coerceIn(minConsoleHeight, maxConsoleHeight)
                            SandboxConsolePanel(
                                state = sandboxState,
                                heightDp = effectiveConsoleHeight,
                                expanded = sandboxConsoleExpanded,
                                evalValue = sandboxEvalValue,
                                hasHistory = sandboxHistory.isNotEmpty(),
                                onEvalValueChange = {
                                    sandboxEvalValue = it
                                    sandboxHistoryIndex = -1
                                },
                                onInputFocusChanged = { focused ->
                                    sandboxInputFocused = focused
                                },
                                onResizeDeltaDp = { deltaDp ->
                                    if (sandboxConsoleExpanded) {
                                        sandboxConsoleHeightDp = (workspaceHeightDp * 0.65f).coerceIn(
                                            minConsoleHeight,
                                            maxConsoleHeight,
                                        )
                                        sandboxConsoleExpanded = false
                                    }
                                    sandboxConsoleHeightDp = (sandboxConsoleHeightDp - deltaDp).coerceIn(
                                        minConsoleHeight,
                                        maxConsoleHeight,
                                    )
                                },
                                onToggleExpand = {
                                    sandboxConsoleExpanded = !sandboxConsoleExpanded
                                },
                                onHistoryPrev = {
                                    if (sandboxHistory.isNotEmpty()) {
                                        val nextIdx = if (sandboxHistoryIndex < 0) {
                                            sandboxHistory.lastIndex
                                        } else {
                                            (sandboxHistoryIndex - 1).coerceAtLeast(0)
                                        }
                                        sandboxHistoryIndex = nextIdx
                                        val cmd = sandboxHistory[nextIdx]
                                        sandboxEvalValue = TextFieldValue(cmd, TextRange(cmd.length))
                                    }
                                },
                                onHistoryNext = {
                                    if (sandboxHistoryIndex >= 0) {
                                        if (sandboxHistoryIndex < sandboxHistory.lastIndex) {
                                            val nextIdx = sandboxHistoryIndex + 1
                                            sandboxHistoryIndex = nextIdx
                                            val cmd = sandboxHistory[nextIdx]
                                            sandboxEvalValue = TextFieldValue(cmd, TextRange(cmd.length))
                                        } else {
                                            sandboxHistoryIndex = -1
                                            sandboxEvalValue = TextFieldValue("")
                                        }
                                    }
                                },
                                onRun = {
                                    val targetProject = ProjectRepository.findProject(context, projectId) ?: activeProject
                                    runInHostSandbox(targetProject)
                                },
                                onReset = {
                                    scope.launch {
                                        HostSandboxRunner.reset(context)
                                        toast.info(context.getString(R.string.editor_sandbox_reset_ok))
                                    }
                                },
                                onClear = {
                                    scope.launch { HostSandboxRunner.clearLogs() }
                                },
                                onClose = { showSandboxConsole = false },
                                onSendEval = {
                                    val expr = sandboxEvalValue.text.trim()
                                    if (expr.isNotEmpty()) {
                                        if (sandboxHistory.lastOrNull() != expr) {
                                            sandboxHistory.add(expr)
                                            if (sandboxHistory.size > 50) {
                                                sandboxHistory.removeAt(0)
                                            }
                                        }
                                        sandboxHistoryIndex = -1
                                        sandboxEvalValue = TextFieldValue("")
                                        scope.launch {
                                            val ok = HostSandboxRunner.eval(context, expr)
                                            if (!ok) {
                                                val err = HostSandboxRunner.state.value.lastError.ifBlank { "eval failed" }
                                                toast.error(context.getString(R.string.editor_sandbox_run_fail, err))
                                            }
                                        }
                                    }
                                },
                            )
                        }
                    }

                    syntaxIssue?.let { issue ->
                        HorizontalDivider()
                        DiagnosticStatusStrip(
                            issue = issue,
                            onJumpToIssue = {
                                editorRef?.let { ed ->
                                    val targetLine = (issue.line - 1).coerceIn(0, (ed.lineCount - 1).coerceAtLeast(0))
                                    runCatching {
                                        ed.setSelection(targetLine, 0)
                                        ed.ensureSelectionVisible()
                                        ed.requestFocus()
                                    }
                                }
                            },
                        )
                    }

                    HorizontalDivider()

                    // 4. Bottom Quick Symbol Bar (single horizontal row + trailing customize button)
                    QuickSymbolBar(
                        config = symbolBarConfig,
                        onAction = { action ->
                            if (showSandboxConsole && sandboxInputFocused) {
                                SymbolBarActionExecutor.executeOnTextField(sandboxEvalValue, action)?.let { updated ->
                                    sandboxEvalValue = updated
                                    sandboxHistoryIndex = -1
                                }
                            } else {
                                val ed = editorRef
                                val tab = activeTab
                                if (ed != null && tab != null) {
                                    SymbolBarActionExecutor.executeOnEditor(
                                        editor = ed,
                                        action = action,
                                        fileName = tab.file.name,
                                        onFormatCode = {
                                            val currentText = ed.text.toString()
                                            CodeFormatter.formatCode(tab.file.name, currentText)
                                                .onSuccess { formatted ->
                                                    if (formatted != currentText) {
                                                        if (ed.text !== tab.content) {
                                                            tab.content = ed.text
                                                        }
                                                        ed.text.replace(0, ed.text.length, formatted)
                                                        tab.isDirty = true
                                                        canUndo = ed.canUndo()
                                                        canRedo = ed.canRedo()
                                                        toast.success(context.getString(R.string.editor_formatted, tab.file.name))
                                                    } else {
                                                        toast.info(context.getString(R.string.editor_format_ok))
                                                    }
                                                }
                                                .onFailure { err ->
                                                    toast.error(err.message ?: context.getString(R.string.editor_format_failed))
                                                }
                                        },
                                        onAfterEdit = {
                                            canUndo = ed.canUndo()
                                            canRedo = ed.canRedo()
                                        },
                                    )
                                }
                            }
                        },
                        onOpenCustomizer = {
                            focusManager.clearFocus(force = true)
                            showSymbolBarCustomizer = true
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

        // Full-screen Quick Symbol Bar customizer overlay
        AnimatedVisibility(
            visible = showSymbolBarCustomizer,
            enter = slideInHorizontally(initialOffsetX = { it }) + fadeIn(),
            exit = slideOutHorizontally(targetOffsetX = { it }) + fadeOut(),
        ) {
            SymbolBarCustomizerScreen(
                onBack = {
                    showSymbolBarCustomizer = false
                    editorRef?.let { ed -> ed.post { runCatching { ed.requestFocus() } } }
                },
                enableBackHandler = showSymbolBarCustomizer,
            )
        }
    }

    // Create File Dialog (text input requires modal dialog)
    showCreateFileParent?.let { parentRel ->
        NameInputDialog(
            title = stringResource(R.string.editor_new_file_title),
            summary = stringResource(if (parentRel.isEmpty()) R.string.editor_at_root else R.string.editor_at_dir, parentRel),
            label = stringResource(R.string.editor_file_name_hint),
            initialValue = "",
            confirmText = stringResource(R.string.editor_create),
            onDismiss = { showCreateFileParent = null },
            onConfirm = { inputName ->
                ProjectRepository.createFile(context, activeProject.dir, parentRel, inputName)
                    .onSuccess { created ->
                        if (parentRel.isNotEmpty()) expandedDirs = expandedDirs + parentRel
                        refreshTree()
                        openFileInTab(created)
                        showCreateFileParent = null
                        scope.launch { drawerState.close() }
                    }
                    .onFailure { err ->
                        toast.error(err.message ?: context.getString(R.string.editor_create_file_failed))
                        showCreateFileParent = null
                    }
            },
        )
    }

    // Create Folder Dialog
    showCreateFolderParent?.let { parentRel ->
        NameInputDialog(
            title = stringResource(R.string.editor_new_dir_title),
            summary = stringResource(if (parentRel.isEmpty()) R.string.editor_at_root else R.string.editor_at_dir, parentRel),
            label = stringResource(R.string.editor_dir_name),
            initialValue = "",
            confirmText = stringResource(R.string.editor_create),
            onDismiss = { showCreateFolderParent = null },
            onConfirm = { inputName ->
                ProjectRepository.createFolder(context, activeProject.dir, parentRel, inputName)
                    .onSuccess { created ->
                        val createdRel = created.relativeTo(activeProject.dir).invariantSeparatorsPath
                        expandedDirs = expandedDirs + createdRel
                        if (parentRel.isNotEmpty()) expandedDirs = expandedDirs + parentRel
                        refreshTree()
                        showCreateFolderParent = null
                    }
                    .onFailure { err ->
                        toast.error(err.message ?: context.getString(R.string.editor_create_dir_failed))
                        showCreateFolderParent = null
                    }
            },
        )
    }

    // Rename Dialog
    renameTargetNode?.let { node ->
        NameInputDialog(
            title = stringResource(R.string.editor_rename),
            summary = node.relativePath,
            label = stringResource(R.string.editor_new_name),
            initialValue = node.name,
            confirmText = stringResource(R.string.editor_rename),
            onDismiss = { renameTargetNode = null },
            onConfirm = { newName ->
                ProjectRepository.renameFile(context, activeProject.dir, node.file, newName)
                    .onSuccess {
                        val closedIndex = openTabs.indexOfFirst { it.file.absolutePath == node.file.absolutePath }
                        if (closedIndex >= 0) closeTabsByIndices(listOf(closedIndex))
                        refreshTree()
                        renameTargetNode = null
                    }
                    .onFailure { err ->
                        toast.error(err.message ?: context.getString(R.string.editor_rename_failed))
                        renameTargetNode = null
                    }
            },
        )
    }

    StandaloneBuildDialog(
        show = showBuildApkDialog,
        project = activeProject,
        onDismiss = { showBuildApkDialog = false },
    )

    // Delete File Confirmation Sheet
    deleteConfirmNode?.let { node ->
        SplyraSheet(
            show = true,
            title = stringResource(R.string.projects_delete_title),
            summary = if (node.isDirectory) {
                stringResource(R.string.editor_delete_dir_summary, node.relativePath)
            } else {
                stringResource(R.string.editor_delete_file_summary, node.relativePath)
            },
            confirmDestructive = true,
            onDismissRequest = { deleteConfirmNode = null },
            onConfirm = {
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
        ) {
            Spacer(modifier = Modifier.height(4.dp))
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
    moreVisibleAlpha: Float,
    pressSlideMenuState: GlassMenuState,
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
                contentDescription = stringResource(R.string.editor_file_manager),
                modifier = Modifier.size(20.dp),
                tint = colors.onSurface,
            )
        }
        Column(
            modifier = Modifier
                .weight(1f)
                .padding(horizontal = 6.dp),
        ) {
            SplyraBlurText(
                text = projectName,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                transition = SplyraBlurTransitions.Subtle,
                contentAlignment = Alignment.CenterStart,
            )
            SplyraBlurText(
                text = subtitle,
                fontSize = 11.sp,
                color = colors.onSurfaceVariantSummary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                transition = SplyraBlurTransitions.Subtle,
                contentAlignment = Alignment.CenterStart,
            )
        }

        val toolbarGroupFill = colors.onSurface.copy(alpha = 0.06f)
        LiquidButtonGroup(
            backdrop = null,
            spacing = 3.dp,
            surfaceColor = toolbarGroupFill,
        ) {
            LiquidIconButton(
                onClick = onUndo,
                backdrop = null,
                size = 34.dp,
                enabled = canUndo,
                showBorder = false,
                surfaceColor = toolbarGroupFill,
            ) {
                Icon(
                    imageVector = MiuixIcons.Undo,
                    contentDescription = stringResource(R.string.editor_undo),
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
                surfaceColor = toolbarGroupFill,
            ) {
                Icon(
                    imageVector = MiuixIcons.Redo,
                    contentDescription = stringResource(R.string.editor_redo),
                    modifier = Modifier.size(18.dp),
                    tint = colors.onSurface,
                )
            }
            LiquidIconButton(
                onClick = onSave,
                backdrop = null,
                size = 34.dp,
                showBorder = false,
                surfaceColor = toolbarGroupFill,
            ) {
                Icon(
                    imageVector = SplyraEditorIcons.Save,
                    contentDescription = stringResource(R.string.editor_save),
                    modifier = Modifier.size(18.dp),
                    tint = if (anyDirty) colors.primary else colors.onSurface,
                )
            }
            LiquidIconButton(
                onClick = onPushRun,
                backdrop = null,
                size = 34.dp,
                showBorder = false,
                surfaceColor = colors.primary.copy(alpha = 0.16f),
            ) {
                Icon(
                    imageVector = MiuixIcons.Play,
                    contentDescription = stringResource(R.string.editor_push_run),
                    modifier = Modifier.size(18.dp),
                    tint = colors.primary,
                )
            }
            LiquidIconButton(
                onClick = { onOpenMore(moreBtnBounds) },
                backdrop = null,
                size = 34.dp,
                showBorder = false,
                visibleAlpha = moreVisibleAlpha,
                pressSlideMenuState = pressSlideMenuState,
                onPressOpenMenu = { onOpenMore(moreBtnBounds) },
                surfaceColor = toolbarGroupFill,
                modifier = Modifier.onGloballyPositioned { moreBtnBounds = it.boundsInWindow() },
            ) {
                Icon(
                    imageVector = MiuixIcons.More,
                    contentDescription = stringResource(R.string.viewer_more_options),
                    modifier = Modifier.size(18.dp),
                    tint = colors.onSurface,
                )
            }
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
                    contentDescription = stringResource(R.string.editor_close_tab_short),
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
    val hasQuery = query.isNotEmpty()
    val navTint = if (hasQuery) colors.onSurface else colors.onSurfaceVariantSummary.copy(alpha = 0.4f)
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
                label = stringResource(R.string.editor_find),
                useLabelAsPlaceholder = true,
                modifier = Modifier.weight(1f),
            )
            IconButton(onClick = onPrev, enabled = hasQuery, minWidth = 34.dp, minHeight = 34.dp) {
                Icon(
                    imageVector = SplyraEditorIcons.ArrowUp,
                    contentDescription = stringResource(R.string.editor_prev),
                    modifier = Modifier.size(18.dp),
                    tint = navTint,
                )
            }
            IconButton(onClick = onNext, enabled = hasQuery, minWidth = 34.dp, minHeight = 34.dp) {
                Icon(
                    imageVector = SplyraEditorIcons.ArrowDown,
                    contentDescription = stringResource(R.string.editor_next),
                    modifier = Modifier.size(18.dp),
                    tint = navTint,
                )
            }
            IconButton(onClick = onClose, minWidth = 34.dp, minHeight = 34.dp) {
                Icon(
                    imageVector = MiuixIcons.Basic.Close,
                    contentDescription = stringResource(R.string.editor_close_search),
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
                label = stringResource(R.string.editor_replace_with),
                useLabelAsPlaceholder = true,
                modifier = Modifier.weight(1f),
            )
            TextButton(
                text = stringResource(R.string.editor_replace),
                onClick = onReplace,
                enabled = hasQuery,
                minHeight = 34.dp,
                insideMargin = PaddingValues(horizontal = 10.dp, vertical = 6.dp),
            )
            TextButton(
                text = stringResource(R.string.editor_replace_all),
                onClick = onReplaceAll,
                enabled = hasQuery,
                colors = ButtonDefaults.textButtonColorsPrimary(),
                minHeight = 34.dp,
                insideMargin = PaddingValues(horizontal = 10.dp, vertical = 6.dp),
            )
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
    searchFocusable: Boolean = true,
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
                text = project.targetPackage.ifEmpty { stringResource(R.string.editor_no_target_pkg) },
                fontSize = 12.sp,
                color = colors.onSurfaceVariantSummary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            TextField(
                value = searchQuery,
                onValueChange = onSearchQueryChange,
                label = stringResource(R.string.editor_search_files),
                useLabelAsPlaceholder = true,
                trailingIcon = if (searchQuery.isNotEmpty()) {
                    {
                        IconButton(onClick = { onSearchQueryChange("") }, minWidth = 28.dp, minHeight = 28.dp) {
                            Icon(
                                imageVector = MiuixIcons.Basic.Close,
                                contentDescription = stringResource(R.string.viewer_clear),
                                modifier = Modifier.size(14.dp),
                                tint = colors.onSurfaceVariantSummary,
                            )
                        }
                    }
                } else {
                    null
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .focusProperties { canFocus = searchFocusable },
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                DrawerHeaderAction(
                    icon = MiuixIcons.Add,
                    label = stringResource(R.string.editor_tab_files),
                    onClick = onCreateFileRoot,
                    modifier = Modifier.weight(1f),
                )
                DrawerHeaderAction(
                    icon = MiuixIcons.AddFolder,
                    label = stringResource(R.string.editor_tab_dirs),
                    onClick = onCreateFolderRoot,
                    modifier = Modifier.weight(1f),
                )
                DrawerHeaderAction(
                    icon = MiuixIcons.Import,
                    label = stringResource(R.string.editor_tab_import),
                    onClick = onImportAsset,
                    modifier = Modifier.weight(1f),
                )
                IconButton(onClick = onRefreshTree, minWidth = 34.dp, minHeight = 34.dp) {
                    Icon(
                        imageVector = MiuixIcons.Refresh,
                        contentDescription = stringResource(R.string.logs_refresh),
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
                        contentDescription = stringResource(R.string.editor_file_actions),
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
    SplyraSheet(
        show = true,
        title = title,
        summary = summary,
        onDismissRequest = onDismiss,
        onConfirm = { onConfirm(value) },
    ) {
        TextField(
            value = value,
            onValueChange = { value = it },
            label = label,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@Composable
private fun SandboxConsolePanel(
    state: SandboxConsoleState,
    heightDp: Float,
    expanded: Boolean,
    evalValue: TextFieldValue,
    hasHistory: Boolean,
    onEvalValueChange: (TextFieldValue) -> Unit,
    onInputFocusChanged: (Boolean) -> Unit,
    onResizeDeltaDp: (Float) -> Unit,
    onToggleExpand: () -> Unit,
    onHistoryPrev: () -> Unit,
    onHistoryNext: () -> Unit,
    onRun: () -> Unit,
    onReset: () -> Unit,
    onClear: () -> Unit,
    onClose: () -> Unit,
    onSendEval: () -> Unit,
) {
    val isDark = LocalSplyraDarkTheme.current
    val density = LocalDensity.current
    val listState = rememberLazyListState()
    val currentOnResizeDeltaDp by rememberUpdatedState(onResizeDeltaDp)
    val currentOnToggleExpand by rememberUpdatedState(onToggleExpand)

    val termBg = if (isDark) Color(0xFF0D1117) else Color(0xFFF6F8FA)
    val termChrome = if (isDark) Color(0xFF161B22) else Color(0xFFECEFF4)
    val termBorder = if (isDark) Color(0xFF262C36) else Color(0xFFD0D7DE)
    val termFg = if (isDark) Color(0xFFE6EDF3) else Color(0xFF1F2328)
    val termMuted = if (isDark) Color(0xFF8B949E) else Color(0xFF57606A)
    val termPrompt = if (isDark) Color(0xFF3FB950) else Color(0xFF1A7F37)
    val termInfo = if (isDark) Color(0xFF58A6FF) else Color(0xFF0969DA)
    val termWarn = if (isDark) Color(0xFFD29922) else Color(0xFF9A6700)
    val termError = if (isDark) Color(0xFFFF7B72) else Color(0xFFCF222E)

    LaunchedEffect(state.lines.size) {
        if (state.lines.isNotEmpty()) {
            val lastVisible = listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1
            val nearBottom = lastVisible < 0 || lastVisible >= (state.lines.lastIndex - 3)
            if (nearBottom) {
                listState.animateScrollToItem(state.lines.lastIndex)
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .height(heightDp.dp)
            .background(termBg),
    ) {
        // 1. Draggable resize handle bar (double-tap toggles expand)
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(20.dp)
                .background(termChrome)
                .pointerInput(Unit) {
                    detectVerticalDragGestures { change, dragAmountPx ->
                        change.consume()
                        val deltaDp = with(density) { dragAmountPx.toDp().value }
                        if (deltaDp != 0f) {
                            currentOnResizeDeltaDp(deltaDp)
                        }
                    }
                }
                .pointerInput(Unit) {
                    detectTapGestures(onDoubleTap = { currentOnToggleExpand() })
                },
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .width(38.dp)
                    .height(3.5.dp)
                    .clip(CircleShape)
                    .background(termMuted.copy(alpha = 0.55f)),
            )
        }

        // 2. Compact terminal title & icon-only actions (32.dp)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(32.dp)
                .background(termChrome)
                .padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(if (state.running) termWarn else termPrompt),
            )
            Spacer(modifier = Modifier.width(6.dp))
            Text(
                text = if (state.running) {
                    "sandbox · ${stringResource(R.string.editor_sandbox_running)}"
                } else if (state.lines.isNotEmpty()) {
                    "sandbox (${state.lines.size})"
                } else {
                    "sandbox"
                },
                fontSize = 11.5.sp,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.SemiBold,
                color = termFg,
                modifier = Modifier.weight(1f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            SandboxToolbarIconButton(
                icon = MiuixIcons.Play,
                contentDescription = stringResource(R.string.editor_sandbox_run),
                tint = termPrompt,
                enabled = !state.running,
                onClick = onRun,
            )
            SandboxToolbarIconButton(
                icon = MiuixIcons.Refresh,
                contentDescription = stringResource(R.string.editor_sandbox_reset),
                tint = termMuted,
                enabled = !state.running,
                onClick = onReset,
            )
            SandboxToolbarIconButton(
                icon = MiuixIcons.Delete,
                contentDescription = stringResource(R.string.editor_sandbox_clear),
                tint = termMuted,
                onClick = onClear,
            )
            SandboxToolbarIconButton(
                icon = if (expanded) SplyraEditorIcons.ArrowDown else SplyraEditorIcons.ArrowUp,
                contentDescription = stringResource(
                    if (expanded) R.string.editor_sandbox_collapse else R.string.editor_sandbox_expand,
                ),
                tint = termMuted,
                onClick = onToggleExpand,
            )
            SandboxToolbarIconButton(
                icon = MiuixIcons.Basic.Close,
                contentDescription = stringResource(R.string.editor_sandbox_close),
                tint = termMuted,
                onClick = onClose,
            )
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(1.dp)
                .background(termBorder),
        )

        if (state.lastError.isNotBlank()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(termError.copy(alpha = 0.14f))
                    .padding(horizontal = 10.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Box(
                    modifier = Modifier
                        .width(2.dp)
                        .height(14.dp)
                        .background(termError),
                )
                Text(
                    text = state.lastError,
                    fontSize = 11.sp,
                    lineHeight = 14.sp,
                    fontFamily = FontFamily.Monospace,
                    color = termError,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        // 3. Monospace selectable terminal stream
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .background(termBg)
                .padding(horizontal = 10.dp, vertical = 5.dp),
        ) {
            if (state.lines.isEmpty()) {
                Text(
                    text = stringResource(R.string.editor_sandbox_empty),
                    fontSize = 11.5.sp,
                    fontFamily = FontFamily.Monospace,
                    color = termMuted,
                    modifier = Modifier.align(Alignment.CenterStart),
                )
            } else {
                SelectionContainer {
                    LazyColumn(
                        state = listState,
                        modifier = Modifier.fillMaxSize(),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        items(state.lines, key = { it.seq }) { line ->
                            SandboxConsoleLineRow(
                                line = line,
                                termFg = termFg,
                                termMuted = termMuted,
                                termPrompt = termPrompt,
                                termInfo = termInfo,
                                termWarn = termWarn,
                                termError = termError,
                            )
                        }
                    }
                }
            }
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(1.dp)
                .background(termBorder),
        )

        // 4. Compact 36.dp terminal REPL prompt bar
        val canSend = !state.running && evalValue.text.isNotBlank()
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(36.dp)
                .background(termChrome)
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(
                text = if (state.running) "…" else ">",
                fontSize = 13.sp,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.Bold,
                color = if (state.running) termWarn else termPrompt,
            )
            Box(
                modifier = Modifier.weight(1f),
                contentAlignment = Alignment.CenterStart,
            ) {
                if (evalValue.text.isEmpty()) {
                    Text(
                        text = stringResource(R.string.editor_sandbox_eval_hint),
                        fontSize = 12.sp,
                        fontFamily = FontFamily.Monospace,
                        color = termMuted.copy(alpha = 0.72f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                BasicTextField(
                    value = evalValue,
                    onValueChange = onEvalValueChange,
                    singleLine = true,
                    textStyle = TextStyle(
                        color = termFg,
                        fontSize = 12.5.sp,
                        fontFamily = FontFamily.Monospace,
                    ),
                    cursorBrush = SolidColor(termPrompt),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(
                        onSend = {
                            if (canSend) onSendEval()
                        },
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .onFocusChanged { state -> onInputFocusChanged(state.isFocused) },
                )
            }
            if (hasHistory) {
                SandboxToolbarIconButton(
                    icon = SplyraEditorIcons.ArrowUp,
                    contentDescription = stringResource(R.string.editor_sandbox_history_prev),
                    tint = termMuted,
                    onClick = onHistoryPrev,
                )
                SandboxToolbarIconButton(
                    icon = SplyraEditorIcons.ArrowDown,
                    contentDescription = stringResource(R.string.editor_sandbox_history_next),
                    tint = termMuted,
                    onClick = onHistoryNext,
                )
            }
            Box(
                modifier = Modifier
                    .size(26.dp)
                    .clip(RoundedCornerShape(6.dp))
                    .background(if (canSend) termPrompt.copy(alpha = 0.18f) else Color.Transparent)
                    .clickable(enabled = canSend, onClick = onSendEval),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = MiuixIcons.Play,
                    contentDescription = stringResource(R.string.editor_sandbox_eval_send),
                    modifier = Modifier.size(14.dp),
                    tint = if (canSend) termPrompt else termMuted.copy(alpha = 0.45f),
                )
            }
        }
    }
}

@Composable
private fun SandboxToolbarIconButton(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    contentDescription: String,
    tint: Color,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .size(26.dp)
            .clip(RoundedCornerShape(6.dp))
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = contentDescription,
            modifier = Modifier.size(15.dp),
            tint = if (enabled) tint else tint.copy(alpha = 0.35f),
        )
    }
}

@Composable
private fun SandboxConsoleLineRow(
    line: SandboxLogLine,
    termFg: Color,
    termMuted: Color,
    termPrompt: Color,
    termInfo: Color,
    termWarn: Color,
    termError: Color,
) {
    val lineText = when (line.tag) {
        ">" -> buildAnnotatedString {
            withStyle(SpanStyle(color = termPrompt, fontWeight = FontWeight.Bold)) {
                append("> ")
            }
            withStyle(SpanStyle(color = termFg)) {
                append(line.msg)
            }
        }
        "=" -> buildAnnotatedString {
            withStyle(SpanStyle(color = termInfo, fontWeight = FontWeight.Bold)) {
                append("← ")
            }
            withStyle(SpanStyle(color = termFg)) {
                append(line.msg)
            }
        }
        else -> {
            val lvlColor = when (line.level) {
                "E" -> termError
                "W" -> termWarn
                "I" -> termInfo
                else -> termMuted
            }
            val msgColor = when (line.level) {
                "E" -> termError
                "W" -> termWarn
                "D" -> termMuted
                else -> termFg
            }
            buildAnnotatedString {
                withStyle(SpanStyle(color = lvlColor, fontWeight = FontWeight.SemiBold)) {
                    append(line.level)
                }
                if (line.tag.isNotBlank()) {
                    withStyle(SpanStyle(color = termMuted)) {
                        append("/")
                        append(line.tag)
                    }
                }
                withStyle(SpanStyle(color = termMuted)) {
                    append("  ")
                }
                withStyle(SpanStyle(color = msgColor)) {
                    append(line.msg)
                }
            }
        }
    }
    Text(
        text = lineText,
        fontSize = 11.5.sp,
        lineHeight = 16.sp,
        fontFamily = FontFamily.Monospace,
        modifier = Modifier.fillMaxWidth(),
    )
}

@Composable
private fun DiagnosticStatusStrip(
    issue: LuaSyntaxIssue,
    onJumpToIssue: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.error.copy(alpha = 0.08f))
            .clickable(onClick = onJumpToIssue)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .size(7.dp)
                .clip(CircleShape)
                .background(colors.error),
        )
        Text(
            text = "${issue.line}: ${issue.message}",
            fontSize = 12.sp,
            fontFamily = FontFamily.Monospace,
            color = colors.error,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
    }
}

@Composable
private fun SignatureHelpOverlayCard(
    info: SignatureHelpInfo,
    isDark: Boolean,
    modifier: Modifier = Modifier,
    onDismiss: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val cardBg = if (isDark) Color(0xF51E212B) else Color(0xFAFAFAFC)
    val borderColor = if (isDark) Color(0xFF353B4B) else Color(0xFFD8DCE6)
    val activeParamColor = if (isDark) Color(0xFF93B4FF) else Color(0xFF3B5BDB)
    val primaryText = if (isDark) Color(0xFFE6EAF2) else Color(0xFF1F2329)
    val mutedText = if (isDark) Color(0xFF9BA3B4) else Color(0xFF646D7A)

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(cardBg)
            .border(1.dp, borderColor, RoundedCornerShape(12.dp))
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        val visibleSigs = info.signatures.take(4)
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Column(
                modifier = Modifier
                    .weight(1f)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                for (sig in visibleSigs) {
                    val paramCount = sig.params.size
                    val activeHighlightIdx = if (paramCount > 0 && sig.params.last() == "..." && info.activeParamIndex >= paramCount - 1) {
                        paramCount - 1
                    } else {
                        info.activeParamIndex
                    }
                    val sigText = buildAnnotatedString {
                        withStyle(SpanStyle(color = primaryText)) {
                            append(info.functionName)
                            append("(")
                        }
                        sig.params.forEachIndexed { idx, p ->
                            if (idx > 0) {
                                withStyle(SpanStyle(color = mutedText)) {
                                    append(", ")
                                }
                            }
                            if (idx == activeHighlightIdx) {
                                withStyle(SpanStyle(color = activeParamColor, fontWeight = FontWeight.Bold)) {
                                    append(p)
                                }
                            } else {
                                withStyle(SpanStyle(color = primaryText)) {
                                    append(p)
                                }
                            }
                        }
                        withStyle(SpanStyle(color = primaryText)) {
                            append(")")
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text(
                            text = sigText,
                            fontSize = 12.5.sp,
                            fontFamily = FontFamily.Monospace,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        val meta = buildString {
                            if (sig.returnType.isNotEmpty()) append(sig.returnType)
                            if (paramCount > 0) {
                                if (isNotEmpty()) append(" · ")
                                append("${(activeHighlightIdx + 1).coerceIn(1, paramCount)}/$paramCount")
                            }
                        }
                        if (meta.isNotEmpty()) {
                            Text(
                                text = meta,
                                fontSize = 11.5.sp,
                                fontFamily = FontFamily.Monospace,
                                color = mutedText,
                                maxLines = 1,
                            )
                        }
                    }
                }
            }
            Box(
                modifier = Modifier
                    .size(20.dp)
                    .clip(CircleShape)
                    .clickable(onClick = onDismiss),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = MiuixIcons.Basic.Close,
                    contentDescription = "dismiss signature",
                    modifier = Modifier.size(13.dp),
                    tint = colors.onSurfaceVariantSummary,
                )
            }
        }
        val leadDoc = visibleSigs.firstOrNull()?.doc.orEmpty()
        if (leadDoc.isNotEmpty()) {
            Text(
                text = leadDoc,
                fontSize = 11.sp,
                color = mutedText,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
