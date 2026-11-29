import Foundation

/// A git repository on disk. Immutable value; every operation runs a git process off the caller's actor.
public struct Repository: Sendable {
    public let rootURL: URL
    public let gitDirectoryURL: URL
    /// Where refs, config and hooks live. Differs from `gitDirectoryURL` in a linked worktree
    /// (`.git/worktrees/<name>` vs. the main `.git`).
    public let commonDirectoryURL: URL
    let git: GitRunner

    public var name: String { rootURL.lastPathComponent }

    init(rootURL: URL, gitDirectoryURL: URL, commonDirectoryURL: URL? = nil, git: GitRunner) {
        self.rootURL = rootURL
        self.gitDirectoryURL = gitDirectoryURL
        self.commonDirectoryURL = commonDirectoryURL ?? gitDirectoryURL
        self.git = git
    }

    // MARK: Opening

    /// Opens the repository that contains `url` (which may be any folder inside the work tree).
    @concurrent
    public static func open(
        at url: URL,
        gitExecutable: URL? = nil,
        observer: (@Sendable (GitCommandRecord) -> Void)? = nil
    ) async throws -> Repository {
        let executable = try gitExecutable ?? GitLocator.locate()
        let runner = GitRunner(executableURL: executable, workingDirectory: url, observer: observer)
        let output: GitOutput
        do {
            output = try await runner.run(["rev-parse", "--path-format=absolute", "--show-toplevel",
                                           "--absolute-git-dir", "--git-common-dir"])
        } catch is GitError {
            throw RepositoryError.notARepository(url)
        }
        let lines = output.text.split(separator: "\n").map(String.init)
        guard lines.count >= 3 else { throw RepositoryError.notARepository(url) }
        let root = URL(filePath: lines[0], directoryHint: .isDirectory).standardizedFileURL
        let gitDir = URL(filePath: lines[1], directoryHint: .isDirectory).standardizedFileURL
        let commonDir = URL(filePath: lines[2], directoryHint: .isDirectory).standardizedFileURL
        return Repository(rootURL: root, gitDirectoryURL: gitDir, commonDirectoryURL: commonDir,
                          git: runner.withWorkingDirectory(root))
    }

    /// `git init` in `url`, then opens it.
    @concurrent
    public static func initialize(
        at url: URL,
        observer: (@Sendable (GitCommandRecord) -> Void)? = nil
    ) async throws -> Repository {
        let executable = try GitLocator.locate()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let runner = GitRunner(executableURL: executable, workingDirectory: url, observer: observer)
        _ = try await runner.run(["init"], isQuery: false)
        return try await open(at: url, gitExecutable: executable, observer: observer)
    }

    /// `git clone <remote> <destination>`, then opens it.
    @concurrent
    public static func clone(
        from remoteURL: String,
        to destination: URL,
        observer: (@Sendable (GitCommandRecord) -> Void)? = nil,
        progress: (@Sendable (GitProgress) -> Void)? = nil
    ) async throws -> Repository {
        let executable = try GitLocator.locate()
        let parent = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let runner = GitRunner(executableURL: executable, workingDirectory: parent, observer: observer)
        _ = try await runner.run(["clone", "--progress", "--", remoteURL, destination.path(percentEncoded: false)],
                                 isQuery: false, progress: progress)
        return try await open(at: destination, gitExecutable: executable, observer: observer)
    }

    // MARK: Reading

    @concurrent
    public func status() async throws -> RepositoryStatus {
        let output = try await git.run(["status", "--porcelain=2", "--branch", "-z", "--untracked-files=all"])
        var status = StatusParser.parse(output.text)
        status.operation = InProgressOperation.detect(in: gitDirectoryURL)
        return status
    }

    @concurrent
    public func branches() async throws -> [Branch] {
        let output = try await git.run(["for-each-ref", "--format=\(BranchParser.format)",
                                        "refs/heads", "refs/remotes"])
        return BranchParser.parse(output.text)
    }

    @concurrent
    public func remotes() async throws -> [String] {
        let output = try await git.run(["remote"])
        return output.text.split(separator: "\n").map(String.init)
    }

