package com.kulipai.splyra.ui.editor

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.kulipai.splyra.R
import com.kulipai.splyra.ui.components.GlassMenuItem
import com.kulipai.splyra.ui.components.LocalSplyraToast
import com.kulipai.splyra.ui.components.SplyraEditorIcons
import com.kulipai.splyra.ui.components.SplyraFrostedSubpageScaffold
import com.kulipai.splyra.ui.components.SplyraGlassMenuHost
import com.kulipai.splyra.ui.components.SplyraSheet
import com.kulipai.splyra.ui.components.SplyraSheetCard
import com.kulipai.splyra.ui.components.SplyraSheetPickerRow
import com.kulipai.splyra.ui.components.liquid.LiquidButtonGroup
import com.kulipai.splyra.ui.components.liquid.LiquidIconButton
import com.kulipai.splyra.ui.components.rememberGlassMenuState
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.basic.TextButton
import top.yukonga.miuix.kmp.basic.TextField
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Check
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.icon.extended.Add
import top.yukonga.miuix.kmp.icon.extended.Delete
import top.yukonga.miuix.kmp.icon.extended.Download
import top.yukonga.miuix.kmp.icon.extended.Edit
import top.yukonga.miuix.kmp.icon.extended.More
import top.yukonga.miuix.kmp.icon.extended.Refresh
import top.yukonga.miuix.kmp.icon.extended.Settings
import top.yukonga.miuix.kmp.icon.extended.Share
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
fun SymbolBarCustomizerScreen(
    onBack: () -> Unit,
    enableBackHandler: Boolean = true,
) {
    val context = LocalContext.current
    val toast = LocalSplyraToast.current
    val colors = MiuixTheme.colorScheme
    val density = LocalDensity.current
    val rowHeightPx = with(density) { 64.dp.toPx() }

    LaunchedEffect(Unit) {
        SymbolBarRepository.init(context)
    }
    val config by SymbolBarRepository.state.collectAsState()
    var selectedGroupId by remember(config.activeGroupId) { mutableStateOf(config.activeGroupId) }
    val activeGroup = config.groups.firstOrNull { it.id == selectedGroupId } ?: config.groups.first()
    if (selectedGroupId != activeGroup.id) {
        selectedGroupId = activeGroup.id
    }

    var localItems by remember(activeGroup.id, activeGroup.items) { mutableStateOf(activeGroup.items) }
    var draggingItemId by remember { mutableStateOf<String?>(null) }
    var draggingOffsetY by remember { mutableFloatStateOf(0f) }

    var editingItem by remember { mutableStateOf<SymbolBarItem?>(null) }
    var showAddDialog by remember { mutableStateOf(false) }
    var showGroupManager by remember { mutableStateOf(false) }
    var showResetAllConfirm by remember { mutableStateOf(false) }
    var showImportDialog by remember { mutableStateOf(false) }

    val menuState = rememberGlassMenuState()
    val navBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val toolbarButtonFill = colors.onSurface.copy(alpha = 0.06f)
    var moreBounds by remember { mutableStateOf(Rect.Zero) }

    BackHandler(enabled = enableBackHandler) {
        when {
            menuState.visible -> menuState.dismiss()
            editingItem != null -> editingItem = null
            showAddDialog -> showAddDialog = false
            showGroupManager -> showGroupManager = false
            showResetAllConfirm -> showResetAllConfirm = false
            showImportDialog -> showImportDialog = false
            else -> onBack()
        }
    }

    fun persistGroupItems(groupId: String, updatedItems: List<SymbolBarItem>) {
        val nextGroups = config.groups.map { g ->
            if (g.id == groupId) g.copy(items = updatedItems) else g
        }
        SymbolBarRepository.save(context, config.copy(groups = nextGroups))
    }

    SplyraFrostedSubpageScaffold(
        title = stringResource(R.string.symbol_bar_title),
        onBack = onBack,
        backContentDescription = stringResource(R.string.about_back),
        actions = { kyantBackdrop ->
            LiquidButtonGroup(
                backdrop = kyantBackdrop,
                spacing = 4.dp,
                surfaceColor = toolbarButtonFill,
            ) {
                LiquidIconButton(
                    onClick = { showAddDialog = true },
                    backdrop = kyantBackdrop,
                    size = 38.dp,
                    showBorder = false,
                    surfaceColor = toolbarButtonFill,
                ) {
                    Icon(
                        imageVector = MiuixIcons.Add,
                        contentDescription = stringResource(R.string.symbol_bar_add_item),
                        tint = colors.onSurface,
                        modifier = Modifier.size(20.dp),
                    )
                }

                Box(
                    modifier = Modifier
                        .onGloballyPositioned { moreBounds = it.boundsInWindow() },
                ) {
                    val openMore: () -> Unit = {
                        menuState.open(
                            anchorBounds = moreBounds,
                            horizontalAlignment = Alignment.End,
                            anchorKey = "symbol_bar_more",
                            anchorIcon = MiuixIcons.More,
                            anchorIconTint = colors.onSurface,
                            items = listOf(
                                GlassMenuItem(
                                    id = "reset_group",
                                    label = context.getString(R.string.symbol_bar_reset_group),
                                    icon = MiuixIcons.Refresh,
                                    onClick = {
                                        SymbolBarRepository.resetGroup(context, activeGroup.id)
                                        toast.success(context.getString(R.string.symbol_bar_reset_group_done))
                                    },
                                ),
                                GlassMenuItem(
                                    id = "reset_all",
                                    label = context.getString(R.string.symbol_bar_reset_all),
                                    icon = MiuixIcons.Delete,
                                    destructive = true,
                                    onClick = { showResetAllConfirm = true },
                                ),
                                GlassMenuItem(
                                    id = "export_json",
                                    label = context.getString(R.string.symbol_bar_export_json),
                                    icon = MiuixIcons.Share,
                                    showDividerBefore = true,
                                    onClick = {
                                        val json = SymbolBarRepository.exportJson(context)
                                        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                                        cm?.setPrimaryClip(ClipData.newPlainText("splyra_symbol_bar", json))
                                        toast.success(context.getString(R.string.symbol_bar_export_copied))
                                    },
                                ),
                                GlassMenuItem(
                                    id = "import_json",
                                    label = context.getString(R.string.symbol_bar_import_json),
                                    icon = MiuixIcons.Download,
                                    onClick = { showImportDialog = true },
                                ),
                            ),
                        )
                    }
                    LiquidIconButton(
                        backdrop = kyantBackdrop,
                        size = 38.dp,
                        showBorder = false,
                        surfaceColor = toolbarButtonFill,
                        visibleAlpha = menuState.anchorAlphaFor("symbol_bar_more"),
                        pressSlideMenuState = menuState,
                        onPressOpenMenu = openMore,
                        onClick = openMore,
                    ) {
                        Icon(
                            imageVector = MiuixIcons.More,
                            contentDescription = stringResource(R.string.symbol_bar_more),
                            tint = colors.onSurface,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
            }
        },
        bottomBarContent = {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(40.dp)
                    .padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .horizontalScroll(rememberScrollState()),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    config.groups.forEach { group ->
                        val isActive = group.id == activeGroup.id
                        Column(
                            modifier = Modifier
                                .height(40.dp)
                                .clickable {
                                    selectedGroupId = group.id
                                    SymbolBarRepository.setActiveGroup(context, group.id)
                                }
                                .padding(horizontal = 14.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Spacer(modifier = Modifier.height(2.dp))
                            Text(
                                text = group.name,
                                fontSize = 14.sp,
                                fontWeight = if (isActive) FontWeight.SemiBold else FontWeight.Normal,
                                color = if (isActive) colors.primary else colors.onSurfaceVariantSummary,
                                maxLines = 1,
                            )
                            Box(
                                modifier = Modifier
                                    .width(if (isActive) 24.dp else 0.dp)
                                    .height(2.5.dp)
                                    .clip(CircleShape)
                                    .background(if (isActive) colors.primary else colors.surface.copy(alpha = 0f)),
                            )
                        }
                    }
                }
                Box(
                    modifier = Modifier
                        .size(36.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .clickable { showGroupManager = true },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = MiuixIcons.Regular.Settings,
                        contentDescription = stringResource(R.string.symbol_bar_manage_groups),
                        tint = colors.onSurfaceVariantSummary,
                        modifier = Modifier.size(19.dp),
                    )
                }
            }
        },
        overlayContent = { kyantBackdrop ->
            SplyraGlassMenuHost(
                state = menuState,
                backdrop = kyantBackdrop,
            )
        },
    ) { topBarPadding ->
        if (localItems.isEmpty()) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(top = topBarPadding, start = 32.dp, end = 32.dp, bottom = 32.dp),
                contentAlignment = Alignment.Center,
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    Text(
                        text = stringResource(R.string.symbol_bar_empty_group),
                        fontSize = 14.sp,
                        color = colors.onSurfaceVariantSummary,
                    )
                    TextButton(
                        text = stringResource(R.string.symbol_bar_add_item),
                        onClick = { showAddDialog = true },
                        colors = ButtonDefaults.textButtonColorsPrimary(),
                    )
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(top = topBarPadding + 4.dp, bottom = navBottom + 24.dp),
            ) {
                itemsIndexed(localItems, key = { _, item -> item.id }) { _, item ->
                    val isDragging = draggingItemId == item.id
                    val tapSummary = formatActionSummary(context, item.tapAction)
                    val longSummary = if (item.longPressAction.type != SymbolActionType.NONE) {
                        context.getString(
                            R.string.symbol_bar_long_press_suffix,
                            formatActionSummary(context, item.longPressAction),
                        )
                    } else {
                        ""
                    }

                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .zIndex(if (isDragging) 1f else 0f)
                            .graphicsLayer {
                                translationY = if (isDragging) draggingOffsetY else 0f
                                alpha = if (isDragging) 0.94f else 1f
                            }
                            .background(
                                if (isDragging) colors.surfaceContainerHighest else colors.surface,
                            ),
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(64.dp)
                                .clickable { editingItem = item }
                                .padding(start = 18.dp, end = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(3.dp),
                            ) {
                                Text(
                                    text = item.label,
                                    fontSize = 16.sp,
                                    fontFamily = FontFamily.Monospace,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.onSurface,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = tapSummary + longSummary,
                                    fontSize = 12.sp,
                                    color = colors.onSurfaceVariantSummary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }

                            Box(
                                modifier = Modifier
                                    .size(44.dp)
                                    .pointerInput(item.id, activeGroup.id, rowHeightPx) {
                                        detectDragGestures(
                                            onDragStart = {
                                                draggingItemId = item.id
                                                draggingOffsetY = 0f
                                            },
                                            onDragEnd = {
                                                if (draggingItemId == item.id) {
                                                    persistGroupItems(activeGroup.id, localItems)
                                                }
                                                draggingItemId = null
                                                draggingOffsetY = 0f
                                            },
                                            onDragCancel = {
                                                if (draggingItemId == item.id) {
                                                    persistGroupItems(activeGroup.id, localItems)
                                                }
                                                draggingItemId = null
                                                draggingOffsetY = 0f
                                            },
                                            onDrag = { change, dragAmount ->
                                                change.consume()
                                                draggingOffsetY += dragAmount.y
                                                val currentIdx = localItems.indexOfFirst { it.id == item.id }
                                                if (currentIdx < 0) return@detectDragGestures
                                                val swapThreshold = rowHeightPx * 0.52f
                                                if (draggingOffsetY > swapThreshold && currentIdx < localItems.lastIndex) {
                                                    val mutable = localItems.toMutableList()
                                                    val moved = mutable.removeAt(currentIdx)
                                                    mutable.add(currentIdx + 1, moved)
                                                    localItems = mutable
                                                    draggingOffsetY -= rowHeightPx
                                                } else if (draggingOffsetY < -swapThreshold && currentIdx > 0) {
                                                    val mutable = localItems.toMutableList()
                                                    val moved = mutable.removeAt(currentIdx)
                                                    mutable.add(currentIdx - 1, moved)
                                                    localItems = mutable
                                                    draggingOffsetY += rowHeightPx
                                                }
                                            },
                                        )
                                    },
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    imageVector = SplyraEditorIcons.DragHandle,
                                    contentDescription = stringResource(R.string.symbol_bar_drag_reorder),
                                    tint = if (isDragging) colors.primary else colors.onSurfaceVariantSummary.copy(alpha = 0.65f),
                                    modifier = Modifier.size(20.dp),
                                )
                            }
                        }
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 18.dp))
                    }
                }
            }
        }
    }

    SymbolItemEditSheet(
        show = showAddDialog,
        initialItem = null,
        onDismiss = { showAddDialog = false },
        onSave = { newItem ->
            val updated = localItems + newItem
            localItems = updated
            persistGroupItems(activeGroup.id, updated)
            showAddDialog = false
        },
    )

    SymbolItemEditSheet(
        show = editingItem != null,
        initialItem = editingItem,
        onDismiss = { editingItem = null },
        onSave = { updatedItem ->
            val current = editingItem ?: return@SymbolItemEditSheet
            val updated = localItems.map { if (it.id == current.id) updatedItem else it }
            localItems = updated
            persistGroupItems(activeGroup.id, updated)
            editingItem = null
        },
        onDelete = {
            val current = editingItem ?: return@SymbolItemEditSheet
            val updated = localItems.filterNot { it.id == current.id }
            localItems = updated
            persistGroupItems(activeGroup.id, updated)
            editingItem = null
        },
    )

    GroupManagerSheet(
        show = showGroupManager,
        groups = config.groups,
        activeGroupId = activeGroup.id,
        onDismiss = { showGroupManager = false },
        onSaveGroups = { newGroups, nextActiveId ->
            val safeActive = if (newGroups.any { it.id == nextActiveId }) nextActiveId else newGroups.first().id
            selectedGroupId = safeActive
            SymbolBarRepository.save(context, SymbolBarConfig(activeGroupId = safeActive, groups = newGroups))
            showGroupManager = false
        },
    )

    SplyraSheet(
        show = showResetAllConfirm,
        title = stringResource(R.string.symbol_bar_reset_all),
        summary = stringResource(R.string.symbol_bar_reset_all_confirm),
        confirmDestructive = true,
        onDismissRequest = { showResetAllConfirm = false },
        onConfirm = {
            SymbolBarRepository.resetAll(context)
            selectedGroupId = SymbolBarDefaults.DEFAULT_GROUP_ID
            showResetAllConfirm = false
            toast.success(context.getString(R.string.symbol_bar_reset_all_done))
        },
    ) {
        Spacer(modifier = Modifier.height(4.dp))
    }

    var importRawJson by remember(showImportDialog) { mutableStateOf("") }
    SplyraSheet(
        show = showImportDialog,
        title = stringResource(R.string.symbol_bar_import_json),
        summary = stringResource(R.string.symbol_bar_import_hint),
        onDismissRequest = { showImportDialog = false },
        confirmEnabled = importRawJson.isNotBlank(),
        onConfirm = {
            if (SymbolBarRepository.importJson(context, importRawJson)) {
                showImportDialog = false
                toast.success(context.getString(R.string.symbol_bar_import_ok))
            } else {
                toast.error(context.getString(R.string.symbol_bar_import_fail))
            }
        },
    ) {
        TextField(
            value = importRawJson,
            onValueChange = { importRawJson = it },
            label = stringResource(R.string.symbol_bar_import_label),
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 100.dp, max = 200.dp),
        )
    }
}

