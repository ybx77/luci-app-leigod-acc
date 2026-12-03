local fs = require "nixio.fs"

m = Map("accelerator")
m.title       = "雷神加速器 · APP 绑定"
m.description = "路由器插件需要在手机雷神 App 中绑定后才会下发加速规则。"

local s = m:section(SimpleSection)
s.template = "leigod/bind"

return m
