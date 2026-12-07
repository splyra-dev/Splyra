package com.kulipai.splyra.cli

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.Binder
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import android.system.Os
import android.system.OsConstants
import android.util.Log
import com.kulipai.splyra.app.App
import com.kulipai.splyra.project.DeploymentRepository
import io.github.libxposed.service.XposedService
import java.io.FileNotFoundException

/**
 * 面向 adb shell (UID 2000) / root (UID 0) 的高性能管道流桥接 Provider：
 * `adb shell content write --uri content://com.kulipai.splyra.cli/remote/<name>`
 * 通过 ParcelFileDescriptor 直接向 XposedService.openRemoteFile(name) 写入字节流，
 * 绕过 1MB Binder Intent 事务限制。
 */
class CliBridgeProvider : ContentProvider() {

    companion object {
        private const val TAG = "Splyra"
        private val VALID_REMOTE_NAME = Regex("[A-Za-z0-9._-]+")

        private fun isValidRemoteName(name: String?): Boolean {
            return !name.isNullOrEmpty() &&
                name != "." &&
                name != ".." &&
                !name.contains('/') &&
                !name.contains('\\') &&
                VALID_REMOTE_NAME.matches(name)
        }
    }

    private fun checkCaller() {
        val uid = Binder.getCallingUid()
        if (uid != 0 && uid != 2000 && uid != Process.myUid()) {
            throw SecurityException("Unauthorized caller UID: $uid")
        }
    }

    private fun awaitService(): XposedService {
        var waitMs = 0
        while (App.mService == null && waitMs < 2000) {
            try {
                Thread.sleep(50)
            } catch (_: InterruptedException) {
                break
            }
            waitMs += 50
        }
        val service = App.mService
            ?: throw FileNotFoundException("XposedService not bound (is Splyra enabled in LSPosed?)")
        if ((service.frameworkProperties and XposedService.PROP_CAP_REMOTE) == 0L) {
            throw UnsupportedOperationException("UNSUPPORTED: Framework lacks PROP_CAP_REMOTE")
        }
        return service
    }

    override fun onCreate(): Boolean = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        checkCaller()
        val segs = uri.pathSegments
        if (segs.size != 2 || segs[0] != "remote") {
            throw FileNotFoundException("Invalid CLI URI path: $uri")
        }
        val name = segs[1]
        if (!isValidRemoteName(name)) {
            throw FileNotFoundException("Invalid remote filename: $name")
        }

        val service = awaitService()
        val writeMode = mode.contains('w') || mode.contains('t')

        if (writeMode) {
            val staleParam = uri.getQueryParameter("stale")
            if (!staleParam.isNullOrEmpty()) {
                for (raw in staleParam.split(",")) {
                    val stale = raw.trim()
                    if (stale != name && isValidRemoteName(stale)) {
                        runCatching { service.deleteRemoteFile(stale) }
                    }
                }
            }
            val pfd = service.openRemoteFile(name)
            // 覆盖写前截断到 0，防止短脚本/.sly 覆盖旧大文件后尾部保留旧 ZIP EOCD 字节
            Os.ftruncate(pfd.fileDescriptor, 0L)
            Os.lseek(pfd.fileDescriptor, 0L, OsConstants.SEEK_SET)
            val targetPkg = DeploymentRepository.extractTargetPackageFromRemoteName(name)
            val appCtx = context?.applicationContext ?: context
            if (targetPkg != null && appCtx != null && Looper.myLooper() != Looper.getMainLooper()) {
                runCatching {
                    val granted = DeploymentRepository.grantAndStoreKernelToken(appCtx, service, targetPkg)
                    if (granted) {
                        Log.i(TAG, "[CLI] KPM token granted on stream push for $targetPkg")
                    }
                }.onFailure { err ->
                    Log.w(TAG, "[CLI] KPM token auto-grant failed for $targetPkg: ${err.message}")
                }
            }
            Log.i(TAG, "[CLI] RemoteFile stream write opened: $name")
            return pfd
        }

        if (name !in service.listRemoteFiles()) {
            throw FileNotFoundException("RemoteFile not found: $name")
        }
        return service.openRemoteFile(name)
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? {
        checkCaller()
        return null
    }

    override fun getType(uri: Uri): String? {
        checkCaller()
        return "application/octet-stream"
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? {
        checkCaller()
        throw UnsupportedOperationException("Use openFile write mode")
    }

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int {
        checkCaller()
        return 0
    }

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int {
        checkCaller()
        return 0
    }
}
