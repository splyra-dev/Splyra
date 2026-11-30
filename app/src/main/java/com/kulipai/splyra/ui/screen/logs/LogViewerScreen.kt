package com.kulipai.splyra.ui.screen.logs

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.graphics.Typeface
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import androidx.core.content.getSystemService
import com.kulipai.splyra.R
import com.kulipai.splyra.logs.LogContentResult
import com.kulipai.splyra.logs.LogLevel
import com.kulipai.splyra.logs.LogRepository
import com.kulipai.splyra.logs.ParsedLogLine
import com.kulipai.splyra.logs.SessionLogEntry
import com.kulipai.splyra.ui.components.GlassMenuItem
import com.kulipai.splyra.ui.components.SplyraGlassMenuHost
import com.kulipai.splyra.ui.components.liquid.LiquidIconButton
import com.kulipai.splyra.ui.components.rememberGlassMenuState
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import com.kyant.shapes.Capsule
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
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Check
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.icon.extended.Back
import top.yukonga.miuix.kmp.icon.extended.Delete
import top.yukonga.miuix.kmp.icon.extended.Edit
import top.yukonga.miuix.kmp.icon.extended.ExpandLess
import top.yukonga.miuix.kmp.icon.extended.ExpandMore
import top.yukonga.miuix.kmp.icon.extended.More
import top.yukonga.miuix.kmp.icon.extended.Refresh
import top.yukonga.miuix.kmp.icon.extended.Search
import top.yukonga.miuix.kmp.icon.extended.SelectAll
import top.yukonga.miuix.kmp.icon.extended.Share
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.window.WindowDialog
import java.io.File

sealed interface LogViewerTarget {
    data class SessionFile(val entry: SessionLogEntry) : LogViewerTarget
    data object AppLogcat : LogViewerTarget
}

