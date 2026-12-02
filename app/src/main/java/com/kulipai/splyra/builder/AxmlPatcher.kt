package com.kulipai.splyra.builder

import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.ZipFile

internal object AxmlPatcher {
    const val STUB_PLACEHOLDER_PKG = "com.kulipai.splyra.stub.placeholder"
    const val STUB_PLACEHOLDER_VER_NAME = "__SPLYRA_VER_NAME__"
    const val STUB_PLACEHOLDER_LABEL = "__SPLYRA_APP_LABEL__"
    const val STUB_PLACEHOLDER_DESC = "__SPLYRA_APP_DESC__"
    const val STUB_PLACEHOLDER_VER_CODE = 99999999
    const val STUB_LAUNCHER_ALIAS = "com.kulipai.splyra.stub.LauncherAlias"

    private const val RES_ATTR_NAME = 0x01010003
    private const val RES_ATTR_ENABLED = 0x0101000E
    private const val RES_ATTR_VERSION_CODE = 0x0101021B

    private const val RES_STRING_POOL_TYPE = 0x0001
    private const val RES_TABLE_TYPE = 0x0002
    private const val RES_XML_TYPE = 0x0003
    private const val RES_XML_START_ELEMENT_TYPE = 0x0102
    private const val RES_XML_RESOURCE_MAP_TYPE = 0x0180
    private const val RES_TABLE_PACKAGE_TYPE = 0x0200

    private const val TYPE_STRING = 0x03
    private const val TYPE_INT_DEC = 0x10
    private const val TYPE_INT_HEX = 0x11
    private const val TYPE_INT_BOOLEAN = 0x12

    data class StubValidationResult(
        val valid: Boolean,
        val errorMessage: String? = null,
    )

    private data class ParsedStringPool(
        val strings: List<String>,
        val flags: Int,
        val styleCount: Int,
        val styleOffsets: ByteArray?,
        val styleData: ByteArray?,
        val chunkSize: Int,
    )

    fun validateStubApk(file: File): StubValidationResult {
        if (!file.isFile || file.length() < 1024L) {
            return StubValidationResult(false, "Invalid or empty APK file")
        }
        return runCatching {
            ZipFile(file).use { zf ->
                val manifestEntry = zf.getEntry("AndroidManifest.xml")
                    ?: return StubValidationResult(false, "Missing AndroidManifest.xml")
                if (zf.getEntry("resources.arsc") == null) {
                    return StubValidationResult(false, "Missing resources.arsc")
                }
                if (zf.getEntry("classes.dex") == null) {
                    return StubValidationResult(false, "Missing classes.dex")
                }
                val manifestBytes = zf.getInputStream(manifestEntry).use { it.readBytes() }
                if (manifestBytes.size < 16 || u16(manifestBytes, 0) != RES_XML_TYPE) {
                    return StubValidationResult(false, "Invalid binary AndroidManifest.xml")
                }
                val hdrSize = u16(manifestBytes, 2)
                val pool = parseStringPool(manifestBytes, hdrSize)
                if (STUB_PLACEHOLDER_PKG !in pool.strings) {
                    return StubValidationResult(
                        false,
                        "Not a valid Splyra stub template (missing placeholder package)",
                    )
                }
                StubValidationResult(true)
            }
        }.getOrElse { err ->
            StubValidationResult(false, err.message ?: "Failed to read stub APK")
        }
    }

