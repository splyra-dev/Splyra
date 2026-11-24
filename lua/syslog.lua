local Native = require("Native")
local Log = require("Log")
local Sys = require("Sys")

Log.i("pkg=", Sys.packageName(), "pid=", Sys.pid(), "arch=", Sys.arch(), "sdk=", Sys.sdkInt())
Log.dump(Native.module("libc.so"))

-- 内存 Hexdump（两种等价写法）
local strcmp_ptr = Native.symbol("libc.so", "strcmp")
strcmp_ptr:hex(32)
Log.hex(strcmp_ptr, 32)

-- 异步延迟执行 & 切回 Android 主线程
Sys.async(function()
    Log.d("after 500ms on tid:", Sys.tid())
    Sys.onMain(function()
        Log.i("running on main tid:", Sys.tid(), "pid:", Sys.pid())
    end)
end, 500)