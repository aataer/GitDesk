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
                    CommitHeader(commit: commit, detail: detail)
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
