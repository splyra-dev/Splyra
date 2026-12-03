---@meta
---@diagnostic disable: unused-local

-- ============================================================================
-- Splyra Dex 模块类型存根（EmmyLua 注解）
-- 对应 doc/api.md 第 10 章
-- ============================================================================

--- Dex 模块：DexKit 2.3.0 引擎 + 版本感知磁盘缓存 + 离线描述符解析
---@class SplyraDex
local Dex = {}
--- 当前进程是否已加载 libdexkit.so（未 open 或命中 cached 时恒为 false）
---@return boolean
function Dex.isLoaded() end

--- 创建检索会话
---@param opts? string|DexOpenOpts APK 路径字符串或选项表
---@return DexSession
function Dex.open(opts) end

--- 作用域自动管理会话：fn 执行完毕或抛错后自动 close
---@param opts_or_fn DexOpenOpts|fun(d: DexSession): any
---@param fn? fun(d: DexSession): any
---@return any
function Dex.with(opts_or_fn, fn) end

--- 版本感知持久化缓存。命中时直接还原对象并跳过 fn（不加载 .so）
---@param key string 缓存键
---@param opts? DexCacheOpts
---@param fn fun(d: DexSession): any 构建器
---@return any
function Dex.cached(key, opts, fn) end

--- 清理指定或全部缓存文件
---@param key? string
---@return integer 删除数量
function Dex.clearCache(key) end

--- 查看缓存目录、指纹与各缓存有效性
---@return DexCacheInfo
function Dex.cacheInfo() end

--- 导出当前会话解析到的全部 DEX
---@param outDir string
---@param opts? DexOpenOpts
---@return table
function Dex.exportDex(outDir, opts) end

--- 拦截动态 DEX 加载（DexClassLoader / PathClassLoader / InMemoryDexClassLoader / DexFile.loadDex）
---@param cb? fun(info: DexDynamicLoadInfo)
---@param opts? {dumpDir?: string, autoSetClassLoader?: boolean, includePathClassLoader?: boolean, includeDexFile?: boolean, callback?: fun(info: DexDynamicLoadInfo)}
---@return {unhook: fun(self): boolean, stop: fun(self): boolean, enable: fun(self, v?: boolean): boolean, isEnabled: fun(self): boolean, isUnhooked: fun(self): boolean, count: fun(self): integer}
function Dex.hookDynamicLoad(cb, opts) end

---@class DexDynamicLoadInfo
---@field seq integer 捕获序号
---@field kind "DexClassLoader"|"PathClassLoader"|"InMemoryDexClassLoader"|"DexFile"
---@field loader? any 新建的 ClassLoader JavaInstance
---@field path? string 文件路径
---@field parent? any 父 ClassLoader
---@field dexFile? any DexFile.loadDex 返回对象
---@field bufferCount integer 内存 ByteBuffer 数量
---@field bufferSizes integer[] 各 ByteBuffer 字节数
---@field dumpedPaths string[] 自动 dump 输出路径（配置 dumpDir 时）
---@field readBuffer fun(idx?: integer): string|nil 读取指定 ByteBuffer 的原始字节串
---@field saveTo fun(destDirOrFile: string): string[] 将 DEX/ByteBuffer 保存到目标路径
---@field openDex fun(openOpts?: table): DexSession 一键基于当前 loader/内存字节打开 DexKit 会话

--- 关闭默认共享会话
---@return boolean
function Dex.close() end

--- 关闭全部活跃会话
---@return boolean
function Dex.closeAll() end

--- 离线构造类对象（不开启会话、不加载 .so）
---@param desc string 如 "com.x.Y" 或 "Lcom/x/Y;"
---@return DexClass
function Dex.class(desc) end

--- 离线构造方法对象。必须传完整方法描述符，如 "Lcom/x/Y;->flag(I)V"
---@param desc string
---@return DexMethod
function Dex.method(desc) end

--- 离线构造字段对象，如 "Lcom/x/Y;->count:I"
---@param desc string
---@return DexField
function Dex.field(desc) end

--- 设置 findClasses/findMethods/findFields/batchFind* 的默认返回条数上限（0 = 不限制）
---@param n integer
function Dex.setDefaultLimit(n) end

---@return integer
function Dex.getDefaultLimit() end

-- ---------- 默认共享会话快捷入口（等价于 DexSession 同名方法） ----------

