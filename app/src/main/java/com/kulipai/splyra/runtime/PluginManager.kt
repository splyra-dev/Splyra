package com.kulipai.splyra.runtime

import android.content.Context
import android.net.Uri
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.zip.ZipInputStream

data class OfficialPluginSpec(
    val moduleName: String,
    val alias: String,
    val pluginId: String,
    val repo: String,
    val releasesUrl: String,
    val license: String,
    val supportedAbis: List<String>,
)

data class PluginInfo(
    val moduleName: String,
    val pluginId: String,
    val version: String,
    val description: String,
    val abiVersion: Int,
    val loaded: Boolean,
    val available: Boolean,
    val installed: Boolean,
    val source: String, // "imported", "bundled", "none"
    val path: String,
    val error: String,
) {
    fun toJsonObject(): JSONObject = JSONObject().apply {
        put("module", moduleName)
        put("pluginId", pluginId)
        put("version", version)
        put("description", description)
        put("abiVersion", abiVersion)
        put("loaded", loaded)
        put("available", available)
        put("installed", installed)
        put("source", source)
        put("path", path)
        put("error", error)
    }
}

object PluginManager {
    private val SAFE_MOD_NAME_RE = Regex("^[A-Za-z][A-Za-z0-9_]{0,62}$")
    private const val MAX_EXTRACTED_SO_BYTES = 64L * 1024L * 1024L

    val OFFICIAL_CATALOG: List<OfficialPluginSpec> = listOf(
        OfficialPluginSpec(
            moduleName = "Emu",
            alias = "emu",
            pluginId = "splyra-emu",
            repo = "splyra-dev/splyra-emu",
            releasesUrl = "https://github.com/splyra-dev/splyra-emu/releases",
            license = "GPL-2.0-only",
            supportedAbis = listOf("arm64-v8a"),
        ),
    )

    fun primaryAbi(): String = Build.SUPPORTED_ABIS.firstOrNull()?.ifBlank { null } ?: "arm64-v8a"

    fun pluginsDir(context: Context): File =
        File(context.filesDir, "plugins/${primaryAbi()}").apply { mkdirs() }

    fun ensureSandboxReady(context: Context): Boolean {
        if (!HostSandboxNative.ensureLoaded()) return false
        val pdir = pluginsDir(context).absolutePath
        val ndir = context.applicationInfo.nativeLibraryDir.orEmpty()
        return runCatching {
            HostSandboxNative.nativeInitSandbox(pdir, ndir)
        }.getOrDefault(false)
    }

    fun listPlugins(context: Context): List<PluginInfo> {
        if (!ensureSandboxReady(context)) return emptyList()
        val raw = runCatching { HostSandboxNative.nativeListPluginsJson() }.getOrElse { return emptyList() }
        return parsePluginsJson(raw)
    }

    fun listPluginsPayloadJson(context: Context): String {
        val plugins = listPlugins(context)
        val arr = JSONArray()
        for (p in plugins) {
            arr.put(p.toJsonObject())
        }
        return JSONObject().apply {
            put("abi", primaryAbi())
            put("abiVersion", 1)
            put("pluginsDir", pluginsDir(context).absolutePath)
            put("plugins", arr)
        }.toString()
    }

