---@meta
---@diagnostic disable: unused-local

-- Splyra `Protobuf` 模块类型存根（EmmyLua 注解）
-- 供 `local Protobuf = require("Protobuf")` 获得补全与类型提示
-- 对应 doc/api.md 第 11.9 节

--- 无 Schema Protobuf Wire Format 递归解码与打印模块
---@class SplyraProtobuf
local Protobuf = {}

---@class ProtobufDecodeOpts
---@field recursive? boolean 是否对 length-delimited 字节段递归识别嵌套 Protobuf，默认 true
---@field maxDepth? integer 最大递归深度，默认 8
---@field asMap? boolean true 返回按字段号索引的表；false（默认）返回顺序字段数组

---@class ProtobufFieldEntry
---@field field integer 字段号 (1..536870911)
---@field wire integer Wire Type (0=varint, 1=fixed64, 2=bytes, 5=fixed32)
---@field wireName string "varint"|"fixed64"|"bytes"|"fixed32"
---@field value? number varint/fixed32/fixed64 数值
---@field sint? number ZigZag 有符号解码结果（wire=0）
---@field u64? string 当 varint > 2^53 时附带完整十进制字符串
---@field i32? integer 有符号 32 位值（wire=5）
---@field f32? number IEEE-754 单精度浮点（wire=5）
---@field f64? number IEEE-754 双精度浮点（wire=1）
---@field len? integer bytes 字节长度（wire=2）
---@field raw? string 原始二进制字节串
---@field hex? string 十六进制字符串
---@field utf8? string 若为合法可读 UTF-8 文本则附带原文
---@field message? table 若被递归识别为嵌套 Protobuf 则附带解码结果

--- 无 Schema 递归解析 Protobuf Wire 二进制；非法输入返回 (nil, err)
---@param bytes string|any 支持 Lua 字节串、Java byte[] 或 ByteBuffer
---@param opts? ProtobufDecodeOpts
---@return ProtobufFieldEntry[]|table<integer, any>|nil decoded, string|nil err
function Protobuf.decodeRaw(bytes, opts) end

--- 将原始 Protobuf 字节串、Java byte[]/ByteBuffer 或 decodeRaw 结果格式化为 protoc --decode_raw 风格缩进文本
---@param bytesOrDecoded string|table|any
---@param opts? ProtobufDecodeOpts
---@return string|nil text, string|nil err
function Protobuf.format(bytesOrDecoded, opts) end

--- Protobuf.format 的别名
---@param bytesOrDecoded string|table|any
---@param opts? ProtobufDecodeOpts
---@return string|nil text, string|nil err
function Protobuf.dump(bytesOrDecoded, opts) end

--- 启发式快速判断二进制载荷是否为合法 Protobuf（纯文本直接返回 false）
---@param bytes string|any 支持 Lua 字节串、Java byte[] 或 ByteBuffer
---@return boolean
function Protobuf.isProtobuf(bytes) end

return Protobuf
