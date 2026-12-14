package com.kulipai.splyra.ui.editor

import io.github.rosemoe.sora.lang.completion.CompletionItemKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class LuaEditorIntelligenceTest {

    @Before
    fun setUp() {
        SplyraLuaCompletionCatalog.resetForTest()
        val sampleKernelStub = """
            ---@class SplyraKernelRuleHandle
            ---@field pattern string 隐藏路径匹配串
            ---@field slot integer 槽位
            local KernelRuleHandle = {}

            --- 卸载规则
            ---@return boolean removed
            function KernelRuleHandle:unhook() end

            ---@class SplyraKernelRemoteModule
            ---@field name string 模块名
            ---@field base SplyraPtr 基址
            local KernelRemoteModule = {}

            --- 解析导出符号
            ---@param symName string
            ---@return SplyraPtr|nil addr
            function KernelRemoteModule:symbol(symName) end

            ---@class SplyraKernel
            local Kernel = {}

            --- 隐藏路径
            ---@param pattern string
            ---@param opts? table
            ---@return SplyraKernelRuleHandle|nil handle
            function Kernel.hidePath(pattern, opts) end

            --- 按文件名查找远程模块
            ---@param name string
            ---@param pidOrOpts? integer
            ---@return SplyraKernelRemoteModule|nil mod
            function Kernel.module(name, pidOrOpts) end

            --- 注册硬件断点
            ---@param addr any
            ---@param opts? table
            ---@param callback? function
            ---@return table|nil handle
            function Kernel.watchHw(addr, opts, callback) end

            return Kernel
        """.trimIndent().lines()
        SplyraLuaCompletionCatalog.parseStubLines("Kernel", sampleKernelStub)
    }

    @Test
    fun parseStubLines_separatesModuleAndHandleClassesWithoutPollution() {
        val kernelMembers = SplyraLuaCompletionCatalog.getMembersForType("Kernel")
        assertTrue(kernelMembers.any { it.name == "hidePath" && it.returnType == "SplyraKernelRuleHandle" && it.insertText == "hidePath()" })
        assertTrue(kernelMembers.any { it.name == "watchHw" && it.insertText == "watchHw()" && it.params.size == 3 })
        assertTrue(kernelMembers.any { it.name == "module" && it.returnType == "SplyraKernelRemoteModule" })
        assertTrue(kernelMembers.none { it.name == "unhook" || it.name == "symbol" || it.name == "pattern" })

        val handleMembers = SplyraLuaCompletionCatalog.getMembersForType("SplyraKernelRuleHandle")
        assertTrue(handleMembers.any { it.name == "unhook" && it.isMethodSyntax && it.insertText == "unhook()" && it.params.isEmpty() })
        assertTrue(handleMembers.any { it.name == "pattern" && it.kind == CompletionItemKind.Field })

        val modMembers = SplyraLuaCompletionCatalog.getMembersForType("SplyraKernelRemoteModule")
        assertTrue(modMembers.any { it.name == "symbol" && it.params == listOf("symName") && it.insertText == "symbol()" })
        assertTrue(modMembers.any { it.name == "base" && it.kind == CompletionItemKind.Field })
    }

    @Test
    fun analyzeDocument_infersLocalTableFieldsAliasesAndReturnTypes() {
        val code = """
            local user = { name = "Neko", age = 18, enabled = true }
            local data = user
            local K = require("Kernel")
            local m = K.module("libc.so")
            local h = K.hidePath("/data/local/tmp")
            local function calc(a, b, c)
                return a + b + c
            end
        """.trimIndent()

        val syms = LuaContextAnalyzer.analyzeDocument(code)

        val fields = syms.resolveFieldsFor("data")
        assertEquals("string", fields.first { it.name == "name" }.type)
        assertEquals("number", fields.first { it.name == "age" }.type)
        assertEquals("boolean", fields.first { it.name == "enabled" }.type)

        assertEquals("Kernel", syms.resolveTypeFor("K"))
        assertEquals("SplyraKernelRemoteModule", syms.resolveTypeFor("m"))
        assertEquals("SplyraKernelRuleHandle", syms.resolveTypeFor("h"))
        assertEquals(listOf("a", "b", "c"), syms.localFunctions["calc"]?.params)
    }

    @Test
    fun detectStringContext_matchesRequireJavaClassSyscallAndNativeLib() {
        val req1 = LuaContextAnalyzer.detectStringContext("""local k = require("Ker""")
        assertEquals(StringContextKind.REQUIRE, req1?.kind)
        assertEquals("Ker", req1?.prefix)

        val req2 = LuaContextAnalyzer.detectStringContext("""require 'utils.help""")
        assertEquals(StringContextKind.REQUIRE, req2?.kind)
        assertEquals("utils.help", req2?.prefix)

        val javaCtx = LuaContextAnalyzer.detectStringContext("""local File = Java.use("java.io.Fi""")
        assertEquals(StringContextKind.JAVA_CLASS, javaCtx?.kind)
        assertEquals("java.io.Fi", javaCtx?.prefix)

        val scCtx = LuaContextAnalyzer.detectStringContext("""Kernel.traceSyscall("open""")
        assertEquals(StringContextKind.SYSCALL, scCtx?.kind)
        assertEquals("open", scCtx?.prefix)

        val libCtx = LuaContextAnalyzer.detectStringContext("""Native.module("libil2""")
        assertEquals(StringContextKind.NATIVE_LIB, libCtx?.kind)
        assertEquals("libil2", libCtx?.prefix)

        assertNull(LuaContextAnalyzer.detectStringContext("""local s = "hello"""))
    }

    @Test
    fun resolveSignatureHelp_tracksActiveParamAcrossNestingAndStrings() {
        val code = """
            local K = require("Kernel")
            local function calc(first, second, third)
                return first
            end
            K.watchHw(addr, { mode = "x,y" }, 
        """.trimIndent()

        // Line 4: `K.watchHw(addr, { mode = "x,y" }, ` -> cursor at end (col 34) => activeParamIndex = 2
        val line4 = code.lines()[4]
        val sig = LuaContextAnalyzer.resolveSignatureHelp(code, 4, line4.length)
        assertNotNull(sig)
        assertEquals("watchHw", sig!!.functionName)
        assertEquals(2, sig.activeParamIndex)
        assertEquals(listOf("addr", "opts", "callback"), sig.signatures.first().params)

        // Nested call inside string-containing call: local calc(10, foo(1, 2), )
        val code2 = """
            local function calc(first, second, third)
            end
            local res = calc(bar(1, 2), 
        """.trimIndent()
        val line2 = code2.lines()[2]
        val sig2 = LuaContextAnalyzer.resolveSignatureHelp(code2, 2, line2.length)
        assertNotNull(sig2)
        assertEquals("calc", sig2!!.functionName)
        assertEquals(1, sig2.activeParamIndex)
        assertEquals(listOf("first", "second", "third"), sig2.signatures.first().params)
    }

    @Test
    fun syntaxChecker_parsesMultibyteUtf8LinesAndOffsetsCorrectly() {
        val code = "-- 40 中文 😀\n7local Tasks = require \"app.tasks\"\n"
        val raw = "[string \"@check\"]:2: unexpected symbol near '7'"

        val issue = LuaSyntaxChecker.parseLuaJitError(code, raw)
        assertEquals(2, issue.line)
        assertEquals("unexpected symbol near '7'", issue.message)

        val expectedLine2 = "7local Tasks = require \"app.tasks\""
        assertEquals(expectedLine2, code.substring(issue.startOffset, issue.endOffset))

        // Kotlin fallback sanity check
        assertNull(LuaSyntaxChecker.check("local x = { a = 1 }\nprint(x.a)\n", nativeChecker = null))
        val badFallback = LuaSyntaxChecker.check("local s = \"unclosed\n", nativeChecker = null)
        assertNotNull(badFallback)
        assertEquals(1, badFallback!!.line)
    }
}
