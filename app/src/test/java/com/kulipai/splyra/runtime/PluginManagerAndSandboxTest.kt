package com.kulipai.splyra.runtime

import com.kulipai.splyra.project.ProjectMode
import com.kulipai.splyra.project.ProjectTemplate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PluginManagerAndSandboxTest {

    @Test
    fun projectModeFromRaw_parsesInjectAndSandboxWithSafeFallback() {
        assertEquals(ProjectMode.INJECT, ProjectMode.fromRaw(null))
        assertEquals(ProjectMode.INJECT, ProjectMode.fromRaw(""))
        assertEquals(ProjectMode.INJECT, ProjectMode.fromRaw("inject"))
        assertEquals(ProjectMode.INJECT, ProjectMode.fromRaw("unknown"))
        assertEquals(ProjectMode.SANDBOX, ProjectMode.fromRaw("sandbox"))
        assertEquals(ProjectMode.SANDBOX, ProjectMode.fromRaw("  SANDBOX  "))
    }

    @Test
    fun projectTemplate_includesSandbox() {
        assertTrue(ProjectTemplate.entries.contains(ProjectTemplate.SANDBOX))
        assertEquals("sandbox", ProjectTemplate.SANDBOX.id)
    }

    @Test
    fun pluginInfo_holdsExpectedAbiAndFlags() {
        val info = PluginInfo(
            moduleName = "Dummy",
            pluginId = "splyra-dummy",
            version = "0.1.0",
            description = "Test plugin",
            abiVersion = 1,
            loaded = true,
            available = true,
            installed = true,
            source = "user",
            path = "/data/user/0/com.kulipai.splyra/files/plugins/arm64-v8a/libsplyra_dummy.so",
            error = "",
        )
        assertEquals("Dummy", info.moduleName)
        assertEquals(1, info.abiVersion)
        assertTrue(info.loaded && info.available && info.installed)

        val fallback = PluginInfo(
            moduleName = "Emu",
            pluginId = "splyra-emu",
            version = "",
            description = "",
            abiVersion = 1,
            loaded = false,
            available = false,
            installed = false,
            source = "none",
            path = "",
            error = "not installed",
        )
        assertFalse(fallback.installed)
        assertFalse(fallback.available)
    }
}
