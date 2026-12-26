// FBPShareBridge — loaded into Facebook's ShareExtension.appex and nothing
// else. Picking Facebook in the system share sheet closed the sheet again:
// the extension aborted before its view controller was built. No signer's
// profile can grant group.com.facebook.Facebook, so -[NSFileManager
// containerURLForSecurityApplicationGroupIdentifier:] returns nil in the
// appex, and FBMobileConfigGetContainerPath hands that nil to FBFatal with
// Facebook's own words: "shared container url cannot be nil, please update
// provisioning profile".
//
// Links Foundation and nothing else. It does NOT reuse FBPNotifyBridge, whose
// logos hooks drag in CydiaSubstrate; that framework is absent on a sideloaded
// device, so dyld kills any extension it is injected into at launch.
//
// The redirects below are the mapping SideloadFix.xm installs in the app. Both
// processes must agree on the path. CHANGE ONE, CHANGE BOTH.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>

#import "Header.h"

#if FBP_DIAG
#import "../../src/Core/FBPTrace.h"
#endif

#pragma mark - Logging

// os_log always, so a failure this early still leaves a trail in the device
// console; the shared trace file too in a diagnostic build.
static void FBPShareLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void FBPShareLog(NSString *format, ...) {
	static os_log_t log;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{ log = os_log_create("com.shajon.fbplus", "FBPSHARE"); });

	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);

	os_log(log, "[FBPSHARE] %{public}s", message.UTF8String ?: "(nil)");
#if FBP_DIAG
	FBPLogRecord(YES, nil, message);
#endif
}

#if FBP_DIAG
// Paths.mm logs through this; its usual definition is in PluginsInject.mm.
void FBPDiagLogv(NSString *format, ...) {
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	FBPShareLog(@"%@", message);
}
#endif

#pragma mark - The empty card iOS 27 draws behind the sheet

#import <UIKit/UIKit.h>

// FBComposerLiteLaunchViewController carries no content: the real UI is put
// over it by FBComposerLiteNavigationController as a custom bottom sheet, and
// the host app is meant to show through everywhere else. iOS 27 wraps the
// extension's root in a formSheet all the same, and paints that card's
// UIDropShadowView systemBackgroundColor, turning the screen above the panel
// into a solid slab. iOS 18 shows Photos through the same sheet.
static void FBPShareClearSheetCard(UIViewController *vc) {
	for (UIView *view = vc.viewIfLoaded.superview; view; view = view.superview) {
		if (![NSStringFromClass(view.class) isEqualToString:@"UIDropShadowView"]) {
			continue;
		}
		UIColor *painted = view.backgroundColor;
		if (painted && CGColorGetAlpha(painted.CGColor) < 1) {
			return;  // already ours, or UIKit's own fade out on dismissal
		}
		// Dim included: only the panel, in its own transition view, is wanted.
		view.backgroundColor = UIColor.clearColor;
		view.opaque = NO;
		view.layer.shadowOpacity = 0;
		for (UIView *child in view.subviews) {  // its shadow would ring nothing
			if ([NSStringFromClass(child.class) isEqualToString:@"_UIRoundedRectShadowView"]) {
				child.hidden = YES;
			}
		}
		return;
	}
}

@interface UIViewController (FBPShareBridgeChrome)
- (void)fbpShare_viewDidLayoutSubviews;
@end

@implementation UIViewController (FBPShareBridgeChrome)

// After the exchange this selector is the original implementation. Re-asserted
// on every layout because UIKit repaints the card on a trait change.
- (void)fbpShare_viewDidLayoutSubviews {
	[self fbpShare_viewDidLayoutSubviews];
	static Class launch;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ launch = objc_getClass("FBComposerLiteLaunchViewController"); });
	if (launch && [self isKindOfClass:launch]) {
		FBPShareClearSheetCard(self);
	}
}

@end


#pragma mark - App-Group container

@interface NSFileManager (FBPShareBridge)
- (NSURL *)fbpShare_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier;
@end

@implementation NSFileManager (FBPShareBridge)

