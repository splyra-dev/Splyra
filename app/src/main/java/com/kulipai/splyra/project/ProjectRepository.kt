package com.kulipai.splyra.project

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.system.Os
import android.system.OsConstants
import androidx.core.content.FileProvider
import com.kulipai.splyra.R
import com.kulipai.splyra.settings.SplyraSettings
import com.kulipai.splyra.settings.StorageChannelMode
import com.kulipai.splyra.storage.MediaSafStorage
import io.github.libxposed.service.XposedService
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

object ProjectRepository {
    private val TEXT_EXTENSIONS = setOf(
        "lua", "json", "txt", "md", "xml", "yaml", "yml", "ini", "conf", "prop", "properties", "cfg", "sh", "gitignore",
    )
    private val SKIP_FILES = setOf(".DS_Store", ".gitkeep", ".gitignore", "keystore.properties")
    private val SKIP_DIRS = setOf(".git", ".splyra", "__pycache__", "dist", "build")
    private val CODE_SUFFIXES = setOf(".lua", ".luac", ".json")

    fun projectsRoot(context: Context): File = File(context.filesDir, "projects").apply { mkdirs() }

    fun listProjects(context: Context): List<SplyraProject> {
        val root = projectsRoot(context)
        val dirs = root.listFiles()?.filter { it.isDirectory } ?: return emptyList()
        return dirs.mapNotNull { parseProject(it) }
            .sortedByDescending { it.lastModified }
    }

    fun findProject(context: Context, projectId: String): SplyraProject? {
        val dir = File(projectsRoot(context), projectId)
        return if (dir.isDirectory) parseProject(dir) else null
    }

    private fun parseProject(dir: File): SplyraProject? {
        if (!dir.isDirectory) return null
        val manifestFile = File(dir, "splyra.json")
        val json = runCatching {
            if (manifestFile.isFile) JSONObject(manifestFile.readText(Charsets.UTF_8)) else null
        }.getOrNull()

        val name = json?.optString("name", "")?.takeIf { it.isNotBlank() } ?: dir.name
        val version = json?.optString("version", "")?.takeIf { it.isNotBlank() } ?: "1.0.0"
        val targetPkg = json?.optString("package", "")?.trim().orEmpty()
        val entry = json?.optString("entry", "")?.takeIf { it.isNotBlank() } ?: "src/main.lua"
        val description = json?.optString("description", "")?.trim().orEmpty()
        val logEnabled = json?.optBoolean("logEnabled", true) ?: true
        val mode = ProjectMode.fromRaw(json?.optString("mode", ""))

        var latestMod = dir.lastModified()
        var fileCount = 0
        dir.walkTopDown().onEnter { d -> d.name !in SKIP_DIRS && d.name != ".git" }.forEach { f ->
            if (f.isFile && f.name !in SKIP_FILES) {
                fileCount++
                if (f.lastModified() > latestMod) latestMod = f.lastModified()
            }
        }

        return SplyraProject(
            id = dir.name,
            dir = dir,
            name = name,
            version = version,
            targetPackage = targetPkg,
            entry = entry,
            description = description,
            lastModified = latestMod,
            fileCount = fileCount,
            logEnabled = logEnabled,
            mode = mode,
        )
    }

    fun createProject(
        context: Context,
        name: String,
        targetPackage: String,
        description: String,
        template: ProjectTemplate,
    ): SplyraProject {
        val cleanName = name.trim().ifEmpty { "SplyraMod" }
        val cleanPkg = targetPackage.trim()
        val slugBase = cleanName.lowercase()
            .replace(Regex("[^a-z0-9._-]+"), "-")
            .trim('-')
            .ifEmpty { "project" }

        val root = projectsRoot(context)
        var projectDir = File(root, slugBase)
        var suffix = 2
        while (projectDir.exists()) {
            projectDir = File(root, "${slugBase}_$suffix")
            suffix++
        }
        projectDir.mkdirs()

        listOf("src/utils", "assets", "dex", "libs/arm64-v8a").forEach { sub ->
            File(projectDir, sub).mkdirs()
        }

        val mode = if (template == ProjectTemplate.SANDBOX) ProjectMode.SANDBOX else ProjectMode.INJECT
        val manifest = JSONObject().apply {
            put("name", cleanName)
            put("version", "1.0.0")
            put("mode", mode.id)
            put("package", if (mode == ProjectMode.SANDBOX) "" else cleanPkg)
            put("entry", "src/main.lua")
            put("luac", false)
            put("logEnabled", true)
            put("description", description.trim().ifEmpty {
                if (mode == ProjectMode.SANDBOX) "Splyra Host Sandbox Lab ($cleanName)" else "Splyra Xposed Module ($cleanName)"
            })
            put("author", "")
            put("scope", JSONArray().apply { if (mode != ProjectMode.SANDBOX && cleanPkg.isNotEmpty()) put(cleanPkg) })
        }

        File(projectDir, "splyra.json").writeText(manifest.toString(2) + "\n", Charsets.UTF_8)
        File(projectDir, "src/main.lua").writeText(templateMainLua(template), Charsets.UTF_8)
        File(projectDir, "src/utils/helper.lua").writeText(
            """
            local Log = require("Log")
            local M = {}

            function M.greet(tag)
                Log.i("[" .. tostring(tag) .. "]", "Helper loaded from .sly bundle!")
            end

            return M
            """.trimIndent() + "\n",
            Charsets.UTF_8,
        )
        val cfg = JSONObject().apply {
            put("banner", "Splyra $cleanName")
            put("enabled", true)
        }
        File(projectDir, "assets/config.json").writeText(cfg.toString(2) + "\n", Charsets.UTF_8)

        return parseProject(projectDir)
            ?: throw IllegalStateException("Failed to initialize project at ${projectDir.absolutePath}")
    }