    fun patchManifest(
        axmlBytes: ByteArray,
        replacements: Map<String, String>,
        versionCode: Int? = null,
        launcherIcon: Boolean? = null,
    ): ByteArray {
        require(axmlBytes.size >= 8) { "AXML buffer too short" }
        val rtype = u16(axmlBytes, 0)
        val rhdr = u16(axmlBytes, 2)
        require(rtype == RES_XML_TYPE) { "Invalid AXML header type: 0x${rtype.toString(16)}" }

        val effective = HashMap(replacements)
        effective[STUB_PLACEHOLDER_PKG]?.let { targetPkg ->
            val placeholderAuth = "$STUB_PLACEHOLDER_PKG.XposedService"
            if (!effective.containsKey(placeholderAuth)) {
                effective[placeholderAuth] = "$targetPkg.XposedService"
            }
        }

        val poolOff = rhdr
        val pool = parseStringPool(axmlBytes, poolOff)

        var resMapIds = IntArray(0)
        val scanOff = poolOff + pool.chunkSize
        if (scanOff + 8 <= axmlBytes.size) {
            val ct = u16(axmlBytes, scanOff)
            val chs = u16(axmlBytes, scanOff + 2)
            val csz = u32(axmlBytes, scanOff + 4)
            if (ct == RES_XML_RESOURCE_MAP_TYPE && scanOff + csz <= axmlBytes.size && csz >= chs) {
                val count = (csz - chs) / 4
                resMapIds = IntArray(count) { i -> u32(axmlBytes, scanOff + chs + i * 4) }
            }
        }

        val protectedCount = resMapIds.size
        val newStrings = pool.strings.mapIndexed { idx, value ->
            if (idx < protectedCount) value else effective[value] ?: value
        }
        val newPool = buildStringPool(newStrings, pool.flags, pool.styleCount, pool.styleOffsets, pool.styleData)
        val tail = axmlBytes.copyOfRange(poolOff + pool.chunkSize, axmlBytes.size)

        if (versionCode != null || launcherIcon != null) {
            var patchedVc = false
            var patchedAlias = false
            var pos = 0
            while (pos + 8 <= tail.size) {
                val ct = u16(tail, pos)
                val chs = u16(tail, pos + 2)
                val csz = u32(tail, pos + 4)
                if (csz <= 0 || pos + csz > tail.size) break
                if (ct == RES_XML_START_ELEMENT_TYPE && pos + chs + 14 <= tail.size) {
                    val body = pos + chs
                    val attrStart = u16(tail, body + 8)
                    val attrSize = u16(tail, body + 10)
                    val attrCount = u16(tail, body + 12)
                    var isLauncherAlias = false
                    var enabledAttrOffset = -1

                    for (ai in 0 until attrCount) {
                        val aoff = body + attrStart + ai * attrSize
                        if (aoff + 20 > tail.size) break
                        val anameIdx = u32(tail, aoff + 4)
                        val dtype = tail[aoff + 15].toInt() and 0xFF
                        val dval = u32(tail, aoff + 16)
                        val attrResId = if (anameIdx in resMapIds.indices) resMapIds[anameIdx] else 0
                        val attrName = if (anameIdx in pool.strings.indices) pool.strings[anameIdx] else ""

                        if (versionCode != null) {
                            val isVcAttr = attrResId == RES_ATTR_VERSION_CODE ||
                                (attrName == "versionCode" && dval == STUB_PLACEHOLDER_VER_CODE)
                            if (isVcAttr && (dtype == TYPE_INT_DEC || dtype == TYPE_INT_HEX)) {
                                putI32(tail, aoff + 16, versionCode)
                                patchedVc = true
                            }
                        }
                        if (launcherIcon != null) {
                            if ((attrResId == RES_ATTR_NAME || attrName == "name") && dtype == TYPE_STRING) {
                                val sval = if (dval in pool.strings.indices) pool.strings[dval] else ""
                                if (sval == STUB_LAUNCHER_ALIAS || sval.endsWith(".LauncherAlias")) {
                                    isLauncherAlias = true
                                }
                            }
                            if ((attrResId == RES_ATTR_ENABLED || attrName == "enabled") && dtype == TYPE_INT_BOOLEAN) {
                                enabledAttrOffset = aoff
                            }
                        }
                    }

                    if (launcherIcon != null && isLauncherAlias && enabledAttrOffset >= 0) {
                        putI32(tail, enabledAttrOffset + 16, if (launcherIcon) -1 else 0)
                        patchedAlias = true
                    }
                }
                pos += csz
            }
            if (versionCode != null && !patchedVc) {
                error("Failed to locate android:versionCode attribute in stub AndroidManifest.xml")
            }
            if (launcherIcon != null && !patchedAlias) {
                error("Failed to locate LauncherAlias android:enabled attribute in stub AndroidManifest.xml")
            }
        }

        val out = ByteArray(poolOff + newPool.size + tail.size)
        System.arraycopy(axmlBytes, 0, out, 0, poolOff)
        System.arraycopy(newPool, 0, out, poolOff, newPool.size)
        System.arraycopy(tail, 0, out, poolOff + newPool.size, tail.size)
        putI32(out, 4, out.size)
        return out
    }

