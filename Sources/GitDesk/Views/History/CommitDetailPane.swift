import GitCore
import SwiftUI

struct CommitDetailPane: View {
    let model: RepositoryModel
    @Bindable var history: HistoryModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        switch history.detail {
        case .none:
            ContentUnavailableView("Select a Commit", systemImage: "clock",
                                   description: Text("Pick a commit to see what it changed."))
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView("Couldn't Load Commit", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        case .loaded(let commit, let detail):
            // A plain HStack, not an HSplitView: nested inside the VSplitView, an HSplitView reports its
            // current pane widths as its minimum and pushes the detail column wider than the window.
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    CommitHeader(commit: commit, detail: detail, pullRequests: model.pullRequests)
                    Divider()
                    List(detail.changedFiles, selection: $history.selectedFileID) { file in
                        FileChangeRow(change: file, toggle: nil)
                    }
                    .contextMenu(forSelectionType: FileChange.ID.self) { ids in
                        if ids.count == 1, let file = detail.changedFiles.first(where: { ids.contains($0.id) }) {
                            Button("Blame and History") { openWindow(value: model.fileWindowTarget(for: file.path)) }
                                .disabled(file.kind == .deleted)
                            Button("Copy Path") { SystemActions.copyToPasteboard(file.path) }
                        }
                    }
                }
                .frame(minWidth: 240, idealWidth: 300, maxWidth: 360)

                Divider()

                CommitFileDiff(state: history.fileDiff)
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
            }
        }
    }
}

private struct CommitHeader: View {
    let commit: Commit
    let detail: CommitDetail
    let pullRequests: PullRequestsModel?

    var body: some View {
        let parts = detail.message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let body = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""

        VStack(alignment: .leading, spacing: 6) {
            Text(parts.first.map(String.init) ?? commit.subject)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            if !body.isEmpty {
                ScrollView {
                    Text(body)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                .fixedSize(horizontal: false, vertical: true)
            }
            LabeledContent("Author") {
                Text("\(commit.authorName) <\(commit.authorEmail)>")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            LabeledContent("Date") {
                Text(commit.authorDate, format: .dateTime.weekday().day().month().year().hour().minute())
            }
            LabeledContent("Commit") {
                HStack(spacing: 4) {
                    Text(verbatim: commit.shortSHA).font(.callout.monospaced())
                    Button("Copy Commit ID", systemImage: "doc.on.doc") {
                        SystemActions.copyToPasteboard(commit.sha)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Copy full commit ID")
                }
            }
            if let pullRequests {
                CommitChecksRow(pullRequests: pullRequests, sha: commit.sha)
            }
            if commit.isMerge {
                Label("Merge commit — changes are shown against the first parent.", systemImage: "arrow.triangle.merge")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
        .textSelection(.enabled)
        .padding(12)
    }
}

/// CI results for a commit. Loads by itself only when an account for the host is saved; otherwise the
/// user clicks, so browsing history never sends requests on its own.
private struct CommitChecksRow: View {
    let pullRequests: PullRequestsModel
    let sha: String
    @State private var state: LoadState = .idle
    @State private var isExpanded = false

    enum LoadState: Equatable {
        case idle, loading, loaded(CIStatus), failed(String)
    }

    var body: some View {
        LabeledContent("Checks") {
            switch state {
            case .idle:
                Button("Show") { Task { await load(force: true) } }
                    .buttonStyle(.link)
            case .loading:
                ProgressView().controlSize(.small)
            case .failed(let message):
                Text(verbatim: message).foregroundStyle(.secondary).lineLimit(2)
            case .loaded(let status) where status.checks.isEmpty:
                Text("None reported").foregroundStyle(.secondary)
            case .loaded(let status):
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        if let overall = status.overall { CheckStateIcon(state: overall) }
                        Text(summary(status))
                    }
                }
                .buttonStyle(.borderless)
                .popover(isPresented: $isExpanded, arrowEdge: .bottom) {
                    List(status.checks) { CheckRow(check: $0) }
                        .frame(width: 360, height: min(CGFloat(status.checks.count) * 44 + 20, 360))
                }
            }
        }
        .task(id: sha) {
            state = .idle
            await load(force: false)
        }
    }

    private func summary(_ status: CIStatus) -> String {
        let failed = status.checks.count { $0.state == .failure }
        let running = status.checks.count { $0.state == .pending }
        if failed > 0 { return String(inflecting: "^[\(failed) failed](inflect: true)") }
        if running > 0 { return String(inflecting: "^[\(running) running](inflect: true)") }
        return String(inflecting: "^[\(status.checks.count) passed](inflect: true)")
    }

    private func load(force: Bool) async {
        if force { state = .loading }
        do {
            if let status = try await pullRequests.loadStatus(for: sha, force: force) { state = .loaded(status) }
            else if force { state = .idle }
        } catch is CancellationError {
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

private struct CommitFileDiff: View {
    let state: DiffState

    var body: some View {
        switch state {
        case .none, .conflict:
            ContentUnavailableView("Select a File", systemImage: "doc.text.magnifyingglass")
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let diff, _):
            DiffView(diff: diff)
        case .failed(_, let message):
            ContentUnavailableView("Couldn't Show Changes", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        }
    }
}
