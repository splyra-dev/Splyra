package com.kulipai.splyra.ui

import android.app.Activity
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerDefaults
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.kulipai.splyra.R
import com.kulipai.splyra.app.App
import com.kulipai.splyra.project.DeploymentRepository
import com.kulipai.splyra.storage.MediaSafStorage
import com.kulipai.splyra.ui.components.GlassMenuState
import com.kulipai.splyra.ui.components.LocalSplyraToast
import com.kulipai.splyra.ui.components.MiuixOverlaySlideContainer
import com.kulipai.splyra.ui.components.SplyraLiquidBottomBar
import com.kulipai.splyra.ui.components.SplyraToastHost
import com.kulipai.splyra.ui.components.rememberSplyraToastState
import com.kulipai.splyra.ui.components.liquid.LiquidIconButton
import com.kulipai.splyra.ui.editor.SoraTextMateManager
import com.kulipai.splyra.ui.editor.SplyraLuaCompletionCatalog
import com.kulipai.splyra.ui.navigation.SplyraTab
import com.kulipai.splyra.ui.screen.editor.ProjectEditorScreen
import com.kulipai.splyra.ui.screen.home.HomeScreen
import com.kulipai.splyra.ui.screen.logs.LogViewerScreen
import com.kulipai.splyra.ui.screen.logs.LogViewerTarget
import com.kulipai.splyra.ui.screen.logs.LogsScreen
import com.kulipai.splyra.ui.screen.projects.ProjectsScreen
import com.kulipai.splyra.ui.screen.settings.AboutScreen
import com.kulipai.splyra.ui.screen.settings.PluginsScreen
import com.kulipai.splyra.ui.screen.settings.SettingsScreen
import com.kulipai.splyra.ui.editor.SymbolBarCustomizerScreen
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import io.github.libxposed.service.XposedService
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.ScrollBehavior
import top.yukonga.miuix.kmp.basic.TopAppBar
import top.yukonga.miuix.kmp.blur.LayerBackdrop
import top.yukonga.miuix.kmp.glass.GlassTopAppBar
import top.yukonga.miuix.kmp.glass.GlassTopAppBarDefaults
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme

private sealed interface SplyraOverlayRoute {
    data class Editor(val projectId: String) : SplyraOverlayRoute
    data class LogViewer(val target: LogViewerTarget) : SplyraOverlayRoute
    data object Plugins : SplyraOverlayRoute
    data object SymbolBarCustomizer : SplyraOverlayRoute
    data object About : SplyraOverlayRoute
}

