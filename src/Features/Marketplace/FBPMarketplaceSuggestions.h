// Clears Marketplace's group and Page suggestion units out of a Relay response.
// Foundation only: every hook that feeds it is in FBPAdsHooks, which owns both
// the native prefetch doors and the RCTNetworking one.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// C linkage: these live in a plain .m, every .xm call site in Objective-C++.
#ifdef __cplusplus
extern "C" {
#endif

/// The story_type tokens to clear, empty when neither switch is on.
NSSet<NSString *> *FBPMarketplaceSuggestionTypes(BOOL groups, BOOL pages);

/// The same for the switches as they stand. Defined beside the hooks, which
/// keeps this file's own implementation free of the preferences.
NSSet<NSString *> *FBPMarketplaceActiveSuggestions(void);

/// A plain text search, so a response with nothing to clear is never parsed.
BOOL FBPMarketplaceMentionsSuggestion(NSString *text, NSSet<NSString *> *types);

/// Clears the units in a parsed, mutable response. Returns how many.
NSUInteger FBPMarketplaceClearSuggestions(id json, NSSet<NSString *> *types);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