    fun sanitizeSlotId(rawId: String): String {
        val cleaned = rawId.trim().lowercase()
            .replace(Regex("[^a-z0-9._-]+"), "-")
            .replace("__", "_")
            .trim('-')
            .take(48)
        return cleaned.ifEmpty { "project" }
    }

    fun setProjectLogEnabled(context: Context, project: SplyraProject, enabled: Boolean): SplyraProject {
        val manifestFile = File(project.dir, "splyra.json")
        val json = runCatching {
            if (manifestFile.isFile) JSONObject(manifestFile.readText(Charsets.UTF_8)) else JSONObject()
        }.getOrElse { JSONObject() }
        json.put("logEnabled", enabled)
        manifestFile.writeText(json.toString(2) + "\n", Charsets.UTF_8)
        return findProject(context, project.id) ?: project.copy(logEnabled = enabled)
    }

    fun deleteProjects(projects: List<SplyraProject>): Int {
        var deleted = 0
        for (p in projects) {
            if (p.dir.exists() && p.dir.deleteRecursively()) {
                deleted++
            }
        }
        return deleted
    }

    fun exportProjectSly(context: Context, project: SplyraProject): Uri {
        val exportDir = File(context.cacheDir, "exports").apply { mkdirs() }
        val safeName = project.name.replace(Regex("[^A-Za-z0-9._\\u4e00-\\u9fa5-]+"), "_").trim('_').ifEmpty { project.id }
        val outFile = File(exportDir, "$safeName.sly")
        writeZipStored(outFile, collectArchiveEntries(project.dir))
        return FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", outFile)
    }

    fun exportMultipleProjectsZip(context: Context, projects: List<SplyraProject>): Uri {
        require(projects.isNotEmpty()) { "No projects selected for export" }
        if (projects.size == 1) return exportProjectSly(context, projects.first())

        val exportDir = File(context.cacheDir, "exports").apply { mkdirs() }
        val outFile = File(exportDir, "splyra-projects-${System.currentTimeMillis()}.zip")
        val usedNames = mutableSetOf<String>()
        ZipOutputStream(BufferedOutputStream(FileOutputStream(outFile))).use { zos ->
            for (proj in projects) {
                val safeBase = proj.name.replace(Regex("[^A-Za-z0-9._\\u4e00-\\u9fa5-]+"), "_").trim('_').ifEmpty { proj.id }
                var entryName = "$safeBase.sly"
                var idx = 2
                while (!usedNames.add(entryName)) {
                    entryName = "${safeBase}_$idx.sly"
                    idx++
                }
                val slyBytes = buildZipStoredBytes(collectArchiveEntries(proj.dir))
                putStoredEntry(zos, entryName, slyBytes)
            }
        }
        return FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", outFile)
    }

    fun importProjectSly(context: Context, uri: Uri): SplyraProject {
        val rawDisplay = queryDisplayName(context, uri)
            ?.substringBeforeLast('.')
            ?.replace(Regex("[^a-zA-Z0-9._-]+"), "-")
            ?.trim('-')
            ?.ifEmpty { null }
            ?: "imported_${System.currentTimeMillis()}"

        val root = projectsRoot(context)
        var targetDir = File(root, rawDisplay)
        var suffix = 2
        while (targetDir.exists()) {
            targetDir = File(root, "${rawDisplay}_$suffix")
            suffix++
        }
        targetDir.mkdirs()

        var entryCount = 0
        try {
            val rootCanonical = targetDir.canonicalPath
            context.contentResolver.openInputStream(uri)?.use { input ->
                ZipInputStream(input).use { zis ->
                    var entry = zis.nextEntry
                    while (entry != null) {
                        val rel = entry.name.replace('\\', '/').trimStart('/')
                        if (rel.isNotEmpty() && !entry.isDirectory) {
                            val outFile = File(targetDir, rel)
                            val outCanonical = outFile.canonicalPath
                            if (!outCanonical.startsWith(rootCanonical + File.separator)) {
                                throw SecurityException("Unsafe zip entry path: ${entry.name}")
                            }
                            outFile.parentFile?.mkdirs()
                            FileOutputStream(outFile).use { fos ->
                                zis.copyTo(fos)
                            }
                            entryCount++
                        }
                        zis.closeEntry()
                        entry = zis.nextEntry
                    }
                }
            } ?: throw IllegalStateException(context.getString(R.string.repo_cannot_read_file))

            if (entryCount == 0) {
                throw IllegalStateException(context.getString(R.string.repo_empty_sly))
            }

            val manifestFile = File(targetDir, "splyra.json")
            if (!manifestFile.isFile) {
                val fallback = JSONObject().apply {
                    put("name", rawDisplay)
                    put("version", "1.0.0")
                    put("package", "")
                    put("entry", "src/main.lua")
                    put("luac", false)
                    put("description", "Imported .sly project")
                    put("scope", JSONArray())
                }
                manifestFile.writeText(fallback.toString(2) + "\n", Charsets.UTF_8)
            }
            listOf("src", "assets", "dex", "libs").forEach { sub ->
                File(targetDir, sub).mkdirs()
            }
            return parseProject(targetDir)
                ?: throw IllegalStateException(context.getString(R.string.repo_parse_failed))
        } catch (t: Throwable) {
            targetDir.deleteRecursively()
            throw t
        }
    }

