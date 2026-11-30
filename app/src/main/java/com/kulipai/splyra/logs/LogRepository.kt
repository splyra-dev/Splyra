package com.kulipai.splyra.logs

import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import com.kulipai.splyra.R
import com.kulipai.splyra.storage.MediaSafStorage
import java.io.File
import java.io.FileInputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

enum class LogSource {
    SAF_MEDIA,
    LOCAL_FILE,
    LOGCAT,
}

enum class LogLevel {
    ERROR,
    WARN,
    INFO,
    DEBUG,
    VERBOSE,
    HEADER,
    RAW,
}

data class SessionLogEntry(
    val id: String,
    val packageName: String,
    val fileName: String,
    val displayPath: String,
    val sizeBytes: Long,
    val lastModified: Long,
    val source: LogSource,
    val uri: Uri? = null,
    val file: File? = null,
    val pid: String? = null,
    val subProcess: String? = null,
    val formattedTime: String,
)

data class ParsedLogLine(
    val lineNumber: Int,
    val raw: String,
    val timestamp: String?,
    val level: LogLevel,
    val tag: String?,
    val message: String,
)

data class LogContentResult(
    val lines: List<ParsedLogLine>,
    val rawText: String,
    val totalBytes: Long,
    val truncated: Boolean,
)

object LogRepository {

    private val FILENAME_REGEX = Regex("""^(\d{8})_(\d{6})(?:_(.+?))?_pid(\d+)\.log$""")
    private val SPLYRA_LINE_REGEX = Regex(
        """^(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}\.\d{3})\s+\[([VDIWE])/([^\]]+)\]\s?(.*)$""",
    )
    private val LOGCAT_LINE_REGEX = Regex(
        """^\d{2}-\d{2}\s+(\d{2}:\d{2}:\d{2}\.\d{3})\s+\d+\s+\d+\s+([VDIWEFA])\s+([^:]+):\s*(.*)$""",
    )

    @Volatile
    private var cachedLogs: List<SessionLogEntry>? = null

    fun getCachedLogs(): List<SessionLogEntry>? = cachedLogs

    fun listAllLogs(context: Context): List<SessionLogEntry> {
        val byKey = LinkedHashMap<String, SessionLogEntry>()
        val timeFormatter = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US)

        fun registerEntry(entry: SessionLogEntry) {
            val key = "${entry.packageName}/${entry.fileName}"
            val existing = byKey[key]
            if (existing == null || (existing.source == LogSource.LOCAL_FILE && entry.source == LogSource.SAF_MEDIA)) {
                byKey[key] = entry
            }
        }

        // 1. SAF Android/media (primary no-root log discovery across target packages)
        for (saf in MediaSafStorage.listAllSessionLogs(context)) {
            val parsed = parseFilenameMeta(context, saf.name, saf.lastModified, timeFormatter)
            registerEntry(
                SessionLogEntry(
                    id = "saf:${saf.packageName}/${saf.name}",
                    packageName = saf.packageName,
                    fileName = saf.name,
                    displayPath = "/sdcard/Android/media/${saf.packageName}/splyra_logs/${saf.name}",
                    sizeBytes = saf.sizeBytes,
                    lastModified = saf.lastModified,
                    source = LogSource.SAF_MEDIA,
                    uri = saf.uri,
                    file = null,
                    pid = parsed.pid,
                    subProcess = parsed.subProcess,
                    formattedTime = parsed.formattedTime,
                ),
            )
        }

        // 2. Direct filesystem scan where readable (media fallback & Splyra's own app dirs)
        val scanRoots = linkedSetOf<Pair<String, File>>()
        val mediaBase = File("/storage/emulated/0/Android/media")
        if (mediaBase.isDirectory && mediaBase.canRead()) {
            mediaBase.listFiles()?.forEach { pkgDir ->
                if (pkgDir.isDirectory) {
                    val logDir = File(pkgDir, "splyra_logs")
                    if (logDir.isDirectory) {
                        scanRoots.add(pkgDir.name to logDir)
                    }
                }
            }
        }

        @Suppress("DEPRECATION")
        context.externalMediaDirs?.forEach { base ->
            if (base != null) scanRoots.add(context.packageName to File(base, "splyra_logs"))
        }
        context.getExternalFilesDir("splyra_logs")?.let { scanRoots.add(context.packageName to it) }
        scanRoots.add(context.packageName to File(context.filesDir, "splyra_logs"))

