# Mac + iOS Unification Exploration

**Question:** "Combine the macOS and iOS apps under the same target - build one, ship one." Is that feasible, desirable, and what would it take?

**Date:** 2026-06-19
**Status:** Analysis only. No source/build files changed.

---

## TL;DR

**You cannot "ship one" - one product, shipped once, to one channel - and this is a hard Apple constraint, not a project limitation.** The two apps occupy mutually exclusive distribution channels: the Mac terminal *must* be non-sandboxed (Developer ID + notarization, outside the Mac App Store) because it spawns an interactive shell; the iOS Remote *must* be sandboxed (App Store). A single product can't be both sandboxed and not-sandboxed.

You *can* "build one" in the sense of **one codebase / shared package producing two products**, and you can optionally let the iOS Remote *also* run on Mac as a convenience window via "Designed for iPad" or Catalyst - but that Mac window is the *client*, and does not and cannot replace the native terminal server. Recommendation: **keep two product targets; consolidate the ~540 shared lines into a Swift package.** Details below.

---

## 1. Verified target & platform map

Confirmed by reading `AgenticTerminal.xcodeproj/project.pbxproj`, every `*.entitlements`, both `Info.plist` files, and the source tree.

### Targets (5 product targets + 2 test targets)

| Target | Product type | SDK / Deploy | Signing posture | Role |
|---|---|---|---|---|
| `AgenticTerminal` | macOS `.app` | `macosx` / macOS 15.0 | **Hardened Runtime ON, NO entitlements file, NO sandbox** | Server / supervisor |
| `AgenticTerminalRemote` | iOS `.app` | `iphoneos` / iOS 18.0, family `1,2` (iPhone+iPad) | App Group entitlement, sandboxed | Client (App Store) |
| `AgenticTerminalWidget` | iOS app-extension `.appex` | `iphoneos` / iOS 18.0 | App Group | Live Activity + Control Center |
| `AgenticTerminalWatch` | watchOS `.app` | `watchos` / watchOS 11.0 | App Group | Watch client |
| `AgenticTerminalWatchWidget` | watchOS `.appex` | `watchos` / watchOS 11.0 | App Group | Complication / Smart Stack |

Bundle-ID tree confirms the role split: the Mac app is the independent `com.idanmoshe.AgenticTerminal`; everything else nests under `com.idanmoshe.AgenticTerminalRemote(.watchkitapp[.widget] / .widget)`. They are already two product families, not two builds of one app.

### Entitlements / signing facts (each constraint in the brief, verified)

1. **Mac app is NOT sandboxed - CONFIRMED.** There is no `AgenticTerminal/*.entitlements` file, and `CODE_SIGN_ENTITLEMENTS` is absent from both Mac build configs (it is set only for the iOS/Watch targets). No `com.apple.security.app-sandbox` key exists anywhere in the project. `ENABLE_HARDENED_RUNTIME = YES` on the Mac target ⇒ the Developer ID + notarization path (Hardened Runtime is the notarization prerequisite; sandbox is the MAS prerequisite). This is correct and necessary: it forkpty/execve's an interactive shell.
2. **iOS app is sandboxed / App Store - CONFIRMED.** `CODE_SIGN_ENTITLEMENTS = AgenticTerminalRemote/...`; `Info.plist` has `ITSAppUsesNonExemptEncryption=false`, `NSSupportsLiveActivities=true`, App Group `group.com.idanmoshe.AgenticTerminalRemote`. iOS apps are sandboxed by definition. `PrivacyInfo.xcprivacy` present on every shipping target.
3. **Different ROLES, not two builds - CONFIRMED.** Mac = MultipeerConnectivity *advertiser/host* + PTY + hook supervision; iOS = MultipeerConnectivity *browser/client*. See code split below.
4. **Only Mac target uses `PBXFileSystemSynchronizedRootGroup` - CONFIRMED.** Exactly one `fileSystemSynchronizedGroups` entry, on `AgenticTerminal`. iOS/Watch/Widget/RemoteShared use explicit `PBXBuildFile` membership (note the duplicated build-file refs for shared files - same `fileRef`, one entry per target).

### Code split (counts from the Explore sweep; ~9,170 non-test LOC)

| Bucket | Files | LOC | Share | What it is |
|---|---|---|---|---|
| macOS-only | 38 | ~6,300 | **~69%** | PTY (`forkpty`/`execve` in `Terminal/EmbeddedTerminalView.swift`), SwiftTerm NSView, `~/.claude`/`~/.codex`/`~/.gemini`/goose hook installers + listener (`Core/`), MultipeerConnectivity **advertiser** (`Remote/RemoteControlServer.swift`), AppKit/NSWindow/menu bar |
| iOS-only | 12 | ~1,500 | ~16% | MultipeerConnectivity **browser** client, ActivityKit `LiveActivityController`, WidgetKit/Control Center, App Intents/Siri, SwiftTerm **UIView** viewer, RemoteRootView UI, WatchBridge |
| watchOS-only | 10 | ~490 | ~5% | WatchConnectivity relay (no MultipeerConnectivity on watchOS), Watch UI, complication |
| **Shared (`RemoteShared/`)** | **6** | **~540** | **~6%** | Wire protocol, crypto, trust store, models |

