include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-leigod-acc
PKG_VERSION:=1.0.0
PKG_RELEASE:=1
PKG_LICENSE:=MIT
PKG_MAINTAINER:=ybx77

LUCI_TITLE:=LuCI support for Leigod Accelerator
LUCI_DESCRIPTION:=Chinese LuCI interface for the official Leigod router plugin, \
	with live acceleration status, device list and traffic counters.
LUCI_DEPENDS:=+luci-base +luci-compat
LUCI_PKGARCH:=all

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
