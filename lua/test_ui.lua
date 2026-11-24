-- Splyra 悬浮窗 UI 测试脚本
-- 推送运行示例: ./splyra repl -p <包名> -l lua/test_ui.lua
-- 提示: 若悬浮球被目标应用其他图层遮挡或长按隐藏，快速连按两下【音量+】或【音量-】即可急救重载置顶！

local Ui = require("Ui")
local Log = require("Log")
local Java = require("Java")

local demoCounter = 100

local function buildPanel()
    local godMode = Ui.state(false, "demo_god_mode")
    local speed = Ui.state(1.0, "demo_speed")
    local statusText = speed:map(function(v)
        return string.format("当前倍速: %.1fx | 计数器: %d", v, demoCounter)
    end)

    -- 模拟一个可切换的 Hook/Patch 控制器供 Ui.HookSwitch 绑定
    local mockPatch = {
        enable = function() Log.i("[DemoHook] 已启用") end,
        disable = function() Log.i("[DemoHook] 已还原") end,
    }

    Ui.Overlay("splyra_demo", function()
        Ui.Tab("控制台", function()
            Ui.Card(function()
                Ui.Text("Splyra 零权限悬浮窗"):bold():textSize(14)
                Ui.Spacer(4)
                Ui.Text(statusText):textSize(12):color("#A7A7BC")
                Ui.Spacer(6)
                Ui.Switch("无敌模式 (持久化)", godMode, function(on)
                    Log.i("无敌模式 ->", on)
                end)
                Ui.Slider("全局倍速", speed, 0.5, 5.0, 0.5, function(v)
                    Log.i("倍速调整 ->", v)
                end)
                Ui.When(godMode, function()
                    Ui.Text("已开启保护模式，高级选项可见"):color("#68D391"):textSize(12)
                end)
            end)

            Ui.Spacer(8)
            Ui.HookSwitch("一键切换 Hook", mockPatch, "demo_hook_sw")
            Ui.Spacer(8)

            Ui.ValueRow("测试数值", function()
                return demoCounter
            end, function(val)
                demoCounter = tonumber(val) or demoCounter
                Log.i("修改测试数值 ->", demoCounter)
            end, { lockable = true, interval = 500 })

            Ui.Spacer(8)
            Ui.Row(function()
                Ui.Button("打印顶层界面", function()
                    local act = Java.topActivity()
                    local name = act and act.getClass().getName() or "(nil)"
                    Log.i("TopActivity:", name)
                    Ui.toast("Top: " .. name)
                end):weight(1)
                Ui.Spacer(6)
                Ui.Button("置顶重载", function()
                    Ui.rescue()
                end)
            end)
        end)

        Ui.Tab("日志", function()
            Ui.LogView({ height = 220, maxLines = 150 })
        end)

        Ui.Tab("REPL", function()
            Ui.ReplBox({ height = 140, initial = "Java.topActivity().getClass().getName()" })
        end)
    end)
        :title("⚡ Splyra 工具箱")
        :icon("⚡")
        :theme("glass")
        :accent("#7C5CFF")
        :width(310)
        :height(400)
        :snapEdge(true)
        :autoDim(0.4, 3000)
        :resizable(true)

    Log.i("[test_ui] 悬浮窗已注册，连按两下音量键可急救重载置顶")
end

function onApplicationCreate(app)
    Log.i("[test_ui] onApplicationCreate:", app.getPackageName())
    buildPanel()
end
