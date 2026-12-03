local fs   = require "nixio.fs"
local util = require "luci.util"
local uci  = require "luci.model.uci".cursor()

m = Map("accelerator")
m.title       = "雷神加速器 · 服务控制"
m.description = "雷神专线路由器插件：查看运行状态、启停服务、查看已连接设备。"

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local function sh(c) return util.exec(c .. " 2>/dev/null") or "" end

local FW_INI  = "/etc/config/acc_firewall.ini"
local VER_INI = "/etc/config/acc_version.ini"
local ACC_INI = "/etc/config/accelerator.ini"

local function ini_get(path, section, key)
    if not fs.access(path) then return "-" end
    local cur, val = nil, nil
    for line in io.lines(path) do
        line = trim(line)
        if line ~= "" and line:sub(1,1) ~= "#" and line:sub(1,1) ~= ";" then
            local sec = line:match("^%[([^%]]+)%]$")
            if sec then cur = sec
            else
                local k, v = line:match("^([%w_%-%.]+)%s*=%s*(.*)$")
                if k and cur == section and k == key then
                    val = trim(v):gsub('^"(.*)"$', "%1")
                end
            end
        end
    end
    return val or "-"
end

-- 运行状态概览（服务端渲染，进页面即可见）
local running = #sh("ps w | grep -F 'acc-gw.router' | grep -v grep") > 0
local enabled = fs.access("/etc/rc.d/S50acc") and true or false
local version = ini_get(VER_INI, "info", "version")
local mode    = ini_get(FW_INI, "firewall", "mode")
local backend = ini_get(FW_INI, "firewall", "backend")
local token   = ini_get(ACC_INI, "base", "token")
local uid     = ini_get(ACC_INI, "base", "user_id")

local status_sec = m:section(SimpleSection)
status_sec.template = "leigod/status"

local s = m:section(TypedSection, "system", "服务开关")
s.addremove = false
s.anonymous = true

enable = s:option(Flag, "enabled", "开机自启",
    "打开后路由器重启时自动运行雷神加速服务")
enable.default = 1
enable.rmempty = false

schedule_enabled = s:option(Flag, "schedule_enabled", "定时暂停",
    "到点自动暂停加速（节省时长），仅在绑定了账号后有效")
schedule_enabled.default = 0
schedule_enabled.rmempty = false

pause_time = s:option(Value, "pause_time", "暂停时间", "格式 HH:MM，例如 01:00")
pause_time.default = "01:00"
pause_time:depends("schedule_enabled", 1)
pause_time.rmempty = true

username = s:option(Value, "username", "雷神账号（手机号）")
username:depends("schedule_enabled", 1)
username.rmempty = true

password = s:option(Value, "password", "雷神密码")
password.password = true
password:depends("schedule_enabled", 1)
password.rmempty = true

return m