---@param q DexFindQuery
---@return DexClass[]
function Dex.findClasses(q) end
---@param q DexFindQuery
---@return DexClass
function Dex.findClass(q) end
---@param q DexFindQuery
---@return DexClass|nil
function Dex.tryFindClass(q) end

---@param q DexFindQuery
---@return DexMethod[]
function Dex.findMethods(q) end
---@param q DexFindQuery
---@return DexMethod
function Dex.findMethod(q) end
---@param q DexFindQuery
---@return DexMethod|nil
function Dex.tryFindMethod(q) end

---@param q DexFindQuery
---@return DexField[]
function Dex.findFields(q) end
---@param q DexFindQuery
---@return DexField
function Dex.findField(q) end
---@param q DexFindQuery
---@return DexField|nil
function Dex.tryFindField(q) end

---@param q DexBatchQuery
---@return table<string, DexClass[]>
function Dex.batchFindClasses(q) end
---@param q DexBatchQuery
---@return table<string, DexMethod[]>
function Dex.batchFindMethods(q) end

--- 从会话内取类（接受 JavaClass / DexClass / 描述符）
---@param c any
---@return DexClass|nil
function Dex.getClass(c) end
---@param m any
---@return DexMethod|nil
function Dex.getMethod(m) end
---@param f any
---@return DexField|nil
function Dex.getField(f) end

-- ==================== 选项 ====================

---@class DexOpenOpts
---@field apk? string APK 路径
---@field path? string 同 apk
---@field classLoader? any
---@field bytes? string 内存 DEX 字节
---@field memory? boolean 转储内存 DEX（配合 bytes 使用）
---@field threads? integer
---@field fullCache? boolean

---@class DexCacheOpts
---@field version? string 显式版本号，变更即失效
---@field force? boolean 强制重建
---@field autoInvalidate? boolean 默认 true，按 builder 字节码哈希自动失效

---@class DexCacheInfo
---@field dir string 缓存目录
---@field files {key: string, size: integer, lastModified: integer, valid: boolean}[]
---@field fingerprint string 包名|版本号|APK 大小:时间戳
---@field nativeLoaded boolean

-- ==================== DexSession ====================

---@class DexSession
---@field _id integer
---@field _closed boolean
DexSession = {}

---@return DexSessionInfo
function DexSession:info() end
---@return integer
function DexSession:dexCount() end
---@return boolean
function DexSession:close() end
---@param outDir string
---@return table
function DexSession:exportDex(outDir) end

---@param q DexFindQuery
---@param mode? "all"|"single"|"try"
---@return any
function DexSession:findClasses(q, mode) end
---@param q DexFindQuery
---@return DexClass
function DexSession:findClass(q) end
---@param q DexFindQuery
---@return DexClass|nil
function DexSession:tryFindClass(q) end

---@param q DexFindQuery
---@param mode? "all"|"single"|"try"
---@return any
function DexSession:findMethods(q, mode) end
---@param q DexFindQuery
---@return DexMethod
function DexSession:findMethod(q) end
---@param q DexFindQuery
---@return DexMethod|nil
function DexSession:tryFindMethod(q) end

---@param q DexFindQuery
---@param mode? "all"|"single"|"try"
---@return any
function DexSession:findFields(q, mode) end
---@param q DexFindQuery
---@return DexField
function DexSession:findField(q) end
---@param q DexFindQuery
---@return DexField|nil
function DexSession:tryFindField(q) end

---@param q DexBatchQuery
---@return table<string, DexClass[]>
function DexSession:batchFindClasses(q) end
---@param q DexBatchQuery
---@return table<string, DexMethod[]>
function DexSession:batchFindMethods(q) end

---@param cls_or_desc any
---@return DexClass|nil
function DexSession:getClass(cls_or_desc) end
---@param m_or_desc any
---@return DexMethod|nil
function DexSession:getMethod(m_or_desc) end
---@param f_or_desc any
---@return DexField|nil
function DexSession:getField(f_or_desc) end

---@class DexSessionInfo
---@field dexCount integer
---@field [string] any

-- ==================== 查询 DSL ====================

