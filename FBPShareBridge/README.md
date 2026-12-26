# FBPShareBridge — the share-sheet compatibility shim

A second, deliberately tiny dylib. `build.py` injects it into Facebook's
`ShareExtension.appex` and into no other bundle. Without it, picking Facebook in
another app's share sheet closes the sheet again at once.

It is the share sheet's half of the same sideload compatibility layer
`src/PluginsInject/` installs in the app. If you are reading about the
notification service instead, that is
[`FBPNotifyBridge/README.md`](../FBPNotifyBridge/README.md).

---

## What breaks without it

Share a photo from Photos, pick Facebook, and the sheet shuts. Nothing is
posted and no error is shown.

The extension aborts before its view controller is ever built. The chain is
Facebook's own:

1. No signer's provisioning profile can grant `group.com.facebook.Facebook`.
   The identifier belongs to Meta, and an app group is granted to the team that
   owns it.
2. So inside the appex,
   `-[NSFileManager containerURLForSecurityApplicationGroupIdentifier:]`
   returns `nil`.
3. `FBMobileConfigGetContainerPath` hands that `nil` to `FBFatal`, with
   Facebook's own words: *"shared container url cannot be nil, please update
   provisioning profile"*.

The app itself never hits this, because `SideloadFix.xm` has redirected that
call since long before. An extension is a separate process and carries none of
the tweak, so it walked straight into it.

