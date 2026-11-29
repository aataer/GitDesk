import GitCore
import SwiftUI

/// Every commit that changed the file (following renames), and what each one changed.
struct FileHistoryView: View {
    @Bindable var model: FileInspectorModel

    var body: some View {
        HStack(spacing: 0) {
            List(model.history, selection: $model.selectedCommitID) { commit in
                VStack(alignment: .leading, spacing: 2) {
                    Text(commit.subject).lineLimit(2)
                    HStack(spacing: 6) {
                        Text(verbatim: commit.shortSHA).font(.caption.monospaced())
                        Text(commit.authorName)
                        Text(commit.authorDate, format: .relative(presentation: .named))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .padding(.vertical, 2)
                .contextMenu {
                    Button("Copy Commit ID") { SystemActions.copyToPasteboard(commit.sha) }
                }
            }
            .overlay {
                if model.history.isEmpty {
                    ContentUnavailableView("No History", systemImage: "clock",
                                           description: Text("This file hasn't been committed yet."))
                }
            }
            .frame(minWidth: 260, idealWidth: 320, maxWidth: 400)

            Divider()

            FileHistoryDiff(state: model.commitDiff)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
        }
        .task { await model.loadHistory() }
        .task(id: model.selectedCommitID) { await model.loadCommitDiff() }
    }
}

private struct FileHistoryDiff: View {
    let state: DiffState

    var body: some View {
        switch state {
        case .none, .conflict:
            ContentUnavailableView("Select a Commit", systemImage: "clock")
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let diff, _):
            DiffView(diff: diff)
        case .failed(_, let message):
            ContentUnavailableView("Couldn't Show Changes", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        }
    }
}
