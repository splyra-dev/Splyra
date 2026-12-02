package com.kulipai.splyra.builder

import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import com.kulipai.splyra.project.ProjectRepository
import com.kulipai.splyra.project.SplyraProject
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.FilterOutputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream

enum class DexkitMode {
    AUTO,
    KEEP,
    STRIP,
}

data class ApkBuildConfig(
    val moduleName: String,
    val applicationId: String,
    val versionName: String,
    val versionCode: Int,
    val description: String,
    val author: String,
    val scopes: List<String>,
    val dexkitMode: DexkitMode = DexkitMode.AUTO,
    val launcherIcon: Boolean = false,
    val debugRepl: Boolean = false,
    val sessionLog: Boolean = false,
    val staticScope: Boolean = false,
    val stripCustomPage: Boolean = false,
    val iconPngBytes: ByteArray? = null,
)

data class ApkBuildResult(
    val apkFile: File,
    val contentUri: Uri,
    val applicationId: String,
    val versionName: String,
    val versionCode: Int,
    val sizeBytes: Long,
    val dexkitIncluded: Boolean,
)

object StandaloneApkBuilder {
    private const val FIXED_DOS_EPOCH_MS = 315532800000L // 1980-01-01 00:00:00
    private val ANDROID_PKG_REGEX = Regex("""^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$""")
    private val DEXKIT_USAGE_REGEX = Regex("""require\s*\(\s*['"]Dex['"]\s*\)|require\s+['"]Dex['"]|\bJava\.dex\b""")
    private val LIB_DEXKIT_REGEX = Regex("""^lib/[^/]+/libdexkit\.so$""")
    private val RES_LAUNCHER_ICON_REGEX = Regex("""^res/.*ic_launcher.*\.png$""")

    private val SIGNATURE_META_FILES = setOf("META-INF/MANIFEST.MF")
    private val INJECTED_REPLACE_ENTRIES = setOf(
        "assets/splyra_code.sly",
        "assets/splyra_res.sly",
        "assets/splyra_standalone.json",
        "META-INF/xposed/scope.list",
        "META-INF/xposed/module.prop",
    )

    fun loadDefaultConfig(project: SplyraProject): ApkBuildConfig {
        val manifestFile = File(project.dir, "splyra.json")
        val json = runCatching {
            if (manifestFile.isFile) JSONObject(manifestFile.readText(Charsets.UTF_8)) else null
        }.getOrNull()
        val buildCfg = json?.optJSONObject("build")

        val modName = json?.optString("name", "")?.takeIf { it.isNotBlank() } ?: project.name
        val explicitId = json?.optString("id", "")?.takeIf { it.isNotBlank() }
            ?: json?.optString("applicationId", "")?.takeIf { it.isNotBlank() }
        val appId = explicitId ?: deriveDefaultAppId(modName)
        val verName = json?.optString("version", "")?.takeIf { it.isNotBlank() } ?: project.version
        val verCode = json?.optInt("versionCode", 1)?.takeIf { it > 0 } ?: 1
        val desc = json?.optString("description", "")?.takeIf { it.isNotBlank() }
            ?: project.description.ifBlank { "Splyra Module ($modName)" }
        val author = json?.optString("author", "")?.trim().orEmpty()

        val scopes = mutableListOf<String>()
        val scopeArr = json?.optJSONArray("scope")
        if (scopeArr != null && scopeArr.length() > 0) {
            for (i in 0 until scopeArr.length()) {
                val item = scopeArr.optString(i, "").trim()
                if (item.isNotEmpty() && item !in scopes) scopes.add(item)
            }
        } else if (project.targetPackage.isNotBlank()) {
            scopes.add(project.targetPackage.trim())
        }

        val dexkitMode = when (buildCfg?.opt("dexkit")?.toString()?.lowercase()) {
            "true" -> DexkitMode.KEEP
            "false" -> DexkitMode.STRIP
            else -> DexkitMode.AUTO
        }
        val launcherIcon = buildCfg?.optBoolean("launcherIcon", false)
            ?: json?.optBoolean("launcherIcon", false)
            ?: false

        return ApkBuildConfig(
            moduleName = modName,
            applicationId = appId,
            versionName = verName,
            versionCode = verCode,
            description = desc,
            author = author,
            scopes = scopes,
            dexkitMode = dexkitMode,
            launcherIcon = launcherIcon,
            debugRepl = buildCfg?.optBoolean("debugRepl", false) ?: false,
            sessionLog = buildCfg?.optBoolean("sessionLog", false) ?: false,
            staticScope = buildCfg?.optBoolean("staticScope", false) ?: false,
            stripCustomPage = json?.opt("page") == false,
        )
    }

