import Foundation

/// Something the user can take back with ⌘Z or the Undo button in the toast.
struct UndoEntry: Identifiable {
    enum Action {
        /// Undo a commit / amend: move the branch back, keep the changes staged.
        case resetSoft(to: String, restoreMessage: String?)
        /// Undo a merge, rebase, cherry-pick, revert or pull: move back, refusing to lose local edits.
        case resetKeep(to: String)
        case restoreBranch(name: String, sha: String)
        case deleteBranch(name: String, switchBackTo: String?)
        case switchBranch(name: String)
        case restoreStash(sha: String, message: String)
        case deleteTag(name: String)
        case restoreTag(name: String, sha: String, message: String?)
    }

    let id = UUID()
    /// For the Edit menu: "Undo Commit".
    let actionName: String
    /// For the toast: "Committed “Fix login”".
    let message: String
    /// HEAD must still be here when undoing, or newer work would be thrown away.
    let expectedHead: String?
    let action: Action
}

enum UndoError: LocalizedError {
    case headMoved

    var errorDescription: String? {
        String(localized: "The branch has changed since then, so this can't be undone automatically.")
    }
}
