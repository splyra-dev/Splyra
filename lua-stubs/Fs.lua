---@meta
---@diagnostic disable: unused-local

-- Splyra `Fs` 模块类型存根（EmmyLua 注解）
-- 供 `local Fs = require("Fs")` 获得补全与类型提示
-- 对应 doc/api.md 第 11.3 节

--- 文件系统模块。直接走 Linux 系统调用，完全免疫 libc Hook 递归
---@class SplyraFs
local Fs = {}
---@param path string
---@return string|nil content, string|nil err
function Fs.read(path) end
---@param path string
---@return string|nil content, string|nil err
function Fs.readBytes(path) end

---@param path string
---@param data string
---@return boolean
function Fs.write(path, data) end
---@param path string
---@param data string
---@return boolean
function Fs.append(path, data) end

---@param path string
---@return boolean
function Fs.exists(path) end
---@param path string
---@return boolean
function Fs.isFile(path) end
---@param path string
---@return boolean
function Fs.isDir(path) end

---@param path string
---@return FsStat|nil
function Fs.stat(path) end

---@param path string
---@param recursive? boolean 默认 true
---@return boolean
function Fs.mkdir(path, recursive) end

---@param path string
---@return boolean
function Fs.remove(path) end
---@param oldPath string
---@param newPath string
---@return boolean
function Fs.rename(oldPath, newPath) end

--- 子项名数组（不含 . 与 ..）
---@param dirPath string
---@return string[]
function Fs.list(dirPath) end

---@class FsStat
---@field size integer
---@field isFile boolean
---@field isDir boolean
---@field mode? integer
---@field mtime? integer

return Fs
