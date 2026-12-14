package com.kulipai.splyra.runtime

import android.content.Intent
import android.os.Binder
import android.os.IBinder
import android.os.Parcel
import com.topjohnwu.superuser.ipc.RootService
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.util.zip.GZIPOutputStream

class KpmRootService : RootService() {

    companion object {
        const val DESCRIPTOR = "com.kulipai.splyra.runtime.IKpmAdmin"
        const val TX_STATUS = IBinder.FIRST_CALL_TRANSACTION
        const val TX_GRANT = IBinder.FIRST_CALL_TRANSACTION + 1
        const val TX_REVOKE = IBinder.FIRST_CALL_TRANSACTION + 2
        const val TX_CLEAR_ALL = IBinder.FIRST_CALL_TRANSACTION + 3
        const val TX_GRANT_PROXY = IBinder.FIRST_CALL_TRANSACTION + 4
        const val TX_FIND_PIDS = IBinder.FIRST_CALL_TRANSACTION + 5
        const val TX_READ_PROC_MAPS = IBinder.FIRST_CALL_TRANSACTION + 6
        const val TX_LIST_TIDS = IBinder.FIRST_CALL_TRANSACTION + 7

        private const val MAX_PROC_MAPS_BYTES = 8 * 1024 * 1024
    }

    private fun readUidFromStatus(pidDir: File): Int {
        val statusFile = File(pidDir, "status")
        val text = runCatching { statusFile.readText(Charsets.UTF_8) }.getOrNull() ?: return -1
        for (line in text.lineSequence()) {
            if (line.startsWith("Uid:")) {
                val parts = line.substring(4).trim().split(Regex("""\s+"""))
                return parts.firstOrNull()?.toIntOrNull() ?: -1
            }
        }
        return -1
    }

    private fun findPidsForPackage(packageName: String, expectedUid: Int): IntArray {
        if (packageName.isBlank()) return IntArray(0)
        val procDir = File("/proc")
        val entries = procDir.listFiles() ?: return IntArray(0)
        val exact = ArrayList<Int>()
        val subproc = ArrayList<Int>()
        val buf = ByteArray(256)
        for (entry in entries) {
            val pid = entry.name.toIntOrNull() ?: continue
            if (pid <= 0 || !entry.isDirectory) continue
            val cmdFile = File(entry, "cmdline")
            val n = runCatching {
                FileInputStream(cmdFile).use { fis -> fis.read(buf) }
            }.getOrDefault(-1)
            if (n <= 0) continue
            var nul = 0
            while (nul < n && buf[nul].toInt() != 0) nul++
            val procName = String(buf, 0, nul, Charsets.UTF_8)
            val isExact = procName == packageName
            val isSub = !isExact && procName.startsWith("$packageName:")
            if (!isExact && !isSub) continue
            if (expectedUid > 0) {
                val uid = readUidFromStatus(entry)
                if (uid > 0 && uid != expectedUid) continue
            }
            if (isExact) exact.add(pid) else subproc.add(pid)
        }
        exact.sort()
        subproc.sort()
        val combined = ArrayList<Int>(exact.size + subproc.size)
        combined.addAll(exact)
        combined.addAll(subproc)
        return combined.toIntArray()
    }

    private fun readCompressedProcMaps(pid: Int): ByteArray? {
        if (pid <= 0) return null
        val mapsFile = File("/proc/$pid/maps")
        if (!mapsFile.exists()) return null
        return runCatching {
            val rawOut = ByteArrayOutputStream()
            FileInputStream(mapsFile).use { fis ->
                val chunk = ByteArray(16384)
                var total = 0
                while (total < MAX_PROC_MAPS_BYTES) {
                    val toRead = minOf(chunk.size, MAX_PROC_MAPS_BYTES - total)
                    val n = fis.read(chunk, 0, toRead)
                    if (n <= 0) break
                    rawOut.write(chunk, 0, n)
                    total += n
                }
            }
            val gzOut = ByteArrayOutputStream()
            GZIPOutputStream(gzOut).use { gz -> gz.write(rawOut.toByteArray()) }
            gzOut.toByteArray()
        }.getOrNull()
    }

    private fun listTaskTids(pid: Int): IntArray {
        if (pid <= 0) return IntArray(0)
        val taskDir = File("/proc/$pid/task")
        val entries = taskDir.listFiles() ?: return IntArray(0)
        val tids = ArrayList<Int>(entries.size)
        for (entry in entries) {
            val tid = entry.name.toIntOrNull() ?: continue
            if (tid > 0) tids.add(tid)
        }
        tids.sort()
        return tids.toIntArray()
    }

    private val binder = object : Binder() {
        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            if (code == INTERFACE_TRANSACTION) {
                reply?.writeString(DESCRIPTOR)
                return true
            }
            when (code) {
                TX_STATUS -> {
                    data.enforceInterface(DESCRIPTOR)
                    val res = if (KpmNative.ensureLoaded()) KpmNative.nativeAdminStatus() else null
                    reply?.writeNoException()
                    reply?.writeString(res)
                    return true
                }
                TX_GRANT -> {
                    data.enforceInterface(DESCRIPTOR)
                    val uid = data.readInt()
                    val token = if (KpmNative.ensureLoaded()) KpmNative.nativeAdminGrant(uid) else null
                    reply?.writeNoException()
                    reply?.writeString(token)
                    return true
                }
                TX_REVOKE -> {
                    data.enforceInterface(DESCRIPTOR)
                    val uid = data.readInt()
                    val ok = if (KpmNative.ensureLoaded()) KpmNative.nativeAdminRevoke(uid) else false
                    reply?.writeNoException()
                    reply?.writeInt(if (ok) 1 else 0)
                    return true
                }
                TX_CLEAR_ALL -> {
                    data.enforceInterface(DESCRIPTOR)
                    val ok = if (KpmNative.ensureLoaded()) KpmNative.nativeAdminClearAll() else false
                    reply?.writeNoException()
                    reply?.writeInt(if (ok) 1 else 0)
                    return true
                }
                TX_GRANT_PROXY -> {
                    data.enforceInterface(DESCRIPTOR)
                    val controllerUid = data.readInt()
                    val targetUid = data.readInt()
                    val controllerTgid = data.readInt()
                    val token = if (KpmNative.ensureLoaded()) {
                        KpmNative.nativeAdminGrantProxy(controllerUid, targetUid, controllerTgid)
                    } else {
                        null
                    }
                    reply?.writeNoException()
                    reply?.writeString(token)
                    return true
                }
                TX_FIND_PIDS -> {
                    data.enforceInterface(DESCRIPTOR)
                    val pkg = data.readString().orEmpty()
                    val expectedUid = data.readInt()
                    val pids = findPidsForPackage(pkg, expectedUid)
                    reply?.writeNoException()
                    reply?.writeIntArray(pids)
                    return true
                }
                TX_READ_PROC_MAPS -> {
                    data.enforceInterface(DESCRIPTOR)
                    val pid = data.readInt()
                    val gzBytes = readCompressedProcMaps(pid)
                    reply?.writeNoException()
                    reply?.writeByteArray(gzBytes)
                    return true
                }
                TX_LIST_TIDS -> {
                    data.enforceInterface(DESCRIPTOR)
                    val pid = data.readInt()
                    val tids = listTaskTids(pid)
                    reply?.writeNoException()
                    reply?.writeIntArray(tids)
                    return true
                }
                else -> return super.onTransact(code, data, reply, flags)
            }
        }
    }

    override fun onBind(intent: Intent): IBinder = binder
}
