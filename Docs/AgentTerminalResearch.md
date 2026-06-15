# Agentic Terminal Research

Last updated: 2026-06-15

## Current App Position

Agentic Terminal already covers the basics that show up repeatedly in agent-terminal products:

- Native macOS multi-session shell surface.
- Claude Code, Codex, Gemini, OpenCode, Aider, Goose, Amp, Antigravity, terminal, and custom command launchers.
- Session status, unread counts, attention badges, macOS notifications, and OSC 9/99/777 parsing.
- Minimize-to-dock, focus/grid layout, duplicate session, interrupt, close confirmation, and undo closed session.
- Persistent workspace restore and SwiftUI previews for main views.

## Research Signals

| Signal | Evidence | Product implication |
| --- | --- | --- |
| Context-rich notifications are table stakes for agent terminals. | cmux positions notification rings, a notification panel, latest notification text, and jump-to-unread as core features. Its README specifically calls out that generic Claude notifications lack enough context. | Keep improving prompt/error extraction. Notifications should say what needs review, which session raised it, and where it happened. |
| Vertical session metadata matters as much as terminal panes. | cmux sidebar metadata includes branch, PR, working directory, listening ports, and latest notification text. Warp's multi-agent guide also emphasizes vertical tabs, monitoring notifications, comparing outputs, and saved workspaces. | Add branch/CWD/port metadata before bigger orchestration features. This is daily-use visibility, not decoration. |
| Isolated parallel agents are the headline workflow. | Warp, MindStudio, Agent Deck, and many dev writeups recommend one branch/worktree per agent to avoid file collisions. | Offer this as an opt-in launcher because the user's global preference avoids worktrees. The product can support it without making it the default. |
| Remote/SSH sessions are increasingly requested. | cmux documents SSH workspaces, remote localhost routing, and remote file/image handling. Open cmux issues ask for SSH+tmux notification support and first-class SSH workspace persistence. | Treat SSH as a later infrastructure feature. It requires a durable connection model, notification forwarding, and restore semantics. |
| Agent orchestration creates management overhead. | Multi-agent workflow guides consistently warn about task boundaries, verification, merge conflicts, and coordination costs. | Avoid a magic "run many agents" feature until the app can show status, diffs, branch state, tests, and merge readiness clearly. |

## Updated Priority

1. Context-rich notifications.
   Already implemented at a basic level through terminal output classification and OSC parsing. Next layer: capture meaningful waiting/error lines, show them in the sidebar, and send them through macOS notifications.

2. Workspace metadata in the sidebar.
   Add git branch, dirty state, listening ports, and recent activity. This supports both solo sessions and future multi-agent orchestration.

3. Clickable local paths.
   Detect paths in terminal output and support Reveal in Finder / open in editor. This is a compact quality-of-life feature and pairs well with richer notification excerpts.

4. Opt-in isolated agent session.
   Add "New Agent in Isolated Workspace" only as an explicit option. Make the default launcher continue to use the current directory.

5. Remote workspaces.
   Defer until the local session model is stronger. SSH needs persistence, reconnection, remote notification transport, port forwarding visibility, and clear trust boundaries.

## Recommendation

The near-term roadmap should stay local and observable:

- Ship contextual notification text first.
- Add sidebar workspace metadata next.
- Add clickable paths after metadata, because path detection benefits from the same output/context plumbing.
- Design worktree support as opt-in and explicit, not as the default app workflow.
