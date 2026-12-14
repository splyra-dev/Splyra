package com.kulipai.splyra.runtime

import com.kulipai.splyra.cli.CliReceiver
import com.kulipai.splyra.project.ProjectMode
import com.kulipai.splyra.project.ProjectTemplate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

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

    @Test
    fun formatSandboxEvalOutput_handlesLogsOnlyReturnAndError() {
        assertEquals(
            "42",
            CliReceiver.formatSandboxEvalOutput(SandboxEvalResult(ok = true, output = "42")),
        )
        assertEquals(
            "EMU_IMPORT_PASS",
            CliReceiver.formatSandboxEvalOutput(
                SandboxEvalResult(
                    ok = true,
                    output = "",
                    logs = listOf(SandboxLogLine(seq = 1L, level = "I", tag = "Splyra", msg = "EMU_IMPORT_PASS")),
                ),
            ),
        )
        assertEquals(
            "line1\nreturned",
            CliReceiver.formatSandboxEvalOutput(
                SandboxEvalResult(
                    ok = true,
                    output = "returned",
                    logs = listOf(SandboxLogLine(seq = 2L, level = "I", tag = "Splyra", msg = "line1")),
                ),
            ),
        )
        assertEquals(
            "OK",
            CliReceiver.formatSandboxEvalOutput(SandboxEvalResult(ok = true)),
        )
        assertEquals(
            "boom",
            CliReceiver.formatSandboxEvalOutput(SandboxEvalResult(ok = false, error = "boom")),
        )
    }

    @Test
    fun officialCatalog_containsEmuSpec() {
        val emu = PluginManager.OFFICIAL_CATALOG.firstOrNull { it.alias == "emu" }
        assertTrue(emu != null)
        assertEquals("Emu", emu!!.moduleName)
        assertEquals("splyra-emu", emu.pluginId)
        assertEquals("splyra-dev/splyra-emu", emu.repo)
        assertTrue(emu.releasesUrl.startsWith("https://github.com/splyra-dev/splyra-emu/releases"))
    }

    @Test
    fun extractSoFromZip_prefersPreferredAbiAndSplyraLib_andRejectsTraversal() {
        val tmpDir = Files.createTempDirectory("splyra_plugin_zip_test").toFile()
        try {
            val zipFile = File(tmpDir, "emu.zip")
            val elfDummy = ByteArray(128) { 0x41 }
            elfDummy[0] = 0x7F
            elfDummy[1] = 'E'.code.toByte()
            elfDummy[2] = 'L'.code.toByte()
            elfDummy[3] = 'F'.code.toByte()

            val arm64Bytes = elfDummy.copyOf().also { it[64] = 0x64 }
            ZipOutputStream(FileOutputStream(zipFile)).use { zos ->
                zos.putNextEntry(ZipEntry("../evil/libsplyra_bad.so"))
                zos.write(elfDummy)
                zos.closeEntry()

                zos.putNextEntry(ZipEntry("armeabi-v7a/libsplyra_emu.so"))
                zos.write(elfDummy)
                zos.closeEntry()

                zos.putNextEntry(ZipEntry("arm64-v8a/libsplyra_emu.so"))
                zos.write(arm64Bytes)
                zos.closeEntry()
            }

            val outSo = File(tmpDir, "out.so")
            assertTrue(PluginManager.extractSoFromZip(zipFile, outSo, preferredAbi = "arm64-v8a"))
            assertEquals(128L, outSo.length())
            assertEquals(0x64.toByte(), outSo.readBytes()[64])

            val emptyZip = File(tmpDir, "no_so.zip")
            ZipOutputStream(FileOutputStream(emptyZip)).use { zos ->
                zos.putNextEntry(ZipEntry("README.md"))
                zos.write("hello".toByteArray())
                zos.closeEntry()
            }
            val outNone = File(tmpDir, "none.so")
            assertFalse(PluginManager.extractSoFromZip(emptyZip, outNone, preferredAbi = "arm64-v8a"))
        } finally {
            tmpDir.deleteRecursively()
        }
    }
}
