# cmux - Competitive Mining

Compiled 2026-06-19. Read-only web research (WebSearch + WebFetch). For AgenticTerminal,
the native-macOS multi-CLI agent terminal (server) + iOS/Watch LAN-only remote clients.

---

## 0. Which cmux this is (disambiguation - READ FIRST)

There are **at least four distinct things named "cmux"**. Two are AI-agent tools, two are noise:

| Name | What | Relevance |
| --- | --- | --- |
| **manaflow-ai/cmux** | Native macOS terminal (Ghostty/Swift/AppKit) for running parallel AI coding agents. ~22k stars. | **PRIMARY TARGET - this is the one mined below.** Direct AgenticTerminal analog. |
| **coder/cmux** (now "Mux") | Electron + TypeScript desktop/browser **orchestrator** by Coder Technologies. AGPL-3.0. Local/Worktree/SSH runtimes, multi-model, VS Code ext, mobile-responsive server mode. | Secondary - a different architecture (Electron orchestrator, not a terminal). Noted for contrast. |
| `soheilpro/cmux`, `cmux` (Go) | tmux-like / Go `net.Listener` connection-multiplexer library. | **WRONG cmux - ignored.** |
| Ports: `bradwilson331/cmux-linux` (Rust/GTK4), `amirlehmam/wmux` (Windows) | Community ports of manaflow cmux. | Evidence of traction only. |