@Composable
private fun SymbolItemEditSheet(
    show: Boolean,
    initialItem: SymbolBarItem?,
    onDismiss: () -> Unit,
    onSave: (SymbolBarItem) -> Unit,
    onDelete: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    val colors = MiuixTheme.colorScheme
    val isEditing = initialItem != null

    var label by remember(show, initialItem) { mutableStateOf(initialItem?.label.orEmpty()) }
    var tapType by remember(show, initialItem) { mutableStateOf(initialItem?.tapAction?.type ?: SymbolActionType.INSERT_TEXT) }
    var tapText by remember(show, initialItem) { mutableStateOf(initialItem?.tapAction?.text.orEmpty()) }
    var tapOffset by remember(show, initialItem) {
        mutableStateOf(initialItem?.tapAction?.cursorOffset?.takeIf { it >= 0 }?.toString().orEmpty())
    }
    var longType by remember(show, initialItem) { mutableStateOf(initialItem?.longPressAction?.type ?: SymbolActionType.NONE) }
    var longText by remember(show, initialItem) { mutableStateOf(initialItem?.longPressAction?.text.orEmpty()) }
    var longOffset by remember(show, initialItem) {
        mutableStateOf(initialItem?.longPressAction?.cursorOffset?.takeIf { it >= 0 }?.toString().orEmpty())
    }

    val tapOptions = remember { SymbolActionType.entries.filter { it != SymbolActionType.NONE } }
    val longOptions = remember { SymbolActionType.entries.toList() }

    SplyraSheet(
        show = show,
        title = stringResource(if (isEditing) R.string.symbol_bar_edit_item else R.string.symbol_bar_add_item),
        allowExpand = true,
        onDismissRequest = onDismiss,
        onConfirm = {
            val finalLabel = label.trim().ifEmpty {
                when {
                    tapText.isNotBlank() -> tapText.trim().take(6)
                    else -> context.getString(tapType.labelRes).take(4)
                }
            }
            val tapAction = SymbolAction(
                type = tapType,
                text = if (tapType.requiresText) tapText else "",
                cursorOffset = if (tapType == SymbolActionType.INSERT_TEXT) tapOffset.toIntOrNull() ?: -1 else -1,
            )
            val longAction = SymbolAction(
                type = longType,
                text = if (longType.requiresText) longText else "",
                cursorOffset = if (longType == SymbolActionType.INSERT_TEXT) longOffset.toIntOrNull() ?: -1 else -1,
            )
            onSave(
                SymbolBarItem(
                    id = initialItem?.id ?: SymbolBarDefaults.newId("sym"),
                    label = finalLabel,
                    tapAction = tapAction,
                    longPressAction = longAction,
                ),
            )
        },
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            TextField(
                value = label,
                onValueChange = { label = it },
                label = stringResource(R.string.symbol_bar_field_title),
                modifier = Modifier.fillMaxWidth(),
            )

            SplyraSheetCard {
                SplyraSheetPickerRow(
                    title = stringResource(R.string.symbol_bar_tap_action),
                    options = tapOptions,
                    selected = tapType,
                    optionLabel = { context.getString(it.labelRes) },
                    onSelect = { tapType = it },
                )
                AnimatedVisibility(
                    visible = tapType.requiresText,
                    enter = expandVertically() + fadeIn(),
                    exit = shrinkVertically() + fadeOut(),
                ) {
                    Box(modifier = Modifier.padding(start = 12.dp, end = 12.dp, bottom = 12.dp)) {
                        ActionTextFields(
                            isPair = tapType == SymbolActionType.INSERT_PAIR,
                            text = tapText,
                            onTextChange = { tapText = it },
                            cursorOffset = tapOffset,
                            onCursorOffsetChange = { tapOffset = it.filter { ch -> ch.isDigit() } },
                        )
                    }
                }

                HorizontalDivider(modifier = Modifier.padding(horizontal = 14.dp))

                SplyraSheetPickerRow(
                    title = stringResource(R.string.symbol_bar_long_press_action),
                    options = longOptions,
                    selected = longType,
                    optionLabel = { context.getString(it.labelRes) },
                    onSelect = { longType = it },
                )
                AnimatedVisibility(
                    visible = longType.requiresText,
                    enter = expandVertically() + fadeIn(),
                    exit = shrinkVertically() + fadeOut(),
                ) {
                    Box(modifier = Modifier.padding(start = 12.dp, end = 12.dp, bottom = 12.dp)) {
                        ActionTextFields(
                            isPair = longType == SymbolActionType.INSERT_PAIR,
                            text = longText,
                            onTextChange = { longText = it },
                            cursorOffset = longOffset,
                            onCursorOffsetChange = { longOffset = it.filter { ch -> ch.isDigit() } },
                        )
                    }
                }
            }

            if (onDelete != null) {
                TextButton(
                    text = stringResource(R.string.projects_delete_confirm),
                    onClick = onDelete,
                    colors = ButtonDefaults.textButtonColors(
                        textColor = colors.error,
                    ),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun ActionTextFields(
    isPair: Boolean,
    text: String,
    onTextChange: (String) -> Unit,
    cursorOffset: String,
    onCursorOffsetChange: (String) -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        TextField(
            value = text,
            onValueChange = onTextChange,
            label = stringResource(
                if (isPair) R.string.symbol_bar_field_pair_text else R.string.symbol_bar_field_insert_text,
            ),
            modifier = Modifier.fillMaxWidth(),
        )
        if (!isPair) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SmallHelperChip(
                    label = "\\n",
                    onClick = { onTextChange(text + "\n") },
                )
                SmallHelperChip(
                    label = "Tab",
                    onClick = { onTextChange(text + "    ") },
                )
                Text(
                    text = stringResource(R.string.symbol_bar_cursor_offset_hint),
                    fontSize = 11.sp,
                    color = colors.onSurfaceVariantSummary,
                )
            }
            TextField(
                value = cursorOffset,
                onValueChange = onCursorOffsetChange,
                label = stringResource(R.string.symbol_bar_field_cursor_offset),
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

@Composable
private fun SmallHelperChip(
    label: String,
    onClick: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(colors.surfaceContainerHighest)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 5.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            fontSize = 12.sp,
            fontFamily = FontFamily.Monospace,
            color = colors.primary,
        )
    }
}

@Composable
private fun GroupManagerSheet(
    show: Boolean,
    groups: List<SymbolBarGroup>,
    activeGroupId: String,
    onDismiss: () -> Unit,
    onSaveGroups: (List<SymbolBarGroup>, String) -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    var editableGroups by remember(show, groups) { mutableStateOf(groups) }
    var newGroupName by remember(show) { mutableStateOf("") }
    var renamingGroupId by remember(show) { mutableStateOf<String?>(null) }
    var renameDraft by remember(show) { mutableStateOf("") }

    SplyraSheet(
        show = show,
        title = stringResource(R.string.symbol_bar_manage_groups),
        allowExpand = true,
        onDismissRequest = onDismiss,
        onConfirm = {
            val nextActive = if (editableGroups.any { it.id == activeGroupId }) activeGroupId else editableGroups.first().id
            onSaveGroups(editableGroups, nextActive)
        },
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SplyraSheetCard(
                modifier = Modifier
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
            ) {
                editableGroups.forEachIndexed { idx, group ->
                    val isRenaming = renamingGroupId == group.id
                    if (isRenaming) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            TextField(
                                value = renameDraft,
                                onValueChange = { renameDraft = it },
                                label = stringResource(R.string.symbol_bar_group_name_label),
                                singleLine = true,
                                modifier = Modifier.weight(1f),
                            )
                            Box(
                                modifier = Modifier
                                    .size(34.dp)
                                    .clip(CircleShape)
                                    .background(colors.onSurface.copy(alpha = 0.08f))
                                    .clickable { renamingGroupId = null },
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    imageVector = MiuixIcons.Basic.Close,
                                    contentDescription = stringResource(R.string.action_cancel),
                                    tint = colors.onSurfaceVariantSummary,
                                    modifier = Modifier.size(16.dp),
                                )
                            }
                            Box(
                                modifier = Modifier
                                    .size(34.dp)
                                    .clip(CircleShape)
                                    .background(colors.primary)
                                    .clickable {
                                        val trimmed = renameDraft.trim()
                                        if (trimmed.isNotEmpty()) {
                                            editableGroups = editableGroups.map {
                                                if (it.id == group.id) it.copy(name = trimmed) else it
                                            }
                                        }
                                        renamingGroupId = null
                                    },
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    imageVector = MiuixIcons.Basic.Check,
                                    contentDescription = stringResource(R.string.symbol_bar_confirm),
                                    tint = colors.onPrimary,
                                    modifier = Modifier.size(16.dp),
                                )
                            }
                        }
                    } else {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(start = 14.dp, end = 6.dp, top = 8.dp, bottom = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = group.name,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = colors.onSurface,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = stringResource(R.string.symbol_bar_group_item_count, group.items.size),
                                    fontSize = 11.sp,
                                    color = colors.onSurfaceVariantSummary,
                                )
                            }
                            if (idx > 0) {
                                Box(
                                    modifier = Modifier
                                        .size(32.dp)
                                        .clip(RoundedCornerShape(6.dp))
                                        .clickable {
                                            val m = editableGroups.toMutableList()
                                            val g = m.removeAt(idx)
                                            m.add(idx - 1, g)
                                            editableGroups = m
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        imageVector = SplyraEditorIcons.ExpandLess,
                                        contentDescription = null,
                                        tint = colors.onSurfaceVariantSummary,
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                            }
                            if (idx < editableGroups.lastIndex) {
                                Box(
                                    modifier = Modifier
                                        .size(32.dp)
                                        .clip(RoundedCornerShape(6.dp))
                                        .clickable {
                                            val m = editableGroups.toMutableList()
                                            val g = m.removeAt(idx)
                                            m.add(idx + 1, g)
                                            editableGroups = m
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        imageVector = SplyraEditorIcons.ExpandMore,
                                        contentDescription = null,
                                        tint = colors.onSurfaceVariantSummary,
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                            }
                            Box(
                                modifier = Modifier
                                    .size(32.dp)
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable {
                                        renamingGroupId = group.id
                                        renameDraft = group.name
                                    },
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    imageVector = MiuixIcons.Edit,
                                    contentDescription = stringResource(R.string.symbol_bar_rename_group),
                                    tint = colors.onSurfaceVariantSummary,
                                    modifier = Modifier.size(16.dp),
                                )
                            }
                            if (editableGroups.size > 1) {
                                Box(
                                    modifier = Modifier
                                        .size(32.dp)
                                        .clip(RoundedCornerShape(6.dp))
                                        .clickable {
                                            editableGroups = editableGroups.filterNot { it.id == group.id }
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        imageVector = MiuixIcons.Delete,
                                        contentDescription = stringResource(R.string.projects_delete_confirm),
                                        tint = colors.error,
                                        modifier = Modifier.size(16.dp),
                                    )
                                }
                            }
                        }
                    }
                    if (idx < editableGroups.lastIndex) {
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 14.dp))
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextField(
                    value = newGroupName,
                    onValueChange = { newGroupName = it },
                    label = stringResource(R.string.symbol_bar_new_group_hint),
                    singleLine = true,
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    text = stringResource(R.string.symbol_bar_add_group),
                    onClick = {
                        val name = newGroupName.trim()
                        if (name.isNotEmpty()) {
                            editableGroups = editableGroups + SymbolBarGroup(
                                id = SymbolBarDefaults.newId("grp"),
                                name = name,
                                items = emptyList(),
                            )
                            newGroupName = ""
                        }
                    },
                    colors = ButtonDefaults.textButtonColorsPrimary(),
                )
            }
        }
    }
}

private fun formatActionSummary(context: Context, action: SymbolAction): String {
    val base = context.getString(action.type.labelRes)
    return if (action.type.requiresText && action.text.isNotEmpty()) {
        val preview = action.text
            .replace("\n", "\\n")
            .replace("\t", "\\t")
        "$base: $preview"
    } else {
        base
    }
}
