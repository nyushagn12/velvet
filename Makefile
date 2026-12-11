export TARGET = iphone:clang:16.5:16.0
export ARCHS = arm64
export THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = Velvet

Velvet_FILES = $(shell find Velvet -name '*.m' -type f)
Velvet_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore UniformTypeIdentifiers
Velvet_LDFLAGS = -lz
# Building on Linux: the host clang's default linker cannot emit Mach-O, so use
# ld64.lld and give it the platform triple it wants explicitly.
ifeq ($(shell uname -s),Linux)
Velvet_LDFLAGS += -fuse-ld=/usr/bin/ld64.lld -Wl,-platform_version,ios,16.0,16.5
endif
Velvet_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter \
	-I$(THEOS_PROJECT_DIR)/Velvet \
	-I$(THEOS_PROJECT_DIR)/Velvet/App \
	-I$(THEOS_PROJECT_DIR)/Velvet/Core \
	-I$(THEOS_PROJECT_DIR)/Velvet/Engines \
	-I$(THEOS_PROJECT_DIR)/Velvet/UI \
	-I$(THEOS_PROJECT_DIR)/Velvet/SelfTest
Velvet_CODESIGN_FLAGS = -Sentitlements.plist
Velvet_INSTALL_PATH = /Applications
Velvet_RESOURCE_DIRS = Resources

include $(THEOS_MAKE_PATH)/application.mk

after-install::
	install.exec "uicache -p /var/jb/Applications/Velvet.app; killall -9 Velvet 2>/dev/null || true"
