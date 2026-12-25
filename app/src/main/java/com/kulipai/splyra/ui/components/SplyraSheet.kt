// Bottom sheet choreography, geometry & immersive window adapted from mochi-compose
// (Copyright 2026, mochi-compose contributors, Apache-2.0)

package com.kulipai.splyra.ui.components

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.graphics.Color as AndroidColor
import android.os.Build
import android.view.View
import android.view.Window
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.compose.ui.zIndex
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.kulipai.splyra.R
import com.kulipai.splyra.ui.components.motion.SplyraMotionTokens
import com.kulipai.splyra.ui.components.motion.rubberBand
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import kotlinx.coroutines.launch
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Check
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme

private val LocalSplyraSheetGlassMenu = compositionLocalOf<GlassMenuState?> { null }

private tailrec fun Context.findSheetActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findSheetActivity()
    else -> null
}

private fun View.findSheetWindow(): Window? {
    var p = parent
    while (p != null) {
        if (p is DialogWindowProvider) return p.window
        p = p.parent
    }
    return (this as? DialogWindowProvider)?.window ?: context.findSheetActivity()?.window
}

@Suppress("DEPRECATION")
@Composable
private fun ConfigureImmersiveSheetWindow(hideNavBar: Boolean) {
    val view = LocalView.current
    DisposableEffect(view) {
        val window = view.findSheetWindow()
        if (window == null) {
            onDispose {}
        } else {
            val prevNavColor = window.navigationBarColor
            val prevStatusColor = window.statusBarColor
            val prevDividerColor = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) window.navigationBarDividerColor else null
            val prevContrastEnforced = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) window.isNavigationBarContrastEnforced else null
            val prevDimAmount = window.attributes.dimAmount

            WindowCompat.setDecorFitsSystemWindows(window, false)
            window.navigationBarColor = AndroidColor.TRANSPARENT
            window.statusBarColor = AndroidColor.TRANSPARENT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                window.navigationBarDividerColor = AndroidColor.TRANSPARENT
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                window.isNavigationBarContrastEnforced = false
            }
            window.setDimAmount(0f)

            onDispose {
                window.navigationBarColor = prevNavColor
                window.statusBarColor = prevStatusColor
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && prevDividerColor != null) {
                    window.navigationBarDividerColor = prevDividerColor
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && prevContrastEnforced != null) {
                    window.isNavigationBarContrastEnforced = prevContrastEnforced
                }
                window.setDimAmount(prevDimAmount)
            }
        }
    }

    LaunchedEffect(view, hideNavBar) {
        val window = view.findSheetWindow() ?: return@LaunchedEffect
        val ctl = WindowCompat.getInsetsController(window, view)
        ctl.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (hideNavBar) {
            ctl.hide(WindowInsetsCompat.Type.navigationBars())
        } else {
            ctl.show(WindowInsetsCompat.Type.navigationBars())
        }
    }

    DisposableEffect(view) {
        val window = view.findSheetWindow()
        val prevBehavior = window?.let { WindowCompat.getInsetsController(it, view).systemBarsBehavior }
        onDispose {
            if (window != null) {
                val ctl = WindowCompat.getInsetsController(window, view)
                ctl.show(WindowInsetsCompat.Type.navigationBars())
                if (prevBehavior != null) {
                    ctl.systemBarsBehavior = prevBehavior
                }
            }
        }
    }
}

