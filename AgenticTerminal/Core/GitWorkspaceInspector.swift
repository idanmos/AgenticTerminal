import Foundation

struct WorkspaceMetadata: Hashable, Sendable {
    var gitRoot: URL?
    var branch: String?
    var isDirty: Bool
    var listeningPorts: [Int]
    var pullRequestNumber: Int?
    var checkSummary: String?

    init(
        gitRoot: URL?,
        branch: String?,
        isDirty: Bool,
        listeningPorts: [Int],
        pullRequestNumber: Int? = nil,
        checkSummary: String? = nil
    ) {
        self.gitRoot = gitRoot
        self.branch = branch
        self.isDirty = isDirty
        self.listeningPorts = listeningPorts
        self.pullRequestNumber = pullRequestNumber
        self.checkSummary = checkSummary
    }

    var summary: String? {
        var parts: [String] = []
        if let branch {
            parts.append(isDirty ? "\(branch) *" : branch)
        }
        if let pullRequestNumber {
            parts.append("#\(pullRequestNumber)")
        }
        if let checkSummary {
            parts.append(checkSummary)
        }
        if !listeningPorts.isEmpty {
            parts.append(listeningPorts.map { ":\($0)" }.joined(separator: " "))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

enum GitWorkspaceInspector {
    static func inspect(cwd: URL, processGroupID: pid_t? = nil) async -> WorkspaceMetadata {
        let root = await runGit(["rev-parse", "--show-toplevel"], cwd: cwd)
            .flatMap { URL(fileURLWithPath: $0) }
        let branch = await runGit(["branch", "--show-current"], cwd: cwd)
        let dirty = await runGit(["status", "--porcelain"], cwd: cwd)
            .map { !$0.isEmpty } ?? false
        let ports = await listeningPorts(processGroupID: processGroupID)
        let pr = await pullRequestMetadata(cwd: root.map { $0 } ?? cwd, branch: branch)

        return WorkspaceMetadata(
            gitRoot: root,
            branch: branch?.isEmpty == false ? branch : nil,
            isDirty: dirty,
            listeningPorts: ports,
            pullRequestNumber: pr?.number,
            checkSummary: pr?.checkSummary
        )
    }

    static func createWorktree(from cwd: URL, profile: SessionProfile) async throws -> URL {
        guard let rootPath = await runGit(["rev-parse", "--show-toplevel"], cwd: cwd) else {
            throw GitWorkspaceError.notGitRepository
        }

        let root = URL(fileURLWithPath: rootPath)
        let timestamp = ISO8601DateFormatter()
            .string(from: Date())
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        // Branch prefix is derived from the agent profile (this is a multi-CLI app, not codex-only),
        // and carries a short random suffix so two worktrees created in the same second don't collide.
        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
        let branch = "agentic/\(profile.rawValue.slugified)/\(timestamp)-\(suffix)"
        let worktreesRoot = root
            .deletingLastPathComponent()
            .appendingPathComponent(".agentic-terminal-worktrees", isDirectory: true)
        let worktree = worktreesRoot.appendingPathComponent(branch.pathSafeSlug, isDirectory: true)

        try FileManager.default.createDirectory(at: worktreesRoot, withIntermediateDirectories: true)
        try await runGitThrowing(["worktree", "add", "-b", branch, worktree.path, "HEAD"], cwd: root)
        return worktree
    }

    /// The changes an agent made on its worktree branch: diff against the merge-base with the base
    /// branch (main/master), falling back to uncommitted-vs-HEAD when there's no base branch.
    static func diff(cwd: URL) async -> WorkspaceDiff? {
        let base = await firstExistingRef(["main", "master"], cwd: cwd)
        var diffArguments = ["diff", "--no-color", "HEAD"]
        if let base, let mergeBase = await runGit(["merge-base", "HEAD", base], cwd: cwd), !mergeBase.isEmpty {
            diffArguments = ["diff", "--no-color", mergeBase]
        }

        guard let raw = await runGit(diffArguments, cwd: cwd) else { return nil }
        let files = UnifiedDiffParser.parse(raw)
        let isDirty = (await runGit(["status", "--porcelain"], cwd: cwd)).map { !$0.isEmpty } ?? false
        return WorkspaceDiff(files: files, isDirty: isDirty)
    }

    private static func firstExistingRef(_ refs: [String], cwd: URL) async -> String? {
        for ref in refs {
            if let value = await runGit(["rev-parse", "--verify", "--quiet", ref], cwd: cwd), !value.isEmpty {
                return ref
            }
        }
        return nil
    }

    private static func runGit(_ arguments: [String], cwd: URL) async -> String? {
        try? await runGitThrowing(arguments, cwd: cwd)
    }

    private static func listeningPorts(processGroupID: pid_t?) async -> [Int] {
        guard let processGroupID else { return [] }

        let output = try? await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            process.arguments = [
                "-a",
                "-g", "\(processGroupID)",
                "-iTCP",
                "-sTCP:LISTEN",
                "-P",
                "-n",
                "-FnP"
            ]

            let outputPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = Pipe()

            try process.run()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else { return "" }
            return String(
                data: outputPipe.fileHandleForReading.readDataToEndOfFile(),
                encoding: .utf8
            ) ?? ""
        }.value

        return parseListeningPorts(output ?? "")
    }

    struct PullRequestMetadata: Equatable {
        let number: Int
        let checkSummary: String?
    }

    private static func pullRequestMetadata(cwd: URL, branch: String?) async -> PullRequestMetadata? {
        guard let branch, !branch.isEmpty else { return nil }
        guard let output = try? await runCommand(
            executable: "/usr/bin/env",
            arguments: [
                "gh", "pr", "view", branch,
                "--json", "number,statusCheckRollup"
            ],
            cwd: cwd
        ) else {
            return nil
        }
        return parsePullRequestMetadata(output)
    }

    static func parsePullRequestMetadata(_ output: String) -> PullRequestMetadata? {
        guard let data = output.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let number = raw["number"] as? Int else {
            return nil
        }

        let checks = raw["statusCheckRollup"] as? [[String: Any]] ?? []
        let conclusionValues = checks.compactMap { check -> String? in
            if let conclusion = check["conclusion"] as? String, !conclusion.isEmpty {
                return conclusion.lowercased()
            }
            if let state = check["state"] as? String, !state.isEmpty {
                return state.lowercased()
            }
            if let status = check["status"] as? String, !status.isEmpty {
                return status.lowercased()
            }
            return nil
        }

        let checkSummary: String?
        if checks.isEmpty {
            checkSummary = nil
        } else if conclusionValues.contains(where: { $0 == "failure" || $0 == "failed" || $0 == "error" || $0 == "timed_out" || $0 == "cancelled" }) {
            checkSummary = "checks failing"
        } else if conclusionValues.contains(where: { $0 == "pending" || $0 == "queued" || $0 == "in_progress" || $0 == "expected" }) {
            checkSummary = "checks pending"
        } else if conclusionValues.count == checks.count {
            checkSummary = "checks passing"
        } else {
            checkSummary = "checks pending"
        }
        return PullRequestMetadata(number: number, checkSummary: checkSummary)
    }

    private static func parseListeningPorts(_ output: String) -> [Int] {
        let ports = output
            .split(separator: "\n")
            .compactMap { line -> Int? in
                guard line.hasPrefix("n") else { return nil }
                guard let colon = line.lastIndex(of: ":") else { return nil }
                let portPart = line[line.index(after: colon)...]
                    .prefix { $0.isNumber }
                return Int(portPart)
            }
        return Array(Set(ports)).sorted()
    }

    @discardableResult
    private static func runGitThrowing(_ arguments: [String], cwd: URL) async throws -> String {
        try await runCommand(executable: "/usr/bin/git", arguments: ["-C", cwd.path] + arguments, cwd: cwd)
    }

    @discardableResult
    private static func runCommand(executable: String, arguments: [String], cwd: URL) async throws -> String {
        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.currentDirectoryURL = cwd

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            try process.run()
            process.waitUntilExit()

            let output = String(
                data: outputPipe.fileHandleForReading.readDataToEndOfFile(),
                encoding: .utf8
            )?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            guard process.terminationStatus == 0 else {
                let error = String(
                    data: errorPipe.fileHandleForReading.readDataToEndOfFile(),
                    encoding: .utf8
                )?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                throw GitWorkspaceError.commandFailed(error?.isEmpty == false ? error! : "git failed")
            }

            return output
        }.value
    }
}

enum GitWorkspaceError: LocalizedError, Equatable {
    case notGitRepository
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .notGitRepository:
            return "The selected workspace is not inside a Git repository."
        case .commandFailed(let message):
            return message
        }
    }
}

private extension String {
    var slugified: String {
        lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
    }

    var pathSafeSlug: String {
        replacingOccurrences(of: "/", with: "-").slugified
    }
}