--- Dex 模糊检索条件
---@class DexFindQuery
--- 包约束
---@field packages? string[]
---@field excludePackages? string[]
---@field ignorePackagesCase? boolean
--- 作用域约束
---@field inClasses? string[]|any[]
---@field inMethods? any[]
---@field inFields? any[]
--- 类名 / 方法名：精确（默认）/ "starts:" / "ends:" / "contains:" / "regex:" / "eq:" / "i:" 前缀
---@field name? string|{value: string, match?: "exact"|"starts"|"ends"|"contains"|"regex"|"eq", ignoreCase?: boolean}
---@field className? string
---@field superClass? string
---@field source? string
--- 引用的字符串常量（默认 contains）
---@field usingStrings? string[]
--- 修饰符，如 "public !static !synthetic"
---@field modifiers? string|integer
--- 原始 DEX accessFlags
---@field accessFlags? string|integer
---@field isStatic? boolean
--- 返回类型 / 字段类型
---@field returnType? string
---@field type? string
--- 形参：{} 严格 0 参 / {"*"} 任一单参 / {"Context","*"} / 含 ".." 为 0..N
---@field params? string[]
---@field paramCount? integer|{min: integer, max: integer}|{integer, integer}
--- 使用的数字常量，如 "long:10001" / "float:0.5"
---@field usingNumbers? (integer|number|string)[]
--- 字段使用：描述符或 {descriptor/name/type, usingType = "read"|"write"|"any"}
---@field usingFields? (string|{descriptor?: string, name?: string, type?: string, usingType?: "read"|"write"|"any"})[]
--- 交叉引用：描述符或嵌套条件
---@field invokes? (string|DexFindQuery)[]
---@field callers? (string|DexFindQuery)[]
---@field readers? (string|DexFindQuery)[]
---@field writers? (string|DexFindQuery)[]
--- 操作码：数字数组、smali 指令名数组（"iget-object"/"invoke-virtual"）或 {opNames, match, size}
---@field opCodes? (integer|string)[]|{opNames?: string[], match?: string, size?: integer}
--- 注解
---@field annotations? string|string[]|{type?: string, usingStrings?: string[], elements?: table}
--- 布尔组合
---@field allOf? DexFindQuery[]
---@field anyOf? DexFindQuery[]
---@field noneOf? DexFindQuery[]
--- 后置断言（Lua 侧执行）
---@field where? fun(m: any): boolean
--- 索引，支持负数
---@field index? integer
---@field last? boolean
---@field optional? boolean
--- 分页
---@field limit? integer
---@field offset? integer

--- 批量检索条件。groups 里每个列表匹配的是 DEX 字符串常量（usingStrings），不是类名/方法名
---@class DexBatchQuery
---@field packages? string[]
---@field excludePackages? string[]
---@field inClasses? string[]
---@field inMethods? any[]
---@field groups table<string, string[]|{usingStrings?: string[]}>

-- ==================== DexClass / DexMethod / DexField ====================

---@class DexClass
---@field name string 全限定类名
---@field simpleName string
---@field descriptor string 如 "Lcom/x/Y;"
---@field sourceFile? string
---@field modifiers integer
---@field accessFlags integer
---@field methodCount integer
---@field fieldCount integer
---@field interfaceCount integer
---@field isPublic boolean
---@field isStatic boolean
---@field isInterface boolean
---@field isAbstract boolean
---@field isSynthetic boolean
---@field isEnum boolean
DexClass = {}

--- 转回 JavaClass 并可用（离线命中缓存时 zero native overhead）
---@param loader? any
---@return JavaClass
function DexClass:toJava(loader) end
---@return DexClass|nil
function DexClass:superClass() end
---@return DexClass[]
function DexClass:interfaces() end
---@return DexMethod[]
function DexClass:methods() end
---@return DexField[]
function DexClass:fields() end
---@return table
function DexClass:annotations() end

---@param q? DexFindQuery|string
---@return DexMethod
function DexClass:findMethod(q) end
---@param q? DexFindQuery|string
---@return DexMethod[]
function DexClass:findMethods(q) end
---@param q? DexFindQuery|string
---@return DexMethod|nil
function DexClass:tryFindMethod(q) end
---@param q? DexFindQuery|string
---@return DexField
function DexClass:findField(q) end
---@param q? DexFindQuery|string
---@return DexField[]
function DexClass:findFields(q) end
---@param q? DexFindQuery|string
---@return DexField|nil
function DexClass:tryFindField(q) end

