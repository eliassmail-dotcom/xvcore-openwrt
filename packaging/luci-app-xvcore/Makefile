include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-xvcore
PKG_VERSION:=0.8
PKG_RELEASE:=2
PKG_LICENSE:=GPL-3.0-or-later
PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-xvcore
  SECTION:=luci
  CATEGORY:=LuCI
  TITLE:=xv. Core settings and rotation integration
  DEPENDS:=+luci-base +luci-compat +libuci-lua +luci-app-passwall2 +xvcore
endef

define Package/luci-app-xvcore/description
  LuCI controls and safe refresh helpers for the xv. sing-box transport core.
endef

define Package/luci-app-xvcore/conffiles
/etc/config/xvcore
endef

define Package/luci-app-xvcore/install
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/controller
	$(INSTALL_DATA) ./luasrc/controller/xvcore.lua $(1)/usr/lib/lua/luci/controller/xvcore.lua
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/model/cbi/xvcore
	$(INSTALL_DATA) ./luasrc/model/cbi/xvcore/settings.lua $(1)/usr/lib/lua/luci/model/cbi/xvcore/settings.lua
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./root/etc/config/xvcore $(1)/etc/config/xvcore
	$(INSTALL_DIR) $(1)/usr/libexec
	$(INSTALL_BIN) ./root/usr/libexec/xvcore-check-probe $(1)/usr/libexec/xvcore-check-probe
	$(INSTALL_BIN) ./root/usr/libexec/xvcore-refresh-rotation $(1)/usr/libexec/xvcore-refresh-rotation
	$(INSTALL_BIN) ./root/usr/libexec/xvcore-verify-rotation-pool $(1)/usr/libexec/xvcore-verify-rotation-pool
endef

$(eval $(call BuildPackage,luci-app-xvcore))
