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
	FBPLogRecord(YES, @"share", message);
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

// FBComposerLiteLaunchViewController carries no content of its own: the real
// UI is put over it by FBComposerLiteNavigationController as a custom bottom
// sheet, and the host app is meant to show through everywhere else. iOS 27
// wraps the extension's root in a formSheet all the same, and UIKit paints
// that card's UIDropShadowView with systemBackgroundColor, turning the whole
// screen above the "Share to" panel into a solid slab. On iOS 18 the same
// sheet shows Photos behind it. UIKit itself uses this colour at alpha 0 when
// it wants the card invisible, which is exactly what is restored here.
static void FBPShareClearSheetCard(UIViewController *vc) {
#if FBP_DIAG
	static BOOL traced = NO;
	if (!traced) {
		traced = YES;
		NSMutableArray *chain = [NSMutableArray array];
		for (UIView *up = vc.viewIfLoaded; up; up = up.superview) {
			[chain addObject:NSStringFromClass(up.class)];
		}
		FBPShareLog(@"launch controller superview chain: %@",
		            chain.count ? [chain componentsJoinedByString:@" < "] : @"(view not loaded)");
	}
#endif
	for (UIView *view = vc.viewIfLoaded.superview; view; view = view.superview) {
		if (![NSStringFromClass(view.class) isEqualToString:@"UIDropShadowView"]) {
			continue;
		}
		UIColor *painted = view.backgroundColor;
		if (painted && CGColorGetAlpha(painted.CGColor) < 1) {
			return;  // already ours, or UIKit's own fade out on dismissal
		}
		// Not clear: a sheet dims what is behind it, and with the card merely
		// transparent the host app came through at full brightness. Black at
		// 0.4 is what UIKit dims a modal with, and what iOS 18 shows here.
		view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4];
		view.opaque = NO;
		for (UIView *child in view.subviews) {
			// The card's drop shadow, which would otherwise ring nothing.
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

#if FBP_DIAG
#pragma mark - What the sheet actually looks like

// Diagnostic only: prints what the process ended up with, so nothing about the
// sheet has to be guessed at from the binary.

static NSString *FBPShareStyleName(UIUserInterfaceStyle style) {
	if (style == UIUserInterfaceStyleDark) return @"dark";
	if (style == UIUserInterfaceStyleLight) return @"light";
	return @"unspecified";
}

static void FBPShareDescribeVC(UIViewController *vc, int depth) {
	if (!vc || depth > 8) return;
	NSString *pad = [@"" stringByPaddingToLength:(NSUInteger)depth * 2 withString:@" " startingAtIndex:0];
	UIView *view = vc.isViewLoaded ? vc.view : nil;
	FBPShareLog(@"%@vc %@ frame %@ bg %@ modal %ld trait %@", pad, NSStringFromClass(vc.class),
	            view ? NSStringFromCGRect(view.frame) : @"(view not loaded)",
	            view.backgroundColor ?: (id)@"(nil)", (long)vc.modalPresentationStyle,
	            FBPShareStyleName(vc.traitCollection.userInterfaceStyle));
	if (@available(iOS 15.0, *)) {
		UISheetPresentationController *sheet = vc.sheetPresentationController;
		if (sheet) {
			FBPShareLog(@"%@  sheet detents %@ selected %@ grabber %d", pad,
			            [sheet.detents valueForKey:@"identifier"] ?: @"(none)",
			            sheet.selectedDetentIdentifier ?: @"(nil)", sheet.prefersGrabberVisible);
		}
	}
	for (UIViewController *child in vc.childViewControllers) FBPShareDescribeVC(child, depth + 1);
	if (vc.presentedViewController) FBPShareDescribeVC(vc.presentedViewController, depth + 1);
}

static void FBPShareDescribeView(UIView *view, int depth) {
	if (!view || depth > 5) return;
	NSString *pad = [@"" stringByPaddingToLength:(NSUInteger)depth * 2 withString:@" " startingAtIndex:0];
	FBPShareLog(@"%@view %@ %@ bg %@ opaque %d alpha %.2f hidden %d", pad,
	            NSStringFromClass(view.class), NSStringFromCGRect(view.frame),
	            view.backgroundColor ?: (id)@"(nil)", view.isOpaque, view.alpha, view.hidden);
	NSUInteger shown = 0;
	for (UIView *child in view.subviews) {
		if (shown++ >= 10) break;
		FBPShareDescribeView(child, depth + 1);
	}
}

// An app extension has no sharedApplication, so the window cannot be reached
// from above: it is caught on the way up, from the first view controller that
// appears, and dumped once the sheet has settled.
static void FBPShareDumpWindow(UIWindow *window, const char *when) {
	FBPShareLog(@"--- UI at %s ---", when);
	if (!window) { FBPShareLog(@"no window"); return; }
	FBPShareLog(@"window %@ %@ override %@ trait %@ bg %@ level %.0f",
	            NSStringFromClass(window.class), NSStringFromCGRect(window.frame),
	            FBPShareStyleName(window.overrideUserInterfaceStyle),
	            FBPShareStyleName(window.traitCollection.userInterfaceStyle),
	            window.backgroundColor ?: (id)@"(nil)", window.windowLevel);
	FBPShareDescribeVC(window.rootViewController, 1);
	FBPShareDescribeView(window, 1);
}

@interface UIViewController (FBPShareBridge)
- (void)fbpShare_viewDidAppear:(BOOL)animated;
@end

@implementation UIViewController (FBPShareBridge)

// After the exchange this selector is the original implementation.
- (void)fbpShare_viewDidAppear:(BOOL)animated {
	[self fbpShare_viewDidAppear:animated];
	static BOOL caught = NO;
	UIWindow *window = self.view.window;
	if (caught || !window) return;
	caught = YES;
	for (NSNumber *delay in @[ @1.0, @3.5 ]) {
		const char *when = delay.doubleValue < 2 ? "1s after first appear" : "3.5s after first appear";
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
		               dispatch_get_main_queue(), ^{ FBPShareDumpWindow(window, when); });
	}
}

@end
#endif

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
		if (!fbpIsAppExtensionProcess()) {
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

#if FBP_DIAG
		fbpShareExchange([UIViewController class], @selector(viewDidAppear:),
		                 @selector(fbpShare_viewDidAppear:));
#endif
	}
}
