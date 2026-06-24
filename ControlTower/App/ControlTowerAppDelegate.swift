import AppKit

@MainActor
final class ControlTowerAppDelegate: NSObject, NSApplicationDelegate {
    static let warnsBeforeQuittingWithActiveSessionsKey = "warnsBeforeQuittingWithActiveSessions"

    weak var store: WorkspaceStore?
    private var isTerminatingDuplicateInstance = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return }

        let currentProcessIdentifier = ProcessInfo.processInfo.processIdentifier
        let existingInstance = NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { $0.processIdentifier != currentProcessIdentifier }
            .min {
                ($0.launchDate ?? .distantFuture) < ($1.launchDate ?? .distantFuture)
            }

        guard let existingInstance else { return }

        isTerminatingDuplicateInstance = true
        existingInstance.activate(options: [.activateAllWindows])
        NSApp.terminate(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isTerminatingDuplicateInstance {
            return .terminateNow
        }

        guard let store else {
            return .terminateNow
        }

        let activeSessionCount = store.activeSessions.count
        let shouldWarn = UserDefaults.standard.object(
            forKey: Self.warnsBeforeQuittingWithActiveSessionsKey
        ) as? Bool ?? true

        if activeSessionCount > 0 && shouldWarn {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = activeSessionCount == 1
                ? "Quit with an active session?"
                : "Quit with \(activeSessionCount) active sessions?"
            alert.informativeText = activeSessionCount == 1
                ? "Quitting Control Tower will close the session and stop its process."
                : "Quitting Control Tower will close all sessions and stop their processes."
            alert.addButton(withTitle: "Quit Control Tower")
            alert.addButton(withTitle: "Cancel")
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Do not warn me again"

            guard alert.runModal() == .alertFirstButtonReturn else {
                return .terminateCancel
            }

            if alert.suppressionButton?.state == .on {
                UserDefaults.standard.set(
                    false,
                    forKey: Self.warnsBeforeQuittingWithActiveSessionsKey
                )
            }
        }

        store.closeAllSessionsForApplicationTermination()
        return .terminateNow
    }
}
