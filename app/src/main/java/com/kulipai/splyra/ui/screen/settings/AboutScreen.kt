package com.kulipai.splyra.ui.screen.settings

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Paint
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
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
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.getSystemService
import com.kulipai.splyra.BuildConfig
import com.kulipai.splyra.R
import com.kulipai.splyra.ui.components.MiuixOverlaySlideContainer
import com.kulipai.splyra.ui.components.contributors.ContributorsCard
import com.kulipai.splyra.ui.components.liquid.LiquidIconButton
import com.kulipai.splyra.ui.theme.LocalSplyraDarkTheme
import com.kulipai.splyra.ui.theme.SplyraLogoPink
import com.kulipai.splyra.ui.theme.SplyraLogoPlum
import com.kyant.shapes.Capsule
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.yukonga.miuix.kmp.basic.BasicComponent
import top.yukonga.miuix.kmp.basic.Card
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Close
import top.yukonga.miuix.kmp.icon.extended.Back
import top.yukonga.miuix.kmp.theme.MiuixTheme
import kotlin.random.Random

private class PulseRing(
    val id: Long,
    val color: Color,
    val progress: Animatable<Float, *> = Animatable(0f),
)

private val JIT_CONSOLE_HINTS = listOf(
    "[0x01] tracing hot LuaJIT loop…",
    "[0x02] patching gravity_vtable -> 0xD99ECA",
    "[0x03] arming AGSL prism refraction…",
    "[0x04] 再点一次开启 LuaJIT 超频矩阵",
)

private val MATRIX_TOKENS = listOf(
    "LuaJIT", "BLR X16", "0xD99ECA", "Zig", "Ui.Window",
    "Il2Cpp", "ffi.cdef", "STP", "RET", "Java.hook",
    "Dex", "RemoteFile", "LDR X0", "CBZ", "Splyra",
)

@Composable
fun AboutScreen(
    nativeBanner: String,
    onBack: () -> Unit,
) {
    var showLicenses by rememberSaveable { mutableStateOf(false) }

    MiuixOverlaySlideContainer(
        activeOverlay = if (showLicenses) Unit else null,
        backgroundContent = {
            AboutMainContent(
                nativeBanner = nativeBanner,
                enableBackHandler = !showLicenses,
                onOpenLicenses = { showLicenses = true },
                onBack = onBack,
            )
        },
        overlayContent = {
            LicensesScreen(onBack = { showLicenses = false })
        },
    )
}

