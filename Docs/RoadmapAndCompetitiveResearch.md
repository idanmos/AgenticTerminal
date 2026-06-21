# Agentic Terminal - Roadmap & Competitive Research

Compiled: 2026-06-17. Synthesizes six web-research sweeps (general product space, GitHub,
Reddit/HN, YouTube/blogs, mobile/watch clients, launch-sites/communities, agent-framework &
observability field) plus a read of the current codebase. Supersedes the priority list in
`AgentTerminalResearch.md` (still valid as the original local-first thesis).

---

## The strategic reframe (most important finding)

**Anthropic shipped first-party "Remote Control" + "Agent View" in early 2026.** A generic
terminal-mirror-to-phone is now *tablestakes*, not a differentiator. Two moats survive, and we
already hold the materials for both:

1. **Multi-CLI breadth** - Claude Code, Codex, Gemini, OpenCode, Aider, Goose, Amp. Anthropic's
   own tools only ever drive Claude. Our `SessionProfile` enum already covers all of them.
2. **The Apple-native supervision layer** - Live Activities / Dynamic Island, interactive
   lock-screen approve-with-Face-ID, a watch complication that counts *blocked* agents. Every
   desktop competitor (cmux, Conductor, Crystal) is desktop-only; cloud players (Cursor, Devin,
   Jules) are PWAs/Slack and cannot touch ActivityKit/WidgetKit. We already have the iOS remote +
   watch app + complication. Nobody else combines all three.

