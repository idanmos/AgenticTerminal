# Agentic Terminal - Engineering Audit, Research & Execution Plan

Compiled 2026-06-19. Synthesizes four parallel investigations: (1) a verified code audit (57
findings, adversarially re-checked), (2) a broad competitive/landscape sweep, (3) an Apple
frameworks + deployment-target study, (4) an App Store / notarization compliance audit. Supersedes
the planning sections of `RoadmapAndCompetitiveResearch.md` and `AgentTerminalResearch.md` (still
valid as the original thesis). The build is green and all 73 unit tests pass as of this writing.

---

## 1. Distribution verdict (App Store compliance)

**Two products, two channels, one team.**

| Target | Channel | Why |
| --- | --- | --- |
| macOS app | **Developer ID + notarization** (NOT Mac App Store) | A sandboxed app structurally cannot `forkpty` a login shell, exec arbitrary CLIs (`git`, `lsof`, `claude`, `codex`), drive Terminal.app via Apple Events, or reach arbitrary project dirs. PowerBox/security-scoped grants don't reach inherited children; temporary exceptions are rejected as sandbox-escape. No serious terminal (iTerm2, Ghostty, Warp, Hyper) is on MAS. Hardened Runtime already ON; App Sandbox stays OFF (correct). |
| iOS Remote + Watch app + widget | **iOS App Store** (one record; Watch+widget embedded) | Guideline 2.5.2 is macOS-only; iOS/Watch only transmit command text, execution is on the Mac. Bundle IDs already nest correctly. |

### Compliance remediation checklist
- **[blocker, iOS/Watch/Widget]** Add `PrivacyInfo.xcprivacy` to each target. `UserDefaults` is a required-reason API → declare `NSPrivacyAccessedAPICategoryUserDefaults` with reason `CA92.1` (app-only) / `1C8F.1` (App Group container: Watch app + widget). Add to Copy Bundle Resources. Hard ITMS-91053 gate.
- **[required, all apps]** `ITSAppUsesNonExemptEncryption = false` in each Info.plist (CryptoKit AES/HKDF is exempt) - skips the export-compliance prompt on every upload.
- **[required, Watch+Widget]** Register App Group `group.com.idanmoshe.AgenticTerminalRemote` on the portal App IDs (entitlements already declare it; without portal registration `UserDefaults(suiteName:)` returns nil). Do NOT add to iOS/Mac (they bridge over the network, not the container).
- **[blocker, Mac]** Confirm `get-task-allow` is absent in the Release-signed build (fails notarization otherwise).
- **[required, Mac]** Notarization pipeline: `notarytool store-credentials` once; per release archive (Developer ID + Hardened Runtime + `--timestamp`) → `notarytool submit --wait` → `stapler staple`.
- **[blocker, iOS/Watch/Widget]** Keep Watch/widget `CFBundleShortVersionString`/`CFBundleVersion` in lockstep with the iOS host on every upload.
- **[recommended]** Bump `MARKETING_VERSION` 0.1.0 → 1.0.0 for a public release (cosmetic).
- **[recommended, Mac]** A minimal/empty `AgenticTerminal.entitlements` (Developer ID needs no sandbox; Hardened Runtime is the protection). Do **not** add `com.apple.security.app-sandbox` - it breaks shell spawning.

### Architectural note
Mac App Store is foreclosed by design, not by a missing setting. Reaching it would require replacing
the embedded terminal with a parent-proxied filesystem model, swapping `git` shell-outs for libgit2,
dropping `lsof` and Terminal.app automation - and still couldn't authorize arbitrary `cd`/worktrees.
Treat MAS as out of scope; ship Developer ID.

---

## 2. Verified code audit - 57 findings (2 critical, 3 high, 17 medium, 35 low)

