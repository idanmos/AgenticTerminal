# Omnara - Competitive Mining

_Research date: 2026-06-19. Read-only competitive analysis for AgenticTerminal._

Omnara (YC S25) is the closest "mobile control for coding agents" competitor we have. Their
architecture is **cloud-relay** and fundamentally different from our **local-first / LAN-only** stance,
so we mine them for **features, UX, onboarding, notification design, and product framing - not
architecture**. They also pivoted away from the dev-supervision app toward voice-first in early 2026;
that pivot is itself a signal worth reading.

## Source reliability note

| Source | Access | Reliability |
|---|---|---|
| GitHub repo (`omnara-ai/omnara`) | Fetched; **archived ~2026-02-02** | High for the OSS state; stale for current product |
| omnara.com homepage | Fetched but JS-rendered, mostly empty | Low - only the tagline came through |
| omnara.com/resources page | Fetched but mostly empty | Low |
| omnaradocs.com | Fetched, good content | Medium-High (current product) |
| App Store (US listing) | Fetched, good content | High |
| Play Store | **Could not extract** (JS-truncated both attempts) | Unavailable - flagged below |
| YC launch page | Fetched, good content | High for original positioning |
| Third-party (hiretop, search) | Fetched/searched | Medium - corroborating, not primary |

Where a claim rests only on a stale or secondary source, it's flagged inline.

---

## 1. What Omnara is / was, and the pivot

**Original product (2025 - early 2026): "Mission Control / command center for your AI agents."**
You start Claude Code (or Codex) in your terminal, and Omnara mirrors that session to a web dashboard
and mobile app so you can monitor, review diffs, and approve next steps from your phone. Tagline on the
YC launch: _"Run Claude Code from anywhere and switch seamlessly between devices."_ (YC launch page).

**Architecture (original, the part we do NOT copy):** a **CLI wrapper** that parses Claude Code session
files at `~/.claude/projects` and watches terminal output, then **streams all agent and user messages via
SSE to Omnara's cloud platform**, where the phone/web client reads and responds (YC launch page; GitHub
README). So it is a **cloud relay**: agents report to Omnara's backend; you control them through their
servers. Also offered: a **Python SDK** (`OmnaraClient`), a **REST API** (HTTP POST with a
`requires_user_input` flag), **MCP** config, an **n8n "Human in the Loop" node**, and **GitHub Actions**
remote launch (GitHub README). Three CLI modes: Standard (full terminal passthrough), Headless
(dashboard-only), Server (remote launching) (GitHub README).

**Tech stack:** Python 3.10+ backend, PostgreSQL, TypeScript/React frontend, React Native mobile, Docker.
Apache-2.0 licensed. Repo had ~2.6k stars, 74 releases, last `v1.7.0` on 2025-11-09 (GitHub README).

**Business model:** Free tier (10 agent sessions/month) and Pro at **$9/month** unlimited (YC launch
page, GitHub README). The new platform reportedly starts around **$29/mo** (secondary search result;
treat as approximate - I could not confirm on omnara.com directly).

**The pivot (~Feb 2026):** The OSS repo was **archived 2026-02-02** with a notice that the team moved to a
**voice-first platform built on the Claude Agent SDK instead of wrapping the Claude Code CLI** (GitHub
README archive notice). Stated rationale, paraphrased from the notice and corroborating coverage: the SDK
is **more stable across model/tooling updates** than scraping the CLI's session files and terminal output
(hiretop; search corroboration). Legacy web dashboard kept alive at claude.omnara.com through end of 2025
(requires v1.7.0); paying customers offered refunds or 2 months free credit on the new platform (GitHub
README).

**Why this matters for us:** their original moat was the CLI-scraping bridge - brittle by construction
(every Claude Code session-file or terminal-format change could break it). That brittleness is plausibly
*the* reason they abandoned it for the Agent SDK and reframed around voice. **Our hooks pipeline is the
ground-truth alternative to CLI scraping** - we get structured blocked/waiting/done events from the agent
itself, so we don't inherit the fragility that arguably pushed Omnara off this product.

---

## 2. Full feature inventory (everything they shipped)

Consolidated across the OSS app and the current mobile app.

