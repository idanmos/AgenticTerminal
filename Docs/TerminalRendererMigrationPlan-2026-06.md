# Terminal Renderer Research And Plan - 2026-06-21

## Scope

Research branch: `codex/terminal-renderer-research`

Local sources inspected:

- AgenticTerminal at `/Users/idanmoshe/Developer/personal/AgenticTerminal`
- cmux shallow clone at `/tmp/codex-cmux`, commit `af26442`, origin `https://github.com/manaflow-ai/cmux.git`
- Ghostty shallow clone at `/tmp/codex-ghostty`, commit `4749c4e`, origin `https://github.com/ghostty-org/ghostty.git`

Goal: explain why the iOS live terminal corrupts visually on scroll, compare our SwiftTerm approach with cmux/libghostty, and define a practical migration plan.

## Current AgenticTerminal State

AgenticTerminal uses SwiftTerm everywhere:

- macOS: `AgenticTerminal/Terminal/EmbeddedTerminalView.swift` imports SwiftTerm and embeds `TerminalView` in an `NSViewRepresentable`.
- iOS: `AgenticTerminalRemote/RemoteTerminalView.swift` imports SwiftTerm and embeds `TerminalView` in a `UIViewRepresentable`.
- SwiftTerm is pinned at `1.13.0` in `Package.resolved`.

The macOS terminal path correctly propagates terminal geometry:

```swift
func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
    runtime?.resize(cols: newCols, rows: newRows)
}
```

The iOS remote terminal path drops geometry:

```swift
func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
```

The remote protocol only supports:

- subscribe output
- unsubscribe output
- send input

It does not support:

- remote viewport resize
- remote scroll gestures
- authoritative terminal grid echo
- replay reset acknowledgment
- independent mobile-renderer state

The Mac streams raw PTY bytes to the phone by replaying `TerminalRuntime.rawScrollback` and then forwarding live chunks. The phone feeds those bytes directly into SwiftTerm. This makes the iOS view a second terminal emulator attempting to reconstruct the same state without controlling the PTY size.

## Likely Root Cause Of The Screenshot Bug

The screenshot has two symptoms:

1. The terminal content is clipped and narrow at the sides.
2. On scroll, glyphs and lines smear/duplicate instead of repainting cleanly.

The first symptom is explained by missing iOS resize propagation. The PTY remains sized for the Mac or the embedded Mac view, while the iPhone renders into a narrower viewport.

The second symptom is likely SwiftTerm UIKit scrollback repaint/compositing under mismatched geometry and replayed raw state. The iOS SwiftTerm view has no explicit reset before each subscribe, no render coalescing, no authoritative grid, and no remote scroll model. Once the user scrolls, the view exposes stale or repeated glyph layers.

This is not primarily a Claude Code issue. It is our terminal mirror architecture.

## What cmux Uses

cmux is not Ghostty.app, but it embeds Ghostty's engine:

- Native Swift/AppKit app.
- Uses `libghostty` through a `GhosttyKit.xcframework`.
- Reads Ghostty config such as fonts, themes, and colors.
- Current source also includes iOS packages for a Ghostty-backed mobile terminal.

Important cmux files:

- `Packages/macOS/CmuxTerminalCore/Package.swift`
  - Defines `GhosttyKit` as a binary target at `../../../GhosttyKit.xcframework`.
  - Re-vends it via `CmuxGhosttyKit`.
- `Packages/macOS/CmuxTerminal/Sources/CmuxTerminal/Engine/Rendering/GhosttyMetalLayer.swift`
  - Wraps `CAMetalLayer` and instruments drawable production.
- `Packages/iOS/CmuxMobileTerminal/Sources/CmuxMobileTerminal/GhosttyRuntime.swift`
  - Initializes `libghostty` on iOS.
  - Creates a `ghostty_app_t`.
  - Loads iOS-specific Ghostty config.
- `Packages/iOS/CmuxMobileTerminal/Sources/CmuxMobileTerminal/GhosttySurfaceView.swift`
  - Owns the UIKit terminal surface.
  - Processes output with `ghostty_surface_process_output`.
  - Renders through `ghostty_surface_render_now`.
  - Coalesces rendering to avoid backlog.
  - Debounces geometry reports.
- `Packages/iOS/CmuxMobileTerminal/Sources/CmuxMobileTerminal/GhosttySurfaceView+LocalScrollbackScroll.swift`
  - Applies local scrollback movement immediately, then lets Mac authority catch up.

Ghostty's public embedding header is `include/ghostty.h`. It describes itself as an embedding API, not yet a fully general-purpose API. Relevant exported functions include:

- `ghostty_init`
- `ghostty_app_new`
- `ghostty_app_tick`
- `ghostty_config_new`
- `ghostty_config_load_default_files`
- `ghostty_config_finalize`
- `ghostty_surface_new`
- `ghostty_surface_process_output`
- `ghostty_surface_render_now`
- `ghostty_surface_set_size`
- `ghostty_surface_size`
- `ghostty_surface_text`
- `ghostty_surface_text_input`
- `ghostty_surface_mouse_pos`
- `ghostty_surface_mouse_scroll`

## Comparison

| Area | AgenticTerminal Today | cmux / Ghostty Path |
| --- | --- | --- |
| Terminal engine | SwiftTerm | libghostty |
| Mac renderer | SwiftTerm NSView | Ghostty Metal renderer |
| iOS renderer | SwiftTerm UIView | Ghostty UIKit/Metal surface in current cmux source |
| Config reuse | None | Reads Ghostty config |
| Resize model | Mac resizes PTY, iOS drops resize | Mobile reports grid, Mac echoes effective grid |
| Scroll model | SwiftTerm local scroll only | Local scrollback plus forwarded scroll gestures |
| Replay model | Raw byte replay into SwiftTerm | Raw bytes into libghostty mirror, with render/grid controls |
| Risk | Low integration cost, visible rendering bugs | Higher integration cost, stronger terminal foundation |

## Recommendation

Do not jump straight to a full libghostty replacement. Use a staged approach:

1. Fix the current SwiftTerm iOS mirror so the product is usable.
2. Add instrumentation and tests around remote terminal geometry.
3. Spike libghostty in isolation behind a renderer protocol.
4. Decide whether to migrate Mac only, iOS only, or both.

The immediate screenshot bug is probably fixable without replacing SwiftTerm. A full libghostty move should be treated as a renderer re-platform.

## Phase 1 - Fix SwiftTerm Remote Geometry

Target: 1-2 focused sessions.

Changes:

1. Add a remote resize command:

```swift
case resizeTerminal(sessionID: UUID, cols: Int, rows: Int)
```

2. Handle it in `RemoteControlServer.handle`:

```swift
store.runtime(for: session).resize(cols: cols, rows: rows)
```

3. Implement iOS `sizeChanged` in `RemoteTerminalView.Coordinator`:

```swift
func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
    guard newCols > 0, newRows > 0 else { return }
    Task { @MainActor in
        client.send(.resizeTerminal(sessionID: sessionID, cols: newCols, rows: newRows))
    }
}
```

4. Debounce duplicate resize messages on iOS.

5. Reset the iOS terminal before a fresh replay. The macOS wrapper already does this with `ESC c` before switching runtimes; the iOS wrapper should do the same on new subscription or view creation.

6. Clamp resize frequency. Rotation, keyboard appearance, navigation bar transitions, and SwiftUI layout settling can produce multiple intermediate sizes.

Tests:

- Protocol encode/decode test for `resizeTerminal`.
- Server handler test that resize calls the runtime for the selected session.
- iOS coordinator unit seam if practical, otherwise a focused manual simulator test.
- Manual test with Claude Code in the iOS live terminal:
  - open live terminal
  - rotate device
  - scroll
  - type input
  - verify no duplicated glyphs

Expected result:

- Fix clipped/wrapped terminal output.
- May reduce or eliminate scroll smear.
- Still keeps SwiftTerm rendering limitations.

## Phase 2 - Make Remote Replay Explicit

Target: 1-2 sessions after Phase 1.

Current replay is implicit: subscribing triggers raw scrollback observer replay. Make it explicit:

1. Add `terminalReplayStarted(sessionID:)` and `terminalReplayFinished(sessionID:)` events, or a single output event with `isReplay: Bool`.
2. On iOS:
   - reset terminal at replay start
   - feed replay chunks
   - allow live chunks after replay finish
3. Prevent duplicated handler registration from feeding the same replay twice.
4. Record the terminal size requested by each mobile client.

Tests:

- Subscribing twice should not double-feed scrollback.
- Reconnect should clear old emulator state before replay.
- Switching sessions should reset state.

Expected result:

- Cleaner reconnect behavior.
- Less state corruption when SwiftUI recreates the representable.

## Phase 3 - Add Remote Scroll Semantics

Target: 2-4 sessions.

SwiftTerm local scroll is not enough for a remote terminal if the Mac PTY and phone mirror can diverge.

Add:

```swift
case scrollTerminal(sessionID: UUID, lines: Double, col: Int, row: Int)
```

For normal shell scrollback, keep local SwiftTerm scrolling if it is stable after Phase 1. For alternate-screen TUIs, forward scroll as mouse wheel/input to the Mac side.

cmux's model is a good reference:

- iOS applies local scrollback immediately.
- iOS also forwards scroll lines and grid cell.
- Mac applies the authoritative scroll/mouse event.
- The mirrored output converges after Mac response.

