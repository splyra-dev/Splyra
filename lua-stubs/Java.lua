---@meta
---@diagnostic disable: unused-local

-- ============================================================================
-- Splyra Lua API 类型存根（EmmyLua 注解）
--
-- 用途：为 VS Code (LuaLS) / Neovim (lua_ls) / IDEA (EmmyLua) 等编辑器提供
--       语法补全、类型提示与参数检查。本文件不参与运行，仅被编辑器索引。
--
-- 不要 require 本文件，也不要把它放进设备。见 .luarc.json 的 workspace.library。
-- ============================================================================

-- ==================== 全局函数 ====================

--- 美化打印任意 Lua 值（循环引用安全），以 Debug 级别输出到 Logcat
---@param val any
---@param opts_or_depth? integer|{depth?: integer, maxItems?: integer}
---@return string
function dump(val, opts_or_depth) end

-- ==================== 生命周期回调 ====================
-- 按需定义即可，定义哪个运行哪个。全部为可选。

--- 进程最早阶段（模块 onModuleLoaded），用于 Native.onLoad / Il2Cpp.perform
function onNativeInit() end

--- 主包 onPackageLoaded（默认 ClassLoader 就绪、AppComponentFactory 之前）
---@param param SplyraPackageParam
function onPackageLoaded(param) end

--- 主包 onPackageReady（最终 ClassLoader 就绪）—— 最常用的 Java Hook 入口，内部无需 Java.perform
---@param param SplyraPackageParam
function onPackageReady(param) end

--- Application.onCreate() 执行后，用于读取 Context / 初始化悬浮窗
---@param app any JavaInstance<android.app.Application>
function onApplicationCreate(app) end

--- 系统进程 onSystemServerStarting（仅 system_server）
---@param param SplyraPackageParam
function onSystemServerStarting(param) end

--- 副包 / 插件包（如 MIUI contentcatcher）就绪
---@param param SplyraPackageParam
function onSubPackageReady(param) end

---@class SplyraPackageParam
---@field packageName string 主包名
---@field isFirstPackage boolean
---@field classLoader any 最终 ClassLoader
---@field defaultClassLoader any 默认 ClassLoader
---@field appInfo any ApplicationInfo
---@field appComponentFactory? any

-- ==================== Java 模块 ====================

---@class SplyraJava
local Java = {}
--- 查找类。支持 "com.x.Y"、"int"、"byte[]"、"String" 等简写；找不到抛错
---@param name string
---@param loader? any 可选 ClassLoader
---@return JavaClass
function Java.use(name, loader) end

--- 同 Java.use，但找不到返回 nil 而不抛错
---@param name string
---@param loader? any
---@return JavaClass|nil
function Java.tryUse(name, loader) end

--- 导入类到当前作用域；支持单个/多个类名，以及 "pkg.*" 懒加载包代理
---@param ... string
---@return JavaClass|table
function Java.import(...) end

--- 显式构造对象（智能重载匹配）
---@param cls JavaClass
---@vararg any
---@return JavaInstance
function Java.new(cls, ...) end

--- 显式基本类型包装，消除重载歧义
---@param v any
---@return any
function Java.int(v) end
---@param v any
---@return any
function Java.long(v) end
---@param v any
---@return any
function Java.float(v) end
---@param v any
---@return any
function Java.double(v) end
---@param v any
---@return any
function Java.short(v) end
---@param v any
---@return any
function Java.byte(v) end
---@param v any
---@return any
function Java.char(v) end
---@param v any
---@return any
function Java.boolean(v) end

--- 类型转换（视角转换）
---@param obj any
---@param cls JavaClass|string
---@return any
function Java.cast(obj, cls) end

---@param obj any
---@param cls JavaClass|string
---@return boolean
function Java.instanceOf(obj, cls) end

--- 反向获取对象所属 JavaClass
---@param obj any
---@return JavaClass
function Java.classOf(obj) end