**Monitoring & dashboard**
- Real-time agent activity feed / dashboard; multi-agent view (GitHub README, docs)
- Session history and **session pinning** (App Store v2.0.4)
- Parallel agent management from one mobile dashboard (docs)

**Two-way communication / human-in-the-loop**
- Agent asks a question -> user answers from phone/web; `requires_user_input` flag drives it (GitHub README, YC)
- One-tap **approve / reject** of next steps and changes (YC launch page)
- **Git diff viewing** + approval on mobile (YC launch page)
- **Smartwatch approval** of actions (docs; Apple Watch support added App Store v2.0.5)

**Notifications**
- Real-time **push notifications** when the agent needs input (YC, GitHub README)
- Email and SMS mentioned (GitHub README - secondary; unverified depth)

**Voice (the pivot's centerpiece)**
- **Voice Coding Mode** - natural two-way voice interaction ("No prompts. No syntax. Just talk.")
  (App Store feature bullet; docs). Positioned for coding while commuting.
- **Speech-to-text** dictation (App Store v2.0.4)

**Session continuity / execution**
- **Seamless Cloud Sync + Local Handoff** - switch between local and cloud execution, context and
  uncommitted code preserved even if the laptop goes offline (App Store; docs)
- **Headless execution** - agent runs as a background process, resilient to restarts/network drops (docs)
- Agents continue running **in the cloud** when your machine is offline (hiretop)
- No SSH / port-forwarding / tunneling required (hiretop)

**Agent orchestration**
- **Agent Orchestration / Orchestrator mode** - agents spawn **sub-agents that run in parallel** to break
  down complex tasks (App Store; docs)

**Previews & integrations**
- **Live localhost preview** - view your dev server on your phone (App Store)
- **GitHub** - trigger a repo session from your phone; GitHub Actions remote launch with auto PR creation
  (docs; GitHub README)
- **n8n** human-in-the-loop node; **MCP**; Python SDK; REST API (GitHub README)

**Platforms**
- iOS/iPadOS (iOS 15.1+), macOS 12+ (M1), **watchOS 10+** (App Store); Android (Play Store - listing not
  verifiable, see note); Web dashboard; CLI; Voice (docs)

**App Store specifics (US listing):** Name _"Omnara: Claude & Codex Mobile,"_ subtitle _"Claude Code &
Codex on the go."_ Free. **4.4 / 5 from 32 ratings.** Recent reviews praise staying in-session while away
and fast shipping cadence. Version history: 2.0.0 (Jan 27) reliability; 2.0.4 (Mar 6) speech-to-text + UI
revamp + session pinning; 2.0.5 (Apr 7) perf + **Apple Watch support**. (App Store)

> Play Store note: I could not extract the Android listing (JS-truncated on two fetch attempts). Feature
> parity with iOS is likely but **unconfirmed**, as are Android-specific install counts/ratings.

---

## 3. Side-by-side vs AgenticTerminal

### What Omnara has that we DON'T (yet)
| Omnara feature | Notes for us |
|---|---|
| **Voice / two-way voice mode** | Their flagship now. We have Watch quick-replies + dictation but no conversational voice loop. |
| **Live localhost preview on phone** | Stream the agent's dev server to the supervising device. We have none. |
| **Cloud handoff / agent keeps running when laptop sleeps** | Off-strategy for us (needs cloud) but a real user benefit they advertise. |
| **Agent orchestrator / sub-agent spawning** | We run parallel CLIs in panes; we don't model parent->child sub-agent trees. |
| **GitHub session trigger + auto PR from phone** | We have a diff/merge-readiness panel but no remote PR creation. |
| **Web dashboard** | We are macOS-app + iOS/Watch only; no browser client. |
| **Public SDK / REST API / n8n / MCP surface** | We have a hooks pipeline but no documented third-party integration surface. |
| **Android client** | We are Apple-only by design. |

### What WE have that they DON'T
| Our feature | Why it's an edge |
|---|---|
| **Local-first, LAN-only, no cloud account, E2E-encrypted pairing** | Nothing leaves the LAN. Strong privacy/enterprise story Omnara structurally can't match. |
| **Ground-truth lifecycle hooks** (blocked/waiting/done) across Claude Code/Codex/Gemini/goose | Structured events, not CLI scraping - the fragility that likely sank their v1. |
| **Multi-CLI breadth** (Claude Code, Codex, Gemini, goose) | Omnara is Claude Code + Codex only. |
| **Local cost meter + hard auto-pause cost cap** | Omnara shows no cost guardrails at all. Unique pillar. |
| **Cross-session attention Inbox / glanceable triage** | Their dashboard is per-agent feed; we lead with cross-agent triage. |
| **Apple-native depth**: Live Activities (Dynamic Island/lock screen), iOS-18 Control Center, Siri/Spotlight App Shortcuts, Watch complications + Face-ID approval | Far deeper OS integration than their RN app. |
| **Native git-worktree-per-pane isolation** | First-class on the server; they don't model this. |

### Where each is better/worse
- **Omnara better at:** voice UX, location-independence (cloud failover), live preview, breadth of
  integration surface (web/SDK/API/Android), and onboarding simplicity (`pip install omnara && omnara`).
- **We're better at:** privacy/security posture, ground-truth status fidelity, multi-CLI coverage, cost
  control, cross-agent attention triage, and Apple-native supervision polish.

---

## 4. What we can take (ranked)

### Clearly worth taking

**T1. Mobile git-diff review + one-tap approve/reject as the core supervision verb.**
What: when an agent is blocked on a change, show the diff on phone/Watch and let the user approve or
reject in one tap. Why it fits: our hooks already emit blocked/waiting events and we have a native
diff/merge panel on Mac - this extends that to the remote client over our existing encrypted channel,
no cloud needed. Effort: **Medium** (diff payload over MultipeerConnectivity + a mobile diff viewer; Watch
gets a condensed summary + approve/reject we already scaffold for quick replies). Adaptation: cap diff
payload size for the LAN transport; render hunks natively rather than streaming a terminal.

**T2. "Agent never stalls" framing as the product's emotional promise.**
What: their entire pitch is _"so your coding agent never stalls."_ It's a sharper one-liner than ours.
Why it fits: pairs perfectly with our attention-Inbox pillar - we already detect stalls via hooks
faster/more reliably than CLI scraping. Effort: **Trivial** (positioning/copy). Adaptation: lead with
_"never stall, never leak"_ - fuse their stall promise with our local-first privacy edge.

**T3. Apple Watch approval flow (not just replies).**
What: approve/reject/answer a blocking agent directly from the watch face/complication. Why it fits: we
already ship Watch complications + quick replies and Face-ID approval on iOS; promoting *approval* (not
just text reply) to the Watch is a small step and a real differentiator Omnara also reached (v2.0.5).
Effort: **Low-Medium**. Adaptation: gate destructive approvals behind wrist-detect / double-tap confirm.

**T4. Session pinning + cleaner session history in the mobile client.**
What: pin the agents you care about to the top; persistent session list. Why it fits: complements our
cross-session Inbox - pinning = manual priority on top of automatic triage. Effort: **Low**. Adaptation:
sync pin state across Mac/iOS/Watch over our pairing channel.

**T5. Live localhost preview over the LAN.**
What: stream the agent's dev server (e.g. localhost:3000) to the supervising phone. Why it fits
beautifully: **the dev server is already on the LAN** - we can proxy it through our paired connection with
zero cloud, turning a cloud-only Omnara feature into a local-first advantage. Effort: **Medium-High**
(local reverse-proxy + a webview in the iOS app; security-scope it to paired devices). Adaptation: only
expose to authenticated paired peers; never to the open network. **Re-verify App Store compliance**
(arbitrary-content webview, ATS) per our standing memory note.

**T6. Onboarding simplicity benchmark.**
What: their `pip install omnara && omnara` one-liner is the bar for "time to first supervised agent." Why
it fits: our server is a Mac app, but the *pairing* flow should be equally frictionless (QR/Handoff,
one-tap). Effort: **Low** (UX polish + measure). Adaptation: a guided "pair your phone" first-run.

### Interesting but risky / off-strategy

**R1. Voice / two-way voice mode.** Their pivot centerpiece, and genuinely good for hands-free/commute
review. But it's a large build (STT/TTS + conversational loop), and doing it *fully local* (no cloud STT)
is hard on-device. Treat as a **later, optional** layer; if pursued, lean on Apple's on-device Speech
framework to keep the local-first promise. Effort: **High**. Risk: scope creep, and it's the exact area
where Omnara is strongest - hard to differentiate.

**R2. Cloud handoff / agent keeps running when laptop sleeps.** A real benefit, but **directly violates
our local-first moat** - it requires the agent's session to live somewhere reachable when the Mac is off.
**Avoid as designed.** A local-only analog: a "keep-awake while agents are active" power-assertion on the
Mac so sessions survive lid-close on AC, surfaced as a setting. Effort: **Low** for the analog.

**R3. Public SDK / REST API / n8n / MCP integration surface.** Expands reach but also expands attack
surface and pulls against "nothing leaves the LAN." If ever done, keep it **on-device / localhost-bound**
and authenticated. Effort: **Medium**. Risk: dilutes the privacy story; defer.

**R4. Agent orchestrator / sub-agent spawning.** Conceptually nice, but our pane+worktree model already
covers parallelism, and modeling sub-agent trees adds UI complexity. **Defer** until users ask.

**R5. Web dashboard / Android.** Off-strategy. Our differentiation *is* Apple-native depth; a browser/
Android client would dilute focus and can't carry Live Activities/Watch/Face-ID. **Skip.**

---

## 5. What to avoid / lessons from their pivot

1. **Don't scrape the CLI for state.** Omnara's v1 bridged by parsing `~/.claude/projects` session files
   and terminal output - brittle against every Claude Code update, and a plausible driver of their pivot
   to the Agent SDK. **Our hooks pipeline is the correct, durable approach** - protect and deepen it; do
   not regress toward output-scraping for any new agent.

2. **Don't take the cloud relay.** Their whole control path runs through Omnara's servers. That's the one
   thing we deliberately reject. Every "take" above is reframed to ride our **LAN-only, E2E-encrypted**
   channel. Cloud handoff and the public API are off-strategy for exactly this reason.

3. **Don't bet the product on a single fragile bridge.** They had one integration mechanism (CLI wrapper)
   and when it became untenable they had to archive and pivot. Our multi-CLI + hooks + native-OS approach
   is more defensible; keep that breadth.

4. **Voice is a tempting but crowded pivot target.** Omnara abandoned dev-supervision-as-the-pitch and
   reframed around voice ("No prompts. No syntax. Just talk."). That suggests supervision alone was hard
   to monetize as a standalone. **Lesson for us:** keep our two concrete, defensible pillars
   (cross-agent attention triage + hard cost guardrails) as the lead - they're things Omnara never had -
   rather than chasing voice as the headline.

5. **Watch the monetization signal.** Free + $9/mo didn't appear to sustain the original product
   (pivot + reported jump toward ~$29/mo on the new platform - secondary, unconfirmed). Validates that
   thin "mobile control" alone is a weak paywall; our cost-guardrail pillar is a stronger value anchor.

---

## Source map

- **GitHub `omnara-ai/omnara` (archived 2026-02-02):** architecture (CLI wrapper, SSE-to-cloud, session-
  file parsing), SDK/REST/MCP/n8n/GitHub Actions, three CLI modes, tech stack, Apache-2.0, $0/$9 pricing,
  archive/pivot notice. _Stale for current product._
- **App Store (US, `id6748426727`):** name/subtitle, feature bullets (Mobile Control, Claude+Codex, Cloud
  Sync+Local Handoff, Live Localhost Previews, Voice Coding Mode, Agent Orchestration), 4.4/32 ratings,
  version history (2.0.0 / 2.0.4 / 2.0.5 incl. Apple Watch + speech-to-text + session pinning).
- **YC launch page:** original positioning, the stall problem, SSE/CLI-wrapper architecture, push
  notifications + diff + approve, founders (Ishaan Sehgal, Kartik Sarangmath), YC S25, $0/$9 pricing.
- **omnaradocs.com:** current voice-first framing, orchestrator/sub-agents, headless execution, smartwatch
  approval, GitHub trigger, cross-device continuity.
- **hiretop.com + web search:** pivot rationale (Agent SDK > CLI wrapper for stability), voice two-way
  conversation, ~20k builders claim, ~$29/mo (secondary - flagged).
- **omnara.com homepage/resources:** only the tagline _"The command center for your coding agents"_ came
  through (JS-rendered; low yield).
- **Play Store:** _not extractable_ - Android specifics unconfirmed.
