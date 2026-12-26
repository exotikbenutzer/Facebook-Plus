// Sideload compatibility: restores the keychain and App-Group storage a re-signed app loses. Third-party derived, see THIRD_PARTY_NOTICES.md.

#import <Foundation/Foundation.h>

#if DEBUG
#define PILog(fmt, ...) NSLog(@"[Facebook Plus] " fmt, ##__VA_ARGS__)
#else
#define PILog(fmt, ...) do {} while (0)
#endif

#define FBPDiagLog(fmt, ...) FBPDiagLogv(fmt, ##__VA_ARGS__)
extern void FBPDiagLogv(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

// Resolved lazily and RETRIED; nil means unresolved, not final.
extern NSString *fbpResolvedAccessGroup(void);

extern NSString *fbpAccessGroupFromEntitlements(void);

extern NSString *bundleId;

extern void rebindSecFuncs();

// Mirrors the keychain-tracing preference into the atomic the shims read.
extern void fbpRefreshSecTracing(void);

extern BOOL fbpClaimProcessOnce(const char *name);
extern BOOL fbpIsAppExtensionProcess(void);
extern BOOL fbpIsExtensionPoint(NSString *identifier);
extern BOOL createDirectoryIfNotExists(NSString *path);
extern BOOL prepareGroupContainer(NSURL *container);
extern BOOL prepareDefaultsContainer(NSURL *container);
extern NSURL *getAppGroupPathIfExists();

// Where the app's original entitlements are intact these redirects are
// destructive: they move Facebook's session where the extension never looks.
extern BOOL fbpProcessHoldsAppGroup(NSString *group);
extern BOOL fbpProcessHoldsKeychainGroup(NSString *group);
extern BOOL fbpProcessHasOriginalEntitlements(void);
extern BOOL fbpShouldLeaveAppGroupAlone(NSString *group);

// See GroupDefaultsMirror.xm.
extern void fbpInstallGroupDefaultsMirror(void);

@interface LSBundleProxy: NSObject
@property(nonatomic, assign, readonly) NSDictionary *entitlements;
@property(nonatomic, assign, readonly) NSDictionary *groupContainerURLs;
+ (instancetype)bundleProxyForCurrentProcess;
@end