@Composable
fun SplyraAppShell(
    nativeBanner: String,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val tabs = SplyraTab.visibleTabs
    val pagerState = rememberPagerState(initialPage = 0, pageCount = { tabs.size })

    var lsposedService by remember { mutableStateOf(App.mService) }
    var mediaTreeUri by remember { mutableStateOf<Uri?>(MediaSafStorage.getAuthorizedTreeUri(context)) }
    var safMessage by remember { mutableStateOf<String?>(null) }
    var refreshTick by remember { mutableIntStateOf(0) }
    var projectsRefreshTick by remember { mutableIntStateOf(0) }
    var logsRefreshTick by remember { mutableIntStateOf(0) }
    var editingProjectId by rememberSaveable { mutableStateOf<String?>(null) }
    var activeLogTarget by remember { mutableStateOf<LogViewerTarget?>(null) }
    var showPluginsScreen by rememberSaveable { mutableStateOf(false) }
    var showSymbolBarScreen by rememberSaveable { mutableStateOf(false) }
    var pluginsRefreshTick by remember { mutableIntStateOf(0) }
    var showAboutScreen by rememberSaveable { mutableStateOf(false) }
    val toastState = rememberSplyraToastState()

    // Pre-warm Sora TextMate grammars, font, and Lua stubs off the UI thread so editor slide-in never drops frames
    LaunchedEffect(Unit) {
        delay(300L)
        withContext(Dispatchers.IO) {
            runCatching { SoraTextMateManager.ensureInitialized(context) }
            runCatching { SoraTextMateManager.monoTypeface(context) }
            runCatching { SplyraLuaCompletionCatalog.ensureLoaded(context) }
        }
    }

    DisposableEffect(Unit) {
        val listener = object : App.ServiceStateListener {
            override fun onServiceStateChanged(service: XposedService?) {
                lsposedService = service
            }
        }
        App.addServiceStateListener(listener, notifyImmediately = true)
        onDispose {
            App.removeServiceStateListener(listener)
        }
    }

    LaunchedEffect(lsposedService) {
        if (lsposedService != null) {
            withContext(Dispatchers.IO) {
                DeploymentRepository.syncRuntimeConfig(context, lsposedService)
            }
        }
    }

    val mediaLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.StartActivityForResult(),
    ) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            val uri = result.data?.data
            if (uri != null && MediaSafStorage.saveGrantedTree(context, uri)) {
                mediaTreeUri = MediaSafStorage.getAuthorizedTreeUri(context)
                val msg = context.getString(R.string.shell_saf_saved)
                safMessage = msg
                toastState.success(msg)
                logsRefreshTick++
            } else {
                val msg = context.getString(R.string.shell_saf_save_failed)
                safMessage = msg
                toastState.error(msg)
            }
        } else {
            val msg = context.getString(R.string.shell_saf_cancelled)
            safMessage = msg
            toastState.info(msg)
        }
    }

    val bottomBarBackdrop = rememberKyantLayerBackdrop()
    val navBarBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val bottomBarClearance = navBarBottom + 96.dp
    val surfaceColor = MiuixTheme.colorScheme.surface

    val activeOverlay: SplyraOverlayRoute? = when {
        editingProjectId != null -> SplyraOverlayRoute.Editor(editingProjectId!!)
        activeLogTarget != null -> SplyraOverlayRoute.LogViewer(activeLogTarget!!)
        showPluginsScreen -> SplyraOverlayRoute.Plugins
        showSymbolBarScreen -> SplyraOverlayRoute.SymbolBarCustomizer
        showAboutScreen -> SplyraOverlayRoute.About
        else -> null
    }

    CompositionLocalProvider(LocalSplyraToast provides toastState) {
        Box(modifier = Modifier.fillMaxSize()) {
            MiuixOverlaySlideContainer(
                activeOverlay = activeOverlay,
                modifier = Modifier.background(surfaceColor),
                backgroundContent = {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(surfaceColor),
                    ) {
                        // Sibling 1: Full-viewport opaque pager recorded by bottomBarBackdrop
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .kyantLayerBackdrop(bottomBarBackdrop)
                                .background(surfaceColor),
                        ) {
                            HorizontalPager(
                                state = pagerState,
                                beyondViewportPageCount = (tabs.size - 1).coerceAtLeast(1),
                                overscrollEffect = null,
                                userScrollEnabled = false,
                                flingBehavior = PagerDefaults.flingBehavior(
                                    state = pagerState,
                                    snapAnimationSpec = spring(dampingRatio = 1f, stiffness = 380f),
                                ),
                                modifier = Modifier.fillMaxSize(),
                            ) { pageIndex ->
                                val isPageActive = activeOverlay == null && pagerState.currentPage == pageIndex
                                when (tabs[pageIndex]) {
                                    SplyraTab.HOME -> HomeScreen(
                                        lsposedService = lsposedService,
                                        mediaTreeUri = mediaTreeUri,
                                        safMessage = safMessage,
                                        nativeBanner = nativeBanner,
                                        refreshTick = refreshTick,
                                        bottomBarClearance = bottomBarClearance,
                                        isPageActive = isPageActive,
                                        onRefresh = {
                                            lsposedService = App.mService
                                            mediaTreeUri = MediaSafStorage.getAuthorizedTreeUri(context)
                                            refreshTick++
                                        },
                                        onAuthorizeMedia = {
                                            mediaLauncher.launch(MediaSafStorage.buildMediaTreeIntent())
                                        },
                                        onClearMediaAuth = {
                                            MediaSafStorage.clearAuthorization(context)
                                            mediaTreeUri = null
                                            val msg = context.getString(R.string.shell_saf_cleared)
                                            safMessage = msg
                                            toastState.info(msg)
                                            logsRefreshTick++
                                        },
                                    )

                                    SplyraTab.PROJECTS -> ProjectsScreen(
                                        lsposedService = lsposedService,
                                        mediaTreeUri = mediaTreeUri,
                                        bottomBarClearance = bottomBarClearance,
                                        refreshTick = projectsRefreshTick,
                                        isPageActive = isPageActive,
                                        onOpenProject = { project ->
                                            editingProjectId = project.id
                                        },
                                    )

                                    SplyraTab.REPO -> Unit

                                    SplyraTab.LOGS -> LogsScreen(
                                        mediaTreeUri = mediaTreeUri,
                                        refreshTick = logsRefreshTick,
                                        bottomBarClearance = bottomBarClearance,
                                        isPageActive = isPageActive,
                                        onAuthorizeMedia = {
                                            mediaLauncher.launch(MediaSafStorage.buildMediaTreeIntent())
                                        },
                                        onOpenLog = { entry ->
                                            activeLogTarget = LogViewerTarget.SessionFile(entry)
                                        },
                                        onOpenLogcat = {
                                            activeLogTarget = LogViewerTarget.AppLogcat
                                        },
                                    )

                                    SplyraTab.SETTINGS -> SettingsScreen(
                                        lsposedService = lsposedService,
                                        mediaTreeUri = mediaTreeUri,
                                        bottomBarClearance = bottomBarClearance,
                                        isPageActive = isPageActive,
                                        onAuthorizeMedia = {
                                            mediaLauncher.launch(MediaSafStorage.buildMediaTreeIntent())
                                        },
                                        onClearMediaAuth = {
                                            MediaSafStorage.clearAuthorization(context)
                                            mediaTreeUri = null
                                            val msg = context.getString(R.string.shell_saf_cleared)
                                            safMessage = msg
                                            toastState.info(msg)
                                            logsRefreshTick++
                                        },
                                        onBackupRestored = {
                                            projectsRefreshTick++
                                            logsRefreshTick++
                                            refreshTick++
                                        },
                                        pluginsRefreshTick = pluginsRefreshTick,
                                        onOpenPlugins = {
                                            showPluginsScreen = true
                                        },
                                        onOpenSymbolBar = {
                                            showSymbolBarScreen = true
                                        },
                                        onOpenAbout = {
                                            showAboutScreen = true
                                        },
                                    )
                                }
                            }
                        }

                        // Sibling 2: Floating Liquid Glass navigation bar sampled strictly from Sibling 1
                        SplyraLiquidBottomBar(
                            tabs = tabs,
                            selectedIndex = pagerState.targetPage.coerceIn(0, tabs.lastIndex),
                            onSelectIndex = { targetIdx ->
                                if (targetIdx in tabs.indices) {
                                    scope.launch {
                                        pagerState.animateScrollToPage(
                                            page = targetIdx,
                                            animationSpec = spring(dampingRatio = 1f, stiffness = 380f),
                                        )
                                    }
                                }
                            },
                            backdrop = bottomBarBackdrop,
                            modifier = Modifier
                                .align(Alignment.BottomCenter)
                                .navigationBarsPadding()
                                .padding(horizontal = 20.dp, vertical = 12.dp),
                        )
                    }
                },
                overlayContent = { route ->
                    when (route) {
                        is SplyraOverlayRoute.Editor -> ProjectEditorScreen(
                            projectId = route.projectId,
                            lsposedService = lsposedService,
                            onBack = {
                                editingProjectId = null
                                projectsRefreshTick++
                            },
                        )

                        is SplyraOverlayRoute.LogViewer -> LogViewerScreen(
                            target = route.target,
                            onBack = {
                                activeLogTarget = null
                            },
                            onLogDeleted = {
                                activeLogTarget = null
                                logsRefreshTick++
                            },
                        )

                        SplyraOverlayRoute.Plugins -> PluginsScreen(
                            onBack = {
                                showPluginsScreen = false
                                pluginsRefreshTick++
                            },
                        )

                        SplyraOverlayRoute.SymbolBarCustomizer -> SymbolBarCustomizerScreen(
                            onBack = {
                                showSymbolBarScreen = false
                            },
                        )

                        SplyraOverlayRoute.About -> AboutScreen(
                            nativeBanner = nativeBanner,
                            onBack = { showAboutScreen = false },
                        )
                    }
                },
            )

            SplyraToastHost(state = toastState)
        }
    }
}

