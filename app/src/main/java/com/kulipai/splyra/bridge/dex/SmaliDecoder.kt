package com.kulipai.splyra.bridge.dex

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.TreeMap
import java.util.TreeSet
import java.util.zip.ZipFile

/**
 * 纯 Kotlin 轻量级按需 Dalvik 字节码 -> Smali 反汇编器（零外部依赖，惰性加载）。
 * 支持标准 DEX 035~041 格式、Base + Split APK（ZipFile）、内存转储 .dex 及 ByteArray。
 */
internal object SmaliDecoder {

    class DexIndex(private val raw: ByteArray, val sourceName: String) {
        private val buf: ByteBuffer = ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN)

        val stringIdsSize: Int
        val stringIdsOff: Int
        val typeIdsSize: Int
        val typeIdsOff: Int
        val protoIdsSize: Int
        val protoIdsOff: Int
        val fieldIdsSize: Int
        val fieldIdsOff: Int
        val methodIdsSize: Int
        val methodIdsOff: Int
        val classDefsSize: Int
        val classDefsOff: Int

        private val stringCache: Array<String?>

        init {
            require(raw.size >= 0x70) { "Invalid DEX size: ${raw.size}" }
            require(raw[0] == 'd'.code.toByte() && raw[1] == 'e'.code.toByte() && raw[2] == 'x'.code.toByte() && raw[3] == '\n'.code.toByte()) {
                "Invalid DEX magic"
            }
            stringIdsSize = buf.getInt(0x38)
            stringIdsOff = buf.getInt(0x3c)
            typeIdsSize = buf.getInt(0x40)
            typeIdsOff = buf.getInt(0x44)
            protoIdsSize = buf.getInt(0x48)
            protoIdsOff = buf.getInt(0x4c)
            fieldIdsSize = buf.getInt(0x50)
            fieldIdsOff = buf.getInt(0x54)
            methodIdsSize = buf.getInt(0x58)
            methodIdsOff = buf.getInt(0x5c)
            classDefsSize = buf.getInt(0x60)
            classDefsOff = buf.getInt(0x64)
            stringCache = arrayOfNulls(stringIdsSize.coerceAtLeast(0))
        }

        private fun u16(off: Int): Int = buf.getShort(off).toInt() and 0xffff
        private fun s16(off: Int): Int = buf.getShort(off).toInt()
        private fun s32(off: Int): Int = buf.getInt(off)
        private fun u8(off: Int): Int = raw[off].toInt() and 0xff

        private fun readUleb128(posRef: IntArray): Int {
            var p = posRef[0]
            var result = 0
            var shift = 0
            while (true) {
                val b = raw[p++].toInt() and 0xff
                result = result or ((b and 0x7f) shl shift)
                if ((b and 0x80) == 0) break
                shift += 7
            }
            posRef[0] = p
            return result
        }

        private fun readSleb128(posRef: IntArray): Int {
            var p = posRef[0]
            var result = 0
            var shift = 0
            var b: Int
            do {
                b = raw[p++].toInt() and 0xff
                result = result or ((b and 0x7f) shl shift)
                shift += 7
            } while ((b and 0x80) != 0 && shift < 35)
            if ((b and 0x40) != 0 && shift < 32) {
                result = result or (-1 shl shift)
            }
            posRef[0] = p
            return result
        }

        fun stringAt(idx: Int): String {
            if (idx < 0 || idx >= stringIdsSize) return "<bad_str#$idx>"
            stringCache[idx]?.let { return it }
            val dataOff = buf.getInt(stringIdsOff + idx * 4)
            val pos = intArrayOf(dataOff)
            readUleb128(pos) // utf16_size
            val s = decodeMutf8(pos[0])
            stringCache[idx] = s
            return s
        }

        private fun decodeMutf8(start: Int): String {
            var p = start
            val sb = StringBuilder()
            while (p < raw.size) {
                val a = raw[p++].toInt() and 0xff
                if (a == 0) break
                when {
                    a < 0x80 -> sb.append(a.toChar())
                    (a and 0xe0) == 0xc0 -> {
                        val b = raw[p++].toInt() and 0xff
                        sb.append((((a and 0x1f) shl 6) or (b and 0x3f)).toChar())
                    }
                    (a and 0xf0) == 0xe0 -> {
                        val b = raw[p++].toInt() and 0xff
                        val c = raw[p++].toInt() and 0xff
                        sb.append((((a and 0x0f) shl 12) or ((b and 0x3f) shl 6) or (c and 0x3f)).toChar())
                    }
                    else -> sb.append('?')
                }
            }
            return sb.toString()
        }

        fun typeDesc(typeIdx: Int): String {
            if (typeIdx < 0 || typeIdx >= typeIdsSize) return "<bad_type#$typeIdx>"
            val strIdx = buf.getInt(typeIdsOff + typeIdx * 4)
            return stringAt(strIdx)
        }

        fun protoSignature(protoIdx: Int): String {
            if (protoIdx < 0 || protoIdx >= protoIdsSize) return "()V"
            val base = protoIdsOff + protoIdx * 12
            val retIdx = buf.getInt(base + 4)
            val paramsOff = buf.getInt(base + 8)
            val sb = StringBuilder("(")
            if (paramsOff != 0) {
                val count = buf.getInt(paramsOff)
                for (i in 0 until count) {
                    val tIdx = u16(paramsOff + 4 + i * 2)
                    sb.append(typeDesc(tIdx))
                }
            }
            sb.append(')').append(typeDesc(retIdx))
            return sb.toString()
        }

        fun fieldRef(fieldIdx: Int): String {
            if (fieldIdx < 0 || fieldIdx >= fieldIdsSize) return "<bad_field#$fieldIdx>"
            val base = fieldIdsOff + fieldIdx * 8
            val clsIdx = u16(base)
            val typeIdx = u16(base + 2)
            val nameIdx = buf.getInt(base + 4)
            return "${typeDesc(clsIdx)}->${stringAt(nameIdx)}:${typeDesc(typeIdx)}"
        }