    /// Revisions for "every branch": local + remote branches, tags and HEAD, but not stashes.
    public static let allBranchesRevisions = ["--branches", "--remotes", "--tags", "HEAD"]

    /// Commits reachable from `revisions`, children before parents (required by the graph layout).
    @concurrent
    public func log(revisions: [String] = ["HEAD"], skip: Int = 0, limit: Int = 500) async throws -> [Commit] {
        let output = try await git.run([
            "log", "-z", "--date-order", "--decorate=full", "--format=\(LogParser.format)",
            "--max-count=\(limit)", "--skip=\(skip)",
        ] + revisions + ["--"])
        return LogParser.parse(output.text)
    }

    @concurrent
    public func commitDetail(sha: String) async throws -> CommitDetail {
        async let message = git.run(["show", "-s", "--format=%B", sha])
        async let files = git.run(["diff-tree", "--no-commit-id", "-r", "-z", "--name-status", "-M",
                                   "--root", "--diff-merges=first-parent", sha])
        return try await CommitDetail(
            sha: sha,
            message: message.text.trimmingCharacters(in: .whitespacesAndNewlines),
            changedFiles: NameStatusParser.parse(files.text)
        )
    }

    /// Diff of a working-tree change (staged, unstaged or untracked).
    @concurrent
    public func diff(for change: FileChange) async throws -> FileDiff {
        // --no-textconv: textconv drivers are programs from config; also, their output could not be
        // applied back as a patch when staging hunks or lines.
        let base = ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "--patch", "-M"]
        let output: GitOutput
        switch change.area {
        case .staged:
            var paths = [change.path]
            if let original = change.originalPath { paths.insert(original, at: 0) }
            output = try await git.run(base + ["--cached", "--"] + paths)
        case .unstaged, .conflicted:
            output = try await git.run(base + ["--", change.path])
        case .untracked:
            // Exit code 1 means "there are differences", which is always true here.
            output = try await git.run(["diff", "--no-color", "--no-ext-diff", "--no-textconv", "--no-index", "--",
                                        "/dev/null", change.path], allowedExitCodes: [0, 1])
        }
        return DiffParser.parse(output.standardOutput, path: change.path)
    }

    /// Diff of one file in a commit, against its first parent.
    @concurrent
    public func diff(forCommit sha: String, file: FileChange) async throws -> FileDiff {
        var paths = [file.path]
        if let original = file.originalPath { paths.insert(original, at: 0) }
        let output = try await git.run(["show", "--no-color", "--no-ext-diff", "--no-textconv", "--format=", "-M",
                                        "--diff-merges=first-parent", sha, "--"] + paths)
        return DiffParser.parse(output.standardOutput, path: file.path)
    }

    @concurrent
    public func lastCommitMessage() async throws -> String {
        let output = try await git.run(["log", "-1", "--format=%B"])
        return output.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @concurrent
    public func isValidBranchName(_ name: String) async -> Bool {
        (try? await git.run(["check-ref-format", "--branch", name])) != nil
    }

    // MARK: Index

    @concurrent
    public func stage(paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        _ = try await git.run(["add", "--all", "--"] + paths, isQuery: false)
    }

    @concurrent
    public func stageAll() async throws {
        _ = try await git.run(["add", "--all"], isQuery: false)
    }

    @concurrent
    public func unstage(paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        // `reset` (unlike `restore --staged`) also works before the first commit.
        _ = try await git.run(["reset", "--quiet", "--"] + paths, isQuery: false)
    }

    @concurrent
    public func unstageAll() async throws {
        _ = try await git.run(["reset", "--quiet"], isQuery: false)
    }

    public enum PatchTarget: Sendable {
        /// Add the hunk to the index.
        case stage
        /// Remove the hunk from the index (patch comes from `diff --cached`).
        case unstage
        /// Revert the hunk in the working tree (patch comes from `diff`). Destructive.
        case discard
    }

    @concurrent
    public func apply(patch: String, target: PatchTarget) async throws {
        var arguments = ["apply", "--whitespace=nowarn"]
        switch target {
        case .stage: arguments += ["--cached"]
        case .unstage: arguments += ["--cached", "--reverse"]
        case .discard: arguments += ["--reverse"]
        }
        arguments.append("-")
        _ = try await git.run(arguments, input: Data(patch.utf8), isQuery: false)
    }

    /// Reverts unstaged changes in tracked files.
    @concurrent
    public func discardChanges(paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        _ = try await git.run(["restore", "--worktree", "--"] + paths, isQuery: false)
    }

    /// Moves untracked files to the Trash, so "discard" stays recoverable.
    @concurrent
    public func trashUntracked(paths: [String]) async throws {
        for path in paths {
            try Task.checkCancellation()
            // Trashing a symlink moves the link itself, never its target.
            try FileManager.default.trashItem(at: try workingFileURL(path, allowSymlink: true), resultingItemURL: nil)
        }
    }

    /// A file inside the working tree, refusing paths that leave the repository and (unless allowed)
    /// symlinks: a crafted conflict must not make GitDesk read or overwrite e.g. ~/.ssh/authorized_keys.
    func workingFileURL(_ path: String, allowSymlink: Bool = false) throws -> URL {
        let root = rootURL.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let rootPrefix = root.hasSuffix("/") ? root : root + "/"
        let url = rootURL.appending(path: path).standardizedFileURL
        // Resolve symlinks in the parent folders only; the file itself is checked below.
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path(percentEncoded: false)
        let parentPrefix = parent.hasSuffix("/") ? parent : parent + "/"
        guard parentPrefix.hasPrefix(rootPrefix), !path.isEmpty else {
            throw RepositoryError.outsideRepository(path)
        }
        if !allowSymlink,
           (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
            throw RepositoryError.symbolicLink(path)
        }
        return url
    }

    // MARK: Commits

    @concurrent
    public func commit(message: String, amend: Bool) async throws {
        var arguments = ["commit", "--file=-", "--cleanup=strip"]
        if amend { arguments.append("--amend") }
        _ = try await git.run(arguments, input: Data(message.utf8), isQuery: false)
    }

    // MARK: Branches

    @concurrent
    public func switchTo(branch: Branch) async throws {
        switch branch.kind {
        case .local:
            _ = try await git.run(["switch", "--", branch.name], isQuery: false)
        case .remote:
            // Creates a local tracking branch (`origin/feature` → `feature`).
            _ = try await git.run(["switch", "--track", branch.name], isQuery: false)
        }
    }

    @concurrent
    public func createBranch(named name: String, from startPoint: String?, switchToIt: Bool) async throws {
        guard await isValidBranchName(name) else { throw RepositoryError.invalidBranchName(name) }
        var arguments = switchToIt ? ["switch", "--create", name] : ["branch", name]
        if let startPoint { arguments.append(startPoint) }
        _ = try await git.run(arguments, isQuery: false)
    }

    @concurrent
    public func deleteBranch(named name: String, force: Bool) async throws {
        _ = try await git.run(["branch", force ? "-D" : "-d", "--", name], isQuery: false)
    }

    @concurrent
    public func stash(message: String, includeUntracked: Bool = true) async throws {
        var arguments = ["stash", "push", "--message", message]
        if includeUntracked { arguments.append("--include-untracked") }
        _ = try await git.run(arguments, isQuery: false, environment: Self.stashEnvironment)
    }

    // MARK: Merge, rebase, cherry-pick, revert

    /// Merges `branch` into the current branch. Conflicts leave the merge in progress (and throw).
    @concurrent
    public func merge(_ branch: String) async throws {
        _ = try await git.run(["merge", "--no-edit", branch], isQuery: false)
    }

    /// Replays the current branch's commits on top of `upstream`.
    @concurrent
    public func rebase(onto upstream: String) async throws {
        _ = try await git.run(["rebase", upstream], isQuery: false)
    }

    @concurrent
    public func cherryPick(_ commit: Commit) async throws {
        var arguments = ["cherry-pick"]
        if commit.isMerge { arguments += ["-m", "1"] } // relative to the first parent
        _ = try await git.run(arguments + [commit.sha], isQuery: false)
    }

    @concurrent
    public func revert(_ commit: Commit) async throws {
        var arguments = ["revert", "--no-edit"]
        if commit.isMerge { arguments += ["-m", "1"] }
        _ = try await git.run(arguments + [commit.sha], isQuery: false)
    }

    /// Finishes a stopped operation once its conflicts are resolved and staged.
    @concurrent
    public func continueOperation(_ kind: InProgressOperation.Kind) async throws {
        let arguments = switch kind {
        case .merge: ["commit", "--no-edit"]
        case .rebase: ["rebase", "--continue"]
        case .cherryPick: ["cherry-pick", "--continue"]
        case .revert: ["revert", "--continue"]
        }
        _ = try await git.run(arguments, isQuery: false)
    }

    /// Goes back to how things were before the operation started.
    @concurrent
    public func abortOperation(_ kind: InProgressOperation.Kind) async throws {
        let command = switch kind {
        case .merge: "merge"
        case .rebase: "rebase"
        case .cherryPick: "cherry-pick"
        case .revert: "revert"
        }
        _ = try await git.run([command, "--abort"], isQuery: false)
    }

    /// Rebase only: drops the commit that stopped and moves on.
    @concurrent
    public func skipRebaseCommit() async throws {
        _ = try await git.run(["rebase", "--skip"], isQuery: false)
    }

    // MARK: Conflicts

    @concurrent
    public func readWorkingFile(_ path: String) async throws -> Data {
        try Data(contentsOf: try workingFileURL(path))
    }

    /// Writes the resolved content and stages it (marks the conflict resolved).
    @concurrent
    public func resolveConflict(path: String, content: Data) async throws {
        try content.write(to: try workingFileURL(path), options: .atomic)
        _ = try await git.run(["add", "--", path], isQuery: false)
    }

    /// Takes one side for the whole file, then stages it. If that side deleted the file, deletes it.
    @concurrent
    public func resolveConflict(path: String, takingOurs: Bool) async throws {
        let side = takingOurs ? "--ours" : "--theirs"
        do {
            _ = try await git.run(["checkout", side, "--", path], isQuery: false)
            _ = try await git.run(["add", "--", path], isQuery: false)
        } catch let error as GitError where error.message.contains("does not have") {
            // That side has no version of the file (it was deleted there).
            _ = try await git.run(["rm", "--quiet", "--", path], isQuery: false)
        }
    }

    /// Stages files the user resolved in an editor.
    @concurrent
    public func markResolved(paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        _ = try await git.run(["add", "--"] + paths, isQuery: false)
    }

    /// `git stash -u` uses pathspec magic internally to clean untracked files; with literal pathspecs
    /// on, it saves them but leaves them in place (and `stash pop` then fails with "already exists").
    static let stashEnvironment = ["GIT_LITERAL_PATHSPECS": "0"]

    // MARK: Remotes

    @concurrent
    public func fetch(progress: (@Sendable (GitProgress) -> Void)? = nil) async throws {
        _ = try await git.run(["fetch", "--all", "--prune", "--progress"], isQuery: false, progress: progress)
    }

    public enum PullStrategy: Sendable { case fastForwardOnly, rebase, merge }

    @concurrent
    public func pull(strategy: PullStrategy, progress: (@Sendable (GitProgress) -> Void)? = nil) async throws {
        let flag = switch strategy {
        case .fastForwardOnly: "--ff-only"
        case .rebase: "--rebase"
        case .merge: "--no-rebase"
        }
        _ = try await git.run(["pull", flag, "--progress"], isQuery: false, progress: progress)
    }

    /// Pushes the current branch. Without an upstream, publishes it to `remote` and sets tracking.
    @concurrent
    public func push(setUpstreamTo remote: String? = nil,
                     progress: (@Sendable (GitProgress) -> Void)? = nil) async throws {
        var arguments = ["push", "--progress"]
        if let remote { arguments += ["--set-upstream", remote, "HEAD"] }
        _ = try await git.run(arguments, isQuery: false, progress: progress)
    }
}
