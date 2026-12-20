package com.kulipai.splyra.cli

import com.kulipai.splyra.project.ProjectMode
import com.kulipai.splyra.project.ProjectRepository
import com.kulipai.splyra.project.ProjectTemplate
import com.kulipai.splyra.project.SplyraProject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.FileOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class ProjectCliDispatcherTest {

    @get:Rule
    val tmp = TemporaryFolder()

    @Test
    fun isSafeId_and_parseTemplate_validateInputs() {
        assertTrue(ProjectCliDispatcher.isSafeId("my-mod_1.0"))
        assertFalse(ProjectCliDispatcher.isSafeId(""))
        assertFalse(ProjectCliDispatcher.isSafeId(".."))
        assertFalse(ProjectCliDispatcher.isSafeId("a/b"))
        assertFalse(ProjectCliDispatcher.isSafeId("a\\b"))
        assertFalse(ProjectCliDispatcher.isSafeId("bad id"))

        assertEquals(ProjectTemplate.BASIC, ProjectCliDispatcher.parseTemplate(null))
        assertEquals(ProjectTemplate.SANDBOX, ProjectCliDispatcher.parseTemplate("sandbox"))
        assertEquals(ProjectTemplate.IL2CPP, ProjectCliDispatcher.parseTemplate("IL2CPP"))
    }

    @Test(expected = IllegalArgumentException::class)
    fun parseTemplate_rejectsUnknownTemplate() {
        ProjectCliDispatcher.parseTemplate("unknown_tpl")
    }

    @Test
    fun resolveSafeProjectFile_allowsNestedPathsAndBlocksTraversal() {
        val root = tmp.newFolder("proj")
        val ok = ProjectRepository.resolveSafeProjectFile(root, "src/utils/helper.lua")
        assertEquals(File(root, "src/utils/helper.lua").canonicalPath, ok.canonicalPath)

        for (bad in listOf("", "/etc/passwd", "../evil.lua", "src/../../evil.lua", "src//main.lua", "src/./main.lua")) {
            val failed = runCatching { ProjectRepository.resolveSafeProjectFile(root, bad) }.isFailure
            assertTrue("Expected failure for unsafe path: $bad", failed)
        }
    }

    @Test
    fun packAndUnpackProjectArchive_roundTripsAndRejectsZipSlip() {
        val projectsRoot = tmp.newFolder("projects")
        val srcProjDir = File(projectsRoot, "demo-mod").apply { mkdirs() }
        val manifestText = """{"name":"Demo Mod","version":"1.2.3","package":"com.example.app","entry":"src/main.lua","mode":"inject"}"""
        File(srcProjDir, "splyra.json").writeText(manifestText, Charsets.UTF_8)
        File(srcProjDir, "src").mkdirs()
        File(srcProjDir, "src/main.lua").writeText("print('v1')\n", Charsets.UTF_8)

        val srcProj = SplyraProject(
            id = "demo-mod",
            dir = srcProjDir,
            name = "Demo Mod",
            version = "1.2.3",
            targetPackage = "com.example.app",
            entry = "src/main.lua",
            description = "",
            lastModified = 0L,
            fileCount = 2,
            logEnabled = true,
            mode = ProjectMode.INJECT,
        )

        val archive = tmp.newFile("demo-mod.sly")
        ProjectRepository.packProjectArchiveToFile(srcProj, archive)

        val extractedDir = File(projectsRoot, "extracted")
        val count = ProjectRepository.unpackProjectZipSafely(archive, extractedDir)
        assertEquals(2, count)
        assertEquals(manifestText, File(extractedDir, "splyra.json").readText(Charsets.UTF_8))
        assertEquals("print('v1')\n", File(extractedDir, "src/main.lua").readText(Charsets.UTF_8))

        // Zip-Slip archive must throw SecurityException and not write outside target directory
        val evilZip = tmp.newFile("evil.sly")
        ZipOutputStream(FileOutputStream(evilZip)).use { zos ->
            zos.putNextEntry(ZipEntry("../escaped.txt"))
            zos.write("boom".toByteArray())
            zos.closeEntry()
        }
        val slipDir = File(projectsRoot, "slip_target")
        val slipped = runCatching {
            ProjectRepository.unpackProjectZipSafely(evilZip, slipDir)
        }
        assertTrue(slipped.isFailure)
        assertTrue(slipped.exceptionOrNull() is SecurityException)
        assertFalse(File(projectsRoot, "escaped.txt").exists())
    }
}