**Architecture caution:** Omnara (YC S25) publicly abandoned CLI-output-wrapping ("unfeasible to
maintain with Claude Code's constant updates") and pivoted to the Agent SDK. Our
`TerminalActivityClassifier` is that fragile pattern - keyword-scraping a streaming TTY. The
durable path for Claude Code is its **hooks**: the `Notification` hook distinguishes
`permission_prompt` (blocked) from `idle_prompt` (done/waiting); `Stop` signals completion; the
`HTTP` hook can POST event JSON to a URL and block on the response - a ready-made bridge for
"approve from your phone." Build the structured-event pipeline once and the watch count, the Live
Activity, and the lock-screen approval all fall out of it.

---

## Cross-source consensus (ranked by how many sweeps surfaced it)

| Theme | Sweeps | Status in app |
| --- | --- | --- |
| "Which agent needs me?" attention/notification problem | All | Partial - classifier brittle |
| Mobile/watch push approval of permission prompts | All | Have relay; not an approval surface |
| Cost/token guardrails w/ auto-pause ($6k-overnight terror) | 4 | None |
| Diff review + merge readiness | All | None (cmux's gap too) |
| Session/process persistence + resume | 3 (cmux *can't*) | Persisted, no auto-resume |
| Worktree-per-agent isolation | All | Built + wired (sidebar + palette) |
| Tiered approval (always/ask/never) + Face ID | 3 | None |
| Multi-CLI breadth | All | Strong |
| Resource isolation (ports, per-agent DB/.env) | 2 | Ports surfaced; no allocation |

Two field-wide cautions from the mature tools: (a) every product eventually *reduced* confirmation
friction; (b) surface only decisions that matter. The dominant failure mode of a many-agent manager
is approval/notification overload - default to batching, risk-scoping, and showing only
blocked/finished agents, not streaming every tool call.

---

## Consolidated roadmap

### Tier 1 - Unique wedge (lean in)
- **Apple-native supervision layer.** Live Activity / Dynamic Island for a running agent (elapsed
  timer, current tool, token/cost); interactive lock-screen notification with Approve/Deny gated
  behind Face ID; watch complication showing count of *blocked* agents, Smart-Stack-relevant only
  while agents wait. *(ActivityKit, UserNotifications, WidgetKit, LocalAuthentication)*
- **Remote approve/deny as a real flow**, not a mirror. Render the pending diff or permission prompt
  on iOS/watch; one-tap approve + haptic for low-blast-radius changes.
- **Per-device approval fan-out with ring policy** ("Watch only rings for destructive ops") - we
  own all three surfaces; make it first-class.

### Tier 2 - Tablestakes we're missing
- **Native diff + merge-readiness panel** per worktree (clean rebase + tests green + reviewed).
  cmux's biggest weakness.
- **Process restore on relaunch** - auto-resume running sessions. Small change, big trust win, cmux
  explicitly can't.
- **Harden notifications via Claude Code hooks** instead of TTY scraping. Also fixes the
  chunk-boundary + substring-overmatch bugs in `TerminalActivityClassifier`.

### Tier 3 - High-anxiety differentiators
- **Per-session + fleet cost/token HUD with a hard auto-pause cap** and push alert. The kill-switch,
  not just the meter, is the differentiator. Compute cost locally from `gen_ai.usage.*` + price
  table; surface the cache-read vs cache-creation split (large for coding agents).
- **Tiered / risk-scoped permission policy** (auto-approve reads, route writes/bash to phone,
  hard-block `rm -rf`/secrets) + global "panic stop all." Escalate on *blast radius, not agent
  confidence* (self-reported confidence is unreliable - arXiv:2602.06948).
- **No-progress / loop-stall detector** - auto-pause on repeated identical errors / empty diffs /
  N failing iterations and escalate to watch instead of silently burning tokens.

### Tier 4 - Novel (almost nobody ships these)
- **WIP / cognitive-load guardrail** (Osmani: "cognitive bandwidth doesn't parallelize") - refuse
  to surface a new review-ready agent until the user clears one.
- **Cross-agent context sharing** via an MCP that lets parallel agents read each other's panes
  (paneflow is the only one doing it).
- **Git-native checkpoint / rewind / fork** - each agent turn = a commit; "rewind to checkpoint"
  (reset worktree) and "fork from here" (new branch). LangGraph's time-travel model in git.
- **Session Waterfall timeline per agent** - color-coded LLM/tool/error spans; sort by duration to
  find the agent stalling the fleet. (AgentOps / Phoenix pattern.)
- **Resource orchestrator** alongside worktrees - auto-allocate ports + per-agent ephemeral
  DB/.env so parallel dev servers don't collide. Explicitly named "the full stack doesn't exist."
- **Audio changelog / spoken status digest** for commute/AirPods + code-tuned dictation.
- **Provenance/decision ledger** (git-backed record of agent decisions) - counters the
  "AGENTS.md as a dark signal" trust problem by making agent work auditable.

---

## Recommended sequence

Start **Tier 2 (hooks event pipeline) -> Tier 1 (interactive approval)**: replace TTY-scraping with
a Claude Code hooks pipeline into `RemoteControlServer`, then build interactive lock-screen/watch
approval on top. That fixes the most fragile code, then converts the already-built relay into the
one feature the whole market says is missing and that no competitor can copy.

---

## Status corrections vs older notes
- Sidebar workspace metadata (branch/dirty/ports) is **done** - `GitWorkspaceInspector` +
  `SidebarView`. No longer a "next step."
- Opt-in worktree launcher is **done** - `addIsolatedAgentSession` wired into `SidebarView:153`
  and the command palette.
- Still valid: **Claude Code Agent Teams** (2-16 coordinating agents, shipped Opus 4.6 Feb 2026) is
  a new integration opportunity the launcher predates. The iOS+Watch remote remains the honest
  differentiator nobody else has.
- Nit: worktree branch prefix is hardcoded `codex/agentic-...` in `GitWorkspaceInspector.swift:48`;
  parameterize by profile for a multi-CLI app.

---

## Notable products referenced
cmux (~22k stars, native macOS, no diff/persistence/companion), vibe-kanban (~27k, kanban, company
shut Bloop), opcode/Claudia (~22k, checkpoints+usage), claude-squad (~7.8k, tmux+worktrees),
Crystal->Nimbalyst (native iOS diff review), coder/mux (local/worktree/SSH), Conductor (Mac,
worktree, diff-first), Sculptor (container isolation + Pairing Mode), paneflow (agents read each
other's panes via MCP), happy/Slopus (~22k, phone approval, E2E, voice cleanup), omnara (archived,
SMS/email escalation), Codex iOS app (Live Activities, on-Mac exec), AgentsRoom/Moshi/PATAPIM
(mobile+watch, output-pattern attention routing, per-device ring policy).

Frameworks/observability borrowable: LangGraph (supervisor, handoffs, HITL approve/edit/reject,
time-travel), CrewAI, Microsoft Agent Framework, OpenAI Agents SDK, Google ADK (blackboard state),
Anthropic orchestrator-worker; LangSmith/Langfuse/AgentOps/Helicone/Braintrust/Arize Phoenix; OTel
GenAI semantic conventions (`gen_ai.usage.*`, `gen_ai.tool.*`, `gen_ai.conversation.id`); LangChain
Agent Inbox (Accept/Edit/Respond/Ignore). HCI: Horvitz mixed-initiative, Parasuraman levels-of-
automation, attention-aware/interruptible supervision (HAI 2025), Trust Calibration Maturity Model.
