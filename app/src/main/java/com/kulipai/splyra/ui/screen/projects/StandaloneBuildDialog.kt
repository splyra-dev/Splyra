package com.kulipai.splyra.ui.screen.projects

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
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
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kulipai.splyra.R
import com.kulipai.splyra.builder.ApkBuildConfig
import com.kulipai.splyra.builder.ApkBuildResult
import com.kulipai.splyra.builder.DexkitMode
import com.kulipai.splyra.builder.StandaloneApkBuilder
import com.kulipai.splyra.builder.StubTemplateInfo
import com.kulipai.splyra.builder.StubTemplateManager
import com.kulipai.splyra.project.SplyraProject
import com.kulipai.splyra.ui.components.LocalSplyraToast
import com.kyant.shapes.Capsule
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.HorizontalDivider
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.IconButton
import top.yukonga.miuix.kmp.basic.Switch
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.basic.TextButton
import top.yukonga.miuix.kmp.basic.TextField
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.basic.Check
import top.yukonga.miuix.kmp.icon.extended.Delete
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.window.WindowDialog
import java.io.FileInputStream
import java.util.Locale

@Composable
fun StandaloneBuildDialog(
    show: Boolean,
    project: SplyraProject?,
    onDismiss: () -> Unit,
) {
    if (!show || project == null) return

    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val colors = MiuixTheme.colorScheme
    val toast = LocalSplyraToast.current

    val initialConfig = remember(project.id, show) {
        StandaloneApkBuilder.loadDefaultConfig(project)
    }

    var localStubs by remember(show) {
        mutableStateOf(StubTemplateManager.listLocalStubs(context))
    }
    var isDownloadingStub by remember { mutableStateOf(false) }
    var downloadProgress by remember { mutableFloatStateOf(-1f) }
    var downloadLabel by remember { mutableStateOf("") }

    var moduleName by remember(project.id, show) { mutableStateOf(initialConfig.moduleName) }
    var applicationId by remember(project.id, show) { mutableStateOf(initialConfig.applicationId) }
    var versionName by remember(project.id, show) { mutableStateOf(initialConfig.versionName) }
    var versionCodeText by remember(project.id, show) { mutableStateOf(initialConfig.versionCode.toString()) }
    var description by remember(project.id, show) { mutableStateOf(initialConfig.description) }
    var scopesText by remember(project.id, show) { mutableStateOf(initialConfig.scopes.joinToString(", ")) }
    var dexkitMode by remember(project.id, show) { mutableStateOf(initialConfig.dexkitMode) }
    var launcherIcon by remember(project.id, show) { mutableStateOf(initialConfig.launcherIcon) }
    var debugRepl by remember(project.id, show) { mutableStateOf(initialConfig.debugRepl) }
    var sessionLog by remember(project.id, show) { mutableStateOf(initialConfig.sessionLog) }
    var staticScope by remember(project.id, show) { mutableStateOf(initialConfig.staticScope) }
    var stripCustomPage by remember(project.id, show) { mutableStateOf(initialConfig.stripCustomPage) }
    var iconPngBytes by remember(project.id, show) { mutableStateOf<ByteArray?>(null) }
    var iconName by remember(project.id, show) { mutableStateOf<String?>(null) }

    var isBuilding by remember { mutableStateOf(false) }
    var buildStageText by remember { mutableStateOf("") }
    var buildResult by remember(project.id, show) { mutableStateOf<ApkBuildResult?>(null) }
    var showAdvanced by remember(project.id, show) { mutableStateOf(false) }
    val scrollState = rememberScrollState()

    LaunchedEffect(show) {
        if (show) {
            localStubs = withContext(Dispatchers.IO) { StubTemplateManager.listLocalStubs(context) }
        }
    }

    LaunchedEffect(buildResult) {
        if (buildResult != null) {
            scrollState.animateScrollTo(0)
        }
    }

    val activeStub = localStubs.firstOrNull { it.isActive } ?: localStubs.firstOrNull()

    val importStubLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                val res = withContext(Dispatchers.IO) {
                    runCatching { StubTemplateManager.importStubFromUri(context, uri) }
                }
                res.onSuccess { info ->
                    localStubs = withContext(Dispatchers.IO) { StubTemplateManager.listLocalStubs(context) }
                    toast.success(context.getString(R.string.build_apk_stub_import_ok, info.fileName))
                }.onFailure { err ->
                    toast.error(context.getString(R.string.build_apk_stub_import_fail, err.message ?: ""))
                }
            }
        }
    }

    val pickIconLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                val loaded = withContext(Dispatchers.IO) {
                    runCatching {
                        val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                            ?: error("Cannot read image")
                        val isPng = bytes.size >= 8 &&
                            bytes[0] == 0x89.toByte() &&
                            bytes[1] == 0x50.toByte() &&
                            bytes[2] == 0x4E.toByte() &&
                            bytes[3] == 0x47.toByte()
                        require(isPng) { context.getString(R.string.build_apk_icon_png_only) }
                        bytes
                    }
                }
                loaded.onSuccess { bytes ->
                    iconPngBytes = bytes
                    iconName = uri.lastPathSegment?.substringAfterLast('/') ?: "icon.png"
                }.onFailure { err ->
                    toast.error(err.message ?: "")
                }
            }
        }
    }

    val saveApkLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("application/vnd.android.package-archive"),
    ) { uri ->
        val res = buildResult ?: return@rememberLauncherForActivityResult
        if (uri != null) {
            scope.launch {
                val saveRes = withContext(Dispatchers.IO) {
                    runCatching {
                        context.contentResolver.openOutputStream(uri)?.use { out ->
                            FileInputStream(res.apkFile).use { input -> input.copyTo(out) }
                        } ?: error("Cannot write destination")
                    }
                }
                saveRes.onSuccess {
                    toast.success(context.getString(R.string.build_apk_saved))
                }.onFailure { err ->
                    toast.error(context.getString(R.string.build_apk_save_failed, err.message ?: ""))
                }
            }
        }
    }

    fun startOnlineDownload() {
        if (isDownloadingStub) return
        isDownloadingStub = true
        downloadProgress = -1f
        downloadLabel = context.getString(R.string.build_apk_stub_checking)
        scope.launch {
            val res = withContext(Dispatchers.IO) {
                runCatching {
                    val release = StubTemplateManager.fetchLatestRemoteStub()
                    downloadLabel = context.getString(R.string.build_apk_stub_downloading, release.assetName)
                    StubTemplateManager.downloadStub(context, release) { dl, total ->
                        downloadProgress = if (total > 0L) {
                            (dl.toFloat() / total.toFloat()).coerceIn(0f, 1f)
                        } else {
                            -1f
                        }
                    }
                }
            }
            isDownloadingStub = false
            res.onSuccess { info ->
                localStubs = withContext(Dispatchers.IO) { StubTemplateManager.listLocalStubs(context) }
                toast.success(context.getString(R.string.build_apk_stub_download_ok, info.fileName))
            }.onFailure { err ->
                toast.error(context.getString(R.string.build_apk_stub_download_fail, err.message ?: ""))
            }
        }
    }

    fun startBuild() {
        val stub = activeStub
        if (stub == null) {
            toast.warning(context.getString(R.string.build_apk_need_stub))
            return
        }
        val verCode = versionCodeText.trim().toIntOrNull()?.takeIf { it > 0 } ?: 1
        val scopes = scopesText
            .split(',', '\n', ';')
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()

        val cfg = ApkBuildConfig(
            moduleName = moduleName.trim(),
            applicationId = applicationId.trim(),
            versionName = versionName.trim().ifEmpty { "1.0.0" },
            versionCode = verCode,
            description = description.trim().ifEmpty { "Splyra Module (${moduleName.trim()})" },
            author = initialConfig.author,
            scopes = scopes,
            dexkitMode = dexkitMode,
            launcherIcon = launcherIcon,
            debugRepl = debugRepl,
            sessionLog = sessionLog,
            staticScope = staticScope,
            stripCustomPage = stripCustomPage,
            iconPngBytes = iconPngBytes,
        )

        isBuilding = true
        buildResult = null
        buildStageText = context.getString(R.string.build_apk_stage_pack)
        scope.launch {
            val res = withContext(Dispatchers.IO) {
                runCatching {
                    StandaloneApkBuilder.build(
                        context = context,
                        project = project,
                        stubApk = stub.file,
                        config = cfg,
                        onStage = { stage ->
                            buildStageText = when (stage) {
                                "pack" -> context.getString(R.string.build_apk_stage_pack)
                                "patch" -> context.getString(R.string.build_apk_stage_patch)
                                else -> context.getString(R.string.build_apk_stage_sign)
                            }
                        },
                    )
                }
            }
            isBuilding = false
            res.onSuccess { built ->
                buildResult = built
                toast.success(context.getString(R.string.build_apk_success, formatApkSize(built.sizeBytes)))
            }.onFailure { err ->
                toast.error(context.getString(R.string.build_apk_failed, err.message ?: ""))
            }
        }
    }

    WindowDialog(
        show = show,
        title = stringResource(R.string.build_apk_dialog_title),
        summary = stringResource(R.string.build_apk_dialog_summary, project.name),
        onDismissRequest = { if (!isBuilding && !isDownloadingStub) onDismiss() },
    ) {
        val compactMargin = remember { DpSize(14.dp, 12.dp) }
        val dexkitSummaryRes = when (dexkitMode) {
            DexkitMode.AUTO -> R.string.build_apk_dexkit_auto
            DexkitMode.KEEP -> R.string.build_apk_dexkit_keep
            DexkitMode.STRIP -> R.string.build_apk_dexkit_strip
        }

        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 460.dp)
                    .verticalScroll(scrollState),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // 1. Stub template selector / downloader / importer
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.surfaceContainerHigh)
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = stringResource(R.string.build_apk_stub_section),
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.onSurfaceContainer,
                        )
                        if (activeStub != null) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    text = if (activeStub.source == "online") {
                                        stringResource(R.string.build_apk_stub_source_online)
                                    } else {
                                        stringResource(R.string.build_apk_stub_source_imported)
                                    },
                                    fontSize = 10.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.primary,
                                )
                                Text(
                                    text = formatApkSize(activeStub.sizeBytes),
                                    fontSize = 11.sp,
                                    color = colors.onSurfaceVariantSummary,
                                )
                            }
                        }
                    }

                    if (activeStub != null) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(7.dp)
                                    .clip(CircleShape)
                                    .background(colors.primary),
                            )
                            Text(
                                text = activeStub.fileName,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                color = colors.onSurface,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                        }
                    } else {
                        Text(
                            text = stringResource(R.string.build_apk_stub_missing),
                            fontSize = 12.sp,
                            color = colors.onSurfaceVariantSummary,
                        )
                    }

                    if (localStubs.size > 1) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            localStubs.forEach { item ->
                                Row(
                                    modifier = Modifier
                                        .clip(Capsule())
                                        .background(if (item.isActive) colors.primaryContainer else colors.surfaceContainer)
                                        .clickable(enabled = !isDownloadingStub && !isBuilding) {
                                            StubTemplateManager.setActiveStub(context, item.fileName)
                                            localStubs = StubTemplateManager.listLocalStubs(context)
                                        }
                                        .padding(start = 10.dp, end = 6.dp, top = 4.dp, bottom = 4.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    Text(
                                        text = item.fileName.removePrefix("Splyra-stub-").removeSuffix(".apk"),
                                        fontSize = 11.sp,
                                        maxLines = 1,
                                        color = if (item.isActive) colors.onPrimaryContainer else colors.onSurfaceVariantSummary,
                                    )
                                    IconButton(
                                        onClick = {
                                            StubTemplateManager.deleteStub(context, item.fileName)
                                            localStubs = StubTemplateManager.listLocalStubs(context)
                                        },
                                        minWidth = 20.dp,
                                        minHeight = 20.dp,
                                    ) {
                                        Icon(
                                            imageVector = MiuixIcons.Delete,
                                            contentDescription = stringResource(R.string.projects_delete_confirm),
                                            modifier = Modifier.size(12.dp),
                                            tint = colors.onSurfaceVariantSummary,
                                        )
                                    }
                                }
                            }
                        }
                    }

                    if (isDownloadingStub) {
                        Text(
                            text = downloadLabel,
                            fontSize = 11.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            color = colors.primary,
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(5.dp)
                                .clip(Capsule())
                                .background(colors.surfaceContainerHighest),
                        ) {
                            val frac = if (downloadProgress >= 0f) downloadProgress.coerceIn(0.05f, 1f) else 0.35f
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth(frac)
                                    .fillMaxHeight()
                                    .clip(Capsule())
                                    .background(colors.primary),
                            )
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        TextButton(
                            text = stringResource(R.string.build_apk_stub_download),
                            onClick = { startOnlineDownload() },
                            enabled = !isDownloadingStub && !isBuilding,
                            colors = ButtonDefaults.textButtonColorsPrimary(),
                            minHeight = 36.dp,
                            insideMargin = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                            modifier = Modifier.weight(1f),
                        )
                        TextButton(
                            text = stringResource(R.string.build_apk_stub_import),
                            onClick = { importStubLauncher.launch(arrayOf("application/vnd.android.package-archive", "*/*")) },
                            enabled = !isDownloadingStub && !isBuilding,
                            minHeight = 36.dp,
                            insideMargin = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                            modifier = Modifier.weight(1f),
                        )
                    }
                }

                // 2. Build result card prominently displayed right below Stub when built
                buildResult?.let { res ->
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.primaryContainer.copy(alpha = 0.45f))
                            .border(1.dp, colors.primary.copy(alpha = 0.25f), RoundedCornerShape(14.dp))
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Icon(
                                imageVector = MiuixIcons.Basic.Check,
                                contentDescription = null,
                                modifier = Modifier.size(15.dp),
                                tint = colors.primary,
                            )
                            Text(
                                text = res.apkFile.name,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.onSurface,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        Text(
                            text = stringResource(
                                R.string.build_apk_result_meta,
                                res.applicationId,
                                formatApkSize(res.sizeBytes),
                                stringResource(if (res.dexkitIncluded) R.string.build_apk_dexkit_keep else R.string.build_apk_dexkit_strip),
                            ),
                            fontSize = 11.sp,
                            color = colors.onSurfaceVariantSummary,
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            TextButton(
                                text = stringResource(R.string.build_apk_action_install),
                                onClick = {
                                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                        !context.packageManager.canRequestPackageInstalls()
                                    ) {
                                        toast.info(context.getString(R.string.build_apk_grant_install_perm))
                                        val permIntent = Intent(
                                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                            Uri.parse("package:${context.packageName}"),
                                        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                        runCatching { context.startActivity(permIntent) }
                                    } else {
                                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                            setDataAndType(res.contentUri, "application/vnd.android.package-archive")
                                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                                        }
                                        runCatching { context.startActivity(installIntent) }
                                            .onFailure { err ->
                                                toast.error(context.getString(R.string.build_apk_install_fail, err.message ?: ""))
                                            }
                                    }
                                },
                                colors = ButtonDefaults.textButtonColorsPrimary(),
                                minHeight = 34.dp,
                                insideMargin = PaddingValues(horizontal = 8.dp, vertical = 6.dp),
                                modifier = Modifier.weight(1f),
                            )
                            TextButton(
                                text = stringResource(R.string.build_apk_action_share),
                                onClick = {
                                    val shareIntent = Intent(Intent.ACTION_SEND).apply {
                                        type = "application/vnd.android.package-archive"
                                        putExtra(Intent.EXTRA_STREAM, res.contentUri)
                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    }
                                    runCatching {
                                        context.startActivity(
                                            Intent.createChooser(shareIntent, context.getString(R.string.build_apk_action_share)),
                                        )
                                    }
                                },
                                minHeight = 34.dp,
                                insideMargin = PaddingValues(horizontal = 8.dp, vertical = 6.dp),
                                modifier = Modifier.weight(1f),
                            )
                            TextButton(
                                text = stringResource(R.string.build_apk_action_save),
                                onClick = { saveApkLauncher.launch(res.apkFile.name) },
                                minHeight = 34.dp,
                                insideMargin = PaddingValues(horizontal = 8.dp, vertical = 6.dp),
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                }

                // 3. Module metadata fields (singleLine + compact uniform heights)
                TextField(
                    value = moduleName,
                    onValueChange = { moduleName = it },
                    label = stringResource(R.string.build_apk_field_name),
                    singleLine = true,
                    insideMargin = compactMargin,
                    modifier = Modifier.fillMaxWidth(),
                )
                TextField(
                    value = applicationId,
                    onValueChange = { applicationId = it },
                    label = stringResource(R.string.build_apk_field_id),
                    singleLine = true,
                    insideMargin = compactMargin,
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    TextField(
                        value = versionName,
                        onValueChange = { versionName = it },
                        label = stringResource(R.string.build_apk_field_ver),
                        singleLine = true,
                        insideMargin = compactMargin,
                        modifier = Modifier.weight(1f),
                    )
                    TextField(
                        value = versionCodeText,
                        onValueChange = { v -> versionCodeText = v.filter { it.isDigit() } },
                        label = stringResource(R.string.build_apk_field_ver_code),
                        singleLine = true,
                        insideMargin = compactMargin,
                        modifier = Modifier.weight(1f),
                    )
                }
                TextField(
                    value = description,
                    onValueChange = { description = it },
                    label = stringResource(R.string.build_apk_field_desc),
                    singleLine = true,
                    insideMargin = compactMargin,
                    modifier = Modifier.fillMaxWidth(),
                )
                TextField(
                    value = scopesText,
                    onValueChange = { scopesText = it },
                    label = stringResource(R.string.build_apk_field_scope),
                    singleLine = true,
                    insideMargin = compactMargin,
                    modifier = Modifier.fillMaxWidth(),
                )

                // 4. Collapsible advanced options card
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.surfaceContainerHigh)
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { showAdvanced = !showAdvanced }
                            .padding(vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = stringResource(R.string.build_apk_advanced_title),
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.onSurfaceContainer,
                            )
                            Text(
                                text = "DexKit: ${stringResource(dexkitSummaryRes)}" +
                                    (if (launcherIcon) " · Launcher" else "") +
                                    (if (iconName != null) " · PNG" else ""),
                                fontSize = 11.sp,
                                color = colors.onSurfaceVariantSummary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        Text(
                            text = stringResource(
                                if (showAdvanced) R.string.build_apk_advanced_collapse else R.string.build_apk_advanced_expand,
                            ),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            color = colors.primary,
                        )
                    }

                    AnimatedVisibility(visible = showAdvanced) {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(
                                text = stringResource(R.string.build_apk_dexkit_label),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.onSurfaceVariantSummary,
                            )
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                listOf(
                                    DexkitMode.AUTO to R.string.build_apk_dexkit_auto,
                                    DexkitMode.KEEP to R.string.build_apk_dexkit_keep,
                                    DexkitMode.STRIP to R.string.build_apk_dexkit_strip,
                                ).forEach { (mode, labelRes) ->
                                    val picked = dexkitMode == mode
                                    TextButton(
                                        text = stringResource(labelRes),
                                        onClick = { dexkitMode = mode },
                                        colors = if (picked) ButtonDefaults.textButtonColorsPrimary() else ButtonDefaults.textButtonColors(),
                                        minHeight = 32.dp,
                                        insideMargin = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                                        modifier = Modifier.weight(1f),
                                    )
                                }
                            }

                            BuildToggleRow(
                                label = stringResource(R.string.build_apk_opt_launcher),
                                checked = launcherIcon,
                                onCheckedChange = { launcherIcon = it },
                            )
                            BuildToggleRow(
                                label = stringResource(R.string.build_apk_opt_repl),
                                checked = debugRepl,
                                onCheckedChange = { debugRepl = it },
                            )
                            BuildToggleRow(
                                label = stringResource(R.string.build_apk_opt_log),
                                checked = sessionLog,
                                onCheckedChange = { sessionLog = it },
                            )
                            BuildToggleRow(
                                label = stringResource(R.string.build_apk_opt_static_scope),
                                checked = staticScope,
                                onCheckedChange = { staticScope = it },
                            )
                            BuildToggleRow(
                                label = stringResource(R.string.build_apk_opt_no_page),
                                checked = stripCustomPage,
                                onCheckedChange = { stripCustomPage = it },
                            )

                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(
                                    text = iconName?.let { stringResource(R.string.build_apk_icon_selected, it) }
                                        ?: stringResource(R.string.build_apk_icon_default),
                                    fontSize = 12.sp,
                                    color = colors.onSurfaceVariantSummary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    if (iconPngBytes != null) {
                                        TextButton(
                                            text = stringResource(R.string.viewer_clear),
                                            onClick = {
                                                iconPngBytes = null
                                                iconName = null
                                            },
                                            minHeight = 30.dp,
                                            insideMargin = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                                        )
                                    }
                                    TextButton(
                                        text = stringResource(R.string.build_apk_icon_pick),
                                        onClick = { pickIconLauncher.launch(arrayOf("image/png")) },
                                        minHeight = 30.dp,
                                        insideMargin = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // Pinned bottom build stage status & action bar (always visible)
            HorizontalDivider()
            if (isBuilding) {
                Text(
                    text = buildStageText,
                    fontSize = 12.sp,
                    color = colors.primary,
                )
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TextButton(
                    text = stringResource(R.string.action_close),
                    onClick = onDismiss,
                    enabled = !isBuilding && !isDownloadingStub,
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    text = if (isBuilding) {
                        stringResource(R.string.build_apk_building)
                    } else {
                        stringResource(R.string.build_apk_start)
                    },
                    onClick = { startBuild() },
                    enabled = !isBuilding && !isDownloadingStub && activeStub != null,
                    colors = ButtonDefaults.textButtonColorsPrimary(),
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

@Composable
private fun BuildToggleRow(
    label: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable { onCheckedChange(!checked) }
            .padding(vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(
            text = label,
            fontSize = 13.sp,
            color = colors.onSurface,
            modifier = Modifier.weight(1f),
        )
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
        )
    }
}

private fun formatApkSize(bytes: Long): String = when {
    bytes < 1024L -> "${bytes}B"
    bytes < 1024L * 1024L -> String.format(Locale.US, "%.1f KB", bytes / 1024f)
    else -> String.format(Locale.US, "%.2f MB", bytes / (1024f * 1024f))
}
