-- Java 模块生命周期与 API 102 Hook 综合示例脚本
-- Native 逻辑写在 onNativeInit()；Java 逻辑直接按时机写在 onPackageLoaded / onPackageReady / onApplicationCreate 中，无需包裹 Java.perform()
local Native = require("Native")
local Java = require("Java")
local Log = require("Log")

-- 1. 进程最早阶段（onModuleLoaded）：适合 Native.onLoad / Native.hook / Il2Cpp.perform
function onNativeInit()
    Log.i("[NativeInit] libc base =", Native.base("libc.so"))
end

-- 2. APK 默认 ClassLoader 刚加载（AppComponentFactory 运行前）
function onPackageLoaded(param)
    Log.i("[PackageLoaded] pkg=", param.packageName, "first=", param.isFirstPackage)
end

-- 3. 目标应用最终 ClassLoader 就绪（最常用 Java Hook 入口，仅主包触发一次，直接 Java.use 即可）
function onPackageReady(param)
    Log.i("[PackageReady] pkg=", param.packageName, "api=", (Java.xposedInfo() or {}).apiVersion)

    local Build = Java.use("android.os.Build")
    Log.i("Device:", Build.MANUFACTURER, Build.MODEL, "SDK=", Build.VERSION.SDK_INT)

    local ArrayList = Java.use("java.util.ArrayList")
    local list = ArrayList()
    list.add("splyra")
    list.add("api102")
    Log.i("list size=", #list, "first=", list[0])

    -- Hook Activity.onResume 打印顶层界面
    local Activity = Java.use("android.app.Activity")
    Activity.onResume:hook(function(chain)
        Log.i("Activity resumed:", chain.this.getClass().getName())
        return chain:proceed()
    end)
end

-- 4. Application.onCreate 完成后（可安全获取 Application Context）
function onApplicationCreate(app)
    Log.i("[ApplicationCreate] app=", tostring(app), "pkg=", app.getPackageName())
end
