package com.kulipai.splyra.bridge

import android.util.Log
import java.lang.reflect.Array as JArray
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import java.lang.reflect.Proxy

internal object TypeCodec {
    private const val TAG = "SplyraJava"

    private val SHORT_TYPE_MAP = mapOf(
        "void" to Void.TYPE,
        "boolean" to java.lang.Boolean.TYPE,
        "bool" to java.lang.Boolean.TYPE,
        "byte" to java.lang.Byte.TYPE,
        "short" to java.lang.Short.TYPE,
        "char" to Character.TYPE,
        "int" to Integer.TYPE,
        "long" to java.lang.Long.TYPE,
        "float" to java.lang.Float.TYPE,
        "double" to java.lang.Double.TYPE,
        "String" to String::class.java,
        "string" to String::class.java,
        "Object" to Any::class.java,
        "CharSequence" to CharSequence::class.java,
        "Class" to Class::class.java,
        "Throwable" to Throwable::class.java,
        "Exception" to Exception::class.java,
        "Runnable" to Runnable::class.java,
        "List" to MutableList::class.java,
        "ArrayList" to java.util.ArrayList::class.java,
        "Map" to MutableMap::class.java,
        "HashMap" to java.util.HashMap::class.java,
        "Set" to MutableSet::class.java,
        "Integer" to java.lang.Integer::class.java,
        "Long" to java.lang.Long::class.java,
        "Float" to java.lang.Float::class.java,
        "Double" to java.lang.Double::class.java,
        "Boolean" to java.lang.Boolean::class.java,
        "Byte" to java.lang.Byte::class.java,
        "Short" to java.lang.Short::class.java,
        "Character" to Character::class.java,
        "Context" to "android.content.Context",
        "Activity" to "android.app.Activity",
        "Application" to "android.app.Application",
        "Intent" to "android.content.Intent",
        "Bundle" to "android.os.Bundle",
        "Handler" to "android.os.Handler",
        "Looper" to "android.os.Looper",
        "View" to "android.view.View",
        "ViewGroup" to "android.view.ViewGroup",
        "TextView" to "android.widget.TextView",
        "Button" to "android.widget.Button",
        "EditText" to "android.widget.EditText",
        "Toast" to "android.widget.Toast",
        "AttributeSet" to "android.util.AttributeSet",
    )

    internal fun canonicalTypeName(spec: String): String {
        var s = spec.trim()
        if (s.isEmpty()) return s
        var dims = 0
        while (s.endsWith("[]")) {
            dims++
            s = s.substring(0, s.length - 2).trim()
        }
        val mapped = SHORT_TYPE_MAP[s]
        val base = when (mapped) {
            is Class<*> -> mapped.name
            is String -> mapped
            else -> s
        }
        return if (dims > 0) base + "[]".repeat(dims) else base
    }

    fun resolveClass(name: String, loader: ClassLoader?): Class<*> {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) throw ClassNotFoundException("empty class name")

        if (trimmed.endsWith("[]")) {
            val comp = resolveClass(trimmed.substring(0, trimmed.length - 2), loader)
            return JArray.newInstance(comp, 0).javaClass
        }

        val mapped = SHORT_TYPE_MAP[trimmed]
        if (mapped is Class<*>) return mapped
        val fqcn = if (mapped is String) mapped else trimmed