--- 紧凑自省表
---@param opts? {limit?: integer, smali?: boolean, maxLines?: integer}
---@return table
function DexClass:info(opts) end
---@param opts? {maxLines?: integer, maxMethods?: integer, headersOnly?: boolean}
---@return table
function DexClass:summary(opts) end
---@param opts? {limit?: integer}
---@return DexXrefs
function DexClass:xrefs(opts) end
--- 纯 Kotlin Dalvik 反汇编；离线亦可用，不加载 libdexkit.so
---@param opts? {headersOnly?: boolean, maxMethods?: integer, maxLines?: integer}
---@return string
function DexClass:smali(opts) end
---@param opts? {maxLines?: integer, maxMethods?: integer, headersOnly?: boolean}
---@return string
function DexClass:snippet(opts) end

---@class DexMethod
---@field name string
---@field className string
---@field descriptor string 完整方法描述符，如 "Lcom/x/Y;->flag(I)V"
---@field methodSign string 如 "(I)V"
---@field returnType string
---@field paramTypes string[]
---@field paramCount integer
---@field modifiers integer
---@field accessFlags integer
---@field isConstructor boolean
---@field isStatic boolean
---@field isSynthetic boolean
---@field isBridge boolean
---@field isPublic boolean
---@field isPrivate boolean
---@field isProtected boolean
DexMethod = {}

---@param loader? any
---@return JavaMethod
function DexMethod:toJava(loader) end
---@param fn_or_opts fun(chain: JavaChain): any
---@return JavaHookHandle
function DexMethod:hook(fn_or_opts) end
---@param val any
---@return JavaHookHandle
function DexMethod:replaceReturn(val) end
---@return JavaHookHandle
function DexMethod:nop() end
---@return integer
function DexMethod:deoptimize() end
--- 绕过 Hook 调用原方法（等价于 toJava():invokeOrigin(...)）
---@param obj? any
---@vararg any
---@return any
function DexMethod:invokeOrigin(obj, ...) end
---@return string
function DexMethod:signature() end
---@return DexClass
function DexMethod:declaredClass() end

---@return DexMethod[]
function DexMethod:callers() end
---@return DexMethod[]
function DexMethod:invokes() end
---@return string[]
function DexMethod:usingStrings() end
---@return any[]
function DexMethod:usingNumbers() end
---@return DexField[]
function DexMethod:usingFields() end
---@return integer[]
function DexMethod:opCodes() end
---@return string[]
function DexMethod:opNames() end
---@return table
function DexMethod:annotations() end
---@return string[]
function DexMethod:paramNames() end

---@param opts? {limit?: integer, smali?: boolean, maxLines?: integer}
---@return table
function DexMethod:info(opts) end
---@param opts? {maxLines?: integer}
---@return table
function DexMethod:summary(opts) end
---@param opts? {limit?: integer}
---@return DexXrefs
function DexMethod:xrefs(opts) end
--- maxLines <= 0 表示完整输出
---@param opts? {maxLines?: integer}
---@return string
function DexMethod:smali(opts) end
---@param opts? {maxLines?: integer}
---@return string
function DexMethod:snippet(opts) end

---@class DexField
---@field name string
---@field className string
---@field descriptor string 如 "Lcom/x/Y;->count:I"
---@field type string 全限定类型名
---@field typeSign string 如 "I" / "Landroid/widget/TextView;"
---@field modifiers integer
---@field accessFlags integer
---@field isStatic boolean
---@field isPublic boolean
---@field isFinal boolean
---@field isSynthetic boolean
DexField = {}

---@param loader? any
---@return JavaField
function DexField:toJava(loader) end
--- 读取字段值（静态字段可省略 obj）
---@param obj? any
---@return any
function DexField:get(obj) end
---@param obj? any
---@param val? any
function DexField:set(obj, val) end
---@return string
function DexField:signature() end
---@return DexClass
function DexField:declaredClass() end
---@return DexMethod[]
function DexField:readers() end
---@return DexMethod[]
function DexField:writers() end
---@return table
function DexField:annotations() end
---@param opts? {limit?: integer}
---@return table
function DexField:info(opts) end
---@param opts? {maxLines?: integer}
---@return table
function DexField:summary(opts) end
---@param opts? {limit?: integer}
---@return DexXrefs
function DexField:xrefs(opts) end
---@param opts? {maxLines?: integer}
---@return string
function DexField:snippet(opts) end

---@class DexXrefs
---@field name? string
---@field callers? DexMethod[]
---@field invokes? DexMethod[]
---@field readers? DexMethod[]
---@field writers? DexMethod[]
---@field usingStrings? string[]
---@field usingNumbers? any[]
---@field usingFields? DexField[]

return Dex
