package com.kulipai.splyra.cli

import android.content.Context
import android.os.Bundle
import com.kulipai.splyra.project.DeployedScriptItem
import com.kulipai.splyra.project.DeploymentRepository
import com.kulipai.splyra.project.ProjectMode
import com.kulipai.splyra.project.ProjectRepository
import com.kulipai.splyra.project.ProjectTemplate
import com.kulipai.splyra.project.SplyraProject
import com.kulipai.splyra.runtime.HostSandboxRunner
import com.kulipai.splyra.runtime.TargetAppLauncher
import io.github.libxposed.service.XposedService
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

internal object ProjectCliDispatcher {
    private val SAFE_ID_REGEX = Regex("^[A-Za-z0-9._-]+$")
    private const val EXPORT_TTL_MS = 10 * 60 * 1000L

    fun isSafeId(raw: String?): Boolean {
        val v = raw?.trim().orEmpty()
        return v.isNotEmpty() &&
            v.length <= 80 &&
            v != "." &&
            v != ".." &&
            !v.contains('/') &&
            !v.contains('\\') &&
            SAFE_ID_REGEX.matches(v)
    }

    fun parseTemplate(raw: String?): ProjectTemplate {
        val v = raw?.trim()?.lowercase().orEmpty()
        if (v.isEmpty()) return ProjectTemplate.BASIC
        return ProjectTemplate.entries.firstOrNull { it.id == v }
            ?: throw IllegalArgumentException(
                "Unknown template '$raw'. Expected one of: ${ProjectTemplate.entries.joinToString(", ") { it.id }}",
            )
    }

    fun resolveProject(context: Context, idOrName: String): SplyraProject {
        val clean = idOrName.trim()
        require(clean.isNotEmpty()) { "Missing project id or name" }
        val projects = ProjectRepository.listProjects(context)
        projects.firstOrNull { it.id == clean }?.let { return it }
        val nameMatches = projects.filter { it.name.equals(clean, ignoreCase = true) }
        return when (nameMatches.size) {
            1 -> nameMatches.first()
            0 -> throw IllegalArgumentException("Project not found: $clean")
            else -> throw IllegalArgumentException(
                "Ambiguous project name '$clean'; use id instead: ${nameMatches.joinToString(", ") { it.id }}",
            )
        }
    }

    fun stageFileFor(appContext: Context, stageId: String): File {
        require(isSafeId(stageId)) { "Invalid stage_id: $stageId" }
        val dir = File(appContext.cacheDir, "cli_stage").apply { mkdirs() }
        pruneOldFiles(dir, EXPORT_TTL_MS)
        return File(dir, "$stageId.sly")
    }

    fun exportArchiveFileFor(appContext: Context, projectId: String): File {
        val dir = File(appContext.cacheDir, "cli_exports").apply { mkdirs() }
        pruneOldFiles(dir, EXPORT_TTL_MS)
        val safePart = projectId.replace(Regex("[^A-Za-z0-9._-]+"), "_").take(48).ifEmpty { "project" }
        return File(dir, "proj_${safePart}_${System.currentTimeMillis()}.sly")
    }

    private fun pruneOldFiles(dir: File, maxAgeMs: Long) {
        val cutoff = System.currentTimeMillis() - maxAgeMs
        dir.listFiles()?.forEach { f ->
            if (f.isFile && f.lastModified() < cutoff) {
                runCatching { f.delete() }
            }
        }
    }

    fun executeProjects(
        appContext: Context,
        service: XposedService?,
        op: String?,
        extras: Bundle?,
    ): Pair<Int, String> {
        return try {
            when (op?.trim()?.lowercase()) {
                "list" -> handleListProjects(appContext, service)
                "info" -> handleProjectInfo(appContext, service, extras)
                "files" -> handleProjectFiles(appContext, extras)
                "create" -> handleCreateProject(appContext, extras)
                "rm", "delete" -> handleDeleteProject(appContext, service, extras)
                "delete_file" -> handleDeleteProjectFile(appContext, extras)
                "import" -> handleImportProject(appContext, extras)
                "deploy", "run" -> handleDeployProject(appContext, service, extras)
                else -> error("Unknown projects operation: $op")
            }
        } catch (t: Throwable) {
            1 to JSONObject().apply {
                put("ok", false)
                put("error", t.message ?: t.javaClass.simpleName)
            }.toString()
        }
    }

