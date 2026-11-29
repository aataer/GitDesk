import Foundation

// MARK: Submodules

extension Repository {
    public var hasSubmodules: Bool {
        FileManager.default.fileExists(atPath: rootURL.appending(path: ".gitmodules").path(percentEncoded: false))
    }

    @concurrent
    public func submodules() async throws -> [Submodule] {
        guard hasSubmodules else { return [] }
        async let status = git.run(["submodule", "status"])
        async let modules = git.run(["config", "--file", ".gitmodules", "--list", "-z"], allowedExitCodes: [0, 1])
        return try await SubmoduleParser.parse(status: status.text, gitmodules: modules.text)
    }

    /// Clones missing submodules and checks every one out at the recorded commit (recursively).
    /// Submodule URLs come from the repository, so git's protocol rules apply: `ext::` is never
    /// allowed and local `file://` clones are refused unless the user allowed them.
    @concurrent
    public func updateSubmodules(paths: [String] = []) async throws {
        _ = try await git.run(["submodule", "update", "--init", "--recursive", "--"] + paths, isQuery: false)
    }

    /// Re-reads submodule URLs from .gitmodules (after they changed upstream).
    @concurrent
    public func syncSubmodules() async throws {
        _ = try await git.run(["submodule", "sync", "--recursive"], isQuery: false)
    }
}

// MARK: Worktrees

extension Repository {
    @concurrent
    public func worktrees() async throws -> [Worktree] {
        let output = try await git.run(["worktree", "list", "--porcelain", "-z"])
        return WorktreeParser.parse(output.text)
    }

    /// Checks `branch` out in a new folder. With `newBranch`, creates it from `startPoint` first.
    @concurrent
    public func addWorktree(at url: URL, branch: String, newBranch: Bool, startPoint: String? = nil) async throws {
        guard await isValidBranchName(branch) else { throw RepositoryError.invalidBranchName(branch) }
        let path = url.path(percentEncoded: false)
        var arguments = ["worktree", "add"]
        if newBranch {
            arguments += ["-b", branch, "--", path]
            if let startPoint { arguments.append(startPoint) }
        } else {
            arguments += ["--", path, branch]
        }
        _ = try await git.run(arguments, isQuery: false)
    }

    /// Removes a linked worktree's folder. Without `force`, git refuses if it has uncommitted changes.
    @concurrent
    public func removeWorktree(_ worktree: Worktree, force: Bool) async throws {
        var arguments = ["worktree", "remove"]
        if force { arguments.append("--force") }
        _ = try await git.run(arguments + ["--", worktree.path], isQuery: false)
    }

    @concurrent
    public func pruneWorktrees() async throws {
        _ = try await git.run(["worktree", "prune"], isQuery: false)
    }
}
