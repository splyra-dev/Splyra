package com.kulipai.splyra.storage

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.util.Log
import org.json.JSONObject
import java.util.zip.ZipInputStream

/**
 * 免 Root SAF 存储管理器：一次性授权 `primary:Android/media` 目录树，
 * 用于在无 Root / 无 RemoteFile 能力（如 LSPatch / NPatch）时将脚本或 `.sly`
 * 写入 `/sdcard/Android/media/<target_pkg>/.splyra/`。
 */
object MediaSafStorage {
    private const val TAG = "SplyraSAF"
    private const val PREFS_NAME = "splyra_saf_prefs"
    private const val KEY_MEDIA_TREE_URI = "media_tree_uri"
    private const val EXTERNAL_STORAGE_AUTHORITY = "com.android.externalstorage.documents"
    private const val INITIAL_MEDIA_DOC_ID = "primary:Android/media"

    fun buildMediaTreeIntent(): Intent {
        val initialUri = DocumentsContract.buildDocumentUri(
            EXTERNAL_STORAGE_AUTHORITY,
            INITIAL_MEDIA_DOC_ID,
        )
        return Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            putExtra(DocumentsContract.EXTRA_INITIAL_URI, initialUri)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
            )
        }
    }

    fun saveGrantedTree(context: Context, uri: Uri): Boolean {
        return runCatching {
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            context.contentResolver.takePersistableUriPermission(uri, flags)
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_MEDIA_TREE_URI, uri.toString())
                .apply()
            true
        }.onFailure {
            Log.w(TAG, "Failed to persist SAF media permission for $uri", it)
        }.getOrDefault(false)
    }

    fun getAuthorizedTreeUri(context: Context): Uri? {
        val raw = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_MEDIA_TREE_URI, null)
            ?.takeIf { it.isNotBlank() }
            ?: return null
        val uri = runCatching { Uri.parse(raw) }.getOrNull() ?: return null
        val persisted = context.contentResolver.persistedUriPermissions
        val valid = persisted.any { it.uri == uri && it.isReadPermission && it.isWritePermission }
        return if (valid) uri else null
    }

    fun clearAuthorization(context: Context) {
        getAuthorizedTreeUri(context)?.let { uri ->
            runCatching {
                context.contentResolver.releasePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            }
        }
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_MEDIA_TREE_URI)
            .apply()
    }

    private fun findChildDocument(
        context: Context,
        treeUri: Uri,
        parentDocId: String,
        displayName: String,
    ): Uri? {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
        )
        context.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            while (cursor.moveToNext()) {
                val name = cursor.getString(nameIdx)
                if (name == displayName) {
                    val docId = cursor.getString(idIdx)
                    return DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                }
            }
        }
        return null
    }

    private fun ensureChildDirectory(
        context: Context,
        treeUri: Uri,
        parentDocId: String,
        dirName: String,
    ): Uri? {
        findChildDocument(context, treeUri, parentDocId, dirName)?.let { return it }
        val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentDocId)
        return runCatching {
            DocumentsContract.createDocument(
                context.contentResolver,
                parentUri,
                DocumentsContract.Document.MIME_TYPE_DIR,
                dirName,
            )
        }.getOrNull()
    }

    fun writePackageFile(
        context: Context,
        pkg: String,
        fileName: String,
        bytes: ByteArray,
    ): Boolean {
        val treeUri = getAuthorizedTreeUri(context) ?: return false
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val pkgDir = ensureChildDirectory(context, treeUri, rootDocId, pkg) ?: return false
        val pkgDocId = DocumentsContract.getDocumentId(pkgDir)
        val splyraDir = ensureChildDirectory(context, treeUri, pkgDocId, ".splyra") ?: return false
        val splyraDocId = DocumentsContract.getDocumentId(splyraDir)

        // 自动放置 .nomedia，避免系统媒体库扫描脚本/资源
        if (findChildDocument(context, treeUri, splyraDocId, ".nomedia") == null) {
            runCatching {
                DocumentsContract.createDocument(
                    context.contentResolver,
                    splyraDir,
                    "application/octet-stream",
                    ".nomedia",
                )
            }
        }

        val targetUri = findChildDocument(context, treeUri, splyraDocId, fileName)
            ?: DocumentsContract.createDocument(
                context.contentResolver,
                splyraDir,
                "application/octet-stream",
                fileName,
            )
            ?: return false

        return runCatching {
            context.contentResolver.openOutputStream(targetUri, "wt")?.use { out ->
                out.write(bytes)
                out.flush()
                true
            } ?: false
        }.onFailure {
            Log.w(TAG, "Failed writing SAF media file $pkg/.splyra/$fileName", it)
        }.getOrDefault(false)
    }

    data class SafLogFile(
        val packageName: String,
        val name: String,
        val uri: Uri,
        val sizeBytes: Long,
        val lastModified: Long,
    )

    data class SafDeployedFile(
        val name: String,
        val uri: Uri,
        val sizeBytes: Long,
        val lastModified: Long,
    )

    data class SafDeployedPackage(
        val packageName: String,
        val files: List<SafDeployedFile>,
        val disabled: Boolean,
        val totalBytes: Long,
        val lastModified: Long,
        val manifestName: String?,
        val manifestVersion: String?,
        val indexJsonText: String? = null,
        val extraFiles: Map<String, SafDeployedFile> = emptyMap(),
    )

    private val DEPLOYED_PAYLOAD_FILES = setOf(
        "code.sly",
        "res.sly",
        "res.sha256",
        "script.lua",
        "script.luac",
    )

    private fun isIndexedPayloadFile(name: String): Boolean =
        name == "index.json" ||
            (name.startsWith("pcode_") && name.endsWith(".sly")) ||
            (name.startsWith("pres_") && name.endsWith(".sly"))

    fun readPackageFileBytes(context: Context, pkg: String, fileName: String): ByteArray? {
        if (pkg.isBlank() || fileName.isBlank()) return null
        val treeUri = getAuthorizedTreeUri(context) ?: return null
        val (_, splyraDirUri) = resolveSplyraDirUri(context, pkg) ?: return null
        val splyraDocId = runCatching { DocumentsContract.getDocumentId(splyraDirUri) }.getOrNull() ?: return null
        val childUri = findChildDocument(context, treeUri, splyraDocId, fileName) ?: return null
        return runCatching {
            context.contentResolver.openInputStream(childUri)?.use { it.readBytes() }
        }.getOrNull()
    }

    fun deletePackageFile(context: Context, pkg: String, fileName: String): Boolean {
        if (pkg.isBlank() || fileName.isBlank()) return false
        val treeUri = getAuthorizedTreeUri(context) ?: return false
        val (_, splyraDirUri) = resolveSplyraDirUri(context, pkg) ?: return false
        val splyraDocId = runCatching { DocumentsContract.getDocumentId(splyraDirUri) }.getOrNull() ?: return false
        val childUri = findChildDocument(context, treeUri, splyraDocId, fileName) ?: return false
        val ok = deleteDocument(context, childUri)
        cleanupEmptySplyraDir(context, treeUri, splyraDirUri, splyraDocId)
        return ok
    }

    private fun cleanupEmptySplyraDir(
        context: Context,
        treeUri: Uri,
        splyraDirUri: Uri,
        splyraDocId: String,
    ) {
        val remaining = listChildNames(context, treeUri, splyraDocId)
        val nonNomedia = remaining.filter { it != ".nomedia" }
        if (nonNomedia.isEmpty()) {
            if (".nomedia" in remaining) {
                findChildDocument(context, treeUri, splyraDocId, ".nomedia")?.let {
                    deleteDocument(context, it)
                }
            }
            deleteDocument(context, splyraDirUri)
        }
    }

    fun listDeployedPackages(context: Context): List<SafDeployedPackage> {
        val treeUri = getAuthorizedTreeUri(context) ?: return emptyList()
        val rootDocId = runCatching { DocumentsContract.getTreeDocumentId(treeUri) }.getOrNull() ?: return emptyList()
        val results = ArrayList<SafDeployedPackage>()
        val seenPackages = HashSet<String>()

        fun inspectSplyraDir(pkgName: String, splyraDirUri: Uri) {
            if (!seenPackages.add(pkgName)) return
            val dirDocId = runCatching { DocumentsContract.getDocumentId(splyraDirUri) }.getOrNull() ?: return
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, dirDocId)
            val projection = arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
                DocumentsContract.Document.COLUMN_SIZE,
                DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            )
            val payloadFiles = ArrayList<SafDeployedFile>()
            val extraFiles = LinkedHashMap<String, SafDeployedFile>()
            var disabled = false
            var codeSlyUri: Uri? = null
            var indexUri: Uri? = null
            runCatching {
                context.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                    val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                    val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                    val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                    val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                    val mtimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                    while (cursor.moveToNext()) {
                        val docId = if (idIdx >= 0) cursor.getString(idIdx) else null
                        val name = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                        val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else null
                        if (docId.isNullOrBlank() || name.isNullOrBlank()) continue
                        if (mime == DocumentsContract.Document.MIME_TYPE_DIR) continue
                        if (name == ".disabled") {
                            disabled = true
                            continue
                        }
                        val isLegacy = name in DEPLOYED_PAYLOAD_FILES
                        val isIndexed = isIndexedPayloadFile(name)
                        if (!isLegacy && !isIndexed) continue
                        val uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                        val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                        val mtime = if (mtimeIdx >= 0 && !cursor.isNull(mtimeIdx)) cursor.getLong(mtimeIdx) else 0L
                        val df = SafDeployedFile(
                            name = name,
                            uri = uri,
                            sizeBytes = size.coerceAtLeast(0L),
                            lastModified = mtime.coerceAtLeast(0L),
                        )
                        if (isLegacy) {
                            payloadFiles.add(df)
                            if (name == "code.sly") codeSlyUri = uri
                        } else {
                            extraFiles[name] = df
                            if (name == "index.json") indexUri = uri
                        }
                    }
                }
            }.onFailure {
                Log.w(TAG, "Failed querying SAF .splyra for $pkgName", it)
            }

            if (payloadFiles.isEmpty() && extraFiles.isEmpty()) return
            val (manifestName, manifestVersion) = codeSlyUri?.let { readManifestFromZipUri(context, it) }
                ?: (null to null)
            val indexText = indexUri?.let { uri ->
                runCatching {
                    context.contentResolver.openInputStream(uri)?.use { it.readBytes().toString(Charsets.UTF_8) }
                }.getOrNull()
            }
            results.add(
                SafDeployedPackage(
                    packageName = pkgName,
                    files = payloadFiles.sortedBy { it.name },
                    disabled = disabled,
                    totalBytes = payloadFiles.sumOf { it.sizeBytes },
                    lastModified = payloadFiles.maxOfOrNull { it.lastModified } ?: 0L,
                    manifestName = manifestName,
                    manifestVersion = manifestVersion,
                    indexJsonText = indexText,
                    extraFiles = extraFiles,
                ),
            )
        }

        // Case A: User authorized a specific package folder directly (contains .splyra)
        findChildDocument(context, treeUri, rootDocId, ".splyra")?.let { directUri ->
            val pkgName = rootDocId.substringAfterLast('/').ifBlank { context.packageName }
            inspectSplyraDir(pkgName, directUri)
        }

        // Case B: Standard Android/media root (<pkg>/.splyra/)
        val rootChildrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, rootDocId)
        val rootProjection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        runCatching {
            context.contentResolver.query(rootChildrenUri, rootProjection, null, null, null)?.use { cursor ->
                val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                while (cursor.moveToNext()) {
                    val docId = if (idIdx >= 0) cursor.getString(idIdx) else null
                    val dirName = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                    val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else null
                    if (docId.isNullOrBlank() || dirName.isNullOrBlank()) continue
                    if (mime != DocumentsContract.Document.MIME_TYPE_DIR || dirName == ".splyra" || dirName == "splyra_logs") {
                        continue
                    }
                    val splyraDirUri = findChildDocument(context, treeUri, docId, ".splyra") ?: continue
                    inspectSplyraDir(dirName, splyraDirUri)
                }
            }
        }.onFailure {
            Log.w(TAG, "Failed enumerating SAF Android/media deployments", it)
        }

        return results.sortedBy { it.packageName.lowercase() }
    }

    fun setPackageDisabled(context: Context, pkg: String, disabled: Boolean): Boolean {
        if (pkg.isBlank()) return false
        if (disabled) {
            return writePackageFile(context, pkg, ".disabled", "1\n".toByteArray(Charsets.UTF_8))
        }
        val (_, splyraDirUri) = resolveSplyraDirUri(context, pkg) ?: return true
        val splyraDocId = runCatching { DocumentsContract.getDocumentId(splyraDirUri) }.getOrNull() ?: return false
        val treeUri = getAuthorizedTreeUri(context) ?: return false
        val markerUri = findChildDocument(context, treeUri, splyraDocId, ".disabled") ?: return true
        return deleteDocument(context, markerUri)
    }

    fun deletePackageDeployment(context: Context, pkg: String): Boolean {
        if (pkg.isBlank()) return false
        val treeUri = getAuthorizedTreeUri(context) ?: return false
        val (_, splyraDirUri) = resolveSplyraDirUri(context, pkg) ?: return false
        val splyraDocId = runCatching { DocumentsContract.getDocumentId(splyraDirUri) }.getOrNull() ?: return false
        val existingNames = listChildNames(context, treeUri, splyraDocId)
        val staticTargets = DEPLOYED_PAYLOAD_FILES + ".disabled" + "index.json"
        var deletedAny = false
        for (name in existingNames) {
            if (name in staticTargets || isIndexedPayloadFile(name)) {
                val childUri = findChildDocument(context, treeUri, splyraDocId, name) ?: continue
                if (deleteDocument(context, childUri)) {
                    deletedAny = true
                }
            }
        }
        // 仅当 .splyra 目录内再无其他用户文件时顺带清理 .nomedia 和空 .splyra 目录
        cleanupEmptySplyraDir(context, treeUri, splyraDirUri, splyraDocId)
        return deletedAny
    }

    private fun resolveSplyraDirUri(context: Context, pkg: String): Pair<Uri, Uri>? {
        val treeUri = getAuthorizedTreeUri(context) ?: return null
        val rootDocId = runCatching { DocumentsContract.getTreeDocumentId(treeUri) }.getOrNull() ?: return null
        val pkgDir = findChildDocument(context, treeUri, rootDocId, pkg)
        if (pkgDir != null) {
            val pkgDocId = runCatching { DocumentsContract.getDocumentId(pkgDir) }.getOrNull() ?: return null
            val splyraDir = findChildDocument(context, treeUri, pkgDocId, ".splyra") ?: return null
            return pkgDir to splyraDir
        }
        val directPkg = rootDocId.substringAfterLast('/')
        if (directPkg == pkg) {
            val splyraDir = findChildDocument(context, treeUri, rootDocId, ".splyra") ?: return null
            val parentRoot = DocumentsContract.buildDocumentUriUsingTree(treeUri, rootDocId)
            return parentRoot to splyraDir
        }
        return null
    }

    private fun listChildNames(context: Context, treeUri: Uri, dirDocId: String): List<String> {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, dirDocId)
        val projection = arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
        val names = ArrayList<String>()
        runCatching {
            context.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                while (cursor.moveToNext()) {
                    val name = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                    if (!name.isNullOrBlank()) names.add(name)
                }
            }
        }
        return names
    }

    private fun readManifestFromZipUri(context: Context, zipUri: Uri): Pair<String?, String?> {
        return runCatching {
            context.contentResolver.openInputStream(zipUri)?.use { raw ->
                ZipInputStream(raw).use { zis ->
                    var entry = zis.nextEntry
                    while (entry != null) {
                        if (entry.name == "splyra.json") {
                            val json = JSONObject(zis.readBytes().toString(Charsets.UTF_8))
                            val name = json.optString("name", "").trim().ifBlank { null }
                            val ver = json.optString("version", "").trim().ifBlank { null }
                            return name to ver
                        }
                        zis.closeEntry()
                        entry = zis.nextEntry
                    }
                }
            }
            null to null
        }.getOrDefault(null to null)
    }

    fun listAllSessionLogs(context: Context): List<SafLogFile> {
        val treeUri = getAuthorizedTreeUri(context) ?: return emptyList()
        val rootDocId = runCatching { DocumentsContract.getTreeDocumentId(treeUri) }.getOrNull() ?: return emptyList()
        val results = ArrayList<SafLogFile>()

        fun collectFromLogsDir(pkgName: String, logsDirUri: Uri) {
            val logsDocId = runCatching { DocumentsContract.getDocumentId(logsDirUri) }.getOrNull() ?: return
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, logsDocId)
            val projection = arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
                DocumentsContract.Document.COLUMN_SIZE,
                DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            )
            runCatching {
                context.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                    val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                    val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                    val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                    val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                    val mtimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                    while (cursor.moveToNext()) {
                        val docId = if (idIdx >= 0) cursor.getString(idIdx) else null
                        val name = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                        val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else null
                        if (docId.isNullOrBlank() || name.isNullOrBlank()) continue
                        if (mime == DocumentsContract.Document.MIME_TYPE_DIR) continue
                        if (!name.endsWith(".log", ignoreCase = true)) continue
                        val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                        val mtime = if (mtimeIdx >= 0 && !cursor.isNull(mtimeIdx)) cursor.getLong(mtimeIdx) else 0L
                        results.add(
                            SafLogFile(
                                packageName = pkgName,
                                name = name,
                                uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId),
                                sizeBytes = size.coerceAtLeast(0L),
                                lastModified = mtime.coerceAtLeast(0L),
                            ),
                        )
                    }
                }
            }.onFailure {
                Log.w(TAG, "Failed querying SAF splyra_logs for $pkgName", it)
            }
        }

        // Case A: User authorized a specific package folder directly (contains splyra_logs)
        findChildDocument(context, treeUri, rootDocId, "splyra_logs")?.let { directLogsUri ->
            val pkgName = rootDocId.substringAfterLast('/').ifBlank { context.packageName }
            collectFromLogsDir(pkgName, directLogsUri)
        }

        // Case B: Standard Android/media root (<pkg>/splyra_logs/)
        val rootChildrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, rootDocId)
        val rootProjection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        runCatching {
            context.contentResolver.query(rootChildrenUri, rootProjection, null, null, null)?.use { cursor ->
                val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                while (cursor.moveToNext()) {
                    val docId = if (idIdx >= 0) cursor.getString(idIdx) else null
                    val dirName = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                    val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else null
                    if (docId.isNullOrBlank() || dirName.isNullOrBlank()) continue
                    if (mime != DocumentsContract.Document.MIME_TYPE_DIR || dirName == "splyra_logs") continue
                    val logsDirUri = findChildDocument(context, treeUri, docId, "splyra_logs") ?: continue
                    collectFromLogsDir(dirName, logsDirUri)
                }
            }
        }.onFailure {
            Log.w(TAG, "Failed enumerating SAF Android/media root", it)
        }

        return results.sortedWith(
            compareByDescending<SafLogFile> { it.lastModified }.thenByDescending { it.name },
        )
    }

    fun readDocumentTail(
        context: Context,
        uri: Uri,
        maxBytes: Int = 512 * 1024,
    ): Pair<String, Boolean> {
        return runCatching {
            context.contentResolver.openInputStream(uri)?.use { input ->
                readStreamTail(input, maxBytes)
            } ?: ("" to false)
        }.onFailure {
            Log.w(TAG, "Failed reading SAF document $uri", it)
        }.getOrDefault("" to false)
    }

    fun deleteDocument(context: Context, uri: Uri): Boolean {
        return runCatching {
            DocumentsContract.deleteDocument(context.contentResolver, uri)
        }.onFailure {
            Log.w(TAG, "Failed deleting SAF document $uri", it)
        }.getOrDefault(false)
    }

    internal fun readStreamTail(
        input: java.io.InputStream,
        maxBytes: Int,
    ): Pair<String, Boolean> {
        if (maxBytes <= 0) {
            return input.readBytes().toString(Charsets.UTF_8) to false
        }
        val chunks = ArrayDeque<ByteArray>()
        var totalBuffered = 0
        var droppedAny = false
        val buf = ByteArray(16 * 1024)
        while (true) {
            val n = input.read(buf)
            if (n <= 0) break
            chunks.addLast(buf.copyOf(n))
            totalBuffered += n
            while (totalBuffered - (chunks.firstOrNull()?.size ?: 0) >= maxBytes) {
                totalBuffered -= chunks.removeFirst().size
                droppedAny = true
            }
        }
        if (chunks.isEmpty()) return "" to false

        val combined = ByteArray(totalBuffered)
        var pos = 0
        for (chunk in chunks) {
            System.arraycopy(chunk, 0, combined, pos, chunk.size)
            pos += chunk.size
        }

        val finalBytes = if (combined.size > maxBytes) {
            droppedAny = true
            combined.copyOfRange(combined.size - maxBytes, combined.size)
        } else {
            combined
        }

        var text = finalBytes.toString(Charsets.UTF_8)
        if (droppedAny) {
            val firstNl = text.indexOf('\n')
            if (firstNl in 0 until text.length - 1) {
                text = text.substring(firstNl + 1)
            }
        }
        return text to droppedAny
    }
}
