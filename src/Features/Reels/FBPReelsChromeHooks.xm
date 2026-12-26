// The rest of the Reels chrome, for when the eye toggle is on.
//
// Hiding the per-reel overlay leaves Facebook's own player chrome up: the header
// and the seek bar are views the player controller holds itself. Each is reached
// only through object_getIvar on that controller, so a child of the window is
// unreachable here: the tweak's buttons and the centre playback controls stay.
// The restore touches only what this file marked.
//
// ComponentKit re-mounts a hidden view at full alpha, which is the flicker, so
// nothing here keeps a list to re-hide: every trigger re-reads the ivars in the
// pass that mounted them. Each one traces under its own name.

#import "FBPlus.h"
#import "FBPPrefs.h"
#import "FBPHeaders.h"
#import "FBPTrace.h"

#import <objc/message.h>
#import <objc/runtime.h>

// The live eye-toggle state, exported by FBPReelsDownloader.xm.
extern BOOL FBPReelsOverlayHiddenNow(void);

#pragma mark - The chrome

static NSArray<NSString *> *FBPReelsChromeIvarNames(void) {
    static NSArray<NSString *> *names = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @[
            @"_headerContainerView",
            @"_dynamicFooterView",
            @"_commentContainerView",
            @"_unifiedPlayerDisclaimerView",
            @"_videoBadgingView",
            @"_liveNavigationPillView",
            @"_peekPillView",
            @"_playbackSpeedLockUpFooterView",
            @"_aiStylesReceiverBottomBarView",
        ];
    });
    return names;
}

/// The portrait reel's own seek bar and every strip that brings it back, which
/// the player holds itself: the plain mount, the one in the floating tab bar,
/// and the take-back zones beside each. A landscape video's controls are a
/// different family, FBVideoScrubberComponent, owned by the video plugin and
/// deliberately untouched. Hiding the bar without the zones would leave an
/// invisible band that summons it back on a touch.
static NSArray<NSString *> *FBPReelsSeekBarIvarNames(void) {
    static NSArray<NSString *> *names = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @[
            @"_scrubberTakeBackZoneView",
            @"_commentBarScrubberTakeBackZoneView",
            @"_ftbScrubberTakeBackZoneView",
            @"_ftbScrubberMountedBar",
        ];
    });
    return names;
}

// Set on each view this file hid, so untoggling restores what we hid and not
// what Facebook had hidden.
static const void *kFBPChromeHiddenByUsKey = &kFBPChromeHiddenByUsKey;

static UIView *FBPReelsChromePiece(UIViewController *player, NSString *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(player), name.UTF8String);
    if (!ivar)
        return nil;

    id value = object_getIvar(player, ivar);
    return [value isKindOfClass:UIView.class] ? (UIView *)value : nil;
}

static void FBPReelsSuppressSeekBar(UIView *bar, BOOL suppressed) {
    static SEL setter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ setter = NSSelectorFromString(@"setIsSuppressedByHost:"); });

    if (!bar || ![bar respondsToSelector:setter])
        return;
    ((void (*)(id, SEL, BOOL))objc_msgSend)(bar, setter, suppressed);
}

