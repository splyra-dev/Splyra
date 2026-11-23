//! 全局 Lua 工具函数注入（如 dump）
const lua = @import("../head/luajit.zig");

const LUA_DUMP_SCRIPT =
    \\local function is_identifier(s)
    \\    return type(s) == "string" and s:match("^[%a_][%w_]*$") ~= nil
    \\end
    \\
    \\local function escape_str(s)
    \\    return string.format("%q", s):gsub("\\\n", "\\n")
    \\end
    \\
    \\local function key_rank(k)
    \\    local t = type(k)
    \\    if t == "number" then return 1, k end
    \\    if t == "string" then return 2, k end
    \\    return 3, tostring(k)
    \\end
    \\
    \\local function format_val(v, depth, max_depth, indent_step, seen)
    \\    local t = type(v)
    \\    if t == "nil" then
    \\        return "nil"
    \\    elseif t == "boolean" or t == "number" then
    \\        return tostring(v)
    \\    elseif t == "string" then
    \\        return escape_str(v)
    \\    elseif t ~= "table" then
    \\        return tostring(v)
    \\    end
    \\
    \\    if seen[v] then
    \\        return "<circular>"
    \\    end
    \\    if depth >= max_depth then
    \\        return "{ ... }"
    \\    end
    \\
    \\    seen[v] = true
    \\    local keys = {}
    \\    local is_array = true
    \\    local arr_len = #v
    \\    local count = 0
    \\    for k in pairs(v) do
    \\        count = count + 1
    \\        keys[count] = k
    \\        if type(k) ~= "number" or k < 1 or k > arr_len or k % 1 ~= 0 then
    \\            is_array = false
    \\        end
    \\    end
    \\
    \\    if count == 0 then
    \\        seen[v] = nil
    \\        return "{}"
    \\    end
    \\
    \\    table.sort(keys, function(a, b)
    \\        local ra, va = key_rank(a)
    \\        local rb, vb = key_rank(b)
    \\        if ra ~= rb then return ra < rb end
    \\        return va < vb
    \\    end)
    \\
    \\    if is_array and count == arr_len and count <= 8 then
    \\        local all_scalar = true
    \\        local parts = {}
    \\        for i = 1, count do
    \\            local elem = v[i]
    \\            if type(elem) == "table" then
    \\                all_scalar = false
    \\                break
    \\            end
    \\            parts[i] = format_val(elem, depth + 1, max_depth, indent_step, seen)
    \\        end
    \\        if all_scalar then
    \\            local joined = table.concat(parts, ", ")
    \\            if #joined <= 80 then
    \\                seen[v] = nil
    \\                return "{ " .. joined .. " }"
    \\            end
    \\        end
    \\    end
    \\
    \\    local pad = string.rep(" ", (depth + 1) * indent_step)
    \\    local close_pad = string.rep(" ", depth * indent_step)
    \\    local lines = {}
    \\    for i = 1, count do
    \\        local k = keys[i]
    \\        local val_str = format_val(v[k], depth + 1, max_depth, indent_step, seen)
    \\        if is_array then
    \\            lines[i] = pad .. val_str
    \\        elseif is_identifier(k) then
    \\            lines[i] = pad .. k .. " = " .. val_str
    \\        else
    \\            local k_str = (type(k) == "string") and escape_str(k) or tostring(k)
    \\            lines[i] = pad .. "[" .. k_str .. "] = " .. val_str
    \\        end
    \\    end
    \\
    \\    seen[v] = nil
    \\    return "{\n" .. table.concat(lines, ",\n") .. "\n" .. close_pad .. "}"
    \\end
    \\
    \\function dump(value, opts)
    \\    local max_depth = 6
    \\    local indent_step = 2
    \\    if type(opts) == "number" then
    \\        max_depth = opts
    \\    elseif type(opts) == "table" then
    \\        if type(opts.depth) == "number" then max_depth = opts.depth end
    \\        if type(opts.indent) == "number" then indent_step = opts.indent end
    \\    end
    \\    return format_val(value, 0, max_depth, indent_step, {})
    \\end
;

/// 在全局 Lua 环境中注入 dump(value, [opts_or_depth])
pub fn register(L: ?*lua.lua_State) void {
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    if (lua.luaL_loadbuffer(L, LUA_DUMP_SCRIPT.ptr, LUA_DUMP_SCRIPT.len, "@splyra/dump.lua") == lua.LUA_OK) {
        _ = lua.lua_pcall(L, 0, 0, 0);
    }
}