--- 创建强类型 Java 数组
--- 当 typeName == "byte" 时，第二个参数也可直接传入 Lua 原始字节串
---@param typeName string 如 "byte" / "String" / "android.view.View"
---@param len_or_tbl integer|any[]|string
---@return any
function Java.array(typeName, len_or_tbl) end

--- 将 Java byte[] 或 java.nio.ByteBuffer 零损转为 Lua 二进制字节串（可指定 0 起始 offset 与最大长度）
---@param obj any Java byte[]、java.nio.ByteBuffer 或 Lua string
---@param offset? integer 起始字节偏移（0-based，默认 0）
---@param len? integer 最多读取字节数（默认读取全部剩余字节）
---@return string|nil
function Java.toBytes(obj, offset, len) end

--- 将 Lua 二进制字节串、字节整数数组({ 0x08, 0x96 })或 ByteBuffer 封装为 Java byte[]
---@param data string|integer[]|any
---@return any Java byte[] 实例
function Java.fromBytes(data) end

--- Java.fromBytes 的别名
---@param data string|integer[]|any
---@return any Java byte[] 实例
function Java.bytes(data) end

--- java.lang.reflect.Proxy 动态代理
---@param ifaces string[]
---@param fn_or_tbl function|table
---@param loader? any
---@return any
function Java.proxy(ifaces, fn_or_tbl, loader) end

--- 打印当前 Java 调用栈到 Logcat 并返回栈帧数组
---@param tag? string
---@return string[]
function Java.backtrace(tag) end

--- 获取宿主 Application
---@return any
function Java.application() end

--- 获取当前顶层 Activity
---@return any
function Java.topActivity() end

--- 获取可用 Context
---@return any
function Java.context() end

--- 基于 JNI MonitorEnter/MonitorExit 加锁执行
---@param obj any
---@param fn fun()
---@return any
function Java.synchronized(obj, fn) end

--- 读取 LibXposed 框架名、API 版本、能力标志
---@return {frameworkName: string, apiVersion: integer, [string]: any}
function Java.xposedInfo() end

--- 读取 / 切换默认 ClassLoader
---@return any
function Java.classLoader() end
---@param loader any
function Java.setClassLoader(loader) end

--- 枚举当前进程内所有活跃 ClassLoader（结合 ActivityThread/LoadedApk 与 ART 堆扫描）
---@return JavaInstance[]
function Java.enumerateClassLoaders() end

--- 自动跨全部活跃 ClassLoader 查找类（成功时返回 JavaClass 与所在 ClassLoader）
---@param className string
---@param opts? {setDefault?: boolean}
---@return JavaClass, JavaInstance
function Java.tryUseAny(className, opts) end

--- 自动跨全部活跃 ClassLoader 查找类（未找到时抛出含遍历数量的错误）
---@param className string
---@param opts? {setDefault?: boolean}
---@return JavaClass, JavaInstance
function Java.useAny(className, opts) end

--- 通过 ART JVMTI 扫描托管堆获取指定类的活跃运行时实例（含子类）；不支持时提示改用 Java.trackInstances
---@param clsOrName JavaClass|string
---@param optsOrLimit? integer|{limit?: integer, subclasses?: boolean, onMatch?: fun(inst: JavaInstance): any, onComplete?: fun(list: JavaInstance[])}
---@return JavaInstance[]
function Java.choose(clsOrName, optsOrLimit) end

--- 纯 Java 构造器 Hook + WeakReference 活跃实例追踪器（跨 Android 版本 100% 可用的兜底方案）
---@param clsOrName JavaClass|string
---@param opts? {max?: integer}
---@return {list: fun(self): JavaInstance[], count: fun(self): integer, clear: fun(self), unhook: fun(self): boolean, stop: fun(self): boolean, enable: fun(self, v?: boolean): boolean, isEnabled: fun(self): boolean, isUnhooked: fun(self): boolean}
function Java.trackInstances(clsOrName, opts) end

--- 通过 DexClassLoader 动态加载外部 DEX
---@param path string
---@param optDir? string
---@return any
function Java.loadDex(path, optDir) end

--- Java 运行时是否就绪
---@return boolean
function Java.isReady() end

