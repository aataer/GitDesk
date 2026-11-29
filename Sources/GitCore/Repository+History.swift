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
        let remoteRef = try await fetchHead(of: request, from: hosting, remote: remote)

        if await resolve("refs/heads/\(branch)") != nil {
            _ = try await git.run(["switch", "--", branch], isQuery: false)
        } else {
            _ = try await git.run(["switch", "--create", branch, "--track", remoteRef], isQuery: false)
        }
        return branch
    }

    /// Fetches the pull request's head into a remote-tracking ref and returns that ref.
    @concurrent
    func fetchHead(of request: PullRequest, from hosting: HostingRepository, remote: String) async throws -> String {
        let remoteRef = request.isFromFork ? "refs/remotes/\(remote)/pr/\(request.number)"
                                           : "refs/remotes/\(remote)/\(request.headBranch)"
        let source: String
        if request.isFromFork {
            guard let ref = hosting.fetchRef(forRequest: request.number) else { throw HostingError.forkNotFetchable }
            source = ref
        } else {
            source = request.headBranch
        }
        _ = try await git.run(["fetch", "--no-tags", remote, "+\(source):\(remoteRef)"], isQuery: false)
        return remoteRef
    }

    /// Fetches a pull request's head and base branch, and returns the commits to compare: the merge
    /// base and the head (what the pull request would change, like the provider's "Files" tab).
    @concurrent
    public func fetchForReview(_ request: PullRequest, from hosting: HostingRepository,
                               remote: String = "origin") async throws -> (base: String, head: String) {
        // Both names come from the server: validate them as branch names before using them in refs.
        if await !isValidBranchName(request.baseBranch) { throw RepositoryError.invalidBranchName(request.baseBranch) }
        if !request.isFromFork, await !isValidBranchName(request.headBranch) {
            throw RepositoryError.invalidBranchName(request.headBranch)
        }
        let headRef = try await fetchHead(of: request, from: hosting, remote: remote)
        let baseRef = "refs/remotes/\(remote)/\(request.baseBranch)"
        _ = try await git.run(["fetch", "--no-tags", remote, "+\(request.baseBranch):\(baseRef)"], isQuery: false)
        guard let head = await resolve(headRef) else { throw HostingError.notFound }
        let base = try await git.run(["merge-base", baseRef, head]).text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (base, head)
    }

    /// Files changed between two commits.
    @concurrent
    public func changedFiles(from base: String, to head: String) async throws -> [FileChange] {
        let output = try await git.run(["diff", "--no-ext-diff", "--no-textconv", "-z", "--name-status", "-M",
                                        base, head, "--"])
        return NameStatusParser.parse(output.text)
    }

    /// Diff of one file between two commits.
    @concurrent
    public func diff(from base: String, to head: String, file: FileChange) async throws -> FileDiff {
        var paths = [file.path]
        if let original = file.originalPath { paths.insert(original, at: 0) }
        let output = try await git.run(["diff", "--no-color", "--no-ext-diff", "--no-textconv", "-M", base, head, "--"]
                                       + paths)
        return DiffParser.parse(output.standardOutput, path: file.path)
    }
}