@Composable
fun LogViewerScreen(
    target: LogViewerTarget,
    onBack: () -> Unit,
    onLogDeleted: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    val colors = MiuixTheme.colorScheme
    val isDark = LocalSplyraDarkTheme.current

    val monoFamily = remember {
        runCatching {
            val tf = Typeface.createFromAsset(context.assets, "fonts/JetBrainsMono-Regular.ttf")
            FontFamily(tf)
        }.getOrDefault(FontFamily.Monospace)
    }

    var loadMaxBytes by remember(target) { mutableIntStateOf(512 * 1024) }
    var reloadTick by remember { mutableIntStateOf(0) }
    var contentResult by remember {
        mutableStateOf(
            LogContentResult(
                lines = emptyList(),
                rawText = "",
                totalBytes = 0L,
                truncated = false,
            ),
        )
    }
    var isLoading by remember { mutableStateOf(true) }

    var selectedLevel by rememberSaveable { mutableStateOf<LogLevel?>(null) }
    var showSearchBar by rememberSaveable { mutableStateOf(false) }
    var searchQuery by rememberSaveable { mutableStateOf("") }
    var wordWrap by rememberSaveable { mutableStateOf(true) }

    var lineSelectionMode by rememberSaveable { mutableStateOf(false) }
    var selectedLineNumbers by rememberSaveable { mutableStateOf(emptySet<Int>()) }
    var includeTimestampOnCopy by rememberSaveable { mutableStateOf(false) }
    var freeSelectDialogText by remember { mutableStateOf<String?>(null) }

    var showDeleteConfirm by remember { mutableStateOf(false) }
    var statusBanner by remember { mutableStateOf<String?>(null) }

    val listState = rememberLazyListState()
    val menuState = rememberGlassMenuState()
    var moreAnchorBounds by remember { mutableStateOf(Rect.Zero) }
    val searchFocusRequester = remember { FocusRequester() }
    val keyboardController = LocalSoftwareKeyboardController.current
    val shaderSupported = isRuntimeShaderSupported()
    val menuBackdrop = if (shaderSupported) rememberKyantLayerBackdrop() else null

    LaunchedEffect(showSearchBar) {
        if (showSearchBar) {
            delay(80L)
            runCatching { searchFocusRequester.requestFocus() }
            keyboardController?.show()
        } else {
            keyboardController?.hide()
        }
    }

    LaunchedEffect(target, loadMaxBytes, reloadTick) {
        isLoading = true
        val loaded = withContext(Dispatchers.IO) {
            when (target) {
                is LogViewerTarget.SessionFile -> LogRepository.readLogContent(context, target.entry, loadMaxBytes)
                LogViewerTarget.AppLogcat -> LogRepository.readAppLogcat()
            }
        }
        contentResult = loaded
        isLoading = false
    }

    LaunchedEffect(statusBanner) {
        if (!statusBanner.isNullOrBlank()) {
            delay(2600L)
            statusBanner = null
        }
    }

    BackHandler {
        when {
            menuState.visible -> menuState.dismiss()
            lineSelectionMode -> {
                lineSelectionMode = false
                selectedLineNumbers = emptySet()
            }
            showSearchBar -> {
                showSearchBar = false
                searchQuery = ""
            }
            else -> onBack()
        }
    }

    val levelCounts = remember(contentResult.lines) {
        contentResult.lines.groupingBy { it.level }.eachCount()
    }

    val filteredLines = remember(contentResult.lines, selectedLevel, searchQuery) {
        val q = searchQuery.trim()
        contentResult.lines.filter { line ->
            val lvlOk = selectedLevel == null || line.level == selectedLevel
            val qOk = q.isEmpty() || line.raw.contains(q, ignoreCase = true)
            lvlOk && qOk
        }
    }

    val titleText = when (target) {
        is LogViewerTarget.SessionFile -> target.entry.packageName
        LogViewerTarget.AppLogcat -> "Splyra Logcat"
    }
    val subtitleText = when {
        lineSelectionMode -> context.getString(R.string.viewer_selected_lines, selectedLineNumbers.size)
        target is LogViewerTarget.SessionFile ->
            context.getString(R.string.viewer_file_summary, target.entry.fileName, LogRepository.formatSize(target.entry.sizeBytes), contentResult.lines.size)
        else -> context.getString(R.string.viewer_recent_lines, contentResult.lines.size)
    }

    fun formatLinesForCopy(lines: List<ParsedLogLine>, includeMeta: Boolean): String {
        return if (includeMeta) {
            lines.joinToString("\n") { it.raw }
        } else {
            lines.joinToString("\n") { it.message.ifEmpty { it.raw } }
        }
    }

    fun selectedOrderedLines(): List<ParsedLogLine> {
        return contentResult.lines.filter { it.lineNumber in selectedLineNumbers }
    }

    fun copyText(label: String, text: String, bannerMsg: String) {
        val cb = context.getSystemService<ClipboardManager>()
        cb?.setPrimaryClip(ClipData.newPlainText(label, text))
        statusBanner = bannerMsg
    }

    fun shareCurrentLog() {
        scope.launch {
            val uriRes = withContext(Dispatchers.IO) {
                runCatching {
                    when (target) {
                        is LogViewerTarget.SessionFile -> LogRepository.exportLogsToShareUri(context, listOf(target.entry))
                        LogViewerTarget.AppLogcat -> {
                            val exportDir = File(context.cacheDir, "exports").apply { mkdirs() }
                            val f = File(exportDir, "splyra_logcat.txt")
                            f.writeText(contentResult.rawText, Charsets.UTF_8)
                            FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", f)
                        }
                    }
                }
            }
            uriRes.onSuccess { uri ->
                val intent = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(Intent.createChooser(intent, context.getString(R.string.viewer_share_chooser)))
            }.onFailure { err ->
                statusBanner = context.getString(R.string.viewer_share_failed, err.message ?: err.javaClass.simpleName)
            }
        }
    }

    val navBarBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val toolbarButtonFill = colors.onSurface.copy(alpha = 0.06f)

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.surface),
    ) {
        Column(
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
            // Seamless immersive top header (extends surfaceContainer behind status bar)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.surfaceContainer)
                    .statusBarsPadding(),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 10.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    LiquidIconButton(
                        onClick = {
                            if (lineSelectionMode) {
                                lineSelectionMode = false
                                selectedLineNumbers = emptySet()
                            } else {
                                onBack()
                            }
                        },
                        backdrop = null,
                        size = 38.dp,
                        showBorder = false,
                        surfaceColor = toolbarButtonFill,
                    ) {
                        Icon(
                            imageVector = if (lineSelectionMode) MiuixIcons.Basic.Close else MiuixIcons.Back,
                            contentDescription = stringResource(if (lineSelectionMode) R.string.viewer_exit_line_select else R.string.viewer_back_to_list),
                            modifier = Modifier.size(19.dp),
                            tint = colors.onSurfaceContainer,
                        )
                    }

                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .padding(horizontal = 6.dp),
                    ) {
                        Text(
                            text = titleText,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.onSurfaceContainer,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = subtitleText,
                            fontSize = 11.sp,
                            color = colors.onSurfaceVariantSummary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }

                    LiquidIconButton(
                        onClick = { showSearchBar = !showSearchBar },
                        backdrop = null,
                        size = 38.dp,
                        showBorder = false,
                        surfaceColor = if (showSearchBar) colors.primary.copy(alpha = 0.16f) else toolbarButtonFill,
                    ) {
                        Icon(
                            imageVector = MiuixIcons.Search,
                            contentDescription = stringResource(R.string.viewer_search_lines),
                            modifier = Modifier.size(19.dp),
                            tint = if (showSearchBar) colors.primary else colors.onSurfaceContainer,
                        )
                    }

                    LiquidIconButton(
                        onClick = { reloadTick++ },
                        backdrop = null,
                        size = 38.dp,
                        showBorder = false,
                        surfaceColor = toolbarButtonFill,
                    ) {
                        Icon(
                            imageVector = MiuixIcons.Refresh,
                            contentDescription = stringResource(R.string.viewer_reload),
                            modifier = Modifier.size(19.dp),
                            tint = colors.onSurfaceContainer,
                        )
                    }

                    Box(modifier = Modifier.onGloballyPositioned { moreAnchorBounds = it.boundsInWindow() }) {
                        LiquidIconButton(
                            onClick = {
                                menuState.open(
                                    anchorBounds = moreAnchorBounds,
                                    horizontalAlignment = Alignment.End,
                                    items = buildList {
                                        add(
                                            GlassMenuItem(
                                                id = "multi_select",
                                                label = context.getString(if (lineSelectionMode) R.string.viewer_exit_copy_select else R.string.viewer_copy_select),
                                                icon = MiuixIcons.SelectAll,
                                                selected = lineSelectionMode,
                                                enabled = filteredLines.isNotEmpty(),
                                                onClick = {
                                                    if (lineSelectionMode) {
                                                        lineSelectionMode = false
                                                        selectedLineNumbers = emptySet()
                                                    } else {
                                                        lineSelectionMode = true
                                                    }
                                                },
                                            ),
                                        )
                                        add(
                                            GlassMenuItem(
                                                id = "word_wrap",
                                                label = context.getString(R.string.viewer_word_wrap),
                                                icon = MiuixIcons.Edit,
                                                selected = wordWrap,
                                                onClick = { wordWrap = !wordWrap },
                                            ),
                                        )
                                        add(
                                            GlassMenuItem(
                                                id = "scroll_top",
                                                label = context.getString(R.string.viewer_jump_top),
                                                icon = MiuixIcons.ExpandLess,
                                                enabled = filteredLines.isNotEmpty(),
                                                onClick = {
                                                    scope.launch { listState.animateScrollToItem(0) }
                                                },
                                            ),
                                        )
                                        add(
                                            GlassMenuItem(
                                                id = "scroll_bottom",
                                                label = context.getString(R.string.viewer_jump_bottom),
                                                icon = MiuixIcons.ExpandMore,
                                                enabled = filteredLines.isNotEmpty(),
                                                onClick = {
                                                    scope.launch {
                                                        listState.animateScrollToItem(
                                                            (filteredLines.lastIndex).coerceAtLeast(0),
                                                        )
                                                    }
                                                },
                                            ),
                                        )
                                        add(
                                            GlassMenuItem(
                                                id = "copy_body",
                                                label = context.getString(R.string.viewer_copy_body),
                                                summary = context.getString(R.string.viewer_line_count, filteredLines.size),
                                                icon = MiuixIcons.Edit,
                                                showDividerBefore = true,
                                                enabled = filteredLines.isNotEmpty(),
                                                onClick = {
                                                    copyText(
                                                        "splyra_log_body",
                                                        formatLinesForCopy(filteredLines, includeMeta = false),
                                                        context.getString(R.string.viewer_copied_body, filteredLines.size),
                                                    )
                                                },
                                            ),
                                        )
                                        add(
                                            GlassMenuItem(
                                                id = "copy_full",
                                                label = context.getString(R.string.viewer_copy_full),
                                                summary = context.getString(R.string.viewer_line_count, filteredLines.size),
                                                icon = MiuixIcons.Edit,
                                                enabled = filteredLines.isNotEmpty(),
                                                onClick = {
                                                    copyText(
                                                        "splyra_log_full",
                                                        formatLinesForCopy(filteredLines, includeMeta = true),
                                                        context.getString(R.string.viewer_copied_full, filteredLines.size),
                                                    )
                                                },
                                            ),
                                        )
                                        add(
                                            GlassMenuItem(
                                                id = "share",
                                                label = context.getString(R.string.viewer_share_file),
                                                icon = MiuixIcons.Share,
                                                onClick = { shareCurrentLog() },
                                            ),
                                        )
                                        if (target is LogViewerTarget.SessionFile) {
                                            add(
                                                GlassMenuItem(
                                                    id = "delete",
                                                    label = context.getString(R.string.viewer_delete_log),
                                                    icon = MiuixIcons.Delete,
                                                    destructive = true,
                                                    showDividerBefore = true,
                                                    onClick = { showDeleteConfirm = true },
                                                ),
                                            )
                                        }
                                    },
                                )
                            },
                            backdrop = null,
                            size = 38.dp,
                            showBorder = false,
                            surfaceColor = toolbarButtonFill,
                        ) {
                            Icon(
                                imageVector = MiuixIcons.More,
                                contentDescription = stringResource(R.string.viewer_more_options),
                                modifier = Modifier.size(19.dp),
                                tint = colors.onSurfaceContainer,
                            )
                        }
                    }
                }

                // Level filter chips
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    LevelFilterChip(
                        label = stringResource(R.string.logs_filter_all, contentResult.lines.size),
                        selected = selectedLevel == null,
                        tint = colors.primary,
                        onClick = { selectedLevel = null },
                    )
                    listOf(
                        Triple(LogLevel.ERROR, "E", levelColor(LogLevel.ERROR, isDark, colors.primary)),
                        Triple(LogLevel.WARN, "W", levelColor(LogLevel.WARN, isDark, colors.primary)),
                        Triple(LogLevel.INFO, "I", levelColor(LogLevel.INFO, isDark, colors.primary)),
                        Triple(LogLevel.DEBUG, "D", levelColor(LogLevel.DEBUG, isDark, colors.primary)),
                        Triple(LogLevel.VERBOSE, "V", levelColor(LogLevel.VERBOSE, isDark, colors.primary)),
                    ).forEach { (lvl, shortName, tint) ->
                        val count = levelCounts[lvl] ?: 0
                        LevelFilterChip(
                            label = "$shortName $count",
                            selected = selectedLevel == lvl,
                            tint = tint,
                            onClick = {
                                selectedLevel = if (selectedLevel == lvl) null else lvl
                            },
                        )
                    }
                }

                AnimatedVisibility(
                    visible = showSearchBar,
                    enter = expandVertically() + fadeIn(),
                    exit = shrinkVertically() + fadeOut(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = 12.dp, end = 12.dp, bottom = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        TextField(
                            value = searchQuery,
                            onValueChange = { searchQuery = it },
                            label = stringResource(R.string.viewer_search_matches, filteredLines.size),
                            singleLine = true,
                            modifier = Modifier
                                .weight(1f)
                                .focusRequester(searchFocusRequester),
                            trailingIcon = if (searchQuery.isNotEmpty()) {
                                {
                                    IconButton(onClick = { searchQuery = "" }) {
                                        Icon(
                                            imageVector = MiuixIcons.Basic.Close,
                                            contentDescription = stringResource(R.string.viewer_clear),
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

            if (contentResult.truncated) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(colors.tertiaryContainer.copy(alpha = 0.72f))
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        text = stringResource(R.string.viewer_large_file_hint),
                        fontSize = 12.sp,
                        color = colors.onTertiaryContainer,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = stringResource(R.string.viewer_load_full),
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.primary,
                        modifier = Modifier
                            .clip(Capsule())
                            .clickable { loadMaxBytes = 0 }
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                    )
                }
            }

            HorizontalDivider()

            BoxWithConstraints(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
            ) {
                val minRowWidth = (maxWidth - 24.dp).coerceAtLeast(220.dp)
                if (isLoading && contentResult.lines.isEmpty()) {
                    Box(
                        modifier = Modifier.fillMaxSize(),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = stringResource(R.string.viewer_parsing),
                            fontSize = 13.sp,
                            color = colors.onSurfaceVariantSummary,
                        )
                    }
                } else if (filteredLines.isEmpty()) {
                    Box(
                        modifier = Modifier.fillMaxSize(),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = stringResource(R.string.viewer_empty),
                            fontSize = 13.sp,
                            color = colors.onSurfaceVariantSummary,
                        )
                    }
                } else {
                    val horizontalScroll = rememberScrollState()
                    val selectionExtraPadding = if (lineSelectionMode) 128.dp else 12.dp
                    LazyColumn(
                        state = listState,
                        modifier = Modifier
                            .fillMaxSize()
                            .let { base -> if (!wordWrap) base.horizontalScroll(horizontalScroll) else base },
                        contentPadding = PaddingValues(
                            start = 12.dp,
                            top = 10.dp,
                            end = 12.dp,
                            bottom = navBarBottom + selectionExtraPadding,
                        ),
                        verticalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        items(filteredLines, key = { it.lineNumber }) { line ->
                            val isSelected = line.lineNumber in selectedLineNumbers
                            LogLineRow(
                                line = line,
                                wordWrap = wordWrap,
                                minRowWidth = minRowWidth,
                                monoFamily = monoFamily,
                                isDark = isDark,
                                selectionMode = lineSelectionMode,
                                isSelected = isSelected,
                                onClick = {
                                    if (lineSelectionMode) {
                                        selectedLineNumbers = if (isSelected) {
                                            selectedLineNumbers - line.lineNumber
                                        } else {
                                            selectedLineNumbers + line.lineNumber
                                        }
                                        if (selectedLineNumbers.isEmpty()) {
                                            lineSelectionMode = false
                                        }
                                    }
                                },
                                onLongPress = {
                                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                    if (!lineSelectionMode) {
                                        lineSelectionMode = true
                                        selectedLineNumbers = setOf(line.lineNumber)
                                    } else {
                                        selectedLineNumbers = selectedLineNumbers + line.lineNumber
                                    }
                                },
                            )
                        }
                    }
                }

                // Multi-line selection copy floating bar
                androidx.compose.animation.AnimatedVisibility(
                    visible = lineSelectionMode,
                    enter = fadeIn() + expandVertically(),
                    exit = fadeOut() + shrinkVertically(),
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .navigationBarsPadding()
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                ) {
                    SelectionCopyBar(
                        selectedCount = selectedLineNumbers.size,
                        canSelectRange = selectedLineNumbers.size >= 2,
                        includeTimestamp = includeTimestampOnCopy,
                        onSelectRange = {
                            val min = selectedLineNumbers.minOrNull() ?: return@SelectionCopyBar
                            val max = selectedLineNumbers.maxOrNull() ?: return@SelectionCopyBar
                            selectedLineNumbers = filteredLines
                                .filter { it.lineNumber in min..max }
                                .map { it.lineNumber }
                                .toSet()
                        },
                        onSelectAll = {
                            val visibleSet = filteredLines.map { it.lineNumber }.toSet()
                            selectedLineNumbers = if (selectedLineNumbers.containsAll(visibleSet) && visibleSet.isNotEmpty()) {
                                emptySet()
                            } else {
                                selectedLineNumbers + visibleSet
                            }
                            if (selectedLineNumbers.isEmpty()) {
                                lineSelectionMode = false
                            }
                        },
                        onCancel = {
                            lineSelectionMode = false
                            selectedLineNumbers = emptySet()
                        },
                        onToggleTimestamp = { includeTimestampOnCopy = it },
                        onFreeSelect = {
                            val chosen = selectedOrderedLines()
                            if (chosen.isNotEmpty()) {
                                freeSelectDialogText = formatLinesForCopy(chosen, includeTimestampOnCopy)
                            }
                        },
                        onCopy = {
                            val chosen = selectedOrderedLines()
                            if (chosen.isNotEmpty()) {
                                val text = formatLinesForCopy(chosen, includeTimestampOnCopy)
                                val modeTag = context.getString(if (includeTimestampOnCopy) R.string.viewer_mode_with_time else R.string.viewer_mode_body_only)
                                copyText("splyra_log_selection", text, context.getString(R.string.viewer_copied_selection, chosen.size, modeTag))
                                lineSelectionMode = false
                                selectedLineNumbers = emptySet()
                            }
                        },
                    )
                }

                androidx.compose.animation.AnimatedVisibility(
                    visible = !statusBanner.isNullOrBlank(),
                    enter = fadeIn() + expandVertically(),
                    exit = fadeOut() + shrinkVertically(),
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .navigationBarsPadding()
                        .padding(
                            start = 14.dp,
                            end = 14.dp,
                            bottom = if (lineSelectionMode) 124.dp else 14.dp,
                        ),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.primaryContainer.copy(alpha = 0.94f))
                            .clickable { statusBanner = null }
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = statusBanner.orEmpty(),
                            fontSize = 12.sp,
                            color = colors.onPrimaryContainer,
                            modifier = Modifier.weight(1f),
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

    freeSelectDialogText?.let { selectableText ->
        WindowDialog(
            show = true,
            title = stringResource(R.string.viewer_free_select_title),
            summary = stringResource(if (includeTimestampOnCopy) R.string.viewer_free_select_fmt_time else R.string.viewer_free_select_fmt_body),
            onDismissRequest = { freeSelectDialogText = null },
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 90.dp, max = 280.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.surface)
                        .border(0.75.dp, colors.onSurface.copy(alpha = 0.1f), RoundedCornerShape(14.dp))
                        .verticalScroll(rememberScrollState())
                        .padding(12.dp),
                ) {
                    SelectionContainer {
                        Text(
                            text = selectableText,
                            fontFamily = monoFamily,
                            fontSize = 12.sp,
                            lineHeight = 17.sp,
                            color = colors.onSurface,
                        )
                    }
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    TextButton(
                        text = stringResource(R.string.action_close),
                        onClick = { freeSelectDialogText = null },
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(
                        text = stringResource(R.string.viewer_copy_all),
                        onClick = {
                            copyText("splyra_log_free", selectableText, context.getString(R.string.viewer_copied_free))
                            freeSelectDialogText = null
                            lineSelectionMode = false
                            selectedLineNumbers = emptySet()
                        },
                        colors = ButtonDefaults.textButtonColorsPrimary(),
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
    }

    if (showDeleteConfirm && target is LogViewerTarget.SessionFile) {
        WindowDialog(
            show = true,
            title = stringResource(R.string.viewer_delete_title),
            summary = stringResource(R.string.viewer_delete_summary, target.entry.fileName),
            onDismissRequest = { showDeleteConfirm = false },
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    text = stringResource(R.string.action_cancel),
                    onClick = { showDeleteConfirm = false },
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    text = stringResource(R.string.logs_delete_confirm),
                    onClick = {
                        showDeleteConfirm = false
                        scope.launch {
                            withContext(Dispatchers.IO) {
                                LogRepository.deleteLogs(context, listOf(target.entry))
                            }
                            onLogDeleted()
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
}

@Composable
private fun SelectionCopyBar(
    selectedCount: Int,
    canSelectRange: Boolean,
    includeTimestamp: Boolean,
    onSelectRange: () -> Unit,
    onSelectAll: () -> Unit,
    onCancel: () -> Unit,
    onToggleTimestamp: (Boolean) -> Unit,
    onFreeSelect: () -> Unit,
    onCopy: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val isDark = LocalSplyraDarkTheme.current

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .graphicsLayer { shadowElevation = 14.dp.toPx() }
            .clip(RoundedCornerShape(20.dp))
            .background(colors.surfaceContainer.copy(alpha = 0.96f))
            .border(
                width = 0.75.dp,
                color = Color.White.copy(alpha = if (isDark) 0.14f else 0.45f),
                shape = RoundedCornerShape(20.dp),
            )
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = stringResource(R.string.viewer_selected_lines_short, selectedCount),
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onSurfaceContainer,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                SmallBarChip(
                    label = stringResource(R.string.viewer_range_select),
                    enabled = canSelectRange,
                    onClick = onSelectRange,
                )
                SmallBarChip(
                    label = stringResource(R.string.viewer_select_all),
                    enabled = true,
                    onClick = onSelectAll,
                )
                SmallBarChip(
                    label = stringResource(R.string.action_cancel),
                    enabled = true,
                    onClick = onCancel,
                )
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            // Segmented toggle: Body-only vs With-timestamp
            Row(
                modifier = Modifier
                    .clip(Capsule())
                    .background(colors.surface)
                    .padding(3.dp),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                SmallBarChip(
                    label = stringResource(R.string.viewer_mode_body_only),
                    selected = !includeTimestamp,
                    onClick = { onToggleTimestamp(false) },
                )
                SmallBarChip(
                    label = stringResource(R.string.viewer_mode_with_time),
                    selected = includeTimestamp,
                    onClick = { onToggleTimestamp(true) },
                )
            }

            Spacer(modifier = Modifier.weight(1f))

            SmallBarChip(
                label = stringResource(R.string.viewer_free_select),
                enabled = selectedCount > 0,
                onClick = onFreeSelect,
            )

            Box(
                modifier = Modifier
                    .clip(Capsule())
                    .background(if (selectedCount > 0) colors.primary else colors.primary.copy(alpha = 0.35f))
                    .clickable(enabled = selectedCount > 0, onClick = onCopy)
                    .padding(horizontal = 14.dp, vertical = 7.dp),
            ) {
                Text(
                    text = stringResource(R.string.viewer_copy),
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.onPrimary,
                )
            }
        }
    }
}

@Composable
private fun SmallBarChip(
    label: String,
    selected: Boolean = false,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val bg = when {
        selected -> colors.primary.copy(alpha = 0.16f)
        else -> colors.onSurface.copy(alpha = 0.06f)
    }
    val fg = when {
        !enabled -> colors.onSurfaceVariantSummary.copy(alpha = 0.4f)
        selected -> colors.primary
        else -> colors.onSurfaceContainer
    }
    Box(
        modifier = Modifier
            .clip(Capsule())
            .background(bg)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 5.dp),
    ) {
        Text(
            text = label,
            fontSize = 11.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            color = fg,
            maxLines = 1,
        )
    }
}

@Composable
private fun LevelFilterChip(
    label: String,
    selected: Boolean,
    tint: Color,
    onClick: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val bg = if (selected) tint else colors.surface
    val fg = if (selected) Color.White else colors.onSurfaceContainer
    Box(
        modifier = Modifier
            .clip(Capsule())
            .background(bg)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 5.dp),
    ) {
        Text(
            text = label,
            fontSize = 11.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            color = fg,
            maxLines = 1,
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun LogLineRow(
    line: ParsedLogLine,
    wordWrap: Boolean,
    minRowWidth: Dp,
    monoFamily: FontFamily,
    isDark: Boolean,
    selectionMode: Boolean,
    isSelected: Boolean,
    onClick: () -> Unit,
    onLongPress: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val tint = levelColor(line.level, isDark, colors.primary)
    val rowWidthModifier = if (wordWrap) {
        Modifier.fillMaxWidth()
    } else {
        Modifier.widthIn(min = minRowWidth)
    }

    if (line.level == LogLevel.HEADER) {
        val headerBg = if (isSelected) {
            colors.primaryContainer.copy(alpha = 0.72f)
        } else {
            colors.primaryContainer.copy(alpha = 0.42f)
        }
        Row(
            modifier = rowWidthModifier
                .clip(RoundedCornerShape(8.dp))
                .background(headerBg)
                .combinedClickable(onClick = onClick, onLongClick = onLongPress)
                .padding(horizontal = 8.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (selectionMode) {
                SelectionIndicatorDot(isSelected = isSelected)
            }
            Text(
                text = line.raw,
                fontFamily = monoFamily,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.primary,
                softWrap = wordWrap,
                maxLines = if (wordWrap) Int.MAX_VALUE else 1,
            )
        }
        return
    }

    val rowBg = when {
        isSelected -> colors.primaryContainer.copy(alpha = 0.52f)
        line.level == LogLevel.ERROR -> tint.copy(alpha = if (isDark) 0.14f else 0.08f)
        line.level == LogLevel.WARN -> tint.copy(alpha = if (isDark) 0.10f else 0.06f)
        else -> Color.Transparent
    }

    Row(
        modifier = rowWidthModifier
            .clip(RoundedCornerShape(6.dp))
            .background(rowBg)
            .combinedClickable(onClick = onClick, onLongClick = onLongPress)
            .padding(horizontal = 6.dp, vertical = 3.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (selectionMode) {
            SelectionIndicatorDot(
                isSelected = isSelected,
                modifier = Modifier.padding(top = 3.dp),
            )
        }

        val badgeLabel = when (line.level) {
            LogLevel.ERROR -> "E"
            LogLevel.WARN -> "W"
            LogLevel.INFO -> "I"
            LogLevel.DEBUG -> "D"
            LogLevel.VERBOSE -> "V"
            LogLevel.RAW -> "·"
            LogLevel.HEADER -> "H"
        }

        Box(
            modifier = Modifier
                .padding(top = 2.dp)
                .clip(RoundedCornerShape(4.dp))
                .background(tint.copy(alpha = 0.16f))
                .padding(horizontal = 5.dp, vertical = 1.dp),
        ) {
            Text(
                text = badgeLabel,
                fontFamily = monoFamily,
                fontSize = 10.sp,
                fontWeight = FontWeight.Bold,
                color = tint,
            )
        }

        Column(modifier = if (wordWrap) Modifier.weight(1f) else Modifier) {
            if (!line.timestamp.isNullOrBlank() || !line.tag.isNullOrBlank()) {
                val meta = buildString {
                    if (!line.timestamp.isNullOrBlank()) append(line.timestamp)
                    if (!line.tag.isNullOrBlank()) {
                        if (isNotEmpty()) append(" · ")
                        append(line.tag)
                    }
                }
                Text(
                    text = meta,
                    fontFamily = monoFamily,
                    fontSize = 10.sp,
                    color = colors.onSurfaceVariantSummary,
                    maxLines = 1,
                )
            }
            Text(
                text = line.message.ifEmpty { line.raw },
                fontFamily = monoFamily,
                fontSize = 12.sp,
                lineHeight = 16.sp,
                color = if (line.level == LogLevel.ERROR || line.level == LogLevel.WARN) {
                    tint
                } else {
                    colors.onSurface
                },
                softWrap = wordWrap,
                maxLines = if (wordWrap) Int.MAX_VALUE else 1,
            )
        }
    }
}

@Composable
private fun SelectionIndicatorDot(
    isSelected: Boolean,
    modifier: Modifier = Modifier,
) {
    val colors = MiuixTheme.colorScheme
    Box(
        modifier = modifier
            .size(15.dp)
            .clip(Capsule())
            .background(if (isSelected) colors.primary else Color.Transparent)
            .border(
                width = 1.dp,
                color = if (isSelected) colors.primary else colors.onSurfaceVariantSummary.copy(alpha = 0.5f),
                shape = Capsule(),
            ),
        contentAlignment = Alignment.Center,
    ) {
        if (isSelected) {
            Icon(
                imageVector = MiuixIcons.Basic.Check,
                contentDescription = stringResource(R.string.viewer_selected_mark),
                modifier = Modifier.size(10.dp),
                tint = colors.onPrimary,
            )
        }
    }
}

private fun levelColor(level: LogLevel, isDark: Boolean, primary: Color): Color = when (level) {
    LogLevel.ERROR -> if (isDark) Color(0xFFFF6B6B) else Color(0xFFD32F2F)
    LogLevel.WARN -> if (isDark) Color(0xFFFFB74D) else Color(0xFFD87A00)
    LogLevel.INFO -> primary
    LogLevel.DEBUG -> if (isDark) Color(0xFF7FD4C6) else Color(0xFF00796B)
    LogLevel.VERBOSE -> if (isDark) Color(0xFF9EA0AA) else Color(0xFF6B6E78)
    LogLevel.HEADER -> primary
    LogLevel.RAW -> if (isDark) Color(0xFFB5B7C2) else Color(0xFF565963)
}
