// Closes the dark strip Full Screen Reels leaves where the tab bar was
// (https://github.com/shajon-dev/Facebook-Plus/issues/34).
//
// Three sizes decide a reel, and every earlier attempt raised fewer than all
// three, so they move together or not at all:
// 1. the page, -_warionFeedHeight, the window less the tab bar strip;
// 2. the cell, which FBVideoHomeDeepDiveAdvancedLayoutDelegate is asked for
//    once per item, handed the container as its root layout size;
// 3. the video inside the cell, sized by the Swift class FBShortsDeviceSize.
// Leave the third alone and the cell grows while the video does not, turning a
// thin strip into a tall black band. All three answer a CGSize or a CGFloat.
//
// The video sizer is a class method ComponentKit calls on its generation queue,
// where there is no view and UIKit must not be touched, so the page hook
// records the height it already has on the main thread.

#import "FBPlus.h"
#import "FBPPrefs.h"
#import "FBPHeaders.h"
#import "FBPTrace.h"

#import <objc/runtime.h>
#import <stdatomic.h>

/// Facebook's own switch for the bar, named here because no header declares it.
@protocol FBPStickyCommentBar
- (void)setStickyCommentBarHidden:(BOOL)hidden;
@end

/// The screen's height until the page hook has an exact one. At zero the first
/// measure goes through short, which shows as seconds of black.
static _Atomic double gFBPCinemaFullHeight = 0;

/// Asked once per item per measure, so the toggle is cached, not read from the
/// defaults each time.
static atomic_bool gFBPCinemaOn = false;

static inline BOOL FBPCinemaOn(void) {
    return atomic_load_explicit(&gFBPCinemaOn, memory_order_relaxed);
}

// FIRST USE, never install time: the installer runs from a dyld initializer,
// where UIScreen.mainScreen sends +[UIScreen initialize] before main and waits
// on a dispatch_once nothing will signal — 0x8BADF00D, seen on iOS 18.6.1.
// Every caller is a hook body on the main thread, where asking is safe.
static double FBPCinemaFullHeight(void) {
    double cached = atomic_load_explicit(&gFBPCinemaFullHeight, memory_order_relaxed);
    if (cached > 0 || !NSThread.isMainThread) return cached;
    double height = UIScreen.mainScreen.bounds.size.height;
    atomic_store_explicit(&gFBPCinemaFullHeight, height, memory_order_relaxed);
    return height;
}

static CGSize FBPCinemaRaise(CGSize size, CGFloat full, const char *trace) {
    if (full > size.height) {
        size.height = full;
        FBPTraceFire(trace);
    }
    return size;
}

/// The sticky comment bar's host view, read by ivar so the hook below can tell
/// an already-hidden bar from one still to hide, and stop asking.
static UIView *FBPCinemaCommentBar(id player) {
    static Ivar slot;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        slot = class_getInstanceVariable(
            objc_getClass("FBVideoHomeUnifiedPlayerViewController"),
            "_commentContainerView");
    });
    return slot ? object_getIvar(player, slot) : nil;
}

static void FBPCinemaWatchToggle(void) {
    FBP_ONCE(watching) {
        atomic_store_explicit(&gFBPCinemaOn, FBPEnabled(FBPKeyReelsCinema), memory_order_relaxed);
        [NSNotificationCenter.defaultCenter
            addObserverForName:FBPSettingsDidChangeNotification
                        object:nil
                         queue:nil
                    usingBlock:^(__unused NSNotification *note) {
            atomic_store_explicit(&gFBPCinemaOn, FBPEnabled(FBPKeyReelsCinema), memory_order_relaxed);
        }];
    }
}

%group FBPReelsCinemaFill

%hook FBVideoHomeUnifiedPlayerViewController

- (CGFloat)_warionFeedHeight {
    CGFloat height = %orig;
    if (!FBPCinemaOn()) return height;
    CGFloat full = ((UIViewController *)self).view.bounds.size.height;
    atomic_store_explicit(&gFBPCinemaFullHeight, full, memory_order_relaxed);
    if (full > height) {
        FBPTraceFire("reels.cinema.page.raised");
        return full;
    }
    return height;
}

%end

%hook FBVideoHomeDeepDiveAdvancedLayoutDelegate

- (CGSize)sizeForCKCollectionComponentDataSourceItem:(id)item rootLayoutSize:(CGSize)rootLayoutSize {
    CGSize size = %orig;
    if (!FBPCinemaOn()) return size;
    // The container's own height, so this needs no screen and no constant.
    return FBPCinemaRaise(size, rootLayoutSize.height, "reels.cinema.cell.raised");
}

%end

