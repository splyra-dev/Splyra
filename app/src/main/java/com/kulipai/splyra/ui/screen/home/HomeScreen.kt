package com.kulipai.splyra.ui.screen.home

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.net.Uri
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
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
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.R
import com.kulipai.splyra.BuildConfig
import com.kulipai.splyra.ui.SplyraAdaptiveTopBar
import com.kulipai.splyra.ui.components.GlassMenuItem
import com.kulipai.splyra.ui.components.SplyraGlassMenuHost
import com.kulipai.splyra.ui.components.liquid.LiquidIconButton
import com.kulipai.splyra.ui.components.rememberGlassMenuState
import com.kulipai.splyra.ui.components.splyraCard3DTilt
import com.kulipai.splyra.ui.theme.LocalSplyraDynamicColorActive
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import com.kyant.shapes.Capsule
import io.github.libxposed.service.XposedService
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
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
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.icon.extended.Close2
import top.yukonga.miuix.kmp.icon.extended.Refresh
import top.yukonga.miuix.kmp.icon.extended.Settings
import top.yukonga.miuix.kmp.icon.extended.Unlock
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.utils.PressFeedbackType
import top.yukonga.miuix.kmp.utils.overScrollVertical
import top.yukonga.miuix.kmp.window.WindowDialog

private data class HomeServiceSnapshot(
    val bound: Boolean,
    val frameworkName: String,
    val frameworkVersion: String,
    val apiVersion: Int,
    val hasRemote: Boolean,
    val remoteFileCount: Int?,
    val scopeList: List<String>,
)

private enum class PendingRootReboot {
    SOFT_ZYGOTE,
    DEVICE,
}

