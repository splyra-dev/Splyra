-- M2 热缓存验证：命中缓存时零扫描、零 libdexkit.so 加载
-- 用法（两阶段，必须在不同进程中执行）：
--   1) 冷启动写缓存：  ./splyra eval -p <pkg> -f lua/test_m3_and_suggestions.lua   （或任意含 m2_verify_cache 的构建）
--   2) 重启 App 后验证：./splyra eval -p <pkg> -f lua/test_m2_warm_cache.lua
--
-- 注意：Dex.cached 默认会把 builder 的 string.dump(fn) SHA-256 纳入缓存指纹，
-- 因此换成「另一个脚本里的匿名函数」必然不命中（这是自动失效特性在正常工作）。
-- 本用例用 opts.version + autoInvalidate=false 让指纹只依赖显式版本号，便于跨进程验证。

local Dex = require("Dex")
local Native = require("Native")

local PKG = require("Sys").packageName()
local KEY = "m2_verify_cache"
-- 写入阶段：注入 SPLYRA_FORCE_WRITE=true 后再跑本脚本即可强制重建缓存
local WRITE = rawget(_G, "SPLYRA_FORCE_WRITE") == true
-- 若缓存尚不存在则自动写入一次（首次运行），之后运行即为纯热命中验证
if not WRITE then
    -- 缓存文件不存在则本次为写入阶段（cacheInfo().files 每项含 key/valid）
    local info = Dex.cacheInfo()
    local has = false
    for _, f in ipairs((type(info) == "table" and info.files) or {}) do
        if f.key == KEY and f.valid then has = true break end
    end
    WRITE = not has
end
local OPTS = { version = "m2-warm-v1", autoInvalidate = false }
if WRITE then OPTS.force = true end

local function hasDexKitMapped()
    return Native.module("libdexkit.so") ~= nil
end

if not rawget(_G, "SPLYRA_FORCE_WRITE") then
    assert(Dex.isLoaded() == false, "DexKit must NOT be loaded before cache check")
    assert(not hasDexKitMapped(), "libdexkit.so must NOT be mapped before cache check")
end

-- 与写入阶段完全一致的 builder：命中时它不应被执行
local function build(d)
    return {
        tag = "ok",
        cls = d:findClass({ packages = { PKG }, name = "ends:MainActivity" }),
        method = d:findMethod({ packages = { PKG }, name = "onCreate" }),
        field = d:findField({ packages = { PKG }, name = "t1" }),
    }
end

local res = Dex.cached(KEY, OPTS, build)

assert(res ~= nil, "Cached payload missing (先跑一次冷启动写缓存)")
assert(res.tag == "ok", "Cached payload tag mismatch")
assert(res.cls and res.cls.name, "Cached DexClass missing")
assert(res.method and res.method.descriptor, "Cached DexMethod missing")
assert(res.field and res.field.descriptor, "Cached DexField missing")

-- 关键断言：仅「纯热命中」路径要求零 .so；写入阶段会正常加载 DexKit
assert(WRITE or Dex.isLoaded() == false, "DexKit was unexpectedly loaded on warm cache hit!")
assert(WRITE or not hasDexKitMapped(), "libdexkit.so was unexpectedly mapped on warm cache hit!")

local jCls = res.cls:toJava()
assert(jCls.name == res.cls.name, "Offline toJava Class mismatch")

-- 离线 hook 仍不应加载 .so
local ArrayList = require("Java").use("java.util.ArrayList")
local arr = ArrayList()
arr.add("x")
local h = Dex.method("Ljava/util/ArrayList;->isEmpty()Z"):replaceReturn(true)
assert(arr.isEmpty() == true)
h:unhook()
assert(arr.isEmpty() == false)

assert(WRITE or (Dex.isLoaded() == false and not hasDexKitMapped()),
    "libdexkit.so must STILL not be loaded after offline toJava/hook!")

return string.format(
    WRITE and "[COLD WRITE DONE] 缓存已写入，重启 App 后再跑本脚本验证热命中" or "[WARM CACHE PASS] zero-DexKit hit verified!\n  cls=%s\n  method=%s\n  Dex.isLoaded()=%s mapped=%s",
    jCls.name, res.method:signature(), tostring(Dex.isLoaded()), tostring(hasDexKitMapped())
)