Expected result:

- Better TUI behavior.
- Less mismatch between local iOS scrollback and Mac terminal state.

## Phase 4 - Define A Renderer Abstraction

Target: before any libghostty spike touches production UI.

Create an internal protocol boundary that describes what AgenticTerminal needs:

```swift
protocol TerminalRendererView {
    func feed(_ bytes: [UInt8])
    func reset()
    func focus()
    var onInput: ((Data) -> Void)? { get set }
    var onResize: ((Int, Int) -> Void)? { get set }
}
```

Use it conceptually first. Do not over-abstract the current SwiftTerm code if the phase only needs one renderer. The point is to isolate future Ghostty work from `RemoteControlClient`, `TerminalRuntime`, and view hierarchy decisions.

## Phase 5 - libghostty Spike

Target: separate branch after Phase 1 and Phase 2 are verified.

Build a disposable proof of concept:

1. Add a local `GhosttyKit.xcframework` integration outside production targets.
2. Create a minimal macOS view that:
   - calls `ghostty_init`
   - creates config and app
   - creates a surface
   - feeds PTY bytes with `ghostty_surface_process_output`
   - renders through Metal
3. Create a minimal iOS view that:
   - creates a Ghostty runtime
   - processes streamed bytes
   - calls `ghostty_surface_render_now`
   - handles resize and scroll gestures
4. Keep this behind a compile-time flag or prototype target.

Do not vendor cmux code. Use it as architecture reference only. cmux and Ghostty licensing must be reviewed before copying any code.

Spike questions:

- Can we build GhosttyKit reproducibly for macOS and iOS?
- Does the Ghostty embedding API remain stable enough for us?
- What is the app size impact?
- What is the minimum supported iOS version?
- Does Ghostty support our desired remote mirror without owning the PTY process locally?
- Can we keep the Mac app Developer ID distribution path clean?
- Can we keep the iOS remote App Store-safe?

Success criteria:

- Render Claude Code output without corruption on iPhone.
- Resize round-trip works.
- Scrollback works.
- Input works.
- App backgrounds and foregrounds without wedging rendering.
- No multi-second render backlog under rapid output.

## Phase 6 - Decide Migration Shape

Options:

### Option A - Keep SwiftTerm, harden remote

Best if Phase 1 and Phase 2 fix the screenshot bug.

Pros:

- Lowest risk.
- No new binary dependency.
- No licensing complexity.
- Fastest path to product stability.

Cons:

- We keep SwiftTerm rendering limitations.
- No Ghostty config compatibility.
- Less competitive performance story.

### Option B - libghostty only for iOS remote

Best if SwiftTerm iOS remains unstable but Mac terminal is acceptable.

Pros:

- Directly targets the screenshot bug.
- Lets iOS match cmux's stronger mobile model.
- Avoids replacing Mac terminal process/runtime yet.

Cons:

- Mac and iOS use different terminal emulators.
- Raw replay compatibility must be tested hard.
- iOS Ghostty integration has more lifecycle/GPU complexity.

### Option C - libghostty for Mac and iOS

Best if terminal quality becomes a strategic differentiator.

Pros:

- Strongest terminal foundation.
- Ghostty config reuse.
- Competitive with cmux on renderer quality.
- One terminal engine across Mac and phone.

Cons:

- Largest implementation.
- Build/distribution/licensing complexity.
- Likely touches the core app architecture, tests, and release process.

Recommended decision path:

1. Ship Phase 1 and Phase 2 first.
2. If iOS is stable, defer libghostty.
3. If iOS is still visibly bad, run Option B spike.
4. Only choose Option C if Mac terminal quality or Ghostty compatibility becomes a major product goal.

## Verification Matrix

Run after Phase 1 and after any renderer spike:

- `xcodebuild test -scheme AgenticTerminal -destination 'platform=macOS'`
- `xcodebuild build -scheme AgenticTerminalRemote -destination 'generic/platform=iOS'`
- Manual iPhone simulator/device:
  - Claude Code long output
  - Codex long output
  - split/rotate/keyboard show-hide
  - scroll normal shell history
  - scroll alternate-screen app
  - disconnect/reconnect
  - switch sessions
  - background/foreground during output

Visual acceptance:

- No duplicated glyph layers on scroll.
- No side clipping after resize settles.
- Prompt stays aligned.
- Full-width TUI draws correctly.
- Input and special keys still work.

## Immediate Next Task

Implement Phase 1:

1. Add `resizeTerminal` to `RemoteCommand`.
2. Handle it in `RemoteControlServer`.
3. Send it from iOS `RemoteTerminalView.sizeChanged`.
4. Reset iOS terminal on view creation/subscription.
5. Add tests where the current architecture allows.
6. Build both Mac and iOS targets.

