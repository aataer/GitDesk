import GitCore
import SwiftUI

/// Working-tree changes: file list + commit box on the left, diff on the right.
struct ChangesView: View {
    @Bindable var model: RepositoryModel
    @SceneStorage("changesListWidth") private var listWidth = 320.0

    var body: some View {
        ResizableSplit(axis: .horizontal, firstSize: $listWidth, firstRange: 220...420, secondMinimum: 300) {
            VStack(spacing: 0) {
                FileChangeList(model: model)
                Divider()
                CommitComposer(model: model)
            }
        } second: {
            ChangesDiffPane(model: model)
        }
        .task(id: DiffRequest(selection: model.selectedChangeIDs, generation: model.statusGeneration)) {
            await model.loadSelectedDiff()
        }
        .confirmationDialog(discardTitle, isPresented: $model.isConfirmingDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive, action: model.confirmDiscard)
        } message: {
            Text("Edited files go back to their last staged or committed version. New files are moved to the Trash, so you can still get them back.")
        }
    }

    private var discardTitle: String {
        let count = model.changesPendingDiscard?.count ?? 0
        return String(inflecting: "Discard changes to ^[\(count) file](inflect: true)?")
    }
}

/// Reload the diff when the selection changes or when the files change on disk.
private struct DiffRequest: Hashable {
    let selection: Set<FileChange.ID>
    let generation: Int
}

private struct ChangesDiffPane: View {
    @Bindable var model: RepositoryModel

    var body: some View {
        switch model.selectedDiff {
        case .none:
            NoFileSelectedView(model: model)
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let diff, let change):
            DiffView(diff: diff, hunkActions: hunkActions(for: change, diff: diff),
                     lineSelection: lineSelection(for: change, diff: diff))
                .confirmationDialog("Discard this change block?", isPresented: $model.isConfirmingHunkDiscard,
                                    titleVisibility: .visible) {
                    Button("Discard", role: .destructive) { model.confirmDiscardHunk(of: diff) }
                } message: {
                    Text("These lines go back to their last staged or committed version. This can't be undone.")
                }
        case .failed(_, let message):
            ContentUnavailableView("Couldn't Show Changes", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        case .conflict(let document, let change):
            ConflictResolverView(model: model, document: document, change: change)
        }
    }

    private func hunkActions(for change: FileChange, diff: FileDiff) -> [HunkAction] {
        guard diff.canBuildPatches else { return [] }
        switch change.area {
        case .staged:
            return [HunkAction(id: "unstage", systemImage: "minus.circle", title: {
                $0 == 0 ? String(localized: "Unstage") : String(inflecting: "Unstage ^[\($0) Line](inflect: true)")
            }) { model.unstage($0, of: diff) }]
        case .unstaged:
            return [
                HunkAction(id: "discard", systemImage: "arrow.uturn.backward", role: .destructive, title: {
                    $0 == 0 ? String(localized: "Discard") : String(inflecting: "Discard ^[\($0) Line](inflect: true)")
                }) { model.hunkPendingDiscard = $0 },
                HunkAction(id: "stage", systemImage: "plus.circle", title: {
                    $0 == 0 ? String(localized: "Stage") : String(inflecting: "Stage ^[\($0) Line](inflect: true)")
                }) { model.stage($0, of: diff) },
            ]
        case .untracked, .conflicted:
            return []
        }
    }

    private func lineSelection(for change: FileChange, diff: FileDiff) -> DiffLineSelection? {
        guard diff.canBuildPatches, change.area == .staged || change.area == .unstaged else { return nil }
        return DiffLineSelection(selectedIDs: model.selectedDiffLineIDs) { line, hunk, extend in
            model.toggleLineSelection(line, in: hunk, extendingRange: extend)
        }
    }
}

private struct NoFileSelectedView: View {
    let model: RepositoryModel

    var body: some View {
        let count = model.selectedChangeIDs.count
        if count > 1 {
            ContentUnavailableView {
                Label("^[\(count) file](inflect: true) selected", systemImage: "doc.on.doc")
            } actions: {
                Button("Stage or Unstage Selected") {
                    model.toggleStage(model.changes(for: model.selectedChangeIDs))
                }
            }
        } else if model.status.isClean {
            ContentUnavailableView("No Local Changes", systemImage: "checkmark.seal",
                                   description: Text("Everything is committed. Edit files and they'll show up here."))
        } else {
            ContentUnavailableView("Select a File", systemImage: "doc.text.magnifyingglass",
                                   description: Text("Choose a changed file to see exactly what's different."))
        }
    }
}