@Composable
private fun AboutMainContent(
    nativeBanner: String,
    enableBackHandler: Boolean,
    onOpenLicenses: () -> Unit,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current
    val colors = MiuixTheme.colorScheme
    val isDark = LocalSplyraDarkTheme.current

    var statusBanner by remember { mutableStateOf<String?>(null) }

    // Original Easter Egg state: JIT Overclock & 3D Interactive Prism Logo
    var tapCount by remember { mutableIntStateOf(0) }
    var overclockActive by rememberSaveable { mutableStateOf(false) }
    var consoleLine by remember { mutableStateOf<String?>(null) }

    val pulseRings = remember { mutableStateListOf<PulseRing>() }
    val logoScaleAnim = remember { Animatable(1f) }
    val rotXAnim = remember { Animatable(0f) }
    val rotYAnim = remember { Animatable(0f) }
    var targetRotX by remember { mutableFloatStateOf(0f) }
    var targetRotY by remember { mutableFloatStateOf(0f) }

    LaunchedEffect(statusBanner) {
        if (!statusBanner.isNullOrBlank()) {
            delay(2600L)
            statusBanner = null
        }
    }

    BackHandler(enabled = enableBackHandler) {
        onBack()
    }

    val navBarBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val toolbarButtonFill = colors.onSurface.copy(alpha = 0.06f)

    fun firePulseAndBump() {
        val ringId = System.nanoTime()
        val ringColor = if (tapCount % 2 == 0) colors.primary else SplyraLogoPink
        val ring = PulseRing(id = ringId, color = ringColor)
        pulseRings.add(ring)
        scope.launch {
            ring.progress.animateTo(1f, tween(durationMillis = 720))
            pulseRings.removeAll { it.id == ringId }
        }
        scope.launch {
            logoScaleAnim.snapTo(0.88f)
            logoScaleAnim.animateTo(
                targetValue = 1f,
                animationSpec = spring(dampingRatio = 0.45f, stiffness = 420f),
            )
        }
    }

    fun onLogoTap() {
        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
        tapCount++
        firePulseAndBump()
        if (!overclockActive) {
            if (tapCount >= 5) {
                overclockActive = true
                consoleLine = "[JIT OVERCLOCK ARMED] 拖动徽标自由旋转 3D 棱镜"
                scope.launch {
                    rotYAnim.animateTo(rotYAnim.value + 360f, spring(dampingRatio = 0.65f, stiffness = 220f))
                    targetRotY = rotYAnim.value
                }
            } else {
                consoleLine = JIT_CONSOLE_HINTS[(tapCount - 1).coerceIn(0, JIT_CONSOLE_HINTS.lastIndex)]
            }
        } else {
            scope.launch {
                targetRotY += 180f
                rotYAnim.animateTo(targetRotY, spring(dampingRatio = 0.62f, stiffness = 280f))
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.surface),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            // Immersive status-bar top bar
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.surfaceContainer)
                    .statusBarsPadding()
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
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
                        contentDescription = stringResource(R.string.about_back),
                        modifier = Modifier.size(19.dp),
                        tint = colors.onSurfaceContainer,
                    )
                }
                Text(
                    text = stringResource(R.string.about_title),
                    fontSize = 17.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.onSurfaceContainer,
                )
            }

            HorizontalDivider()

            LazyColumn(
                modifier = Modifier.weight(1f),
                contentPadding = PaddingValues(top = 12.dp, bottom = navBarBottom + 24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                item(key = "hero_logo") {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp)
                            .clip(RoundedCornerShape(24.dp))
                            .background(
                                Brush.verticalGradient(
                                    colors = if (overclockActive) {
                                        listOf(
                                            colors.primaryContainer.copy(alpha = if (isDark) 0.42f else 0.55f),
                                            colors.surfaceContainer.copy(alpha = 0.65f),
                                        )
                                    } else {
                                        listOf(
                                            colors.surfaceContainer.copy(alpha = 0.65f),
                                            colors.surface,
                                        )
                                    },
                                ),
                            ),
                    ) {
                        if (overclockActive) {
                            JitMatrixRainCanvas(
                                accentColor = colors.primary,
                                modifier = Modifier.matchParentSize(),
                            )
                        }

                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 22.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Box(
                                modifier = Modifier.size(164.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Canvas(modifier = Modifier.fillMaxSize()) {
                                    val maxR = size.minDimension * 0.49f
                                    val minR = size.minDimension * 0.34f
                                    pulseRings.forEach { ring ->
                                        val p = ring.progress.value
                                        val radius = minR + (maxR - minR) * p
                                        drawCircle(
                                            color = ring.color.copy(alpha = (1f - p) * 0.55f),
                                            radius = radius,
                                            style = Stroke(width = (3.5f - 2f * p).dp.toPx()),
                                        )
                                    }
                                }

                                val cameraDist = 12f * density.density
                                Box(
                                    modifier = Modifier
                                        .size(116.dp)
                                        .graphicsLayer {
                                            scaleX = logoScaleAnim.value
                                            scaleY = logoScaleAnim.value
                                            rotationX = rotXAnim.value
                                            rotationY = rotYAnim.value
                                            cameraDistance = cameraDist
                                        }
                                        .clip(RoundedCornerShape(30.dp))
                                        .background(SplyraLogoPlum)
                                        .border(
                                            width = if (overclockActive) 2.dp else 1.dp,
                                            brush = Brush.linearGradient(
                                                listOf(
                                                    SplyraLogoPink,
                                                    colors.primary,
                                                    Color.White.copy(alpha = 0.6f),
                                                ),
                                            ),
                                            shape = RoundedCornerShape(30.dp),
                                        )
                                        .pointerInput(overclockActive) {
                                            detectTapGestures(onTap = { onLogoTap() })
                                        }
                                        .then(
                                            if (overclockActive) {
                                                Modifier.pointerInput(Unit) {
                                                    detectDragGestures(
                                                        onDrag = { change, dragAmount ->
                                                            change.consume()
                                                            targetRotY += dragAmount.x * 0.65f
                                                            targetRotX = (targetRotX - dragAmount.y * 0.5f).coerceIn(-65f, 65f)
                                                            scope.launch {
                                                                rotXAnim.snapTo(targetRotX)
                                                                rotYAnim.snapTo(targetRotY)
                                                            }
                                                        },
                                                        onDragEnd = {
                                                            scope.launch {
                                                                targetRotX = 0f
                                                                rotXAnim.animateTo(
                                                                    0f,
                                                                    spring(dampingRatio = Spring.DampingRatioMediumBouncy),
                                                                )
                                                            }
                                                        },
                                                    )
                                                }
                                            } else {
                                                Modifier
                                            },
                                        ),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Image(
                                        painter = painterResource(id = R.drawable.ic_launcher_foreground),
                                        contentDescription = "Splyra Logo",
                                        modifier = Modifier.size(110.dp),
                                    )
                                }
                            }

                            Text(
                                text = "Splyra",
                                fontSize = 26.sp,
                                fontWeight = FontWeight.Black,
                                color = colors.onSurface,
                            )

                            Text(
                                text = "Zig + LuaJIT Android Hook Engine",
                                fontSize = 13.sp,
                                color = colors.onSurfaceVariantSummary,
                                textAlign = TextAlign.Center,
                            )

                            Row(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Box(
                                    modifier = Modifier
                                        .clip(Capsule())
                                        .background(colors.primaryContainer)
                                        .padding(horizontal = 12.dp, vertical = 4.dp),
                                ) {
                                    Text(
                                        text = "v${BuildConfig.VERSION_NAME}",
                                        fontSize = 11.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = colors.onPrimaryContainer,
                                    )
                                }
                                if (overclockActive) {
                                    Box(
                                        modifier = Modifier
                                            .clip(Capsule())
                                            .background(colors.primary)
                                            .clickable {
                                                overclockActive = false
                                                tapCount = 0
                                                consoleLine = null
                                                targetRotX = 0f
                                                targetRotY = 0f
                                                scope.launch {
                                                    rotXAnim.animateTo(0f, spring())
                                                    rotYAnim.animateTo(0f, spring())
                                                }
                                            }
                                            .padding(horizontal = 12.dp, vertical = 4.dp),
                                    ) {
                                        Text(
                                            text = stringResource(R.string.about_exit_overclock),
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            color = colors.onPrimary,
                                        )
                                    }
                                }
                            }

                            AnimatedVisibility(visible = !consoleLine.isNullOrBlank()) {
                                Text(
                                    text = consoleLine.orEmpty(),
                                    fontFamily = FontFamily.Monospace,
                                    fontSize = 11.sp,
                                    color = colors.primary,
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                    }
                }

                item(key = "card_build_device") {
                    Card(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                        cornerRadius = 18.dp,
                    ) {
                        val versionInfo = "${BuildConfig.VERSION_NAME} / ${BuildConfig.VERSION_CODE}"
                        val deviceInfo = "${Build.MANUFACTURER} ${Build.MODEL} / Android ${Build.VERSION.RELEASE} / API ${Build.VERSION.SDK_INT}"
                        BasicComponent(
                            title = stringResource(R.string.about_row_version),
                            summary = versionInfo,
                            onClick = {
                                val cb = context.getSystemService<ClipboardManager>()
                                val diag = "Splyra $versionInfo\n$nativeBanner\n$deviceInfo"
                                cb?.setPrimaryClip(ClipData.newPlainText("splyra_version", diag))
                                statusBanner = context.getString(R.string.about_version_copied)
                            },
                        )
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                        BasicComponent(
                            title = stringResource(R.string.about_row_native),
                            summary = nativeBanner,
                        )
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                        BasicComponent(
                            title = stringResource(R.string.about_row_device),
                            summary = deviceInfo,
                        )
                    }
                }

                item(key = "card_contributors") {
                    ContributorsCard(
                        onOpenUrl = { context.openUrl(it) },
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                    )
                }

                item(key = "card_links_licenses") {
                    Card(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                        cornerRadius = 18.dp,
                    ) {
                        BasicComponent(
                            title = stringResource(R.string.about_row_website),
                            summary = "https://splyra.kulipai.top",
                            onClick = { context.openUrl("https://splyra.kulipai.top") },
                        )
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                        BasicComponent(
                            title = stringResource(R.string.about_row_telegram),
                            summary = "https://t.me/Splyra",
                            onClick = { context.openUrl("https://t.me/Splyra") },
                        )
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                        BasicComponent(
                            title = stringResource(R.string.about_row_github),
                            summary = "https://github.com/splyra-dev/Splyra",
                            onClick = { context.openUrl("https://github.com/splyra-dev/Splyra") },
                        )
                        HorizontalDivider(modifier = Modifier.padding(horizontal = 16.dp))
                        BasicComponent(
                            title = stringResource(R.string.about_row_licenses),
                            summary = stringResource(R.string.about_licenses_summary),
                            onClick = onOpenLicenses,
                        )
                    }
                }
            }
        }

        AnimatedVisibility(
            visible = !statusBanner.isNullOrBlank(),
            enter = fadeIn() + expandVertically(),
            exit = fadeOut() + shrinkVertically(),
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 14.dp),
        ) {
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

private data class MatrixStream(
    val xFraction: Float,
    var yFraction: Float,
    val speed: Float,
    val tokenIndex: Int,
)

@Composable
private fun JitMatrixRainCanvas(
    accentColor: Color,
    modifier: Modifier = Modifier,
) {
    val streams = remember {
        val rng = Random(2026)
        List(14) { i ->
            MatrixStream(
                xFraction = (i + 0.5f) / 14f,
                yFraction = rng.nextFloat(),
                speed = 0.22f + rng.nextFloat() * 0.28f,
                tokenIndex = i % MATRIX_TOKENS.size,
            )
        }
    }
    var frameTick by remember { mutableIntStateOf(0) }
    val density = LocalDensity.current

    val paint = remember(accentColor, density) {
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = Typeface.MONOSPACE
            textSize = with(density) { 10.sp.toPx() }
            color = accentColor.copy(alpha = 0.26f).toArgb()
        }
    }

    LaunchedEffect(Unit) {
        var lastMs = 0L
        while (true) {
            withFrameMillis { ms ->
                val dt = if (lastMs == 0L) 0.016f else ((ms - lastMs).coerceIn(1L, 64L) / 1000f)
                lastMs = ms
                for (s in streams) {
                    s.yFraction = (s.yFraction + s.speed * dt) % 1.15f
                }
                frameTick++
            }
        }
    }

    Canvas(modifier = modifier) {
        frameTick // subscribe to frame updates
        val canvas = drawContext.canvas.nativeCanvas
        val w = size.width
        val h = size.height
        if (w <= 1f || h <= 1f) return@Canvas
        streams.forEach { stream ->
            val token = MATRIX_TOKENS[stream.tokenIndex]
            val x = stream.xFraction * w
            val y = stream.yFraction * h
            canvas.drawText(token, x, y, paint)
        }
    }
}

private fun Context.openUrl(url: String) {
    runCatching {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
