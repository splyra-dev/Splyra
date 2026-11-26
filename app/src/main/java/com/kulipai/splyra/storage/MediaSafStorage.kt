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
}
