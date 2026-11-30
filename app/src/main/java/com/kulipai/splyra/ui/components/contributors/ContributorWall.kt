/*
 * Contributor wall canvas & interactions adapted from Duck-Detector-Refactoring
 * (Copyright 2026 Duck Apps Contributor / Eltavine, Apache-2.0) for Splyra's Miuix UI.
 */

package com.kulipai.splyra.ui.components.contributors

import android.graphics.BitmapFactory
import androidx.compose.animation.rememberSplineBasedDecay
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.input.pointer.util.addPointerInputChange
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.R
import com.kyant.shapes.Capsule
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.Card
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.basic.TextButton
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.window.WindowDialog
import kotlin.math.abs

private const val MinWallZoom = 0.6f
private const val MaxWallZoom = 3f
private const val DefaultWallZoom = 1.35f
private val WallOffsetSaver = listSaver<Offset, Float>(
    save = { listOf(it.x, it.y) },
    restore = { Offset(it[0], it[1]) },
)

private val MONOGRAM_PALETTE = listOf(
    Color(0xFFE05A7A),
    Color(0xFF7F52FF),
    Color(0xFF3B82F6),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFEC4899),
)

@Composable
internal fun ContributorsCard(
    onOpenUrl: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val colors = MiuixTheme.colorScheme
    val snapshots = remember(context) {
        loadContributorSnapshots(context)
    }
    val defaultSummary = stringResource(R.string.contributor_summary_default)
    val profiles = snapshots.map { snapshot ->
        val resId = resolveContributorSummaryRes(snapshot.summaryKey)
        val summaryText = when {
            resId != null -> stringResource(resId)
            !snapshot.summaryFallback.isNullOrBlank() -> snapshot.summaryFallback
            else -> defaultSummary
        }
        ContributorProfile(
            login = snapshot.login,
            name = snapshot.name,
            profileUrl = snapshot.profileUrl,
            avatarAssetPath = snapshot.avatarAssetPath,
            summary = summaryText,
            contributions = snapshot.contributions,
            roles = snapshot.roleKeys.map(::contributorRoleForKey),
        )
    }
    if (profiles.isEmpty()) return

    var zoom by rememberSaveable { mutableFloatStateOf(DefaultWallZoom) }
    var offset by rememberSaveable(stateSaver = WallOffsetSaver) { mutableStateOf(Offset.Zero) }
    var selectedLogin by rememberSaveable { mutableStateOf<String?>(null) }
    val selectedProfile = profiles.firstOrNull { it.login == selectedLogin }
    val canReset = abs(zoom - DefaultWallZoom) > 0.05f || offset.getDistance() > 6f

    Card(
        modifier = modifier,
        cornerRadius = 18.dp,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = stringResource(R.string.about_contributors_title),
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.onSurface,
                    )
                    Box(
                        modifier = Modifier
                            .clip(Capsule())
                            .background(colors.primaryContainer)
                            .padding(horizontal = 8.dp, vertical = 2.dp),
                    ) {
                        Text(
                            text = profiles.size.toString(),
                            fontSize = 11.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.onPrimaryContainer,
                        )
                    }
                }
                if (canReset) {
                    Box(
                        modifier = Modifier
                            .clip(Capsule())
                            .background(colors.surfaceContainerHighest)
                            .clickable {
                                zoom = DefaultWallZoom
                                offset = Offset.Zero
                            }
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                    ) {
                        Text(
                            text = stringResource(R.string.about_contributors_reset),
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Medium,
                            color = colors.onSurfaceVariantSummary,
                        )
                    }
                }
            }

            ContributorWallCanvas(
                contributors = profiles,
                zoom = zoom,
                offset = offset,
                onZoomChange = { zoom = it },
                onOffsetChange = { offset = it },
                onSelect = { selectedLogin = it.login },
            )

            Text(
                text = stringResource(R.string.about_contributors_hint),
                fontSize = 12.sp,
                color = colors.onSurfaceVariantSummary,
            )
        }
    }

    selectedProfile?.let { profile ->
        ContributorDetailsDialog(
            show = true,
            profile = profile,
            onOpenProfile = {
                selectedLogin = null
                onOpenUrl(profile.profileUrl)
            },
            onDismiss = { selectedLogin = null },
        )
    }
}