    fun patchResourcesArsc(
        arscBytes: ByteArray,
        newPackageName: String,
        description: String? = null,
    ): ByteArray {
        require(arscBytes.size >= 8) { "resources.arsc buffer too short" }
        val rtype = u16(arscBytes, 0)
        val rhdr = u16(arscBytes, 2)
        require(rtype == RES_TABLE_TYPE) { "Invalid resources.arsc header type: 0x${rtype.toString(16)}" }

        val poolOff = rhdr
        val pool = parseStringPool(arscBytes, poolOff)
        val updatedStrings = if (description != null) {
            pool.strings.map { s -> if (s == STUB_PLACEHOLDER_DESC) description else s }
        } else {
            pool.strings
        }
        val newPool = buildStringPool(updatedStrings, pool.flags, pool.styleCount, pool.styleOffsets, pool.styleData)
        val rest = arscBytes.copyOfRange(poolOff + pool.chunkSize, arscBytes.size)

        if (newPackageName.isNotEmpty()) {
            require(newPackageName.length < 128) {
                "Package name too long for resources.arsc (>127 chars): $newPackageName"
            }
            val encodedPkg = ByteArray(256)
            val rawUtf16 = newPackageName.toByteArray(Charsets.UTF_16LE)
            System.arraycopy(rawUtf16, 0, encodedPkg, 0, minOf(rawUtf16.size, 256))

            var pos = 0
            var patchedPkg = false
            while (pos + 8 <= rest.size) {
                val ct = u16(rest, pos)
                val chs = u16(rest, pos + 2)
                val csz = u32(rest, pos + 4)
                if (csz <= 0 || pos + csz > rest.size) break
                if (ct == RES_TABLE_PACKAGE_TYPE && chs >= 268 && pos + 268 <= rest.size) {
                    System.arraycopy(encodedPkg, 0, rest, pos + 12, 256)
                    patchedPkg = true
                }
                pos += csz
            }
            require(patchedPkg) { "No RES_TABLE_PACKAGE_TYPE chunk found in resources.arsc" }
        }

        val out = ByteArray(poolOff + newPool.size + rest.size)
        System.arraycopy(arscBytes, 0, out, 0, poolOff)
        System.arraycopy(newPool, 0, out, poolOff, newPool.size)
        System.arraycopy(rest, 0, out, poolOff + newPool.size, rest.size)
        putI32(out, 4, out.size)
        return out
    }

    fun extractIconEntryFromArsc(arscBytes: ByteArray): String? = runCatching {
        if (arscBytes.size < 8 || u16(arscBytes, 0) != RES_TABLE_TYPE) return@runCatching null
        val rhdr = u16(arscBytes, 2)
        val pool = parseStringPool(arscBytes, rhdr)
        val iconRegex = Regex("""^res/.*\.png$""")
        pool.strings.firstOrNull { iconRegex.matches(it) }
    }.getOrNull()

    private fun parseStringPool(buf: ByteArray, off: Int): ParsedStringPool {
        val ctype = u16(buf, off)
        require(ctype == RES_STRING_POOL_TYPE) {
            "Expected RES_STRING_POOL_TYPE (0x0001) at $off, got 0x${ctype.toString(16)}"
        }
        val hdrSize = u16(buf, off + 2)
        val chunkSize = u32(buf, off + 4)
        val strCount = u32(buf, off + 8)
        val styleCount = u32(buf, off + 12)
        val flags = u32(buf, off + 16)
        val stringsStart = u32(buf, off + 20)
        val stylesStart = u32(buf, off + 24)
        val isUtf8 = (flags and 0x100) != 0

        val offsets = IntArray(strCount) { i -> u32(buf, off + hdrSize + i * 4) }
        val stringsBase = off + stringsStart
        val strings = ArrayList<String>(strCount)
        for (relOff in offsets) {
            var p = stringsBase + relOff
            if (isUtf8) {
                val (_, nextP1) = decodeUtf8Len(buf, p)
                val (byteLen, nextP2) = decodeUtf8Len(buf, nextP1)
                strings.add(String(buf, nextP2, byteLen, Charsets.UTF_8))
            } else {
                val (charLen, nextP) = decodeUtf16Len(buf, p)
                p = nextP
                strings.add(String(buf, p, charLen * 2, Charsets.UTF_16LE))
            }
        }

        var styleOffsets: ByteArray? = null
        var styleData: ByteArray? = null
        if (styleCount > 0 && stylesStart > 0) {
            val styleOffsetsStart = off + hdrSize + strCount * 4
            val stylesOff = off + stylesStart
            styleOffsets = buf.copyOfRange(styleOffsetsStart, styleOffsetsStart + styleCount * 4)
            styleData = buf.copyOfRange(stylesOff, off + chunkSize)
        }

        return ParsedStringPool(
            strings = strings,
            flags = flags,
            styleCount = styleCount,
            styleOffsets = styleOffsets,
            styleData = styleData,
            chunkSize = chunkSize,
        )
    }