        fun methodRef(methodIdx: Int): String {
            if (methodIdx < 0 || methodIdx >= methodIdsSize) return "<bad_method#$methodIdx>"
            val base = methodIdsOff + methodIdx * 8
            val clsIdx = u16(base)
            val protoIdx = u16(base + 2)
            val nameIdx = buf.getInt(base + 4)
            return "${typeDesc(clsIdx)}->${stringAt(nameIdx)}${protoSignature(protoIdx)}"
        }

        fun methodParts(methodIdx: Int): Triple<String, String, String> {
            val base = methodIdsOff + methodIdx * 8
            val clsIdx = u16(base)
            val protoIdx = u16(base + 2)
            val nameIdx = buf.getInt(base + 4)
            return Triple(typeDesc(clsIdx), stringAt(nameIdx), protoSignature(protoIdx))
        }

        private data class EncodedField(val fieldIdx: Int, val accessFlags: Int)
        private data class EncodedMethod(val methodIdx: Int, val accessFlags: Int, val codeOff: Int)
        private data class ClassDefInfo(
            val classDesc: String,
            val accessFlags: Int,
            val superDesc: String?,
            val sourceFile: String?,
            val interfaces: List<String>,
            val staticFields: List<EncodedField>,
            val instanceFields: List<EncodedField>,
            val directMethods: List<EncodedMethod>,
            val virtualMethods: List<EncodedMethod>,
        )

        private fun findClassDef(targetClassDesc: String): ClassDefInfo? {
            for (i in 0 until classDefsSize) {
                val base = classDefsOff + i * 32
                val clsIdx = buf.getInt(base)
                val desc = typeDesc(clsIdx)
                if (desc != targetClassDesc) continue

                val accessFlags = buf.getInt(base + 4)
                val superIdx = buf.getInt(base + 8)
                val superDesc = if (superIdx != -1) typeDesc(superIdx) else null
                val ifacesOff = buf.getInt(base + 12)
                val srcIdx = buf.getInt(base + 16)
                val sourceFile = if (srcIdx != -1) stringAt(srcIdx) else null
                val classDataOff = buf.getInt(base + 24)

                val interfaces = ArrayList<String>()
                if (ifacesOff != 0) {
                    val cnt = buf.getInt(ifacesOff)
                    for (k in 0 until cnt) {
                        interfaces.add(typeDesc(u16(ifacesOff + 4 + k * 2)))
                    }
                }

                val staticFields = ArrayList<EncodedField>()
                val instanceFields = ArrayList<EncodedField>()
                val directMethods = ArrayList<EncodedMethod>()
                val virtualMethods = ArrayList<EncodedMethod>()
                if (classDataOff != 0) {
                    val pos = intArrayOf(classDataOff)
                    val sfCnt = readUleb128(pos)
                    val ifCnt = readUleb128(pos)
                    val dmCnt = readUleb128(pos)
                    val vmCnt = readUleb128(pos)

                    var fIdx = 0
                    for (k in 0 until sfCnt) {
                        fIdx += readUleb128(pos)
                        staticFields.add(EncodedField(fIdx, readUleb128(pos)))
                    }
                    fIdx = 0
                    for (k in 0 until ifCnt) {
                        fIdx += readUleb128(pos)
                        instanceFields.add(EncodedField(fIdx, readUleb128(pos)))
                    }
                    var mIdx = 0
                    for (k in 0 until dmCnt) {
                        mIdx += readUleb128(pos)
                        directMethods.add(EncodedMethod(mIdx, readUleb128(pos), readUleb128(pos)))
                    }
                    mIdx = 0
                    for (k in 0 until vmCnt) {
                        mIdx += readUleb128(pos)
                        virtualMethods.add(EncodedMethod(mIdx, readUleb128(pos), readUleb128(pos)))
                    }
                }
                return ClassDefInfo(
                    desc, accessFlags, superDesc, sourceFile, interfaces,
                    staticFields, instanceFields, directMethods, virtualMethods,
                )
            }
            return null
        }

        fun decodeMethod(classDesc: String, methodName: String, methodProto: String): String? {
            val cls = findClassDef(classDesc) ?: return null
            for (em in cls.directMethods + cls.virtualMethods) {
                val (_, name, proto) = methodParts(em.methodIdx)
                if (name == methodName && proto == methodProto) {
                    return renderMethod(em, includeClassHeader = false)
                }
            }
            return null
        }

