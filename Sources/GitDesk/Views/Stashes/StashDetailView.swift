import GitCore
import SwiftUI

/// A stash: what it contains, and buttons to bring it back or delete it.
struct StashDetailView: View {
    let model: RepositoryModel
    @Bindable var detail: StashDetailModel
    let stash: Stash

    var body: some View {
        VStack(spacing: 0) {
            StashHeader(model: model, stash: stash)
            Divider()
            HStack(spacing: 0) {
                List(detail.files, selection: $detail.selectedFileID) { file in
                    FileChangeRow(change: file, toggle: nil)
                }
                .overlay {
                    if let message = detail.errorMessage {
                        ContentUnavailableView("Couldn't Load Stash", systemImage: "exclamationmark.triangle",
                                               description: Text(message))
                    }
                }
                .frame(minWidth: 240, idealWidth: 300, maxWidth: 360)

                Divider()

                StashFileDiff(state: detail.fileDiff)
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
            }
        }
        .task(id: stash.sha) { await detail.show(stash) }
        .task(id: detail.selectedFileID) { await detail.loadFileDiff(for: stash) }
    }
}

private struct StashHeader: View {
    let model: RepositoryModel
    let stash: Stash

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray.full")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(stash.title)
                    .font(.headline)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if let branch = stash.branchName {
                        Label(branch, systemImage: "arrow.triangle.branch")
                    }
                    Text(stash.date, format: .relative(presentation: .named))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Delete…", role: .destructive) { model.stashPendingDrop = stash }
                .help("Delete this stash (you can undo it)")
            Button("Apply") { model.applyStash(stash, pop: false) }
                .help("Bring these changes back and keep the stash")
            Button("Apply and Delete") { model.applyStash(stash, pop: true) }
                .buttonStyle(.borderedProminent)
                .help("Bring these changes back and remove the stash (git stash pop)")
        }
        .padding(12)
    }
}

private struct StashFileDiff: View {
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