**Why manaflow-ai/cmux is the intended target:** it is the AI-coding-agent multiplexer that
is a *native macOS terminal running multiple agent CLIs in parallel, each in its own git
worktree* - i.e. structurally the same product category as AgenticTerminal's server. It is by
far the most prominent (#2 on HN at Feb-2026 launch, ~22k stars in ~4 months). The remainder of
this doc analyses **manaflow-ai/cmux** unless a row explicitly says "Coder Mux."

**Source/confidence flags:** The GitHub README was read via raw + summarized fetches; several
specifics (license string, "no session restore") are reported *inconsistently across secondary
sources* and are flagged inline. I could not run the app, so all behavior claims are
documentary, not verified.

---

## 1. What cmux is

**manaflow-ai/cmux** - "Ghostty-based macOS terminal with vertical tabs and notifications for AI
coding agents." A native macOS terminal application purpose-built for running multiple AI coding
agent CLIs side by side and surfacing *which one needs you*.

- **Purpose / positioning:** Explicitly **"a primitive, not a solution."** cmux does NOT
  orchestrate agents itself (no built-in planner/router). It gives you the terminal, browser,
  notifications, and a scriptable socket/CLI so *you* (or an external orchestrator) compose the
  workflow. [README; dev.to; oflight]
- **Architecture / tech stack:** Native **Swift + AppKit**, NOT Electron. Embeds **libghostty**
  (Ghostty's GPU-accelerated terminal renderer) directly. Reads your existing
  `~/.config/ghostty/config` so fonts/themes/colors carry over. Repo language mix ~83% Swift,
  with Python/TypeScript/Shell/Go supporting pieces. Auto-updates via **Sparkle**; nightly build
  ships alongside stable. [GitHub repo; dev.to; oflight]
- **Multiplexing model:** Native in-app workspace + pane splitting (not tmux-backed by default;
  optional tmux integration for advanced users). Recommended workflow = **one git worktree per
  tab/workspace**, one agent per worktree, "run 5-10 agents in parallel." [oflight; mindstudio]
- **Local vs cloud:** Runs locally on your Mac. **SSH workspaces** add remote execution (terminal
  + browser routed through the remote network, drag-drop SCP upload). Founder's Edition roadmap
  teases **Cloud VMs** (not shipped). [README]
- **UI type:** Desktop terminal app (no web UI). Contrast: Coder Mux is Electron with a
  mobile-responsive server mode + VS Code extension.
- **Platforms:** **macOS only** (14.0+, Apple Silicon or Intel). No Linux/Windows/WSL (community
  ports exist: cmux-linux in Rust/GTK4, wmux for Windows). [dev.to; oflight]
- **License:** Reported as **GPL-3.0-or-later** by the README-derived fetches, with a separate
  **commercial license** for embedding/redistribution. (Some secondary write-ups say "AGPL-3.0" -
  treat the GPL-3.0-or-later + commercial-dual-license reading as more likely correct since it
  comes from the README itself. FLAGGED.) [README vs dev.to/soloterm inconsistency]
- **Maturity / traction:** Launched **Feb 2026**, hit **#2 on Hacker News**, ~**22k stars / 1.8k
  forks**, **45+ releases in ~4 months**. By Manaflow ("open-source applied AI lab," YC). Marketed
  as "trusted by builders from Nvidia, Google, OpenAI." Monetization: free core + paid
  **Founder's Edition** subscription. [GitHub releases; YC; dev.to]

---

## 2. Full feature inventory (manaflow-ai/cmux)

**Parallel agents & isolation**
- Native vertical + horizontal **tabs/workspaces**; split panes (`Cmd+D` right, `Cmd+Shift+D`
  down), directional focus (`Opt+Cmd+arrows`).
- **One git worktree per workspace** as the recommended isolation pattern (manual git, cmux
  doesn't auto-create worktrees per the docs read).
- **Sidebar metadata per tab, zero-config:** git **branch name**, linked **PR number + status**,
  current **working directory**, **listening ports**, and the **latest notification text**.

**Attention / notifications (the signature feature)**
- **Notification rings:** pane border lights up (blue ring) when an agent needs input/permission;
  sidebar tab gets a badge; macOS desktop notification fires.
- **Notification panel** (`Cmd+I`); `Cmd+Shift+U` jumps to most-recent unread; `Opt+Cmd+U` toggles
  unread.
- **Three ingestion paths:** `cmux notify` CLI, **OSC 777**, **OSC 99 (Kitty protocol)** (one
  source also lists OSC 9). Plus native **Claude Code hooks** (`Stop`, `PostToolUse`) via
  `cmux hooks setup`. (One review claims color-coded states green/yellow/red; the README emphasizes
  a blue ring - FLAGGED minor inconsistency.)

**Agent / CLI breadth**
- Session-resume integration verified for **13+ agents**: Claude Code, Codex, Grok, OpenCode, Pi,
  Amp, Cursor CLI, Gemini, Rovo Dev, Copilot, CodeBuddy, Factory, Qoder. "Any terminal agent
  should work in practice." Model breadth comes from whatever the CLI supports (cmux is
  agent-agnostic; no model picker of its own).

**In-app browser (differentiator)**
- Scriptable headless/visible browser pane (`Cmd+Shift+L`), ported from **Vercel Labs'
  agent-browser**. Agents can snapshot the **accessibility (AX) tree**, get element refs, click,
  fill forms, evaluate JavaScript, screenshot - in-app, no external Playwright driver.
- **Browser import:** cookies/history/sessions from Chrome, Firefox, Arc, 20+ browsers.

**Scripting / automation**
- **Unix socket API + CLI**: create workspaces, split panes, send keystrokes, open URLs, drive the
  browser. Intended for CI/CD and custom orchestration (this is what cmux-agent-mcp wraps to make
  one "orchestrator agent" spawn/monitor many).

**Session management**
- **Session restoration:** restores window/workspace/pane **layout**, working directories,
  terminal **scrollback** (best-effort), and **browser URL + history** on relaunch. BUT does
  **not resume the running processes** - agents must be restarted. Custom resume commands can be
  attached per surface (`cmux surface resume set --kind tmux --shell "tmux attach ..."`).
  (Two reviews flatly say "no session restore" - likely conflating layout-restore with
  process-resume. FLAGGED.)

**Configuration & teams**
- `~/.config/cmux/cmux.json` for settings + **custom commands** (project-specific actions in the
  command palette). `autoResumeAgentSessions` toggle.
- **Claude Code Teams:** teammates spawn as native splits with sidebar metadata + notifications.

**Roadmap (Founder's Edition, NOT shipped)**
- AI "context engine" that explains every workspace/tab/panel; **iOS app with terminals synced
  desktop↔phone**; **Cloud VMs**; **Voice mode**; priority support via iMessage/WhatsApp.

**Explicitly absent (per soloterm comparison):** process/CPU/memory monitoring, crash
auto-restart / rate-limited restart policies, process lifecycle management, file-watch restarts,
process-health notifications, version-controlled shared config manifest.

---

## 3. What cmux does that we DON'T (gaps in AgenticTerminal)

1. **In-app scriptable browser with AX-tree automation.** cmux's standout. Agents do UI testing /
   form fill / scraping in-app via the AX tree, no external driver. We have nothing here.
2. **PR number + status surfaced per worktree in the sidebar, zero-config.** We have a diff/merge
   panel; we do not appear to pull linked-PR state. cmux shows live PR # + CI status next to each
   agent.
3. **Listening-ports surfaced per workspace.** Useful "is the dev server up / which port" signal
   per agent. We don't show this.
4. **OSC 99/777 + `cmux notify` as open notification ingestion.** We rely on a hooks pipeline +
   (legacy) classifier. cmux *also* accepts raw escape-sequence notifications, so even an agent
   with no hook support (or a plain script) can ring the bell. Broader ingestion surface.
5. **Generic socket/CLI primitive that external orchestrators can drive** (the cmux-agent-mcp
   pattern: one orchestrator agent spawns/monitors N agents). Our control plane is the Apple
   remote, not a local scripting socket - we have no "orchestrator-agent" automation entry point.
6. **Ghostty/libghostty GPU rendering + reads existing Ghostty config.** Instant migration for the
   large Ghostty user base; top-tier terminal perf. (Our renderer = unknown/likely SwiftTerm-class;
   FLAG to confirm internally.)
7. **Browser-session import** (cookies/history from 20+ browsers) so agents act as the logged-in
   user. We don't do anything browser-adjacent.
8. **Custom command palette entries via `cmux.json`** (per-project actions). We have App
   Shortcuts/Siri but no in-app project-scoped command palette of arbitrary shell actions.
9. **Massive distribution/traction & ecosystem** (~22k stars, Homebrew cask, community ports). Not
   a feature but a competitive reality.

---

## 4. What WE do that cmux DOESN'T (our differentiators)

| Capability | AgenticTerminal | cmux |
| --- | --- | --- |
| **Apple-native remote supervision (iOS app)** | Yes - thin client over the LAN | **No** (iOS app is unshipped Founder's-Edition roadmap) |
| **Apple Watch app + complications + quick replies** | Yes | No |
| **Live Activities / Dynamic Island / lock-screen** | Yes | No |
| **iOS-18 Control Center control + Siri/Spotlight App Shortcuts** | Yes | No |
| **LAN-only, no-cloud, E2E-encrypted authenticated pairing (MultipeerConnectivity)** | Yes - nothing leaves the LAN | cmux is local but its remote story = SSH/Cloud VMs (cloud-bound roadmap) |
| **Hooks pipeline as ground-truth blocked/waiting/done across 4 CLIs** | Yes (Claude/Codex/Gemini/goose) | Partial - cmux ingests notifications (rings) but doesn't claim a cross-agent structured-event state model |
| **Cross-session attention Inbox** | Yes | Partial - notification panel is the analog, but it's notifications, not a triaged inbox |
| **Local cost meter + hard auto-pause cost cap** | Yes | **No** (no cost tracking at all) |
| **Native diff / merge-readiness panel** | Yes | No (shows PR status; no in-app diff/merge-readiness) |
| **Worktree-per-agent automated** | Yes (built-in) | Manual (recommended pattern, user runs git) |

**Honest matches / where cmux is even-or-ahead:**
- **Attention surfacing:** cmux's notification rings + sidebar-tab-lights-up + "jump to unread" is
  *excellent* and arguably more polished on the desktop than our desktop UI; our edge is that the
  attention signal also reaches the **phone and watch**, which cmux cannot do today.
- **Notification ingestion breadth:** cmux's OSC 9/99/777 + CLI is broader than a hooks-only model.
- **Terminal performance/perf-migration:** cmux (libghostty + Ghostty config reuse) likely beats us
  on raw rendering and zero-friction migration. Confirm our renderer.
- **Browser automation:** cmux clearly beats us (we have none).

---

## 5. What we can take (ranked)

### Clearly worth taking

1. **Per-worktree sidebar metadata: linked PR # + CI status + listening ports.** *(High value /
   Low-Med effort.)* We already track worktrees and have a diff panel; adding (a) `gh pr view`-style
   PR# + checks status and (b) the set of listening ports per worktree's processes is a small,
   high-signal addition that also flows naturally to the iOS/Watch summary. Fits local-first
   perfectly (ports/PR are read locally). Adaptation: poll `gh`/`lsof` per worktree; surface in the
   pane header and in the remote client's per-agent card.

2. **Open notification ingestion via OSC 9/99/777 + a `notify` CLI, layered UNDER the hooks
   pipeline.** *(High value / Low-Med effort.)* Our hooks give ground-truth for the 4 supported
   CLIs; but accepting raw escape-sequence pings means *any* agent or user script can raise an
   attention event - a robustness/breadth win that complements (doesn't replace) hooks, and
   directly feeds the Inbox + Live Activity + Watch count we already have. Adaptation: parse OSC in
   the PTY layer, normalize into the same event model the hooks pipeline already emits.

3. **"Jump to most-recent unread agent" + unread-toggle as first-class keyboard nav.** *(Med value /
   Low effort.)* cmux's `Cmd+Shift+U` / `Opt+Cmd+U`. Our Inbox is the data; add the keyboard
   jump-to-next-blocked binding on macOS, and mirror "mark handled / unread" semantics on the
   Watch quick-reply. Pure UX polish on top of what we have.

4. **A scriptable local control socket / CLI for the SERVER.** *(High strategic value / Med
   effort.)* cmux's socket+CLI is what lets external orchestrators (cmux-agent-mcp) drive it. We
   have an Apple remote but no local automation entry point. A small, **localhost-only,
   token-authed** Unix-socket/CLI ("spawn agent in worktree, send keys, query state, pause") would
   (a) let power users script us, (b) give an *orchestrator-agent* pattern, and (c) reuse the same
   command surface our iOS client already speaks. Must be designed to NOT undermine the LAN-only/no-
   cloud posture - keep it local-socket, opt-in, authed.

5. **Per-project custom command palette via a `cmux.json`-style config.** *(Med value / Low-Med
   effort.)* A repo-checked-in `agenticterminal.json` defining project actions (test, lint, deploy
   agent, "open PR") surfaced in a command palette and (bonus) as **remote quick-actions on the
   iOS/Watch client**. Version-controlled, shareable across a team. Strong fit.

6. **Best-effort session/layout restoration on relaunch.** *(Med value / Med effort.)* Restore
   workspace/pane layout, CWDs, scrollback, and *which agent was where* after a crash/restart, with
   optional custom resume commands. Even without process-resume this removes a real pain. We should
   pair it with our cost meter so a restart doesn't lose the cost ledger.

### Interesting but off-strategy / risky

7. **In-app scriptable browser with AX-tree automation.** *(High value / High effort / scope-risk.)*
   cmux's flashiest feature, ported from Vercel agent-browser. Genuinely useful for web-UI agents.
   BUT: large surface area (embed a browser + AX automation + a scripting API), arguably outside
   "terminal that supervises agents," and a security/privacy minefield (browser-session import of
   cookies is exactly the kind of cloud-of-trust we deliberately avoid). **Defer**; if pursued,
   keep it strictly local and never sync sessions off-device. Likely a v2+ bet, not a near-term one.

8. **SSH workspaces / Cloud VMs.** *(Off-strategy.)* cmux is moving toward remote/cloud execution.
   This directly conflicts with our **LAN-only, nothing-leaves-the-network** moat. Local SSH to a
   user's *own* box could be defensible, but Cloud VMs are a different product. **Avoid as a
   headline; at most a power-user opt-in.**

9. **Ghostty/libghostty renderer + Ghostty-config reuse.** *(Big value, big effort, strategic
   fork.)* Adopting libghostty would give top-tier perf and instant migration for Ghostty users,
   but it's a major rendering re-platform and ties us to Ghostty's C library. **Confirm our current
   renderer first**; only consider if our terminal perf is a real complaint. Likely too heavy for
   the payoff given our differentiation is supervision, not raw rendering.

---

## 6. What to avoid + strategic lessons

- **Don't chase the browser/cloud surface as a headline.** cmux's browser-import + Cloud-VM
  direction is the opposite of our privacy moat. Pulling 20+ browsers' cookies into the app, or
  pushing work to cloud VMs, would *forfeit the one thing we're unambiguously better at*
  (LAN-only, no cloud, E2E pairing). Keep these (if ever) strictly local + opt-in.
- **"Primitive, not a solution" is cmux's chosen ceiling - and our opening.** cmux deliberately
  refuses to orchestrate, track cost, or supervise from a phone. Those are precisely our pillars
  (cross-agent attention triage + hard cost guardrails + Apple-native remote). Don't dilute that
  by mimicking cmux's "just a terminal" stance; lean *harder* into supervision.
- **Notification UX is table stakes now - and cmux set the desktop bar high.** Our desktop attention
  UX must at least match the ring/badge/jump-to-unread polish; our *win* is that the same signal
  reaches phone + watch. Make sure the desktop side isn't visibly weaker than cmux's.
- **Beware the classifier (reaffirms existing memory).** cmux leans on hooks + OSC, not TTY
  scraping. Our `TerminalActivityClassifier` keyword-scrape is the fragile path Omnara abandoned;
  the hooks + OSC ingestion route is the durable one - prioritize it.
- **Distribution lesson:** cmux's ~22k stars came from (a) native-Mac perf story, (b) one crisp
  killer feature (notification rings), (c) Homebrew cask + HN launch + open source. Our launch
  narrative should similarly lead with ONE crisp, demoable hero (e.g. "approve a blocked agent from
  your Watch / hard cost cap auto-pauses a runaway agent") rather than a feature list.
- **License watch:** if we ever borrow code (not ideas) from cmux, it is GPL/AGPL + commercial-dual
  - incompatible with a closed App Store binary. **Mine ideas, not source.**

---

## Sources

- manaflow-ai/cmux GitHub repo + raw README - https://github.com/manaflow-ai/cmux ,
  https://raw.githubusercontent.com/manaflow-ai/cmux/main/README.md
- Releases (traction) - https://github.com/manaflow-ai/cmux/releases
- DEV Community deep dive - https://dev.to/arshtechpro/cmux-the-native-macos-terminal-built-for-running-ai-coding-agents-in-parallel-52il
- Oflight deep dive - https://www.oflight.co.jp/en/columns/cmux-manaflow-ai-agent-terminal-2026
- soloterm "Solo vs cmux" (limitations) - https://soloterm.com/solo-vs-cmux
- vibecoding "cmux Review 2026" - https://vibecoding.app/blog/cmux-review
- MindStudio worktrees + parallel agents - https://www.mindstudio.ai/blog/parallel-ai-coding-agents-git-worktrees
- coder/cmux ("Mux," contrast project) - https://github.com/coder/cmux
- cmux-agent-mcp (orchestrator pattern) - https://github.com/multiagentcognition/cmux-agent-mcp
- Manaflow (YC) - https://www.ycombinator.com/companies/manaflow

**Uncertainty flags:** license string (GPL-3.0-or-later vs AGPL-3.0 across sources),
"session restore" wording (layout-restore vs process-resume), notification-ring color states
(blue vs green/yellow/red), and our own terminal renderer (unverified) are all marked inline.
App behavior is documentary only - not verified by running cmux.
