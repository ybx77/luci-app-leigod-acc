# luci-app-leigod-acc

雷神加速器（Leigod）路由器插件的**中文 LuCI 管理界面**。

为 OpenWrt / iStoreOS 提供原生后台页面，替代只能靠手机 App 操作的体验。

> 本仓库**只包含界面代码**。雷神加速器的后端程序、加速规则与专线服务由雷神官方提供，版权归雷神（武汉）网络技术有限公司所有。

## 功能

- **服务控制** — 启动/停止/重启加速服务，查看进程、运行时长、版本、开机自启状态
- **实时状态面板** — 每 5 秒自动刷新
  - 当前是否在加速
  - 加速区域（香港/日本/韩国…）
  - 加速节点延迟（分级显示：<60ms 优秀 / 60–120ms 一般 / >120ms 较差）
  - 加速对象（哪几台设备的流量正被转发）
  - 累计流量与包数
  - tproxy 规则条数与目标设备数
- **设备管理** — 列出在线设备（IP / MAC / 类型），标记哪台正在加速
- **APP 绑定** — 手机绑定步骤与排障说明
- **加速公告** — 原理说明与常见问题

## 界面预览

```
服务 → 雷神加速器
├── 服务控制   实时状态 + 启停按钮
├── 设备管理   在线设备表格
├── APP 绑定   手机绑定向导
└── 加速公告   说明与 FAQ
```

## 前置条件

必须先安装雷神官方路由器插件（本界面只是它的管理前端）：

```sh
cd /tmp
sh -c "$(curl -fsSL http://119.3.40.126/router_plugin_new/plugin_install.sh)"
```

然后在手机雷神 App 里完成绑定：**硬件加速 → 安装路由器插件**。

## 安装

```sh
git clone https://github.com/ybx77/luci-app-leigod-acc.git
cd luci-app-leigod-acc
sh install.sh
```

安装完成后打开 **服务 → 雷神加速器**。

脚本会先把已有界面备份到 `/root/leigod-ui-backup-<时间戳>/`，随时可以回退。

### 手动安装

把 `luci-app-leigod-acc/luasrc/` 下的内容分别拷贝到：

| 源 | 目标 |
|---|---|
| `luasrc/controller/acc.lua` | `/usr/lib/lua/luci/controller/` |
| `luasrc/model/cbi/leigod/` | `/usr/lib/lua/luci/model/cbi/` |
| `luasrc/view/leigod/` | `/usr/lib/lua/luci/view/` |

然后：

```sh
rm -f /tmp/luci-indexcache*
/etc/init.d/rpcd restart
/etc/init.d/uhttpd restart
```

## 卸载

```sh
rm -f  /usr/lib/lua/luci/controller/acc.lua
rm -rf /usr/lib/lua/luci/model/cbi/leigod
rm -rf /usr/lib/lua/luci/view/leigod
rm -f  /tmp/luci-indexcache*
/etc/init.d/rpcd restart
/etc/init.d/uhttpd restart
```

卸载界面**不会**影响官方后端插件，加速功能照常工作。

## 兼容性

| 项目 | 说明 |
|---|---|
| 系统 | OpenWrt 21.02+ / iStoreOS 22.03+ |
| LuCI | 需要 `luci-compat` + `luci-lua-runtime`（现代 LuCI 也支持 Lua 应用） |
| 架构 | 无限制（纯 Lua + HTML） |
| 后端 | 雷神官方路由插件 1.2.2.x |

## 已知问题与解决

### 加速规则恒为 0

若路由器只有 `iptables-nft`（而不是真正 iptables），插件调用 TPROXY 会失败：

```
insert iptables rule failed ... -j TPROXY --tproxy-mark
```

**解决**：把后端切换为 nftables。

```sh
cat > /etc/config/acc_firewall.ini <<EOF
[firewall]
backend=nftables
mode=tproxy
tproxy_ip=<路由器本机 IP>
EOF
```

并补充 tproxy 必需的策略路由（启动时自动执行）：

```sh
cat > /etc/leigod-tproxy-route.sh <<'EOF'
#!/bin/sh
ip rule add fwmark 0x99/0x99 lookup 100 2>/dev/null
ip route add local 0.0.0.0/0 dev lo table 100 2>/dev/null
EOF
chmod +x /etc/leigod-tproxy-route.sh
```

再把 `/etc/leigod-tproxy-route.sh` 加到 `/etc/init.d/acc` 的 `start_service()` 开头。

### 显示「待命中」但规则为 0

绑定账号 **不等于** 有加速规则。需要在手机 App 里选中游戏并点「开始加速」，规则才会下发。

### 设备列表为空

界面读取 `/proc/net/arp`，若设备未与路由器通信过则不会出现。让设备访问一下网络即可。

## 说明

- 加速规则要等手机 App 触发后才下发，这是雷神服务端的行为，非界面问题
- 「加速游戏」一栏为空是正常的：雷神服务端下发的配置里 `name` 字段就是空
- 累计流量取自 nft 规则计数器，重启服务后归零

## 协议

MIT（仅限本仓库的界面代码）
