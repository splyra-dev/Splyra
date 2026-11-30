package com.kulipai.splyra.settings

import android.content.Context
import android.net.Uri
import com.kulipai.splyra.R
import com.kulipai.splyra.project.ProjectRepository
import org.json.JSONObject
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

data class BackupSummary(
    val projectCount: Int,
    val fileCount: Int,
    val totalBytes: Long,
)

data class RestoreSummary(
    val projectCount: Int,
    val restoredSettings: Boolean,
)

object BackupManager {

    fun exportBackupToUri(context: Context, uri: Uri): BackupSummary {
        val projectsRoot = ProjectRepository.projectsRoot(context)
        val projectDirs = projectsRoot.listFiles()?.filter { it.isDirectory } ?: emptyList()

        var fileCount = 0
        var totalBytes = 0L

        val outStream = context.contentResolver.openOutputStream(uri)
            ?: throw IllegalStateException(context.getString(R.string.backup_cannot_open_write))

        ZipOutputStream(BufferedOutputStream(outStream)).use { zos ->
            val settingsBytes = SplyraSettings.exportJson(context).toByteArray(Charsets.UTF_8)
            zos.putNextEntry(ZipEntry("settings.json"))
            zos.write(settingsBytes)
            zos.closeEntry()
            totalBytes += settingsBytes.size

            val meta = JSONObject().apply {
                put("format", "splyra-backup-v1")
                put("timestampMs", System.currentTimeMillis())
                put("projectCount", projectDirs.size)
            }.toString(2).toByteArray(Charsets.UTF_8)
            zos.putNextEntry(ZipEntry("splyra_backup_meta.json"))
            zos.write(meta)
            zos.closeEntry()
            totalBytes += meta.size

            projectsRoot.walkTopDown().forEach { f ->
                if (!f.isFile) return@forEach
                val rel = f.relativeTo(projectsRoot).invariantSeparatorsPath
                if (rel.isEmpty() || rel.contains("..")) return@forEach
                zos.putNextEntry(ZipEntry("projects/$rel"))
                val bytes = f.readBytes()
                zos.write(bytes)
                zos.closeEntry()
                fileCount++
                totalBytes += bytes.size
            }
        }

        return BackupSummary(
            projectCount = projectDirs.size,
            fileCount = fileCount,
            totalBytes = totalBytes,
        )
    }

    fun restoreBackupFromUri(context: Context, uri: Uri): RestoreSummary {
        val projectsRoot = ProjectRepository.projectsRoot(context)
        val projectsCanon = projectsRoot.canonicalPath
        val restoredProjectIds = HashSet<String>()
        var restoredSettings = false

        val inStream = context.contentResolver.openInputStream(uri)
            ?: throw IllegalStateException(context.getString(R.string.backup_cannot_read))

        ZipInputStream(inStream.buffered()).use { zis ->
            var entry = zis.nextEntry
            while (entry != null) {
                val entryName = entry.name.replace('\\', '/').trimStart('/')
                if (!entry.isDirectory && !entryName.contains("..")) {
                    when {
                        entryName == "settings.json" -> {
                            val raw = zis.readBytes().toString(Charsets.UTF_8)
                            restoredSettings = SplyraSettings.importJson(context, raw)
                        }

                        entryName.startsWith("projects/") -> {
                            val rel = entryName.removePrefix("projects/").trimStart('/')
                            if (rel.isNotEmpty() && !rel.contains("..")) {
                                val outFile = File(projectsRoot, rel)
                                val outCanon = outFile.canonicalPath
                                if (outCanon.startsWith(projectsCanon + File.separator)) {
                                    outFile.parentFile?.mkdirs()
                                    FileOutputStream(outFile).use { fos ->
                                        zis.copyTo(fos)
                                    }
                                    val projectFolder = rel.substringBefore('/')
                                    if (projectFolder.isNotEmpty()) {
                                        restoredProjectIds.add(projectFolder)
                                    }
                                }
                            }
                        }
                    }
                }
                zis.closeEntry()
                entry = zis.nextEntry
            }
        }

        return RestoreSummary(
            projectCount = restoredProjectIds.size,
            restoredSettings = restoredSettings,
        )
    }
}
