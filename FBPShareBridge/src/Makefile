# Builds FBPShareBridge.dylib, which build.py injects into Facebook's
# ShareExtension.appex and into no other bundle.
#
# Not a target of the root Makefile: a second target there would be packaged
# into the .deb, and cyan would then inject this dylib into the main binary as
# well, installing the redirects twice.
#
# NOTHING HERE MAY LINK CydiaSubstrate. It is absent on a sideloaded device,
# and dyld then kills the extension at launch before a line of this runs. So:
# no logos directive in any file listed below, and never FBPNotifyBridge's
# GroupDefaultsMirror.xm. SecRebinds.xm is named .xm but declares no hook, and
# the build checks the result (see `make check` at the foot of this file).
# MobileCoreServices guarantees LSBundleProxy, which Paths.mm reads; the main
# app gets it from CoreServices, an extension does not.

TARGET := iphone:clang:latest:15.1
ARCHS  := arm64

# Pinned to the empty (rootfull) scheme regardless of the environment: this
# dylib is only ever loaded from inside a re-signed .ipa.
THEOS_PACKAGE_SCHEME :=
THEOS ?= $(HOME)/theos

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = FBPShareBridge

# Paths.mm is shared with the main tweak on purpose: the app and this process
# must choose the SAME App Group, or each writes where the other never reads.
FBPShareBridge_FILES = \
	FBPShareBridge.mm \
	../../src/PluginsInject/Paths.mm \
	../../src/PluginsInject/SecRebinds.xm \
	../../src/Core/fishhook/fishhook.c

# Diagnostic builds also write into the shared trace file the app's
# Settings page exports, so this process can be read without a Mac attached.
ifeq ($(FBP_DIAG),1)
FBPShareBridge_FILES += ../../src/Core/FBPTrace.m
FBPShareBridge_CFLAGS = -DFBP_DIAG=1
endif

FBPShareBridge_CFLAGS += -fobjc-arc -Wno-deprecated-declarations -I../../src/PluginsInject -DFBP_SHARE_BRIDGE=1
FBPShareBridge_FRAMEWORKS = Foundation Security MobileCoreServices UIKit
FBPShareBridge_INSTALL_PATH = /Applications/Facebook.app/PlugIns/ShareExtension.appex

include $(THEOS_MAKE_PATH)/library.mk

# The one thing that must never regress: a Substrate dependency here is a
# crash at launch, not a missing feature.
check: all
	@if otool -L "$(THEOS_OBJ_DIR)/FBPShareBridge.dylib" | grep -qi substrate; then \
		echo "FBPShareBridge links CydiaSubstrate — it would kill the extension"; \
		exit 1; \
	fi
	@echo "FBPShareBridge: no Substrate dependency"
.PHONY: check