/// Brings the chrome in line with @c stripped. Answers how many views it had to
/// change, which is non-zero only on the toggle itself or on a re-mount.
static NSUInteger FBPReelsChromeApply(UIViewController *player,
                                      NSArray<NSString *> *names, BOOL stripped) {
    if (!player)
        return 0;

    NSUInteger changed = 0;
    for (NSString *name in names) {
        UIView *piece = FBPReelsChromePiece(player, name);
        if (!piece)
            continue;

        if (stripped) {
            if (piece.hidden)
                continue;
            piece.hidden = YES;
            objc_setAssociatedObject(piece, kFBPChromeHiddenByUsKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            changed++;
        } else if (objc_getAssociatedObject(piece, kFBPChromeHiddenByUsKey)) {
            piece.hidden = NO;
            objc_setAssociatedObject(piece, kFBPChromeHiddenByUsKey, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            changed++;
        }
    }
    return changed;
}

static void FBPReelsChromeSyncPlayer(UIViewController *player) {
    BOOL overlayOn = FBPEnabled(FBPKeyReelsHideOverlay);
    BOOL seekBarOff = FBPEnabled(FBPKeyReelsHideSeekBar);
    if (!overlayOn && !seekBarOff)
        return;

    NSUInteger changed = 0;
    // The eye hides the rest of the chrome. The seek bar answers to its own
    // switch as well, so it can be gone with the eye untouched.
    if (overlayOn) {
        changed += FBPReelsChromeApply(player, FBPReelsChromeIvarNames(),
                                       FBPReelsOverlayHiddenNow());
    }
    BOOL barOff = seekBarOff || (overlayOn && FBPReelsOverlayHiddenNow());
    changed += FBPReelsChromeApply(player, FBPReelsSeekBarIvarNames(), barOff);
    FBPReelsSuppressSeekBar(FBPReelsChromePiece(player, @"_persistentScrubberView"),
                            barOff);

    if (changed > 0) {
        // A pass that had work to do: a toggle, or chrome mounted again.
        FBPTraceFire("reels.chrome.changed");
    }
}

// FBPTraceFire keeps its one-shot flag at the call site, so each trigger has to
// fire its own name here: from inside a shared helper the first trigger to run
// would mask every other one in the log.
#define FBPReelsChromeSync(player, name)                                       \
    do {                                                                       \
        if (FBPEnabled(FBPKeyReelsHideOverlay) ||                              \
            FBPEnabled(FBPKeyReelsHideSeekBar))                                 \
            FBPTraceFire(name);                                                \
        FBPReelsChromeSyncPlayer(player);                                      \
    } while (0)

/// Called by the eye toggle so the chrome moves with the tap.
void FBPReelsChromeSyncNow(UIViewController *player) {
    FBPReelsChromeSync(player, "reels.chrome.toggled");
}

#pragma mark - Facebook's own switch for the bar

// How Facebook hides its own Reels chrome: three booleans fixed at construction
// and read back by hidesScrubber, hidesAnything and isEqual:. Setting the field
// keeps all of them of one mind, and the bar is then left out of the layout
// rather than hidden after it was placed, which is what moved it about.

%group FBPReelsScrubberConfig

%hook FBShortsHostedItemChromeConfig

- (id)initWithHidesHeader:(BOOL)hidesHeader
    hidesStickyCommentBar:(BOOL)hidesCommentBar
            hidesScrubber:(BOOL)hidesScrubber {
    if (!hidesScrubber && FBPEnabled(FBPKeyReelsHideSeekBar)) {
        FBPTraceFire("reels.seekBar.configForced");
        hidesScrubber = YES;
    }
    return %orig(hidesHeader, hidesCommentBar, hidesScrubber);
}

%end

%end // FBPReelsScrubberConfig

// The bar carries Facebook's own suppression, isSuppressedByHost, a stored Bool
// the view reads itself: set on the running app it put the view to hidden with
// alpha 0 without anything else being touched. Setting hidden by hand did not
// hold, because this view overrides isHidden and setHidden: and drives them as
// the reel plays, which is also why it sat somewhere else paused than playing.
%group FBPReelsSeekBarView

%hook FBPPersistentScrubberView

- (void)setIsSuppressedByHost:(BOOL)suppressed {
    if (!suppressed && FBPEnabled(FBPKeyReelsHideSeekBar)) {
        FBPTraceFire("reels.seekBar.unsuppressRefused");
        suppressed = YES;
    }
    %orig(suppressed);
}

%end

%end // FBPReelsSeekBarView

#pragma mark - Keeping it in step

%group FBPReelsChrome

%hook FBVideoHomeUnifiedPlayerViewController

- (void)viewDidLayoutSubviews {
    %orig;
    FBPReelsChromeSync((UIViewController *)self, "reels.chrome.layoutPass");
}

// Fires when the seek bar asks to lay itself out again, which happens without a
// pass of the player's own.
- (void)persistentScrubberViewShouldUpdateLayout {
    %orig;
    FBPReelsChromeSync((UIViewController *)self, "reels.chrome.scrubberPass");
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    FBPReelsChromeSync((UIViewController *)self, "reels.chrome.appeared");
}

// Hiding the caption footer inside _showDynamicFooterInTabBar: and
// _showDynamicFooterInCommentContainer: was tried: it flickered more, not less.

%end

%end // FBPReelsChrome

#pragma mark - Init

void FBPInitReelsChromeHooks(void) {
    // Swift, so it answers to its mangled name.
    Class scrubberView =
        objc_getClass("_TtC31FBShortsSwiftPersistentScrubber35FBShortsSwiftPersistentScrubberView");
    if (scrubberView) {
        FBP_ONCE(gReelsSeekBarView) {
            %init(FBPReelsSeekBarView, FBPPersistentScrubberView = scrubberView);
        }
    } else {
        FBPLogOnce(@"FBShortsSwiftPersistentScrubberView not found — the seek "
                   @"bar is hidden after layout instead");
    }

    // Three BOOLs by value: the encoding is compared whole, so a build that
    // changes the shape loses this and keeps the hiding below.
    Class chromeConfig = objc_getClass("FBShortsHostedItemChromeConfig");
    SEL configInit = @selector(initWithHidesHeader:hidesStickyCommentBar:hidesScrubber:);
    Method configMethod =
        chromeConfig ? class_getInstanceMethod(chromeConfig, configInit) : NULL;
    if (configMethod &&
        strcmp(method_getTypeEncoding(configMethod), "@28@0:8B16B20B24") == 0) {
        FBP_ONCE(gReelsScrubberConfig) { %init(FBPReelsScrubberConfig); }
    } else {
        FBPLogOnce(@"FBShortsHostedItemChromeConfig is not the shape expected — "
                   @"the seek bar is hidden after layout instead");
    }

    Class player = objc_getClass("FBVideoHomeUnifiedPlayerViewController");
    if (player &&
        [player instancesRespondToSelector:@selector(viewDidLayoutSubviews)] &&
        class_getInstanceVariable(player, "_headerContainerView") &&
        class_getInstanceVariable(player, "_persistentScrubberView")) {
        FBP_ONCE(gReelsChrome) { %init(FBPReelsChrome); }
    } else {
        FBPLogOnce(@"Reels unified player chrome ivars not found — "
                   @"header and seek bar stay up with the overlay hidden");
    }
}