### Critical (security; both in the remote-control trust boundary)
1. **Plaintext mode = unauthenticated shell RCE.** `RemoteControlServer` with the encryption toggle
   OFF replies `.paired` with no key and the advertiser auto-accepts every invitation, so any LAN
   device can send `sendInput`/`launch`/`close`. Gated behind a non-default setting (encryption is
   ON by default), so not exploitable in a stock install - but the plaintext path must be deleted.
2. **Pairing key is offline-brute-forceable.** `RemoteCrypto.deriveKey` runs one fast HKDF pass over
   a 6-digit code (10⁶) with a fixed salt; the proof is a public constant. A passive eavesdropper
   recovers the key in <1s offline. No forward secrecy; key never rotates.

### High
3. **`forkpty` child calls non-async-signal-safe functions** (`setenv`, `strdup`, string interpolation,
   `ProcessInfo`, ARC allocations) → load-dependent deadlock before `exec`. **[FIXED, Batch A]**
4. **Decode failure silently wipes the saved workspace** (`try?` → sample fallback → next save
   overwrites). **[FIXED, Batch A]**
5. **`git`/`lsof` subprocess storm** - no debounce/cancel/timeout; 4×N spawns at launch; stale
   results race. **[FIXED, Batch A]**

### Selected medium
- PTY master-fd recycle race on teardown **[FIXED, Batch A]**
- Classifier substring overmatch (`failed`/`allow`/`blocked`) + chunk-split misses **[FIXED, Batch A]**
- `persist()` synchronous JSON encode + write on MainActor per event (offload pending)
- iOS shared `onOutput` closure clobbers other live terminals on iPad split view
- iOS client has no reconnection/backoff (transient drop → full re-pair)
- Watch `send()` drops command silently if `sendMessage` fails (no `transferUserInfo` fallback)
- `nonisolated(unsafe)` MCSession read off delegate threads; advertiser auto-accepts mid-teardown
- `CustomCommandPanel` seeds `@State` only in `init` → wrong command when switching custom sessions
- No App Sandbox / entitlements on Mac+iOS targets (see §1)

### Batch A - shipped & verified (build green, 73/73 tests, +5 new regression tests)
`forkpty` async-signal-safety · PTY fd-recycle race + restart guard · decode-failure quarantine
(corrupt file backed up, not destroyed) · `git`/`lsof` per-session cancel/dedupe + process timeout +
profile-derived worktree branch prefix (was hardcoded `codex/`) · UTF-8 chunk-boundary buffering ·
classifier whole-word/line matching.

---

## 3. Competitive landscape (mid-2026) & the open lane

