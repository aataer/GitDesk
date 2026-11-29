import Foundation

// MARK: Stashes

extension Repository {
    @concurrent
    public func stashes() async throws -> [Stash] {
        let output = try await git.run(["stash", "list", "-z", "--format=\(StashParser.format)"])
        return StashParser.parse(output.text)
    }

    /// Tracked changes (against the commit the stash was made on) plus untracked files it saved.
    @concurrent
    public func stashFiles(_ stash: Stash) async throws -> [FileChange] {
        async let tracked = git.run(["diff-tree", "-r", "-z", "--name-status", "--no-commit-id", "-M",
                                     "\(stash.sha)^1", stash.sha])
        let untrackedCommit = try? await git.run(["rev-parse", "--verify", "--quiet", "\(stash.sha)^3"])
        var files = try await NameStatusParser.parse(tracked.text)
        if untrackedCommit != nil {
            let untracked = try await git.run(["ls-tree", "-r", "-z", "--name-only", "\(stash.sha)^3"])
            files += untracked.text.split(separator: "\0").map {
                FileChange(path: String($0), kind: .untracked, area: .untracked)
            }
        }
        return files
    }

    @concurrent
    public func diff(forStash stash: Stash, file: FileChange) async throws -> FileDiff {
        let output: GitOutput
        if file.area == .untracked {
            // Untracked files live in the stash's third parent; show them as new files.
            output = try await git.run(["diff", "--no-color", "--no-ext-diff", "--no-textconv", Self.emptyTree,
                                        "\(stash.sha)^3", "--", file.path])
        } else {
            var paths = [file.path]
            if let original = file.originalPath { paths.insert(original, at: 0) }
            output = try await git.run(["diff", "--no-color", "--no-ext-diff", "--no-textconv", "-M", "\(stash.sha)^1",
                                        stash.sha, "--"] + paths)
        }
        return DiffParser.parse(output.standardOutput, path: file.path)
    }

    /// Git's well-known empty tree object.
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    @concurrent
    public func applyStash(_ stash: Stash, pop: Bool) async throws {
        // `--index` would also restore what was staged, but fails more often; keep git's default.
        _ = try await git.run(["stash", pop ? "pop" : "apply", stash.reference], isQuery: false,
                              environment: Self.stashEnvironment)
    }

    @concurrent
    public func dropStash(_ stash: Stash) async throws {
        _ = try await git.run(["stash", "drop", stash.reference], isQuery: false)
    }

    /// Puts a dropped stash back (its commit still exists until garbage collection).
    @concurrent
    public func restoreStash(sha: String, message: String) async throws {
        _ = try await git.run(["stash", "store", "--message", message, sha], isQuery: false)
    }
}

// MARK: Tags

extension Repository {
    @concurrent
    public func tags() async throws -> [Tag] {
        let output = try await git.run(["for-each-ref", "--sort=-creatordate", "--format=\(TagParser.format)",
                                        "refs/tags"])
        return TagParser.parse(output.text)
    }

    @concurrent
    public func isValidTagName(_ name: String) async -> Bool {
        (try? await git.run(["check-ref-format", "refs/tags/\(name)"])) != nil
    }

    /// Lightweight tag without a message, annotated tag with one.
    @concurrent
    public func createTag(named name: String, at commit: String, message: String?) async throws {
        guard await isValidTagName(name) else { throw RepositoryError.invalidBranchName(name) }
        var arguments = ["tag"]
        if let message, !message.isEmpty { arguments += ["--annotate", "--message", message] }
        _ = try await git.run(arguments + ["--", name, commit], isQuery: false)
    }

    @concurrent
    public func deleteTag(named name: String) async throws {
        _ = try await git.run(["tag", "--delete", "--", name], isQuery: false)
    }

    @concurrent
    public func pushTag(named name: String, to remote: String) async throws {
        _ = try await git.run(["push", remote, "refs/tags/\(name)"], isQuery: false)
    }
}

// MARK: Undo support

extension Repository {
    /// The commit `revision` points to, or nil if it doesn't exist (e.g. HEAD before the first commit).
    @concurrent
    public func resolve(_ revision: String) async -> String? {
        guard let output = try? await git.run(["rev-parse", "--verify", "--quiet", "\(revision)^{commit}"]) else {
            return nil
        }
        let sha = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return sha.isEmpty ? nil : sha
    }

    public enum ResetMode: Sendable {
        /// Move the branch only; the undone commit's changes stay staged.
        case soft
        /// Move the branch and update files, but refuse if that would lose local changes.
        case keep
    }

    @concurrent
    public func reset(to commit: String, mode: ResetMode) async throws {
        let flag = switch mode {
        case .soft: "--soft"
        case .keep: "--keep"
        }
        _ = try await git.run(["reset", flag, commit], isQuery: false)
    }

    /// Re-creates a deleted branch at the commit it pointed to.
    @concurrent
    public func restoreBranch(named name: String, at commit: String) async throws {
        _ = try await git.run(["branch", "--", name, commit], isQuery: false)
    }

    @concurrent
    public func switchTo(branchNamed name: String) async throws {
        _ = try await git.run(["switch", "--", name], isQuery: false)
    }
}