@Composable
internal fun ContributorWallCanvas(
    contributors: List<ContributorProfile>,
    zoom: Float,
    offset: Offset,
    onZoomChange: (Float) -> Unit,
    onOffsetChange: (Offset) -> Unit,
    onSelect: (ContributorProfile) -> Unit,
    modifier: Modifier = Modifier,
) {
    var currentZoom by remember { mutableFloatStateOf(zoom) }
    var currentOffset by remember { mutableStateOf(offset) }
    currentZoom = zoom
    currentOffset = offset

    var motionJob by remember { mutableStateOf<Job?>(null) }
    val scope = rememberCoroutineScope()
    val decay = rememberSplineBasedDecay<Float>()
    val density = LocalDensity.current
    val colors = MiuixTheme.colorScheme
    val avatarSize = 58.dp
    val geometry = remember(contributors.size, density) {
        with(density) { contributorWallGeometry(contributors.size, avatarSize.toPx(), 8.dp.toPx()) }
    }

    BoxWithConstraints(modifier.fillMaxWidth()) {
        val canvasHeight = when {
            contributors.size <= 1 -> 156.dp
            contributors.size <= 7 -> 220.dp
            contributors.size <= 19 -> 292.dp
            else -> maxWidth.coerceAtMost(380.dp)
        }
        val viewport = with(density) { Size(maxWidth.toPx(), canvasHeight.toPx()) }
        val inset = with(density) { 8.dp.toPx() }
        val available = Size(viewport.width - inset * 2, viewport.height - inset * 2)
        val fitScale = geometry.fitScale(available)
        val center = Offset(viewport.width / 2f, viewport.height / 2f)

        LaunchedEffect(geometry, viewport) {
            motionJob?.cancel()
            val clamped = constrainWallOffset(currentOffset, geometry.panLimit(available, fitScale * currentZoom))
            if (clamped != currentOffset) {
                currentOffset = clamped
                onOffsetChange(clamped)
            }
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(canvasHeight)
                .clip(RoundedCornerShape(14.dp))
                .background(colors.surfaceContainer.copy(alpha = 0.55f)),
            contentAlignment = Alignment.Center,
        ) {
            // Subtle orbital rings give spatial depth during pan/zoom
            Canvas(modifier = Modifier.fillMaxSize()) {
                val ringBase = size.minDimension * 0.24f * (0.7f + 0.3f * currentZoom)
                val ringColor = colors.onSurface.copy(alpha = 0.06f)
                val stroke = Stroke(width = 1.dp.toPx())
                val ringCenter = Offset(
                    size.width / 2f + currentOffset.x * 0.25f,
                    size.height / 2f + currentOffset.y * 0.25f,
                )
                for (multiplier in 1..3) {
                    drawCircle(
                        color = ringColor,
                        radius = ringBase * multiplier,
                        center = ringCenter,
                        style = stroke,
                    )
                }
            }

            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .wallEdgeFade()
                    .pointerInput(geometry, viewport) {
                        val maximumVelocity = 6000.dp.toPx().let { Velocity(it, it) }
                        awaitEachGesture {
                            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                            val stoppingMotion = motionJob?.isActive == true
                            motionJob?.cancel()
                            if (stoppingMotion) down.consume()
                            val tracker = VelocityTracker()
                            var trackedPosition = Offset.Zero
                            var pointerCount = 1
                            tracker.addPointerInputChange(down)
                            var rawOffset = unresistWallOffset(
                                currentOffset,
                                geometry.panLimit(available, fitScale * currentZoom),
                                viewport,
                            )
                            var velocityHandoff: WallVelocityHandoff? = null
                            var releaseTimeMillis = down.uptimeMillis
                            var drag = Offset.Zero
                            var ownsGesture = stoppingMotion
                            do {
                                val event = awaitPointerEvent(PointerEventPass.Initial)
                                val pan = event.calculatePan()
                                val pressedCount = event.changes.count { it.pressed }
                                val previousEventTimeMillis = releaseTimeMillis
                                releaseTimeMillis = event.changes.first().uptimeMillis
                                if (pressedCount > 0 && pressedCount != pointerCount) {
                                    velocityHandoff = if (pointerCount > 1 && pressedCount == 1) {
                                        val velocity = tracker.calculateVelocity(maximumVelocity)
                                        WallVelocityHandoff(Offset(velocity.x, velocity.y), previousEventTimeMillis)
                                    } else {
                                        null
                                    }
                                    tracker.resetTracking()
                                    trackedPosition = Offset.Zero
                                }
                                if (pressedCount == 1 && pan != Offset.Zero) {
                                    velocityHandoff = null
                                }
                                if (pressedCount == 1 || pressedCount == 0 && pointerCount == 1) {
                                    val pointer = event.changes.firstOrNull { it.pressed }
                                        ?: event.changes.first { it.previousPressed }
                                    tracker.addPointerInputChange(pointer)
                                } else if (pressedCount > 1) {
                                    trackedPosition += pan
                                    tracker.addPosition(event.changes.first().uptimeMillis, trackedPosition)
                                }
                                pointerCount = pressedCount
                                drag += pan
                                if (pressedCount >= 2 || drag.getDistance() > viewConfiguration.touchSlop) {
                                    ownsGesture = true
                                }
                                if (ownsGesture) {
                                    val nextZoom = (currentZoom * event.calculateZoom())
                                        .coerceIn(MinWallZoom, MaxWallZoom)
                                    val centroid = event.calculateCentroid(useCurrent = false)
                                    if (centroid != Offset.Unspecified) {
                                        rawOffset = zoomAround(
                                            rawOffset,
                                            centroid - center,
                                            pan,
                                            nextZoom / currentZoom,
                                        )
                                    }
                                    currentZoom = nextZoom
                                    onZoomChange(nextZoom)
                                    val resisted = resistWallOffset(
                                        rawOffset,
                                        geometry.panLimit(available, fitScale * nextZoom),
                                        viewport,
                                    )
                                    currentOffset = resisted
                                    onOffsetChange(resisted)
                                    event.changes.forEach { it.consume() }
                                }
                            } while (event.changes.any { it.pressed })
                            if (ownsGesture) {
                                val velocity = tracker.calculateVelocity(maximumVelocity)
                                val releasedVelocity = velocityHandoff?.velocityAtRelease(releaseTimeMillis)
                                    ?: Offset(velocity.x, velocity.y)
                                val initialVelocity = releasedVelocity.let {
                                    if (it.getDistance() < 50.dp.toPx()) Offset.Zero else it
                                }
                                motionJob = scope.launch {
                                    settleContributorWall(
                                        initialOffset = currentOffset,
                                        initialVelocity = initialVelocity,
                                        limit = geometry.panLimit(available, fitScale * currentZoom),
                                        viewport = viewport,
                                        decay = decay,
                                    ) { settled ->
                                        currentOffset = settled
                                        onOffsetChange(settled)
                                    }
                                }
                            }
                        }
                    },
                contentAlignment = Alignment.Center,
            ) {
                contributors.forEachIndexed { index, profile ->
                    key(profile.login) {
                        ContributorAvatar(
                            profile = profile,
                            modifier = Modifier
                                .size(avatarSize)
                                .graphicsLayer {
                                    val scale = fitScale * currentZoom
                                    val bubble = wallBubbleTransform(
                                        geometry.centers[index] * scale + currentOffset,
                                        viewport,
                                    )
                                    scaleX = scale * bubble.scale
                                    scaleY = scaleX
                                    translationX = bubble.position.x
                                    translationY = bubble.position.y
                                }
                                .clip(CircleShape)
                                .clickable(
                                    role = Role.Button,
                                    onClickLabel = profile.name,
                                    onClick = { onSelect(profile) },
                                )
                                .semantics { contentDescription = profile.name },
                        )
                    }
                }
            }
        }
    }
}