        fun decodeClass(
            classDesc: String,
            headersOnly: Boolean = false,
            maxMethods: Int = 32,
        ): String? {
            val cls = findClassDef(classDesc) ?: return null
            val sb = StringBuilder()
            sb.append(".class ").append(formatAccessFlags(cls.accessFlags, isClass = true)).append(cls.classDesc).append('\n')
            cls.superDesc?.let { sb.append(".super ").append(it).append('\n') }
            cls.sourceFile?.let { sb.append(".source \"").append(escapeSmaliString(it)).append("\"\n") }
            if (cls.interfaces.isNotEmpty()) {
                sb.append('\n')
                for (iface in cls.interfaces) {
                    sb.append(".implements ").append(iface).append('\n')
                }
            }

            if (cls.staticFields.isNotEmpty()) {
                sb.append("\n# static fields\n")
                for (f in cls.staticFields) {
                    val base = fieldIdsOff + f.fieldIdx * 8
                    val name = stringAt(buf.getInt(base + 4))
                    val ftype = typeDesc(u16(base + 2))
                    sb.append(".field ").append(formatAccessFlags(f.accessFlags, isField = true))
                        .append(name).append(':').append(ftype).append('\n')
                }
            }
            if (cls.instanceFields.isNotEmpty()) {
                sb.append("\n# instance fields\n")
                for (f in cls.instanceFields) {
                    val base = fieldIdsOff + f.fieldIdx * 8
                    val name = stringAt(buf.getInt(base + 4))
                    val ftype = typeDesc(u16(base + 2))
                    sb.append(".field ").append(formatAccessFlags(f.accessFlags, isField = true))
                        .append(name).append(':').append(ftype).append('\n')
                }
            }

            val allMethods = cls.directMethods.map { it to true } + cls.virtualMethods.map { it to false }
            val limit = if (maxMethods > 0) maxMethods else allMethods.size
            var printedDirectHeader = false
            var printedVirtualHeader = false
            var renderedCount = 0

            for ((em, isDirect) in allMethods) {
                if (renderedCount >= limit) {
                    sb.append("\n# ... truncated remaining ${allMethods.size - renderedCount} methods (pass maxMethods=0 for all)\n")
                    break
                }
                if (isDirect && !printedDirectHeader) {
                    sb.append("\n# direct methods\n")
                    printedDirectHeader = true
                } else if (!isDirect && !printedVirtualHeader) {
                    sb.append("\n# virtual methods\n")
                    printedVirtualHeader = true
                }
                if (headersOnly) {
                    val (_, name, proto) = methodParts(em.methodIdx)
                    sb.append(".method ").append(formatAccessFlags(em.accessFlags))
                        .append(name).append(proto).append('\n')
                        .append(".end method\n")
                } else {
                    sb.append(renderMethod(em, includeClassHeader = false)).append('\n')
                }
                renderedCount++
            }
            return sb.toString().trimEnd()
        }

        private data class CatchHandlerItem(val typeDesc: String?, val handlerAddr: Int)
        private data class TryBlock(val startAddr: Int, val endAddr: Int, val handlers: List<CatchHandlerItem>)

