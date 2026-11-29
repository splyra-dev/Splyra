package com.kulipai.splyra.storage

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.util.Log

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