@Composable
internal fun ContributorAvatar(
    profile: ContributorProfile,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val colors = MiuixTheme.colorScheme
    val avatarBitmap by produceState<ImageBitmap?>(null, profile.avatarAssetPath, context) {
        value = withContext(Dispatchers.IO) {
            profile.avatarAssetPath?.let { assetPath ->
                runCatching {
                    context.assets.open(assetPath).use { stream ->
                        BitmapFactory.decodeStream(stream)?.asImageBitmap()
                    }
                }.getOrNull()
            }
        }
    }
    val tint = remember(profile.login) {
        val idx = (profile.login.hashCode() and Int.MAX_VALUE) % MONOGRAM_PALETTE.size
        MONOGRAM_PALETTE[idx]
    }

    Box(
        modifier = modifier
            .clip(CircleShape)
            .background(if (avatarBitmap != null) colors.surface else tint.copy(alpha = 0.16f))
            .border(
                BorderStroke(1.25.dp, tint.copy(alpha = 0.45f)),
                CircleShape,
            ),
        contentAlignment = Alignment.Center,
    ) {
        val bitmap = avatarBitmap
        if (bitmap != null) {
            Image(
                bitmap = bitmap,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            Text(
                text = profile.name.firstOrNull()?.uppercase() ?: "?",
                fontSize = 22.sp,
                fontWeight = FontWeight.Bold,
                color = tint,
                modifier = Modifier.clearAndSetSemantics { },
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ContributorDetailsDialog(
    show: Boolean,
    profile: ContributorProfile,
    onOpenProfile: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val dialogSummary = when {
        profile.name != profile.login && profile.login.isNotBlank() -> "@${profile.login}"
        profile.profileUrl.contains("github.com") -> "@${profile.login}"
        else -> null
    }
    WindowDialog(
        show = show,
        title = profile.name,
        summary = dialogSummary,
        onDismissRequest = onDismiss,
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 360.dp)
                    .verticalScroll(rememberScrollState()),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                ContributorAvatar(
                    profile = profile,
                    modifier = Modifier.size(88.dp),
                )

                if (profile.contributions > 0) {
                    Box(
                        modifier = Modifier
                            .clip(Capsule())
                            .background(colors.primaryContainer)
                            .padding(horizontal = 12.dp, vertical = 4.dp),
                    ) {
                        Text(
                            text = stringResource(R.string.about_contributor_commits, profile.contributions),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.onPrimaryContainer,
                        )
                    }
                }

                Text(
                    text = profile.summary,
                    fontSize = 13.sp,
                    color = colors.onSurfaceVariantSummary,
                    modifier = Modifier.fillMaxWidth(),
                )

                if (profile.roles.isNotEmpty()) {
                    FlowRow(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        profile.roles.forEach { role ->
                            Row(
                                modifier = Modifier
                                    .clip(Capsule())
                                    .background(colors.surfaceContainerHighest)
                                    .padding(horizontal = 10.dp, vertical = 5.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(8.dp)
                                        .clip(CircleShape)
                                        .background(role.tint),
                                )
                                Text(
                                    text = role.label,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = colors.onSurface,
                                )
                            }
                        }
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    text = stringResource(R.string.action_close),
                    onClick = onDismiss,
                    modifier = Modifier.weight(1f),
                )
                if (profile.profileUrl.isNotBlank()) {
                    TextButton(
                        text = stringResource(R.string.about_contributor_view_github),
                        onClick = onOpenProfile,
                        colors = ButtonDefaults.textButtonColorsPrimary(),
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
    }
}