    internal fun resolveSafeProjectFile(projectDir: File, relativePath: String): File {
        val norm = relativePath.replace('\\', '/').trim()
        require(norm.isNotEmpty()) { "Empty relative path" }
        require(!norm.startsWith("/")) { "Absolute path not allowed: $relativePath" }
        val segments = norm.split('/')
        require(segments.none { it.isEmpty() || it == "." || it == ".." }) {
            "Unsafe relative path: $relativePath"
        }
        val rootCanonical = projectDir.canonicalPath
        val target = File(projectDir, norm)
        val targetCanonical = target.canonicalPath
        require(targetCanonical.startsWith(rootCanonical + File.separator)) {
            "Path escapes project root: $relativePath"
        }
        return target
    }

    fun packProjectArchiveToFile(project: SplyraProject, outFile: File) {
        outFile.parentFile?.mkdirs()
        writeZipStored(outFile, collectArchiveEntries(project.dir))
    }

    internal fun listProjectFiles(projectDir: File): List<File> {
        if (!projectDir.isDirectory) return emptyList()
        return projectDir.walkTopDown()
            .onEnter { d -> d.name !in SKIP_DIRS && d.name != ".git" }
            .filter { f -> f.isFile && f.name !in SKIP_FILES }
            .sortedBy { it.relativeTo(projectDir).invariantSeparatorsPath }
            .toList()
    }

    fun importOrUpdateProjectFromZip(
        context: Context,
        zipFile: File,
        targetId: String? = null,
        nameOverride: String? = null,
        targetPackageOverride: String? = null,
        modeOverride: ProjectMode? = null,
    ): SplyraProject = importOrUpdateProjectFromZipIntoRoot(
        rootDir = projectsRoot(context),
        zipFile = zipFile,
        targetId = targetId,
        nameOverride = nameOverride,
        targetPackageOverride = targetPackageOverride,
        modeOverride = modeOverride,
    )

    internal fun unpackProjectZipSafely(zipFile: File, destDir: File): Int {
        destDir.mkdirs()
        val destCanonical = destDir.canonicalPath
        var entryCount = 0
        java.io.FileInputStream(zipFile).use { input ->
            ZipInputStream(input).use { zis ->
                var entry = zis.nextEntry
                while (entry != null) {
                    val rel = entry.name.replace('\\', '/').trimStart('/')
                    if (rel.isNotEmpty() && !entry.isDirectory) {
                        val segs = rel.split('/')
                        if (segs.any { it == ".." || it == "." || it.isEmpty() }) {
                            throw SecurityException("Unsafe zip entry path: ${entry.name}")
                        }
                        val outFile = File(destDir, rel)
                        if (!outFile.canonicalPath.startsWith(destCanonical + File.separator)) {
                            throw SecurityException("Unsafe zip entry path: ${entry.name}")
                        }
                        outFile.parentFile?.mkdirs()
                        FileOutputStream(outFile).use { fos ->
                            zis.copyTo(fos)
                        }
                        entryCount++
                    }
                    zis.closeEntry()
                    entry = zis.nextEntry
                }
            }
        }
        return entryCount
    }

