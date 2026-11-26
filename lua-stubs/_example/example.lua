-- ============================================================================
-- Splyra 编辑器体验验证示例
--
-- 用法：VS Code 装 LuaLS 扩展，打开仓库根目录后：
--   1. 把光标放到任意 "Java." 后面按 Ctrl+Space，应列出 use/tryUse/cast/...
--   2. 删掉下面某行末尾的注释，改成错误调用，应立刻标红
--   3. 输入 "Java.use(" 后看参数提示
--
-- 本文件语法完整，可直接在目标进程里运行。
-- ============================================================================

local Java = require("Java")
local Log = require("Log")

-- ① 成员补全：光标放在 Java 后面输入 "." 会弹出 use / tryUse / cast / array 等
local TextView = Java.use("android.widget.TextView")

-- ② 方法与字段补全：输入 "TextView:" 会列出 findMethod / methods / fields 等
local _cls = TextView

-- ③ DSL 字段补全：标注类型后，输入 "q." 才提示 name / params / superclass
---@type JavaFindQuery
local q = {
    name = "setVisibility",
    params = { "int" },
    returnType = "void",
    modifiers = "public !static",
}

-- ④ 参数类型检查：把下面改成 Java.use(123) 应标红
--    （Cannot assign `integer` to parameter `string`）
local _ok = tostring(TextView.name)

-- ⑤ 未知成员检查：把下面改成 Log.notARealMethod() 应标红（Undefined field）
local _tag = Log.getTag()

-- ============================================================================
-- 实际可运行的示例
-- ============================================================================

function onPackageReady(param)
    Log.i("demo", "pkg=", param.packageName)

    local View = Java.use("android.view.View")

    local setVis = View:findMethod(q)
    Log.i("demo", "found:", setVis:signature())

    setVis:hook(function(chain)
        Log.i("demo", "setVisibility(", chain.args[1], ")")
        return chain:proceed()
    end)
end
