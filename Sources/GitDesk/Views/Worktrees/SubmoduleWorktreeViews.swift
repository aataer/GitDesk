import GitCore
import SwiftUI

struct SubmoduleRow: View {
    let submodule: Submodule

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(submodule.path).lineLimit(1).truncationMode(.middle)
                if let note = submodule.state.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: submodule.state == .upToDate ? "shippingbox" : "shippingbox.circle")
                .foregroundStyle(submodule.state == .upToDate ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
        }
        .help(submodule.url ?? submodule.path)
    }
}

struct WorktreeRow: View {
    let worktree: Worktree
    let isThisWindow: Bool

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(worktree.name).lineLimit(1).truncationMode(.middle).bold(isThisWindow)
                Text(worktree.branchDescription).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        } icon: {
            Image(systemName: isThisWindow ? "folder.fill" : "folder")
                .foregroundStyle(isThisWindow ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        }
        .help(worktree.path)
    }
}

extension Submodule.State {
    var note: String? {
        switch self {
        case .upToDate: nil
        case .uninitialized: String(localized: "Not downloaded")
        case .outOfSync: String(localized: "At a different commit")
        case .conflicted: String(localized: "Conflict")
        }
    }
}

extension Worktree {
    var branchDescription: String {
        if let branch { return branch }
        if isBare { return String(localized: "Bare") }
        return String(localized: "Detached at \(String((headSHA ?? "").prefix(7)))")
    }
}

/// Detail pane for a selected submodule.
struct SubmoduleDetailView: View {
    let model: RepositoryModel
    let submodule: Submodule
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                LabeledContent("Path", value: submodule.path)
                if let url = submodule.url {
                    LabeledContent("Source") { Text(url).textSelection(.enabled) }
                }
                LabeledContent(submodule.state == .uninitialized ? "Recorded Commit" : "Checked-Out Commit") {
                    Text(submodule.sha.prefix(12)).monospaced().textSelection(.enabled)
                }
                LabeledContent("State", value: submodule.state.note ?? String(localized: "Up to date"))
            } footer: {
                Text(footer).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Open in New Window") { openWindow(value: model.submoduleURL(submodule)) }
                        .disabled(submodule.state == .uninitialized)
                    Button(submodule.state == .uninitialized ? "Download" : "Update") {
                        model.updateSubmodules([submodule])
                    }
                    .disabled(model.isBusy || submodule.state == .upToDate)
                    Spacer()
                    Button("Show in Finder") { SystemActions.revealInFinder(model.submoduleURL(submodule)) }
                        .disabled(submodule.state == .uninitialized)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(submodule.name)
    }

    private var footer: String {
        switch submodule.state {
        case .upToDate:
            String(localized: "A submodule is another repository inside this one, pinned to a commit. Open it in its own window to work on it.")
        case .uninitialized:
            String(localized: "Download clones it from its source and checks out the commit this repository records.")
        case .outOfSync:
            String(localized: "Update checks out the commit this repository records. Commit here instead to record the new commit.")
        case .conflicted:
            String(localized: "Both sides of a merge changed the recorded commit. Pick one in Changes.")
        }
    }
}

/// Detail pane for a selected worktree.
struct WorktreeDetailView: View {
    let model: RepositoryModel
    let worktree: Worktree
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                LabeledContent("Folder") { Text(worktree.path).textSelection(.enabled) }
                LabeledContent("Branch", value: worktree.branchDescription)
                if worktree.isLocked {
                    LabeledContent("Locked", value: worktree.lockReason ?? String(localized: "Yes"))
                }
                if worktree.isPrunable {
                    LabeledContent("Status", value: String(localized: "Folder is missing"))
                }
            } footer: {
                Text("Worktrees let you check out several branches at once, each in its own folder, sharing one repository.")
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    if model.isThisWorktree(worktree) {
                        Text("Open in this window").foregroundStyle(.secondary)
                    } else {
                        Button("Open in New Window") { openWindow(value: worktree.url.canonicalDirectoryURL) }
                            .disabled(worktree.isPrunable || worktree.isBare)
                    }
                    Button("Show in Finder") { SystemActions.revealInFinder(worktree.url) }
                        .disabled(worktree.isPrunable)
                    Spacer()
                    if worktree.isPrunable {
                        Button("Forget Missing Worktrees", action: model.pruneWorktrees)
                    } else if !worktree.isMain && !model.isThisWorktree(worktree) {
                        Button("Remove…", role: .destructive) { model.worktreePendingRemoval = worktree }
                            .disabled(worktree.isLocked)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(worktree.name)
    }
}
