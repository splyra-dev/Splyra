package com.kulipai.splyra.bridge

import androidx.annotation.Keep
import io.github.libxposed.api.XposedInterface
import java.lang.reflect.Constructor
import java.lang.reflect.Executable
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method

/**
 * 封装单次 Hook 拦截上下文；仅在 Hooker.intercept 执行期间有效。
 */
@Keep
class ChainContext(
    private val chain: XposedInterface.Chain,
) {
    @Volatile
    private var active = true

    internal fun invalidate() {
        active = false
    }

    private fun checkActive() {
        if (!active) {
            throw IllegalStateException("Xposed Chain expired outside hook intercept()")
        }
    }

    fun getExecutable(): Executable {
        checkActive()
        return chain.executable
    }

    fun getThisObject(): Any? {
        checkActive()
        return chain.thisObject
    }

    fun getArgs(): Array<Any?> {
        checkActive()
        return chain.args.toTypedArray()
    }

    fun getArg(index: Int): Any? {
        checkActive()
        return chain.getArg(index)
    }

    @Throws(Throwable::class)
    fun proceed(): Any? {
        checkActive()
        return chain.proceed()
    }

    @Throws(Throwable::class)
    fun proceedArgs(args: Array<Any?>): Any? {
        checkActive()
        val exec = chain.executable
        val coerced = TypeCodec.coerceArgs(exec.parameterTypes, exec.isVarArgs, args)
        return chain.proceed(coerced)
    }

    @Throws(Throwable::class)
    fun proceedWith(thisObj: Any, args: Array<Any?>?): Any? {
        checkActive()
        if (args == null) {
            return chain.proceedWith(thisObj)
        }
        val exec = chain.executable
        val coerced = TypeCodec.coerceArgs(exec.parameterTypes, exec.isVarArgs, args)
        return chain.proceedWith(thisObj, coerced)
    }
}

internal object JavaHooker {
    @Volatile
    var xposed: XposedInterface? = null

    private fun requireXposed(): XposedInterface {
        return xposed ?: throw IllegalStateException(
            "LibXposed API 102 runtime is not attached (hooks are only available in hooked target processes, not in the module settings page)"
        )
    }

    fun getRemotePreferences(name: String): android.content.SharedPreferences? {
        return xposed?.getRemotePreferences(name)
    }

    fun xposedInfo(): Array<Any?>? {
        val xp = xposed ?: return null
        return arrayOf(
            xp.apiVersion,
            xp.frameworkName,
            xp.frameworkVersion,
            xp.frameworkVersionCode,
            xp.frameworkProperties,
        )
    }

    fun installHook(
        exec: Executable,
        hookId: Long,
        priority: Int,
        exceptionModeName: String?,
        hookTagId: String?,
    ): Any {
        try {
            val xp = requireXposed()
            val builder = xp.hook(exec)
                .setPriority(priority)

            if (!exceptionModeName.isNullOrEmpty()) {
                val mode = when (exceptionModeName.uppercase()) {
                    "PROTECTIVE" -> XposedInterface.ExceptionMode.PROTECTIVE
                    "PASSTHROUGH" -> XposedInterface.ExceptionMode.PASSTHROUGH
                    else -> XposedInterface.ExceptionMode.DEFAULT
                }
                builder.setExceptionMode(mode)
            }
            if (!hookTagId.isNullOrEmpty()) {
                builder.setId(hookTagId)
            }

            val retType: Class<*> = when (exec) {
                is Method -> exec.returnType
                else -> Void.TYPE
            }

            return builder.intercept { chain ->
                val ctx = ChainContext(chain)
                try {
                    val res = JavaBridge.nativeInvokeHook(hookId, ctx)
                    TypeCodec.coerceHookReturn(res, retType)
                } finally {
                    ctx.invalidate()
                }
            }
        } catch (t: Throwable) {
            android.util.Log.e("Splyra", "[Java.hook] installHook failed for ${exec.declaringClass.name}.${exec.name}", t)
            throw t
        }
    }

    fun replaceHook(
        handle: XposedInterface.HookHandle,
        newHookId: Long,
    ): XposedInterface.HookHandle {
        val exec = handle.executable
        val retType: Class<*> = if (exec is Method) exec.returnType else Void.TYPE
        return handle.replaceHook { chain ->
            val ctx = ChainContext(chain)
            try {
                val res = JavaBridge.nativeInvokeHook(newHookId, ctx)
                TypeCodec.coerceHookReturn(res, retType)
            } finally {
                ctx.invalidate()
            }
        }
    }

    fun unhook(handle: Any) {
        (handle as XposedInterface.HookHandle).unhook()
    }

    fun replaceHookAny(handle: Any, newHookId: Long): Any {
        return replaceHook(handle as XposedInterface.HookHandle, newHookId)
    }

    fun deoptimize(exec: Executable): Boolean {
        return requireXposed().deoptimize(exec)
    }

    fun invokeOrigin(exec: Executable, target: Any?, rawArgs: Array<Any?>?): Any? {
        val xp = requireXposed()
        val args = rawArgs ?: emptyArray()
        val coerced = TypeCodec.coerceArgs(exec.parameterTypes, exec.isVarArgs, args)
        return try {
            when (exec) {
                is Method -> {
                    xp.getInvoker(exec)
                        .setType(XposedInterface.Invoker.Type.ORIGIN)
                        .invoke(target, *coerced)
                }
                is Constructor<*> -> {
                    if (target != null) {
                        xp.getInvoker(exec)
                            .setType(XposedInterface.Invoker.Type.ORIGIN)
                            .invoke(target, *coerced)
                    } else {
                        xp.getInvoker(exec)
                            .setType(XposedInterface.Invoker.Type.ORIGIN)
                            .newInstance(*coerced)
                    }
                }
                else -> throw IllegalArgumentException("Unsupported executable: $exec")
            }
        } catch (e: InvocationTargetException) {
            throw (e.targetException ?: e)
        }
    }
}