    fun parsePluginsJson(raw: String): List<PluginInfo> {
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        val out = ArrayList<PluginInfo>(arr.length())
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val modName = obj.optString("module", "").trim()
            if (modName.isEmpty()) continue
            out.add(
                PluginInfo(
                    moduleName = modName,
                    pluginId = obj.optString("pluginId", modName),
                    version = obj.optString("version", ""),
                    description = obj.optString("description", ""),
                    abiVersion = obj.optInt("abiVersion", 1),
                    loaded = obj.optBoolean("loaded", false),
                    available = obj.optBoolean("available", false),
                    installed = obj.optBoolean("installed", false),
                    source = obj.optString("source", "none"),
                    path = obj.optString("path", ""),
                    error = obj.optString("error", ""),
                ),
            )
        }
        return out
    }

    internal fun extractSoFromZip(
        zipFile: File,
        destSoFile: File,
        preferredAbi: String = "arm64-v8a",
    ): Boolean {
        if (!zipFile.isFile) return false
        var bestEntryName: String? = null
        var bestScore = Int.MIN_VALUE

        ZipInputStream(BufferedInputStream(FileInputStream(zipFile))).use { zis ->
            var entry = zis.nextEntry
            while (entry != null) {
                if (!entry.isDirectory) {
                    val name = entry.name.replace('\\', '/')
                    val segments = name.split('/')
                    val safe = segments.none { it == ".." }
                    val base = segments.lastOrNull().orEmpty()
                    if (safe && base.endsWith(".so", ignoreCase = true) && !base.startsWith("._")) {
                        var score = 0
                        if (base.startsWith("libsplyra_", ignoreCase = true)) score += 100
                        if (name.contains("/$preferredAbi/", ignoreCase = true) ||
                            name.contains(preferredAbi, ignoreCase = true)
                        ) {
                            score += 50
                        }
                        if (!name.contains('/')) score += 10
                        if (score > bestScore) {
                            bestScore = score
                            bestEntryName = name
                        }
                    }
                }
                zis.closeEntry()
                entry = zis.nextEntry
            }
        }

        val targetEntry = bestEntryName ?: return false
        ZipInputStream(BufferedInputStream(FileInputStream(zipFile))).use { zis ->
            var entry = zis.nextEntry
            while (entry != null) {
                val norm = entry.name.replace('\\', '/')
                if (!entry.isDirectory && norm == targetEntry) {
                    destSoFile.parentFile?.mkdirs()
                    FileOutputStream(destSoFile).use { fos ->
                        val buf = ByteArray(16 * 1024)
                        var total = 0L
                        while (true) {
                            val n = zis.read(buf)
                            if (n <= 0) break
                            total += n
                            if (total > MAX_EXTRACTED_SO_BYTES) {
                                throw IllegalStateException("Extracted .so exceeds 64 MiB limit")
                            }
                            fos.write(buf, 0, n)
                        }
                    }
                    return destSoFile.length() > 64L
                }
                zis.closeEntry()
                entry = zis.nextEntry
            }
        }
        return false
    }

    private fun readMagic4(file: File): ByteArray {
        val magic = ByteArray(4)
        FileInputStream(file).use { fis ->
            var off = 0
            while (off < 4) {
                val n = fis.read(magic, off, 4 - off)
                if (n <= 0) break
                off += n
            }
        }
        return magic
    }

    private fun isZipMagic(magic: ByteArray): Boolean =
        magic.size >= 4 &&
            magic[0] == 0x50.toByte() &&
            magic[1] == 0x4B.toByte() &&
            magic[2] == 0x03.toByte() &&
            magic[3] == 0x04.toByte()

    private fun isElfMagic(magic: ByteArray): Boolean =
        magic.size >= 4 &&
            magic[0] == 0x7F.toByte() &&
            magic[1] == 'E'.code.toByte() &&
            magic[2] == 'L'.code.toByte() &&
            magic[3] == 'F'.code.toByte()

    fun importPluginFromFile(context: Context, sourceFile: File): Result<PluginInfo> = runCatching {
        check(ensureSandboxReady(context)) { "Native sandbox library failed to load" }
        require(sourceFile.isFile && sourceFile.length() > 64L) {
            "Selected file is missing or too small to be a valid plugin"
        }

        val probeDir = File(context.cacheDir, "plugin_probe").apply { mkdirs() }
        val tmpFile = File(probeDir, "probe_${System.currentTimeMillis()}.so")
        try {
            val magic = readMagic4(sourceFile)
            when {
                isZipMagic(magic) -> {
                    val extracted = extractSoFromZip(sourceFile, tmpFile, primaryAbi())
                    check(extracted) { "ZIP archive does not contain a valid .so plugin" }
                }
                isElfMagic(magic) -> {
                    sourceFile.copyTo(tmpFile, overwrite = true)
                }
                else -> {
                    throw IllegalArgumentException("Unsupported plugin file format (expected .so or .zip)")
                }
            }

            require(tmpFile.length() > 64L) { "Extracted plugin .so is too small" }
            tmpFile.setReadable(true, false)
            tmpFile.setExecutable(true, false)

            val probeRaw = HostSandboxNative.nativeProbePluginSo(tmpFile.absolutePath)
            val probe = JSONObject(probeRaw)
            if (!probe.optBoolean("ok", false)) {
                throw IllegalStateException(probe.optString("error", "Invalid Splyra plugin .so"))
            }

            val rawMod = probe.optString("module", "Custom").trim()
            val modName = if (SAFE_MOD_NAME_RE.matches(rawMod)) rawMod else "Custom"
            val soName = "libsplyra_${modName.lowercase()}.so"
            val destFile = File(pluginsDir(context), soName)
            tmpFile.copyTo(destFile, overwrite = true)
            destFile.setReadable(true, false)
            destFile.setExecutable(true, false)

            // Re-register search dirs so new plugin is preloaded immediately
            ensureSandboxReady(context)

            PluginInfo(
                moduleName = modName,
                pluginId = probe.optString("pluginId", modName),
                version = probe.optString("version", "0.1.0"),
                description = probe.optString("description", ""),
                abiVersion = probe.optInt("abiVersion", 1),
                loaded = false,
                available = false,
                installed = true,
                source = "imported",
                path = destFile.absolutePath,
                error = "",
            )
        } finally {
            tmpFile.delete()
        }
    }

    fun importPluginFromUri(context: Context, uri: Uri): Result<PluginInfo> = runCatching {
        val probeDir = File(context.cacheDir, "plugin_probe").apply { mkdirs() }
        val tmpInput = File(probeDir, "uri_${System.currentTimeMillis()}.bin")
        try {
            context.contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(tmpInput).use { fos ->
                    input.copyTo(fos)
                }
            } ?: throw IllegalStateException("Cannot open selected file")

            importPluginFromFile(context, tmpInput).getOrThrow()
        } finally {
            tmpInput.delete()
        }
    }

    fun removePlugin(context: Context, plugin: PluginInfo): Boolean {
        if ((plugin.source != "imported" && plugin.source != "user") || plugin.path.isBlank()) return false
        val pdirCanonical = pluginsDir(context).canonicalPath
        val target = File(plugin.path)
        val targetCanonical = runCatching { target.canonicalPath }.getOrNull() ?: return false
        if (!targetCanonical.startsWith(pdirCanonical + File.separator)) return false
        val deleted = target.delete()
        if (deleted) {
            ensureSandboxReady(context)
        }
        return deleted
    }

    fun removePluginByName(context: Context, name: String): Result<PluginInfo> = runCatching {
        val needle = name.trim()
        require(needle.isNotEmpty()) { "Plugin name must not be empty" }
        val catalogMatch = OFFICIAL_CATALOG.firstOrNull {
            it.alias.equals(needle, ignoreCase = true) ||
                it.moduleName.equals(needle, ignoreCase = true) ||
                it.pluginId.equals(needle, ignoreCase = true)
        }
        val targetMod = catalogMatch?.moduleName
        val plugins = listPlugins(context)
        val matched = plugins.firstOrNull { p ->
            p.moduleName.equals(needle, ignoreCase = true) ||
                p.pluginId.equals(needle, ignoreCase = true) ||
                (targetMod != null && p.moduleName.equals(targetMod, ignoreCase = true))
        } ?: throw IllegalStateException("Plugin not found: $needle")

        check(matched.installed) { "Plugin '${matched.moduleName}' is not installed" }
        check(matched.source == "imported" || matched.source == "user") {
            "Plugin '${matched.moduleName}' (source=${matched.source}) cannot be removed"
        }
        check(removePlugin(context, matched)) { "Failed to delete plugin '${matched.moduleName}'" }
        matched.copy(installed = false, loaded = false, available = false, source = "none", path = "")
    }
}
