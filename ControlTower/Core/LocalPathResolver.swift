import AppKit
import Foundation

enum LocalPathResolver {
    static func firstExistingPath(in text: String?, relativeTo cwd: URL) -> URL? {
        guard let text else { return nil }

        for candidate in pathCandidates(in: text) {
            let url = candidate.hasPrefix("/")
                ? URL(fileURLWithPath: candidate)
                : cwd.appendingPathComponent(candidate)

            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }

        return nil
    }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func copyPath(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    private static func pathCandidates(in text: String) -> [String] {
        let pattern = #"((?:~|/|\./|\.\./)[A-Za-z0-9._~%+\-/ ]+|[A-Za-z0-9._~%+\-]+(?:/[A-Za-z0-9._~%+\-]+)+)(?::\d+(?::\d+)?)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)

        return regex.matches(in: text, range: range).compactMap { match in
            guard let matchRange = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[matchRange])
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r.,;)]}\"'"))
                .replacingOccurrences(of: "~", with: NSHomeDirectory(), options: [.anchored])
        }
    }
}
