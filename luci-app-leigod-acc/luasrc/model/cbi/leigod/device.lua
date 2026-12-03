local fs   = require "nixio.fs"
local util = require "luci.util"

m = Map("accelerator")
m.title       = "雷神加速器 · 设备管理"
m.description = "当前在线设备、所属类型与加速状态。设备类型请在手机雷神 App 中调整。"

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local function sh(c) return util.exec(c .. " 2>/dev/null") or "" end

local ACC_INI = "/etc/config/accelerator.ini"

-- [device] 段：MAC去冒号 = 类型数字
local dev_type = {}
if fs.access(ACC_INI) then
    local cur = nil
    for line in io.lines(ACC_INI) do
        line = trim(line)
        if line:sub(1, 1) == "[" then
            cur = line:match("^%[([^%]]+)%]$")
        elseif cur == "device" then
            local k, v = line:match("^([%w]+)%s*=%s*(%S+)")
            if k and #k == 12 then dev_type[k:lower()] = v end
        end
    end
end

-- 被加速的目标 IP（nft set）
local target_ips = {}
local setbody = sh("nft list set inet tproxy_table target_src_ips_Game 2>/dev/null")
local elems = setbody:match("elements%s*=%s*{([^}]*)}")
if elems then
    for ip in elems:gmatch("([%d%.]+)") do target_ips[ip] = true end
end

-- 租约名
local lease = {}
if fs.access("/tmp/dhcp.leases") then
    for line in io.lines("/tmp/dhcp.leases") do
        local exp, mac, ip, name = line:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S*)")
        if mac then lease[mac:lower()] = name end
    end
end

-- ARP（IP / HW type / Flags / MAC / Mask / Device）
local arp = {}
if fs.access("/proc/net/arp") then
    for line in io.lines("/proc/net/arp") do
        local ip, hwtype, flags, mac = line:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
        if ip and ip ~= "IP" and mac and mac ~= "00:00:00:00:00:00" and flags == "0x2" then
            mac = mac:lower()
            if not arp[mac] then arp[mac] = ip end
        end
    end
end

local typemap = {
    ["0"]="未启用", ["1"]="XBox", ["2"]="Switch", ["3"]="PlayStation",
    ["4"]="Steam Deck", ["5"]="Windows", ["6"]="MacBook", ["7"]="Android",
    ["8"]="iPhone", ["9"]="未知", ["20"]="Oculus", ["21"]="HTC Vive", ["22"]="Pico"
}

local function ipkey(ip)
    local a, b, c, d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
    if not a then return 0 end
    return tonumber(a) * 16777216 + tonumber(b) * 65536 + tonumber(c) * 256 + tonumber(d)
end

-- 组装表格行
local rows = {}
for mac, ip in pairs(arp) do
    local raw = mac:gsub(":", "")
    local typ = dev_type[raw]
    local typname = typ and (typemap[typ] or ("类型" .. typ)) or "未登记"
    local known = typ and tonumber(typ) and tonumber(typ) > 0
    local nm = lease[mac]
    if not nm or nm == "" or nm == "*" or nm == "-" then
        nm = known and typname or "未知设备"
    end
    rows[#rows + 1] = {
        ip = ip, mac = mac, name = nm, type = typname,
        accel = target_ips[ip] and true or false,
        known = known, sortkey = ipkey(ip)
    }
end

table.sort(rows, function(a, b) return a.sortkey < b.sortkey end)

local html = {}
html[#html + 1] = '<table class="lg-table"><thead><tr>'
    .. '<th>设备</th><th>IP</th><th>MAC</th><th>类型</th><th>状态</th>'
    .. '</tr></thead><tbody>'

if #rows == 0 then
    html[#html + 1] = '<tr><td colspan="5" class="lg-empty">暂无在线设备</td></tr>'
else
    for _, r in ipairs(rows) do
        html[#html + 1] = string.format(
            '<tr><td>%s</td><td class="lg-mono">%s</td><td class="lg-mono">%s</td>'
            .. '<td>%s</td><td>%s</td></tr>',
            r.name, r.ip, r.mac, r.type,
            r.accel
                and '<span class="lg-badge lg-ok">加速中</span>'
                or (r.known and '<span class="lg-badge lg-mute">待加速</span>'
                    or '<span class="lg-badge lg-mute">未登记</span>'))
    end
end
html[#html + 1] = '</tbody></table>'

local s = m:section(SimpleSection)
s.template = "leigod/table"
s.title = string.format("在线设备（%d 台）", #rows)
s.body = table.concat(html)
s.footer = "改动设备类型请在手机雷神 App 里操作（硬件加速 → 设备）。本页只做展示，不会修改插件配置。"

return m
