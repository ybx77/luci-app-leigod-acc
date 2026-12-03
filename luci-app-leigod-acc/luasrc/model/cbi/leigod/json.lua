-- 极简 JSON 解码器（够用即可，用于解析 acc_core_conf.json）
local M = {}

local function skip_ws(s, i)
    while i <= #s do
        local c = s:sub(i, i)
        if c == " " or c == "\t" or c == "\n" or c == "\r" then i = i + 1
        else break end
    end
    return i
end

local function parse_value(s, i)

    i = skip_ws(s, i)
    local c = s:sub(i, i)

    if c == "{" then
        local obj, key = {}, nil
        i = i + 1
        i = skip_ws(s, i)
        if s:sub(i, i) == "}" then return obj, i + 1 end
        while i <= #s do
            i = skip_ws(s, i)
            if s:sub(i, i) ~= '"' then return nil, i end
            local k, ni = parse_value(s, i)
            i = skip_ws(s, ni)
            if s:sub(i, i) ~= ":" then return nil, i end
            local v, nv = parse_value(s, i + 1)
            obj[k] = v
            i = skip_ws(s, nv)
            local ch = s:sub(i, i)
            if ch == "," then i = i + 1
            elseif ch == "}" then return obj, i + 1
            else return nil, i end
        end
        return nil, i

    elseif c == "[" then
        local arr = {}
        i = i + 1
        i = skip_ws(s, i)
        if s:sub(i, i) == "]" then return arr, i + 1 end
        while i <= #s do
            local v, ni = parse_value(s, i)
            arr[#arr + 1] = v
            i = skip_ws(s, ni)
            local ch = s:sub(i, i)
            if ch == "," then i = i + 1
            elseif ch == "]" then return arr, i + 1
            else return nil, i end
        end
        return nil, i

    elseif c == '"' then
        local out = {}
        i = i + 1
        while i <= #s do
            local ch = s:sub(i, i)
            if ch == '"' then return table.concat(out), i + 1
            elseif ch == "\\" then
                local nx = s:sub(i + 1, i + 1)
                if nx == "n" then out[#out + 1] = "\n"
                elseif nx == "t" then out[#out + 1] = "\t"
                elseif nx == "r" then out[#out + 1] = "\r"
                elseif nx == "b" then out[#out + 1] = "\b"
                elseif nx == "f" then out[#out + 1] = "\f"
                elseif nx == "u" then
                    local hex = s:sub(i + 2, i + 5)
                    local n = tonumber(hex, 16)
                    if n then
                        if n < 128 then out[#out + 1] = string.char(n)
                        elseif n < 2048 then
                            out[#out + 1] = string.char(192 + math.floor(n / 64), 128 + n % 64)
                        else
                            out[#out + 1] = string.char(
                                224 + math.floor(n / 4096),
                                128 + math.floor(n / 64) % 64,
                                128 + n % 64)
                        end
                    end
                    i = i + 4
                else out[#out + 1] = nx end
                i = i + 2
            else
                out[#out + 1] = ch
                i = i + 1
            end
        end
        return nil, i

    elseif s:sub(i, i + 3) == "true" then return true, i + 4
    elseif s:sub(i, i + 4) == "false" then return false, i + 5
    elseif s:sub(i, i + 3) == "null" then return nil, i + 4
    else
        local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
        if num and #num > 0 then
            return tonumber(num), i + #num
        end
        return nil, i
    end
end

function M.decode(s)
    if type(s) ~= "string" or #s == 0 then return nil end
    local ok, v = pcall(function() return (parse_value(s, 1)) end)
    if ok and type(v) == "table" then return v end
    return nil
end

return M
