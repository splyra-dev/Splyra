package com.kulipai.splyra.runtime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class KpmBridgeStatusTest {

    @Test
    fun parseStatus_validLoadedPayload() {
        val status = KpmBridgeController.parseStatus(
            "splyra-bridge 0.2.0 kpver=0xd09 sessions=2 rules=3 hits=42 exit_hook=1",
        )
        assertTrue(status.loaded)
        assertEquals("0.2.0", status.version)
        assertEquals("0xd09", status.kpver)
        assertEquals(2, status.sessions)
        assertEquals(3, status.rules)
        assertEquals(42L, status.hits)
        assertTrue(status.exitHook)
    }

    @Test
    fun parseStatus_nullEmptyAndInvalidPayloads() {
        assertFalse(KpmBridgeController.parseStatus(null).loaded)
        assertFalse(KpmBridgeController.parseStatus("").loaded)
        assertFalse(KpmBridgeController.parseStatus("unknown error").loaded)

        val partial = KpmBridgeController.parseStatus("splyra-bridge 0.2.0 exit_hook=0")
        assertTrue(partial.loaded)
        assertEquals(0, partial.sessions)
        assertFalse(partial.exitHook)
    }
}
