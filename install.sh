#!/bin/sh
# LuCI 中文界面 for 雷神加速器 (Leigod) 路由器插件
#
# 用法: 在路由器上执行
#   sh install.sh
#
# 只安装界面层，不改动官方插件的后端程序和配置。

set -e

BASE="$(cd "$(dirname "$0")" && pwd)"
SRC="$BASE/luci-app-leigod-acc/luasrc"

LUCI_CTRL="/usr/lib/lua/luci/controller"
LUCI_CBI="/usr/lib/lua/luci/model/cbi"
LUCI_VIEW="/usr/lib/lua/luci/view"

BAK="/root/leigod-ui-backup-$(date +%Y%m%d-%H%M)"

echo "==> 备份现有界面到 $BAK"
mkdir -p "$BAK"
[ -f "$LUCI_CTRL/acc.lua" ] && cp -a "$LUCI_CTRL/acc.lua" "$BAK/" 2>/dev/null || true
[ -d "$LUCI_CBI/leigod" ] && cp -a "$LUCI_CBI/leigod" "$BAK/" 2>/dev/null || true
[ -d "$LUCI_VIEW/leigod" ] && cp -a "$LUCI_VIEW/leigod" "$BAK/" 2>/dev/null || true

echo "==> 安装界面文件"
mkdir -p "$LUCI_CTRL" "$LUCI_CBI" "$LUCI_VIEW"
cp -a "$SRC/controller/acc.lua" "$LUCI_CTRL/"
rm -rf "$LUCI_CBI/leigod" "$LUCI_VIEW/leigod"
cp -a "$SRC/model/cbi/leigod" "$LUCI_CBI/"
cp -a "$SRC/view/leigod" "$LUCI_VIEW/"

chmod 644 "$LUCI_CTRL/acc.lua"
find "$LUCI_CBI/leigod" -name '*.lua' -exec chmod 644 {} \;
find "$LUCI_VIEW/leigod" -name '*.htm' -exec chmod 644 {} \;

echo "==> 清理 LuCI 缓存"
rm -f /tmp/luci-indexcache* 2>/dev/null || true

echo "==> 重启 LuCI 服务"
/etc/init.d/rpcd restart 2>/dev/null || true
/etc/init.d/uhttpd restart 2>/dev/null || true

echo ""
echo "安装完成。"
echo "  后台位置：服务 → 雷神加速器"
echo "  备份位置：$BAK"
echo ""
echo "卸载："
echo "  rm -f $LUCI_CTRL/acc.lua"
echo "  rm -rf $LUCI_CBI/leigod $LUCI_VIEW/leigod"
echo "  rm -f /tmp/luci-indexcache*; /etc/init.d/rpcd restart; /etc/init.d/uhttpd restart"
