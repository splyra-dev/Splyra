package com.kulipai.splyra.runtime

import com.kulipai.splyra.project.DeploymentRepository
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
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

    @Test
    fun isProxyVersionSupported_checksMinimumVersion090() {
        assertFalse(KpmBridgeController.isProxyVersionSupported(null))
        assertFalse(KpmBridgeController.isProxyVersionSupported(""))
        assertFalse(KpmBridgeController.isProxyVersionSupported("0.8.0"))
        assertFalse(KpmBridgeController.isProxyVersionSupported("0.8.1"))
        assertTrue(KpmBridgeController.isProxyVersionSupported("0.9.0"))
        assertTrue(KpmBridgeController.isProxyVersionSupported("v0.9.1-dirty"))
        assertTrue(KpmBridgeController.isProxyVersionSupported("1.0.0"))
    }

    @Test
    fun extractTargetPackageFromRemoteName_handlesBundlesScriptsAndMarkers() {
        assertEquals(
            "com.ad2001.frida0x8",
            DeploymentRepository.extractTargetPackageFromRemoteName("splyra_code_com.ad2001.frida0x8.sly"),
        )
        assertEquals(
            "com.example.demo",
            DeploymentRepository.extractTargetPackageFromRemoteName("splyra_com.example.demo.lua"),
        )
        assertEquals(
            "com.example.demo",
            DeploymentRepository.extractTargetPackageFromRemoteName("splyra_com.example.demo.luac"),
        )

        assertNull(DeploymentRepository.extractTargetPackageFromRemoteName("splyra_res_com.example.demo.sly"))
        assertNull(DeploymentRepository.extractTargetPackageFromRemoteName("splyra_default.sly"))
        assertNull(DeploymentRepository.extractTargetPackageFromRemoteName("splyra_default.lua"))
        assertNull(DeploymentRepository.extractTargetPackageFromRemoteName("splyra_kp_token_com.example.demo"))
        assertNull(DeploymentRepository.extractTargetPackageFromRemoteName("splyra_disabled_com.example.demo"))
        assertNull(DeploymentRepository.extractTargetPackageFromRemoteName("splyra_idx_com.example.demo.json"))
        assertNull(DeploymentRepository.extractTargetPackageFromRemoteName("splyra_config.json"))
        assertNull(DeploymentRepository.extractTargetPackageFromRemoteName("splyra_pcode_slot1.sly"))
        assertNull(DeploymentRepository.extractTargetPackageFromRemoteName("random.lua"))
    }
}