        val targetLoader = loader ?: JavaBridge.getAppClassLoader()
        try {
            return Class.forName(fqcn, false, targetLoader)
        } catch (e: ClassNotFoundException) {
            if (!fqcn.contains('.')) {
                try {
                    return Class.forName("java.lang.$fqcn", false, targetLoader)
                } catch (_: ClassNotFoundException) {
                }
            }
            if (targetLoader !== JavaBridge::class.java.classLoader) {
                try {
                    return Class.forName(fqcn, false, JavaBridge::class.java.classLoader)
                } catch (_: ClassNotFoundException) {
                }
            }
            throw e
        }
    }

    fun tryResolveClass(name: String, loader: ClassLoader?): Class<*>? {
        return try {
            resolveClass(name, loader)
        } catch (_: Throwable) {
            null
        }
    }

    fun isSamInterface(iface: Class<*>): Boolean {
        if (!iface.isInterface) return false
        return getAbstractMethods(iface).size == 1
    }

    private fun getAbstractMethods(iface: Class<*>): List<Method> {
        val out = ArrayList<Method>()
        for (m in iface.methods) {
            if (!Modifier.isAbstract(m.modifiers)) continue
            if (isObjectMethod(m)) continue
            out.add(m)
        }
        return out
    }

    private fun isObjectMethod(m: Method): Boolean {
        return when (m.name) {
            "toString" -> m.parameterCount == 0
            "hashCode" -> m.parameterCount == 0
            "equals" -> m.parameterCount == 1 && m.parameterTypes[0] == Any::class.java
            else -> false
        }
    }

    /**
     * 计算实参列表与目标 Java 形参签名的匹配度，不兼容返回 -1。
     * 分数越高优先级越高，使 int/long/float/double 与接口代理匹配精确自然。
     */
    fun matchScore(paramTypes: Array<Class<*>>, isVarArgs: Boolean, args: Array<Any?>): Int {
        if (!isVarArgs) {
            if (args.size > paramTypes.size) return -1
            var total = 0
            for (i in args.indices) {
                val s = singleMatchScore(paramTypes[i], args[i])
                if (s < 0) return -1
                total += s
            }
            if (args.size == paramTypes.size) {
                return 1_000_000 + total
            }
            var missing = 0
            for (i in args.size until paramTypes.size) {
                if (paramTypes[i].isPrimitive) return -1
                missing++
            }
            return (total - missing * 50).coerceAtLeast(0)
        }

        val fixedCount = paramTypes.size - 1
        if (args.size < fixedCount) return -1
        var total = 0
        for (i in 0 until fixedCount) {
            val s = singleMatchScore(paramTypes[i], args[i])
            if (s < 0) return -1
            total += s
        }

        // 最后一个可变参数既可以直接传匹配数组，也可以传 0..N 个离散元素
        if (args.size == paramTypes.size && args[fixedCount] != null && paramTypes[fixedCount].isInstance(args[fixedCount])) {
            return 500_000 + total + 50
        }
        val varComp = paramTypes[fixedCount].componentType ?: return -1
        for (i in fixedCount until args.size) {
            val s = singleMatchScore(varComp, args[i])
            if (s < 0) return -1
            total += s
        }
        return 500_000 + total - 1 // 略低于非 varargs 精确签名
    }

    private fun singleMatchScore(target: Class<*>, arg: Any?): Int {
        if (arg == null) {
            return if (target.isPrimitive) -1 else 10
        }

        if (arg is TypedValue) {
            return when (arg.kind) {
                "boolean" -> if (target == java.lang.Boolean.TYPE || target == java.lang.Boolean::class.java) 100 else -1
                "byte" -> when (target) {
                    java.lang.Byte.TYPE, java.lang.Byte::class.java -> 100
                    java.lang.Short.TYPE, Integer.TYPE, java.lang.Long.TYPE, java.lang.Float.TYPE, java.lang.Double.TYPE -> 40
                    Any::class.java, Number::class.java -> 10
                    else -> -1
                }
                "short" -> when (target) {
                    java.lang.Short.TYPE, java.lang.Short::class.java -> 100
                    Integer.TYPE, java.lang.Long.TYPE, java.lang.Float.TYPE, java.lang.Double.TYPE -> 40
                    Any::class.java, Number::class.java -> 10
                    else -> -1
                }
                "char" -> when (target) {
                    Character.TYPE, Character::class.java -> 100
                    Integer.TYPE, java.lang.Long.TYPE -> 30
                    Any::class.java -> 10
                    else -> -1
                }
                "int" -> when (target) {
                    Integer.TYPE, Integer::class.java -> 100
                    java.lang.Long.TYPE, java.lang.Long::class.java, java.lang.Float.TYPE, java.lang.Double.TYPE -> 40
                    Any::class.java, Number::class.java -> 10
                    else -> -1
                }
                "long" -> when (target) {
                    java.lang.Long.TYPE, java.lang.Long::class.java -> 100
                    java.lang.Float.TYPE, java.lang.Double.TYPE -> 40
                    Any::class.java, Number::class.java -> 10
                    else -> -1
                }
                "float" -> when (target) {
                    java.lang.Float.TYPE, java.lang.Float::class.java -> 100
                    java.lang.Double.TYPE, java.lang.Double::class.java -> 50
                    Any::class.java, Number::class.java -> 10
                    else -> -1
                }
                "double" -> when (target) {
                    java.lang.Double.TYPE, java.lang.Double::class.java -> 100
                    java.lang.Float.TYPE, java.lang.Float::class.java -> 40
                    Any::class.java, Number::class.java -> 10
                    else -> -1
                }
                else -> -1
            }
        }

        if (arg is Boolean) {
            if (target == java.lang.Boolean.TYPE || target == java.lang.Boolean::class.java) return 100
            if (target == Any::class.java) return 10
            return -1
        }

        if (arg is Long) {
            return when (target) {
                Integer.TYPE, Integer::class.java -> 85 // Lua 默认整数优先适配最常见的 Java int
                java.lang.Long.TYPE, java.lang.Long::class.java -> 80
                java.lang.Double.TYPE, java.lang.Double::class.java -> 65
                java.lang.Float.TYPE, java.lang.Float::class.java -> 60
                java.lang.Short.TYPE, java.lang.Short::class.java -> 50
                java.lang.Byte.TYPE, java.lang.Byte::class.java -> 45
                Character.TYPE, Character::class.java -> 40
                Number::class.java -> 20
                Any::class.java -> 10
                else -> -1
            }
        }

        if (arg is Double) {
            return when (target) {
                java.lang.Double.TYPE, java.lang.Double::class.java -> 90
                java.lang.Float.TYPE, java.lang.Float::class.java -> 85
                java.lang.Long.TYPE, java.lang.Long::class.java -> 50
                Integer.TYPE, Integer::class.java -> 45
                Number::class.java -> 20
                Any::class.java -> 10
                else -> -1
            }
        }

        if (arg is String) {
            if (target == String::class.java) return 100
            if (target == CharSequence::class.java) return 80
            if (target == Character.TYPE || target == Character::class.java) {
                return if (arg.length == 1) 60 else -1
            }
            if (target == Any::class.java) return 10
            if (target.isAssignableFrom(String::class.java)) return 50
            return -1
        }

        if (arg is LuaFunctionRef) {
            if (target == LuaFunctionRef::class.java) return 100
            if (target == Any::class.java) return 10
            return if (isSamInterface(target)) 90 else -1
        }

        if (arg is Map<*, *>) {
            if (target.isInterface && !Map::class.java.isAssignableFrom(target)) {
                val allFns = arg.isNotEmpty() && arg.keys.all { it is String } && arg.values.all { it is LuaFunctionRef }
                return if (allFns) 85 else -1
            }
            if (target.isAssignableFrom(arg.javaClass)) return 70
            return -1
        }

        if (arg is List<*>) {
            if (target.isArray) return 75
            if (target.isAssignableFrom(arg.javaClass) || Collection::class.java.isAssignableFrom(target)) return 85
            if (target == Any::class.java) return 10
            return -1
        }

        if (target == arg.javaClass) return 100
        if (target.isPrimitive) {
            val boxed = primitiveToBoxed(target)
            if (boxed == arg.javaClass) return 95
            if (arg is Number && Number::class.java.isAssignableFrom(boxed)) return 50
            return -1
        }
        if (target.isAssignableFrom(arg.javaClass)) return 80
        return -1
    }

    private fun primitiveToBoxed(prim: Class<*>): Class<*> {
        return when (prim) {
            java.lang.Boolean.TYPE -> java.lang.Boolean::class.java
            java.lang.Byte.TYPE -> java.lang.Byte::class.java
            java.lang.Short.TYPE -> java.lang.Short::class.java
            Character.TYPE -> Character::class.java
            Integer.TYPE -> Integer::class.java
            java.lang.Long.TYPE -> java.lang.Long::class.java
            java.lang.Float.TYPE -> java.lang.Float::class.java
            java.lang.Double.TYPE -> java.lang.Double::class.java
            Void.TYPE -> Void::class.java
            else -> prim
        }
    }

    fun coerceArgs(paramTypes: Array<Class<*>>, isVarArgs: Boolean, rawArgs: Array<Any?>): Array<Any?> {
        if (!isVarArgs) {
            if (rawArgs.size > paramTypes.size) {
                throw IllegalArgumentException("Too many arguments: expected ${paramTypes.size}, got ${rawArgs.size}")
            }
            val out = arrayOfNulls<Any?>(paramTypes.size)
            for (i in paramTypes.indices) {
                if (i < rawArgs.size) {
                    out[i] = coerceValue(rawArgs[i], paramTypes[i])
                } else if (!paramTypes[i].isPrimitive) {
                    out[i] = null
                } else {
                    throw IllegalArgumentException(
                        "Missing required primitive argument #$i (${paramTypes[i].simpleName}); expected ${paramTypes.size}, got ${rawArgs.size}"
                    )
                }
            }
            return out
        }

        val fixedCount = paramTypes.size - 1
        val out = arrayOfNulls<Any?>(paramTypes.size)
        for (i in 0 until fixedCount) {
            if (i < rawArgs.size) {
                out[i] = coerceValue(rawArgs[i], paramTypes[i])
            } else if (!paramTypes[i].isPrimitive) {
                out[i] = null
            } else {
                throw IllegalArgumentException(
                    "Missing required primitive argument #$i (${paramTypes[i].simpleName}); expected at least $fixedCount, got ${rawArgs.size}"
                )
            }
        }

        if (rawArgs.size == paramTypes.size && rawArgs[fixedCount] != null && paramTypes[fixedCount].isInstance(rawArgs[fixedCount])) {
            out[fixedCount] = rawArgs[fixedCount]
            return out
        }

        val comp = paramTypes[fixedCount].componentType ?: Any::class.java
        val varLen = (rawArgs.size - fixedCount).coerceAtLeast(0)
        val varArr = JArray.newInstance(comp, varLen)
        for (i in 0 until varLen) {
            JArray.set(varArr, i, coerceValue(rawArgs[fixedCount + i], comp))
        }
        out[fixedCount] = varArr
        return out
    }

    fun coerceValue(arg: Any?, target: Class<*>): Any? {
        if (target == Void.TYPE || target == Void::class.java) return null
        if (arg == null) return null

        val raw = if (arg is TypedValue) arg.value else arg

        if (target == java.lang.Boolean.TYPE || target == java.lang.Boolean::class.java) {
            return when (raw) {
                is Boolean -> raw
                is Number -> raw.toInt() != 0
                else -> raw.toString().toBoolean()
            }
        }
        if (target == java.lang.Byte.TYPE || target == java.lang.Byte::class.java) {
            return (raw as Number).toByte()
        }
        if (target == java.lang.Short.TYPE || target == java.lang.Short::class.java) {
            return (raw as Number).toShort()
        }
        if (target == Character.TYPE || target == Character::class.java) {
            return when (raw) {
                is Character -> raw.charValue()
                is Number -> raw.toInt().toChar()
                is String -> if (raw.isNotEmpty()) raw[0] else '\u0000'
                else -> raw.toString().firstOrNull() ?: '\u0000'
            }
        }
        if (target == Integer.TYPE || target == Integer::class.java) {
            return (raw as Number).toInt()
        }
        if (target == java.lang.Long.TYPE || target == java.lang.Long::class.java) {
            return (raw as Number).toLong()
        }
        if (target == java.lang.Float.TYPE || target == java.lang.Float::class.java) {
            return (raw as Number).toFloat()
        }
        if (target == java.lang.Double.TYPE || target == java.lang.Double::class.java) {
            return (raw as Number).toDouble()
        }

        if (raw is LuaFunctionRef && target.isInterface) {
            val sam = getAbstractMethods(target).firstOrNull()
                ?: throw IllegalArgumentException("${target.name} is not a single-abstract-method interface")
            return createProxyInstance(arrayOf(target), null, mapOf(sam.name to raw), raw)
        }

        if (raw is Map<*, *> && target.isInterface && !Map::class.java.isAssignableFrom(target)) {
            val fnMap = HashMap<String, LuaFunctionRef>()
            for ((k, v) in raw) {
                if (k is String && v is LuaFunctionRef) {
                    fnMap[k] = v
                }
            }
            return createProxyInstance(arrayOf(target), null, fnMap, null)
        }

        if (target.isArray && raw is List<*>) {
            val comp = target.componentType ?: Any::class.java
            val arr = JArray.newInstance(comp, raw.size)
            for (i in raw.indices) {
                JArray.set(arr, i, coerceValue(raw[i], comp))
            }
            return arr
        }

        return raw
    }

    fun createProxyInstance(
        interfaces: Array<Class<*>>,
        preferredLoader: ClassLoader?,
        methodHandlers: Map<String, LuaFunctionRef>,
        samFallback: LuaFunctionRef?,
    ): Any {
        val loader = preferredLoader ?: interfaces.firstOrNull()?.classLoader ?: JavaBridge.getAppClassLoader()
        val label = interfaces.joinToString(",") { it.simpleName }
        return Proxy.newProxyInstance(loader, interfaces) { proxy, method, args ->
            when (method.name) {
                "toString" -> if (method.parameterCount == 0 && !methodHandlers.containsKey("toString")) {
                    return@newProxyInstance "SplyraProxy<$label>@${Integer.toHexString(System.identityHashCode(proxy))}"
                }
                "hashCode" -> if (method.parameterCount == 0 && !methodHandlers.containsKey("hashCode")) {
                    return@newProxyInstance System.identityHashCode(proxy)
                }
                "equals" -> if (method.parameterCount == 1 && !methodHandlers.containsKey("equals")) {
                    return@newProxyInstance proxy === args?.getOrNull(0)
                }
            }
            val fn = methodHandlers[method.name] ?: samFallback
            if (fn == null) {
                Log.w(TAG, "Proxy method '${method.name}' has no Lua handler on $label")
                return@newProxyInstance defaultZeroFor(method.returnType)
            }
            val res = fn.invoke(method.name, args)
            coerceValue(res, method.returnType)
        }
    }

    fun coerceHookReturn(arg: Any?, target: Class<*>): Any? {
        if (target == Void.TYPE || target == Void::class.java) return null
        if (arg == null) {
            return if (target.isPrimitive) defaultZeroFor(target) else null
        }
        return coerceValue(arg, target)
    }

    fun defaultZeroFor(returnType: Class<*>): Any? {
        return when (returnType) {
            Void.TYPE, Void::class.java -> null
            java.lang.Boolean.TYPE -> false
            java.lang.Byte.TYPE -> 0.toByte()
            java.lang.Short.TYPE -> 0.toShort()
            Character.TYPE -> '\u0000'
            Integer.TYPE -> 0
            java.lang.Long.TYPE -> 0L
            java.lang.Float.TYPE -> 0.0f
            java.lang.Double.TYPE -> 0.0
            else -> null
        }
    }
}