- (NSURL *)fbpShare_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier {
	if (fbpShouldLeaveAppGroupAlone(groupIdentifier)) {
		return [self fbpShare_containerURLForSecurityApplicationGroupIdentifier:groupIdentifier];
	}

	// Prepared, not merely created: a real group container comes with
	// Library/Caches and Library/Preferences, and callers do not make them.
	if (NSURL *ourAppGroupURL = getAppGroupPathIfExists()) {
		NSURL *redirected = [ourAppGroupURL URLByAppendingPathComponent:groupIdentifier];
		prepareGroupContainer(redirected);
		FBPShareLog(@"container %@ -> %@", groupIdentifier, redirected.path);
		return redirected;
	}

	// Never nil: a nil here is the abort this dylib exists to prevent. This
	// path shares nothing with the app, so the sheet may ask for a login.
	NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
	NSURL *fallback = [NSURL fileURLWithPath:
	    [[paths lastObject] stringByAppendingPathComponent:groupIdentifier]];
	prepareGroupContainer(fallback);
	FBPShareLog(@"container %@ -> %@ (no signer group; NOT shared with the app)",
	            groupIdentifier, fallback.path);
	return fallback;
}

@end

#pragma mark - group-suite NSUserDefaults

// "init" plus an uppercase letter puts the selector in ARC's init method
// family, matching the one it is exchanged with; a raw IMP would not.
@interface NSUserDefaults (FBPShareBridge)
- (instancetype)initFBPShareWithSuiteName:(NSString *)suiteName container:(NSURL *)container;
@end

@implementation NSUserDefaults (FBPShareBridge)

// After the exchange this selector is the original implementation.
- (instancetype)initFBPShareWithSuiteName:(NSString *)suiteName container:(NSURL *)container {
	if (fbpShouldLeaveAppGroupAlone(suiteName) || ![suiteName hasPrefix:@"group"]) {
		return [self initFBPShareWithSuiteName:suiteName container:container];
	}

	NSURL *appGroupURL = getAppGroupPathIfExists();
	if (!appGroupURL) {
		return [self initFBPShareWithSuiteName:suiteName container:container];
	}

	NSURL *redirected = [appGroupURL URLByAppendingPathComponent:suiteName];
	if (!redirected || !prepareDefaultsContainer(redirected)) {
		FBPShareLog(@"suite %@ could not be prepared — left on its own container", suiteName);
		return [self initFBPShareWithSuiteName:suiteName container:container];
	}
	FBPShareLog(@"suite %@ -> %@", suiteName, redirected.path);
	return [self initFBPShareWithSuiteName:suiteName container:redirected];
}

@end

#pragma mark - Install

static BOOL fbpShareExchange(Class cls, SEL original, SEL replacement) {
	Method originalMethod = cls ? class_getInstanceMethod(cls, original) : NULL;
	Method replacementMethod = cls ? class_getInstanceMethod(cls, replacement) : NULL;
	if (!originalMethod || !replacementMethod) {
		FBPShareLog(@"no %@ on %@ — redirect not installed",
		            NSStringFromSelector(original), cls ?: (id)@"(nil)");
		return NO;
	}
	method_exchangeImplementations(originalMethod, replacementMethod);
	return YES;
}

__attribute__((constructor)) static void FBPShareBridgeInit() {
	@autoreleasepool {
		if (!fbpClaimProcessOnce("FBPShareBridgeInstalled")) {
			return;
		}
		if (!fbpIsExtensionPoint(@"com.apple.share-services")) {
			return;
		}

		// Order matches PluginsInject.mm: the entitlement question is an XPC
		// round trip that must not start inside a keychain call, and the
		// access-group probe calls the ORIGINAL SecItem* functions, which
		// exist only once the rebinds are in.
		__attribute__((unused)) BOOL original = fbpProcessHasOriginalEntitlements();
		rebindSecFuncs();
		NSString *group = fbpResolvedAccessGroup();
		FBPShareLog(@"keychain access group: %@", group ?: @"(unresolved, will retry)");

		BOOL container = fbpShareExchange([NSFileManager class],
			@selector(containerURLForSecurityApplicationGroupIdentifier:),
			@selector(fbpShare_containerURLForSecurityApplicationGroupIdentifier:));
		BOOL suite = fbpShareExchange([NSUserDefaults class],
			@selector(_initWithSuiteName:container:),
			@selector(initFBPShareWithSuiteName:container:));

		BOOL card = fbpShareExchange([UIViewController class], @selector(viewDidLayoutSubviews),
			@selector(fbpShare_viewDidLayoutSubviews));
		FBPShareLog(@"sheet-card hook installed: %d", card);

		FBPShareLog(@"loaded into %@ (container=%d, suite=%d, Info.plist style %@)",
		            NSBundle.mainBundle.bundleIdentifier ?: @"(unknown)", container, suite,
		            NSBundle.mainBundle.infoDictionary[@"UIUserInterfaceStyle"] ?: @"(unset)");

	}
}
