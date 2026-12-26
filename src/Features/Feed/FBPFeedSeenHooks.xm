// Hiding posts already seen, and not refetching the feed on return.
//
// FBFeedCSRSignalStore is Facebook's own seen store: every seen write funnels
// through -_markEdgeAsSeenInternal:..., which is where the keys are read.
//
// Only the keys marked in THIS run count. Facebook persists its store across
// launches and a cold start is served from cache, so a persisted store matched
// nearly every post on the first page and the reader watched a spinner. What a
// run has marked cannot contain the page it is about to be shown.
//
// Return-refresh: -shouldDoNetworkOnlyFetchWithEntrypoint:... decides whether
// coming back refetches or serves cache.

#import "FBPlus.h"
#import "FBPPrefs.h"
#import "FBPHeaders.h"
#import "FBPTrace.h"

#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>

#pragma mark - The captured store

static os_unfair_lock gSeenLock = OS_UNFAIR_LOCK_INIT;
static NSMutableSet<NSString *> *gSeenMirror;

static void FBPRememberSeenKey(NSString *key) {
    os_unfair_lock_lock(&gSeenLock);
    if (!gSeenMirror) gSeenMirror = [NSMutableSet set];
    // Bounded like Facebook's own store, so a long session cannot grow it.
    if (gSeenMirror.count >= 4096) [gSeenMirror removeAllObjects];
    if (key) [gSeenMirror addObject:key];
    os_unfair_lock_unlock(&gSeenLock);
}

/// The field resolves off the Pando tree, so both spellings are asked for.
static NSString *FBPDedupKey(id model) {
    id value = FBPMemoizedValueForKey(model, @"dedupKey");
    if ([value isKindOfClass:NSString.class]) return value;

    value = FBPMemoizedValueForKey(model, @"dedup_key");
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static BOOL FBPKeyWasSeen(NSString *key) {
    os_unfair_lock_lock(&gSeenLock);
    BOOL seen = [gSeenMirror containsObject:key];
    os_unfair_lock_unlock(&gSeenLock);
    return seen;
}

#pragma mark - Was there a feed to come back to

/// Serving what was left needs something to have been left. A run that has not
/// been backgrounded has nothing, and refusing the fetch there hands the reader
/// whatever is on disk, which after a cache sweep is nothing at all: the app
/// then reports that the feed is not available.
static atomic_bool gFBPAppWasBackgrounded = false;

/// How long away still counts as coming back. Beyond it the reader is opening
/// the app afresh, and serving a cache that old is what leaves the feed empty.
static const double kFBPResumeWindowSeconds = 30 * 60;

BOOL FBPAppHasBeenBackgrounded(void) {
    return atomic_load_explicit(&gFBPAppWasBackgrounded, memory_order_relaxed);
}

static void FBPWatchForBackgrounding(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // On the main queue: an installer runs from a dyld initializer, where
        // UIKit must not be touched.
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter
                addObserverForName:UIApplicationDidEnterBackgroundNotification
                            object:nil
                             queue:nil
                        usingBlock:^(__unused NSNotification *note) {
                            atomic_store_explicit(&gFBPAppWasBackgrounded, true,
                                                  memory_order_relaxed);
                        }];
        });
    });
}

#pragma mark - The feed filter's predicate

static atomic_int gSeenRun = 0;

/// Called from FBPShouldFilterModel. Models arrive one at a time, so a batch
/// cannot be counted here.
/// shortcut: a run cap stands in for it — after eight consecutive drops one
/// seen post is let through, so a page of nothing but seen posts still renders
/// and keeps its pagination. Revisit if a batch-level hook ever appears.
BOOL FBPModelWasSeenBefore(id model) {
    if (!FBPEnabled(FBPKeyNoSeenPosts)) return NO;

    NSString *key = FBPDedupKey(model);
    if (!key) return NO;

    if (!FBPKeyWasSeen(key)) {
        atomic_store_explicit(&gSeenRun, 0, memory_order_relaxed);
        return NO;
    }
    if (atomic_fetch_add_explicit(&gSeenRun, 1, memory_order_relaxed) >= 8) {
        atomic_store_explicit(&gSeenRun, 0, memory_order_relaxed);
        return NO;
    }
    FBPTraceFire("feed.seenPosts.modelDropped");
    return YES;
}

#pragma mark - Seen store capture

%group FBPFeedSeenCapture

%hook FBFeedCSRSignalStore

// recordToCSR is a BOOL and the rest are objects, per the method's encoding.
- (void)_markEdgeAsSeenInternal:(id)edge
                     minGapType:(id)minGapType
                    recordToCSR:(BOOL)recordToCSR
                       feedName:(id)feedName {
    FBPTraceFire("feed.FBFeedCSRSignalStore.markEdgeAsSeenInternal");
    FBPRememberSeenKey(FBPDedupKey(edge));
    %orig;
}

%end

%end // FBPFeedSeenCapture

#pragma mark - Return without refetching

%group FBPFeedAutoRefreshGate

%hook FBFeedHeadLoadDecisionManager

- (BOOL)shouldDoNetworkOnlyFetchWithEntrypoint:(id)entrypoint
                 secondsSinceLastAppBackground:(double)seconds {
    // The second argument is the one Facebook's own branches compare against a
    // threshold, and this hook used to ignore it: the switch then refused the
    // fetch for the whole run, long after there was any feed left to come back
    // to. Held to the half hour the switch is actually about.
    BOOL justBack = FBPAppHasBeenBackgrounded() && seconds > 0 &&
                    seconds <= kFBPResumeWindowSeconds;
    FBPTraceEvent("feed.headLoad.networkOnlyFetch", @"seconds=%.0f justBack=%d",
                  seconds, justBack);
    if (FBPEnabled(FBPKeyNoAutoRefresh) && justBack) return NO;
    return %orig;
}

%end

%end // FBPFeedAutoRefreshGate

#pragma mark - Init

void FBPInitFeedSeenHooks(void) {
    FBPWatchForBackgrounding();

    Class store = objc_getClass("FBFeedCSRSignalStore");
    if (store && [store instancesRespondToSelector:
                      @selector(_markEdgeAsSeenInternal:minGapType:recordToCSR:feedName:)]) {
        FBP_ONCE(gSeenCapture) {
            %init(FBPFeedSeenCapture);
            FBPLogOnce(@"FBFeedCSRSignalStore seen writes captured — hiding "
                       @"seen posts active");
        }
    } else {
        FBPLogOnce(@"FBFeedCSRSignalStore -_markEdgeAsSeenInternal: not found — "
                   @"hiding seen posts inactive");
    }

    Class decision = objc_getClass("FBFeedHeadLoadDecisionManager");
    if (decision && [decision instancesRespondToSelector:
                         @selector(shouldDoNetworkOnlyFetchWithEntrypoint:secondsSinceLastAppBackground:)]) {
        FBP_ONCE(gAutoRefreshGate) {
            %init(FBPFeedAutoRefreshGate);
            FBPLogOnce(@"FBFeedHeadLoadDecisionManager network-only fetch gated "
                       @"— the feed is not refetched on return");
        }
    } else {
        FBPLogOnce(@"FBFeedHeadLoadDecisionManager network-only fetch decision "
                   @"not found — auto refresh off inactive");
    }
}
