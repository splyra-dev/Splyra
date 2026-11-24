local Java = require("Java")

function onPackageReady(param)

    -- Solution 1
    local a = Java.use("com.ad2001.frida0x1.MainActivity")
    a.get_random:hook(function(chain)
        print("This method is hooked")
        local ret_val = chain:proceed()
        -- maybe use tostring more safe
        -- -> tostring(ret_val)
        print("The return value is " .. ret_val)
        print("The value to bypass the check " .. (ret_val * 2 + 4 ))
        return ret_val
    end)

    -- Solution 2
    a.check:hook(function(chain)
        print("The random number is ".. chain.args[1])
        print("The user input is ".. chain.args[2])
        chain:proceed(4,12)
        -- 这个函数返回void 可以不写return默认返回void
    end)

end