include $(TOPDIR)/rules.mk

PKG_NAME:=xvcore
PKG_VERSION:=1.14.8
PKG_RELEASE:=112
PKG_LICENSE:=GPL-3.0-or-later
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)
RSTRIP:=:

include $(INCLUDE_DIR)/package.mk

define Package/xvcore
  SECTION:=net
  CATEGORY:=Network
  TITLE:=xv. narrow OpenWrt transport core B112
  DEPENDS:=@TARGET_mediatek_filogic
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./files/xvcore $(PKG_BUILD_DIR)/xvcore
endef

define Build/Compile
endef

define Package/xvcore/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/xvcore $(1)/usr/bin/xvcore
endef

$(eval $(call BuildPackage,xvcore))
