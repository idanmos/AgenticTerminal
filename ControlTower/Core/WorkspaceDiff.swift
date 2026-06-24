import Foundation

/// A parsed worktree diff: the changes an agent made on its branch versus the base, plus whether the
/// working tree still has uncommitted edits. Feeds the native review panel and the merge-readiness
/// checklist so "agent finished" becomes "here's the diff to approve" without leaving the app.
struct WorkspaceDiff: Equatable, Sendable {
    var files: [DiffFile]
    var isDirty: Bool

    var insertions: Int { files.reduce(0) { $0 + $1.insertions } }
    var deletions: Int { files.reduce(0) { $0 + $1.deletions } }
    var isEmpty: Bool { files.isEmpty }
}

struct DiffFile: Equatable, Sendable, Identifiable {
    enum Status: String, Sendable { case added, modified, deleted, renamed }

    var id: String { path }
    var path: String
    var oldPath: String?
    var status: Status
    var hunks: [DiffHunk]

    var insertions: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .addition }.count } }
    var deletions: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .deletion }.count } }
}

struct DiffHunk: Equatable, Sendable, Identifiable {
    let id = UUID()
    var header: String
    var lines: [DiffLine]

    static func == (lhs: DiffHunk, rhs: DiffHunk) -> Bool {
        lhs.header == rhs.header && lhs.lines == rhs.lines
    }
}

struct DiffLine: Equatable, Sendable {
    enum Kind: Sendable { case context, addition, deletion }
    var kind: Kind
    var text: String
}

/// Parses unified diff text (the output of `git diff --no-color ...`) into structured files/hunks.
/// Pure - no git, fully testable.
enum UnifiedDiffParser {
    static func parse(_ text: String) -> [DiffFile] {
        var files: [DiffFile] = []
        var current: DiffFile?
        var currentHunk: DiffHunk?

        func closeHunk() {
            if let hunk = currentHunk { current?.hunks.append(hunk); currentHunk = nil }
        }
        func closeFile() {
            closeHunk()
            if let file = current { files.append(file); current = nil }
        }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if rawLine.hasPrefix("diff --git ") {
                closeFile()
                let paths = parseDiffGitPaths(rawLine)
                current = DiffFile(path: paths.new ?? paths.old ?? "?", oldPath: paths.old, status: .modified, hunks: [])
            } else if rawLine.hasPrefix("new file") {
                current?.status = .added
            } else if rawLine.hasPrefix("deleted file") {
                current?.status = .deleted
            } else if rawLine.hasPrefix("rename from ") {
                current?.oldPath = String(rawLine.dropFirst("rename from ".count))
                current?.status = .renamed
            } else if rawLine.hasPrefix("rename to ") {
                current?.path = String(rawLine.dropFirst("rename to ".count))
                current?.status = .renamed
            } else if rawLine.hasPrefix("+++ ") {
                if let path = pathFromHeader(rawLine), path != "/dev/null" { current?.path = path }
                else if rawLine.contains("/dev/null") { current?.status = .deleted }
            } else if rawLine.hasPrefix("--- ") {
                if rawLine.contains("/dev/null") { current?.status = .added }
            } else if rawLine.hasPrefix("@@") {
                closeHunk()
                currentHunk = DiffHunk(header: rawLine, lines: [])
            } else if currentHunk != nil {
                if rawLine.hasPrefix("\\") { continue } // "\ No newline at end of file"
                let kind: DiffLine.Kind
                let body: String
                if rawLine.hasPrefix("+") { kind = .addition; body = String(rawLine.dropFirst()) }
                else if rawLine.hasPrefix("-") { kind = .deletion; body = String(rawLine.dropFirst()) }
                else if rawLine.hasPrefix(" ") { kind = .context; body = String(rawLine.dropFirst()) }
                else { continue } // index/mode/other metadata lines inside the section
                currentHunk?.lines.append(DiffLine(kind: kind, text: body))
            }
        }
        closeFile()
        return files
    }

    private static func parseDiffGitPaths(_ line: String) -> (old: String?, new: String?) {
        // "diff --git a/old b/new"
        let parts = line.dropFirst("diff --git ".count).split(separator: " ").map(String.init)
        guard parts.count == 2 else { return (nil, nil) }
        return (stripPrefix(parts[0]), stripPrefix(parts[1]))
    }

    private static func pathFromHeader(_ line: String) -> String? {
        // "+++ b/path" or "--- a/path"
        let value = String(line.dropFirst(4))
        return value == "/dev/null" ? "/dev/null" : stripPrefix(value)
    }

    private static func stripPrefix(_ path: String) -> String {
        if path.hasPrefix("a/") || path.hasPrefix("b/") { return String(path.dropFirst(2)) }
        return path
    }
}

/// The merge-readiness checklist, computed from the diff + dirty state. Cheap, local heuristics - no
/// trial rebase or test run (those are later, signal-dependent).
struct MergeReadiness: Equatable, Sendable {
    var hasChanges: Bool
    var isCommitted: Bool
    var hasConflictMarkers: Bool
    var possibleSecrets: [String]

    var isReady: Bool {
        hasChanges && isCommitted && !hasConflictMarkers && possibleSecrets.isEmpty
    }

    static func evaluate(_ diff: WorkspaceDiff) -> MergeReadiness {
        var conflicts = false
        var secrets: [String] = []

        for file in diff.files {
            for hunk in file.hunks {
                for line in hunk.lines where line.kind == .addition {
                    if line.text.hasPrefix("<<<<<<<") || line.text.hasPrefix(">>>>>>>") || line.text.hasPrefix("=======") {
                        conflicts = true
                    }
                    if let secret = secretSignal(in: line.text), secrets.count < 10 {
                        secrets.append(secret)
                    }
                }
            }
        }

        return MergeReadiness(
            hasChanges: !diff.isEmpty,
            isCommitted: !diff.isDirty,
            hasConflictMarkers: conflicts,
            possibleSecrets: secrets
        )
    }

    /// High-signal, low-false-positive secret patterns in an added line.
    private static func secretSignal(in line: String) -> String? {
        let lowered = line.lowercased()
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let excerpt = trimmed.count > 80 ? String(trimmed.prefix(80)) + "…" : trimmed

        if line.contains("BEGIN") && line.contains("PRIVATE KEY") { return excerpt }
        if line.range(of: "AKIA[A-Z0-9]{16}", options: .regularExpression) != nil { return excerpt }
        // assignment of a longish value to a secret-named key
        let keys = ["api_key", "apikey", "secret", "password", "passwd", "token", "access_key"]
        if keys.contains(where: { lowered.contains($0) }),
           line.range(of: "[:=]\\s*['\"]?[A-Za-z0-9_\\-/+]{16,}", options: .regularExpression) != nil {
            return excerpt
        }
        return nil
    }
}
