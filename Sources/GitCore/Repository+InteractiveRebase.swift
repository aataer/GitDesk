import Foundation

/// What to do with one commit in an interactive rebase.
public enum RebaseAction: String, Sendable, CaseIterable, Hashable {
    case pick, reword, squash, fixup, drop

    /// Folds into the commit above it in the plan.
    public var combinesWithPrevious: Bool { self == .squash || self == .fixup }
}

public struct RebaseStep: Sendable, Hashable, Identifiable {
    public var id: String { commit.sha }
    public let commit: Commit
    public var action: RebaseAction
    /// For `.reword`: the new message.
    public var message: String

    public init(commit: Commit, action: RebaseAction = .pick, message: String? = nil) {
        self.commit = commit
        self.action = action
        self.message = message ?? commit.subject
    }
}

public enum InteractiveRebaseError: Error, Sendable, LocalizedError, Equatable {
    case containsMerges
    case firstStepCombines
    case nothingLeft

    public var errorDescription: String? {
        switch self {
        case .containsMerges:
            String(localized: "These commits include a merge. Editing history across merges isn't supported yet.")
        case .firstStepCombines:
            String(localized: "The first commit can't be squashed or fixed up: there's nothing above it to combine with.")
        case .nothingLeft:
            String(localized: "Every commit is dropped. Drop fewer commits, or delete the branch instead.")
        }
    }
}

extension Repository {
    /// The commits an interactive rebase starting at `commit` would replay: it and everything after it
    /// up to HEAD, oldest first.
    @concurrent
    public func commitsForRebase(from commit: Commit, limit: Int = 300) async throws -> [Commit] {
        let range = commit.parents.isEmpty ? ["HEAD"] : ["\(commit.parents[0])..HEAD"]
        let output = try await git.run([
            "log", "-z", "--reverse", "--topo-order", "--format=\(LogParser.format)", "--max-count=\(limit)",
        ] + range + ["--"])
        return LogParser.parse(output.text)
    }

    /// Commits on HEAD that are not on its upstream yet (rewriting them doesn't need a force-push).
    @concurrent
    public func unpushedCommitSHAs() async -> Set<String>? {
        guard let output = try? await git.run(["rev-list", "@{upstream}..HEAD"]) else { return nil }
        return Set(output.text.split(separator: "\n").map(String.init))
    }

    /// Rewrites the commits in `steps` (oldest first) as planned. Conflicts stop the rebase like a
    /// normal one (continue / abort / skip still work).
    @concurrent
    public func interactiveRebase(_ steps: [RebaseStep]) async throws {
        guard let first = steps.first else { return }
        if steps.contains(where: { $0.commit.isMerge }) { throw InteractiveRebaseError.containsMerges }
        let kept = steps.filter { $0.action != .drop }
        if kept.isEmpty { throw InteractiveRebaseError.nothingLeft }
        if kept.first?.action.combinesWithPrevious == true { throw InteractiveRebaseError.firstStepCombines }

        // Kept inside .git so a rebase that stops on a conflict can still find the messages later.
        let fileManager = FileManager.default
        for old in (try? fileManager.contentsOfDirectory(at: gitDirectoryURL, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix("gitdesk-rebase-") {
            try? fileManager.removeItem(at: old)
        }
        let work = gitDirectoryURL.appending(path: "gitdesk-rebase-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)

        var todo: [String] = []
        for step in steps {
            let sha = step.commit.sha
            switch step.action {
            case .pick, .squash, .fixup, .drop:
                todo.append("\(step.action.rawValue) \(sha) \(step.commit.subject)")
            case .reword:
                // "pick" + amend the message ourselves: git's own reword would need an editor.
                let messageFile = work.appending(path: "message-\(sha)")
                try Data(step.message.utf8).write(to: messageFile)
                todo.append("pick \(sha) \(step.commit.subject)")
                todo.append("exec git commit --amend --only --no-verify --allow-empty --cleanup=strip -F "
                            + Self.shellQuoted(messageFile.path(percentEncoded: false)))
            }
        }
        let todoFile = work.appending(path: "todo")
        try Data((todo.joined(separator: "\n") + "\n").utf8).write(to: todoFile)

        // git runs `$GIT_SEQUENCE_EDITOR <its todo file>`: replace it with ours.
        let sequenceEditor = "cp " + Self.shellQuoted(todoFile.path(percentEncoded: false))
        var arguments = ["rebase", "--interactive", "--no-autosquash"]
        if let base = first.commit.parents.first { arguments.append(base) } else { arguments.append("--root") }
        _ = try await git.run(arguments, isQuery: false,
                              environment: ["GIT_SEQUENCE_EDITOR": sequenceEditor])
        try? fileManager.removeItem(at: work)
    }

    static func shellQuoted(_ value: String) -> String {
        "'" + value.replacing("'", with: "'\\''") + "'"
    }
}

extension Repository {
    /// Whether `sha` is on the history of `revision` (e.g. on the current branch).
    @concurrent
    public func isAncestor(_ sha: String, of revision: String = "HEAD") async -> Bool {
        (try? await git.run(["merge-base", "--is-ancestor", sha, revision])) != nil
    }
}