--- 在 Java 可用的时机执行 fn。未就绪时自动排队等待 onPackageReady
---@param fn fun()
---@return boolean
function Java.perform(fn) end

--- 同 Java.perform，但仅接受已就绪状态（不排队）
---@param fn fun()
---@return boolean
function Java.performNow(fn) end

--- 懒加载别名：Java.dex 等价于 require("Dex")
---@type SplyraDex
Java.dex = nil

--- 同名碰撞时的逃生通道
---@param obj any
---@param k string
---@return any
function Java.getField(obj, k) end
---@param obj any
---@param k string
---@param v any
function Java.setField(obj, k, v) end
---@param obj any
---@param k string
---@vararg any
---@return any
function Java.call(obj, k, ...) end

--- 沿继承链导出现有对象全部实例字段值
---@param obj any
---@return table<string, any>
function Java.dumpFields(obj) end

--- 非虚调用指定父类实现（JNI CallNonvirtual*Method）
---@param obj JavaInstance
---@param superClsOrName? JavaClass|string
---@param methodName string
---@vararg any
---@return any
function Java.callSuper(obj, superClsOrName, methodName, ...) end

--- 一键自省 JavaClass / JavaInstance / 类名（输出继承链、接口、注解、构造、字段值与方法签名）
---@param target JavaInstance|JavaClass|string
---@param opts? {maxFields?: integer, maxMethods?: integer, includeInherited?: boolean, showValues?: boolean, raw?: boolean, print?: boolean}
---@return string|table
function Java.inspect(target, opts) end

--- 递归导出当前窗口 / Activity / View 的控件树、ID、可见性、坐标、文本与 Listener 绑定类名
---@param target? JavaInstance|table Activity、View 或直接传 opts 表
---@param opts? {maxDepth?: integer, visibleOnly?: boolean, allWindows?: boolean, fullNames?: boolean, filter?: string, print?: boolean}
---@return string
function Java.dumpViewTree(target, opts) end

-- ==================== JavaClass ====================

---@class JavaClass
---@field name string 全限定类名
---@field simpleName string 简单类名
---@field descriptor string JVM 描述符
---@field className string 同 name
---@field superClass? JavaClass
JavaClass = {}

--- 构造实例
---@vararg any
---@return JavaInstance
function JavaClass:new(...) end

--- 等价于 JavaClass:new(...)，即 Cls(...)
---@vararg any
---@return JavaInstance
function JavaClass:construct(...) end

--- 构造方法组
---@return JavaMethod
function JavaClass:constructors() end

--- 枚举本类声明的方法
---@param filter? JavaFindQuery|string
---@return JavaMethod[]
function JavaClass:methods(filter) end

--- 枚举本类声明的字段
---@param filter? JavaFindQuery|string
---@return JavaField[]
function JavaClass:fields(filter) end

--- 按名取方法（可能为方法组，需 :overload 或直接 :hook）
---@param name string
---@return JavaMethod
function JavaClass:method(name) end

--- 按名取字段
---@param name string
---@return JavaField|nil
function JavaClass:field(name) end

--- 高级模糊方法检索，未命中抛结构化诊断
---@param filter? JavaFindQuery|string
---@return JavaMethod
function JavaClass:findMethod(filter) end

---@param filter? JavaFindQuery|string
---@return JavaMethod[]
function JavaClass:findMethods(filter) end

---@param filter? JavaFindQuery|string
---@return JavaMethod|nil
function JavaClass:tryFindMethod(filter) end

---@param filter? JavaFindQuery|string
---@return JavaField
function JavaClass:findField(filter) end

---@param filter? JavaFindQuery|string
---@return JavaField[]
function JavaClass:findFields(filter) end

---@param filter? JavaFindQuery|string
---@return JavaField|nil
function JavaClass:tryFindField(filter) end

--- 构造方法检索
---@param filter? JavaFindQuery|string[]|{params?: string[]}
---@return JavaMethod
function JavaClass:findConstructor(filter) end

---@param filter? JavaFindQuery|string[]|{params?: string[]}
---@return JavaMethod[]
function JavaClass:findConstructors(filter) end