    internal fun importOrUpdateProjectFromZipIntoRoot(
        rootDir: File,
        zipFile: File,
        targetId: String? = null,
        nameOverride: String? = null,
        targetPackageOverride: String? = null,
        modeOverride: ProjectMode? = null,
    ): SplyraProject {
        require(zipFile.isFile) { "Archive file not found: ${zipFile.name}" }
        rootDir.mkdirs()

        val cleanId = targetId?.trim()?.takeIf { it.isNotEmpty() }
        val isUpdatingExisting: Boolean
        val targetDir: File
        if (cleanId != null) {
            require(
                cleanId != "." &&
                    cleanId != ".." &&
                    !cleanId.contains('/') &&
                    !cleanId.contains('\\') &&
                    Regex("^[A-Za-z0-9._-]+$").matches(cleanId),
            ) { "Invalid project id: $cleanId" }
            targetDir = File(rootDir, cleanId)
            isUpdatingExisting = targetDir.isDirectory
        } else {
            val inferredName = nameOverride?.trim()?.takeIf { it.isNotEmpty() }
                ?: readManifestNameFromZip(zipFile)
                ?: "imported"
            val slugBase = inferredName.lowercase()
                .replace(Regex("[^a-z0-9._-]+"), "-")
                .trim('-')
                .ifEmpty { "project" }
            var candidate = File(rootDir, slugBase)
            var suffix = 2
            while (candidate.exists()) {
                candidate = File(rootDir, "${slugBase}_$suffix")
                suffix++
            }
            targetDir = candidate
            isUpdatingExisting = false
        }

        // Unpack into a temp sibling directory first so Zip-Slip or corrupt archives never wipe existing project data.
        val tempDir = File(rootDir, ".import_tmp_${System.currentTimeMillis()}_${java.util.UUID.randomUUID().toString().take(8)}")
        tempDir.mkdirs()
        try {
            val entryCount = unpackProjectZipSafely(zipFile, tempDir)
            require(entryCount > 0) { "Empty project archive" }

            val manifestFile = File(tempDir, "splyra.json")
            val hasOverrides = !nameOverride?.trim().isNullOrEmpty() || modeOverride != null || targetPackageOverride != null
            if (!manifestFile.isFile || hasOverrides) {
                val manifest = runCatching {
                    if (manifestFile.isFile) JSONObject(manifestFile.readText(Charsets.UTF_8)) else JSONObject()
                }.getOrElse { JSONObject() }
                if (!manifestFile.isFile) {
                    manifest.put("name", nameOverride?.trim()?.takeIf { it.isNotEmpty() } ?: targetDir.name)
                    manifest.put("version", "1.0.0")
                    manifest.put("package", "")
                    manifest.put("entry", "src/main.lua")
                    manifest.put("luac", false)
                    manifest.put("description", "Imported project")
                    manifest.put("scope", JSONArray())
                }
                nameOverride?.trim()?.takeIf { it.isNotEmpty() }?.let { manifest.put("name", it) }
                modeOverride?.let { manifest.put("mode", it.id) }
                if (targetPackageOverride != null) {
                    val cleanPkg = targetPackageOverride.trim()
                    manifest.put("package", cleanPkg)
                    val effectiveMode = modeOverride ?: ProjectMode.fromRaw(manifest.optString("mode", ""))
                    manifest.put(
                        "scope",
                        JSONArray().apply {
                            if (effectiveMode != ProjectMode.SANDBOX && cleanPkg.isNotEmpty()) put(cleanPkg)
                        },
                    )
                }
                manifestFile.writeText(manifest.toString(2) + "\n", Charsets.UTF_8)
            }

            listOf("src", "assets", "dex", "libs").forEach { sub ->
                File(tempDir, sub).mkdirs()
            }

            if (isUpdatingExisting) {
                targetDir.listFiles()?.forEach { child ->
                    if (child.name != ".git") {
                        child.deleteRecursively()
                    }
                }
                tempDir.listFiles()?.forEach { child ->
                    val dest = File(targetDir, child.name)
                    if (!child.renameTo(dest)) {
                        child.copyRecursively(dest, overwrite = true)
                    }
                }
                tempDir.deleteRecursively()
            } else {
                if (!tempDir.renameTo(targetDir)) {
                    tempDir.copyRecursively(targetDir, overwrite = true)
                    tempDir.deleteRecursively()
                }
            }

            return parseProject(targetDir)
                ?: throw IllegalStateException("Failed to parse imported project: ${targetDir.name}")
        } catch (t: Throwable) {
            tempDir.deleteRecursively()
            throw t
        }
    }

    private fun readManifestNameFromZip(zipFile: File): String? = runCatching {
        java.io.FileInputStream(zipFile).use { input ->
            ZipInputStream(input).use { zis ->
                var entry = zis.nextEntry
                while (entry != null) {
                    if (!entry.isDirectory && entry.name.replace('\\', '/').trimStart('/') == "splyra.json") {
                        val txt = zis.readBytes().toString(Charsets.UTF_8)
                        return@runCatching JSONObject(txt).optString("name", "").trim().takeIf { it.isNotEmpty() }
                    }
                    zis.closeEntry()
                    entry = zis.nextEntry
                }
            }
        }
        null
    }.getOrNull()

    data class SandboxPackedBundle(
        val codeBytes: ByteArray,
        val resBytes: ByteArray?,
        val entryName: String,
    )

    fun packProjectForSandbox(context: Context, project: SplyraProject): Result<SandboxPackedBundle> = runCatching {
        val refreshed = findProject(context, project.id) ?: project
        val (codeEntries, resEntries) = collectRuntimeBundles(refreshed.dir)
        require(codeEntries.any { (name, _) -> name.endsWith(".lua") || name.endsWith(".luac") }) {
            context.getString(R.string.push_no_scripts)
        }
        val codeBytes = buildZipStoredBytes(codeEntries)
        val resBytes = if (resEntries.isNotEmpty()) buildZipStoredBytes(resEntries) else null
        SandboxPackedBundle(
            codeBytes = codeBytes,
            resBytes = resBytes,
            entryName = refreshed.entry,
        )
    }

