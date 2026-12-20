package com.kulipai.splyra.cli

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.Binder
import android.os.Bundle
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import android.system.Os
import android.system.OsConstants
import android.util.Log
import com.kulipai.splyra.app.App
import com.kulipai.splyra.project.DeploymentRepository
import com.kulipai.splyra.project.ProjectRepository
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

    private fun awaitServiceOrNull(maxWaitMs: Long = 1500L): XposedService? {
        var waitMs = 0L
        while (App.mService == null && waitMs < maxWaitMs) {
            try {
                Thread.sleep(50)
            } catch (_: InterruptedException) {
                break
            }
            waitMs += 50
        }
        return App.mService
    }

    override fun onCreate(): Boolean = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        checkCaller()
        val segs = uri.pathSegments
        val writeMode = mode.contains('w') || mode.contains('t')

        if (segs.size == 3 && segs[0] == "project" && segs[2] == "archive") {
            if (writeMode) throw FileNotFoundException("Project archive URI is read-only: $uri")
            val appCtx = context?.applicationContext ?: throw FileNotFoundException("Context unavailable")
            val ident = Binder.clearCallingIdentity()
            return try {
                val proj = ProjectCliDispatcher.resolveProject(appCtx, segs[1])
                val outFile = ProjectCliDispatcher.exportArchiveFileFor(appCtx, proj.id)
                ProjectRepository.packProjectArchiveToFile(proj, outFile)
                ParcelFileDescriptor.open(outFile, ParcelFileDescriptor.MODE_READ_ONLY)
            } catch (t: Throwable) {
                throw FileNotFoundException("Failed to export project archive: ${t.message}")
            } finally {
                Binder.restoreCallingIdentity(ident)
            }
        }

        if (segs.size == 3 && segs[0] == "project" && segs[2] == "file") {
            val appCtx = context?.applicationContext ?: throw FileNotFoundException("Context unavailable")
            val relPath = uri.getQueryParameter("path")?.trim().orEmpty()
            val ident = Binder.clearCallingIdentity()
            return try {
                val proj = ProjectCliDispatcher.resolveProject(appCtx, segs[1])
                val target = ProjectRepository.resolveSafeProjectFile(proj.dir, relPath)
                if (writeMode) {
                    target.parentFile?.mkdirs()
                    ParcelFileDescriptor.open(
                        target,
                        ParcelFileDescriptor.MODE_READ_WRITE or
                            ParcelFileDescriptor.MODE_CREATE or
                            ParcelFileDescriptor.MODE_TRUNCATE,
                    )
                } else {
                    if (!target.isFile) throw FileNotFoundException("Project file not found: $relPath")
                    ParcelFileDescriptor.open(target, ParcelFileDescriptor.MODE_READ_ONLY)
                }
            } catch (e: FileNotFoundException) {
                throw e
            } catch (t: Throwable) {
                throw FileNotFoundException("Project file error: ${t.message}")
            } finally {
                Binder.restoreCallingIdentity(ident)
            }
        }

        if (segs.size == 2 && segs[0] == "project_stage") {
            if (!writeMode) throw FileNotFoundException("Stage URI is write-only: $uri")
            val appCtx = context?.applicationContext ?: throw FileNotFoundException("Context unavailable")
            val ident = Binder.clearCallingIdentity()
            return try {
                val stageFile = ProjectCliDispatcher.stageFileFor(appCtx, segs[1])
                ParcelFileDescriptor.open(
                    stageFile,
                    ParcelFileDescriptor.MODE_READ_WRITE or
                        ParcelFileDescriptor.MODE_CREATE or
                        ParcelFileDescriptor.MODE_TRUNCATE,
                )
            } catch (t: Throwable) {
                throw FileNotFoundException("Project stage error: ${t.message}")
            } finally {
                Binder.restoreCallingIdentity(ident)
            }
        }

        if (segs.size != 2 || segs[0] != "remote") {
            throw FileNotFoundException("Invalid CLI URI path: $uri")
        }
        val name = segs[1]
        if (!isValidRemoteName(name)) {
            throw FileNotFoundException("Invalid remote filename: $name")
        }

        val service = awaitService()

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

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        checkCaller()
        val appCtx = context?.applicationContext ?: return Bundle().apply {
            putInt("code", 1)
            putString("data", KpmCliDispatcher.encodeB64("ERROR: Provider context unavailable"))
        }
        val op = arg?.trim()?.takeIf { it.isNotEmpty() } ?: extras?.getString("op")?.trim()

        val (rc, payload) = when (method) {
            "kpm" -> {
                val pkg = extras?.getString("package")
                val code = extras?.getString("code")
                val codeB64 = extras?.getString("code_b64")
                val stagePath = extras?.getString("stage_path")
                val launch = isTruthyExtra(extras, "launch")
                val reset = isTruthyExtra(extras, "reset")
                val ident = Binder.clearCallingIdentity()
                try {
                    KpmCliDispatcher.execute(
                        appContext = appCtx,
                        operation = op,
                        pkg = pkg,
                        code = code,
                        codeB64 = codeB64,
                        stagePath = stagePath,
                        launch = launch,
                        reset = reset,
                    )
                } finally {
                    Binder.restoreCallingIdentity(ident)
                }
            }
            "projects" -> {
                val ident = Binder.clearCallingIdentity()
                try {
                    ProjectCliDispatcher.executeProjects(
                        appContext = appCtx,
                        service = awaitServiceOrNull(1200L),
                        op = op,
                        extras = extras,
                    )
                } finally {
                    Binder.restoreCallingIdentity(ident)
                }
            }
            "scripts" -> {
                val ident = Binder.clearCallingIdentity()
                try {
                    ProjectCliDispatcher.executeScripts(
                        appContext = appCtx,
                        service = awaitServiceOrNull(1500L),
                        op = op,
                        extras = extras,
                    )
                } finally {
                    Binder.restoreCallingIdentity(ident)
                }
            }
            else -> return null
        }

        return Bundle().apply {
            putInt("code", rc)
            putString("data", KpmCliDispatcher.encodeB64(payload))
        }
    }

    private fun isTruthyExtra(extras: Bundle?, key: String): Boolean {
        if (extras == null || !extras.containsKey(key)) return false
        val strVal = extras.getString(key)
        if (strVal != null) return strVal == "1" || strVal.equals("true", ignoreCase = true)
        return extras.getBoolean(key, false)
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