    private fun buildStringPool(
        strings: List<String>,
        flags: Int,
        styleCount: Int,
        styleOffsets: ByteArray?,
        styleData: ByteArray?,
    ): ByteArray {
        val isUtf8 = (flags and 0x100) != 0
        val hdrSize = 28
        val strOffsets = IntArray(strings.size)
        val blob = ByteArrayOutputStream()

        strings.forEachIndexed { idx, s ->
            strOffsets[idx] = blob.size()
            val rawU16 = s.toByteArray(Charsets.UTF_16LE)
            val utf16Units = rawU16.size / 2
            if (isUtf8) {
                val rawUtf8 = s.toByteArray(Charsets.UTF_8)
                encodeUtf8Len(blob, utf16Units)
                encodeUtf8Len(blob, rawUtf8.size)
                blob.write(rawUtf8)
                blob.write(0)
            } else {
                encodeUtf16Len(blob, utf16Units)
                blob.write(rawU16)
                blob.write(0)
                blob.write(0)
            }
        }

        while (blob.size() % 4 != 0) {
            blob.write(0)
        }

        val blobBytes = blob.toByteArray()
        val offsetsTableSize = (strings.size + styleCount) * 4
        val stringsStart = hdrSize + offsetsTableSize
        val hasStyles = styleCount > 0 && styleOffsets != null && styleData != null
        val stylesStart = if (hasStyles) stringsStart + blobBytes.size else 0
        val styleBytesLen = if (hasStyles) styleData!!.size else 0

        val rawTotal = stringsStart + blobBytes.size + styleBytesLen
        val pad = (4 - (rawTotal % 4)) % 4
        val totalSize = rawTotal + pad

        val out = ByteBuffer.allocate(totalSize).order(ByteOrder.LITTLE_ENDIAN)
        out.putShort(RES_STRING_POOL_TYPE.toShort())
        out.putShort(hdrSize.toShort())
        out.putInt(totalSize)
        out.putInt(strings.size)
        out.putInt(styleCount)
        out.putInt(flags)
        out.putInt(stringsStart)
        out.putInt(stylesStart)
        for (o in strOffsets) {
            out.putInt(o)
        }
        if (hasStyles) {
            out.put(styleOffsets!!)
        }
        out.put(blobBytes)
        if (hasStyles) {
            out.put(styleData!!)
        }
        repeat(pad) { out.put(0) }
        return out.array()
    }

    private fun decodeUtf8Len(buf: ByteArray, pos: Int): Pair<Int, Int> {
        val b0 = buf[pos].toInt() and 0xFF
        if ((b0 and 0x80) == 0) return b0 to (pos + 1)
        val b1 = buf[pos + 1].toInt() and 0xFF
        return (((b0 and 0x7F) shl 8) or b1) to (pos + 2)
    }

    private fun encodeUtf8Len(out: ByteArrayOutputStream, value: Int) {
        if (value < 0x80) {
            out.write(value)
        } else {
            out.write(0x80 or ((value shr 8) and 0x7F))
            out.write(value and 0xFF)
        }
    }

    private fun decodeUtf16Len(buf: ByteArray, pos: Int): Pair<Int, Int> {
        val w0 = u16(buf, pos)
        if ((w0 and 0x8000) == 0) return w0 to (pos + 2)
        val w1 = u16(buf, pos + 2)
        return (((w0 and 0x7FFF) shl 16) or w1) to (pos + 4)
    }

    private fun encodeUtf16Len(out: ByteArrayOutputStream, value: Int) {
        if (value < 0x8000) {
            out.write(value and 0xFF)
            out.write((value shr 8) and 0xFF)
        } else {
            val high = 0x8000 or ((value shr 16) and 0x7FFF)
            val low = value and 0xFFFF
            out.write(high and 0xFF)
            out.write((high shr 8) and 0xFF)
            out.write(low and 0xFF)
            out.write((low shr 8) and 0xFF)
        }
    }

    private fun u16(buf: ByteArray, off: Int): Int =
        (buf[off].toInt() and 0xFF) or ((buf[off + 1].toInt() and 0xFF) shl 8)

    private fun u32(buf: ByteArray, off: Int): Int =
        (buf[off].toInt() and 0xFF) or
            ((buf[off + 1].toInt() and 0xFF) shl 8) or
            ((buf[off + 2].toInt() and 0xFF) shl 16) or
            ((buf[off + 3].toInt() and 0xFF) shl 24)

    private fun putI32(buf: ByteArray, off: Int, value: Int) {
        buf[off] = (value and 0xFF).toByte()
        buf[off + 1] = ((value shr 8) and 0xFF).toByte()
        buf[off + 2] = ((value shr 16) and 0xFF).toByte()
        buf[off + 3] = ((value shr 24) and 0xFF).toByte()
    }
}
