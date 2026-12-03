module("luci.controller.acc", package.seeall)

local util = require "luci.util"
local fs   = require "nixio.fs"

local ACC_DIR      = "/usr/sbin/leigod"
local BIN          = "/usr/sbin/leigod/acc-gw.router.amd64"
local FW_INI       = "/etc/config/acc_firewall.ini"
local VER_INI      = "/etc/config/acc_version.ini"
local ACC_INI      = "/etc/config/accelerator.ini"
local INIT         = "/etc/init.d/acc"

local function sh(cmd)
    local out = util.exec(cmd .. " 2>/dev/null")
    return out or ""
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- 读取 ini 风格配置（[section] / key=value）
local function ini_get(path, section, key)
    if not fs.access(path) then return nil end
    local cur, val = nil, nil
    for line in io.lines(path) do
        line = trim(line)
        if line ~= "" and line:sub(1, 1) ~= "#" and line:sub(1, 1) ~= ";" then
            local sec = line:match("^%[([^%]]+)%]$")
            if sec then
                cur = sec
            else
                local k, v = line:match("^([%w_%-%.]+)%s*=%s*(.*)$")
                if k and cur == section and k == key then
                    v = trim(v)
                    v = v:gsub('^"(.*)"$', "%1")
                    val = v
                end
            end
        end
    end
    return val
end

local function ini_all(path, section)
    local res = {}
    if not fs.access(path) then return res end
    local cur = nil
    for line in io.lines(path) do
        line = trim(line)
        if line ~= "" and line:sub(1, 1) ~= "#" and line:sub(1, 1) ~= ";" then
            local sec = line:match("^%[([^%]]+)%]$")
            if sec then
                cur = sec
            else
                local k, v = line:match("^([%w_%-%.]+)%s*=%s*(.*)$")
                if k and cur == section then
                    v = trim(v):gsub('^"(.*)"$', "%1")
                    res[k] = v
                end
            end
        end
    end
    return res
end

