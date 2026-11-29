import Foundation

/// Well-known git failures, recognized from git's (English) stderr so the app can explain them
/// in plain language and offer a fix.
public enum GitFailure: Sendable, Equatable {
    case pushRejectedRemoteHasNewCommits
    case pullBranchesDiverged
    case localChangesWouldBeOverwritten
    case mergeConflict
    case noUpstream
    case authenticationFailed
    case sshPermissionDenied
    case hostUnreachable
    case branchNotFullyMerged
    case branchAlreadyExists
    case nothingToCommit
    case identityUnknown
    case repositoryLocked
    case worktreeHasChanges
    case unknown

    public init(_ error: GitError) {
        self = Self.classify(error.standardError + "\n" + error.standardOutput)
    }

    static func classify(_ text: String) -> GitFailure {
        let message = text.lowercased()
        func has(_ needle: String) -> Bool { message.contains(needle) }

        if has("[rejected]") && (has("fetch first") || has("non-fast-forward")) {
            return .pushRejectedRemoteHasNewCommits
        }
        if has("not possible to fast-forward") || has("diverging branches") || has("have diverged") {
            return .pullBranchesDiverged
        }
        if has("would be overwritten by") { return .localChangesWouldBeOverwritten }
        if has("conflict (") || has("automatic merge failed") || has("could not apply") {
            return .mergeConflict
        }
        if has("has no upstream branch") || has("no tracking information") { return .noUpstream }
        if has("permission denied (publickey") { return .sshPermissionDenied }
        if has("authentication failed") || has("could not read username")
            || has("terminal prompts disabled") || has("invalid username or password") {
            return .authenticationFailed
        }
        if has("could not resolve host") || has("could not connect") || has("network is unreachable")
            || has("operation timed out") {
            return .hostUnreachable
        }
        if has("is not fully merged") { return .branchNotFullyMerged }
        if has("already exists") && has("branch") { return .branchAlreadyExists }
        if has("nothing to commit") || has("no changes added to commit") { return .nothingToCommit }
        if has("please tell me who you are") || has("author identity unknown")
            || has("empty ident name") {
            return .identityUnknown
        }
        if has("index.lock") || has("another git process seems to be running") { return .repositoryLocked }
        if has("contains modified or untracked files") { return .worktreeHasChanges }
        return .unknown
    }
}