        for ((pkg, dir) in scanRoots) {
            if (!dir.isDirectory || !dir.canRead()) continue
            val files = dir.listFiles { f -> f.isFile && f.name.endsWith(".log", ignoreCase = true) } ?: continue
            for (f in files) {
                val parsed = parseFilenameMeta(context, f.name, f.lastModified(), timeFormatter)
                registerEntry(
                    SessionLogEntry(
                        id = "file:${f.absolutePath}",
                        packageName = pkg,
                        fileName = f.name,
                        displayPath = f.absolutePath,
                        sizeBytes = f.length(),
                        lastModified = f.lastModified(),
                        source = LogSource.LOCAL_FILE,
                        uri = null,
                        file = f,
                        pid = parsed.pid,
                        subProcess = parsed.subProcess,
                        formattedTime = parsed.formattedTime,
                    ),
                )
            }
        }

        val sorted = byKey.values.sortedWith(
            compareByDescending<SessionLogEntry> { it.lastModified }
                .thenByDescending { it.fileName },
        )
        cachedLogs = sorted
        return sorted
    }

    fun readLogContent(
        context: Context,
        entry: SessionLogEntry,
        maxBytes: Int = 512 * 1024,
    ): LogContentResult {
        val (text, truncated) = when {
            entry.uri != null -> MediaSafStorage.readDocumentTail(context, entry.uri, maxBytes)
            entry.file != null && entry.file.isFile -> runCatching {
                FileInputStream(entry.file).use { input ->
                    MediaSafStorage.readStreamTail(input, maxBytes)
                }
            }.getOrDefault("" to false)
            else -> "" to false
        }
        val lines = parseLines(text)
        return LogContentResult(
            lines = lines,
            rawText = text,
            totalBytes = text.toByteArray(Charsets.UTF_8).size.toLong(),
            truncated = truncated,
        )
    }

    fun readAppLogcat(maxLines: Int = 500): LogContentResult {
        val raw = runCatching {
            val proc = ProcessBuilder("logcat", "-d", "-t", maxLines.toString(), "-v", "threadtime")
                .redirectErrorStream(true)
                .start()
            proc.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        }.getOrElse { err ->
            "=== Failed to read app logcat: ${err.message ?: err.javaClass.simpleName} ==="
        }

        val allLines = raw.lineSequence().filter { it.isNotBlank() }.toList()
        val splyraLines = allLines.filter { line ->
            line.contains("Splyra", ignoreCase = true) ||
                line.contains("splyra", ignoreCase = true) ||
                line.contains("AndroidRuntime", ignoreCase = true) ||
                line.contains("LuaJIT", ignoreCase = true)
        }
        val selected = if (splyraLines.isNotEmpty()) splyraLines else allLines
        val text = selected.joinToString("\n")
        return LogContentResult(
            lines = parseLines(text, includeLogcat = true),
            rawText = text,
            totalBytes = text.toByteArray(Charsets.UTF_8).size.toLong(),
            truncated = false,
        )
    }

    fun deleteLogs(context: Context, entries: List<SessionLogEntry>): Int {
        var deleted = 0
        val deletedIds = HashSet<String>()
        for (entry in entries) {
            val ok = when {
                entry.uri != null -> MediaSafStorage.deleteDocument(context, entry.uri)
                entry.file != null -> runCatching { entry.file.delete() }.getOrDefault(false)
                else -> false
            }
            if (ok) {
                deleted++
                deletedIds.add(entry.id)
            }
        }
        if (deletedIds.isNotEmpty()) {
            cachedLogs = cachedLogs?.filterNot { it.id in deletedIds }
        }
        return deleted
    }

    fun exportLogsToShareUri(context: Context, entries: List<SessionLogEntry>): Uri {
        val exportDir = File(context.cacheDir, "exports").apply { mkdirs() }
        if (entries.size == 1) {
            val entry = entries.first()
            val outFile = File(exportDir, "${entry.packageName}_${entry.fileName}")
            val bytes = readRawBytes(context, entry)
            outFile.writeBytes(bytes)
            return FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", outFile)
        }

        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val zipFile = File(exportDir, "splyra_logs_$stamp.zip")
        ZipOutputStream(zipFile.outputStream().buffered()).use { zos ->
            val seenNames = HashSet<String>()
            for (entry in entries) {
                var zipPath = "${entry.packageName}/${entry.fileName}"
                if (!seenNames.add(zipPath)) {
                    zipPath = "${entry.packageName}/${entry.source.name.lowercase()}_${entry.fileName}"
                }
                zos.putNextEntry(ZipEntry(zipPath))
                zos.write(readRawBytes(context, entry))
                zos.closeEntry()
            }
        }
        return FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", zipFile)
    }

    private fun readRawBytes(context: Context, entry: SessionLogEntry): ByteArray {
        return when {
            entry.uri != null -> runCatching {
                context.contentResolver.openInputStream(entry.uri)?.use { it.readBytes() }
            }.getOrNull() ?: ByteArray(0)
            entry.file != null -> runCatching { entry.file.readBytes() }.getOrDefault(ByteArray(0))
            else -> ByteArray(0)
        }
    }

    fun formatSize(bytes: Long): String {
        if (bytes < 1024L) return "${bytes} B"
        val kb = bytes / 1024.0
        if (kb < 1024.0) return String.format(Locale.US, "%.1f KB", kb)
        val mb = kb / 1024.0
        return String.format(Locale.US, "%.2f MB", mb)
    }

    private fun parseLines(
        text: String,
        includeLogcat: Boolean = false,
    ): List<ParsedLogLine> {
        if (text.isEmpty()) return emptyList()
        val result = ArrayList<ParsedLogLine>()
        var lineNo = 1
        text.lineSequence().forEach { line ->
            if (line.isEmpty() && lineNo > 1) {
                lineNo++
                return@forEach
            }
            if (line.startsWith("=== ") && line.endsWith(" ===")) {
                result.add(
                    ParsedLogLine(
                        lineNumber = lineNo,
                        raw = line,
                        timestamp = null,
                        level = LogLevel.HEADER,
                        tag = null,
                        message = line,
                    ),
                )
                lineNo++
                return@forEach
            }

            val m = SPLYRA_LINE_REGEX.matchEntire(line)
            if (m != null) {
                result.add(
                    ParsedLogLine(
                        lineNumber = lineNo,
                        raw = line,
                        timestamp = m.groupValues[1],
                        level = charToLevel(m.groupValues[2].firstOrNull()),
                        tag = m.groupValues[3],
                        message = m.groupValues[4],
                    ),
                )
                lineNo++
                return@forEach
            }

            if (includeLogcat) {
                val lm = LOGCAT_LINE_REGEX.matchEntire(line)
                if (lm != null) {
                    result.add(
                        ParsedLogLine(
                            lineNumber = lineNo,
                            raw = line,
                            timestamp = lm.groupValues[1],
                            level = charToLevel(lm.groupValues[2].firstOrNull()),
                            tag = lm.groupValues[3].trim(),
                            message = lm.groupValues[4],
                        ),
                    )
                    lineNo++
                    return@forEach
                }
            }

            result.add(
                ParsedLogLine(
                    lineNumber = lineNo,
                    raw = line,
                    timestamp = null,
                    level = LogLevel.RAW,
                    tag = null,
                    message = line,
                ),
            )
            lineNo++
        }
        return result
    }

    private fun charToLevel(ch: Char?): LogLevel = when (ch) {
        'E', 'F', 'A' -> LogLevel.ERROR
        'W' -> LogLevel.WARN
        'I' -> LogLevel.INFO
        'D' -> LogLevel.DEBUG
        'V' -> LogLevel.VERBOSE
        else -> LogLevel.RAW
    }

    private data class FilenameMeta(
        val pid: String?,
        val subProcess: String?,
        val formattedTime: String,
    )

    private fun parseFilenameMeta(
        context: Context,
        fileName: String,
        lastModified: Long,
        fallbackFormat: SimpleDateFormat,
    ): FilenameMeta {
        val m = FILENAME_REGEX.matchEntire(fileName)
        if (m != null) {
            val d = m.groupValues[1]
            val t = m.groupValues[2]
            val sub = m.groupValues[3].takeIf { it.isNotBlank() }
            val pid = m.groupValues[4]
            val formatted = "${d.substring(0, 4)}-${d.substring(4, 6)}-${d.substring(6, 8)} " +
                "${t.substring(0, 2)}:${t.substring(2, 4)}:${t.substring(4, 6)}"
            return FilenameMeta(pid = pid, subProcess = sub, formattedTime = formatted)
        }
        val formatted = if (lastModified > 0L) fallbackFormat.format(Date(lastModified)) else context.getString(R.string.logs_unknown_time)
        return FilenameMeta(pid = null, subProcess = null, formattedTime = formatted)
    }
}