@Composable
fun SplyraSheet(
    show: Boolean,
    title: String,
    onDismissRequest: () -> Unit,
    summary: String? = null,
    onConfirm: (() -> Unit)? = null,
    confirmEnabled: Boolean = true,
    confirmDestructive: Boolean = false,
    confirmIcon: ImageVector = MiuixIcons.Basic.Check,
    dismissOnTouchOutside: Boolean = true,
    allowExpand: Boolean = false,
    initialExpanded: Boolean = false,
    content: @Composable ColumnScope.() -> Unit,
) {
    var rendered by remember { mutableStateOf(show) }
    val compactProgress = remember { Animatable(0f) }
    val compactDragOffsetPx = remember { mutableFloatStateOf(0f) }
    val expandableTop = remember { Animatable(-1f) }
    var isDragging by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    val currentOnDismiss by rememberUpdatedState(onDismissRequest)
    val currentOnConfirm by rememberUpdatedState(onConfirm)
    var actionLocked by remember(show) { mutableStateOf(false) }
    val sheetGlassMenuState = rememberGlassMenuState()
    val sheetKyantBackdrop = if (isRuntimeShaderSupported()) rememberKyantLayerBackdrop() else null

    LaunchedEffect(show) {
        if (show) {
            rendered = true
            actionLocked = false
            compactDragOffsetPx.floatValue = 0f
            isDragging = false
            if (!allowExpand) {
                compactProgress.animateTo(1f, SplyraMotionTokens.Present)
            }
        } else if (rendered) {
            sheetGlassMenuState.dismiss()
            isDragging = false
            if (!allowExpand) {
                compactProgress.animateTo(0f, SplyraMotionTokens.Settle)
                compactDragOffsetPx.floatValue = 0f
                rendered = false
            }
        }
    }

    if (!rendered) return

    val colors = MiuixTheme.colorScheme
    val isDark = LocalSplyraDarkTheme.current
    val dismissThresholdPx = with(density) { 88.dp.toPx() }
    val maxRubberPx = with(density) { 42.dp.toPx() }
    val slideDistancePx = with(density) { 420.dp.toPx() }
    val floatingInsetPx = with(density) { 8.dp.toPx() }
    val expandedTopGapPx = with(density) { 12.dp.toPx() }
    val minMediumGapPx = with(density) { 80.dp.toPx() }
    val minSheetHeightPx = with(density) { 180.dp.toPx() }
    val hiddenExtraPx = with(density) { 24.dp.toPx() }
    val closeBtnBg = colors.onSurface.copy(alpha = if (isDark) 0.11f else 0.07f)

    val mediumSurface = remember(colors, isDark) {
        if (isDark) {
            lerp(colors.surfaceContainer, colors.surfaceContainerHighest, 0.25f).copy(alpha = 0.88f)
        } else {
            colors.surfaceContainer.copy(alpha = 0.92f)
        }
    }
    val largeSurface = remember(colors, isDark) {
        if (isDark) {
            lerp(colors.surface, colors.surfaceContainer, 0.42f).copy(alpha = 1f)
        } else {
            colors.surface.copy(alpha = 1f)
        }
    }

    fun safeDismiss() {
        if (actionLocked) return
        actionLocked = true
        sheetGlassMenuState.dismiss()
        currentOnDismiss()
    }

    Dialog(
        onDismissRequest = {
            if (sheetGlassMenuState.visible) {
                sheetGlassMenuState.dismiss()
            } else if (dismissOnTouchOutside) {
                safeDismiss()
            }
        },
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        BoxWithConstraints(modifier = Modifier.fillMaxSize()) {
            val windowWidthPx = constraints.maxWidth.toFloat().coerceAtLeast(1f)
            val windowHeightPx = constraints.maxHeight.toFloat().coerceAtLeast(1f)
            val statusTopPx = WindowInsets.statusBars.getTop(density).toFloat()
            val navBottomPx = WindowInsets.navigationBars.getBottom(density).toFloat()
            val imeBottomPx = WindowInsets.ime.getBottom(density).toFloat()

            val largeTopPx = statusTopPx + expandedTopGapPx
            val mediumTopPx = (windowHeightPx * 0.44f).coerceAtLeast(largeTopPx + minMediumGapPx)
            val hiddenTopPx = windowHeightPx + hiddenExtraPx

            if (allowExpand) {
                LaunchedEffect(show, mediumTopPx, largeTopPx, hiddenTopPx) {
                    if (show) {
                        if (expandableTop.value < 0f) {
                            expandableTop.snapTo(hiddenTopPx)
                        }
                        val target = if (initialExpanded) largeTopPx else mediumTopPx
                        expandableTop.animateTo(target, SplyraMotionTokens.Present)
                    } else if (rendered) {
                        if (expandableTop.value >= 0f) {
                            expandableTop.animateTo(hiddenTopPx, SplyraMotionTokens.Settle)
                        }
                        expandableTop.snapTo(-1f)
                        rendered = false
                    }
                }
            }

            val currentTopPx = if (allowExpand) {
                if (expandableTop.value < 0f) hiddenTopPx else expandableTop.value
            } else {
                0f
            }

            val largeness = if (allowExpand) {
                ((mediumTopPx - currentTopPx) / (mediumTopPx - largeTopPx).coerceAtLeast(1f)).coerceIn(0f, 1f)
            } else {
                0f
            }
            val visibleProgress = if (allowExpand) {
                ((hiddenTopPx - currentTopPx) / (hiddenTopPx - mediumTopPx).coerceAtLeast(1f)).coerceIn(0f, 1f)
            } else {
                compactProgress.value.coerceIn(0f, 1f)
            }

            val shouldHideNavBar = show && !isDragging && largeness < 0.98f
            ConfigureImmersiveSheetWindow(hideNavBar = shouldHideNavBar)

            val surfaceTransition = (largeness * 1.85f).coerceIn(0f, 1f)
            val resolvedSurface = lerp(mediumSurface, largeSurface, surfaceTransition)
            val borderAlpha = (if (isDark) 0.14f else 0.08f) * (1f - surfaceTransition)
            val sheetBorder = (if (isDark) Color.White else Color.Black).copy(alpha = borderAlpha)
            val scrimAlpha = (0.36f + (0.56f - 0.36f) * largeness) * visibleProgress

            val sideInset = (8f * (1f - largeness)).dp
            val bottomInsetPx = floatingInsetPx * (1f - largeness)
            val topRadius = 30.dp
            val bottomRadius = (30f * (1f - largeness)).dp
            val shape = RoundedCornerShape(
                topStart = topRadius,
                topEnd = topRadius,
                bottomStart = bottomRadius,
                bottomEnd = bottomRadius,
            )

            val toggleExpand: () -> Unit = {
                if (allowExpand) {
                    val target = if (largeness > 0.5f) mediumTopPx else largeTopPx
                    scope.launch {
                        expandableTop.animateTo(target, SplyraMotionTokens.Present)
                    }
                }
            }

            val headerDragModifier = if (allowExpand) {
                Modifier.pointerInput(largeTopPx, mediumTopPx, hiddenTopPx, dismissOnTouchOutside) {
                    var tracker = VelocityTracker()
                    detectVerticalDragGestures(
                        onDragStart = {
                            isDragging = true
                            tracker = VelocityTracker()
                        },
                        onDragCancel = {
                            isDragging = false
                            val snapTarget = if (expandableTop.value < (largeTopPx + mediumTopPx) * 0.5f) {
                                largeTopPx
                            } else {
                                mediumTopPx
                            }
                            scope.launch {
                                expandableTop.animateTo(snapTarget, SplyraMotionTokens.Settle)
                            }
                        },
                        onDragEnd = {
                            isDragging = false
                            val vy = tracker.calculateVelocity().y
                            val cur = expandableTop.value.coerceAtLeast(largeTopPx)
                            val projected = cur + vy * 0.12f
                            when {
                                projected < (largeTopPx + mediumTopPx) * 0.5f -> {
                                    scope.launch {
                                        expandableTop.animateTo(largeTopPx, SplyraMotionTokens.Present)
                                    }
                                }
                                dismissOnTouchOutside && projected > mediumTopPx + dismissThresholdPx -> {
                                    safeDismiss()
                                }
                                else -> {
                                    scope.launch {
                                        expandableTop.animateTo(mediumTopPx, SplyraMotionTokens.Settle)
                                    }
                                }
                            }
                        },
                        onVerticalDrag = { change, dragAmount ->
                            change.consume()
                            tracker.addPosition(change.uptimeMillis, change.position)
                            val rawNext = (if (expandableTop.value < 0f) mediumTopPx else expandableTop.value) + dragAmount
                            val clamped = when {
                                rawNext < largeTopPx -> largeTopPx + rubberBand(rawNext - largeTopPx, 240f, maxRubberPx)
                                else -> rawNext.coerceAtMost(hiddenTopPx)
                            }
                            scope.launch {
                                expandableTop.snapTo(clamped)
                            }
                        },
                    )
                }
            } else {
                Modifier.pointerInput(dismissOnTouchOutside) {
                    detectVerticalDragGestures(
                        onDragStart = {
                            isDragging = true
                            compactDragOffsetPx.floatValue = 0f
                        },
                        onDragCancel = {
                            isDragging = false
                            compactDragOffsetPx.floatValue = 0f
                        },
                        onDragEnd = {
                            isDragging = false
                            val dragged = compactDragOffsetPx.floatValue
                            compactDragOffsetPx.floatValue = 0f
                            if (dismissOnTouchOutside && dragged > dismissThresholdPx) {
                                safeDismiss()
                            } else {
                                scope.launch {
                                    compactProgress.animateTo(1f, SplyraMotionTokens.Settle)
                                }
                            }
                        },
                        onVerticalDrag = { change, dragAmount ->
                            change.consume()
                            val next = compactDragOffsetPx.floatValue + dragAmount
                            compactDragOffsetPx.floatValue = if (next < 0f) {
                                rubberBand(next, 240f, maxRubberPx)
                            } else {
                                next
                            }
                        },
                    )
                }
            }

            // Recorded layer: dim scrim + sheet card so SplyraGlassMenuHost refracts the real sheet surface
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .let { base ->
                        if (sheetKyantBackdrop != null) base.kyantLayerBackdrop(sheetKyantBackdrop) else base
                    }
                    .background(Color.Black.copy(alpha = scrimAlpha))
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        enabled = dismissOnTouchOutside,
                        onClick = { safeDismiss() },
                    ),
                contentAlignment = Alignment.BottomCenter,
            ) {
                val sheetBoxModifier = if (allowExpand) {
                    val effectiveTopForHeight = if (currentTopPx <= mediumTopPx) {
                        (currentTopPx - imeBottomPx * (1f - largeness)).coerceAtLeast(largeTopPx)
                    } else {
                        (mediumTopPx - imeBottomPx).coerceAtLeast(largeTopPx)
                    }
                    val sheetHeightPx = (windowHeightPx - effectiveTopForHeight - bottomInsetPx - imeBottomPx)
                        .coerceAtLeast(minSheetHeightPx)
                    val translateYPx = if (currentTopPx > mediumTopPx) {
                        currentTopPx - mediumTopPx
                    } else {
                        0f
                    }
                    Modifier
                        .fillMaxWidth()
                        .padding(
                            start = sideInset,
                            end = sideInset,
                            bottom = with(density) { (bottomInsetPx + imeBottomPx).toDp() },
                        )
                        .height(with(density) { sheetHeightPx.toDp() })
                        .graphicsLayer {
                            translationY = translateYPx
                        }
                } else {
                    val p = compactProgress.value.coerceIn(0f, 1f)
                    Modifier
                        .fillMaxWidth()
                        .imePadding()
                        .padding(start = 8.dp, end = 8.dp, bottom = 8.dp)
                        .graphicsLayer {
                            translationY = (1f - p) * slideDistancePx + compactDragOffsetPx.floatValue
                        }
                }

                Column(
                    modifier = sheetBoxModifier
                        .clip(shape)
                        .background(resolvedSurface)
                        .then(
                            if (borderAlpha > 0.005f) {
                                Modifier.border(0.75.dp, sheetBorder, shape)
                            } else {
                                Modifier
                            },
                        )
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null,
                            onClick = {},
                        ),
                ) {
                    // Drag region: grabber + Mochi header
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .then(headerDragModifier),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .then(
                                    if (allowExpand) {
                                        Modifier.clickable(
                                            interactionSource = remember { MutableInteractionSource() },
                                            indication = null,
                                            onClick = toggleExpand,
                                        )
                                    } else {
                                        Modifier
                                    },
                                )
                                .padding(top = 8.dp, bottom = 10.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Box(
                                modifier = Modifier
                                    .width(36.dp)
                                    .height(4.dp)
                                    .clip(CircleShape)
                                    .background(colors.onSurfaceVariantSummary.copy(alpha = 0.35f)),
                            )
                        }

                        // Mochi Header: circular ✕ | centered title | circular ✓
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .background(closeBtnBg)
                                    .clickable(onClick = { safeDismiss() }),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    imageVector = MiuixIcons.Basic.Close,
                                    contentDescription = stringResource(R.string.action_cancel),
                                    tint = colors.onSurface,
                                    modifier = Modifier.size(18.dp),
                                )
                            }

                            Text(
                                text = title,
                                fontSize = 16.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.onSurface,
                                textAlign = TextAlign.Center,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier
                                    .weight(1f)
                                    .padding(horizontal = 10.dp),
                            )

                            if (currentOnConfirm != null) {
                                val confirmBg = if (confirmDestructive) colors.error else colors.primary
                                val confirmFg = if (confirmDestructive) colors.onError else colors.onPrimary
                                Box(
                                    modifier = Modifier
                                        .size(38.dp)
                                        .alpha(if (confirmEnabled) 1f else 0.4f)
                                        .clip(CircleShape)
                                        .background(confirmBg)
                                        .clickable(enabled = confirmEnabled) {
                                            currentOnConfirm?.invoke()
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        imageVector = confirmIcon,
                                        contentDescription = stringResource(R.string.symbol_bar_confirm),
                                        tint = confirmFg,
                                        modifier = Modifier.size(19.dp),
                                    )
                                }
                            } else {
                                Spacer(modifier = Modifier.size(38.dp))
                            }
                        }

                        if (!summary.isNullOrBlank()) {
                            Text(
                                text = summary,
                                fontSize = 13.sp,
                                lineHeight = 18.sp,
                                color = colors.onSurfaceVariantSummary,
                                textAlign = TextAlign.Center,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(start = 24.dp, end = 24.dp, top = 8.dp),
                            )
                        }
                    }

                    CompositionLocalProvider(LocalSplyraSheetGlassMenu provides sheetGlassMenuState) {
                        Column(
                            modifier = if (allowExpand) {
                                Modifier
                                    .fillMaxWidth()
                                    .weight(1f)
                                    .padding(
                                        start = 18.dp,
                                        end = 18.dp,
                                        top = 14.dp,
                                        bottom = 18.dp + with(density) { (navBottomPx * largeness).toDp() },
                                    )
                            } else {
                                Modifier
                                    .fillMaxWidth()
                                    .padding(start = 18.dp, end = 18.dp, top = 14.dp, bottom = 18.dp)
                            },
                            content = content,
                        )
                    }
                }
            }

            // Reuse existing liquid glass menu host inside this Dialog (smooth scrolling, mercury highlight, no nav-bar flicker)
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .zIndex(10f),
            ) {
                SplyraGlassMenuHost(
                    state = sheetGlassMenuState,
                    backdrop = sheetKyantBackdrop,
                )
            }
        }
    }
}