    fun executeScripts(
        appContext: Context,
        service: XposedService?,
        op: String?,
        extras: Bundle?,
    ): Pair<Int, String> {
        return try {
            val hasRemote = service != null && runCatching {
                (service.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
            }.getOrDefault(false)
            when (op?.trim()?.lowercase()) {
                "list" -> {
                    val pkgFilter = extras?.getString("package")?.trim()?.takeIf { it.isNotEmpty() }
                    val items = DeploymentRepository.listDeployments(appContext, service)
                        .filter { pkgFilter == null || it.packageName == pkgFilter }
                    val arr = JSONArray()
                    for (item in items) arr.put(deploymentItemToJson(item))
                    0 to JSONObject().apply {
                        put("ok", true)
                        put("hasRemote", hasRemote)
                        put("package", pkgFilter ?: JSONObject.NULL)
                        put("deployments", arr)
                    }.toString()
                }
                "pause", "disable", "resume", "enable" -> {
                    val paused = op.equals("pause", ignoreCase = true) || op.equals("disable", ignoreCase = true)
                    val pkg = extras?.getString("package")?.trim().orEmpty()
                    require(pkg.isNotEmpty()) { "Missing 'package' extra" }
                    val slotFilter = extras?.getString("slot")?.trim()?.takeIf { it.isNotEmpty() }
                    val targets = matchDeployments(appContext, service, pkg, slotFilter)
                    require(targets.isNotEmpty()) {
                        if (slotFilter != null) "No deployment found for $pkg (slot=$slotFilter)"
                        else "No deployment found for $pkg"
                    }
                    val affectedArr = JSONArray()
                    var allOk = true
                    for (item in targets) {
                        val ok = DeploymentRepository.setPaused(appContext, service, item, paused)
                        if (!ok) allOk = false
                        affectedArr.put(
                            JSONObject().apply {
                                put("deploymentKey", item.deploymentKey)
                                put("package", item.packageName)
                                put("slot", item.slotId ?: JSONObject.NULL)
                                put("projectName", item.projectName ?: JSONObject.NULL)
                                put("ok", ok)
                            },
                        )
                    }
                    (if (allOk) 0 else 1) to JSONObject().apply {
                        put("ok", allOk)
                        put("action", if (paused) "pause" else "resume")
                        put("package", pkg)
                        put("slot", slotFilter ?: JSONObject.NULL)
                        put("paused", paused)
                        put("affected", affectedArr.length())
                        put("items", affectedArr)
                    }.toString()
                }
                "rm", "delete" -> {
                    val pkg = extras?.getString("package")?.trim()?.takeIf { it.isNotEmpty() }
                    val slotFilter = extras?.getString("slot")?.trim()?.takeIf { it.isNotEmpty() }
                    val rawName = extras?.getString("name")?.trim()?.takeIf { it.isNotEmpty() }
                    if (pkg != null) {
                        val targets = matchDeployments(appContext, service, pkg, slotFilter)
                        require(targets.isNotEmpty()) {
                            if (slotFilter != null) "No deployment found for $pkg (slot=$slotFilter)"
                            else "No deployment found for $pkg"
                        }
                        var removed = 0
                        val itemsArr = JSONArray()
                        for (item in targets) {
                            if (DeploymentRepository.removeDeployment(appContext, service, item)) {
                                removed++
                                itemsArr.put(deploymentItemToJson(item))
                            }
                        }
                        0 to JSONObject().apply {
                            put("ok", removed > 0)
                            put("action", "rm")
                            put("package", pkg)
                            put("slot", slotFilter ?: JSONObject.NULL)
                            put("removed", removed)
                            put("items", itemsArr)
                        }.toString()
                    } else if (rawName != null) {
                        require(hasRemote && service != null) { "RemoteFile service unavailable" }
                        require(isSafeId(rawName)) { "Invalid remote filename: $rawName" }
                        val deleted = runCatching { service.deleteRemoteFile(rawName) }.getOrDefault(false)
                        (if (deleted) 0 else 1) to JSONObject().apply {
                            put("ok", deleted)
                            put("action", "rm")
                            put("target", rawName)
                            put("removed", if (deleted) 1 else 0)
                        }.toString()
                    } else {
                        error("Missing 'package' or 'name' extra")
                    }
                }
                "clear" -> {
                    val cleared = DeploymentRepository.clearAllDeployments(appContext, service)
                    0 to JSONObject().apply {
                        put("ok", true)
                        put("action", "clear")
                        put("cleared", cleared)
                    }.toString()
                }
                else -> error("Unknown scripts operation: $op")
            }
        } catch (t: Throwable) {
            1 to JSONObject().apply {
                put("ok", false)
                put("error", t.message ?: t.javaClass.simpleName)
            }.toString()
        }
    }

    private fun matchDeployments(
        context: Context,
        service: XposedService?,
        pkg: String,
        slotFilter: String?,
    ): List<DeployedScriptItem> {
        return DeploymentRepository.listDeployments(context, service).filter { item ->
            !item.isGlobalDefault &&
                item.packageName == pkg &&
                (
                    slotFilter == null ||
                        item.slotId == slotFilter ||
                        item.projectId == slotFilter ||
                        item.matchedLocalProjectId == slotFilter
                    )
        }
    }

    private fun handleListProjects(appContext: Context, service: XposedService?): Pair<Int, String> {
        val projects = ProjectRepository.listProjects(appContext)
        val deployments = runCatching { DeploymentRepository.listDeployments(appContext, service) }.getOrDefault(emptyList())
        val arr = JSONArray()
        for (p in projects) {
            val matched = findDeploymentForProject(p, deployments)
            arr.put(projectToJson(p, matched))
        }
        return 0 to JSONObject().apply {
            put("ok", true)
            put("count", projects.size)
            put("projects", arr)
        }.toString()
    }

    private fun handleProjectInfo(appContext: Context, service: XposedService?, extras: Bundle?): Pair<Int, String> {
        val id = extras?.getString("id")?.trim().orEmpty()
        val proj = resolveProject(appContext, id)
        val deployments = runCatching { DeploymentRepository.listDeployments(appContext, service) }.getOrDefault(emptyList())
        val matched = findDeploymentForProject(proj, deployments)
        val manifestFile = File(proj.dir, "splyra.json")
        val manifestObj = runCatching {
            if (manifestFile.isFile) JSONObject(manifestFile.readText(Charsets.UTF_8)) else null
        }.getOrNull()
        return 0 to JSONObject().apply {
            put("ok", true)
            put("project", projectToJson(proj, matched))
            put("manifest", manifestObj ?: JSONObject.NULL)
            put("deployment", matched?.let { deploymentItemToJson(it) } ?: JSONObject.NULL)
        }.toString()
    }

    private fun handleProjectFiles(appContext: Context, extras: Bundle?): Pair<Int, String> {
        val id = extras?.getString("id")?.trim().orEmpty()
        val proj = resolveProject(appContext, id)
        val files = ProjectRepository.listProjectFiles(proj.dir)
        val arr = JSONArray()
        for (f in files) {
            val rel = f.relativeTo(proj.dir).invariantSeparatorsPath
            arr.put(
                JSONObject().apply {
                    put("path", rel)
                    put("size", f.length())
                    put("lastModified", f.lastModified())
                    put("editable", ProjectRepository.isEditableTextFile(f))
                },
            )
        }
        return 0 to JSONObject().apply {
            put("ok", true)
            put("id", proj.id)
            put("name", proj.name)
            put("count", arr.length())
            put("files", arr)
        }.toString()
    }

    private fun handleCreateProject(appContext: Context, extras: Bundle?): Pair<Int, String> {
        val name = extras?.getString("name")?.trim().orEmpty()
        require(name.isNotEmpty()) { "Missing 'name' extra" }
        val pkg = extras?.getString("package")?.trim().orEmpty()
        val desc = extras?.getString("description")?.trim().orEmpty()
        val template = parseTemplate(extras?.getString("template"))
        val created = ProjectRepository.createProject(appContext, name, pkg, desc, template)
        return 0 to JSONObject().apply {
            put("ok", true)
            put("project", projectToJson(created, null))
        }.toString()
    }

    private fun handleDeleteProject(appContext: Context, service: XposedService?, extras: Bundle?): Pair<Int, String> {
        val id = extras?.getString("id")?.trim().orEmpty()
        val keepDeployments = isTruthy(extras, "keep_deployments")
        val proj = resolveProject(appContext, id)
        val removedDeps = if (keepDeployments) {
            0
        } else {
            runCatching {
                DeploymentRepository.removeDeploymentsForProjects(appContext, service, listOf(proj))
            }.getOrDefault(0)
        }
        val deleted = ProjectRepository.deleteProjects(listOf(proj))
        return (if (deleted > 0) 0 else 1) to JSONObject().apply {
            put("ok", deleted > 0)
            put("id", proj.id)
            put("name", proj.name)
            put("removedDeployments", removedDeps)
        }.toString()
    }

    private fun handleDeleteProjectFile(appContext: Context, extras: Bundle?): Pair<Int, String> {
        val id = extras?.getString("id")?.trim().orEmpty()
        val relPath = extras?.getString("path")?.trim().orEmpty()
        val proj = resolveProject(appContext, id)
        val target = ProjectRepository.resolveSafeProjectFile(proj.dir, relPath)
        require(target.isFile) { "File not found: $relPath" }
        val ok = target.delete()
        return (if (ok) 0 else 1) to JSONObject().apply {
            put("ok", ok)
            put("id", proj.id)
            put("path", relPath)
        }.toString()
    }

    private fun handleImportProject(appContext: Context, extras: Bundle?): Pair<Int, String> {
        val stageId = extras?.getString("stage_id")?.trim().orEmpty()
        val stageFile = stageFileFor(appContext, stageId)
        try {
            require(stageFile.isFile) { "Staged project archive not found: $stageId" }
            val targetId = extras?.getString("id")?.trim()?.takeIf { it.isNotEmpty() }
            val nameOverride = extras?.getString("name")?.trim()?.takeIf { it.isNotEmpty() }
            val pkgOverride = if (extras?.containsKey("package") == true) extras.getString("package") else null
            val modeOverride = extras?.getString("mode")?.trim()?.takeIf { it.isNotEmpty() }?.let { ProjectMode.fromRaw(it) }
            val imported = ProjectRepository.importOrUpdateProjectFromZip(
                context = appContext,
                zipFile = stageFile,
                targetId = targetId,
                nameOverride = nameOverride,
                targetPackageOverride = pkgOverride,
                modeOverride = modeOverride,
            )
            return 0 to JSONObject().apply {
                put("ok", true)
                put("project", projectToJson(imported, null))
            }.toString()
        } finally {
            runCatching { if (stageFile.exists()) stageFile.delete() }
        }
    }

    private fun handleDeployProject(appContext: Context, service: XposedService?, extras: Bundle?): Pair<Int, String> {
        val id = extras?.getString("id")?.trim().orEmpty()
        val pkgOverride = extras?.getString("package")?.trim()?.takeIf { it.isNotEmpty() }
        val launch = isTruthy(extras, "launch")
        val proj = resolveProject(appContext, id)

        if (proj.mode == ProjectMode.SANDBOX) {
            val prevCount = HostSandboxRunner.state.value.lines.size
            val ok = runBlocking { HostSandboxRunner.runProject(appContext, proj) }
            val st = HostSandboxRunner.state.value
            val newLines = if (st.lines.size >= prevCount) st.lines.drop(prevCount) else st.lines.takeLast(50)
            val logsArr = JSONArray()
            for (line in newLines) {
                logsArr.put(
                    JSONObject().apply {
                        put("level", line.level)
                        put("tag", line.tag)
                        put("msg", line.msg)
                    },
                )
            }
            return (if (ok) 0 else 1) to JSONObject().apply {
                put("ok", ok)
                put("mode", "sandbox")
                put("id", proj.id)
                put("name", proj.name)
                put("error", st.lastError)
                put("logs", logsArr)
            }.toString()
        }

        val targetPkg = (pkgOverride ?: proj.targetPackage).trim()
        val res = ProjectRepository.pushProjectToTarget(appContext, proj, service, pkgOverride)
        val launchRes = if (res.success && launch && targetPkg.isNotEmpty()) {
            TargetAppLauncher.restartAndLaunch(appContext, targetPkg)
        } else {
            null
        }
        return (if (res.success) 0 else 1) to JSONObject().apply {
            put("ok", res.success)
            put("mode", "inject")
            put("id", proj.id)
            put("name", proj.name)
            put("package", targetPkg)
            put("slot", ProjectRepository.sanitizeSlotId(proj.id))
            put("channel", res.channel)
            put("message", res.message)
            put("launched", launchRes?.launched ?: false)
            put("launchMessage", launchRes?.message ?: JSONObject.NULL)
        }.toString()
    }

    private fun findDeploymentForProject(p: SplyraProject, deployments: List<DeployedScriptItem>): DeployedScriptItem? {
        val slot = ProjectRepository.sanitizeSlotId(p.id)
        return deployments.firstOrNull { d ->
            !d.isGlobalDefault &&
                (
                    d.matchedLocalProjectId == p.id ||
                        d.projectId == p.id ||
                        (p.targetPackage.isNotEmpty() && d.packageName == p.targetPackage && d.slotId == slot)
                    )
        }
    }

    private fun projectToJson(p: SplyraProject, dep: DeployedScriptItem?): JSONObject = JSONObject().apply {
        put("id", p.id)
        put("name", p.name)
        put("version", p.version)
        put("mode", p.mode.id)
        put("package", p.targetPackage)
        put("entry", p.entry)
        put("description", p.description)
        put("fileCount", p.fileCount)
        put("logEnabled", p.logEnabled)
        put("lastModified", p.lastModified)
        put("deployed", dep != null)
        put("deployedPaused", dep?.isPaused ?: false)
        put("deployedSlot", dep?.slotId ?: JSONObject.NULL)
        put("deployedPackage", dep?.packageName ?: JSONObject.NULL)
        put("deployedBytes", dep?.totalBytes ?: 0L)
        put("deployedChannels", JSONArray().apply {
            dep?.channels?.forEach { put(it.label) }
        })
    }

    internal fun deploymentItemToJson(item: DeployedScriptItem): JSONObject = JSONObject().apply {
        put("deploymentKey", item.deploymentKey)
        put("package", item.packageName)
        put("default", item.isGlobalDefault)
        put("slot", item.slotId ?: JSONObject.NULL)
        put("projectId", item.projectId ?: JSONObject.NULL)
        put("matchedLocalProjectId", item.matchedLocalProjectId ?: JSONObject.NULL)
        put("projectName", item.projectName ?: JSONObject.NULL)
        put("projectVersion", item.projectVersion ?: JSONObject.NULL)
        put("appLabel", item.appLabel)
        put("isBundle", item.isBundle)
        put("hasResBundle", item.hasResBundle)
        put("paused", item.isPaused)
        put("logEnabled", item.logEnabled)
        put("totalBytes", item.totalBytes)
        put("lastModified", item.lastModified)
        put("channels", JSONArray().apply {
            item.channels.forEach { put(it.label) }
        })
        put("remoteFiles", JSONArray().apply {
            item.remoteFiles.forEach { put(it) }
        })
        put("mediaFiles", JSONArray().apply {
            item.mediaFiles.forEach { put(it) }
        })
    }

    private fun isTruthy(extras: Bundle?, key: String): Boolean {
        if (extras == null || !extras.containsKey(key)) return false
        val strVal = extras.getString(key)
        if (strVal != null) return strVal == "1" || strVal.equals("true", ignoreCase = true)
        return extras.getBoolean(key, false)
    }
}
