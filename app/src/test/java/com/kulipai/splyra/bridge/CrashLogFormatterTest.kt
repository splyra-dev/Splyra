package com.kulipai.splyra.bridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CrashLogFormatterTest {

    @Test
    fun formatJavaCrashIncludesThreadExceptionAndCauseChain() {
        val root = IllegalArgumentException("bad arg")
        val top = IllegalStateException("outer boom", root)
        val out = CrashLogFormatter.formatJavaCrash(
            pid = 1234,
            tid = 1234,
            processName = "com.example.app",
            threadName = "main",
            threadId = 2L,
            isMainThread = true,
            throwable = top,
            timestamp = "2026-12-25 23:20:00.123",
        )

        assertTrue(out.contains("UNCAUGHT JAVA EXCEPTION"))
        assertTrue(out.contains("pid=1234 tid=1234 process=com.example.app"))
        assertTrue(out.contains("""thread="main" (id=2, main=true)"""))
        assertTrue(out.contains("exception=java.lang.IllegalStateException: outer boom"))
        assertTrue(out.contains("Caused by: java.lang.IllegalArgumentException: bad arg"))
    }

    @Test
    fun formatJavaCrashTruncatesOversizedStackTraces() {
        val hugeMsg = "X".repeat(CrashLogFormatter.MAX_CRASH_CHARS + 2048)
        val out = CrashLogFormatter.formatJavaCrash(
            pid = 1,
            tid = 2,
            processName = "com.example.big",
            threadName = "worker",
            threadId = 99L,
            isMainThread = false,
            throwable = RuntimeException(hugeMsg),
            timestamp = "2026-12-25 23:20:00.000",
        )

        assertTrue(out.length <= CrashLogFormatter.MAX_CRASH_CHARS)
        assertTrue(out.endsWith("... [truncated]"))
    }

    @Test
    fun formatPreviousExitAnnotatesSignalsMemoryAndDescription() {
        val segv = CrashLogFormatter.formatPreviousExit(
            pid = 5678,
            processName = "com.example.app",
            reason = CrashLogFormatter.REASON_CRASH_NATIVE,
            status = 11,
            timestampStr = "2026-12-25 23:19:00.000",
            pssKb = 204800L,
            rssKb = 307200L,
            description = "line1\nline2",
        )
        assertTrue(segv.contains("reason=CRASH_NATIVE"))
        assertTrue(segv.contains("status=11(SIGSEGV)"))
        assertTrue(segv.contains("pss=200.0MB"))
        assertTrue(segv.contains("rss=300.0MB"))
        assertTrue(segv.contains("""desc="line1 line2""""))

        val killed = CrashLogFormatter.formatPreviousExit(
            pid = 5679,
            processName = "com.example.app:remote",
            reason = CrashLogFormatter.REASON_SIGNALED,
            status = 9,
            timestampStr = "2026-12-25 23:19:10.000",
            pssKb = 0L,
            rssKb = 0L,
            description = "A".repeat(400),
        )
        assertTrue(killed.contains("reason=SIGNALED"))
        assertTrue(killed.contains("status=9(SIGKILL)"))
        assertFalse(killed.contains("pss="))
        assertTrue(killed.contains("...\""))

        val userReq = CrashLogFormatter.formatPreviousExit(
            pid = 5680,
            processName = "com.example.app",
            reason = CrashLogFormatter.REASON_USER_REQUESTED,
            status = 0,
            timestampStr = "2026-12-25 23:19:20.000",
            pssKb = 0L,
            rssKb = 0L,
            description = null,
        )
        assertTrue(userReq.contains("reason=USER_REQUESTED status=0"))
    }

    @Test
    fun abnormalExitClassificationMatchesExpectedReasons() {
        assertTrue(CrashLogFormatter.isAbnormalExitReason(CrashLogFormatter.REASON_SIGNALED))
        assertTrue(CrashLogFormatter.isAbnormalExitReason(CrashLogFormatter.REASON_LOW_MEMORY))
        assertTrue(CrashLogFormatter.isAbnormalExitReason(CrashLogFormatter.REASON_CRASH))
        assertTrue(CrashLogFormatter.isAbnormalExitReason(CrashLogFormatter.REASON_CRASH_NATIVE))
        assertTrue(CrashLogFormatter.isAbnormalExitReason(CrashLogFormatter.REASON_ANR))
        assertTrue(CrashLogFormatter.isAbnormalExitReason(CrashLogFormatter.REASON_FREEZER))
        assertFalse(CrashLogFormatter.isAbnormalExitReason(CrashLogFormatter.REASON_EXIT_SELF))
        assertFalse(CrashLogFormatter.isAbnormalExitReason(CrashLogFormatter.REASON_USER_REQUESTED))
        assertFalse(CrashLogFormatter.isAbnormalExitReason(CrashLogFormatter.REASON_USER_STOPPED))
        assertEquals("SIGSEGV", CrashLogFormatter.signalName(11))
    }
}
