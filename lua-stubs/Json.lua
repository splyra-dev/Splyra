---@meta
---@diagnostic disable: unused-local

-- Splyra `Json` 模块类型存根（EmmyLua 注解）
-- 供 `local Json = require("Json")` 获得补全与类型提示
-- 对应 doc/api.md 第 11.1 节

--- JSON 模块（纯 Zig 实现，零外部依赖）
---@class SplyraJson
local Json = {}
--- 序列化为 JSON 字符串
---@param val any
---@param opts? {pretty?: boolean, indent?: integer}
---@return string
function Json.encode(val, opts) end

--- 反序列化。默认把 null 转为 nil（数组中 null 会被丢弃）
---@param str string
---@param opts? {keepNull?: boolean}
---@return any
function Json.decode(str, opts) end

--- 安全反序列化，解析失败不抛错
---@param str string
---@param opts? {keepNull?: boolean}
---@return any|nil, string|nil
function Json.tryDecode(str, opts) end

--- null 哨兵，用于区分「字段不存在」与「显式 null」
---@type any
Json.null = nil

--- 构造一定被编码为 [] 的 table（Lua 空表默认编码为 {}）
---@param tbl? table
---@return table
function Json.array(tbl) end

return Json