        private fun renderMethod(em: EncodedMethod, includeClassHeader: Boolean): String {
            val (clsDesc, name, proto) = methodParts(em.methodIdx)
            val sb = StringBuilder()
            if (includeClassHeader) {
                sb.append("# ").append(clsDesc).append('\n')
            }
            sb.append(".method ").append(formatAccessFlags(em.accessFlags))
                .append(name).append(proto).append('\n')

            if (em.codeOff == 0) {
                sb.append(".end method")
                return sb.toString()
            }

            val regsSize = u16(em.codeOff)
            val insSize = u16(em.codeOff + 2)
            val triesSize = u16(em.codeOff + 6)
            val insnsSize = buf.getInt(em.codeOff + 12)
            val insnsByteOff = em.codeOff + 16
            val localRegs = (regsSize - insSize).coerceAtLeast(0)

            sb.append("    .registers ").append(regsSize).append('\n')

            fun reg(r: Int): String = if (r >= localRegs) "p${r - localRegs}" else "v$r"

            fun wordAt(pc: Int): Int = u16(insnsByteOff + pc * 2)
            fun sWordAt(pc: Int): Int = s16(insnsByteOff + pc * 2)
            fun intAt(pc: Int): Int = s32(insnsByteOff + pc * 2)
            fun longAt(pc: Int): Long = buf.getLong(insnsByteOff + pc * 2)

            // Parse try/catch blocks
            val tries = ArrayList<TryBlock>(triesSize)
            if (triesSize > 0) {
                val pad = if ((insnsSize and 1) != 0) 2 else 0
                val triesOff = insnsByteOff + insnsSize * 2 + pad
                val handlersListOff = triesOff + triesSize * 8
                for (ti in 0 until triesSize) {
                    val tOff = triesOff + ti * 8
                    val startAddr = buf.getInt(tOff)
                    val insnCount = u16(tOff + 4)
                    val handlerRel = u16(tOff + 6)
                    val pos = intArrayOf(handlersListOff + handlerRel)
                    val size = readSleb128(pos)
                    val absSize = kotlin.math.abs(size)
                    val items = ArrayList<CatchHandlerItem>(absSize + 1)
                    for (hi in 0 until absSize) {
                        val typeIdx = readUleb128(pos)
                        val addr = readUleb128(pos)
                        items.add(CatchHandlerItem(typeDesc(typeIdx), addr))
                    }
                    if (size <= 0) {
                        val catchAllAddr = readUleb128(pos)
                        items.add(CatchHandlerItem(null, catchAllAddr))
                    }
                    tries.add(TryBlock(startAddr, startAddr + insnCount, items))
                }
            }

            // Pass 1: discover payload tables and branch/try labels
            val payloadKind = HashMap<Int, Int>() // pc -> opcode (0x100/0x200/0x300)
            val labels = TreeMap<Int, TreeSet<String>>()
            fun addLabel(pc: Int, nameLbl: String) {
                labels.getOrPut(pc) { TreeSet() }.add(nameLbl)
            }

            for ((idx, tb) in tries.withIndex()) {
                addLabel(tb.startAddr, "try_start_$idx")
                addLabel(tb.endAddr, "try_end_$idx")
                for (h in tb.handlers) {
                    addLabel(h.handlerAddr, if (h.typeDesc == null) "catchall_$idx" else "catch_${idx}_${h.handlerAddr.toString(16)}")
                }
            }

            var pc = 0
            while (pc < insnsSize) {
                val w0 = wordAt(pc)
                val op = w0 and 0xff
                if (op == 0x00 && (w0 == 0x0100 || w0 == 0x0200 || w0 == 0x0300) && payloadKind.containsKey(pc)) {
                    pc += payloadUnitLen(w0, pc, ::wordAt, ::intAt)
                    continue
                }
                val size = insnUnitLen(op)
                when (op) {
                    0x28 -> { // goto +AA
                        val off = (w0 shr 8).toByte().toInt()
                        addLabel(pc + off, "goto_${(pc + off).toString(16)}")
                    }
                    0x29 -> { // goto/16 +AAAA
                        val off = sWordAt(pc + 1)
                        addLabel(pc + off, "goto_${(pc + off).toString(16)}")
                    }
                    0x2a -> { // goto/32 +AAAAAAAA
                        val off = intAt(pc + 1)
                        addLabel(pc + off, "goto_${(pc + off).toString(16)}")
                    }
                    in 0x32..0x3d -> { // if-* +AAAA
                        val off = sWordAt(pc + 1)
                        addLabel(pc + off, "cond_${(pc + off).toString(16)}")
                    }
                    0x26 -> { // fill-array-data +BBBBBBBB
                        val target = pc + intAt(pc + 1)
                        payloadKind[target] = 0x0300
                        addLabel(target, "array_${target.toString(16)}")
                    }
                    0x2b -> { // packed-switch +BBBBBBBB
                        val target = pc + intAt(pc + 1)
                        payloadKind[target] = 0x0100
                        addLabel(target, "pswitch_data_${target.toString(16)}")
                        if (target in 0 until insnsSize) {
                            val cnt = wordAt(target + 1)
                            for (k in 0 until cnt) {
                                val caseOff = intAt(target + 4 + k * 2)
                                addLabel(pc + caseOff, "pswitch_${(pc + caseOff).toString(16)}")
                            }
                        }
                    }
                    0x2c -> { // sparse-switch +BBBBBBBB
                        val target = pc + intAt(pc + 1)
                        payloadKind[target] = 0x0200
                        addLabel(target, "sswitch_data_${target.toString(16)}")
                        if (target in 0 until insnsSize) {
                            val cnt = wordAt(target + 1)
                            for (k in 0 until cnt) {
                                val caseOff = intAt(target + 2 + cnt * 2 + k * 2)
                                addLabel(pc + caseOff, "sswitch_${(pc + caseOff).toString(16)}")
                            }
                        }
                    }
                }
                pc += size
            }

            // Index try catches starting/ending at each pc
            val tryStartsAt = HashMap<Int, MutableList<Pair<Int, TryBlock>>>()
            val tryEndsAt = HashMap<Int, MutableList<Pair<Int, TryBlock>>>()
            for ((idx, tb) in tries.withIndex()) {
                tryStartsAt.getOrPut(tb.startAddr) { ArrayList() }.add(idx to tb)
                tryEndsAt.getOrPut(tb.endAddr) { ArrayList() }.add(idx to tb)
            }

            fun emitBoundaryTags(curPc: Int) {
                tryEndsAt[curPc]?.forEach { (idx, tb) ->
                    sb.append("    :try_end_").append(idx).append('\n')
                    for (h in tb.handlers) {
                        if (h.typeDesc == null) {
                            sb.append("    .catchall {:try_start_").append(idx).append(" .. :try_end_").append(idx)
                                .append("} :catchall_").append(idx).append('\n')
                        } else {
                            sb.append("    .catch ").append(h.typeDesc).append(" {:try_start_").append(idx)
                                .append(" .. :try_end_").append(idx).append("} :catch_").append(idx).append('_')
                                .append(h.handlerAddr.toString(16)).append('\n')
                        }
                    }
                }
                labels[curPc]?.forEach { lbl ->
                    if (!lbl.startsWith("try_start_") && !lbl.startsWith("try_end_")) {
                        sb.append("    :").append(lbl).append('\n')
                    }
                }
                tryStartsAt[curPc]?.forEach { (idx, _) ->
                    sb.append("    :try_start_").append(idx).append('\n')
                }
            }

            // Pass 2: disassemble instructions
            pc = 0
            while (pc < insnsSize) {
                emitBoundaryTags(pc)
                val w0 = wordAt(pc)
                val op = w0 and 0xff
                if (op == 0x00 && payloadKind.containsKey(pc)) {
                    val pLen = renderPayload(sb, w0, pc, insnsSize, ::wordAt, ::intAt)
                    pc += pLen
                    continue
                }
                val size = insnUnitLen(op)
                val line = decodeInsn(op, w0, pc, ::wordAt, ::sWordAt, ::intAt, ::longAt, ::reg, payloadKind)
                sb.append("    ").append(line).append('\n')
                pc += size
            }
            emitBoundaryTags(insnsSize)
            sb.append(".end method")
            return sb.toString()
        }

        private fun renderPayload(
            sb: StringBuilder,
            ident: Int,
            pc: Int,
            insnsSize: Int,
            wordAt: (Int) -> Int,
            intAt: (Int) -> Int,
        ): Int {
            when (ident) {
                0x0100 -> {
                    val cnt = wordAt(pc + 1)
                    val firstKey = intAt(pc + 2)
                    sb.append("    .packed-switch ").append(formatHexInt(firstKey)).append('\n')
                    // Note: targets are relative to the switch instruction, resolve best-effort
                    for (k in 0 until cnt) {
                        val rel = intAt(pc + 4 + k * 2)
                        sb.append("        # target_rel=").append(rel).append('\n')
                    }
                    sb.append("    .end packed-switch\n")
                    return (4 + cnt * 2).coerceAtLeast(1)
                }
                0x0200 -> {
                    val cnt = wordAt(pc + 1)
                    sb.append("    .sparse-switch\n")
                    for (k in 0 until cnt) {
                        val key = intAt(pc + 2 + k * 2)
                        val rel = intAt(pc + 2 + cnt * 2 + k * 2)
                        sb.append("        ").append(formatHexInt(key)).append(" -> rel=").append(rel).append('\n')
                    }
                    sb.append("    .end sparse-switch\n")
                    return (2 + cnt * 4).coerceAtLeast(1)
                }
                0x0300 -> {
                    val elemWidth = wordAt(pc + 1)
                    val elemCount = intAt(pc + 2)
                    val dataUnits = (elemCount * elemWidth + 1) / 2
                    sb.append("    .array-data ").append(elemWidth).append(" # ").append(elemCount).append(" elements\n")
                    val maxUnits = minOf(dataUnits, 16)
                    for (u in 0 until maxUnits) {
                        if (pc + 4 + u < insnsSize) {
                            sb.append("        0x").append(wordAt(pc + 4 + u).toString(16)).append('\n')
                        }
                    }
                    if (dataUnits > maxUnits) {
                        sb.append("        # ... (").append(dataUnits - maxUnits).append(" more half-words)\n")
                    }
                    sb.append("    .end array-data\n")
                    return (4 + dataUnits).coerceAtLeast(1)
                }
            }
            return 1
        }

