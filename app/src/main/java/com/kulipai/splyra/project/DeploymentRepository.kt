package com.kulipai.splyra.project

import android.content.Context
import android.system.Os
import android.system.OsConstants
import com.kulipai.splyra.R
import com.kulipai.splyra.storage.MediaSafStorage
import io.github.libxposed.service.XposedService
import org.json.JSONObject
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.zip.ZipInputStream

enum class DeploymentChannel(val label: String) {
    REMOTE_FILE("RemoteFile"),
    MEDIA_SAF("Android/media"),
}

data class DeployedScriptItem(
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
)

object DeploymentRepository {
    private val REMOTE_DISABLED_PREFIX = "splyra_disabled_"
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

    private class MutableGroup(
        val key: String,
        val packageName: String,
        val isGlobalDefault: Boolean,
    ) {
        val channels = linkedSetOf<DeploymentChannel>()
        val remoteFiles = mutableListOf<String>()
        val mediaFiles = mutableListOf<String>()
        var totalBytes: Long = 0L
        var isBundle: Boolean = false
        var hasResBundle: Boolean = false
        var remotePaused: Boolean = false
        var mediaPaused: Boolean = false
        var manifestName: String? = null
        var manifestVersion: String? = null
        var lastModified: Long = 0L
    }

    fun listDeployments(context: Context, service: XposedService?): List<DeployedScriptItem> {
        val groups = linkedMapOf<String, MutableGroup>()

        fun groupFor(pkg: String, isDefault: Boolean = false): MutableGroup {
            val key = if (isDefault) GLOBAL_DEFAULT_KEY else pkg
            return groups.getOrPut(key) {
                MutableGroup(key = key, packageName = pkg, isGlobalDefault = isDefault)
            }
        }

        // 1. LSPosed RemoteFile 枚举
        val hasRemote = service != null && runCatching {
            (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
        }.getOrDefault(false)
        if (hasRemote && service != null) {
            val remoteNames = runCatching { service.listRemoteFiles().sorted() }.getOrDefault(emptyList())
            val disabledPkgs = HashSet<String>()
            for (name in remoteNames) {
                if (name.startsWith(REMOTE_DISABLED_PREFIX)) {
                    val pkg = name.removePrefix(REMOTE_DISABLED_PREFIX).trim()
                    if (pkg.isNotEmpty()) disabledPkgs.add(pkg)
                }
            }

            for (name in remoteNames) {
                if (!name.startsWith("splyra_") || name.startsWith(REMOTE_DISABLED_PREFIX)) continue

                val defaultMatch = name in REMOTE_DEFAULT_NAMES
                val codeMatch = REMOTE_CODE_BUNDLE_REGEX.matchEntire(name)
                val resMatch = REMOTE_RES_BUNDLE_REGEX.matchEntire(name)
                val shaMatch = REMOTE_RES_SHA_REGEX.matchEntire(name)
                val singleMatch = REMOTE_SINGLE_SCRIPT_REGEX.matchEntire(name)

                val grp = when {
                    defaultMatch -> groupFor("全局默认脚本", isDefault = true)
                    codeMatch != null -> groupFor(codeMatch.groupValues[1])
                    resMatch != null -> groupFor(resMatch.groupValues[1])
                    shaMatch != null -> groupFor(shaMatch.groupValues[1])
                    singleMatch != null -> groupFor(singleMatch.groupValues[1])
                    else -> continue
                }

                grp.channels.add(DeploymentChannel.REMOTE_FILE)
                grp.remoteFiles.add(name)
                val size = readRemoteSize(service, name)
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
                if (!grp.isGlobalDefault && grp.packageName in disabledPkgs && DeploymentChannel.REMOTE_FILE in grp.channels) {
                    grp.remotePaused = true
                }
            }
        }

        // 2. Android/media SAF 枚举
        val mediaPackages = MediaSafStorage.listDeployedPackages(context)
        for (mp in mediaPackages) {
            val grp = groupFor(mp.packageName)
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

        // 3. 关联本地项目与宿主应用名称
        val localProjects = ProjectRepository.listProjects(context)
        val projectByPkg = localProjects
            .filter { it.targetPackage.isNotBlank() }
            .associateBy { it.targetPackage }
        val pm = context.packageManager

        return groups.values
            .filter { it.remoteFiles.isNotEmpty() || it.mediaFiles.isNotEmpty() }
            .map { grp ->
                val localMatch = if (!grp.isGlobalDefault) projectByPkg[grp.packageName] else null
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
                )
            }
            .sortedWith(
                compareBy<DeployedScriptItem>({ it.isGlobalDefault }, { it.appLabel.lowercase() }, { it.packageName }),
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
        return allOk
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
            if (MediaSafStorage.deletePackageDeployment(context, item.packageName)) {
                removed = true
            }
        }
        return removed
    }

    fun clearAllDeployments(context: Context, service: XposedService?): Int {
        val current = listDeployments(context, service)
        var cleared = 0
        for (item in current) {
            if (removeDeployment(context, service, item)) {
                cleared++
            }
        }
        return cleared
    }

    private fun readRemoteSize(service: XposedService, name: String): Long =
        runCatching { service.openRemoteFile(name).use { it.statSize } }.getOrDefault(0L)

    private fun readManifestFromRemoteZip(service: XposedService, name: String): Pair<String?, String?>? {
        return runCatching {
            service.openRemoteFile(name).use { pfd ->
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
