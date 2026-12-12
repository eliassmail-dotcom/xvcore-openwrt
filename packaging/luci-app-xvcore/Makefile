include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-xvcore
PKG_VERSION:=0.8
PKG_RELEASE:=1
LUCI_TITLE:=xv. transport settings and rotation helpers
LUCI_PKGARCH:=all
LUCI_DEPENDS:=+luci-app-passwall2 +luci-compat +libuci-lua +xvcore

define Package/$(PKG_NAME)/conffiles
/etc/config/xvcore
endef

include $(TOPDIR)/feeds/luci/luci.mk
