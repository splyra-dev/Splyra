package com.kulipai.splyra.bridge

import java.io.PrintWriter
import java.io.StringWriter
import java.util.Locale

/**
 * Pure-Kotlin formatters for L1 uncaught Java crash blocks and L2 previous-exit summaries.
 * Kept free of Android runtime calls so JVM unit tests verify formatting directly.
 */
internal object CrashLogFormatter {
    const val MAX_CRASH_CHARS = 12 * 1024
    const val MAX_DESCRIPTION_CHARS = 240
    private const val TRUNC_SUFFIX = "\n... [truncated]"

    // Mirror android.app.ApplicationExitInfo REASON_* constants so formatting stays JVM-testable.
    const val REASON_EXIT_SELF = 1
    const val REASON_SIGNALED = 2
    const val REASON_LOW_MEMORY = 3
    const val REASON_CRASH = 4
    const val REASON_CRASH_NATIVE = 5
    const val REASON_ANR = 6
    const val REASON_INITIALIZATION_FAILURE = 7
    const val REASON_PERMISSION_CHANGE = 8
    const val REASON_EXCESSIVE_RESOURCE_USAGE = 9
    const val REASON_USER_REQUESTED = 10
    const val REASON_USER_STOPPED = 11
    const val REASON_DEPENDENCY_DIED = 12
    const val REASON_OTHER = 13
    const val REASON_FREEZER = 14
    const val REASON_PACKAGE_STATE_CHANGE = 15
    const val REASON_PACKAGE_UPDATED = 16

    fun signalName(sig: Int): String? = when (sig) {
        1 -> "SIGHUP"
        2 -> "SIGINT"
        4 -> "SIGILL"
        5 -> "SIGTRAP"
        6 -> "SIGABRT"
        7 -> "SIGBUS"
        8 -> "SIGFPE"
        9 -> "SIGKILL"
        11 -> "SIGSEGV"
        13 -> "SIGPIPE"
        14 -> "SIGALRM"
        15 -> "SIGTERM"
        31 -> "SIGSYS"
        else -> null
    }

    fun exitReasonName(reason: Int): String = when (reason) {
        REASON_EXIT_SELF -> "EXIT_SELF"
        REASON_SIGNALED -> "SIGNALED"
        REASON_LOW_MEMORY -> "LOW_MEMORY"
        REASON_CRASH -> "CRASH"
        REASON_CRASH_NATIVE -> "CRASH_NATIVE"
        REASON_ANR -> "ANR"
        REASON_INITIALIZATION_FAILURE -> "INITIALIZATION_FAILURE"
        REASON_PERMISSION_CHANGE -> "PERMISSION_CHANGE"
        REASON_EXCESSIVE_RESOURCE_USAGE -> "EXCESSIVE_RESOURCE_USAGE"
        REASON_USER_REQUESTED -> "USER_REQUESTED"
        REASON_USER_STOPPED -> "USER_STOPPED"
        REASON_DEPENDENCY_DIED -> "DEPENDENCY_DIED"
        REASON_OTHER -> "OTHER"
        REASON_FREEZER -> "FREEZER"
        REASON_PACKAGE_STATE_CHANGE -> "PACKAGE_STATE_CHANGE"
        REASON_PACKAGE_UPDATED -> "PACKAGE_UPDATED"
        else -> "UNKNOWN($reason)"
    }

    fun isAbnormalExitReason(reason: Int): Boolean = when (reason) {
        REASON_SIGNALED,
        REASON_LOW_MEMORY,
        REASON_CRASH,
        REASON_CRASH_NATIVE,
        REASON_ANR,
        REASON_INITIALIZATION_FAILURE,
        REASON_EXCESSIVE_RESOURCE_USAGE,
        REASON_FREEZER,
        -> true
        else -> false
    }

    fun formatJavaCrash(
        pid: Int,
        tid: Int,
        processName: String,
        threadName: String,
        threadId: Long,
        isMainThread: Boolean,
        throwable: Throwable,
        timestamp: String,
    ): String {
        val exClass = throwable.javaClass.name
        val exMessage = try {
            throwable.message?.replace('\r', ' ')?.replace('\n', ' ')
        } catch (_: Throwable) {
            "<message threw>"
        }
        val rawTrace = try {
            val sw = StringWriter(1024)
            PrintWriter(sw).use { pw ->
                throwable.printStackTrace(pw)
                pw.flush()
            }
            sw.toString().trimEnd()
        } catch (_: Throwable) {
            "$exClass: ${exMessage.orEmpty()} (printStackTrace failed)"
        }

        val sb = StringBuilder(minOf(rawTrace.length + 320, MAX_CRASH_CHARS + 128))
        sb.append("==================== [Splyra] UNCAUGHT JAVA EXCEPTION ====================\n")
        sb.append("time=").append(timestamp)
            .append(" pid=").append(pid)
            .append(" tid=").append(tid)
            .append(" process=").append(processName.ifBlank { "<unknown>" })
            .append('\n')
        sb.append("thread=\"").append(threadName).append("\" (id=")
            .append(threadId)
            .append(", main=").append(isMainThread)
            .append(")\n")
        sb.append("exception=").append(exClass)
        if (!exMessage.isNullOrBlank()) {
            sb.append(": ").append(exMessage)
        }
        sb.append('\n')
        sb.append(rawTrace)
        sb.append("\n==========================================================================")

        val full = sb.toString()
        if (full.length <= MAX_CRASH_CHARS) return full
        val keep = (MAX_CRASH_CHARS - TRUNC_SUFFIX.length).coerceAtLeast(0)
        return full.substring(0, keep) + TRUNC_SUFFIX
    }

    fun formatPreviousExit(
        pid: Int,
        processName: String,
        reason: Int,
        status: Int,
        timestampStr: String,
        pssKb: Long,
        rssKb: Long,
        description: String?,
    ): String {
        val reasonStr = exitReasonName(reason)
        val statusStr = if (reason == REASON_SIGNALED || reason == REASON_CRASH_NATIVE) {
            val sig = signalName(status)
            if (sig != null) "$status($sig)" else status.toString()
        } else {
            status.toString()
        }

        val sb = StringBuilder(192)
        sb.append("Previous exit: pid=").append(pid)
            .append(" proc=").append(processName.ifBlank { "<unknown>" })
            .append(" reason=").append(reasonStr)
            .append(" status=").append(statusStr)
            .append(" time=").append(timestampStr)
        if (pssKb > 0L) {
            sb.append(" pss=").append(formatMb(pssKb))
        }
        if (rssKb > 0L) {
            sb.append(" rss=").append(formatMb(rssKb))
        }
        val cleanDesc = description
            ?.replace('\r', ' ')
            ?.replace('\n', ' ')
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
        if (cleanDesc != null) {
            val truncated = if (cleanDesc.length > MAX_DESCRIPTION_CHARS) {
                cleanDesc.substring(0, MAX_DESCRIPTION_CHARS) + "..."
            } else {
                cleanDesc
            }
            sb.append(" desc=\"").append(truncated).append('"')
        }
        return sb.toString()
    }

    private fun formatMb(kb: Long): String {
        val mb = kb / 1024.0
        return String.format(Locale.US, "%.1fMB", mb)
    }
}