@Composable
fun HomeScreen(
    lsposedService: XposedService?,
    mediaTreeUri: Uri?,
    safMessage: String?,
    nativeBanner: String,
    refreshTick: Int,
    bottomBarClearance: Dp,
    isPageActive: Boolean = true,
    onRefresh: () -> Unit,
    onAuthorizeMedia: () -> Unit,
    onClearMediaAuth: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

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
    var statusBanner by remember { mutableStateOf<String?>(null) }
    var pendingRootReboot by remember { mutableStateOf<PendingRootReboot?>(null) }
    var spinTrigger by remember { mutableIntStateOf(0) }
    val spinAnim = remember { Animatable(0f) }

    val menuState = rememberGlassMenuState()
    var actionAnchorBounds by remember { mutableStateOf(Rect.Zero) }

    LaunchedEffect(spinTrigger) {
        if (spinTrigger > 0) {
            val target = spinAnim.value + 360f
            spinAnim.animateTo(
                targetValue = target,
                animationSpec = spring(dampingRatio = 0.65f, stiffness = 260f),
            )
        }
    }

    LaunchedEffect(statusBanner) {
        if (!statusBanner.isNullOrBlank()) {
            delay(2800L)
            statusBanner = null
        }
    }

    BackHandler(enabled = isPageActive && menuState.visible) {
        menuState.dismiss()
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

    val isDynamicActive = LocalSplyraDynamicColorActive.current
    val nativeReady = !nativeBanner.startsWith("Unavailable", ignoreCase = true) &&
        !nativeBanner.contains("failed", ignoreCase = true)
    val primaryAbi = remember { Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a" }

    fun triggerStatusRefresh() {
        spinTrigger++
        onRefresh()
        statusBanner = if (snapshot.bound) {
            context.getString(
                R.string.home_status_refreshed_bound,
                snapshot.frameworkName,
                snapshot.scopeList.size,
            )
        } else if (mediaTreeUri != null) {
            context.getString(R.string.home_status_refreshed_saf)
        } else {
            context.getString(R.string.home_status_refreshed_waiting)
        }
    }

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
                    title = "Splyra",
                    subtitle = "LuaJIT Hook Workspace",
                    scrollBehavior = scrollBehavior,
                    isContentScrolled = isContentScrolled,
                    backdrop = topBarBackdrop,
                    actions = {
                        LiquidIconButton(
                            onClick = {
                                menuState.open(
                                    anchorBounds = actionAnchorBounds,
                                    horizontalAlignment = Alignment.End,
                                    items = listOf(
                                        GlassMenuItem(
                                            id = "refresh",
                                            label = context.getString(R.string.home_menu_refresh_label),
                                            summary = context.getString(R.string.home_menu_refresh_summary),
                                            icon = MiuixIcons.Refresh,
                                            onClick = { triggerStatusRefresh() },
                                        ),
                                        GlassMenuItem(
                                            id = "restart_app",
                                            label = context.getString(R.string.home_menu_restart_app_label),
                                            summary = context.getString(R.string.home_menu_restart_app_summary),
                                            icon = MiuixIcons.Settings,
                                            onClick = {
                                                statusBanner = context.getString(R.string.home_restarting)
                                                context.findActivity()?.recreate()
                                            },
                                        ),
                                        GlassMenuItem(
                                            id = "soft_reboot",
                                            label = context.getString(R.string.home_menu_soft_reboot_label),
                                            summary = context.getString(R.string.home_requires_root),
                                            icon = MiuixIcons.Unlock,
                                            showDividerBefore = true,
                                            onClick = { pendingRootReboot = PendingRootReboot.SOFT_ZYGOTE },
                                        ),
                                        GlassMenuItem(
                                            id = "reboot_device",
                                            label = context.getString(R.string.home_menu_reboot_label),
                                            summary = context.getString(R.string.home_requires_root),
                                            icon = MiuixIcons.Close2,
                                            destructive = true,
                                            onClick = { pendingRootReboot = PendingRootReboot.DEVICE },
                                        ),
                                    ),
                                )
                            },
                            backdrop = topBarKyantBackdrop,
                            modifier = Modifier
                                .padding(end = 12.dp)
                                .onGloballyPositioned { actionAnchorBounds = it.boundsInWindow() },
                        ) {
                            Icon(
                                imageVector = MiuixIcons.Refresh,
                                contentDescription = stringResource(R.string.home_power_menu_desc),
                                modifier = Modifier
                                    .size(20.dp)
                                    .graphicsLayer { rotationZ = spinAnim.value },
                                tint = MiuixTheme.colorScheme.onSurface,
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
                    item(key = "hero") {
                        HeroActivationCard(
                            snapshot = snapshot,
                            hasMediaAuth = mediaTreeUri != null,
                            onClick = { triggerStatusRefresh() },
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
                                title = stringResource(R.string.home_scope_enabled_title),
                                subtitle = if (snapshot.bound) {
                                    stringResource(
                                    if (snapshot.hasRemote) R.string.home_remote_file_available
                                    else R.string.home_remote_file_unavailable,
                                )
                                } else {
                                    stringResource(R.string.home_tap_to_view_status)
                                },
                                onClick = { scopeExpanded = !scopeExpanded },
                                modifier = Modifier.weight(1f),
                            )
                            MetricCard(
                                value = if (nativeReady) "LuaJIT" else stringResource(R.string.home_value_error),
                                title = "Zig + LuaJIT",
                                subtitle = stringResource(
                                if (nativeReady) R.string.home_engine_ready
                                else R.string.home_engine_failed,
                                primaryAbi,
                            ),
                                onClick = { triggerStatusRefresh() },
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
                        SmallTitle(text = stringResource(R.string.home_section_channels))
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
                        SmallTitle(text = stringResource(R.string.home_section_version_env))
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
                            contentDescription = stringResource(R.string.action_close),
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

    pendingRootReboot?.let { mode ->
        val isDevice = mode == PendingRootReboot.DEVICE
        val title = stringResource(
                if (isDevice) R.string.home_reboot_device_title else R.string.home_soft_reboot_title,
            )
        val summary = if (isDevice) {
            stringResource(R.string.home_reboot_device_body)
        } else {
            stringResource(R.string.home_soft_reboot_body)
        }
        WindowDialog(
            show = true,
            title = title,
            summary = summary,
            onDismissRequest = { pendingRootReboot = null },
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    text = stringResource(R.string.action_cancel),
                    onClick = { pendingRootReboot = null },
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    text = stringResource(if (isDevice) R.string.home_reboot_device_confirm else R.string.home_soft_reboot_confirm),
                    onClick = {
                        val cmd = if (isDevice) "reboot" else "setprop ctl.restart zygote"
                        pendingRootReboot = null
                        scope.launch {
                            val ok = withContext(Dispatchers.IO) { runRootCommand(cmd) }
                            statusBanner = if (ok) {
                                context.getString(R.string.home_reboot_sent)
                            } else {
                                context.getString(R.string.home_reboot_need_root)
                            }
                        }
                    },
                    colors = if (isDevice) {
                        ButtonDefaults.textButtonColors(
                            color = MiuixTheme.colorScheme.error,
                            textColor = MiuixTheme.colorScheme.onError,
                        )
                    } else {
                        ButtonDefaults.textButtonColorsPrimary()
                    },
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

private fun runRootCommand(command: String): Boolean {
    return runCatching {
        val process = ProcessBuilder("su", "-c", command)
            .redirectErrorStream(true)
            .start()
        val exitCode = process.waitFor()
        exitCode == 0
    }.getOrDefault(false)
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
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
            title = stringResource(R.string.home_badge_active)
            badge = "${snapshot.frameworkName} · API ${snapshot.apiVersion}"
            subtitle = buildString {
                if (snapshot.frameworkVersion.isNotBlank()) {
                    append(snapshot.frameworkVersion)
                    append(" · ")
                }
                append(stringResource(R.string.home_scope_count, snapshot.scopeList.size))
            }
        }

        hasMediaAuth -> {
            containerColor = colors.tertiaryContainer
            contentColor = colors.onTertiaryContainer
            statusIcon = MiuixIcons.Unlock
            title = stringResource(R.string.home_badge_saf_ready)
            badge = "SAF Tier 2"
            subtitle = stringResource(R.string.home_badge_saf_ready_subtitle)
        }

        else -> {
            containerColor = colors.errorContainer
            contentColor = colors.onErrorContainer
            statusIcon = MiuixIcons.Close2
            title = stringResource(R.string.home_badge_inactive)
            badge = stringResource(R.string.home_badge_pending)
            subtitle = stringResource(R.string.home_badge_inactive_subtitle)
        }
    }

    Card(
        modifier = modifier
            .fillMaxWidth()
            .splyraCard3DTilt(
                maxTiltDeg = 9.5f,
                pressScale = 0.972f,
                cornerRadius = 20.dp,
            ),
        cornerRadius = 20.dp,
        colors = CardDefaults.defaultColors(color = containerColor, contentColor = contentColor),
        pressFeedbackType = PressFeedbackType.None,
        insideMargin = PaddingValues(0.dp),
        onClick = onClick,
    ) {
        Box(modifier = Modifier.fillMaxWidth()) {
            // KernelSU-style decorative background watermark icon
            Icon(
                imageVector = statusIcon,
                contentDescription = null,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .offset(x = 18.dp, y = 22.dp)
                    .size(108.dp),
                tint = contentColor.copy(alpha = 0.14f),
            )

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 20.dp),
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
                    verticalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = title,
                            fontSize = 21.sp,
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
                        color = contentColor.copy(alpha = 0.88f),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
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
        modifier = modifier.splyraCard3DTilt(
            maxTiltDeg = 8f,
            pressScale = 0.975f,
            cornerRadius = 18.dp,
        ),
        cornerRadius = 18.dp,
        pressFeedbackType = PressFeedbackType.None,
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
    Card(
        modifier = modifier
            .fillMaxWidth()
            .splyraCard3DTilt(
                maxTiltDeg = 5.5f,
                pressScale = 0.985f,
                cornerRadius = 18.dp,
            ),
        cornerRadius = 18.dp,
    ) {
        if (!snapshot.bound) {
            BasicComponent(
                title = stringResource(R.string.home_unbound_title),
                summary = stringResource(R.string.home_unbound_summary),
            )
        } else if (snapshot.scopeList.isEmpty()) {
            BasicComponent(
                title = stringResource(R.string.home_scope_empty_title),
                summary = stringResource(R.string.home_scope_empty_summary),
            )
        } else {
            snapshot.scopeList.forEachIndexed { index, pkg ->
                BasicComponent(
                    title = pkg,
                    summary = stringResource(R.string.home_scope_joined, snapshot.frameworkName),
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
        modifier = modifier
            .fillMaxWidth()
            .splyraCard3DTilt(
                maxTiltDeg = 5.5f,
                pressScale = 0.985f,
                cornerRadius = 18.dp,
            ),
        cornerRadius = 18.dp,
    ) {
        BasicComponent(
            title = "Tier 1 · LibXposed RemoteFile",
            summary = when {
                !snapshot.bound -> stringResource(R.string.home_remote_unbound)
                snapshot.hasRemote -> stringResource(R.string.home_remote_supported, snapshot.remoteFileCount ?: 0)
                else -> stringResource(R.string.home_remote_unsupported)
            },
        )
        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
        BasicComponent(
            title = stringResource(R.string.home_tier2_title),
            summary = if (mediaTreeUri != null) {
                stringResource(R.string.home_tier2_granted, mediaTreeUri.toString())
            } else {
                stringResource(R.string.home_tier2_missing)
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
                            text = stringResource(
                                            if (mediaTreeUri == null) R.string.home_tier2_grant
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
        stringResource(R.string.home_no_xposed_service)
    }

    val infoRows = listOf(
        stringResource(R.string.home_info_splyra_version) to "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
        stringResource(R.string.home_info_framework) to frameworkDisplay,
        stringResource(R.string.home_info_native) to nativeBanner,
        stringResource(R.string.home_info_android) to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
        stringResource(R.string.home_info_model) to "${Build.MANUFACTURER} ${Build.MODEL}",
        stringResource(R.string.home_info_abi) to Build.SUPPORTED_ABIS.joinToString(", "),
        stringResource(R.string.home_info_color) to stringResource(
            if (isDynamicActive) R.string.home_info_color_dynamic else R.string.home_info_color_default,
        ),
    )

    Card(
        modifier = modifier
            .fillMaxWidth()
            .splyraCard3DTilt(
                maxTiltDeg = 5f,
                pressScale = 0.988f,
                cornerRadius = 18.dp,
            ),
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
