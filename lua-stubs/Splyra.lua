---@meta
---@diagnostic disable: unused-local

-- Splyra 全局会话生命周期注册表与 Soft Reset 类型存根
-- 对应 doc/api.md 第 3 章

---@class SplyraSessionEntry
---@field id integer
---@field kind string
---@field target string
---@field enabled boolean

---@class SplyraResetStats
---@field hooks integer
---@field patches integer
---@field overlays integer
---@field onLoads integer

---@class SplyraPluginInfo
---@field moduleName string
---@field pluginId string
---@field version string
---@field description string
---@field abiVersion integer
---@field loaded boolean
---@field available boolean
---@field installed boolean
---@field source string
---@field path string
---@field error string

---@class SplyraRuntime
Splyra = {}

--- 返回当前运行时模式：`"inject"`（目标进程注入）或 `"sandbox"`（宿主本地实验室）
---@return "inject"|"sandbox"
function Splyra.runtimeMode() end

--- 列出已知/已加载的原生 C ABI 插件状态（含 `"Emu"`, `"Ebpf"`, `"Trace"` 及用户显式加载的插件）
---@return SplyraPluginInfo[]
function Splyra.plugins() end

--- 显式加载原生插件（默认在 `require("<Name>")` 时自动懒加载，缺失时返回 `isAvailable()==false` 桩表）
---@param modName string
---@param explicitPath? string
---@return table
function Splyra.loadPlugin(modName, explicitPath) end

--- 列出当前会话中所有活跃的跨层 Hook 与 MemoryPatch
---@return SplyraSessionEntry[]
function Splyra.hooks() end

--- 一键永久摘除全部活跃 Hook（不清理 MemoryPatch 与悬浮窗）
---@return integer
function Splyra.unhookAll() end

--- 注册 Soft Reset 时自动触发的自定义清理回调
---@param fn fun()
function Splyra.onReset(fn) end

--- 执行 Soft Reset：摘除 Hook、还原 Patch、关闭悬浮窗、取消挂起定时任务并清零脚本全局生命周期
---@return SplyraResetStats
function Splyra.reset() end

--- 执行 Soft Reset 后重新加载并运行单文件 Lua 源码（`splyra watch` 底层调用）
---@param code string
---@param chunkName? string
---@return SplyraResetStats
function Splyra.reloadScript(code, chunkName) end

--- 执行 Soft Reset 后重新加载多文件项目源码表并触发入口脚本与生命周期回调
---@param files table<string, string>
---@param entryName? string
---@return SplyraResetStats
function Splyra.reloadProject(files, entryName) end

return Splyra
