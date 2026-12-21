include $(TOPDIR)/rules.mk

PKG_NAME:=vless-node-curator
PKG_VERSION:=2.6.2
PKG_RELEASE:=2
PKG_LICENSE:=CLOSED
PKGARCH:=all
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)

include $(INCLUDE_DIR)/package.mk

define Package/vless-node-curator
  SECTION:=net
  CATEGORY:=Network
  TITLE:=xv. VLESS Node Curator R07
  DEPENDS:=+curl +libuci-lua +lua +nftables +ip-full +iw +coreutils +coreutils-timeout +luci-base +luci-compat +luci-app-passwall2 +luci-app-xvcore +xvcore
endef

define Package/vless-node-curator/description
  Production-reconciled Curator 2.6.2 with R07 breaker, topology guard,
  transactional pool rotation and LuCI integration. Installed disabled;
  private router configuration must be restored before activation.
endef

define Package/vless-node-curator/conffiles
/etc/config/vless-node-curator
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./files/* $(PKG_BUILD_DIR)/
endef

define Build/Compile
endef

define Package/vless-node-curator/install
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/etc/init.d/vless-node-curator $(1)/etc/init.d/vless-node-curator
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) $(PKG_BUILD_DIR)/etc/config/vless-node-curator $(1)/etc/config/vless-node-curator
	$(INSTALL_DIR) $(1)/usr/libexec
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usr/libexec/vless-node-curator $(1)/usr/libexec/vless-node-curator
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usr/libexec/vless-node-curator-current-node $(1)/usr/libexec/vless-node-curator-current-node
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usr/libexec/vless-node-curator-policy $(1)/usr/libexec/vless-node-curator-policy
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usr/libexec/vless-node-curator-r07-guard $(1)/usr/libexec/vless-node-curator-r07-guard
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usr/libexec/vless-node-curator-r07-topology $(1)/usr/libexec/vless-node-curator-r07-topology
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usr/libexec/vless-node-curator-reset $(1)/usr/libexec/vless-node-curator-reset
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usr/libexec/vless-node-curator-speed-policy $(1)/usr/libexec/vless-node-curator-speed-policy
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usr/libexec/vless-node-curator-tx $(1)/usr/libexec/vless-node-curator-tx
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/usr/libexec/vless-node-curator-vless-activity $(1)/usr/libexec/vless-node-curator-vless-activity
	$(INSTALL_DIR) $(1)/usr/lib/lua
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/lib/lua/vless_curator_policy.lua $(1)/usr/lib/lua/vless_curator_policy.lua
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/lib/lua/vless_curator_tx.lua $(1)/usr/lib/lua/vless_curator_tx.lua
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/controller
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/lib/lua/luci/controller/vless_node_curator.lua $(1)/usr/lib/lua/luci/controller/vless_node_curator.lua
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/model/cbi/vless-node-curator
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/lib/lua/luci/model/cbi/vless-node-curator/settings.lua $(1)/usr/lib/lua/luci/model/cbi/vless-node-curator/settings.lua
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/view/vless-node-curator
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/lib/lua/luci/view/vless-node-curator/status.htm $(1)/usr/lib/lua/luci/view/vless-node-curator/status.htm
	# sysupgrade keep list: preserve Curator runtime state across
	# config-preserving reflashes; no manual restore needed (R10.2).
	$(INSTALL_DIR) $(1)/lib/upgrade/keep.d
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/lib/upgrade/keep.d/vless-node-curator $(1)/lib/upgrade/keep.d/vless-node-curator
endef

$(eval $(call BuildPackage,vless-node-curator))
