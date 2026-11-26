---@meta
---@diagnostic disable: unused-local

-- Splyra `Log` 模块类型存根（EmmyLua 注解）
-- 供 `local Log = require("Log")` 获得补全与类型提示
-- 对应 doc/api.md 第 5 章

--- 日志模块。所有输出同时进入 Logcat (tag 固定为 Splyra) 与会话 .log 文件
---@class SplyraLog
local Log = {}
---@param ... any
function Log.v(...) end
---@param ... any
function Log.d(...) end
---@param ... any
function Log.i(...) end
---@param ... any
function Log.w(...) end
---@param ... any
function Log.e(...) end

--- 设置 Logcat tag（长度 1..63）。注意：只影响正文前缀，logcat -s 仍要用 Splyra
---@param tag string
function Log.setTag(tag) end
---@return string
function Log.getTag() end

--- 当前正在写入的会话日志文件路径（未启用时 nil）
---@return string|nil
function Log.getFile() end
--- 切换日志文件路径，或传 false/nil 关闭本地文件写入
---@param path_or_false string|false|nil
function Log.setFile(path_or_false) end

--- 打印任意值（调用全局 dump）并以 Debug 级别输出
---@param val any
---@param opts_or_depth? integer|table
function Log.dump(val, opts_or_depth) end

--- 经典 16 字节/行 Hex + ASCII 转储（支持内存指针或 Lua 字节串）
---@param ptr_or_bytes any
---@param len? integer 默认 64
function Log.hex(ptr_or_bytes, len) end
---@param ptr_or_bytes any
---@param len? integer
function Log.hexdump(ptr_or_bytes, len) end

--- 仅返回 hexdump 字符串，不打印；读取失败返回 nil
---@param ptr_or_bytes any
---@param len? integer
---@return string|nil
function Log.hexString(ptr_or_bytes, len) end

return Log
