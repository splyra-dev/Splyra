package com.kulipai.splyra.builder

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import com.kulipai.splyra.BuildConfig
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

data class StubTemplateInfo(
    val fileName: String,
    val file: File,
    val sizeBytes: Long,
    val source: String,
    val versionTag: String,
    val isActive: Boolean,
    val addedAt: Long,
)

data class RemoteStubRelease(
    val repo: String,
    val tagName: String,
    val version: String,
    val assetName: String,
    val assetUrl: String,
    val assetSize: Long,
    val sha256Url: String?,
    val releaseUrl: String,
)

object StubTemplateManager {
    const val DEFAULT_REPO = "splyra-dev/Splyra"

    private const val DIR_NAME = "stub_templates"
    private const val META_FILE = "meta.json"
    private val SEMVER_REGEX = Regex("""(\d+)\.(\d+)(?:\.(\d+))?""")
    private val SHA256_LINE_REGEX = Regex("""^([0-9a-fA-F]{64})\s+\*?(.+)$""")

    fun templatesDir(context: Context): File =
        File(context.filesDir, DIR_NAME).apply { mkdirs() }

    fun listLocalStubs(context: Context): List<StubTemplateInfo> {
        val dir = templatesDir(context)
        val meta = readMeta(dir)
        var activeName = meta.optString("active", "").takeIf { it.isNotBlank() }
        val entries = meta.optJSONObject("entries") ?: JSONObject()

        val apkFiles = dir.listFiles()
            ?.filter { it.isFile && it.name.endsWith(".apk", ignoreCase = true) && !it.name.startsWith(".") }
            ?.sortedByDescending { it.lastModified() }
            .orEmpty()

        if (activeName == null || apkFiles.none { it.name == activeName }) {
            activeName = apkFiles.firstOrNull()?.name
            if (activeName != null) {
                meta.put("active", activeName)
                writeMeta(dir, meta)
            }
        }

        return apkFiles.map { file ->
            val entry = entries.optJSONObject(file.name)
            val source = entry?.optString("source", "")?.takeIf { it.isNotBlank() } ?: "imported"
            val version = entry?.optString("version", "")?.takeIf { it.isNotBlank() }
                ?: parseVersionFromName(file.name)
                ?: "custom"
            val addedAt = entry?.optLong("addedAt", file.lastModified()) ?: file.lastModified()
            StubTemplateInfo(
                fileName = file.name,
                file = file,
                sizeBytes = file.length(),
                source = source,
                versionTag = version,
                isActive = file.name == activeName,
                addedAt = addedAt,
            )
        }
    }

    fun getActiveStub(context: Context): StubTemplateInfo? {
        val list = listLocalStubs(context)
        return list.firstOrNull { it.isActive } ?: list.firstOrNull()
    }

    fun setActiveStub(context: Context, fileName: String): Boolean {
        val dir = templatesDir(context)
        val target = File(dir, fileName)
        if (!target.isFile) return false
        val meta = readMeta(dir)
        meta.put("active", fileName)
        writeMeta(dir, meta)
        return true
    }

    fun deleteStub(context: Context, fileName: String): Boolean {
        val dir = templatesDir(context)
        val target = File(dir, fileName)
        val deleted = if (target.exists()) target.delete() else false
        val meta = readMeta(dir)
        meta.optJSONObject("entries")?.remove(fileName)
        if (meta.optString("active") == fileName) {
            meta.remove("active")
        }
        writeMeta(dir, meta)
        listLocalStubs(context) // Refresh active pointer if remaining files exist
        return deleted
    }

    fun importStubFromUri(context: Context, uri: Uri): StubTemplateInfo {
        val dir = templatesDir(context)
        val rawName = queryDisplayName(context, uri)
            ?.trim()
            ?.replace(Regex("""[^A-Za-z0-9._+-]+"""), "_")
            ?.takeIf { it.isNotBlank() }
            ?: "imported-stub-${System.currentTimeMillis()}.apk"
        val cleanName = if (rawName.endsWith(".apk", ignoreCase = true)) rawName else "$rawName.apk"

        val tmpFile = File(dir, ".import-${System.currentTimeMillis()}.tmp")
        try {
            val input = context.contentResolver.openInputStream(uri)
                ?: error("Cannot open selected file")
            input.use { src ->
                FileOutputStream(tmpFile).use { dst ->
                    src.copyTo(dst)
                }
            }
            val validation = AxmlPatcher.validateStubApk(tmpFile)
            require(validation.valid) {
                validation.errorMessage ?: "Invalid stub APK"
            }

            var finalName = cleanName
            var dest = File(dir, finalName)
            var suffix = 2
            val base = cleanName.removeSuffix(".apk")
            while (dest.exists()) {
                finalName = "${base}_$suffix.apk"
                dest = File(dir, finalName)
                suffix++
            }
            if (!tmpFile.renameTo(dest)) {
                tmpFile.copyTo(dest, overwrite = true)
                tmpFile.delete()
            }

            val meta = readMeta(dir)
            val entries = meta.optJSONObject("entries") ?: JSONObject().also { meta.put("entries", it) }
            entries.put(
                finalName,
                JSONObject().apply {
                    put("source", "imported")
                    put("version", parseVersionFromName(finalName) ?: "imported")
                    put("addedAt", System.currentTimeMillis())
                },
            )
            meta.put("active", finalName)
            writeMeta(dir, meta)

            return StubTemplateInfo(
                fileName = finalName,
                file = dest,
                sizeBytes = dest.length(),
                source = "imported",
                versionTag = parseVersionFromName(finalName) ?: "imported",
                isActive = true,
                addedAt = System.currentTimeMillis(),
            )
        } finally {
            if (tmpFile.exists()) tmpFile.delete()
        }
    }