    fun detectUsesDexkit(projectDir: File): Boolean {
        val walkRoot = File(projectDir, "src").takeIf { it.isDirectory } ?: projectDir
        val skipDirs = setOf(".git", ".splyra", "__pycache__", "assets", "dex", "libs", "dist", "build")
        return walkRoot.walkTopDown()
            .onEnter { d -> d.name !in skipDirs }
            .filter { it.isFile && it.name.endsWith(".lua", ignoreCase = true) }
            .any { file ->
                runCatching { DEXKIT_USAGE_REGEX.containsMatchIn(file.readText(Charsets.UTF_8)) }
                    .getOrDefault(false)
            }
    }

    fun deriveDefaultAppId(modName: String): String {
        val raw = modName.trim()
        val ascii = raw.replace(Regex("""[^A-Za-z0-9_]+"""), "_").trim('_').lowercase()
        val hasNonAsciiOrEmpty = ascii.isEmpty() || raw.any { it.code > 127 }
        var slug = if (hasNonAsciiOrEmpty) {
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(raw.toByteArray(Charsets.UTF_8))
                .take(3)
                .joinToString("") { "%02x".format(it) }
            if (ascii.isNotEmpty()) "${ascii}_$digest" else "mod_$digest"
        } else {
            ascii
        }
        if (slug.isEmpty() || !slug[0].isLetter()) {
            slug = "m_$slug"
        }
        return "com.splyra.mod.$slug"
    }

    fun build(
        context: Context,
        project: SplyraProject,
        stubApk: File,
        config: ApkBuildConfig,
        onStage: (String) -> Unit = {},
    ): ApkBuildResult {
        require(config.moduleName.isNotBlank()) { "Module name cannot be empty" }
        require(ANDROID_PKG_REGEX.matches(config.applicationId)) {
            "Invalid Android package ID: ${config.applicationId}"
        }
        require(config.versionCode > 0) { "Version code must be > 0" }
        val validation = AxmlPatcher.validateStubApk(stubApk)
        require(validation.valid) { validation.errorMessage ?: "Invalid stub APK" }

        onStage("pack")
        val (codeEntries, resEntries) = ProjectRepository.collectRuntimeBundles(
            projectDir = project.dir,
            stripCustomPage = config.stripCustomPage,
        )
        val codeBytes = ProjectRepository.buildZipStoredBytes(codeEntries)
        val resBytes = if (resEntries.isNotEmpty()) ProjectRepository.buildZipStoredBytes(resEntries) else null

        val useDexkit = when (config.dexkitMode) {
            DexkitMode.KEEP -> true
            DexkitMode.STRIP -> false
            DexkitMode.AUTO -> detectUsesDexkit(project.dir)
        }

        val standaloneMeta = JSONObject().apply {
            put("standalone", true)
            put("id", config.applicationId)
            put("name", config.moduleName)
            put("version", config.versionName)
            put("versionCode", config.versionCode)
            put("author", config.author)
            put("description", config.description)
            put("debugRepl", config.debugRepl)
            put("sessionLog", config.sessionLog)
            put("launcherIcon", config.launcherIcon)
        }.toString(2).toByteArray(Charsets.UTF_8)

        val scopeBytes = if (config.scopes.isNotEmpty()) {
            (config.scopes.joinToString("\n") + "\n").toByteArray(Charsets.UTF_8)
        } else {
            ByteArray(0)
        }

        val modulePropBytes = (
            "minApiVersion=101\n" +
                "targetApiVersion=102\n" +
                "staticScope=${if (config.staticScope) "true" else "false"}\n" +
                "autoHotReload=false\n"
            ).toByteArray(Charsets.UTF_8)

        val safeBase = config.moduleName
            .replace(Regex("""[^A-Za-z0-9._\u4e00-\u9fa5-]+"""), "_")
            .trim('_')
            .ifEmpty { project.id }
        val safeVer = config.versionName
            .replace(Regex("""[^A-Za-z0-9._-]+"""), "_")
            .trim('_')
            .ifEmpty { "1.0.0" }

        val exportDir = File(context.cacheDir, "exports").apply { mkdirs() }
        val alignedTmp = File(exportDir, ".aligned-${System.currentTimeMillis()}.apk")
        val finalApk = File(exportDir, "$safeBase-$safeVer.apk")
        if (finalApk.exists()) finalApk.delete()

        try {
            onStage("patch")
            ZipFile(stubApk).use { inZf ->
                val arscEntry = inZf.getEntry("resources.arsc")
                val targetIconEntry = if (config.iconPngBytes != null && arscEntry != null) {
                    val arscRaw = inZf.getInputStream(arscEntry).use { it.readBytes() }
                    AxmlPatcher.extractIconEntryFromArsc(arscRaw)
                } else {
                    null
                }

                val countingOut = CountingOutputStream(FileOutputStream(alignedTmp))
                ZipOutputStream(countingOut).use { zos ->
                    val entries = inZf.entries()
                    while (entries.hasMoreElements()) {
                        val info = entries.nextElement()
                        if (info.isDirectory) continue
                        val fn = info.name
                        if (fn.startsWith("META-INF/") && (
                                fn in SIGNATURE_META_FILES ||
                                    fn.endsWith(".SF") ||
                                    fn.endsWith(".RSA") ||
                                    fn.endsWith(".DSA") ||
                                    fn.endsWith(".EC")
                                )
                        ) {
                            continue
                        }
                        if (!useDexkit && LIB_DEXKIT_REGEX.matches(fn)) {
                            continue
                        }
                        if (fn in INJECTED_REPLACE_ENTRIES) {
                            continue
                        }

                        var data = inZf.getInputStream(info).use { it.readBytes() }
                        when {
                            fn == "AndroidManifest.xml" -> {
                                data = AxmlPatcher.patchManifest(
                                    axmlBytes = data,
                                    replacements = mapOf(
                                        AxmlPatcher.STUB_PLACEHOLDER_PKG to config.applicationId,
                                        AxmlPatcher.STUB_PLACEHOLDER_VER_NAME to config.versionName,
                                        AxmlPatcher.STUB_PLACEHOLDER_LABEL to config.moduleName,
                                    ),
                                    versionCode = config.versionCode,
                                    launcherIcon = config.launcherIcon,
                                )
                            }

                            fn == "resources.arsc" -> {
                                data = AxmlPatcher.patchResourcesArsc(
                                    arscBytes = data,
                                    newPackageName = config.applicationId,
                                    description = config.description,
                                )
                            }

                            config.iconPngBytes != null && (
                                fn == targetIconEntry ||
                                    (targetIconEntry == null && RES_LAUNCHER_ICON_REGEX.matches(fn))
                                ) -> {
                                data = config.iconPngBytes
                            }
                        }

                        val mustStore = info.method == ZipEntry.STORED ||
                            fn == "resources.arsc" ||
                            fn.endsWith(".so") ||
                            fn.endsWith(".png")
                        val alignBytes = when {
                            !mustStore -> 1
                            fn.endsWith(".so") -> 16384
                            else -> 4
                        }
                        writeAlignedEntry(zos, countingOut, fn, data, stored = mustStore, alignment = alignBytes)
                    }

                    writeAlignedEntry(zos, countingOut, "assets/splyra_standalone.json", standaloneMeta, stored = false, alignment = 1)
                    writeAlignedEntry(zos, countingOut, "assets/splyra_code.sly", codeBytes, stored = true, alignment = 4)
                    if (resBytes != null) {
                        writeAlignedEntry(zos, countingOut, "assets/splyra_res.sly", resBytes, stored = true, alignment = 4)
                    }
                    writeAlignedEntry(zos, countingOut, "META-INF/xposed/scope.list", scopeBytes, stored = false, alignment = 1)
                    writeAlignedEntry(zos, countingOut, "META-INF/xposed/module.prop", modulePropBytes, stored = false, alignment = 1)
                }
            }

            onStage("sign")
            val identity = ApkSignerHelper.ensureLocalSigningIdentity(context)
            ApkSignerHelper.signAndVerifyApk(alignedTmp, finalApk, identity)

            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", finalApk)
            return ApkBuildResult(
                apkFile = finalApk,
                contentUri = uri,
                applicationId = config.applicationId,
                versionName = config.versionName,
                versionCode = config.versionCode,
                sizeBytes = finalApk.length(),
                dexkitIncluded = useDexkit,
            )
        } finally {
            if (alignedTmp.exists()) alignedTmp.delete()
        }
    }

