import GitCore
import SwiftUI

/// Commit list on top, selected commit's details below.
struct HistoryView: View {
    let model: RepositoryModel
    @Bindable var history: HistoryModel
    let revision: String
    @SceneStorage("historyTableHeight") private var tableHeight = 340.0

    var body: some View {
        ResizableSplit(axis: .vertical, firstSize: $tableHeight, firstRange: 160...2000, secondMinimum: 220) {
            CommitTable(model: model, history: history)
        } second: {
            CommitDetailPane(model: model, history: history)
        }
        .task(id: HistoryRequest(revision: revision, scope: history.scope)) {
            await history.show(revision: revision)
        }
        .task(id: history.selectedCommitID) { await history.loadDetail() }
        .task(id: history.selectedFileID) { await history.loadFileDiff() }
    }
}

private struct HistoryRequest: Hashable {
    let revision: String
    let scope: HistoryModel.Scope
}

private struct CommitTable: View {
    let model: RepositoryModel
    @Bindable var history: HistoryModel

    var body: some View {
        Table(history.rows, selection: $history.selectedCommitID) {
            TableColumn("Message") { row in
                HStack(spacing: 6) {
                    CommitGraphCell(row: row.graph, laneCount: history.maxLaneCount,
                                    isHead: row.commit.refs.contains { $0.isCurrent || $0.kind == .head })
                    CommitMessageCell(commit: row.commit)
                }
                .onAppear { history.rowAppeared(row) }
            }
            // Explicit width: otherwise the column asks for its widest row and squeezes the sidebar.
            .width(min: 180, ideal: 420)
            TableColumn("Author") { row in
                Text(row.commit.authorName)
                    .lineLimit(1)
                    .help(row.commit.authorEmail)
            }
            .width(min: 90, ideal: 140, max: 240)
            TableColumn("Date") { row in
                Text(row.commit.authorDate, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 130, ideal: 175, max: 220)
            TableColumn("Commit") { row in
                Text(verbatim: row.commit.shortSHA)
                    .font(.body.monospaced())
                    .foregroundStyle(.secondary)
            }
            .width(min: 84, ideal: 96, max: 120)
        }
        .contextMenu(forSelectionType: Commit.ID.self) { ids in
            if let commit = commit(for: ids) {
                CommitContextMenu(model: model, commit: commit)
            }
        }
        .overlay {
            HistoryEmptyState(history: history)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HistoryScopeBar(history: history)
        }
    }

    private func commit(for ids: Set<Commit.ID>) -> Commit? {
        guard ids.count == 1, let id = ids.first else { return nil }
        return history.commit(withID: id)
    }
}

private struct CommitMessageCell: View {
    let commit: Commit

    var body: some View {
        HStack(spacing: 4) {
            ForEach(commit.refs) { ref in
                RefBadge(ref: ref)
            }
            Text(commit.subject)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(commit.isMerge ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        }
        .help(commit.subject)
    }
}

private struct CommitContextMenu: View {
    let model: RepositoryModel
    let commit: Commit

    var body: some View {
        Button("Copy Commit ID") { SystemActions.copyToPasteboard(commit.sha) }
        Button("Copy Message") { SystemActions.copyToPasteboard(commit.subject) }
        if let hosting = model.pullRequests?.hosting {
            Button("Open on \(hosting.provider.displayName)") { model.openOnHost(commit: commit.sha) }
        }
        Divider()
        Button("Cherry-pick onto “\(model.currentBranchName)”") { model.cherryPick(commit) }
            .disabled(model.status.operation != nil)
            .help("Apply this commit's changes as a new commit on your current branch")
        Button("Edit History from Here…") { model.prepareInteractiveRebase(from: commit) }
            .disabled(model.status.operation != nil || !model.status.isClean)
            .help("Reorder, reword, squash or drop this commit and the ones after it")
        Button("Revert Commit") { model.revert(commit) }
            .disabled(model.status.operation != nil)
            .help("Add a new commit that undoes this one")
        Divider()
        Button("New Tag…") { model.requestNewTag(at: commit) }
        Button("New Branch from This Commit…") {
            model.requestNewBranch(from: commit.sha, title: commit.shortSHA)
        }
    }
}

private struct HistoryEmptyState: View {
    let history: HistoryModel

    var body: some View {
        if let message = history.loadErrorMessage, history.rows.isEmpty {
            ContentUnavailableView("Couldn't Load History", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        } else if history.rows.isEmpty && !history.isLoading {
            ContentUnavailableView("No Commits Yet", systemImage: "clock",
                                   description: Text("Your first commit will show up here."))
        }
    }
}

/// "Current Branch / All Branches" switch above the commit list (only for HEAD's history).
private struct HistoryScopeBar: View {
    @Bindable var history: HistoryModel

    var body: some View {
        if history.isShowingHead {
            HStack {
                Picker("Show", selection: $history.scope) {
                    Text("Current Branch").tag(HistoryModel.Scope.currentBranch)
                    Text("All Branches").tag(HistoryModel.Scope.allBranches)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Show only this branch's commits, or every branch with how they connect")
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)
        }
    }
}