A jailbroken install is unaffected: the entitlements are Facebook's own, the
container is real, and this dylib stands down (see
[An original-entitlements install needs none of this](#an-original-entitlements-install-needs-none-of-this)).

---

## Why it is a separate dylib and not FBPNotifyBridge

The notification bridge solves a near-identical problem and was the obvious
thing to reuse. Reusing it killed four more extensions.

`FBPNotifyBridge` contains `GroupDefaultsMirror.xm`, and that file holds a
`%hook`. One logos hook is enough to make theos link the whole target against
CydiaSubstrate, **by absolute path**:

```
/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate
```

No sideloaded device has that directory, and an `LC_RPATH` cannot rescue an
absolute path. dyld then refuses to start the extension at all:

```
termination.namespace "DYLD", indicator "Library missing"
"Library not loaded: /Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate"
```

Injecting it into every appex took down the share sheet and all four widget
extensions. `--weak` on the appex's load command does not help: weak covers *a
missing dylib*, not *a missing dependency of that dylib*.

So this one links Foundation, Security, MobileCoreServices and UIKit, and
**nothing may ever add a logos directive to it**. The Makefile enforces that
rather than trusting the rule:

```bash
make -C FBPShareBridge/src check
# FBPShareBridge: no Substrate dependency
```

`SecRebinds.xm` is named `.xm` but declares no hook, which is why it is allowed.

`build.py` also rewrites the Substrate path to `@rpath` on anything it injects,
so `FBPNotifyBridge` survives today either way. The check stays because a crash
at launch is not a degraded feature.

---

## What it redirects

The mapping is the one `SideloadFix.xm` installs in the app, and the two
processes must agree on every path. **Change one, change both.** That is also
why the Makefile compiles `src/PluginsInject/Paths.mm` itself rather than
copying its logic: a divergence would mean the app and the share sheet writing
where the other never reads.

### The App Group container

`containerURLForSecurityApplicationGroupIdentifier:` is exchanged. It answers
with a stand-in inside the signer's own group container and never returns
`nil`, since a `nil` is the abort this dylib exists to prevent.

The directory is prepared, not merely created: a real group container comes
with `Library/Caches` and `Library/Preferences`, and callers do not make them
before writing.

If the signer's profile declares no usable group at all, the fallback is the
extension's own `Documents`. That works, but it **shares nothing with the app**,
so the sheet may ask you to log in. The log says so in as many words.

### The group-suite defaults

`-[NSUserDefaults _initWithSuiteName:container:]` is exchanged, so a suite whose
name starts with `group` resolves under the same stand-in container. Without
`Library/Preferences` underneath it the suite reads back empty and loses every
write, which is what `prepareDefaultsContainer` is for.

The replacement is named `initFBPShareWithSuiteName:container:`. The `init`
prefix is deliberate: it puts the selector in ARC's init method family, matching
the one it is exchanged with. A raw IMP would not.

### The keychain

`rebindSecFuncs()` from `SecRebinds.xm` rewrites the access group on every
`SecItem*` call. This is what makes the sheet see that you are already signed
in: with the container redirect alone it opened and said *"You need to be
logged in to the Facebook app to share this photo"*, because the session
Facebook looks for is a keychain item, not an App Group file.

Install order matters and matches `PluginsInject.mm`:

1. `fbpProcessHasOriginalEntitlements()` — an XPC round trip that must not
   begin inside a keychain call;
2. `rebindSecFuncs()`;
3. `fbpResolvedAccessGroup()` — which calls the **original** `SecItem*`
   functions, so it only works once the rebinds are in.

### An original-entitlements install needs none of this

`fbpShouldLeaveAppGroupAlone()` answers yes when the process really holds the
group, which is the case on a jailbroken install. Every redirect then forwards
to the original implementation untouched. Rewriting there would be destructive:
the app would be sent to a container the real extension never reads.

---

## Two things that are not about containers

### The empty card iOS 27 draws behind the sheet

`FBComposerLiteLaunchViewController` carries no content of its own. The real UI
is put over it by `FBComposerLiteNavigationController` as a custom bottom sheet,
and the host app is meant to show through everywhere else.

iOS 27 wraps the extension's root in a formSheet regardless, and paints that
card's `UIDropShadowView` with `systemBackgroundColor`. The screen above the
panel becomes a solid slab. iOS 18 shows the host through the same sheet, so
this is only visible on the newer one.

`viewDidLayoutSubviews` is exchanged and the card is cleared on every pass,
because UIKit repaints it on a trait change. Its layer shadow is zeroed with it,
and the `_UIRoundedRectShadowView` beside it is hidden, since a shadow around a
cleared card rings nothing.

The guard that it is already clear matters: UIKit fades the same view out on
dismissal, and overwriting that fade would fight the animation.

### Light mode pinned in the appex

Facebook ships `UIUserInterfaceStyle = Light` in the share extension's own
`Info.plist`. UIKit applies that process-wide before any code of ours runs, so
the sheet stayed white in dark mode and no runtime hook could change it.

`build.py` rewrites the key to `Automatic` in the same unzip pass that adds this
dylib. It is not a change this dylib can make.

---

## Build and injection

Built on its own, not as a target of the root `Makefile`. A second target there
would be packaged into the `.deb`, and `cyan` would inject this dylib into the
main binary as well, installing every redirect twice.

```bash
make -C FBPShareBridge/src FINALPACKAGE=1
# -> FBPShareBridge/src/.theos/obj/FBPShareBridge.dylib
```

`build.py` copies that to `packages/FBPShareBridge.dylib` and injects it into
the appex inside the IPA: the dylib is added to
`PlugIns/ShareExtension.appex/`, a load command is written at
`@executable_path/FBPShareBridge.dylib`, and the appex binary is re-fakesigned.
Skip it, and the notification bridge with it, using:

```bash
NSE_BRIDGE=0 python3 build.py
```

The file name is fixed. The appex loads it by the name written into its load
command, so a renamed copy is a copy the extension will not find. A `--debug`
build leaves it alone for that reason, while every package around it gains
`-Debug`.

---

## Tracing it on a device

Every line goes to `os_log` under the subsystem `com.shajon.fbplus`, category
`FBPSHARE`, so a failure this early still leaves a trail in the device console:

```bash
idevicesyslog -u <udid> | grep FBPSHARE
```

The same lines also go to the shared trace file the Settings page exports, which
is the only way to read this process without a Mac attached. The trace is
compiled into every build; the Logs screen decides what is recorded.

Worth looking for:

| Line | What it tells you |
|---|---|
| `loaded into <bundle id> (container=1, suite=1, ...)` | both redirects installed |
| `container <group> -> <path>` | which stand-in the sheet is using |
| `... (no signer group; NOT shared with the app)` | the Documents fallback; expect a login prompt |
| `keychain access group: <group>` | the rebinds resolved |
| `sheet-card hook installed: 1` | the iOS 27 card will be cleared |

A `container=0` or `suite=0` means the selector was not found on the class and
that redirect is not in. The line names which.

---

## What is still rough

- The Documents fallback shares nothing with the app, so on a signer with no
  app groups at all the sheet will ask for a login every time. It is still
  better than the abort it replaces.
- Only `com.apple.share-services` is served. The constructor checks the
  extension point and returns immediately in any other appex, so a signing tool
  that injects into every extension cannot start this shim in the wrong one.
