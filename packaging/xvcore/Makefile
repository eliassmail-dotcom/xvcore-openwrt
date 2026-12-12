include $(TOPDIR)/rules.mk

PKG_NAME:=xvcore
PKG_VERSION:=1.14.8
PKG_RELEASE:=107
PKG_LICENSE:=GPL-3.0-or-later
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)-$(PKG_VERSION)
include $(INCLUDE_DIR)/package.mk

# Preserve the exact CI-reviewed, already stripped static ARM64 ELF.
RSTRIP:=:

define Package/xvcore
  SECTION:=net
  CATEGORY:=Network
  TITLE:=xv. narrow OpenWrt transport core B107
  DEPENDS:=@TARGET_mediatek_filogic
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Compile
endef

define Package/xvcore/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) ./files/xvcore $(1)/usr/bin/xvcore
endef

$(eval $(call BuildPackage,xvcore))