The category exploded and stratified; platform vendors are absorbing core orchestration (Anthropic's
rebuilt Claude Code desktop + Remote Control + Agent View; OpenAI's native Codex macOS app). **The
one open lane no funded competitor owns:** a native-macOS-anchored, **LAN-only**, multi-CLI
supervisor with native iPhone **+ Watch** surfaces + reason-classified attention routing + real-time
**pre-spend cost guardrails**. Omnara (the only shipped Watch competitor) archived its repo Feb 2026
and pivoted voice-first - lane vacated, demand proven.

- **Lead with two uncontested pillars:** glanceable cross-agent attention triage ("which of my N
  agents needs me") + a hard pre-spend cost cap. **Multi-CLI breadth is now commoditized** (rivals
  span 5-16 CLIs) → treat as substrate, never the headline.
- **Documented unmet demand to target:** cmux issues #4506/#3090/#896 - notifications need workspace
  name + reason class + truncated prompt + deep-link + per-workspace mute.
- **Honest limit:** LAN-only cannot wake a *suspended/killed* iOS app; that needs APNs or the
  Apple-gated `NEAppPushProvider`. Everything else (Live Activities, Face-ID approval, complications)
  is fully local.

---

## 4. Apple capability matrix & deployment targets

**Recommendation: bump floor to iOS 18 / macOS 15 / watchOS 11** (from 14/17/10). Lowest floor that
unlocks: iOS-18 Control Center "panic-stop all agents" control, broadcast Live Activity push,
watchOS-11 Smart-Stack relevance. Everything else (Live Activities 16.1, interactive buttons via App
Intents 17, Face-ID via LAContext, accessory complications) already works below the floor → the bump
is purely additive; install-base cost negligible for this dev audience. Do **not** over-bump to 26/27.

| Capability | Framework | Min OS | Needs cloud push? |
| --- | --- | --- | --- |
| Live Activity / Dynamic Island | ActivityKit | iOS 16.1 | No (local while app alive) |
| Interactive approve/deny buttons | App Intents (`LiveActivityIntent`) | iOS 17.0 | No |
| Face-ID-gated notification action | UNNotificationAction `.authenticationRequired` | iOS 15 | No |
| Watch blocked-count complication | WidgetKit accessory families | watchOS 9 | No (iPhone relay) |
| Smart-Stack relevance when blocked | WidgetKit `TimelineEntryRelevance` | watchOS 11 | No |
| "Panic-stop all" Control Center toggle | App Intents / Controls | iOS 18 | No |
| Wake a *suspended* phone | APNs / `NEAppPushProvider` | - | **Yes** (or Mac-as-own-APNs) |

**SDK-27 landmine** (when the toolchain that ships SDK 27 lands): `@State` becomes a macro; reordering
init assignments is the WRONG fix. Consult the `swiftui-whats-new-27` skill before touching any
`@State` error. (See memory `apple-deployment-targets`.)

---

## 5. Prioritized roadmap

- **Phase 0 (security):** **DONE (Batch B).** Plaintext RCE path removed + explicit `authorizedPeers`
  gate; pairing attempt-lockout (3) + 180s expiry; key derivation reworked to authenticated ephemeral
  ECDH (Curve25519) + PBKDF2-stretched code binding (interim option), giving forward secrecy w.r.t. the
  code. Encryption is now mandatory (toggle removed). All 3 targets build; +10 crypto tests.
- **Phase 1 (reliability/perf):** **DONE.** Batch A + follow-ups: `persist()` debounced/offloaded
  (hot path), iOS per-session output handlers (iPad split-view fix), iOS reconnection w/ backoff,
  Watch reliable send (errorHandler -> transferUserInfo), `CustomCommandPanel` `.id(session)`.
- **Deployment targets:** **DONE.** Bumped to macOS 15 / iOS 18 / watchOS 11 (all targets build).
- **App Store compliance:** **DONE (code/project side).** Privacy manifests bundled in all 4 targets,
  `ITSAppUsesNonExemptEncryption=false` in both Info.plists. Remaining = release-time/portal steps
  (App-Group portal registration, notarization with credentials) per the checklist in section 1.
- **Phase 2 (moat foundation):** **FOUNDATION DONE.** Claude Code **hooks loopback pipeline** shipped:
  `HookEvent` model + pure `HookEventInterpreter` (classifier replacement, ground-truth signals),
  `HookEventListener` (NWListener loopback HTTP, token-gated, loopback-only), `ClaudeHooksInstaller`
  (non-destructive settings.json merge + backup, opt-in via Settings), `HookSupervisor` (correlates
  `session_id`/`cwd` -> pane, feeds the store). +12 tests. Fully local. Next increment: the blocking
  `PreToolUse` approve/deny round-trip (depends on the phone/watch approval UI).
- **Phase 3 (headline supervision):** remote `PreToolUse` approve/deny → iOS Live Activity +
  lock-screen Face-ID approval (local-while-alive) + watch complication fixes.
- **Phase 4 (breadth + differentiators):** per-CLI adapters (Codex full hooks first; Gemini/OpenCode/
  Amp/Goose; Aider degraded TTY-only) + local cost/token HUD with hard auto-pause.
- **Phase 5 (optional):** Mac-as-its-own-APNs-provider to wake a suspended phone without a 3rd-party cloud.

---

## 6. New Xcode targets to add (and what each unlocks)

| Target | Platform | Unlocks | Priority |
| --- | --- | --- | --- |
| **Widget Extension** | iOS | Home/Lock/StandBy widgets (waiting count, fleet cost, top blocked agent) **+ Live Activity / Dynamic Island** (ActivityKit UI lives here) **+ iOS-18 Control Center control** ("Stop all", "Jump to waiting"). The moat target. | High |
| **App Intents** (in-app or extension) | iOS + macOS | App Shortcuts / Siri / Spotlight ("Stop all agents", "what needs me?", "start Claude in <repo>"); also powers interactive Live-Activity/widget buttons (`LiveActivityIntent`). | High |
| **Notification Content + Service Extension** | iOS | Rich approve/deny notification UI and the `.authenticationRequired` **Face-ID Approve** action; decorate/mutate incoming payloads. | High (with approval flow) |
| **CLI tool target `agentterm`** | macOS | Local control-plane CLI + per-CLI **shim binaries** (`claude`/`codex` shims that auto-inject hooks → zero settings.json editing). Bundled in the .app, prepended to session PATH. | Medium |
| **Login Item / background helper** (`SMAppService`) | macOS | Run the supervisor + menu bar + hooks listener headless at login, so alerts arrive with no window open. | Medium |
| **Widget Extension** | macOS | Desktop / Notification Center widgets mirroring fleet status. | Medium |
| **visionOS app** | visionOS | Spatial "mission control" - agents as windows in space; structurally uncopyable by PWAs. | v2/future |
| Finder Sync ext / Core Spotlight | macOS/iOS | Badge worktree dirs in Finder; index sessions for Spotlight jump. | Nice-to-have |

Skip: tvOS, iMessage, Safari Web Extension (not relevant to this product).

## 7. Future version roadmap

- **v1.0 - Foundation & trust** (shipped this session): security hardening (ECDHE pairing, no plaintext
  RCE), Claude Code hooks pipeline, local cost meter + hard auto-pause cap, menu-bar/Watch attention
  surfaces, panic-stop, sidebar search, reliability/perf fixes, App Store compliance. Channels:
  Mac = Developer ID/notarized, iOS+Watch = App Store.
- **v1.1 - Triage & review:** cross-session attention Inbox, native diff + merge-readiness panel,
  notification panel + jump-to-unread, broadcast-input, Ghostty config reuse, inline images, Cmd+E
  Manager/Focus toggle.
- **v1.2 - Apple-native supervision** (adds the iOS Widget Extension + App Intents targets): Live
  Activity / Dynamic Island, lock-screen Face-ID approve/deny, iOS-18 Control Center panic-stop,
  App Shortcuts / Siri.
- **v1.3 - Observability:** per-agent span waterfall timeline, loop-stall detector, git-backed
  decision ledger, per-CLI adapters (Codex → Gemini/OpenCode/Amp/Goose; Aider degraded).
- **v2.0 - Orchestration & time-travel:** git-native checkpoint/rewind/fork (private refs),
  supervisor MCP server (agents read each other's panes), kanban task dispatch, verification capture
  (WKWebView/ScreenCaptureKit), APFS copy-on-write isolation tier, `agentterm` CLI + shims,
  voice-to-named-session.
- **v2.x / v3 - Reach:** visionOS spatial supervision, multi-Mac fleet, optional team/cloud relay
  (APNs to wake a suspended phone - the one thing LAN-only can't do).

### Decisions needed before Phase 0/2 (see chat)
1. Pairing-key fix scope: interim authenticated-ECDHE vs full SPAKE2 PAKE.
2. Live Activity reliability posture: local-while-alive only, or build Mac-as-own-APNs.
3. Deployment-target bump to iOS 18 / macOS 15 / watchOS 11.
4. Distribution: confirm Developer-ID-for-Mac + App-Store-for-iOS (the only viable path).