    private fun writeAlignedEntry(
        zos: ZipOutputStream,
        countingOut: CountingOutputStream,
        name: String,
        data: ByteArray,
        stored: Boolean,
        alignment: Int,
    ) {
        zos.flush()
        val entry = ZipEntry(name)
        entry.time = FIXED_DOS_EPOCH_MS
        if (stored) {
            val crc = CRC32().apply { update(data) }
            entry.method = ZipEntry.STORED
            entry.size = data.size.toLong()
            entry.compressedSize = data.size.toLong()
            entry.crc = crc.value
            if (alignment > 1) {
                val nameLen = name.toByteArray(Charsets.UTF_8).size
                val headerWithoutExtra = countingOut.bytesWritten + 30L + nameLen
                val rem = (headerWithoutExtra % alignment).toInt()
                val pad = if (rem == 0) 0 else alignment - rem
                if (pad > 0) {
                    entry.extra = ByteArray(pad)
                }
            }
        } else {
            entry.method = ZipEntry.DEFLATED
        }
        zos.putNextEntry(entry)
        zos.write(data)
        zos.closeEntry()
        zos.flush()
    }

    private class CountingOutputStream(out: OutputStream) : FilterOutputStream(out) {
        var bytesWritten: Long = 0L
            private set

        override fun write(b: Int) {
            out.write(b)
            bytesWritten++
        }

        override fun write(b: ByteArray, off: Int, len: Int) {
            out.write(b, off, len)
            bytesWritten += len
        }
    }
}
