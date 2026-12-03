m = Map("accelerator")
m.title       = "雷神加速器 · 加速公告"
m.description = "使用说明与常见问题。"

local s = m:section(SimpleSection)
s.template = "leigod/notice"

return m