@Composable
fun SplyraSheetCard(
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val isDark = LocalSplyraDarkTheme.current
    val fill = colors.surfaceContainerHighest.copy(alpha = if (isDark) 0.52f else 0.72f)
    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(fill),
        content = content,
    )
}

@Composable
fun <T> SplyraSheetPickerRow(
    title: String,
    options: List<T>,
    selected: T,
    optionLabel: (T) -> String,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
) {
    val sheetMenuState = LocalSplyraSheetGlassMenu.current
    var anchorBounds by remember { mutableStateOf(Rect.Zero) }
    val colors = MiuixTheme.colorScheme
    val isDark = LocalSplyraDarkTheme.current

    Row(
        modifier = modifier
            .fillMaxWidth()
            .clickable {
                sheetMenuState?.open(
                    anchorBounds = anchorBounds,
                    horizontalAlignment = Alignment.End,
                    items = options.mapIndexed { idx, option ->
                        GlassMenuItem(
                            id = "picker_$idx",
                            label = optionLabel(option),
                            selected = option == selected,
                            onClick = { onSelect(option) },
                        )
                    },
                )
            }
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = title,
            fontSize = 14.sp,
            color = colors.onSurface,
            modifier = Modifier.weight(1f),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(modifier = Modifier.width(8.dp))
        Row(
            modifier = Modifier
                .onGloballyPositioned { anchorBounds = it.boundsInWindow() }
                .clip(RoundedCornerShape(999.dp))
                .background(colors.onSurface.copy(alpha = if (isDark) 0.10f else 0.08f))
                .padding(start = 11.dp, end = 8.dp, top = 5.dp, bottom = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            Text(
                text = optionLabel(selected),
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
                color = colors.onSurfaceContainer,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Icon(
                imageVector = SplyraEditorIcons.ExpandMore,
                contentDescription = null,
                tint = colors.onSurfaceVariantSummary,
                modifier = Modifier.size(16.dp),
            )
        }
    }
}
