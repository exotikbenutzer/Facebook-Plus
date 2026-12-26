
#import <objc/runtime.h>

#import "Header.h"
#if !FBP_NOTIFY_BRIDGE
#import "../Core/FBPlus.h"
#endif

NSString *bundleId;

#import <os/log.h>

#import "../Core/FBPTrace.h"


void FBPDiagLogv(NSString *format, ...) {
	static os_log_t log;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		log = os_log_create("com.shajon.fbplus", "FBPDIAG");
	});

	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);

	os_log(log, "[FBPDIAG] %{public}s", message.UTF8String ?: "(nil)");
	FBPLogRecord(YES, @"diag", message);
}

__attribute__((constructor)) static void PluginsInjectInit() {
	// Two load commands can be added independently, so this constructor can
	// run TWICE in one process; it has to be idempotent.
	if (!fbpClaimProcessOnce("FBPPluginsInjectInstalled")) {
		FBPDiagLog(@"PluginsInject constructor ran again — ignoring the duplicate");
		return;
	}

#if FBP_NOTIFY_BRIDGE
	// The bridge is for extensions only: injection also reaches the main binary,
	// where the full tweak already installs all of this.
	if (!fbpIsAppExtensionProcess()) {
		return;
	}
#endif

	bundleId = [[NSBundle mainBundle] bundleIdentifier];

	// Before the rebinds: an XPC round trip that must not start inside one.
	__attribute__((unused)) BOOL original = fbpProcessHasOriginalEntitlements();

	// Must come first: the access-group probe calls the *original* SecItem*
	// functions, which only exist once the rebinds have been installed.
	rebindSecFuncs();
	// No preference read here: this runs before main, through machinery still
	// being assembled. FBPEntry refreshes the mirror later.

	// Warmed here; a failure is retried on first use.
	__attribute__((unused)) NSString *group = fbpResolvedAccessGroup();
	PILog(@"access group at launch: %@", group ?: @"(unresolved, will retry)");

	// After the probe that decides the group; before any group suite is read.
	fbpInstallGroupDefaultsMirror();
	FBPDiagLog(@"process %@: access group at launch %@", bundleId ?: @"(unknown)",
	           group ?: @"(unresolved, will retry)");

	FBPDiagLog(@"trace file: %@ (%@)", FBPTraceFilePath(),
	           FBPTraceFileIsShared() ? @"SHARED app-group container"
	                                  : @"private Caches — NOT shared with the other process");
}