---@param filter? JavaFindQuery|string[]|{params?: string[]}
---@return JavaMethod|nil
function JavaClass:tryFindConstructor(filter) end

--- 批量 Hook 指定方法所有重载，或整类方法
---@param name? string
---@param fn_or_opts fun(chain: JavaChain): any
---@return JavaHookGroup
function JavaClass:hookAll(name, fn_or_opts) end

--- 批量追踪类下方法调用（自动打印入参、返回值、耗时、线程，内置 Object 噪音排除与防递归守卫）
---@param opts_or_filter? string|{filter?: string|fun(m: JavaMethod): boolean, exclude?: string[]|table<string, boolean>, includeNoise?: boolean, includeSynthetic?: boolean, includeConstructors?: boolean, scope?: "declared"|"super"|"all", quiet?: boolean, args?: boolean, retval?: boolean, timing?: boolean, thread?: boolean, backtrace?: boolean, backtraceLimit?: integer, tag?: string, maxArgLen?: integer, log?: boolean}
---@return JavaHookGroup
function JavaClass:trace(opts_or_filter) end

--- 输出类结构自省信息（等价于 Java.inspect(self, opts)）
---@param opts? {maxFields?: integer, maxMethods?: integer, includeInherited?: boolean, showValues?: boolean, raw?: boolean, print?: boolean}
---@return string|table
function JavaClass:inspect(opts) end

--- 扫描托管堆获取该类的活跃实例（等价于 Java.choose(self, optsOrLimit)）
---@param optsOrLimit? integer|{limit?: integer, subclasses?: boolean, onMatch?: fun(inst: JavaInstance): any, onComplete?: fun(list: JavaInstance[])}
---@return JavaInstance[]
function JavaClass:choose(optsOrLimit) end

--- 对类下全部声明方法执行反内联
---@return integer
function JavaClass:deoptimizeAll() end

--- 创建强类型数组
---@param len_or_tbl integer|any[]
---@return any
function JavaClass:array(len_or_tbl) end

-- ==================== JavaMethod ====================

---@class JavaMethod
---@field name string
---@field returnType string
---@field modifiers integer
---@field isStatic boolean
---@field isConstructor boolean
---@field isPublic boolean
---@field isPrivate boolean
---@field isProtected boolean
---@field isFinal boolean
---@field isSynchronized boolean
---@field isBridge boolean
---@field isVarArgs boolean
---@field isNative boolean
---@field isAbstract boolean
---@field isSynthetic boolean
---@field declaringClass? JavaClass
---@field paramTypes string[]
---@field paramCount integer
---@field className string
---@field descriptor string
---@field overloads any[]
JavaMethod = {}

--- 精确解析单个重载
---@vararg string 形参类型名
---@return JavaMethod
function JavaMethod:overload(...) end

--- 安装 Hook（单重载）
---@param fn_or_opts fun(chain: JavaChain): any
---@return JavaHookHandle
function JavaMethod:hook(fn_or_opts) end

--- 同时 Hook 全部重载
---@param fn_or_opts fun(chain: JavaChain): any
---@return JavaHookGroup
function JavaMethod:hookAll(fn_or_opts) end

--- 直接返回常量
---@param val any
---@return JavaHookHandle
function JavaMethod:replaceReturn(val) end

--- Hook 后直接返回 nil
---@return JavaHookHandle
function JavaMethod:nop() end

--- 反内联，防止 Hook 失效
---@return integer
function JavaMethod:deoptimize() end

--- 绕过所有 Hook 直接调用原方法实现
---@param obj? any
---@vararg any
---@return any
function JavaMethod:invokeOrigin(obj, ...) end

--- 非虚调用该方法所属类实现（跳过子类重写）
---@param obj JavaInstance
---@vararg any
---@return any
function JavaMethod:callSuper(obj, ...) end

