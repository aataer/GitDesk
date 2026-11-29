import Foundation

// MARK: Blame and file history

extension Repository {
    /// Who last changed each line of `path`, at `revision` (nil = the working tree, including
    /// uncommitted lines).
    @concurrent
    public func blame(path: String, at revision: String? = nil) async throws -> BlameResult {
        var arguments = ["blame", "--porcelain", "--no-textconv"]
        if let revision { arguments.append(revision) }
        let output = try await git.run(arguments + ["--", path])
        return BlameParser.parse(String(decoding: output.standardOutput, as: UTF8.self))
    }

    /// Commits that changed `path`, following renames, newest first.
    @concurrent
    public func fileHistory(path: String, limit: Int = 500) async throws -> [Commit] {
        let output = try await git.run([
            "log", "-z", "--follow", "--decorate=full", "--format=\(LogParser.format)",
            "--max-count=\(limit)", "--", path,
        ])
        return LogParser.parse(output.text)
    }

    /// The change one commit made to `path` (works for the commit that renamed it, too).
    @concurrent
    public func diff(forCommit sha: String, path: String) async throws -> FileDiff {
        let output = try await git.run(["show", "--no-color", "--no-ext-diff", "--no-textconv", "--format=", "-M",
                                        "--diff-merges=first-parent", sha, "--", path])
        return DiffParser.parse(output.standardOutput, path: path)
    }
}

// MARK: Remotes and hosting

extension Repository {
    @concurrent
    public func remoteURL(named remote: String = "origin") async -> String? {
        guard let output = try? await git.run(["remote", "get-url", remote]) else { return nil }
        let url = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return url.isEmpty ? nil : url
    }

    /// Fetches a pull/merge request's head (forks included) and switches to a local branch for it.
    /// An existing local branch is only switched to, never overwritten (it may have unpushed work).
    @concurrent
    public func checkOutRequest(_ request: PullRequest, from hosting: HostingRepository, remote: String = "origin")
        async throws -> String {
        // The head branch name comes from the server (anyone can open a PR): validate it as a ref.
        if !request.isFromFork, await !isValidBranchName(request.headBranch) {
            throw RepositoryError.invalidBranchName(request.headBranch)
        }
        let branch = request.isFromFork ? "pr/\(request.number)" : request.headBranch
        let remoteRef = request.isFromFork ? "refs/remotes/\(remote)/pr/\(request.number)"
                                           : "refs/remotes/\(remote)/\(request.headBranch)"
        let source = request.isFromFork ? hosting.fetchRef(forRequest: request.number) : request.headBranch
        _ = try await git.run(["fetch", remote, "+\(source):\(remoteRef)"], isQuery: false)

        if await resolve("refs/heads/\(branch)") != nil {
            _ = try await git.run(["switch", "--", branch], isQuery: false)
        } else {
            _ = try await git.run(["switch", "--create", branch, "--track", remoteRef], isQuery: false)
        }
        return branch
    }
}
