package com.kulipai.splyra.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.kulipai.splyra.ui.components.liquid.LiquidIconButton
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.backdrops.layerBackdrop as kyantLayerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop as rememberKyantLayerBackdrop
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.blur.BlendColorEntry
import top.yukonga.miuix.kmp.blur.BlurDefaults
import top.yukonga.miuix.kmp.blur.ProgressiveBlur
import top.yukonga.miuix.kmp.blur.layerBackdrop as miuixLayerBackdrop
import top.yukonga.miuix.kmp.blur.progressiveTextureBlur
import top.yukonga.miuix.kmp.blur.rememberLayerBackdrop as rememberMiuixLayerBackdrop
import top.yukonga.miuix.kmp.glass.GlassTopAppBarDefaults
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.extended.Back
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported
import top.yukonga.miuix.kmp.theme.MiuixTheme

/**
 * Compact, borderless, progressive-blur sub-page scaffold matching HomeScreen's top bar feel
 * (no solid slab background, no divider line, no expanding large title).
 */
@Composable
fun SplyraFrostedSubpageScaffold(
    title: String,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    backIcon: ImageVector = MiuixIcons.Back,
    backContentDescription: String? = null,
    titleContent: (@Composable RowScope.() -> Unit)? = null,
    actions: (@Composable RowScope.(kyantBackdrop: Backdrop?) -> Unit)? = null,
    bottomBarContent: (@Composable ColumnScope.() -> Unit)? = null,
    overlayContent: (@Composable BoxScope.(kyantBackdrop: Backdrop?) -> Unit)? = null,
    content: @Composable BoxScope.(topBarPadding: Dp) -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val surfaceColor = colors.surface
    val shaderSupported = isRuntimeShaderSupported()
    val miuixBackdrop = if (shaderSupported) rememberMiuixLayerBackdrop() else null
    val kyantBackdrop = if (shaderSupported) rememberKyantLayerBackdrop() else null
    val density = LocalDensity.current
    var headerHeightPx by remember { mutableIntStateOf(0) }
    val topBarPadding = with(density) {
        if (headerHeightPx > 0) headerHeightPx.toDp() else 64.dp
    }
    val bandOverhang = GlassTopAppBarDefaults.BandOverhang
    val bandBrush = remember(surfaceColor) {
        GlassTopAppBarDefaults.bandBrush(surfaceColor)
    }
    val blurColors = BlurDefaults.blurColors(
        blendColors = listOf(BlendColorEntry(surfaceColor.copy(alpha = 0.50f))),
    )
    val fallbackBrush = remember(surfaceColor) {
        Brush.verticalGradient(
            colorStops = arrayOf(
                0f to surfaceColor.copy(alpha = 0.96f),
                0.78f to surfaceColor.copy(alpha = 0.88f),
                1f to Color.Transparent,
            ),
        )
    }
    val buttonFill = colors.onSurface.copy(alpha = 0.06f)

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(surfaceColor),
    ) {
        // Sibling 0: Non-ancestor touch blocker behind content so empty-space touches never leak to underlying screens
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(Unit) {
                    awaitPointerEventScope {
                        while (true) {
                            awaitPointerEvent(PointerEventPass.Main).changes.forEach { it.consume() }
                        }
                    }
                },
        )

        // Sibling 1: Scrollable page content recorded by both Miuix progressive blur and Kyant liquid buttons
        Box(
            modifier = Modifier
                .fillMaxSize()
                .let { base ->
                    if (miuixBackdrop != null) base.miuixLayerBackdrop(miuixBackdrop) else base
                }
                .let { base ->
                    if (kyantBackdrop != null) {
                        base.kyantLayerBackdrop(kyantBackdrop).background(surfaceColor)
                    } else {
                        base.background(surfaceColor)
                    }
                },
        ) {
            content(topBarPadding)
        }

        // Sibling 2: Borderless progressive-blur top bar floating over Sibling 1
        Box(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .fillMaxWidth()
                .zIndex(2f),
        ) {
            // Visual progressive blur band (non-interactive so overhang feather does not steal list clicks)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(topBarPadding + bandOverhang)
                    .let { base ->
                        if (miuixBackdrop != null) {
                            base
                                .progressiveTextureBlur(
                                    backdrop = miuixBackdrop,
                                    shape = RectangleShape,
                                    blurRadius = with(density) { GlassTopAppBarDefaults.ProgressiveBlurRadius.toPx() },
                                    gradient = ProgressiveBlur.Top,
                                    colors = blurColors,
                                )
                                .drawBehind { drawRect(bandBrush) }
                        } else {
                            base.background(fallbackBrush)
                        }
                    },
            )

            // Layer 2: Non-ancestor touch blocker behind top bar controls (blocks clicks on empty bar space from hitting Sibling 1)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(topBarPadding)
                    .pointerInput(Unit) {
                        awaitPointerEventScope {
                            while (true) {
                                awaitPointerEvent(PointerEventPass.Main).changes.forEach { it.consume() }
                            }
                        }
                    },
            )

            // Layer 3: Interactive top bar header (no pointerInput on Column so child buttons & horizontal tabs get untouched streams)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .onSizeChanged { headerHeightPx = it.height }
                    .statusBarsPadding(),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    LiquidIconButton(
                        onClick = onBack,
                        backdrop = kyantBackdrop,
                        size = 40.dp,
                        showBorder = false,
                        surfaceColor = buttonFill,
                    ) {
                        Icon(
                            imageVector = backIcon,
                            contentDescription = backContentDescription,
                            modifier = Modifier.size(19.dp),
                            tint = colors.onSurface,
                        )
                    }

                    if (titleContent != null) {
                        titleContent()
                    } else {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = title,
                                fontSize = 18.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.onSurface,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (!subtitle.isNullOrBlank()) {
                                Text(
                                    text = subtitle,
                                    fontSize = 11.sp,
                                    color = colors.onSurfaceVariantSummary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }

                    if (actions != null) {
                        actions(kyantBackdrop)
                    }
                }

                if (bottomBarContent != null) {
                    bottomBarContent()
                }
            }
        }

        // Sibling 3: Optional floating overlays (glass menu host, etc.)
        if (overlayContent != null) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .zIndex(3f),
            ) {
                overlayContent(kyantBackdrop)
            }
        }
    }
}
