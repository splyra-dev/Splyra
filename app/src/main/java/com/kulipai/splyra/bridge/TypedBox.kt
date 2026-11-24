package com.kulipai.splyra.bridge

import androidx.annotation.Keep

/**
 * 显式数字/字符类型包装器，用于在 Lua number 存在多种 Java 重载候选时消除歧义。
 * 例如：`Java.long(10001)`、`Java.float(2.5)`。
 */
@Keep
class TypedValue(
    @JvmField val kind: String,
    @JvmField val value: Any?,
)

/**
 * 随 Java 代理或引用被 ART 回收时自动通知 Zig 端释放 Lua 注册表引用。
 */
internal class CallbackToken(private val callbackId: Long) {
    protected fun finalize() {
        if (callbackId != 0L) {
            try {
                JavaBridge.nativeReleaseCallback(callbackId)
            } catch (_: Throwable) {
            }
        }
    }
}

/**
 * 封装从 Lua 传入的单个函数引用，供 TypeCodec 自动包装为单方法接口（SAM）Proxy。
 */
@Keep
class LuaFunctionRef(
    @JvmField val callbackId: Long,
) {
    private val token = CallbackToken(callbackId)

    fun invoke(methodName: String, args: Array<Any?>?): Any? {
        return JavaBridge.nativeInvokeProxy(callbackId, methodName, args)
    }
}