    fun pushProjectToTarget(
        context: Context,
        project: SplyraProject,
        service: XposedService?,
        targetPackageOverride: String? = null,
    ): PushResult {
        val refreshed = findProject(context, project.id) ?: project
        val pkg = (targetPackageOverride ?: refreshed.targetPackage).trim()
        if (pkg.isEmpty()) {
            return PushResult(
                success = false,
                channel = context.getString(R.string.push_channel_missing_config),
                message = context.getString(R.string.push_need_target_pkg),
            )
        }

        val (codeEntries, resEntries) = collectRuntimeBundles(refreshed.dir)
        if (codeEntries.none { (name, _) -> name.endsWith(".lua") || name.endsWith(".luac") }) {
            return PushResult(
                success = false,
                channel = context.getString(R.string.push_channel_no_script),
                message = context.getString(R.string.push_no_scripts),
            )
        }

        val codeBytes = buildZipStoredBytes(codeEntries)
        val resBytes = if (resEntries.isNotEmpty()) buildZipStoredBytes(resEntries) else null
        val slotId = sanitizeSlotId(refreshed.id)

        val settings = SplyraSettings.current(context)
        val storageMode = settings.storageChannel
        val hasRemote = storageMode != StorageChannelMode.MEDIA_SAF_ONLY &&
            service != null &&
            runCatching { (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L }
                .getOrDefault(false)

        if (hasRemote && service != null) {
            val remoteOk = runCatching {
                val codeName = "splyra_pcode_${pkg}__${slotId}.sly"
                val resName = "splyra_pres_${pkg}__${slotId}.sly"
                val idxName = "splyra_idx_$pkg.json"
                writeRemoteFile(service, codeName, codeBytes)
                if (resBytes != null) {
                    writeRemoteFile(service, resName, resBytes)
                } else {
                    runCatching { service.deleteRemoteFile(resName) }
                }

                val existingIdx = DeploymentRepository.readRemoteText(service, idxName)
                val updatedIdx = DeploymentRepository.upsertIndexedProjectJson(
                    existingRaw = existingIdx,
                    entry = DeploymentRepository.IndexedProjectEntry(
                        id = refreshed.id,
                        slot = slotId,
                        name = refreshed.name,
                        version = refreshed.version,
                        paused = false,
                        logEnabled = refreshed.logEnabled,
                        hasRes = resBytes != null,
                        updatedAt = System.currentTimeMillis(),
                    ),
                    maxLogFiles = settings.maxLogFiles,
                )
                writeRemoteFile(service, idxName, updatedIdx.toByteArray(Charsets.UTF_8))
                writeRemoteFile(
                    service,
                    DeploymentRepository.REMOTE_CONFIG_FILE,
                    DeploymentRepository.buildGlobalConfigJson(settings.maxLogFiles).toByteArray(Charsets.UTF_8),
                )

                val legacyCodeName = "splyra_code_$pkg.sly"
                val existingRemoteFiles = runCatching { service.listRemoteFiles().toHashSet() }.getOrDefault(emptySet())
                if (legacyCodeName in existingRemoteFiles) {
                    val legacySize = runCatching { service.openRemoteFile(legacyCodeName).use { it.statSize } }.getOrDefault(-1L)
                    if (legacySize == 0L) {
                        runCatching { service.deleteRemoteFile(legacyCodeName) }
                    } else {
                        val legacyMeta = DeploymentRepository.readManifestFromRemoteZip(service, legacyCodeName)
                        if (legacyMeta != null && legacyMeta.first == refreshed.name) {
                            runCatching { service.deleteRemoteFile(legacyCodeName) }
                            runCatching { service.deleteRemoteFile("splyra_res_$pkg.sly") }
                            runCatching { service.deleteRemoteFile("splyra_disabled_$pkg") }
                        }
                    }
                }
            }
            if (remoteOk.isSuccess) {
                runCatching {
                    DeploymentRepository.grantAndStoreKernelToken(context, service, pkg)
                }
                val resNote = if (resBytes != null) " + res.sly (${formatSize(resBytes.size)})" else ""
                return PushResult(
                    success = true,
                    channel = "RemoteFile",
                    message = context.getString(R.string.push_ok_remote, pkg, formatSize(codeBytes.size), resNote),
                )
            }
        }

        if (storageMode == StorageChannelMode.REMOTE_ONLY) {
            return PushResult(
                success = false,
                channel = "RemoteFile",
                message = context.getString(R.string.push_remote_only_unavailable),
            )
        }

        if (MediaSafStorage.getAuthorizedTreeUri(context) != null) {
            val codeOk = MediaSafStorage.writePackageFile(context, pkg, "pcode_$slotId.sly", codeBytes)
            val resOk = if (resBytes != null) {
                MediaSafStorage.writePackageFile(context, pkg, "pres_$slotId.sly", resBytes)
            } else {
                MediaSafStorage.deletePackageFile(context, pkg, "pres_$slotId.sly")
                true
            }
            if (codeOk && resOk) {
                val existingIdx = MediaSafStorage.readPackageFileBytes(context, pkg, "index.json")
                    ?.toString(Charsets.UTF_8)
                val updatedIdx = DeploymentRepository.upsertIndexedProjectJson(
                    existingRaw = existingIdx,
                    entry = DeploymentRepository.IndexedProjectEntry(
                        id = refreshed.id,
                        slot = slotId,
                        name = refreshed.name,
                        version = refreshed.version,
                        paused = false,
                        logEnabled = refreshed.logEnabled,
                        hasRes = resBytes != null,
                        updatedAt = System.currentTimeMillis(),
                    ),
                    maxLogFiles = settings.maxLogFiles,
                )
                MediaSafStorage.writePackageFile(context, pkg, "index.json", updatedIdx.toByteArray(Charsets.UTF_8))

                val legacyCodeBytes = MediaSafStorage.readPackageFileBytes(context, pkg, "code.sly")
                val legacyMeta = legacyCodeBytes?.let { DeploymentRepository.readManifestFromZipBytes(it) }
                if (legacyMeta != null && legacyMeta.first == refreshed.name) {
                    MediaSafStorage.deletePackageFile(context, pkg, "code.sly")
                    MediaSafStorage.deletePackageFile(context, pkg, "res.sly")
                    MediaSafStorage.setPackageDisabled(context, pkg, false)
                }

                val resNote = if (resBytes != null) " + res.sly" else ""
                return PushResult(
                    success = true,
                    channel = "Android/media SAF",
                    message = context.getString(R.string.push_ok_media, pkg, resNote),
                )
            }
            return PushResult(
                success = false,
                channel = "Android/media SAF",
                message = context.getString(R.string.push_media_failed, pkg),
            )
        }

        return PushResult(
            success = false,
            channel = context.getString(R.string.push_channel_none),
            message = context.getString(R.string.push_no_channel),
        )
    }

    fun listFileTree(projectDir: File, expandedDirs: Set<String>): List<ProjectFileNode> {
        val result = mutableListOf<ProjectFileNode>()
        fun walk(dir: File, depth: Int) {
            val children = dir.listFiles()
                ?.filter { f ->
                    val skipDir = f.isDirectory && f.name in SKIP_DIRS
                    val skipFile = f.isFile && f.name in SKIP_FILES
                    !skipDir && !skipFile
                }
                ?.sortedWith(compareBy<File>({ !it.isDirectory }, { it.name.lowercase() }))
                ?: return
            for (child in children) {
                val rel = child.relativeTo(projectDir).invariantSeparatorsPath
                result.add(
                    ProjectFileNode(
                        file = child,
                        relativePath = rel,
                        name = child.name,
                        isDirectory = child.isDirectory,
                        depth = depth,
                    ),
                )
                if (child.isDirectory && rel in expandedDirs) {
                    walk(child, depth + 1)
                }
            }
        }
        walk(projectDir, 0)
        return result
    }

    fun findDefaultEntryFile(project: SplyraProject): File? {
        val configured = File(project.dir, project.entry)
        if (configured.isFile && isEditableTextFile(configured)) return configured
        val fallbackMain = File(project.dir, "src/main.lua")
        if (fallbackMain.isFile) return fallbackMain
        return project.dir.walkTopDown()
            .onEnter { it.name !in SKIP_DIRS }
            .firstOrNull { it.isFile && isEditableTextFile(it) }
    }

    fun isEditableTextFile(file: File): Boolean {
        if (!file.isFile) return false
        val ext = file.extension.lowercase()
        if (ext in TEXT_EXTENSIONS) return true
        return file.name in setOf("splyra.json", ".luarc.json")
    }

    fun createFile(context: Context, projectDir: File, parentRelDir: String, rawName: String): Result<File> = runCatching {
        val cleanName = rawName.trim().replace('\\', '/')
        require(cleanName.isNotEmpty() && !cleanName.contains("..")) { context.getString(R.string.file_invalid_name) }
        val baseDir = if (parentRelDir.isBlank()) projectDir else File(projectDir, parentRelDir)
        val target = File(baseDir, cleanName)
        require(target.canonicalPath.startsWith(projectDir.canonicalPath + File.separator)) { context.getString(R.string.file_path_escape) }
        require(!target.exists()) { context.getString(R.string.file_already_exists, target.name) }
        target.parentFile?.mkdirs()
        val initialText = when {
            target.name.endsWith(".lua", ignoreCase = true) ->
                "local Log = require(\"Log\")\n\n"
            target.name.endsWith(".json", ignoreCase = true) ->
                "{\n}\n"
            else -> ""
        }
        target.writeText(initialText, Charsets.UTF_8)
        target
    }

    fun createFolder(context: Context, projectDir: File, parentRelDir: String, rawName: String): Result<File> = runCatching {
        val cleanName = rawName.trim().replace('\\', '/')
        require(cleanName.isNotEmpty() && !cleanName.contains("..")) { context.getString(R.string.dir_invalid_name) }
        val baseDir = if (parentRelDir.isBlank()) projectDir else File(projectDir, parentRelDir)
        val target = File(baseDir, cleanName)
        require(target.canonicalPath.startsWith(projectDir.canonicalPath + File.separator)) { context.getString(R.string.file_path_escape) }
        require(!target.exists()) { context.getString(R.string.dir_already_exists, target.name) }
        if (!target.mkdirs()) throw IllegalStateException(context.getString(R.string.dir_create_failed))
        target
    }

    fun renameFile(context: Context, projectDir: File, target: File, newName: String): Result<File> = runCatching {
        val clean = newName.trim()
        require(clean.isNotEmpty() && !clean.contains('/') && !clean.contains('\\') && clean != "." && clean != "..") {
            context.getString(R.string.rename_invalid_name)
        }
        val dest = File(target.parentFile ?: projectDir, clean)
        require(!dest.exists()) { context.getString(R.string.rename_exists) }
        if (!target.renameTo(dest)) throw IllegalStateException(context.getString(R.string.rename_failed))
        dest
    }

    fun deleteFileNode(target: File): Boolean = target.deleteRecursively()

    fun importExternalFile(context: Context, uri: Uri, targetDir: File): Result<File> = runCatching {
        val rawName = queryDisplayName(context, uri)
            ?.replace('/', '_')
            ?.replace('\\', '_')
            ?.ifBlank { null }
            ?: "imported_${System.currentTimeMillis()}"
        targetDir.mkdirs()
        var dest = File(targetDir, rawName)
        if (dest.exists()) {
            val stem = rawName.substringBeforeLast('.', rawName)
            val ext = rawName.substringAfterLast('.', "")
            val extSuffix = if (ext.isNotEmpty() && rawName.contains('.')) ".$ext" else ""
            dest = File(targetDir, "${stem}_${System.currentTimeMillis()}$extSuffix")
        }
        context.contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(dest).use { output -> input.copyTo(output) }
        } ?: throw IllegalStateException(context.getString(R.string.file_cannot_read_external))
        dest
    }