**The shared surface is small (~6%).** `RemoteShared/` = `RemoteControlProtocol.swift` (Codable wire enums), `RemoteCrypto.swift` (Curve25519 ECDH + PBKDF2 + HKDF → AES-256-GCM), `PairingTrustStore.swift` (Keychain), `RemoteWorkspaceStats.swift`, `ControlSignals.swift` (App Group IPC), and `AgentActivityAttributes.swift` (the **only** `#if os(iOS)` guard in the whole codebase - ActivityKit is unavailable off iOS). Sharing is currently done by adding the same `fileRef` to multiple targets' Sources phases - it works, but it's the manual-membership tax noted in target memory.

**SwiftTerm** (SPM, `migueldeicaza/SwiftTerm` ≥1.13.0) is linked into *both* the Mac and iOS app targets - Mac uses its NSView (live local terminal), iOS uses its UIView (read-only remote viewer).

---

## 2. The central blocker (read this before the options)

**Can ONE Xcode target/product satisfy both "non-sandboxed Developer-ID Mac terminal that spawns processes" AND "sandboxed App-Store iOS client"? No.**

- An **iOS** app is **always** sandboxed. Non-negotiable.
- The **Mac terminal** cannot function while sandboxed. A sandboxed Mac App Store app *may* call `forkpty()`, **but the child inherits the parent's sandbox**, so the shell is crippled. Apple's own DTS thread shows the exact failure: spawning `zsh` in a sandboxed app yields `zsh: can't set tty pgrp: operation not permitted` and `ls /Users → Operation not permitted` ([Apple Developer Forums 685544](https://developer.apple.com/forums/thread/685544)). It cannot read/write `~/.claude`, cannot run user CLIs on `PATH`, cannot install hooks. App Review additionally "requires that all code within your app be sandboxed" and rejects apps that depend on a non-MAS helper for core functionality (same thread). So the terminal *must* live outside the sandbox ⇒ outside the MAS ⇒ Developer ID + notarization. That is exactly today's Mac config.

A single target carries **one sandbox decision and one set of entitlements** across its destinations. Apple's multiplatform model does merge capabilities into a shared entitlements file and supports per-platform entitlements files for *divergent values* (e.g. App Group prefixes) - but it does **not** let you be sandboxed on one destination and non-sandboxed on another within the same product, nor ship the same product simultaneously to the App Store (sandbox-required) and via Developer ID (sandbox-forbidden-for-this-use). The two distribution channels are mutually exclusive for this product.

**Therefore "ship one" (one product, one channel, shipped once) is impossible.** The most you get is "one codebase, two products, two channels."

---

## 3. Options evaluated

| # | Approach | What actually ships | Sandbox / signing | Effort | Verdict |
|---|---|---|---|---|---|
| A | **Single multiplatform target**, Destinations = {iPhone, iPad, Mac (native)}, `#if os()` everywhere | One target emitting an iOS app + a *native* Mac app | Shared sandbox decision per product. If sandboxed → Mac terminal dies (blocker §2). If not sandboxed → iOS can't ship to App Store. | High | **Not viable.** Collides head-on with the central blocker. Also drags the whole macOS server (PTY, hooks, advertiser) into the iOS link, gated by `#if`. |
| B | **Mac Catalyst** (build the iOS Remote for Mac) | The *iOS client* as a Mac app | Catalyst apps are sandboxed (App Store) or Developer-ID; either way a Catalyst app is the *client*, not the server. Can technically `posix_spawn`, but same sandbox-inheritance crippling as §2 if sandboxed. | Medium | **Wrong tool.** Catalyst would Mac-ify the *client*, which doesn't need it and still wouldn't be the terminal. Irrelevant to the goal. |
| C | **"Designed for iPad"** (run the unmodified iOS Remote on Apple-Silicon Macs via MAS) | The iOS Remote, unchanged, in a Mac window | Pure opt-in in App Store Connect; no new target, no code. Sandboxed iOS runtime. | **~0 (a toggle)** | **Viable as a convenience only.** Gives a Mac *remote-control window*. Does **not** run the server role, **cannot** spawn a terminal, does not replace the native Mac app. MultipeerConnectivity-to-localhost is also unreliable in this mode. |
| D | **Keep two targets; extract shared code into a Swift package/framework** ("build one codebase, ship two products") | Mac `.app` (Dev ID) + iOS `.app` (App Store), both consuming a `RemoteCore` package | Each product keeps its own correct entitlements/sandbox/signing. | **Low–Medium** | **Recommended.** Achieves the realistic goal (less duplication, simpler maintenance) without touching the distribution split. |

Notes:
- **A** is the literal reading of "same target." It is the one that breaks. Even ignoring the blocker, it forces SwiftTerm-NSView, `forkpty`, the hook installers, and MultipeerConnectivity-advertiser to be compiled (or `#if`-stripped) inside the App-Store iOS binary - more attack surface and review risk for zero user benefit.
- **C** sounds like "the iOS app now runs on Mac," and it does - but as the *phone* experience in a window, controlling *some other* Mac. On the same machine it would be a client with no server, which is pointless. It is a nice-to-have for users who want to glance at their fleet from a second Mac, nothing more.
- Universal Purchase (one App Store listing across iOS+Mac) only applies to App-Store products. The native Mac terminal isn't on the App Store, so it can never share a listing with the iOS app regardless of approach.

---

## 4. Does combining make product sense?

The Mac app and iOS app do **different jobs** (server vs client), so "merge them" only makes sense for whichever underlying goal is really driving it:

| Underlying goal | Achievable? | How / cost |
|---|---|---|
| (a) Less code duplication | **Yes** | Option D - extract `RemoteShared` into a package. The duplication today is the ~540 shared lines wired into N targets by hand. |
| (b) One App Store listing | **No** | The terminal isn't (and can't be) on the App Store. Only the iOS family can share a listing, and it already does (Universal Purchase across its own iOS/iPad/Mac-via-DfiPad forms). |
| (c) Simpler builds | **Partially** | A package simplifies *membership* and removes the manual-pbxproj tax. It does not collapse the two schemes/products - `Scripts/run-all.sh` already orchestrates building all three in one command, which is the practical "one build" experience. |
| (d) iOS Remote also running on Mac as a window | **Yes, cheaply** | Option C (toggle) or B (Catalyst, more work). Convenience only; not a replacement for the terminal. |

If the real itch is (a)+(c), Option D answers it. If it's (d), Option C answers it. Nothing answers a literal "one product."

---

## 5. Recommendation

**Keep the two product targets. They are correctly split along the only line that matters: sandbox + distribution channel.** Do two things:

1. **Extract `RemoteShared/` into a local Swift package** (e.g. `Packages/RemoteCore`) consumed by Mac, iOS, Widget, and Watch targets.
   - *Why:* removes the manual-pbxproj-membership tax (the duplicated `fileRef` entries), makes the shared protocol/crypto/models a real versioned module with its own unit-test target, and is the honest form of "build one [codebase]."
   - *Effort:* Low–Medium (~half a day). Move 6 files, declare the package, add it to 4 targets, delete the duplicated Sources entries. Keep the lone `#if os(iOS)` guard in `AgentActivityAttributes` (or split that type so the package stays platform-clean).
   - *Risk:* Low. Pure refactor, no behavior change. Verify all 5 products still build (`Scripts/run-all.sh`) and `RemoteCryptoTests` still passes.

2. **(Optional, ~0 effort) Enable "Designed for iPad"** for `AgenticTerminalRemote` in App Store Connect *if* you want the Remote reachable from a second Apple-Silicon Mac as a window. Set expectations: it's the client, controlling a *different* Mac; it is not the terminal. Skip if MultipeerConnectivity-in-DfiPad proves flaky in testing.

**Do NOT** merge into a single multiplatform target (Option A) or reach for Catalyst (Option B). A collapses into the central blocker; B Mac-ifies the wrong half.

**One-line answer:** Build one codebase - yes (shared package). Ship one product - no, and it's an Apple sandbox/distribution wall, not a project shortcoming: the non-sandboxed Developer-ID terminal and the sandboxed App-Store client can never be the same shipped product.

---

## Sources

- Apple Developer Forums - "Use forkpty from a sandboxed MAS app" (decisive: sandboxed terminal fails `ls /Users → Operation not permitted`, App Review requires all code sandboxed): https://developer.apple.com/forums/thread/685544
- Apple - "Enabling App Sandbox" / child processes inherit parent sandbox: https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/EnablingAppSandbox.html
- WWDC22 "Use Xcode to develop a multiplatform app" (single target → many destinations, merged entitlements): https://developer.apple.com/videos/play/wwdc2022/110371/
- Apple Developer Forums - per-platform entitlements files for divergent App Group prefixes: https://developer.apple.com/forums/thread/727135
- Apple Support - "Use iPhone and iPad apps on Mac with Apple silicon" ("Designed for iPad" is developer opt-in, runs unmodified iOS app): https://support.apple.com/guide/app-store/iphone-ipad-apps-mac-apple-silicon-fird2c7092da/mac
