import AppKit
import GitCore

/// Undo for git actions: every undoable operation registers an `UndoEntry` with the window's
/// undo manager (Edit ▸ Undo, ⌘Z) and shows it in a toast with an Undo button.
extension RepositoryModel {
    func registerUndo(_ entry: UndoEntry) {
        undoToast = entry
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.undo(entry) } // UndoManager calls back on the main thread
        }
        undoManager.setActionName(entry.actionName)
    }

    /// Takes back `entry`, but only if HEAD is still where the action left it.
    @discardableResult
    func undo(_ entry: UndoEntry) -> Task<Void, Never> {
        if undoToast?.id == entry.id { undoToast = nil }
        // Undone from the toast: drop the menu's copy so ⌘Z doesn't try again.
        undoManager?.removeAllActions(withTarget: self)
        return run(.undo, reloadHistory: true) {
            if let expected = entry.expectedHead, await self.repository.resolve("HEAD") != expected {
                throw UndoError.headMoved
            }
            switch entry.action {
            case .resetSoft(let sha, let message):
                try await self.repository.reset(to: sha, mode: .soft)
                if let message { self.restoreCommitMessage(message) }
            case .resetKeep(let sha):
                try await self.repository.reset(to: sha, mode: .keep)
            case .restoreBranch(let name, let sha):
                try await self.repository.restoreBranch(named: name, at: sha)
            case .deleteBranch(let name, let previous):
                if let previous { try await self.repository.switchTo(branchNamed: previous) }
                try await self.repository.deleteBranch(named: name, force: true)
            case .switchBranch(let name):
                try await self.repository.switchTo(branchNamed: name)
            case .restoreStash(let sha, let message):
                try await self.repository.restoreStash(sha: sha, message: message)
            case .deleteTag(let name):
                try await self.repository.deleteTag(named: name)
            case .restoreTag(let name, let sha, let message):
                try await self.repository.createTag(named: name, at: sha, message: message)
            }
            AccessibilityNotification.Announcement(String(localized: "Undone: \(entry.actionName)")).post()
        }
    }

    func dismissUndoToast() {
        undoToast = nil
    }

    /// Puts an undone commit's message back into the commit box, so committing again is one click.
    private func restoreCommitMessage(_ message: String) {
        guard commitSummary.isEmpty, commitDescription.isEmpty else { return }
        let parts = message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        commitSummary = parts.first.map(String.init) ?? ""
        commitDescription = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    /// For merge, rebase, cherry-pick, revert and pull: go back to the previous HEAD if it moved.
    static func undoMovingHead(_ actionName: String, _ message: String) -> UndoBuilder {
        { before, after in
            guard let before, before != after else { return nil }
            return UndoEntry(actionName: actionName, message: message, expectedHead: after,
                             action: .resetKeep(to: before))
        }
    }

    static func undoDeletingBranch(_ name: String, sha: String) -> UndoEntry {
        UndoEntry(actionName: String(localized: "Delete Branch"),
                  message: String(localized: "Deleted branch “\(name)”"),
                  expectedHead: nil, action: .restoreBranch(name: name, sha: sha))
    }
}