        private fun decodeInsn(
            op: Int,
            w0: Int,
            pc: Int,
            wordAt: (Int) -> Int,
            sWordAt: (Int) -> Int,
            intAt: (Int) -> Int,
            longAt: (Int) -> Long,
            reg: (Int) -> String,
            payloadKind: Map<Int, Int>,
        ): String {
            val name = OPCODE_NAMES[op] ?: return "unknown-op-0x${op.toString(16)}"
            val a = (w0 shr 8) and 0x0f
            val b = (w0 shr 12) and 0x0f
            val aa = (w0 shr 8) and 0xff

            return when (op) {
                // 10x
                0x00, 0x0e -> name
                // 12x
                0x01, 0x04, 0x07, 0x21, in 0x7b..0x8f, in 0xb0..0xcf ->
                    "$name ${reg(a)}, ${reg(b)}"
                // 22x
                0x02, 0x05, 0x08 ->
                    "$name ${reg(aa)}, ${reg(wordAt(pc + 1))}"
                // 32x
                0x03, 0x06, 0x09 ->
                    "$name ${reg(wordAt(pc + 1))}, ${reg(wordAt(pc + 2))}"
                // 11x
                in 0x0a..0x0d, in 0x0f..0x11, 0x1d, 0x1e, 0x27 ->
                    "$name ${reg(aa)}"
                // 11n
                0x12 -> {
                    val lit = ((b shl 28) shr 28)
                    "$name ${reg(a)}, ${formatHexInt(lit)}"
                }
                // 21s
                0x13, 0x16 -> {
                    val lit = sWordAt(pc + 1)
                    "$name ${reg(aa)}, ${formatHexInt(lit)}"
                }
                // 31i
                0x14, 0x17 -> {
                    val lit = intAt(pc + 1)
                    val extra = if (op == 0x14) " # ${java.lang.Float.intBitsToFloat(lit)}f" else ""
                    "$name ${reg(aa)}, ${formatHexInt(lit)}$extra"
                }
                // 21h
                0x15 -> {
                    val lit = sWordAt(pc + 1).toLong() shl 16
                    "$name ${reg(aa)}, ${formatHexLong(lit)}"
                }
                0x19 -> {
                    val lit = sWordAt(pc + 1).toLong() shl 48
                    "$name ${reg(aa)}, ${formatHexLong(lit)}"
                }
                // 51l
                0x18 -> {
                    val lit = longAt(pc + 1)
                    "$name ${reg(aa)}, ${formatHexLong(lit)}L"
                }
                // 21c string/type/field
                0x1a -> "$name ${reg(aa)}, \"${escapeSmaliString(stringAt(wordAt(pc + 1)))}\""
                0x1b -> "$name ${reg(aa)}, \"${escapeSmaliString(stringAt(intAt(pc + 1)))}\""
                0x1c, 0x1f, 0x22 -> "$name ${reg(aa)}, ${typeDesc(wordAt(pc + 1))}"
                // 22c type / field
                0x20, 0x23 -> "$name ${reg(a)}, ${reg(b)}, ${typeDesc(wordAt(pc + 1))}"
                in 0x52..0x5f -> "$name ${reg(a)}, ${reg(b)}, ${fieldRef(wordAt(pc + 1))}"
                in 0x60..0x6d -> "$name ${reg(aa)}, ${fieldRef(wordAt(pc + 1))}"
                // 23x
                in 0x2d..0x31, in 0x44..0x51, in 0x90..0xaf -> {
                    val w1 = wordAt(pc + 1)
                    val bb = w1 and 0xff
                    val cc = (w1 shr 8) and 0xff
                    "$name ${reg(aa)}, ${reg(bb)}, ${reg(cc)}"
                }
                // 10t / 20t / 30t
                0x28 -> {
                    val target = pc + (w0 shr 8).toByte().toInt()
                    "$name :goto_${target.toString(16)}"
                }
                0x29 -> {
                    val target = pc + sWordAt(pc + 1)
                    "$name :goto_${target.toString(16)}"
                }
                0x2a -> {
                    val target = pc + intAt(pc + 1)
                    "$name :goto_${target.toString(16)}"
                }
                // 22t if-*
                in 0x32..0x37 -> {
                    val target = pc + sWordAt(pc + 1)
                    "$name ${reg(a)}, ${reg(b)}, :cond_${target.toString(16)}"
                }
                // 21t if-*z
                in 0x38..0x3d -> {
                    val target = pc + sWordAt(pc + 1)
                    "$name ${reg(aa)}, :cond_${target.toString(16)}"
                }
                // 31t fill-array-data / switches
                0x26 -> {
                    val target = pc + intAt(pc + 1)
                    "$name ${reg(aa)}, :array_${target.toString(16)}"
                }
                0x2b -> {
                    val target = pc + intAt(pc + 1)
                    "$name ${reg(aa)}, :pswitch_data_${target.toString(16)}"
                }
                0x2c -> {
                    val target = pc + intAt(pc + 1)
                    "$name ${reg(aa)}, :sswitch_data_${target.toString(16)}"
                }
                // 22b binop/lit8
                in 0xd8..0xe2 -> {
                    val w1 = wordAt(pc + 1)
                    val bb = w1 and 0xff
                    val lit = ((w1 shr 8).toByte()).toInt()
                    "$name ${reg(aa)}, ${reg(bb)}, ${formatHexInt(lit)}"
                }
                // 22s binop/lit16
                in 0xd0..0xd7 -> {
                    val lit = sWordAt(pc + 1)
                    "$name ${reg(a)}, ${reg(b)}, ${formatHexInt(lit)}"
                }
                // 35c filled-new-array / invoke-*
                0x24, in 0x6e..0x72 -> {
                    val refIdx = wordAt(pc + 1)
                    val w2 = wordAt(pc + 2)
                    val cnt = (w0 shr 12) and 0x0f
                    val g = (w0 shr 8) and 0x0f
                    val regs = intArrayOf(
                        w2 and 0x0f,
                        (w2 shr 4) and 0x0f,
                        (w2 shr 8) and 0x0f,
                        (w2 shr 12) and 0x0f,
                        g,
                    )
                    val regList = (0 until cnt.coerceAtMost(5)).joinToString(", ") { reg(regs[it]) }
                    val targetStr = if (op == 0x24) typeDesc(refIdx) else methodRef(refIdx)
                    "$name {$regList}, $targetStr"
                }
                // 3rc filled-new-array/range / invoke-*/range
                0x25, in 0x74..0x78 -> {
                    val cnt = aa
                    val refIdx = wordAt(pc + 1)
                    val startReg = wordAt(pc + 2)
                    val regSpan = if (cnt == 0) "{}" else if (cnt == 1) "{${reg(startReg)}}" else "{${reg(startReg)} .. ${reg(startReg + cnt - 1)}}"
                    val targetStr = if (op == 0x25) typeDesc(refIdx) else methodRef(refIdx)
                    "$name $regSpan, $targetStr"
                }
                // 45cc invoke-polymorphic
                0xfa -> {
                    val methIdx = wordAt(pc + 1)
                    val w2 = wordAt(pc + 2)
                    val protoIdx = wordAt(pc + 3)
                    val cnt = (w0 shr 12) and 0x0f
                    val g = (w0 shr 8) and 0x0f
                    val regs = intArrayOf(
                        w2 and 0x0f, (w2 shr 4) and 0x0f, (w2 shr 8) and 0x0f, (w2 shr 12) and 0x0f, g
                    )
                    val regList = (0 until cnt.coerceAtMost(5)).joinToString(", ") { reg(regs[it]) }
                    "$name {$regList}, ${methodRef(methIdx)}, ${protoSignature(protoIdx)}"
                }
                // 4rcc invoke-polymorphic/range
                0xfb -> {
                    val cnt = aa
                    val methIdx = wordAt(pc + 1)
                    val startReg = wordAt(pc + 2)
                    val protoIdx = wordAt(pc + 3)
                    val regSpan = if (cnt == 0) "{}" else "{${reg(startReg)} .. ${reg(startReg + cnt - 1)}}"
                    "$name $regSpan, ${methodRef(methIdx)}, ${protoSignature(protoIdx)}"
                }
                // 35c / 3rc invoke-custom
                0xfc -> {
                    val csIdx = wordAt(pc + 1)
                    val w2 = wordAt(pc + 2)
                    val cnt = (w0 shr 12) and 0x0f
                    val g = (w0 shr 8) and 0x0f
                    val regs = intArrayOf(w2 and 0x0f, (w2 shr 4) and 0x0f, (w2 shr 8) and 0x0f, (w2 shr 12) and 0x0f, g)
                    val regList = (0 until cnt.coerceAtMost(5)).joinToString(", ") { reg(regs[it]) }
                    "$name {$regList}, call_site@$csIdx"
                }
                0xfd -> {
                    val cnt = aa
                    val csIdx = wordAt(pc + 1)
                    val startReg = wordAt(pc + 2)
                    val regSpan = if (cnt == 0) "{}" else "{${reg(startReg)} .. ${reg(startReg + cnt - 1)}}"
                    "$name $regSpan, call_site@$csIdx"
                }
                else -> name
            }
        }
    }

    // ==================== 辅助加载与格式化 ====================

    fun loadFromApkPaths(paths: List<String>): List<DexIndex> {
        val out = ArrayList<DexIndex>()
        for (p in paths) {
            val f = File(p)
            if (!f.isFile) continue
            if (p.endsWith(".dex")) {
                out.add(DexIndex(f.readBytes(), f.name))
                continue
            }
            ZipFile(f).use { zip ->
                val entries = zip.entries()
                val dexEntries = ArrayList<String>()
                while (entries.hasMoreElements()) {
                    val e = entries.nextElement()
                    if (!e.isDirectory && e.name.startsWith("classes") && e.name.endsWith(".dex") && !e.name.contains('/')) {
                        dexEntries.add(e.name)
                    }
                }
                dexEntries.sort()
                for (name in dexEntries) {
                    val entry = zip.getEntry(name) ?: continue
                    val bytes = zip.getInputStream(entry).use { it.readBytes() }
                    out.add(DexIndex(bytes, "${f.name}!$name"))
                }
            }
        }
        return out
    }

    fun loadFromDir(dir: File): List<DexIndex> {
        val files = (dir.listFiles { f -> f.isFile && f.name.endsWith(".dex") } ?: emptyArray()).sortedBy { it.name }
        return files.map { DexIndex(it.readBytes(), it.name) }
    }

    fun truncateLines(text: String, maxLines: Int): String {
        if (maxLines <= 0) return text
        val lines = text.split('\n')
        if (lines.size <= maxLines) return text
        return lines.take(maxLines).joinToString("\n") +
            "\n# ... truncated (${lines.size - maxLines} more lines; pass { maxLines = 0 } for full output)"
    }

    private fun formatHexInt(v: Int): String = if (v < 0) "-0x${(-v.toLong()).toString(16)}" else "0x${v.toString(16)}"
    private fun formatHexLong(v: Long): String = if (v < 0) "-0x${(-v).toString(16)}" else "0x${v.toString(16)}"

    private fun escapeSmaliString(s: String): String {
        val sb = StringBuilder(s.length)
        for (ch in s) {
            when (ch) {
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                '\\' -> sb.append("\\\\")
                '"' -> sb.append("\\\"")
                else -> if (ch.code < 0x20 || ch.code > 0x7e) {
                    sb.append("\\u").append(ch.code.toString(16).padStart(4, '0'))
                } else {
                    sb.append(ch)
                }
            }
        }
        return sb.toString()
    }

    private fun formatAccessFlags(flags: Int, isClass: Boolean = false, isField: Boolean = false): String {
        val parts = ArrayList<String>()
        if ((flags and 0x0001) != 0) parts.add("public")
        if ((flags and 0x0002) != 0) parts.add("private")
        if ((flags and 0x0004) != 0) parts.add("protected")
        if ((flags and 0x0008) != 0) parts.add("static")
        if ((flags and 0x0010) != 0) parts.add("final")
        if (!isClass && !isField && (flags and 0x0020) != 0) parts.add("synchronized")
        if (isField && (flags and 0x0040) != 0) parts.add("volatile")
        if (!isClass && !isField && (flags and 0x0040) != 0) parts.add("bridge")
        if (isField && (flags and 0x0080) != 0) parts.add("transient")
        if (!isClass && !isField && (flags and 0x0080) != 0) parts.add("varargs")
        if (!isClass && !isField && (flags and 0x0100) != 0) parts.add("native")
        if (isClass && (flags and 0x0200) != 0) parts.add("interface")
        if (!isField && (flags and 0x0400) != 0) parts.add("abstract")
        if ((flags and 0x1000) != 0) parts.add("synthetic")
        if (isClass && (flags and 0x2000) != 0) parts.add("annotation")
        if ((flags and 0x4000) != 0) parts.add("enum")
        if ((flags and 0x10000) != 0) parts.add("constructor")
        if ((flags and 0x20000) != 0) parts.add("declared-synchronized")
        return if (parts.isEmpty()) "" else parts.joinToString(" ") + " "
    }

    private fun payloadUnitLen(ident: Int, pc: Int, wordAt: (Int) -> Int, intAt: (Int) -> Int): Int {
        return when (ident) {
            0x0100 -> (4 + wordAt(pc + 1) * 2).coerceAtLeast(1)
            0x0200 -> (2 + wordAt(pc + 1) * 4).coerceAtLeast(1)
            0x0300 -> (4 + (intAt(pc + 2) * wordAt(pc + 1) + 1) / 2).coerceAtLeast(1)
            else -> 1
        }
    }

    private fun insnUnitLen(op: Int): Int {
        return when (op) {
            0x00, 0x01, 0x04, 0x07, in 0x0a..0x12, 0x1d, 0x1e, 0x21, 0x27, 0x28, in 0x3e..0x43,
            in 0x7b..0x8f, in 0xb0..0xcf, in 0xe3..0xf9 -> 1

            0x02, 0x05, 0x08, 0x13, 0x15, 0x16, 0x19, 0x1a, 0x1c, 0x1f, 0x20, 0x22, 0x23, 0x29,
            in 0x2d..0x3d, in 0x44..0x6d, in 0x90..0xaf, in 0xd0..0xe2, 0xfe, 0xff -> 2

            0x03, 0x06, 0x09, 0x14, 0x17, 0x1b, 0x24, 0x25, 0x26, 0x2a, 0x2b, 0x2c,
            in 0x6e..0x72, in 0x74..0x78, 0xfc, 0xfd -> 3

            0xfa, 0xfb -> 4
            0x18 -> 5
            else -> 1
        }
    }

    private val OPCODE_NAMES = arrayOfNulls<String>(256).apply {
        val m = mapOf(
            0x00 to "nop",
            0x01 to "move", 0x02 to "move/from16", 0x03 to "move/16",
            0x04 to "move-wide", 0x05 to "move-wide/from16", 0x06 to "move-wide/16",
            0x07 to "move-object", 0x08 to "move-object/from16", 0x09 to "move-object/16",
            0x0a to "move-result", 0x0b to "move-result-wide", 0x0c to "move-result-object", 0x0d to "move-exception",
            0x0e to "return-void", 0x0f to "return", 0x10 to "return-wide", 0x11 to "return-object",
            0x12 to "const/4", 0x13 to "const/16", 0x14 to "const", 0x15 to "const/high16",
            0x16 to "const-wide/16", 0x17 to "const-wide/32", 0x18 to "const-wide", 0x19 to "const-wide/high16",
            0x1a to "const-string", 0x1b to "const-string/jumbo", 0x1c to "const-class",
            0x1d to "monitor-enter", 0x1e to "monitor-exit", 0x1f to "check-cast",
            0x20 to "instance-of", 0x21 to "array-length", 0x22 to "new-instance",
            0x23 to "new-array", 0x24 to "filled-new-array", 0x25 to "filled-new-array/range",
            0x26 to "fill-array-data", 0x27 to "throw", 0x28 to "goto", 0x29 to "goto/16", 0x2a to "goto/32",
            0x2b to "packed-switch", 0x2c to "sparse-switch",
            0x2d to "cmpl-float", 0x2e to "cmpg-float", 0x2f to "cmpl-double", 0x30 to "cmpg-double", 0x31 to "cmp-long",
            0x32 to "if-eq", 0x33 to "if-ne", 0x34 to "if-lt", 0x35 to "if-ge", 0x36 to "if-gt", 0x37 to "if-le",
            0x38 to "if-eqz", 0x39 to "if-nez", 0x3a to "if-ltz", 0x3b to "if-gez", 0x3c to "if-gtz", 0x3d to "if-lez",
            0x44 to "aget", 0x45 to "aget-wide", 0x46 to "aget-object", 0x47 to "aget-boolean",
            0x48 to "aget-byte", 0x49 to "aget-char", 0x4a to "aget-short",
            0x4b to "aput", 0x4c to "aput-wide", 0x4d to "aput-object", 0x4e to "aput-boolean",
            0x4f to "aput-byte", 0x50 to "aput-char", 0x51 to "aput-short",
            0x52 to "iget", 0x53 to "iget-wide", 0x54 to "iget-object", 0x55 to "iget-boolean",
            0x56 to "iget-byte", 0x57 to "iget-char", 0x58 to "iget-short",
            0x59 to "iput", 0x5a to "iput-wide", 0x5b to "iput-object", 0x5c to "iput-boolean",
            0x5d to "iput-byte", 0x5e to "iput-char", 0x5f to "iput-short",
            0x60 to "sget", 0x61 to "sget-wide", 0x62 to "sget-object", 0x63 to "sget-boolean",
            0x64 to "sget-byte", 0x65 to "sget-char", 0x66 to "sget-short",
            0x67 to "sput", 0x68 to "sput-wide", 0x69 to "sput-object", 0x6a to "sput-boolean",
            0x6b to "sput-byte", 0x6c to "sput-char", 0x6d to "sput-short",
            0x6e to "invoke-virtual", 0x6f to "invoke-super", 0x70 to "invoke-direct",
            0x71 to "invoke-static", 0x72 to "invoke-interface",
            0x74 to "invoke-virtual/range", 0x75 to "invoke-super/range", 0x76 to "invoke-direct/range",
            0x77 to "invoke-static/range", 0x78 to "invoke-interface/range",
            0x7b to "neg-int", 0x7c to "not-int", 0x7d to "neg-long", 0x7e to "not-long",
            0x7f to "neg-float", 0x80 to "neg-double",
            0x81 to "int-to-long", 0x82 to "int-to-float", 0x83 to "int-to-double",
            0x84 to "long-to-int", 0x85 to "long-to-float", 0x86 to "long-to-double",
            0x87 to "float-to-int", 0x88 to "float-to-long", 0x89 to "float-to-double",
            0x8a to "double-to-int", 0x8b to "double-to-long", 0x8c to "double-to-float",
            0x8d to "int-to-byte", 0x8e to "int-to-char", 0x8f to "int-to-short",
            0x90 to "add-int", 0x91 to "sub-int", 0x92 to "mul-int", 0x93 to "div-int", 0x94 to "rem-int",
            0x95 to "and-int", 0x96 to "or-int", 0x97 to "xor-int", 0x98 to "shl-int", 0x99 to "shr-int", 0x9a to "ushr-int",
            0x9b to "add-long", 0x9c to "sub-long", 0x9d to "mul-long", 0x9e to "div-long", 0x9f to "rem-long",
            0xa0 to "and-long", 0xa1 to "or-long", 0xa2 to "xor-long", 0xa3 to "shl-long", 0xa4 to "shr-long", 0xa5 to "ushr-long",
            0xa6 to "add-float", 0xa7 to "sub-float", 0xa8 to "mul-float", 0xa9 to "div-float", 0xaa to "rem-float",
            0xab to "add-double", 0xac to "sub-double", 0xad to "mul-double", 0xae to "div-double", 0xaf to "rem-double",
            0xb0 to "add-int/2addr", 0xb1 to "sub-int/2addr", 0xb2 to "mul-int/2addr", 0xb3 to "div-int/2addr", 0xb4 to "rem-int/2addr",
            0xb5 to "and-int/2addr", 0xb6 to "or-int/2addr", 0xb7 to "xor-int/2addr", 0xb8 to "shl-int/2addr", 0xb9 to "shr-int/2addr", 0xba to "ushr-int/2addr",
            0xbb to "add-long/2addr", 0xbc to "sub-long/2addr", 0xbd to "mul-long/2addr", 0xbe to "div-long/2addr", 0xbf to "rem-long/2addr",
            0xc0 to "and-long/2addr", 0xc1 to "or-long/2addr", 0xc2 to "xor-long/2addr", 0xc3 to "shl-long/2addr", 0xc4 to "shr-long/2addr", 0xc5 to "ushr-long/2addr",
            0xc6 to "add-float/2addr", 0xc7 to "sub-float/2addr", 0xc8 to "mul-float/2addr", 0xc9 to "div-float/2addr", 0xca to "rem-float/2addr",
            0xcb to "add-double/2addr", 0xcc to "sub-double/2addr", 0xcd to "mul-double/2addr", 0xce to "div-double/2addr", 0xcf to "rem-double/2addr",
            0xd0 to "add-int/lit16", 0xd1 to "rsub-int", 0xd2 to "mul-int/lit16", 0xd3 to "div-int/lit16", 0xd4 to "rem-int/lit16",
            0xd5 to "and-int/lit16", 0xd6 to "or-int/lit16", 0xd7 to "xor-int/lit16",
            0xd8 to "add-int/lit8", 0xd9 to "rsub-int/lit8", 0xda to "mul-int/lit8", 0xdb to "div-int/lit8", 0xdc to "rem-int/lit8",
            0xdd to "and-int/lit8", 0xde to "or-int/lit8", 0xdf to "xor-int/lit8", 0xe0 to "shl-int/lit8", 0xe1 to "shr-int/lit8", 0xe2 to "ushr-int/lit8",
            0xfa to "invoke-polymorphic", 0xfb to "invoke-polymorphic/range",
            0xfc to "invoke-custom", 0xfd to "invoke-custom/range",
        )
        for ((k, v) in m) this[k] = v
    }
}