local function pids()
    local out = sh("ps w | grep -F 'acc-gw.router' | grep -v grep")
    local list = {}
    for line in out:gmatch("[^\n]+") do
        local pid = line:match("^%s*(%d+)")
        local role = line:match("%-r%s+(%w+)")
        if pid then
            list[#list + 1] = { pid = pid, role = role or "?" }
        end
    end
    return list
end

local function port_listening(port)
    local out = sh("netstat -lnt 2>/dev/null | grep -F ':" .. port .. " '")
    return out ~= ""
end

local function uptime_of(pid)
    if not pid or not fs.access("/proc/" .. pid .. "/stat") then return 0 end
    local uptime = tonumber(sh("cut -d. -f1 /proc/uptime")) or 0
    local stat = sh("cat /proc/" .. pid .. "/stat")
    local starttime = tonumber(stat:match("^%d+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+(%d+)"))
    if not starttime then return 0 end
    local hz = tonumber(sh("getconf CLK_TCK")) or 100
    return math.floor((uptime - starttime / hz))
end

local function fmt_dur(sec)
    sec = tonumber(sec) or 0
    if sec <= 0 then return "-" end
    local d = math.floor(sec / 86400)
    local h = math.floor((sec % 86400) / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    if d > 0 then return string.format("%d天%d小时", d, h) end
    if h > 0 then return string.format("%d小时%d分", h, m) end
    if m > 0 then return string.format("%d分%d秒", m, s) end
    return string.format("%d秒", s)
end

-- 解析加速详情：从 acc_core_conf.json + 引擎日志取真实数据
local function acc_details()
    local d = {
        mode     = "-",
        game_area = "",
        game_name = "",
        game_id  = "",
        running  = false,
        devices  = {},
        nodes    = {},
        best_ping = nil,
        ipset_target = 0,
        rule_count = 0,
        target_ips = {},
        pkt = 0,
        bytes = 0,
        flow_up = 0,
        flow_down = 0,
        last_seen = "",
        engine_log = false
    }

    -- 1) 核心配置：加速开关、目标设备
    local CORE = "/tmp/acc/acc_core_conf.json"
    if fs.access(CORE) then
        local raw = fs.readfile(CORE) or ""
        local ok, J = pcall(require, "luci.model.cbi.leigod.json")
        local obj
        if ok and J then obj = J.decode(raw) end
        if obj then
            local m = tonumber(obj.acc_mode)
            if m == 1 then d.mode = "tproxy"
            elseif m == 2 then d.mode = "tproxy"   -- 官方枚举 2 亦为 tproxy（见日志 unknow acc mode:2）
            elseif m == 3 then d.mode = "tun"
            else d.mode = tostring(obj.acc_mode or "-") end
            if type(obj.acceleration) == "table" then
                for _, a in ipairs(obj.acceleration) do
                    if type(a) == "table" then
                        for kind, v in pairs(a) do
                            if type(v) == "table" then
                                d.devices[#d.devices + 1] = {
                                    ip   = v.device_ip or "",
                                    mac  = v.device_mac or "",
                                    type = kind,
                                    state = tonumber(v.state) or 0,
                                    area = v.game_area or "",
                                    name = v.name ~= "" and v.name or ""
                                }
                                if v.game_area and v.game_area ~= "" then
                                    d.game_area = v.game_area
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 4) 引擎日志：最近一次加速配置（区域、节点 ping）
    local LOG = "/tmp/acc/log/acc_Game.log"
    if fs.access(LOG) then
        d.engine_log = true
        local out = sh("tail -c 200000 " .. LOG .. " 2>/dev/null | grep -o '\"area\":\"[a-zA-Z]*\"' | tail -1")
        local area = out:match('"area":"([a-zA-Z]+)"')
        if area and area ~= "" then d.game_area = d.game_area ~= "" and d.game_area or area end

        -- 最近一次节点 ping：定位最后一个含 allNode 的行再取数值
        local ln = trim(sh("grep -n allNode " .. LOG .. " 2>/dev/null | tail -1 | cut -d: -f1"))
        local pings = ""
        if ln ~= "" and tonumber(ln) then
            pings = sh("sed -n '" .. ln .. "p' " .. LOG .. " 2>/dev/null | grep -o '\"ping\":[0-9]*'")
        end
        if pings == "" then
            -- 回退：扫最后 1MB
            pings = sh("tail -c 1048576 " .. LOG .. " 2>/dev/null | grep -o '\"ping\":[0-9]*'")
        end

        local best
        for p in pings:gmatch("%d+") do
            local n = tonumber(p)
            if n and n > 0 and (not best or n < best) then best = n end
        end
        if best then d.best_ping = best end

        -- 兜底：直接 ping 当前加速配置里的节点 IP（日志被清时也能测到）
        if not d.best_ping then
            local core = fs.readfile("/tmp/acc/acc_core_conf.json") or ""
            local node = core:match("@([%d%.]+):%d+")
            if node and node ~= "" then
                local r = sh("ping -c 2 -W 2 " .. node
                    .. " 2>/dev/null | grep -o 'time=[0-9.]*' | head -1")
                local ms = r:match("time=([%d%.]+)")
                if ms then d.best_ping = math.floor(tonumber(ms) + 0.5) end
            end
        end

        -- 状态
        if sh("tail -c 200000 " .. LOG .. " 2>/dev/null | grep -o '\"state\":[0-9]*' | tail -1"):match('"state":(%d+)') then
            local st = tonumber(sh("tail -c 200000 " .. LOG .. " 2>/dev/null | grep -o '\"state\":[0-9]*' | tail -1"):match("%d+"))
            d.state = st
        end

        -- 最后活动时间
        d.last_seen = trim(sh("tail -1 " .. LOG .. " 2>/dev/null | cut -c1-19"))
    end

    -- 3) 加速是否真的在跑：进程 + tproxy 规则
    --    nft 后端建的是 table inet tproxy_table，目标设备在 set target_src_ips_Game
    local nft_tab = sh("nft list tables 2>/dev/null | grep -c 'tproxy_table'")
    d.nft_table = (tonumber(trim(nft_tab)) or 0) > 0

    if d.nft_table then
        local body = sh("nft list table inet tproxy_table 2>/dev/null")

        -- 目标设备集合
        local setbody = sh("nft list set inet tproxy_table target_src_ips_Game 2>/dev/null")
        local elems = setbody:match("elements%s*=%s*{([^}]*)}")
        if elems then
            for ip in elems:gmatch("([%d%.]+)") do
                d.target_ips[#d.target_ips + 1] = ip
                d.ipset_target = d.ipset_target + 1
            end
        end

        -- tproxy 规则的流量计数（累加所有 tproxy 行）
        local pk, by = 0, 0
        for line in body:gmatch("[^\n]+") do
            if line:match("tproxy") and line:match("counter") then
                local p = line:match("counter packets (%d+) bytes (%d+)")
                if p then
                    pk = pk + tonumber(p)
                end
                local b = line:match("counter packets %d+ bytes (%d+)")
                if b then by = by + tonumber(b) end
                d.rule_count = d.rule_count + 1
            end
        end
        d.pkt = pk
        d.bytes = by
    else
        -- iptables 后端回退
        d.rule_count = tonumber(trim(sh("iptables -t mangle -S GAMEACC 2>/dev/null | grep -c '^-A'"))) or 0
        for name in (sh("ipset list -n 2>/dev/null")):gmatch("[^\n]+") do
            name = trim(name)
            if name ~= "" and name:match("target") then
                local n = sh("ipset list " .. name .. " 2>/dev/null | grep -c '^[0-9]'")
                d.ipset_target = d.ipset_target + (tonumber(trim(n)) or 0)
            end
        end
    end

    -- 5) 加速判定：有规则 + 真有流量经过
    d.running = (#pids() > 0) and (d.rule_count > 0) and (d.ipset_target > 0)

    return d
end

local function accelerated_devices()
    local res = {}
    -- 官方插件把设备类型写在 accelerator.ini 的 [device] 段：MAC去冒号 = 类型数字
    local devs = ini_all(ACC_INI, "device")
    for mac, typ in pairs(devs) do
        if #mac == 12 and mac:match("^%x+$") then
            local m = mac:lower():gsub("(%x%x)(%x%x)(%x%x)(%x%x)(%x%x)(%x%x)",
                "%1:%2:%3:%4:%5:%6")
            res[m] = typ
        end
    end
    return res
end

local function arp_devices()
    local list = {}
    if not fs.access("/proc/net/arp") then return list end
    for line in io.lines("/proc/net/arp") do
        -- 字段顺序：IP / HW type / Flags / HW address / Mask / Device
        local ip, hwtype, flags, mac = line:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
        if ip and ip ~= "IP" and mac and mac ~= "00:00:00:00:00:00"
            and (flags == "0x2") then
            list[#list + 1] = { ip = ip, mac = mac:lower() }
        end
    end
    return list
end

local function leases()
    local map = {}
    if fs.access("/tmp/dhcp.leases") then
        for line in io.lines("/tmp/dhcp.leases") do
            local exp, mac, ip, name = line:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S*)")
            if mac then
                map[mac:lower()] = { ip = ip, name = (name ~= "" and name or ip) }
            end
        end
    end
    return map
end

function index()
    local e = entry({ "admin", "services", "acc" }, alias("admin", "services", "acc", "service"), "雷神加速器", 50)
    e.dependent = false

    entry({ "admin", "services", "acc", "service" }, cbi("leigod/service"), "服务控制", 10)
    entry({ "admin", "services", "acc", "device" },  cbi("leigod/device"),  "设备管理", 20)
    entry({ "admin", "services", "acc", "app" },     cbi("leigod/app"),     "APP 绑定", 30)
    entry({ "admin", "services", "acc", "notice" },  cbi("leigod/notice"),  "加速公告", 40)

    entry({ "admin", "services", "acc", "status" }, call("action_status")).leaf = true
    entry({ "admin", "services", "acc", "ctl" },    call("action_ctl")).leaf = true
end

function action_ctl()
    local what = luci.http.formvalue("do") or ""
    local out = ""
    if what == "start" then
        out = sh(INIT .. " enable; " .. INIT .. " start")
    elseif what == "stop" then
        out = sh(INIT .. " stop")
    elseif what == "restart" then
        out = sh(INIT .. " restart")
    elseif what == "disable" then
        out = sh(INIT .. " stop; " .. INIT .. " disable")
    else
        out = "unknown action"
    end
    luci.http.prepare_content("application/json")
    luci.http.write_json({ ok = (what ~= ""), action = what, output = trim(out) })
end

function action_status()
    local procs = pids()
    local main_pid, roles = nil, {}
    for _, p in ipairs(procs) do
        roles[#roles + 1] = p.role .. "(" .. p.pid .. ")"
        if p.role == "web" then main_pid = p.pid end
    end
    main_pid = main_pid or (procs[1] and procs[1].pid)

    local ver    = ini_get(VER_INI, "info", "version") or "-"
    local mode   = ini_get(FW_INI, "firewall", "mode") or "-"
    local back   = ini_get(FW_INI, "firewall", "backend") or "-"
    local tproxy = ini_get(FW_INI, "firewall", "tproxy_ip") or "-"
    local token  = ini_get(ACC_INI, "base", "token") or ""
    local uid    = ini_get(ACC_INI, "base", "user_id") or ""

    local en = fs.access("/etc/rc.d/S50acc") or fs.access("/etc/rc.d/S99acc") or false
    -- 规则统计：nftables 与 iptables 两种后端都要能读到
    local backend_now = ini_get(FW_INI, "firewall", "backend") or ""
    local acc_rules, nat_rules

    if backend_now == "nftables" then
        -- 统计插件自建的 nft 表/链里的 tproxy 与 dnat 规则
        acc_rules = tonumber(trim(
            sh("nft list ruleset 2>/dev/null | grep -cE 'tproxy (ip|ip6)? ?to'"))) or 0
        nat_rules = tonumber(trim(
            sh("nft list ruleset 2>/dev/null | grep -cE 'dnat (ip|ip6)? ?to'"))) or 0
    else
        acc_rules = tonumber(trim(
            sh("iptables -t mangle -S GAMEACC 2>/dev/null | grep -c '^-A'"))) or 0
        nat_rules = tonumber(trim(
            sh("iptables -t nat -S GAMEACC 2>/dev/null | grep -c '^-A'"))) or 0
    end

    -- 已登记设备
    local dev_conf = accelerated_devices()
    local lease = leases()
    local arp = arp_devices()
    local seen, devlist = {}, {}
    for _, d in ipairs(arp) do
        local mac = d.mac
        if not seen[mac] and not mac:match("^ff:ff") then
            seen[mac] = true
            local nm = (lease[mac] and lease[mac].name) or "-"
            local typ = dev_conf[mac] or ""
            local typname = "未登记"
            if typ ~= "" then
                local map = {
                    ["1"]="XBox", ["2"]="Switch", ["3"]="PlayStation",
                    ["4"]="Steam Deck", ["5"]="Windows", ["6"]="MacBook",
                    ["7"]="Android", ["8"]="iPhone", ["20"]="Oculus",
                    ["21"]="HTC Vive", ["22"]="Pico", ["9"]="未知",
                    ["0"]="未启用"
                }
                typname = map[tostring(typ)] or ("类型" .. tostring(typ))
            end
            devlist[#devlist + 1] = {
                mac = mac, ip = d.ip, name = nm,
                type = typname, enabled = (typ ~= "" and typ ~= "0")
            }
        end
    end

    local active = 0
    for _, d in ipairs(devlist) do
        if d.enabled then active = active + 1 end
    end

    -- 手工拼 JSON，保证 devices 恒为数组
    local up = uptime_of(main_pid)

    local function jstr(s)
        s = tostring(s == nil and "" or s)
        s = s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n'):gsub('\r', ''):gsub('\t', ' ')
        return '"' .. s .. '"'
    end
    local function jbool(b) return b and "true" or "false" end

    local devparts = {}
    for _, d in ipairs(devlist) do
        devparts[#devparts + 1] = "{"
            .. '"name":' .. jstr(d.name) .. ","
            .. '"ip":' .. jstr(d.ip) .. ","
            .. '"mac":' .. jstr(d.mac) .. ","
            .. '"type":' .. jstr(d.type) .. ","
            .. '"enabled":' .. jbool(d.enabled)
            .. "}"
    end

    -- 加速详情
    local det = acc_details()
    local detdev = {}
    for _, x in ipairs(det.devices) do
        detdev[#detdev + 1] = "{"
            .. '"ip":'   .. jstr(x.ip) .. ","
            .. '"mac":'  .. jstr(x.mac) .. ","
            .. '"type":' .. jstr(x.type) .. ","
            .. '"area":' .. jstr(x.area) .. ","
            .. '"name":' .. jstr(x.name) .. ","
            .. '"state":'.. tostring(x.state)
            .. "}"
    end
    local area_names = {
        hk = "香港", jp = "日本", kr = "韩国", tw = "台湾", sg = "新加坡",
        us = "美国", eu = "欧洲", de = "德国", ru = "俄罗斯", tr = "土耳其",
        cn = "中国大陆", global = "全球", asia = "亚洲", sea = "东南亚",
        au = "澳大利亚", br = "巴西", ind = "印度", mc = "澳门", ph = "菲律宾",
        idn = "印度尼西亚", my = "马来西亚", vn = "越南", th = "泰国"
    }
    local area_label = area_names[det.game_area] or det.game_area

    local acc_json = "{"
        .. '"accel_on":'      .. jbool(det.running) .. ","
        .. '"engine_mode":'   .. jstr(det.mode) .. ","
        .. '"area":'          .. jstr(area_label) .. ","
        .. '"area_code":'     .. jstr(det.game_area) .. ","
        .. '"game_name":'     .. jstr(det.game_name) .. ","
        .. '"best_ping":'     .. (det.best_ping and tostring(det.best_ping) or "null") .. ","
        .. '"ipset_target":'  .. tostring(det.ipset_target) .. ","
        .. '"rule_count":'    .. tostring(det.rule_count) .. ","
        .. '"pkt":'           .. tostring(det.pkt) .. ","
        .. '"bytes":'         .. tostring(det.bytes) .. ","
        .. '"target_ips":'    .. '"' .. table.concat(det.target_ips, ",") .. '",'
        .. '"last_seen":'     .. jstr(det.last_seen) .. ","
        .. '"targets":['      .. table.concat(detdev, ",") .. "]"
        .. "}"

    local body = "{"
        .. '"running":'     .. jbool(#procs > 0) .. ","
        .. '"pids":'        .. jstr(table.concat(roles, " ")) .. ","
        .. '"main_pid":'    .. jstr(main_pid or "") .. ","
        .. '"uptime":'      .. jstr(fmt_dur(up)) .. ","
        .. '"uptime_sec":'  .. tostring(up) .. ","
        .. '"version":'     .. jstr(ver) .. ","
        .. '"mode":'        .. jstr(mode) .. ","
        .. '"backend":'     .. jstr(back) .. ","
        .. '"tproxy_ip":'   .. jstr(tproxy) .. ","
        .. '"autostart":'   .. jbool(en) .. ","
        .. '"bound":'       .. jbool(token ~= "") .. ","
        .. '"user_id":'     .. jstr(uid) .. ","
        .. '"port5588":'    .. jbool(port_listening("5588")) .. ","
        .. '"port10001":'   .. jbool(port_listening("10001")) .. ","
        .. '"rules_mangle":'.. tostring(acc_rules) .. ","
        .. '"rules_nat":'   .. tostring(nat_rules) .. ","
        .. '"devices":['    .. table.concat(devparts, ",") .. "],"
        .. '"device_count":'.. tostring(#devlist) .. ","
        .. '"active_count":'.. tostring(active) .. ","
        .. '"acc":' .. acc_json
        .. "}"

    luci.http.prepare_content("application/json")
    luci.http.write(body)
end