%hook FBPShortsDeviceSize

+ (CGSize)videoContainerSizeWithSession:(id)session
                         renderLocation:(id)renderLocation
                         launchLocation:(NSUInteger)launchLocation
                        disableChaining:(BOOL)disableChaining {
    CGSize size = %orig;
    if (!FBPCinemaOn()) return size;
    return FBPCinemaRaise(size, FBPCinemaFullHeight(),
                          "reels.cinema.video.raised");
}

+ (CGSize)videoContainerSizeWithSession:(id)session
                         renderLocation:(id)renderLocation
                         launchLocation:(NSUInteger)launchLocation
                        disableChaining:(BOOL)disableChaining
                  usesExpandedUDDLayout:(BOOL)usesExpandedUDDLayout {
    CGSize size = %orig;
    if (!FBPCinemaOn()) return size;
    return FBPCinemaRaise(size, FBPCinemaFullHeight(),
                          "reels.cinema.video.raised");
}

%end

%end // FBPReelsCinemaFill

// A reel reached by link or any other deep dive, rather than from the Reels tab
// or the feed, carries a sticky "Add a comment" bar at the foot of the player.
// It is not chrome over the video: its height is what -getBottomContentViewHeight
// answers, and the surface is shifted up by exactly that much, so the reel is
// never full screen while it is there. Facebook's own setter clears both at once.

%group FBPReelsCinemaCommentBar

%hook FBVideoHomeUnifiedPlayerViewController

- (void)setStickyCommentBarHidden:(BOOL)hidden {
    %orig(FBPCinemaOn() ? YES : hidden);
}

// The bar is visible by default, so the setter above is never reached on its own.
- (void)viewDidLayoutSubviews {
    %orig;
    if (!FBPCinemaOn()) return;
    UIView *bar = FBPCinemaCommentBar(self);
    if (!bar || bar.hidden) return;
    [(UIViewController <FBPStickyCommentBar> *)self setStickyCommentBarHidden:YES];
    FBPTraceFire("reels.cinema.commentbar.hidden");
}

%end

%end // FBPReelsCinemaCommentBar

#pragma mark - Init

void FBPInitReelsCinemaFill(void) {
    Class player = objc_getClass("FBVideoHomeUnifiedPlayerViewController");
    Class layout = objc_getClass("FBVideoHomeDeepDiveAdvancedLayoutDelegate");
    Class sizer = objc_getClass("_TtC18FBShortsDeviceSize18FBShortsDeviceSize")
                  ?: objc_getClass("FBShortsDeviceSize");
    SEL item = @selector(sizeForCKCollectionComponentDataSourceItem:rootLayoutSize:);
    SEL video = @selector(videoContainerSizeWithSession:renderLocation:launchLocation:disableChaining:);
    // launchLocation is an unsigned long, not an object: taking it for one cost
    // a retain of the raw enum and a crash, so both shapes are checked whole.
    Method itemMethod = layout ? class_getInstanceMethod(layout, item) : NULL;
    Method videoMethod = sizer ? class_getClassMethod(sizer, video) : NULL;
    const char *itemShape = itemMethod ? method_getTypeEncoding(itemMethod) : NULL;
    const char *videoShape = videoMethod ? method_getTypeEncoding(videoMethod) : NULL;
    if (player && layout && sizer &&
        [player instancesRespondToSelector:@selector(_warionFeedHeight)] &&
        itemShape && strcmp(itemShape, "{CGSize=dd}40@0:8@16{CGSize=dd}24") == 0 &&
        videoShape && strcmp(videoShape, "{CGSize=dd}44@0:8@16@24Q32B40") == 0) {
        FBP_ONCE(gReelsCinemaFill) {
            %init(FBPReelsCinemaFill, FBPShortsDeviceSize = sizer);
            FBPCinemaWatchToggle();
            FBPLogOnce(@"reels: cinema full-height sizing installed");
        }
    } else {
        FBPLogOnce(@"reels: cinema sizing surfaces not all found — the tab bar strip stays dark");
    }

    // Its own gate: the sizing check above pins two type encodings that move
    // between builds, and the comment bar should outlive one of them changing.
    if (player &&
        [player instancesRespondToSelector:@selector(setStickyCommentBarHidden:)] &&
        class_getInstanceVariable(player, "_commentContainerView")) {
        FBP_ONCE(gReelsCinemaCommentBar) {
            %init(FBPReelsCinemaCommentBar);
            FBPCinemaWatchToggle();
            FBPLogOnce(@"reels: sticky comment bar hook installed");
        }
    } else {
        FBPLogOnce(@"reels: sticky comment bar surface not found, a linked reel keeps its bar");
    }
}
