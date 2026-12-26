# Builds FBPNotifyBridge.dylib — the slim sideload-compat shim that build.py
# injects into Facebook's NotificationServiceExtension.appex.
#
# Deliberately NOT a target of the root Makefile: a second target there would be
# packaged into the .deb, and cyan would then inject this dylib into the main
# binary as well, installing the NSFileManager / NSUserDefaults redirects twice.
# build.py builds it on its own with `make -C`, the same way the Safari web
# extension under OpenInFacebookSafariExtension/*/Makefile is built.
#
# It links Foundation, Security and MobileCoreServices only — no UIKit, no
# settings / toast / font / feature code — so it stays small enough for an NSE's
# ~24 MB memory limit. MobileCoreServices is there to guarantee LSBundleProxy
# (used by Paths.mm) is loaded; the main app gets it for free because Facebook
# itself links CoreServices, an extension does not.

TARGET := iphone:clang:latest:15.1
ARCHS  := arm64

# Pinned to the empty (rootfull) scheme regardless of the environment: this dylib
# is only ever loaded from inside a re-signed .ipa, where the rootless
# loader-path indirection does not apply. A makefile assignment overrides an
# inherited THEOS_PACKAGE_SCHEME.
THEOS_PACKAGE_SCHEME :=
THEOS ?= $(HOME)/theos

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = FBPNotifyBridge

# Shared with the main tweak — same sources, so the container mapping and the
# keychain access-group probe cannot drift between the two processes.
FBPNotifyBridge_FILES = \
	FBPNotifyBridge.mm \
	../../src/PluginsInject/Paths.mm \
	../../src/PluginsInject/PluginsInject.mm \
	../../src/PluginsInject/SecRebinds.xm \
	../../src/PluginsInject/GroupDefaultsMirror.xm \
	../../src/Core/fishhook/fishhook.c

# ALWAYS compiled, release builds included: the extension writes into the same
# file in the shared App-Group container that the app's Settings → Logs page
# reads, and that file is the only way to see what this process did without a
# Mac attached over USB. It is Foundation-only and costs ~20 KB.
FBPNotifyBridge_FILES += ../../src/Core/FBPTrace.m

# FBP_NOTIFY_BRIDGE tells the shared src/PluginsInject sources they are being
# compiled into this dylib, so they can stay inert outside an app extension.
# FBP_DIAG is on here whatever the environment says, so the trace is in a
# release build too. It is per target: the main tweak and FBPShareBridge keep
# their own setting. The shared sources under src/PluginsInject log through the
# same macro, so this is what puts THEIR lines in the file as well.
FBPNotifyBridge_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -I../../src/PluginsInject -DFBP_NOTIFY_BRIDGE=1 -DFBP_DIAG=1
# UserNotifications is what the extension is built on, so it costs nothing
# and is what the suppression compensation is written against.
FBPNotifyBridge_FRAMEWORKS = Foundation Security MobileCoreServices UserNotifications

FBPNotifyBridge_INSTALL_PATH = /Applications/Facebook.app/PlugIns/NotificationServiceExtension.appex

include $(THEOS_MAKE_PATH)/library.mk
