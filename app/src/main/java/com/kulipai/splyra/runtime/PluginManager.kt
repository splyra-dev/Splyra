package com.kulipai.splyra.runtime

import android.content.Context
import android.net.Uri
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream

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
)

object PluginManager {
    private val SAFE_MOD_NAME_RE = Regex("^[A-Za-z][A-Za-z0-9_]{0,62}$")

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

    fun importPluginFromUri(context: Context, uri: Uri): Result<PluginInfo> = runCatching {
        check(ensureSandboxReady(context)) { "Native sandbox library failed to load" }
        val tmpDir = File(context.cacheDir, "plugin_probe").apply { mkdirs() }
        val tmpFile = File(tmpDir, "probe_${System.currentTimeMillis()}.so")
        try {
            context.contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(tmpFile).use { fos ->
                    input.copyTo(fos)
                }
            } ?: throw IllegalStateException("Cannot open selected file")

            require(tmpFile.length() > 64L) { "Selected file is too small to be a valid ELF .so" }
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

    fun removePlugin(context: Context, plugin: PluginInfo): Boolean {
        if (plugin.source != "imported" || plugin.path.isBlank()) return false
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
}
