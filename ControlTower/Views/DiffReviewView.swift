import SwiftUI

/// Native per-worktree review panel: the agent's changes (red/green hunks, collapsible per file)
/// plus a merge-readiness checklist - so reviewing an agent's work never leaves the app.
struct DiffReviewView: View {
    let session: TerminalSession
    let onClose: () -> Void

    @State private var diff: WorkspaceDiff?
    @State private var isLoading = true

    private var readiness: MergeReadiness? { diff.map(MergeReadiness.evaluate) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .frame(width: 720, height: 560)
        .task(id: session.id) { await load() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: session.profile.systemImage).foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 1) {
                Text("Review \(session.title)").font(.headline)
                Text(session.cwd.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let diff, !diff.isEmpty {
                Text("+\(diff.insertions) −\(diff.deletions)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button("Done", action: onClose).keyboardShortcut(.defaultAction)
        }
        .padding()
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            ProgressView("Computing diff…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let diff, !diff.isEmpty {
            HSplitView {
                readinessPanel
                    .frame(minWidth: 200, idealWidth: 230, maxWidth: 280)
                diffScroll(diff)
            }
        } else {
            ContentUnavailableView(
                "No changes",
                systemImage: "checkmark.circle",
                description: Text("This worktree has no changes versus its base branch.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var readinessPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let readiness {
                Label(readiness.isReady ? "Merge-ready" : "Needs attention",
                      systemImage: readiness.isReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(readiness.isReady ? .green : .orange)

                checklistRow("Has changes", readiness.hasChanges)
                checklistRow("All committed", readiness.isCommitted)
                checklistRow("No conflict markers", !readiness.hasConflictMarkers)
                checklistRow("No exposed secrets", readiness.possibleSecrets.isEmpty)

                if !readiness.possibleSecrets.isEmpty {
                    Text("Possible secrets:").font(.caption.bold()).foregroundStyle(.red)
                    ForEach(readiness.possibleSecrets, id: \.self) { secret in
                        Text(secret)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                }
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func checklistRow(_ title: String, _ pass: Bool) -> some View {
        Label(title, systemImage: pass ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.callout)
            .foregroundStyle(pass ? .green : .orange)
    }

    private func diffScroll(_ diff: WorkspaceDiff) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(diff.files) { file in
                    DiffFileView(file: file)
                }
            }
            .padding(10)
        }
    }

    private func load() async {
        isLoading = true
        diff = await GitWorkspaceInspector.diff(cwd: session.cwd)
        isLoading = false
    }
}

private struct DiffFileView: View {
    let file: DiffFile
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right").font(.caption2)
                    Image(systemName: statusIcon).foregroundStyle(statusColor)
                    Text(file.path).font(.system(.callout, design: .monospaced).weight(.medium)).lineLimit(1)
                    Spacer()
                    Text("+\(file.insertions) −\(file.deletions)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(6)
            .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))

            if isExpanded {
                ForEach(file.hunks) { hunk in
                    Text(hunk.header).font(.caption2.monospaced()).foregroundStyle(.secondary).padding(.top, 6)
                    ForEach(Array(hunk.lines.enumerated()), id: \.offset) { _, line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                            .background(background(for: line.kind))
                            .foregroundStyle(foreground(for: line.kind))
                    }
                }
            }
        }
    }

    private var statusIcon: String {
        switch file.status {
        case .added: return "plus.circle"
        case .deleted: return "minus.circle"
        case .renamed: return "arrow.triangle.turn.up.right.circle"
        case .modified: return "pencil.circle"
        }
    }

    private var statusColor: Color {
        switch file.status {
        case .added: return .green
        case .deleted: return .red
        case .renamed: return .blue
        case .modified: return .orange
        }
    }

    private func background(for kind: DiffLine.Kind) -> Color {
        switch kind {
        case .addition: return .green.opacity(0.16)
        case .deletion: return .red.opacity(0.16)
        case .context: return .clear
        }
    }

    private func foreground(for kind: DiffLine.Kind) -> Color {
        switch kind {
        case .addition: return .green
        case .deletion: return .red
        case .context: return .primary
        }
    }
}