    private fun writeRemoteFile(service: XposedService, name: String, data: ByteArray) {
        service.openRemoteFile(name).use { pfd ->
            Os.ftruncate(pfd.fileDescriptor, 0L)
            Os.lseek(pfd.fileDescriptor, 0L, OsConstants.SEEK_SET)
            FileOutputStream(pfd.fileDescriptor).use { fos ->
                fos.write(data)
                fos.flush()
            }
        }
    }

    private fun collectArchiveEntries(projectDir: File): List<Pair<String, ByteArray>> {
        val entries = mutableListOf<Pair<String, ByteArray>>()
        projectDir.walkTopDown()
            .onEnter { it.name !in SKIP_DIRS && it.name != ".git" }
            .filter { f ->
                f.isFile && f.name !in SKIP_FILES && !f.name.endsWith(".sly") && !f.name.endsWith(".apk")
            }
            .sortedBy { it.relativeTo(projectDir).invariantSeparatorsPath }
            .forEach { file ->
                val rel = file.relativeTo(projectDir).invariantSeparatorsPath
                entries.add(rel to file.readBytes())
            }
        return entries
    }

    internal fun collectRuntimeBundles(
        projectDir: File,
        stripCustomPage: Boolean = false,
    ): Pair<List<Pair<String, ByteArray>>, List<Pair<String, ByteArray>>> {
        val codeEntries = mutableListOf<Pair<String, ByteArray>>()
        val seenCode = mutableSetOf<String>()

        val manifestFile = File(projectDir, "splyra.json")
        var manifestJson: JSONObject? = null
        val stripPages = mutableSetOf("src/page.lua", "src/page.luac", "page.lua", "page.luac")
        if (manifestFile.isFile) {
            var raw = manifestFile.readBytes()
            manifestJson = runCatching { JSONObject(raw.toString(Charsets.UTF_8)) }.getOrNull()
            if (stripCustomPage && manifestJson != null) {
                val rawPage = manifestJson.optString("page", "").trim().trimStart('/').replace('\\', '/')
                if (rawPage.isNotEmpty()) {
                    stripPages.add(rawPage)
                    if (rawPage.lowercase().endsWith(".lua")) stripPages.add(rawPage + "c")
                }
                if (manifestJson.has("page")) {
                    val patchedJson = JSONObject(manifestJson.toString()).apply { remove("page") }
                    raw = (patchedJson.toString(2) + "\n").toByteArray(Charsets.UTF_8)
                    manifestJson = patchedJson
                }
            }
            codeEntries.add("splyra.json" to raw)
            seenCode.add("splyra.json")
        }

        val srcDir = File(projectDir, "src")
        val walkRoot = if (srcDir.isDirectory) srcDir else projectDir
        walkRoot.walkTopDown()
            .onEnter { d -> d.name !in SKIP_DIRS && d.name !in setOf("assets", "dex", "libs") }
            .filter { f ->
                f.isFile &&
                    f.name !in SKIP_FILES &&
                    f.name !in setOf(".luarc.json", "splyra.json") &&
                    !f.name.endsWith(".sly") &&
                    !f.name.endsWith(".apk")
            }
            .sortedBy { it.relativeTo(projectDir).invariantSeparatorsPath }
            .forEach { file ->
                val rel = file.relativeTo(projectDir).invariantSeparatorsPath
                if (stripCustomPage && rel in stripPages) return@forEach
                val lower = file.name.lowercase()
                if (CODE_SUFFIXES.any { lower.endsWith(it) } && seenCode.add(rel)) {
                    codeEntries.add(rel to file.readBytes())
                }
            }

        for (key in listOf("entry", "page")) {
            if (stripCustomPage && key == "page") continue
            val decl = manifestJson?.optString(key, "")?.trim()?.trimStart('/')?.replace('\\', '/')
            if (!decl.isNullOrEmpty()) {
                if (stripCustomPage && decl in stripPages) continue
                val f = File(projectDir, decl)
                if (f.isFile && seenCode.add(decl)) {
                    codeEntries.add(decl to f.readBytes())
                }
            }
        }

        val resEntries = mutableListOf<Pair<String, ByteArray>>()
        for (resSub in listOf("assets", "dex", "libs")) {
            val subDir = File(projectDir, resSub)
            if (!subDir.isDirectory) continue
            subDir.walkTopDown()
                .onEnter { d -> d.name != ".git" && d.name != "__pycache__" }
                .filter { f -> f.isFile && f.name !in SKIP_FILES && !f.name.endsWith(".sly") }
                .sortedBy { it.relativeTo(projectDir).invariantSeparatorsPath }
                .forEach { file ->
                    val rel = file.relativeTo(projectDir).invariantSeparatorsPath
                    resEntries.add(rel to file.readBytes())
                }
        }

        return codeEntries to resEntries
    }

