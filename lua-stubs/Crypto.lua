---@meta
---@diagnostic disable: unused-local

-- Splyra `Crypto` 模块类型存根（EmmyLua 注解）
-- 供 `local Crypto = require("Crypto")` 获得补全与类型提示
-- 对应 doc/api.md 第 11.2 节

--- 哈希 / 编码 / 随机数 / 对称加解密模块
---@class SplyraCrypto
local Crypto = {}
--- 摘要函数。raw = true 返回原始字节串，默认返回小写 hex
---@param s string
---@param raw? boolean
---@return string
function Crypto.md5(s, raw) end
---@param s string
---@param raw? boolean
---@return string
function Crypto.sha1(s, raw) end
---@param s string
---@param raw? boolean
---@return string
function Crypto.sha256(s, raw) end
---@param s string
---@param raw? boolean
---@return string
function Crypto.sha512(s, raw) end

---@param key string
---@param msg string
---@param raw? boolean
---@return string
function Crypto.hmacMd5(key, msg, raw) end
---@param key string
---@param msg string
---@param raw? boolean
---@return string
function Crypto.hmacSha1(key, msg, raw) end
---@param key string
---@param msg string
---@param raw? boolean
---@return string
function Crypto.hmacSha256(key, msg, raw) end

---@param s string
---@return integer
function Crypto.crc32(s) end

---@param s string
---@return string
function Crypto.hexEncode(s) end
---@param s string
---@return string
function Crypto.hexDecode(s) end

---@param s string
---@param urlSafe? boolean
---@return string
function Crypto.base64Encode(s, urlSafe) end
--- 兼容无 padding 输入
---@param s string
---@param urlSafe? boolean
---@return string
function Crypto.base64Decode(s, urlSafe) end

--- getrandom 系统调用
---@param len integer
---@return string
function Crypto.randomBytes(len) end

--- AES 加密。key 长度决定算法：16 字节 = AES-128，32 字节 = AES-256
---@param key string
---@param plain string
---@param opts? CryptoAesOpts
---@return string cipher, string? tag GCM 模式返回两个值（tag 为 16 字节）
function Crypto.aesEncrypt(key, plain, opts) end

--- AES 解密。GCM 需传 opts.tag；认证失败返回 (nil, err) 而不抛错
---@param key string
---@param cipher string
---@param opts? CryptoAesOpts
---@return string|nil plain, string|nil err
function Crypto.aesDecrypt(key, cipher, opts) end

--- Gzip 压缩（RFC 1952），level 可选 1..9（默认 6）
---@param data string
---@param level? integer
---@return string|nil compressed, string|nil err
function Crypto.gzip(data, level) end

--- Gzip 解压（RFC 1952）
---@param data string
---@return string|nil plain, string|nil err
function Crypto.gunzip(data) end

--- Deflate / Zlib 压缩；opts 可传布尔值 raw 或 { raw?: boolean, level?: integer }，默认 zlib
---@param data string
---@param optsOrRaw? boolean|{raw?: boolean, level?: integer}
---@return string|nil compressed, string|nil err
function Crypto.deflate(data, optsOrRaw) end

--- Deflate / Zlib 解压；省略第 2 参数时先尝试 zlib 再自动回退 raw deflate
---@param data string
---@param optsOrRaw? boolean|{raw?: boolean}
---@return string|nil plain, string|nil err
function Crypto.inflate(data, optsOrRaw) end

---@class CryptoAesOpts
---@field mode? "cbc"|"ecb"|"ctr"|"gcm" 默认 cbc
---@field iv? string cbc/ctr 需 16 字节，gcm 建议 12 字节
---@field padding? "pkcs7"|"none" 默认 pkcs7（仅 ecb/cbc 有效）
---@field aad? string GCM 附加认证数据
---@field tag? string 仅解密 GCM 时使用

return Crypto
