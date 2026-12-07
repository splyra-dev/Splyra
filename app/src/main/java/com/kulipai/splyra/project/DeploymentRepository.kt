package com.kulipai.splyra.project

import android.content.Context
import android.system.Os
import android.system.OsConstants
import com.kulipai.splyra.R
import com.kulipai.splyra.runtime.KpmBridgeController
import com.kulipai.splyra.runtime.RootAppController
import com.kulipai.splyra.settings.SplyraSettings
import com.kulipai.splyra.storage.MediaSafStorage
import io.github.libxposed.service.XposedService
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.zip.ZipInputStream

enum class DeploymentChannel(val label: String) {
    REMOTE_FILE("RemoteFile"),
    MEDIA_SAF("Android/media"),
}

data class DeployedScriptItem(
    val deploymentKey: String,
    val packageName: String,
    val isGlobalDefault: Boolean,
    val appLabel: String,
    val projectName: String?,
    val projectVersion: String?,
    val matchedLocalProjectId: String?,
    val channels: Set<DeploymentChannel>,
    val remoteFiles: List<String>,
    val mediaFiles: List<String>,
    val totalBytes: Long,
    val isBundle: Boolean,
    val hasResBundle: Boolean,
    val isPaused: Boolean,
    val lastModified: Long,
    val slotId: String? = null,
    val projectId: String? = null,
    val logEnabled: Boolean = true,
)

object DeploymentRepository {
    const val REMOTE_CONFIG_FILE = "splyra_config.json"
    const val REMOTE_KP_TOKEN_PREFIX = "splyra_kp_token_"

    private const val REMOTE_DISABLED_PREFIX = "splyra_disabled_"
    private const val REMOTE_IDX_PREFIX = "splyra_idx_"
    private const val REMOTE_PCODE_PREFIX = "splyra_pcode_"
    private const val REMOTE_PRES_PREFIX = "splyra_pres_"

    private val REMOTE_CODE_BUNDLE_REGEX = Regex("^splyra_code_(.+)\\.sly$")
    private val REMOTE_RES_BUNDLE_REGEX = Regex("^splyra_res_(.+)\\.sly$")
    private val REMOTE_RES_SHA_REGEX = Regex("^splyra_res_(.+)\\.sha256$")
    private val REMOTE_SINGLE_SCRIPT_REGEX = Regex("^splyra_([A-Za-z0-9_.-]+)\\.(luac|lua)$")
    private val REMOTE_DEFAULT_NAMES = setOf(
        "splyra_default.sly",
        "splyra_default_res.sly",
        "splyra_default_res.sha256",
        "splyra_default.lua",
        "splyra_default.luac",
    )

    private const val GLOBAL_DEFAULT_KEY = "__global_default__"

    data class IndexedProjectEntry(
        val id: String,
        val slot: String,
        val name: String,
        val version: String,
        val paused: Boolean,
        val logEnabled: Boolean,
        val hasRes: Boolean,
        val updatedAt: Long,
    )

    private class MutableGroup(
        val key: String,
        val packageName: String,
        val isGlobalDefault: Boolean,
        val slotId: String? = null,
        var projectId: String? = null,
    ) {
        val channels = linkedSetOf<DeploymentChannel>()
        val remoteFiles = mutableListOf<String>()
        val mediaFiles = mutableListOf<String>()
        var totalBytes: Long = 0L
        var isBundle: Boolean = false
        var hasResBundle: Boolean = false
        var remotePaused: Boolean = false
        var mediaPaused: Boolean = false
        var logEnabled: Boolean = true
        var manifestName: String? = null
        var manifestVersion: String? = null
        var lastModified: Long = 0L
    }