    internal fun buildZipStoredBytes(entries: List<Pair<String, ByteArray>>): ByteArray {
        val baos = ByteArrayOutputStream()
        ZipOutputStream(BufferedOutputStream(baos)).use { zos ->
            for ((name, bytes) in entries) {
                putStoredEntry(zos, name, bytes)
            }
        }
        return baos.toByteArray()
    }

    private fun writeZipStored(outFile: File, entries: List<Pair<String, ByteArray>>) {
        ZipOutputStream(BufferedOutputStream(FileOutputStream(outFile))).use { zos ->
            for ((name, bytes) in entries) {
                putStoredEntry(zos, name, bytes)
            }
        }
    }

    private fun putStoredEntry(zos: ZipOutputStream, name: String, data: ByteArray) {
        val crc = CRC32().apply { update(data) }
        val zi = ZipEntry(name).apply {
            method = ZipEntry.STORED
            size = data.size.toLong()
            compressedSize = data.size.toLong()
            this.crc = crc.value
        }
        zos.putNextEntry(zi)
        zos.write(data)
        zos.closeEntry()
    }

    private fun queryDisplayName(context: Context, uri: Uri): String? {
        runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) return c.getString(idx)
                }
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    private fun formatSize(bytes: Int): String = when {
        bytes < 1024 -> "${bytes}B"
        bytes < 1024 * 1024 -> String.format("%.1fKB", bytes / 1024f)
        else -> String.format("%.2fMB", bytes / (1024f * 1024f))
    }

    private fun templateMainLua(template: ProjectTemplate): String = when (template) {
        ProjectTemplate.UI -> """
            local Log = require("Log")
            local Sys = require("Sys")
            local Ui = require("Ui")
            local Bundle = require("Bundle")
            local Helper = require("utils.helper")

            function onApplicationCreate(app)
                Helper.greet("ui-mod")
                local cfg = Bundle.read("assets/config.json") or "{}"
                local enabled = Ui.state(false, "demo_switch")
                Ui.Overlay("main", function()
                    Ui.Tab("Control", function()
                        Ui.Text("Splyra Project Overlay"):bold()
                        Ui.Switch("Feature toggle", enabled, function(v)
                            Log.i("[ui]", "switch ->", tostring(v))
                        end)
                        Ui.Text("Assets: " .. cfg):textSize(11)
                    end)
                    Ui.Tab("Logs", function() Ui.LogView() end)
                    Ui.Tab("REPL", function() Ui.ReplBox() end)
                end):title("Splyra Mod"):theme("dark"):width(300):height(360):expanded(true)
                Log.i("[project]", "UI initialized in", Sys.packageName())
            end
        """.trimIndent() + "\n"

        ProjectTemplate.DEX -> """
            local Log = require("Log")
            local Dex = require("Dex")
            local Sys = require("Sys")
            local Helper = require("utils.helper")

            function onPackageReady(param)
                Helper.greet("dex-mod")
                local pkg = param.packageName
                local target = Dex.cached("main_entry_v1", function(d)
                    return {
                        methods = d:findMethods({ packages = { pkg }, limit = 5 }),
                    }
                end)
                Log.i("[dex-mod]", "cached methods=", #(target.methods or {}), "pid=", Sys.pid())
            end
        """.trimIndent() + "\n"

        ProjectTemplate.IL2CPP -> """
            local Log = require("Log")
            local Il2Cpp = require("Il2Cpp")
            local Helper = require("utils.helper")

            function onPackageReady(param)
                Helper.greet("il2cpp-mod")
                Il2Cpp.perform(function()
                    local assemblies = Il2Cpp.assemblies() or {}
                    Log.i("[il2cpp-mod]", "runtime ready, assemblies=", #assemblies)
                end)
            end
        """.trimIndent() + "\n"

        ProjectTemplate.SANDBOX -> """
            local Log = require("Log")
            local Sys = require("Sys")
            local Bundle = require("Bundle")
            local Kernel = require("Kernel")
            local Helper = require("utils.helper")

            Helper.greet("sandbox")
            Log.i("[sandbox]", "mode=", Splyra.runtimeMode(), "abi=", Sys.abi(), "pid=", Sys.pid())
            Log.i("[sandbox]", "asset=", tostring(Bundle.read("assets/config.json")))

            local Emu = require("Emu")
            local available, reason = Emu.isAvailable()
            if available then
                local ok, err = pcall(function()
                    local uc = Emu.new("arm64", { heapSize = 4096, stackSize = 4096 })
                    local data = uc:alloc(8)
                    assert(uc:write(data, "EMU12345"))
                    assert(uc:read(data, 8) == "EMU12345")
                    local code, stop = "0x40000000", "0x40000008"
                    assert(uc:map(code, 4096, 7))
                    assert(uc:write(code, string.char(0x40, 0x05, 0x80, 0xd2, 0xc0, 0x03, 0x5f, 0xd6)))
                    assert(uc:setReg(30, stop))
                    assert(uc:run(code, stop, 1000, 16))
                    assert(tostring(uc:reg(0)) == "0x2a")
                    uc:close()
                end)
                assert(ok, err)
                Log.i("[sandbox]", "EMU_SMOKE_PASS: memory and ARM64 execution; x0=0x2a")
            else
                Log.w("[sandbox]", "EMU_SMOKE_SKIP:", reason or "plugin unavailable")
            end

            for _, p in ipairs(Splyra.plugins()) do
                Log.i("[plugin]", p.module, "avail=", tostring(p.available), "loaded=", tostring(p.loaded), "ver=", p.version)
            end

            if Kernel.isAvailable() then
                Log.i("[sandbox]", "Kernel bridge:", Kernel.ping())
            end
        """.trimIndent() + "\n"

        ProjectTemplate.BASIC -> """
            local Log = require("Log")
            local Sys = require("Sys")
            local Bundle = require("Bundle")
            local Helper = require("utils.helper")

            function onNativeInit()
                Helper.greet("native")
                local cfg = Bundle.read("assets/config.json")
                Log.i("[project]", "onNativeInit asset=", tostring(cfg))
            end

            function onPackageReady(param)
                Log.i("[project]", "onPackageReady pkg=", param.packageName, "proc=", Sys.processName())
            end
        """.trimIndent() + "\n"
    }
}