@Composable
internal fun SplyraAdaptiveTopBar(
    title: String,
    subtitle: String,
    scrollBehavior: ScrollBehavior,
    isContentScrolled: Boolean,
    backdrop: LayerBackdrop?,
    kyantBackdrop: Backdrop? = null,
    actionIcon: ImageVector? = null,
    actionContentDescription: String? = null,
    onActionClick: (() -> Unit)? = null,
    navigationIcon: @Composable () -> Unit = {},
    actions: (@Composable RowScope.() -> Unit)? = null,
) {
    val useGlassBar = isRuntimeShaderSupported() && backdrop != null
    val resolvedActions: @Composable RowScope.() -> Unit = actions ?: {
        if (actionIcon != null && onActionClick != null) {
            SplyraTopBarActionButton(
                icon = actionIcon,
                contentDescription = actionContentDescription,
                backdrop = kyantBackdrop,
                onClick = onActionClick,
                modifier = Modifier.padding(end = 12.dp),
            )
        }
    }

    if (useGlassBar) {
        val surfaceColor = MiuixTheme.colorScheme.surface
        val bandBrush = remember(surfaceColor) { GlassTopAppBarDefaults.bandBrush(surfaceColor) }
        GlassTopAppBar(
            title = title,
            subtitle = subtitle,
            isContentScrolled = isContentScrolled,
            progressiveBlur = true,
            backdrop = backdrop,
            scrollBehavior = scrollBehavior,
            bandBrush = bandBrush,
            navigationIcon = navigationIcon,
            actions = resolvedActions,
        )
    } else {
        TopAppBar(
            title = title,
            subtitle = subtitle,
            scrollBehavior = scrollBehavior,
            navigationIcon = navigationIcon,
            actions = resolvedActions,
        )
    }
}

@Composable
internal fun SplyraTopBarActionButton(
    icon: ImageVector,
    contentDescription: String?,
    backdrop: Backdrop?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    hidden: Boolean = false,
    visibleAlpha: Float = 1f,
    pressSlideMenuState: GlassMenuState? = null,
    onPressOpenMenu: (() -> Unit)? = null,
) {
    val iconColor = MiuixTheme.colorScheme.onSurface
    LiquidIconButton(
        onClick = onClick,
        backdrop = backdrop,
        enabled = enabled,
        hidden = hidden,
        visibleAlpha = visibleAlpha,
        pressSlideMenuState = pressSlideMenuState,
        onPressOpenMenu = onPressOpenMenu,
        modifier = modifier,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = contentDescription,
            modifier = Modifier.size(20.dp),
            tint = iconColor,
        )
    }
}
