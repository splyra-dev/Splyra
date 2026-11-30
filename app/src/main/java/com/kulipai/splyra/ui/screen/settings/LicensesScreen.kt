package com.kulipai.splyra.ui.screen.settings

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.R
import com.kulipai.splyra.ui.components.liquid.LiquidIconButton
import com.mikepenz.aboutlibraries.ui.compose.android.produceLibraries
import com.mikepenz.aboutlibraries.ui.compose.m3.LibrariesContainer
import com.mikepenz.aboutlibraries.ui.compose.variant.LibrariesDensity
import com.mikepenz.aboutlibraries.ui.compose.variant.LibrariesVariant
import com.mikepenz.aboutlibraries.ui.compose.variant.LibraryActionMode
import com.mikepenz.aboutlibraries.ui.compose.variant.LibraryDetailMode
import kotlinx.coroutines.delay
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.IconButton
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.basic.TextField
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.icon.extended.Back
import top.yukonga.miuix.kmp.icon.extended.Search
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
fun LicensesScreen(
    onBack: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val libraries by produceLibraries(R.raw.aboutlibraries)

    var showSearchBar by rememberSaveable { mutableStateOf(false) }
    var searchQuery by rememberSaveable { mutableStateOf("") }
    val searchFocusRequester = remember { FocusRequester() }
    val keyboardController = LocalSoftwareKeyboardController.current

    LaunchedEffect(showSearchBar) {
        if (showSearchBar) {
            delay(80L)
            runCatching { searchFocusRequester.requestFocus() }
            keyboardController?.show()
        } else {
            keyboardController?.hide()
        }
    }

    BackHandler {
        if (showSearchBar) {
            showSearchBar = false
            searchQuery = ""
        } else {
            onBack()
        }
    }

    val filteredLibraries = remember(libraries, searchQuery) {
        val libs = libraries ?: return@remember null
        val q = searchQuery.trim()
        if (q.isEmpty()) {
            libs
        } else {
            libs.copy(
                libraries = libs.libraries.filter { lib ->
                    lib.name.contains(q, ignoreCase = true) ||
                        lib.uniqueId.contains(q, ignoreCase = true) ||
                        lib.licenses.any { it.name.contains(q, ignoreCase = true) }
                },
            )
        }
    }

    val totalCount = libraries?.libraries?.size ?: 0
    val shownCount = filteredLibraries?.libraries?.size ?: 0
    val navBarBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val toolbarButtonFill = colors.onSurface.copy(alpha = 0.06f)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.surface),
    ) {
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
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                LiquidIconButton(
                    onClick = onBack,
                    backdrop = null,
                    size = 38.dp,
                    showBorder = false,
                    surfaceColor = toolbarButtonFill,
                ) {
                    Icon(
                        imageVector = MiuixIcons.Back,
                        contentDescription = stringResource(R.string.licenses_back),
                        modifier = Modifier.size(19.dp),
                        tint = colors.onSurfaceContainer,
                    )
                }

                Column(
                    modifier = Modifier
                        .weight(1f)
                        .padding(horizontal = 4.dp),
                ) {
                    Text(
                        text = stringResource(R.string.licenses_title),
                        fontSize = 16.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.onSurfaceContainer,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = if (searchQuery.isNotBlank()) {
                            stringResource(R.string.licenses_matched, shownCount, totalCount)
                        } else {
                            stringResource(R.string.licenses_total, totalCount)
                        },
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
                        contentDescription = stringResource(R.string.licenses_search),
                        modifier = Modifier.size(19.dp),
                        tint = if (showSearchBar) colors.primary else colors.onSurfaceContainer,
                    )
                }
            }

            AnimatedVisibility(
                visible = showSearchBar,
                enter = expandVertically() + fadeIn(),
                exit = shrinkVertically() + fadeOut(),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 12.dp, end = 12.dp, bottom = 10.dp),
                ) {
                    TextField(
                        value = searchQuery,
                        onValueChange = { searchQuery = it },
                        label = stringResource(R.string.licenses_search_hint),
                        singleLine = true,
                        modifier = Modifier.focusRequester(searchFocusRequester),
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

        HorizontalDivider()

        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
        ) {
            LibrariesContainer(
                libraries = filteredLibraries,
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(top = 8.dp, bottom = navBarBottom + 16.dp),
                variant = LibrariesVariant.Refined,
                density = LibrariesDensity.Cozy,
                detailMode = LibraryDetailMode.Inline,
                actionMode = LibraryActionMode.Chips,
            )
        }
    }
}