    fun fetchLatestRemoteStub(repo: String = DEFAULT_REPO): RemoteStubRelease {
        val url = "https://api.github.com/repos/$repo/releases?per_page=20"
        val jsonText = httpGetText(url, accept = "application/vnd.github+json")
        val releases = JSONArray(jsonText)

        var best: Pair<Triple<Int, Int, Int>, RemoteStubRelease>? = null
        val appTagRegex = Regex("""^v\d""")

        for (i in 0 until releases.length()) {
            val rel = releases.optJSONObject(i) ?: continue
            if (rel.optBoolean("draft", false) || rel.optBoolean("prerelease", false)) continue
            val tag = rel.optString("tag_name", "")
            if (!appTagRegex.containsMatchIn(tag)) continue

            val assets = rel.optJSONArray("assets") ?: continue
            var stubObj: JSONObject? = null
            var shaUrl: String? = null
            for (j in 0 until assets.length()) {
                val asset = assets.optJSONObject(j) ?: continue
                val name = asset.optString("name", "")
                val dlUrl = asset.optString("browser_download_url", "")
                if (dlUrl.isBlank()) continue
                if (name == "SHA256SUMS.txt") {
                    shaUrl = dlUrl
                } else if (name.startsWith("Splyra-stub-") && name.endsWith(".apk")) {
                    val existing = stubObj
                    if (existing == null || compareSemver(parseSemver(name), parseSemver(existing.optString("name"))) > 0) {
                        stubObj = asset
                    }
                }
            }
            if (stubObj == null) continue

            val assetName = stubObj.getString("name")
            val candidate = RemoteStubRelease(
                repo = repo,
                tagName = tag,
                version = parseVersionFromName(tag) ?: tag,
                assetName = assetName,
                assetUrl = stubObj.getString("browser_download_url"),
                assetSize = stubObj.optLong("size", 0L),
                sha256Url = shaUrl,
                releaseUrl = rel.optString("html_url", ""),
            )
            val semver = parseSemver(tag) ?: parseSemver(assetName) ?: Triple(0, 0, 0)
            if (best == null || compareSemver(semver, best.first) > 0) {
                best = semver to candidate
            }
        }

        return best?.second ?: error("No SPLYRA release containing Splyra-stub-*.apk found")
    }