--- 追踪该方法（含全部重载）的入参、返回值、耗时与线程
---@param opts? {args?: boolean, retval?: boolean, timing?: boolean, thread?: boolean, backtrace?: boolean, backtraceLimit?: integer, tag?: string, filter?: fun(chain: JavaChain): boolean, onEnter?: fun(chain: JavaChain), onLeave?: fun(chain: JavaChain, res_or_err: any, ok: boolean, durUs: number), maxArgLen?: integer, log?: boolean, priority?: integer}
---@return JavaHookGroup
function JavaMethod:trace(opts) end

--- 注解全名数组
---@return string[]
function JavaMethod:annotations() end

--- 人类可读完整签名
---@return string
function JavaMethod:signature() end

--- 调用方法：静态方法直接传参，实例方法首参传对象
---@vararg any
---@return any
function JavaMethod:call(...) end

-- ==================== JavaField ====================

---@class JavaField
---@field name string
---@field type string
---@field modifiers integer
---@field isStatic boolean
---@field isPublic boolean
---@field isPrivate boolean
---@field isProtected boolean
---@field isFinal boolean
---@field isVolatile boolean
---@field isTransient boolean
---@field isSynthetic boolean
---@field isEnum boolean
---@field declaringClass? JavaClass
JavaField = {}

--- 读取字段值（静态字段可省略 obj）
---@param obj? any
---@return any
function JavaField:get(obj) end

--- 写入字段值
---@param obj? any
---@param val? any
function JavaField:set(obj, val) end

---@return string[]
function JavaField:annotations() end

---@return string
function JavaField:signature() end

-- ==================== JavaInstance ====================

---@class JavaInstance
---@field [string] any 属性风格字段读写 / 方法调用
JavaInstance = {}

-- ==================== Hook 相关 ====================

--- Hook 回调链
---@class JavaChain
---@field args any[] 当前参数
---@field this any 被调用的实例
---@field executable JavaMethod
---@field method JavaMethod
JavaChain = {}

--- 调用原方法实现；不传参沿用原参数，传参则改参
---@vararg any
---@return any
function JavaChain:proceed(...) end

---@class JavaHookHandle
JavaHookHandle = {}

---@param enable? boolean
function JavaHookHandle:enable(enable) end
---@return boolean
function JavaHookHandle:isEnabled() end
function JavaHookHandle:unhook() end
---@return boolean
function JavaHookHandle:isUnhooked() end
--- 热替换拦截回调并保留当前启用状态
---@param fn_or_opts fun(chain: JavaChain): any
function JavaHookHandle:replace(fn_or_opts) end

---@class JavaHookGroup
---@field handles JavaHookHandle[]
JavaHookGroup = {}

---@param enable? boolean
function JavaHookGroup:enable(enable) end
---@return boolean
function JavaHookGroup:isEnabled() end
function JavaHookGroup:unhook() end
---@return boolean
function JavaHookGroup:isUnhooked() end

-- ==================== 模糊检索条件 DSL ====================

--- Java findMethod / findField / findConstructor 查询条件
---@class JavaFindQuery
--- 名称匹配：精确 / "regex:..." / "lua:..." / function(v): boolean
---@field name? string|fun(v: any): boolean
--- 形参列表：{} 严格 0 参；{"*"} 任一单参；含 ".." 为 0..N
---@field params? string[]
--- 形参个数：整数或范围
---@field paramCount? integer|{min: integer, max: integer}|{integer, integer}
--- 返回类型
---@field returnType? string|fun(v: any): boolean
--- 字段类型（findField）
---@field type? string|fun(v: any): boolean
--- 修饰符，如 "public !static !synthetic"，或 "package"，或位掩码整数
---@field modifiers? string|integer
---@field isStatic? boolean
--- 是否沿继承链查找：false 仅本类 / true 含父类 / "interfaces" 含接口
---@field superclass? boolean|"interfaces"
--- 注解过滤
---@field annotations? string|string[]|fun(v: any): boolean
--- 后置断言（在 Lua 侧执行）
---@field where? fun(m: any): boolean
--- 未命中时返回 nil（tryFind* 默认开启）
---@field optional? boolean
--- 索引，支持负数逆序
---@field index? integer
--- 取最后一个匹配
---@field last? boolean

return Java
