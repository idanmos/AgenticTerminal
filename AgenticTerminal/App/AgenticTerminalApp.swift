import SwiftUI

@main
struct AgenticTerminalApp: App {
    @State private var store = Self.makeStore()
    @AppStorage(AppAppearance.storageKey) private var appearanceRawValue = AppAppearance.system.rawValue

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRawValue) ?? .system
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .frame(minWidth: 1080, minHeight: 680)
                .preferredColorScheme(appearance.colorScheme)
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Terminal Session") {
                    store.addSession(profile: .terminal)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("New Claude Code Session") {
                    store.addSession(profile: .claudeCode)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])

                Button("New Codex Session") {
                    store.addSession(profile: .codex)
                }
                .keyboardShortcut("x", modifiers: [.command, .shift])

                Button("New Gemini Session") {
                    store.addSession(profile: .gemini)
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                Divider()

                Button("Reopen Closed Session") {
                    store.reopenLastClosedSession()
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!store.canReopenClosedSession)
            }

            CommandMenu("Agentic Terminal") {
                Button("Jump to Waiting Session") {
                    store.jumpToNextWaitingSession()
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])

                Button("Jump to Most Recent Unread") {
                    store.jumpToMostRecentUnreadSession()
                }
                .keyboardShortcut("u", modifiers: [.command, .option])
                .disabled(store.mostRecentUnreadSession == nil)

                Button("Stop All Agents") {
                    store.interruptAllActiveSessions()
                }
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(!store.hasActiveSessions)

                if let selectedSession = store.selectedSession {
                    Button("Duplicate \(selectedSession.title)") {
                        store.duplicateSession(selectedSession)
                    }
                    .keyboardShortcut("d", modifiers: [.command, .shift])

                    Button("Send Interrupt to \(selectedSession.title)") {
                        store.sendInterrupt(to: selectedSession)
                    }
                    .keyboardShortcut(".", modifiers: [.control])
                    .disabled(!selectedSession.isActive)

                    Button("Mark \(selectedSession.title) Unread") {
                        store.markSessionUnread(selectedSession)
                    }
                    .keyboardShortcut("u", modifiers: [.command, .control])

                    Button("Mark \(selectedSession.title) Handled") {
                        store.markSessionHandled(selectedSession)
                    }
                    .keyboardShortcut("u", modifiers: [.command, .control, .shift])
                    .disabled(!selectedSession.needsAttention)
                }
            }
        }

        Settings {
            SettingsView()
                .preferredColorScheme(appearance.colorScheme)
        }

        MenuBarExtra {
            MenuBarContentView()
                .environment(store)
        } label: {
            MenuBarStatusLabel(waitingCount: store.waitingSessions.count)
        }
        .menuBarExtraStyle(.window)
    }

    private static func makeStore() -> WorkspaceStore {
        if ProcessInfo.processInfo.environment["AGENTIC_TERMINAL_UI_TESTING"] == "1" {
            let persistenceURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("AgenticTerminalUITests", isDirectory: true)
                .appendingPathComponent("workspace.json")
            try? FileManager.default.removeItem(at: persistenceURL)
            return WorkspaceStore(
                workspace: .uiTesting,
                persistenceURL: persistenceURL,
                requestNotifications: false,
                confirmsBusyClose: false
            )
        }

        return WorkspaceStore()
    }
}