    fun downloadStub(
        context: Context,
        release: RemoteStubRelease,
        onProgress: (downloadedBytes: Long, totalBytes: Long) -> Unit = { _, _ -> },
    ): StubTemplateInfo {
        val dir = templatesDir(context)
        val tmpFile = File(dir, ".download-${System.currentTimeMillis()}.tmp")
        try {
            val checksums = release.sha256Url?.let { shaUrl ->
                runCatching { parseSha256Sums(httpGetText(shaUrl, accept = "text/plain")) }.getOrNull()
            }
            val expectedSha = checksums?.get(release.assetName)

            val conn = (URL(release.assetUrl).openConnection() as HttpURLConnection).apply {
                instanceFollowRedirects = true
                connectTimeout = 15_000
                readTimeout = 60_000
                setRequestProperty("User-Agent", "Splyra-Android/${BuildConfig.VERSION_NAME}")
                setRequestProperty("Accept", "application/octet-stream")
            }
            val status = conn.responseCode
            if (status !in 200..299) {
                error("Download failed (HTTP $status)")
            }
            val total = conn.contentLengthLong.takeIf { it > 0L } ?: release.assetSize
            var downloaded = 0L
            conn.inputStream.use { rawIn ->
                val bis = BufferedInputStream(rawIn)
                FileOutputStream(tmpFile).use { fos ->
                    val buf = ByteArray(16 * 1024)
                    while (true) {
                        val read = bis.read(buf)
                        if (read <= 0) break
                        fos.write(buf, 0, read)
                        downloaded += read
                        onProgress(downloaded, total)
                    }
                }
            }

            if (checksums != null && checksums.isNotEmpty()) {
                val expected = expectedSha
                    ?: error("SHA256SUMS.txt does not list ${release.assetName}")
                val actual = sha256Hex(tmpFile)
                if (!actual.equals(expected, ignoreCase = true)) {
                    error("SHA-256 mismatch for ${release.assetName}")
                }
            }

            val validation = AxmlPatcher.validateStubApk(tmpFile)
            require(validation.valid) {
                validation.errorMessage ?: "Downloaded APK is not a valid Splyra stub"
            }

            val dest = File(dir, release.assetName)
            if (dest.exists()) dest.delete()
            if (!tmpFile.renameTo(dest)) {
                tmpFile.copyTo(dest, overwrite = true)
                tmpFile.delete()
            }

            val meta = readMeta(dir)
            val entries = meta.optJSONObject("entries") ?: JSONObject().also { meta.put("entries", it) }

            // Prune superseded online stub downloads while keeping manually imported stubs
            val onlineKeys = mutableListOf<String>()
            val keyIter = entries.keys()
            while (keyIter.hasNext()) {
                val k = keyIter.next()
                val obj = entries.optJSONObject(k)
                if (k != release.assetName && obj?.optString("source") == "online") {
                    onlineKeys.add(k)
                }
            }
            for (oldKey in onlineKeys) {
                File(dir, oldKey).delete()
                entries.remove(oldKey)
            }

            entries.put(
                release.assetName,
                JSONObject().apply {
                    put("source", "online")
                    put("version", release.tagName)
                    put("addedAt", System.currentTimeMillis())
                },
            )
            meta.put("active", release.assetName)
            writeMeta(dir, meta)

            return StubTemplateInfo(
                fileName = release.assetName,
                file = dest,
                sizeBytes = dest.length(),
                source = "online",
                versionTag = release.tagName,
                isActive = true,
                addedAt = System.currentTimeMillis(),
            )
        } finally {
            if (tmpFile.exists()) tmpFile.delete()
        }
    }

    private fun httpGetText(url: String, accept: String): String {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            instanceFollowRedirects = true
            connectTimeout = 15_000
            readTimeout = 20_000
            setRequestProperty("User-Agent", "Splyra-Android/${BuildConfig.VERSION_NAME}")
            setRequestProperty("Accept", accept)
        }
        val code = conn.responseCode
        if (code !in 200..299) {
            val errDetail = runCatching { conn.errorStream?.bufferedReader()?.readText() }.getOrNull()
            if (code == 403 && errDetail?.contains("rate limit", ignoreCase = true) == true) {
                error("GitHub API rate limit exceeded (HTTP 403)")
            }
            error("HTTP $code from GitHub")
        }
        return conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
    }

    private fun parseSha256Sums(text: String): Map<String, String> {
        val map = mutableMapOf<String, String>()
        for (raw in text.lineSequence()) {
            val line = raw.trim()
            if (line.isEmpty()) continue
            val m = SHA256_LINE_REGEX.matchEntire(line) ?: continue
            val digest = m.groupValues[1].lowercase()
            var name = m.groupValues[2].trim()
            if (name.startsWith("./")) name = name.removePrefix("./")
            map[name] = digest
            map[name.substringAfterLast('/')] = digest
        }
        return map
    }

    private fun sha256Hex(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { fis ->
            val buf = ByteArray(16 * 1024)
            while (true) {
                val n = fis.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun parseSemver(input: String?): Triple<Int, Int, Int>? {
        val m = SEMVER_REGEX.find(input ?: return null) ?: return null
        return Triple(
            m.groupValues[1].toIntOrNull() ?: 0,
            m.groupValues[2].toIntOrNull() ?: 0,
            m.groupValues[3].toIntOrNull() ?: 0,
        )
    }

    private fun parseVersionFromName(input: String?): String? {
        val t = parseSemver(input) ?: return null
        return "${t.first}.${t.second}.${t.third}"
    }

    private fun compareSemver(a: Triple<Int, Int, Int>?, b: Triple<Int, Int, Int>?): Int {
        val ta = a ?: Triple(0, 0, 0)
        val tb = b ?: Triple(0, 0, 0)
        if (ta.first != tb.first) return ta.first.compareTo(tb.first)
        if (ta.second != tb.second) return ta.second.compareTo(tb.second)
        return ta.third.compareTo(tb.third)
    }

    private fun readMeta(dir: File): JSONObject {
        val f = File(dir, META_FILE)
        if (!f.isFile) return JSONObject()
        return runCatching { JSONObject(f.readText(Charsets.UTF_8)) }.getOrElse { JSONObject() }
    }

    private fun writeMeta(dir: File, meta: JSONObject) {
        File(dir, META_FILE).writeText(meta.toString(2), Charsets.UTF_8)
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
}
