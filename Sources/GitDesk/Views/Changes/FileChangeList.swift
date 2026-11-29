import GitCore
import SwiftUI

struct FileChangeList: View {
    @Bindable var model: RepositoryModel

    var body: some View {
        List(selection: $model.selectedChangeIDs) {
            if !model.status.conflicted.isEmpty {
                Section {
                    ForEach(model.status.conflicted) { change in
                        FileChangeRow(change: change, toggle: nil)
                    }
                } header: {
                    ChangeSectionHeader(title: "Conflicts", count: model.status.conflicted.count)
                }
            }

            Section {
                ForEach(model.status.staged) { change in
                    FileChangeRow(change: change) { model.toggleStage([change]) }
                }
            } header: {
                ChangeSectionHeader(title: "Staged", count: model.status.staged.count,
                                    actionTitle: "Unstage All", action: model.unstageAll)
            }

            Section {
                ForEach(model.status.unstaged) { change in
                    FileChangeRow(change: change) { model.toggleStage([change]) }
                }
            } header: {
                ChangeSectionHeader(title: "Changes", count: model.status.unstaged.count,
                                    actionTitle: "Stage All", action: model.stageAll,
                                    secondaryTitle: "Stash…", secondaryAction: { model.isPresentingStashSheet = true },
                                    secondaryEnabled: !model.status.isClean)
            }
        }
        .contextMenu(forSelectionType: FileChange.ID.self) { ids in
            FileChangeContextMenu(model: model, changes: model.changes(for: ids))
        } primaryAction: { ids in
            model.toggleStage(model.changes(for: ids))
        }
        .onKeyPress(.space) {
            guard !model.selectedChangeIDs.isEmpty else { return .ignored }
            model.toggleStage(model.changes(for: model.selectedChangeIDs))
            return .handled
        }
        .onDeleteCommand {
            let discardable = model.changes(for: model.selectedChangeIDs).filter(\.isDiscardable)
            if !discardable.isEmpty { model.changesPendingDiscard = discardable }
        }
        .overlay {
            if model.status.isClean {
                ContentUnavailableView("No Local Changes", systemImage: "checkmark.seal",
                                       description: Text("Everything is committed."))
            }
        }
    }
}

private struct ChangeSectionHeader: View {
    let title: LocalizedStringKey
    let count: Int
    var actionTitle: LocalizedStringKey?
    var action: (() -> Void)?
    var secondaryTitle: LocalizedStringKey?
    var secondaryAction: (() -> Void)?
    var secondaryEnabled = true

    var body: some View {
        HStack(spacing: 8) {
            // The section name never truncates; the link buttons give way first.
            Text(title).fixedSize()
            Text(count, format: .number)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
            Spacer(minLength: 4)
            // Hidden (not just transparent) when unavailable, so they don't take space from the title.
            if let secondaryTitle, let secondaryAction, secondaryEnabled {
                Button(secondaryTitle, action: secondaryAction)
                    .buttonStyle(.link)
                    .controlSize(.small)
                    .lineLimit(1)
                    .help("Put all local changes aside for later")
            }
            if let actionTitle, let action, count > 0 {
                Button(actionTitle, action: action)
                    .buttonStyle(.link)
                    .controlSize(.small)
                    .lineLimit(1)
            }
        }
    }
}

private struct FileChangeContextMenu: View {
    let model: RepositoryModel
    let changes: [FileChange]
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let stageable = changes.filter { $0.area != .staged }
        let unstageable = changes.filter { $0.area == .staged }
        let discardable = changes.filter(\.isDiscardable)
        let conflicted = changes.filter { $0.area == .conflicted }

        if !conflicted.isEmpty {
            Button("Mark as Resolved") { model.markResolved(conflicted) }
            if conflicted.count == 1, let change = conflicted.first {
                Button("Keep Ours") { model.resolveWholeFile(change, takingOurs: true) }
                Button("Keep Theirs") { model.resolveWholeFile(change, takingOurs: false) }
            }
            Divider()
        }

        Button("Stage") { model.toggleStage(stageable) }
            .disabled(stageable.isEmpty)
        Button("Unstage") { model.toggleStage(unstageable) }
            .disabled(unstageable.isEmpty)
        Divider()
        Button("Discard Changes…", role: .destructive) { model.changesPendingDiscard = discardable }
            .disabled(discardable.isEmpty)
        if changes.count == 1, let change = changes.first {
            Divider()
            Button("Open") { SystemActions.openWithDefaultApp(model.fileURL(for: change)) }
                .disabled(change.kind == .deleted)
            Button("Reveal in Finder") { SystemActions.revealInFinder(model.fileURL(for: change)) }
                .disabled(change.kind == .deleted)
            Button("Copy Path") { SystemActions.copyToPasteboard(change.path) }
            Divider()
            Button("Blame and History") { openWindow(value: model.fileWindowTarget(for: change.path)) }
                .disabled(change.kind == .untracked || change.kind == .added)
        }
    }
}

extension FileChange {
    /// Unstaged edits and new files can be discarded; staged changes must be unstaged first.
    var isDiscardable: Bool { area == .unstaged || area == .untracked }
}
