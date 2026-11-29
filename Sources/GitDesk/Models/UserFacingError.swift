import Foundation
import GitCore

/// What the user was trying to do when something failed. Drives the wording and offered fixes.
enum OperationContext {
    case fetch, pull, push, commit, stage, discard, createBranch, other
    case merge, rebase, cherryPick, revert, continueOperation, abortOperation, resolveConflict
    case stash, tag, undo, submodules, worktree
    case removeWorktree(Worktree)
    case switchBranch(Branch)
    case deleteBranch(String)
}

/// A one-click fix offered next to an error.
enum Recovery: Identifiable, Hashable {
    case pullWithRebase
    case pullWithMerge
    case stashAndSwitch(Branch)
    case forceDeleteBranch(String)
    case forceRemoveWorktree(Worktree)

    var id: Self { self }

    var title: String {
        switch self {
        case .pullWithRebase: String(localized: "Pull with Rebase")
        case .pullWithMerge: String(localized: "Pull with Merge")
        case .stashAndSwitch: String(localized: "Stash Changes and Switch")
        case .forceDeleteBranch: String(localized: "Delete Anyway")
        case .forceRemoveWorktree: String(localized: "Remove Anyway")
        }
    }

    var isDestructive: Bool {
        switch self {
        case .forceDeleteBranch, .forceRemoveWorktree: true
        default: false
        }
    }
}

/// An error explained in plain language. The raw git output is kept for the details section.
struct UserFacingError: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let details: String?
    let recoveries: [Recovery]

    /// Full alert text: explanation first, git's own words after.
    var alertMessage: String {
        guard let details, !details.isEmpty, details != message else { return message }
        let trimmed = details.count > 600 ? details.prefix(600) + "…" : Substring(details)
        return message + "\n\n" + String(localized: "Git said:") + "\n" + trimmed
    }

    init(title: String, message: String, details: String? = nil, recoveries: [Recovery] = []) {
        self.title = title
        self.message = message
        self.details = details
        self.recoveries = recoveries
    }

    init(_ error: any Error, context: OperationContext) {
        guard let gitError = error as? GitError else {
            self.init(title: Self.genericTitle(for: context), message: error.localizedDescription)
            return
        }
        let details = gitError.message
        switch GitFailure(gitError) {
        case .pushRejectedRemoteHasNewCommits:
            self.init(title: String(localized: "The remote has new commits"),
                      message: String(localized: "Someone pushed commits that you don't have yet. Pull them first, then push again."),
                      details: details, recoveries: [.pullWithRebase, .pullWithMerge])
        case .pullBranchesDiverged:
            self.init(title: String(localized: "Your branch and the remote have diverged"),
                      message: String(localized: "Both sides have new commits. Rebase puts your commits on top of the remote ones (cleaner history); merge creates a merge commit."),
                      details: details, recoveries: [.pullWithRebase, .pullWithMerge])
        case .localChangesWouldBeOverwritten:
            var recoveries: [Recovery] = []
            if case .switchBranch(let branch) = context { recoveries.append(.stashAndSwitch(branch)) }
            self.init(title: String(localized: "You have uncommitted changes"),
                      message: String(localized: "Git stopped so your local changes are not lost. Commit them, or stash them to bring them back later."),
                      details: details, recoveries: recoveries)
        case .mergeConflict:
            self.init(title: String(localized: "There are conflicts to resolve"),
                      message: String(localized: "Some files were changed on both sides. They are listed under Conflicts in Changes: edit them, then stage them."),
                      details: details)
        case .noUpstream:
            self.init(title: String(localized: "This branch isn't on the remote yet"),
                      message: String(localized: "Use Publish Branch to push it and start tracking it."),
                      details: details)
        case .authenticationFailed:
            self.init(title: String(localized: "Couldn't sign in to the remote"),
                      message: String(localized: "Git needs credentials for this remote. Sign in once with git in Terminal (macOS Keychain will remember it), or use an SSH remote."),
                      details: details)
        case .sshPermissionDenied:
            self.init(title: String(localized: "SSH key was rejected"),
                      message: String(localized: "The remote didn't accept your SSH key. Check that your key is added to ssh-agent and to your account on the server."),
                      details: details)
        case .hostUnreachable:
            self.init(title: String(localized: "Can't reach the remote"),
                      message: String(localized: "Check your internet connection or VPN and try again."),
                      details: details)
        case .branchNotFullyMerged:
            var recoveries: [Recovery] = []
            if case .deleteBranch(let name) = context { recoveries.append(.forceDeleteBranch(name)) }
            self.init(title: String(localized: "This branch has unmerged commits"),
                      message: String(localized: "Deleting it now would hide commits that aren't on any other branch."),
                      details: details, recoveries: recoveries)
        case .branchAlreadyExists:
            self.init(title: String(localized: "A branch with that name already exists"),
                      message: String(localized: "Pick a different name, or switch to the existing branch."),
                      details: details)
        case .nothingToCommit:
            self.init(title: String(localized: "Nothing to commit"),
                      message: String(localized: "Stage at least one change first."),
                      details: details)
        case .identityUnknown:
            self.init(title: String(localized: "Git doesn't know who you are"),
                      message: String(localized: "Add your name and email in GitDesk ▸ Settings ▸ Identity, then try again."),
                      details: details)
        case .repositoryLocked:
            self.init(title: String(localized: "Another Git process is running"),
                      message: String(localized: "Wait for it to finish and try again. If nothing is running, delete .git/index.lock."),
                      details: details)
        case .worktreeHasChanges:
            var recoveries: [Recovery] = []
            if case .removeWorktree(let worktree) = context { recoveries.append(.forceRemoveWorktree(worktree)) }
            self.init(title: String(localized: "The worktree has uncommitted changes"),
                      message: String(localized: "Removing it now would delete those changes. Commit or stash them in that worktree first."),
                      details: details, recoveries: recoveries)
        case .unknown:
            self.init(title: Self.genericTitle(for: context), message: details)
        }
    }

    private static func genericTitle(for context: OperationContext) -> String {
        switch context {
        case .fetch: String(localized: "Fetch failed")
        case .pull: String(localized: "Pull failed")
        case .push: String(localized: "Push failed")
        case .commit: String(localized: "Commit failed")
        case .stage: String(localized: "Couldn't update the staging area")
        case .discard: String(localized: "Couldn't discard changes")
        case .createBranch: String(localized: "Couldn't create the branch")
        case .switchBranch: String(localized: "Couldn't switch branches")
        case .deleteBranch: String(localized: "Couldn't delete the branch")
        case .merge: String(localized: "Merge failed")
        case .rebase: String(localized: "Rebase failed")
        case .cherryPick: String(localized: "Cherry-pick failed")
        case .revert: String(localized: "Revert failed")
        case .continueOperation: String(localized: "Couldn't continue")
        case .abortOperation: String(localized: "Couldn't abort")
        case .resolveConflict: String(localized: "Couldn't resolve the conflict")
        case .stash: String(localized: "Stash failed")
        case .tag: String(localized: "Couldn't update the tag")
        case .undo: String(localized: "Couldn't undo")
        case .submodules: String(localized: "Couldn't update submodules")
        case .worktree: String(localized: "Couldn't create the worktree")
        case .removeWorktree: String(localized: "Couldn't remove the worktree")
        case .other: String(localized: "Something went wrong")
        }
    }
}