    fun listDeployments(context: Context, service: XposedService?): List<DeployedScriptItem> {
        val groups = linkedMapOf<String, MutableGroup>()

        fun legacyGroupFor(pkg: String, isDefault: Boolean = false): MutableGroup {
            val key = if (isDefault) GLOBAL_DEFAULT_KEY else "pkg:$pkg"
            return groups.getOrPut(key) {
                MutableGroup(key = key, packageName = pkg, isGlobalDefault = isDefault)
            }
        }

        fun indexedGroupFor(pkg: String, slotId: String, projectId: String?): MutableGroup {
            val key = "proj:$pkg:$slotId"
            return groups.getOrPut(key) {
                MutableGroup(
                    key = key,
                    packageName = pkg,
                    isGlobalDefault = false,
                    slotId = slotId,
                    projectId = projectId,
                )
            }
        }

        // 1. LSPosed RemoteFile 枚举
        val hasRemote = service != null && runCatching {
            (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        }.getOrDefault(false)
        if (hasRemote && service != null) {
            val remoteNames = runCatching { service.listRemoteFiles().sorted() }.getOrDefault(emptyList())
            val remoteSet = remoteNames.toHashSet()
            val disabledPkgs = HashSet<String>()
            for (name in remoteNames) {
                if (name.startsWith(REMOTE_DISABLED_PREFIX)) {
                    val pkg = name.removePrefix(REMOTE_DISABLED_PREFIX).trim()
                    if (pkg.isNotEmpty()) disabledPkgs.add(pkg)
                }
            }

            // 1a. 多项目索引 (splyra_idx_<pkg>.json)
            for (name in remoteNames) {
                if (!name.startsWith(REMOTE_IDX_PREFIX) || !name.endsWith(".json")) continue
                val pkg = name.removePrefix(REMOTE_IDX_PREFIX).removeSuffix(".json")
                if (pkg.isBlank()) continue
                val idxSize = readRemoteSize(service, name)
                if (idxSize == 0L) {
                    runCatching { service.deleteRemoteFile(name) }
                    continue
                }
                val entries = parseIndexedEntries(readRemoteText(service, name))
                for (entry in entries) {
                    val codeName = "${REMOTE_PCODE_PREFIX}${pkg}__${entry.slot}.sly"
                    val resName = "${REMOTE_PRES_PREFIX}${pkg}__${entry.slot}.sly"
                    if (codeName !in remoteSet) continue
                    val codeSize = readRemoteSize(service, codeName)
                    if (codeSize == 0L) continue
                    val grp = indexedGroupFor(pkg, entry.slot, entry.id.ifBlank { null })
                    grp.channels.add(DeploymentChannel.REMOTE_FILE)
                    grp.remoteFiles.add(codeName)
                    if (codeSize > 0L) grp.totalBytes += codeSize
                    if (resName in remoteSet) {
                        grp.remoteFiles.add(resName)
                        val resSize = readRemoteSize(service, resName)
                        if (resSize > 0L) grp.totalBytes += resSize
                        grp.hasResBundle = true
                    } else if (entry.hasRes) {
                        grp.hasResBundle = true
                    }
                    grp.isBundle = true
                    grp.remotePaused = entry.paused
                    grp.logEnabled = entry.logEnabled
                    if (grp.manifestName == null && entry.name.isNotBlank()) grp.manifestName = entry.name
                    if (grp.manifestVersion == null && entry.version.isNotBlank()) grp.manifestVersion = entry.version
                    if (entry.updatedAt > grp.lastModified) grp.lastModified = entry.updatedAt
                }
            }

            // 1b. 兼容旧版单槽位 / CLI / 全局默认脚本
            for (name in remoteNames) {
                if (!name.startsWith("splyra_") ||
                    name.startsWith(REMOTE_DISABLED_PREFIX) ||
                    name == REMOTE_CONFIG_FILE ||
                    name.startsWith(REMOTE_KP_TOKEN_PREFIX) ||
                    name.startsWith(REMOTE_IDX_PREFIX) ||
                    name.startsWith(REMOTE_PCODE_PREFIX) ||
                    name.startsWith(REMOTE_PRES_PREFIX)
                ) {
                    continue
                }

                val defaultMatch = name in REMOTE_DEFAULT_NAMES
                val codeMatch = REMOTE_CODE_BUNDLE_REGEX.matchEntire(name)
                val resMatch = REMOTE_RES_BUNDLE_REGEX.matchEntire(name)
                val shaMatch = REMOTE_RES_SHA_REGEX.matchEntire(name)
                val singleMatch = REMOTE_SINGLE_SCRIPT_REGEX.matchEntire(name)

                if (!defaultMatch && codeMatch == null && resMatch == null && shaMatch == null && singleMatch == null) {
                    continue
                }

                val size = readRemoteSize(service, name)
                if (size == 0L) {
                    if (name.endsWith(".sly") || name.endsWith(".luac") || name.endsWith(".sha256")) {
                        runCatching { service.deleteRemoteFile(name) }
                    }
                    continue
                }

                val grp = when {
                    defaultMatch -> legacyGroupFor("全局默认脚本", isDefault = true)
                    codeMatch != null -> legacyGroupFor(codeMatch.groupValues[1])
                    resMatch != null -> legacyGroupFor(resMatch.groupValues[1])
                    shaMatch != null -> legacyGroupFor(shaMatch.groupValues[1])
                    singleMatch != null -> legacyGroupFor(singleMatch.groupValues[1])
                    else -> continue
                }

                grp.channels.add(DeploymentChannel.REMOTE_FILE)
                grp.remoteFiles.add(name)
                if (size > 0L) grp.totalBytes += size
                if (codeMatch != null || name == "splyra_default.sly") {
                    grp.isBundle = true
                    readManifestFromRemoteZip(service, name)?.let { (mName, mVer) ->
                        if (grp.manifestName == null) grp.manifestName = mName
                        if (grp.manifestVersion == null) grp.manifestVersion = mVer
                    }
                }
                if (resMatch != null || name == "splyra_default_res.sly") {
                    grp.hasResBundle = true
                    grp.isBundle = true
                }
            }

            for ((_, grp) in groups) {
                if (grp.slotId == null && !grp.isGlobalDefault && grp.packageName in disabledPkgs && DeploymentChannel.REMOTE_FILE in grp.channels) {
                    grp.remotePaused = true
                }
            }
        }

        // 2. Android/media SAF 枚举
        val mediaPackages = MediaSafStorage.listDeployedPackages(context)
        for (mp in mediaPackages) {
            // 2a. 多项目索引 (index.json + pcode_<slot>.sly)
            val entries = parseIndexedEntries(mp.indexJsonText)
            for (entry in entries) {
                val codeName = "pcode_${entry.slot}.sly"
                val resName = "pres_${entry.slot}.sly"
                val codeFile = mp.extraFiles[codeName] ?: continue
                val grp = indexedGroupFor(mp.packageName, entry.slot, entry.id.ifBlank { null })
                grp.channels.add(DeploymentChannel.MEDIA_SAF)
                grp.mediaFiles.add(codeName)
                grp.totalBytes += codeFile.sizeBytes
                val resFile = mp.extraFiles[resName]
                if (resFile != null) {
                    grp.mediaFiles.add(resName)
                    grp.totalBytes += resFile.sizeBytes
                    grp.hasResBundle = true
                } else if (entry.hasRes) {
                    grp.hasResBundle = true
                }
                grp.isBundle = true
                grp.mediaPaused = entry.paused
                if (DeploymentChannel.REMOTE_FILE !in grp.channels) {
                    grp.logEnabled = entry.logEnabled
                } else {
                    grp.logEnabled = grp.logEnabled && entry.logEnabled
                }
                if (grp.manifestName == null && entry.name.isNotBlank()) grp.manifestName = entry.name
                if (grp.manifestVersion == null && entry.version.isNotBlank()) grp.manifestVersion = entry.version
                val bestTime = maxOf(entry.updatedAt, codeFile.lastModified, resFile?.lastModified ?: 0L)
                if (bestTime > grp.lastModified) grp.lastModified = bestTime
            }

            // 2b. 旧版单槽位 (code.sly / script.lua)
            if (mp.files.isNotEmpty()) {
                val grp = legacyGroupFor(mp.packageName)
                grp.channels.add(DeploymentChannel.MEDIA_SAF)
                for (f in mp.files) {
                    grp.mediaFiles.add(f.name)
                    if (f.name == "code.sly") grp.isBundle = true
                    if (f.name == "res.sly") {
                        grp.hasResBundle = true
                        grp.isBundle = true
                    }
                }
                grp.totalBytes += mp.totalBytes
                grp.mediaPaused = mp.disabled
                if (grp.manifestName == null) grp.manifestName = mp.manifestName
                if (grp.manifestVersion == null) grp.manifestVersion = mp.manifestVersion
                if (mp.lastModified > grp.lastModified) grp.lastModified = mp.lastModified
            }
        }

        // 3. 关联本地项目与宿主应用名称
        val localProjects = ProjectRepository.listProjects(context)
        val pm = context.packageManager

        return groups.values
            .filter { it.remoteFiles.isNotEmpty() || it.mediaFiles.isNotEmpty() }
            .map { grp ->
                val localMatch = when {
                    grp.isGlobalDefault -> null
                    grp.slotId != null ->
                        localProjects.firstOrNull { grp.projectId != null && it.id == grp.projectId }
                            ?: localProjects.firstOrNull {
                                it.targetPackage == grp.packageName &&
                                    ProjectRepository.sanitizeSlotId(it.id) == grp.slotId
                            }
                    else ->
                        localProjects.firstOrNull {
                            it.targetPackage == grp.packageName &&
                                (grp.manifestName == null || it.name == grp.manifestName)
                        } ?: localProjects.firstOrNull { it.targetPackage == grp.packageName }
                }

                val appLabel = if (grp.isGlobalDefault) {
                    context.getString(R.string.deploy_default_script)
                } else {
                    runCatching {
                        val info = pm.getApplicationInfo(grp.packageName, 0)
                        pm.getApplicationLabel(info).toString()
                    }.getOrNull()?.takeIf { it.isNotBlank() } ?: grp.packageName
                }

                val paused = if (grp.isGlobalDefault) {
                    false
                } else {
                    val remoteActivePaused = DeploymentChannel.REMOTE_FILE in grp.channels && grp.remotePaused
                    val mediaActivePaused = DeploymentChannel.MEDIA_SAF in grp.channels && grp.mediaPaused
                    when {
                        DeploymentChannel.REMOTE_FILE in grp.channels && DeploymentChannel.MEDIA_SAF in grp.channels ->
                            grp.remotePaused || grp.mediaPaused
                        else -> remoteActivePaused || mediaActivePaused
                    }
                }

                DeployedScriptItem(
                    deploymentKey = grp.key,
                    packageName = grp.packageName,
                    isGlobalDefault = grp.isGlobalDefault,
                    appLabel = appLabel,
                    projectName = grp.manifestName ?: localMatch?.name,
                    projectVersion = grp.manifestVersion ?: localMatch?.version,
                    matchedLocalProjectId = localMatch?.id,
                    channels = grp.channels.toSet(),
                    remoteFiles = grp.remoteFiles.toList(),
                    mediaFiles = grp.mediaFiles.toList(),
                    totalBytes = grp.totalBytes,
                    isBundle = grp.isBundle,
                    hasResBundle = grp.hasResBundle,
                    isPaused = paused,
                    lastModified = grp.lastModified,
                    slotId = grp.slotId,
                    projectId = grp.projectId,
                    logEnabled = grp.logEnabled,
                )
            }
            .sortedWith(
                compareBy<DeployedScriptItem>(
                    { it.isGlobalDefault },
                    { it.appLabel.lowercase() },
                    { it.packageName },
                    { it.projectName?.lowercase() ?: "" },
                    { it.slotId ?: "" },
                ),
            )
    }

    fun setPaused(
        context: Context,
        service: XposedService?,
        item: DeployedScriptItem,
        paused: Boolean,
    ): Boolean {
        if (item.isGlobalDefault || item.packageName.isBlank()) return false
        var allOk = true
        val hasRemote = service != null && runCatching {
            (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        }.getOrDefault(false)

        if (item.slotId != null) {
            val maxLog = SplyraSettings.current(context).maxLogFiles
            if (DeploymentChannel.REMOTE_FILE in item.channels && hasRemote && service != null) {
                val idxName = "$REMOTE_IDX_PREFIX${item.packageName}.json"
                val ok = updateRemoteIndexSlot(service, idxName, item.slotId, maxLog) { obj ->
                    obj.put("paused", paused)
                    obj.put("updatedAt", System.currentTimeMillis())
                }
                if (!ok) allOk = false
            }
            if (DeploymentChannel.MEDIA_SAF in item.channels) {
                val ok = updateMediaIndexSlot(context, item.packageName, item.slotId, maxLog) { obj ->
                    obj.put("paused", paused)
                    obj.put("updatedAt", System.currentTimeMillis())
                }
                if (!ok) allOk = false
            }
            if (!item.isGlobalDefault) {
                syncKernelTokenForPackage(context, service, item.packageName, resumeRequested = !paused)
            }
            return allOk
        }

        if (DeploymentChannel.REMOTE_FILE in item.channels && hasRemote && service != null) {
            val marker = "$REMOTE_DISABLED_PREFIX${item.packageName}"
            val ok = if (paused) {
                runCatching {
                    writeRemoteMarker(service, marker, "1\n".toByteArray(Charsets.UTF_8))
                    true
                }.getOrDefault(false)
            } else {
                runCatching {
                    service.deleteRemoteFile(marker)
                    true
                }.getOrDefault(false)
            }
            if (!ok) allOk = false
        }

        if (DeploymentChannel.MEDIA_SAF in item.channels) {
            if (!MediaSafStorage.setPackageDisabled(context, item.packageName, paused)) {
                allOk = false
            }
        }
        if (!item.isGlobalDefault) {
            syncKernelTokenForPackage(context, service, item.packageName, resumeRequested = !paused)
        }
        return allOk
    }

    fun setLogEnabled(
        context: Context,
        service: XposedService?,
        item: DeployedScriptItem,
        enabled: Boolean,
    ): Boolean {
        val slot = item.slotId ?: return false
        if (item.packageName.isBlank()) return false
        var anyOk = true
        val maxLog = SplyraSettings.current(context).maxLogFiles
        val hasRemote = service != null && runCatching {
            (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        }.getOrDefault(false)

        if (DeploymentChannel.REMOTE_FILE in item.channels && hasRemote && service != null) {
            val idxName = "$REMOTE_IDX_PREFIX${item.packageName}.json"
            if (!updateRemoteIndexSlot(service, idxName, slot, maxLog) { obj ->
                    obj.put("logEnabled", enabled)
                }
            ) {
                anyOk = false
            }
        }
        if (DeploymentChannel.MEDIA_SAF in item.channels) {
            if (!updateMediaIndexSlot(context, item.packageName, slot, maxLog) { obj ->
                    obj.put("logEnabled", enabled)
                }
            ) {
                anyOk = false
            }
        }
        return anyOk
    }

    fun setLogEnabledForProject(
        context: Context,
        service: XposedService?,
        project: SplyraProject,
        enabled: Boolean,
    ) {
        val pkg = project.targetPackage.trim()
        if (pkg.isEmpty()) return
        val slot = ProjectRepository.sanitizeSlotId(project.id)
        val maxLog = SplyraSettings.current(context).maxLogFiles
        val hasRemote = service != null && runCatching {
            (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        }.getOrDefault(false)

        if (hasRemote && service != null) {
            val idxName = "$REMOTE_IDX_PREFIX$pkg.json"
            if (readRemoteText(service, idxName) != null) {
                updateRemoteIndexSlot(service, idxName, slot, maxLog) { obj ->
                    obj.put("logEnabled", enabled)
                }
            }
        }
        if (MediaSafStorage.getAuthorizedTreeUri(context) != null &&
            MediaSafStorage.readPackageFileBytes(context, pkg, "index.json") != null
        ) {
            updateMediaIndexSlot(context, pkg, slot, maxLog) { obj ->
                obj.put("logEnabled", enabled)
            }
        }
    }

    fun removeDeployment(
        context: Context,
        service: XposedService?,
        item: DeployedScriptItem,
    ): Boolean {
        var removed = false
        val hasRemote = service != null && runCatching {
            (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        }.getOrDefault(false)

        if (item.slotId != null && !item.isGlobalDefault) {
            if (hasRemote && service != null) {
                for (name in item.remoteFiles.distinct()) {
                    if (runCatching { service.deleteRemoteFile(name) }.getOrDefault(false)) {
                        removed = true
                    }
                }
                val idxName = "$REMOTE_IDX_PREFIX${item.packageName}.json"
                if (removeRemoteIndexSlot(service, idxName, item.slotId, SplyraSettings.current(context).maxLogFiles)) {
                    removed = true
                }
            }
            if (DeploymentChannel.MEDIA_SAF in item.channels) {
                for (name in item.mediaFiles.distinct()) {
                    if (MediaSafStorage.deletePackageFile(context, item.packageName, name)) {
                        removed = true
                    }
                }
                if (removeMediaIndexSlot(context, item.packageName, item.slotId, SplyraSettings.current(context).maxLogFiles)) {
                    removed = true
                }
            }
            if (!hasRemainingActiveDeployments(context, service, item.packageName)) {
                revokeAndDeleteKernelToken(context, service, item.packageName)
            }
            return removed
        }

        if (hasRemote && service != null) {
            val names = if (item.isGlobalDefault) {
                item.remoteFiles
            } else {
                item.remoteFiles + "$REMOTE_DISABLED_PREFIX${item.packageName}"
            }
            for (name in names.distinct()) {
                if (runCatching { service.deleteRemoteFile(name) }.getOrDefault(false)) {
                    removed = true
                }
            }
        }

        if (!item.isGlobalDefault && DeploymentChannel.MEDIA_SAF in item.channels) {
            val targets = (item.mediaFiles + ".disabled").distinct()
            for (name in targets) {
                if (MediaSafStorage.deletePackageFile(context, item.packageName, name)) {
                    removed = true
                }
            }
        }
        if (!item.isGlobalDefault && !hasRemainingActiveDeployments(context, service, item.packageName)) {
            revokeAndDeleteKernelToken(context, service, item.packageName)
        }
        return removed
    }

    fun removeDeploymentsForProjects(
        context: Context,
        service: XposedService?,
        projects: List<SplyraProject>,
    ): Int {
        if (projects.isEmpty()) return 0
        val current = listDeployments(context, service)
        var removedCount = 0
        for (item in current) {
            if (item.isGlobalDefault) continue
            val matched = projects.any { p ->
                val pSlot = ProjectRepository.sanitizeSlotId(p.id)
                when {
                    item.slotId != null ->
                        item.projectId == p.id ||
                            (item.packageName == p.targetPackage && item.slotId == pSlot)
                    else ->
                        p.targetPackage.isNotBlank() &&
                            item.packageName == p.targetPackage &&
                            (item.matchedLocalProjectId == p.id || item.projectName == p.name)
                }
            }
            if (matched && removeDeployment(context, service, item)) {
                removedCount++
            }
        }
        return removedCount
    }

    fun clearAllDeployments(context: Context, service: XposedService?): Int {
        val current = listDeployments(context, service)
        var cleared = 0
        for (item in current) {
            if (removeDeployment(context, service, item)) {
                cleared++
            }
        }
        val hasRemote = service != null && runCatching {
            (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        }.getOrDefault(false)
        if (hasRemote && service != null) {
            val remoteNames = runCatching { service.listRemoteFiles().toList() }.getOrDefault(emptyList())
            for (name in remoteNames) {
                if (name.startsWith(REMOTE_KP_TOKEN_PREFIX)) {
                    runCatching { service.deleteRemoteFile(name) }
                }
            }
        }
        runCatching { KpmBridgeController.clearAll(context) }
        return cleared
    }

    fun extractTargetPackageFromRemoteName(name: String): String? {
        val clean = name.trim()
        if (clean.isEmpty() || clean in REMOTE_DEFAULT_NAMES || clean == REMOTE_CONFIG_FILE) {
            return null
        }
        if (clean.startsWith(REMOTE_KP_TOKEN_PREFIX) ||
            clean.startsWith(REMOTE_DISABLED_PREFIX) ||
            clean.startsWith(REMOTE_IDX_PREFIX) ||
            clean.startsWith(REMOTE_PCODE_PREFIX) ||
            clean.startsWith(REMOTE_PRES_PREFIX) ||
            clean.startsWith("splyra_res_") ||
            clean.startsWith("splyra_default")
        ) {
            return null
        }
        REMOTE_CODE_BUNDLE_REGEX.matchEntire(clean)?.let { m ->
            val pkg = m.groupValues[1].trim()
            return pkg.takeIf { it.isNotEmpty() && it != "default" }
        }
        REMOTE_SINGLE_SCRIPT_REGEX.matchEntire(clean)?.let { m ->
            val pkg = m.groupValues[1].trim()
            val excludedPrefix = pkg.startsWith("code_") ||
                pkg.startsWith("res_") ||
                pkg.startsWith("idx_") ||
                pkg.startsWith("disabled_") ||
                pkg.startsWith("kp_token_") ||
                pkg.startsWith("pcode_") ||
                pkg.startsWith("pres_")
            return pkg.takeIf { it.isNotEmpty() && it != "default" && !excludedPrefix }
        }
        return null
    }

    fun grantAndStoreKernelToken(
        context: Context,
        service: XposedService?,
        pkg: String,
    ): Boolean {
        val cleanPkg = pkg.trim()
        if (cleanPkg.isEmpty()) return false
        SplyraSettings.init(context)
        if (!RootAppController.isAvailable()) {
            RootAppController.syncPrivilegeController(context)
        }
        if (!RootAppController.isAvailable()) return false
        val hasRemote = service != null && runCatching {
            (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        }.getOrDefault(false)
        if (!hasRemote || service == null) return false

        val token = runCatching { KpmBridgeController.grantPackage(context, cleanPkg) }.getOrNull()
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: return false

        return runCatching {
            writeRemoteMarker(service, "$REMOTE_KP_TOKEN_PREFIX$cleanPkg", token.toByteArray(Charsets.UTF_8))
            true
        }.getOrDefault(false)
    }

    fun revokeAndDeleteKernelToken(
        context: Context,
        service: XposedService?,
        pkg: String,
    ) {
        val cleanPkg = pkg.trim()
        if (cleanPkg.isEmpty()) return
        val hasRemote = service != null && runCatching {
            (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        }.getOrDefault(false)
        if (hasRemote && service != null) {
            runCatching { service.deleteRemoteFile("$REMOTE_KP_TOKEN_PREFIX$cleanPkg") }
        }
        if (RootAppController.isAvailable()) {
            runCatching { KpmBridgeController.revokePackage(context, cleanPkg) }
        }
    }

    private fun hasRemainingActiveDeployments(
        context: Context,
        service: XposedService?,
        pkg: String,
    ): Boolean {
        val cleanPkg = pkg.trim()
        if (cleanPkg.isEmpty()) return false
        return listDeployments(context, service).any {
            !it.isGlobalDefault && it.packageName == cleanPkg && !it.isPaused
        }
    }

    private fun syncKernelTokenForPackage(
        context: Context,
        service: XposedService?,
        pkg: String,
        resumeRequested: Boolean,
    ) {
        if (resumeRequested) {
            runCatching { grantAndStoreKernelToken(context, service, pkg) }
        } else if (!hasRemainingActiveDeployments(context, service, pkg)) {
            revokeAndDeleteKernelToken(context, service, pkg)
        }
    }

    fun syncRuntimeConfig(context: Context, service: XposedService?) {
        val maxLogFiles = SplyraSettings.current(context).maxLogFiles
        val hasRemote = service != null && runCatching {
            (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        }.getOrDefault(false)

        if (hasRemote && service != null) {
            runCatching {
                writeRemoteMarker(service, REMOTE_CONFIG_FILE, buildGlobalConfigJson(maxLogFiles).toByteArray(Charsets.UTF_8))
                val remoteNames = service.listRemoteFiles()
                for (name in remoteNames) {
                    if (!name.startsWith(REMOTE_IDX_PREFIX) || !name.endsWith(".json")) continue
                    val raw = readRemoteText(service, name) ?: continue
                    val obj = runCatching { JSONObject(raw) }.getOrNull() ?: continue
                    obj.put("version", 1)
                    obj.put("maxLogFiles", maxLogFiles)
                    writeRemoteMarker(service, name, (obj.toString(2) + "\n").toByteArray(Charsets.UTF_8))
                }
            }
        }

        if (MediaSafStorage.getAuthorizedTreeUri(context) != null) {
            val mediaPkgs = MediaSafStorage.listDeployedPackages(context)
            for (mp in mediaPkgs) {
                val raw = mp.indexJsonText ?: continue
                val obj = runCatching { JSONObject(raw) }.getOrNull() ?: continue
                obj.put("version", 1)
                obj.put("maxLogFiles", maxLogFiles)
                MediaSafStorage.writePackageFile(
                    context,
                    mp.packageName,
                    "index.json",
                    (obj.toString(2) + "\n").toByteArray(Charsets.UTF_8),
                )
            }
        }
    }

    internal fun buildGlobalConfigJson(maxLogFiles: Int): String =
        JSONObject().apply {
            put("version", 1)
            put("maxLogFiles", maxLogFiles.coerceIn(0, 10000))
        }.toString(2) + "\n"

    internal fun upsertIndexedProjectJson(
        existingRaw: String?,
        entry: IndexedProjectEntry,
        maxLogFiles: Int,
    ): String {
        val root = runCatching {
            if (!existingRaw.isNullOrBlank()) JSONObject(existingRaw) else JSONObject()
        }.getOrElse { JSONObject() }
        root.put("version", 1)
        root.put("maxLogFiles", maxLogFiles.coerceIn(0, 10000))

        val oldArr = root.optJSONArray("projects") ?: JSONArray()
        val newArr = JSONArray()
        for (i in 0 until oldArr.length()) {
            val item = oldArr.optJSONObject(i) ?: continue
            if (item.optString("slot") != entry.slot) {
                newArr.put(item)
            }
        }
        newArr.put(
            JSONObject().apply {
                put("id", entry.id)
                put("slot", entry.slot)
                put("name", entry.name)
                put("version", entry.version)
                put("paused", entry.paused)
                put("logEnabled", entry.logEnabled)
                put("hasRes", entry.hasRes)
                put("updatedAt", entry.updatedAt)
            },
        )
        root.put("projects", newArr)
        return root.toString(2) + "\n"
    }

    private fun remoteFileExists(service: XposedService, name: String): Boolean =
        runCatching { name in service.listRemoteFiles() }.getOrDefault(false)

    internal fun readRemoteText(service: XposedService, name: String): String? {
        if (!remoteFileExists(service, name)) return null
        return runCatching {
            service.openRemoteFile(name).use { pfd ->
                if (pfd.statSize == 0L) return null
                val bytes = FileInputStream(pfd.fileDescriptor).use { it.readBytes() }
                if (bytes.isEmpty()) null else bytes.toString(Charsets.UTF_8)
            }
        }.getOrNull()
    }

    internal fun readManifestFromRemoteZip(service: XposedService, name: String): Pair<String?, String?>? {
        if (!remoteFileExists(service, name)) return null
        return runCatching {
            service.openRemoteFile(name).use { pfd ->
                if (pfd.statSize == 0L) return null
                FileInputStream(pfd.fileDescriptor).use { raw ->
                    ZipInputStream(raw).use { zis ->
                        var entry = zis.nextEntry
                        while (entry != null) {
                            if (entry.name == "splyra.json") {
                                val json = JSONObject(zis.readBytes().toString(Charsets.UTF_8))
                                val mName = json.optString("name", "").trim().ifBlank { null }
                                val mVer = json.optString("version", "").trim().ifBlank { null }
                                return mName to mVer
                            }
                            zis.closeEntry()
                            entry = zis.nextEntry
                        }
                    }
                }
            }
            null
        }.getOrNull()
    }

    internal fun readManifestFromZipBytes(bytes: ByteArray): Pair<String?, String?>? {
        return runCatching {
            ByteArrayInputStream(bytes).use { raw ->
                ZipInputStream(raw).use { zis ->
                    var entry = zis.nextEntry
                    while (entry != null) {
                        if (entry.name == "splyra.json") {
                            val json = JSONObject(zis.readBytes().toString(Charsets.UTF_8))
                            val mName = json.optString("name", "").trim().ifBlank { null }
                            val mVer = json.optString("version", "").trim().ifBlank { null }
                            return mName to mVer
                        }
                        zis.closeEntry()
                        entry = zis.nextEntry
                    }
                }
            }
            null
        }.getOrNull()
    }

    private fun parseIndexedEntries(rawJson: String?): List<IndexedProjectEntry> {
        if (rawJson.isNullOrBlank()) return emptyList()
        return runCatching {
            val root = JSONObject(rawJson)
            val arr = root.optJSONArray("projects") ?: return emptyList()
            val out = ArrayList<IndexedProjectEntry>(arr.length())
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val slot = obj.optString("slot", "").trim()
                if (slot.isEmpty()) continue
                out.add(
                    IndexedProjectEntry(
                        id = obj.optString("id", slot),
                        slot = slot,
                        name = obj.optString("name", slot),
                        version = obj.optString("version", ""),
                        paused = obj.optBoolean("paused", false),
                        logEnabled = obj.optBoolean("logEnabled", true),
                        hasRes = obj.optBoolean("hasRes", false),
                        updatedAt = obj.optLong("updatedAt", 0L),
                    ),
                )
            }
            out
        }.getOrDefault(emptyList())
    }

    private fun updateRemoteIndexSlot(
        service: XposedService,
        idxName: String,
        slotId: String,
        maxLogFiles: Int,
        mutator: (JSONObject) -> Unit,
    ): Boolean {
        val raw = readRemoteText(service, idxName) ?: return false
        val root = runCatching { JSONObject(raw) }.getOrNull() ?: return false
        val arr = root.optJSONArray("projects") ?: return false
        var matched = false
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            if (obj.optString("slot") == slotId) {
                mutator(obj)
                matched = true
            }
        }
        if (!matched) return false
        root.put("version", 1)
        root.put("maxLogFiles", maxLogFiles.coerceIn(0, 10000))
        return runCatching {
            writeRemoteMarker(service, idxName, (root.toString(2) + "\n").toByteArray(Charsets.UTF_8))
            true
        }.getOrDefault(false)
    }

    private fun updateMediaIndexSlot(
        context: Context,
        pkg: String,
        slotId: String,
        maxLogFiles: Int,
        mutator: (JSONObject) -> Unit,
    ): Boolean {
        val raw = MediaSafStorage.readPackageFileBytes(context, pkg, "index.json")?.toString(Charsets.UTF_8) ?: return false
        val root = runCatching { JSONObject(raw) }.getOrNull() ?: return false
        val arr = root.optJSONArray("projects") ?: return false
        var matched = false
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            if (obj.optString("slot") == slotId) {
                mutator(obj)
                matched = true
            }
        }
        if (!matched) return false
        root.put("version", 1)
        root.put("maxLogFiles", maxLogFiles.coerceIn(0, 10000))
        return MediaSafStorage.writePackageFile(
            context,
            pkg,
            "index.json",
            (root.toString(2) + "\n").toByteArray(Charsets.UTF_8),
        )
    }

    private fun removeRemoteIndexSlot(
        service: XposedService,
        idxName: String,
        slotId: String,
        maxLogFiles: Int,
    ): Boolean {
        val raw = readRemoteText(service, idxName) ?: return false
        val root = runCatching { JSONObject(raw) }.getOrNull() ?: return false
        val arr = root.optJSONArray("projects") ?: return false
        val kept = JSONArray()
        var removed = false
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            if (obj.optString("slot") == slotId) {
                removed = true
            } else {
                kept.put(obj)
            }
        }
        if (!removed) return false
        if (kept.length() == 0) {
            return runCatching { service.deleteRemoteFile(idxName) }.getOrDefault(false)
        }
        root.put("version", 1)
        root.put("maxLogFiles", maxLogFiles.coerceIn(0, 10000))
        root.put("projects", kept)
        return runCatching {
            writeRemoteMarker(service, idxName, (root.toString(2) + "\n").toByteArray(Charsets.UTF_8))
            true
        }.getOrDefault(false)
    }

    private fun removeMediaIndexSlot(
        context: Context,
        pkg: String,
        slotId: String,
        maxLogFiles: Int,
    ): Boolean {
        val raw = MediaSafStorage.readPackageFileBytes(context, pkg, "index.json")?.toString(Charsets.UTF_8) ?: return false
        val root = runCatching { JSONObject(raw) }.getOrNull() ?: return false
        val arr = root.optJSONArray("projects") ?: return false
        val kept = JSONArray()
        var removed = false
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            if (obj.optString("slot") == slotId) {
                removed = true
            } else {
                kept.put(obj)
            }
        }
        if (!removed) return false
        if (kept.length() == 0) {
            return MediaSafStorage.deletePackageFile(context, pkg, "index.json")
        }
        root.put("version", 1)
        root.put("maxLogFiles", maxLogFiles.coerceIn(0, 10000))
        root.put("projects", kept)
        return MediaSafStorage.writePackageFile(
            context,
            pkg,
            "index.json",
            (root.toString(2) + "\n").toByteArray(Charsets.UTF_8),
        )
    }

    private fun readRemoteSize(service: XposedService, name: String): Long =
        runCatching { service.openRemoteFile(name).use { it.statSize } }.getOrDefault(0L)

    private fun writeRemoteMarker(service: XposedService, name: String, data: ByteArray) {
        service.openRemoteFile(name).use { pfd ->
            Os.ftruncate(pfd.fileDescriptor, 0L)
            Os.lseek(pfd.fileDescriptor, 0L, OsConstants.SEEK_SET)
            FileOutputStream(pfd.fileDescriptor).use { fos ->
                fos.write(data)
                fos.flush()
            }
        }
    }
}
