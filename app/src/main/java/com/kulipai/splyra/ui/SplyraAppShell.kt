package com.kulipai.splyra.ui

import android.app.Activity
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.kulipai.splyra.app.App
import com.kulipai.splyra.storage.MediaSafStorage
import com.kulipai.splyra.ui.components.SplyraLiquidBottomBar
import com.kulipai.splyra.ui.navigation.SplyraTab
import com.kulipai.splyra.ui.screen.editor.ProjectEditorScreen
import com.kulipai.splyra.ui.screen.home.HomeScreen
import com.kulipai.splyra.ui.screen.placeholder.LogsPlaceholderScreen
import com.kulipai.splyra.ui.screen.placeholder.SettingsPlaceholderScreen
import com.kulipai.splyra.ui.screen.projects.ProjectsScreen
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import io.github.libxposed.service.XposedService
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.IconButton
import top.yukonga.miuix.kmp.basic.ScrollBehavior
import top.yukonga.miuix.kmp.basic.TopAppBar
import top.yukonga.miuix.kmp.blur.LayerBackdrop
import top.yukonga.miuix.kmp.glass.GlassIconButton
import top.yukonga.miuix.kmp.glass.GlassTopAppBar
import top.yukonga.miuix.kmp.glass.GlassTopAppBarDefaults
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
fun SplyraAppShell(
    nativeBanner: String,
) {
    val context = LocalContext.current
    val tabs = SplyraTab.visibleTabs
    var selectedTabIndex by rememberSaveable { mutableIntStateOf(0) }
    val clampedIndex = selectedTabIndex.coerceIn(0, tabs.lastIndex)

    var lsposedService by remember { mutableStateOf(App.mService) }
    var mediaTreeUri by remember { mutableStateOf<Uri?>(MediaSafStorage.getAuthorizedTreeUri(context)) }
    var safMessage by remember { mutableStateOf<String?>(null) }
    var refreshTick by remember { mutableIntStateOf(0) }
    var projectsRefreshTick by remember { mutableIntStateOf(0) }
    var editingProjectId by rememberSaveable { mutableStateOf<String?>(null) }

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

    val mediaLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.StartActivityForResult(),
    ) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            val uri = result.data?.data
            if (uri != null && MediaSafStorage.saveGrantedTree(context, uri)) {
                mediaTreeUri = MediaSafStorage.getAuthorizedTreeUri(context)
                safMessage = "已保存 Android/media 持久化读写授权"
            } else {
                safMessage = "保存 SAF 持久化授权失败，请重试"
            }
        } else {
            safMessage = "已取消文件夹授权"
        }
    }

    val bottomBarBackdrop = rememberKyantLayerBackdrop()
    val navBarBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val bottomBarClearance = navBarBottom + 96.dp
    val surfaceColor = MiuixTheme.colorScheme.surface

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(surfaceColor),
    ) {
        val activeEditingId = editingProjectId
        if (activeEditingId != null) {
            ProjectEditorScreen(
                projectId = activeEditingId,
                lsposedService = lsposedService,
                onBack = {
                    editingProjectId = null
                    projectsRefreshTick++
                },
            )
        } else {
            // Sibling 1: Full-viewport opaque page surface recorded by bottomBarBackdrop
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .kyantLayerBackdrop(bottomBarBackdrop)
                    .background(surfaceColor),
            ) {
                when (tabs[clampedIndex]) {
                    SplyraTab.HOME -> HomeScreen(
                        lsposedService = lsposedService,
                        mediaTreeUri = mediaTreeUri,
                        safMessage = safMessage,
                        nativeBanner = nativeBanner,
                        refreshTick = refreshTick,
                        bottomBarClearance = bottomBarClearance,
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
                            safMessage = "已清除 SAF 授权"
                        },
                    )

                    SplyraTab.PROJECTS -> ProjectsScreen(
                        lsposedService = lsposedService,
                        bottomBarClearance = bottomBarClearance,
                        refreshTick = projectsRefreshTick,
                        onOpenProject = { project ->
                            editingProjectId = project.id
                        },
                    )

                    SplyraTab.REPO -> Unit

                    SplyraTab.LOGS -> LogsPlaceholderScreen(
                        bottomBarClearance = bottomBarClearance,
                    )

                    SplyraTab.SETTINGS -> SettingsPlaceholderScreen(
                        bottomBarClearance = bottomBarClearance,
                    )
                }
            }

            // Sibling 2: Floating Liquid Glass navigation bar sampled strictly from Sibling 1
            SplyraLiquidBottomBar(
                tabs = tabs,
                selectedIndex = clampedIndex,
                onSelectIndex = { selectedTabIndex = it },
                backdrop = bottomBarBackdrop,
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(horizontal = 20.dp, vertical = 12.dp),
            )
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
                useGlassBar = useGlassBar,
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
    useGlassBar: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val iconColor = MiuixTheme.colorScheme.onSurface
    if (useGlassBar) {
        GlassIconButton(
            onClick = onClick,
            modifier = modifier,
        ) {
            Icon(
                imageVector = icon,
                contentDescription = contentDescription,
                modifier = Modifier.size(22.dp),
                tint = iconColor,
            )
        }
    } else {
        IconButton(
            onClick = onClick,
            modifier = modifier,
        ) {
            Icon(
                imageVector = icon,
                contentDescription = contentDescription,
                modifier = Modifier.size(22.dp),
                tint = iconColor,
            )
        }
    }
}
