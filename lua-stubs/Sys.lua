---@meta
---@diagnostic disable: unused-local

-- Splyra `Sys` 模块类型存根（EmmyLua 注解）
-- 供 `local Sys = require("Sys")` 获得补全与类型提示
-- 对应 doc/api.md 第 6 章

--- 系统信息模块
---@class SplyraSys
local Sys = {}
---@return string "android" | "linux"
function Sys.os() end
---@return string "arm64" | "arm" | "x64" | "ia32"
function Sys.arch() end
---@return string "arm64-v8a" | "armeabi-v7a" | "x86_64" | "x86"
function Sys.abi() end
---@return integer
function Sys.pointerSize() end
---@return integer
function Sys.pageSize() end
---@return integer
function Sys.pid() end
---@return integer
function Sys.tid() end
---@return integer
function Sys.uid() end
---@return string
function Sys.processName() end
---@return string 主包名（去掉 :subproc 后缀）
function Sys.packageName() end
---@return integer
function Sys.sdkInt() end

--- 读取系统属性
---@param key string
---@param default? string
---@return string
function Sys.prop(key, default) end
---@param name string
---@return string|nil
function Sys.getenv(name) end
---@return integer 单调时钟毫秒数
function Sys.timeMs() end

---@return number 单调时钟微秒数
function Sys.timeUs() end

--- 当前线程休眠（休眠期间会自动释放全局 Lua 锁；注意切勿在 Android 主线程阻塞休眠）
---@param ms integer
function Sys.sleep(ms) end

--- 后台线程延时后加锁执行 fn
---@param fn fun()
---@param delay_ms? integer
---@return boolean
function Sys.async(fn, delay_ms) end
--- Sys.async 的别名
---@param fn fun()
---@param delay_ms? integer
---@return boolean
function Sys.setTimeout(fn, delay_ms) end

--- 投递到 Android 主线程执行
---@param fn fun()
---@return boolean ok, string? err
function Sys.onMain(fn) end

--- 当前线程 FP 链回溯
---@param max? integer 默认 16
---@return ResolvedAddr[]
function Sys.backtrace(max) end

--- 最近一次启动脚本 / onNativeInit 的报错信息
---@return string|nil
function Sys.lastError() end

return Sys
