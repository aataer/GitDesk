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
    case firstStepCombines
    case nothingLeft
    /// A merge commit can be kept or get a new message; nothing else.
    case mergeCanOnlyBeKeptOrReworded
    /// With merges, a commit can only be squashed into its parent, and only when nothing else
    /// branches off that parent.
    case cannotCombineAcrossBranches

    public var errorDescription: String? {
        switch self {
        case .mergeCanOnlyBeKeptOrReworded:
            String(localized: "Merge commits can only be kept or get a new message.")
        case .cannotCombineAcrossBranches:
            String(localized: "With merges in the history, a commit can only be squashed or fixed up into its parent, and only if no other branch starts there.")
        case .firstStepCombines:
            String(localized: "The first commit can't be squashed or fixed up: there's nothing above it to combine with.")
        case .nothingLeft:
            String(localized: "Every commit is dropped. Drop fewer commits, or delete the branch instead.")
        }
    }
}

/// Which plans can be carried out. With merge commits in the range, git keeps the shape of the
/// history (`--rebase-merges`): commits can't be reordered, merges can only be kept or reworded, and a
/// commit can only be combined with its parent when nothing else branches off that parent.
public enum RebasePlanRules {
    public static func hasMerges(_ steps: [RebaseStep]) -> Bool { steps.contains { $0.commit.isMerge } }

    public static func allowedActions(for step: RebaseStep, in steps: [RebaseStep]) -> [RebaseAction] {
        if step.commit.isMerge { return [.pick, .reword] }
        if hasMerges(steps), !canCombine(step, in: steps) { return [.pick, .reword, .drop] }
        return RebaseAction.allCases
    }

    public static func validate(_ steps: [RebaseStep]) throws(InteractiveRebaseError) {
        let kept = steps.filter { $0.action != .drop }
        if kept.isEmpty { throw .nothingLeft }
        guard hasMerges(steps) else {
            if kept.first?.action.combinesWithPrevious == true { throw .firstStepCombines }
            return
        }
        for step in steps {
            if step.commit.isMerge, step.action != .pick, step.action != .reword { throw .mergeCanOnlyBeKeptOrReworded }
            if step.action.combinesWithPrevious, !canCombine(step, in: steps) { throw .cannotCombineAcrossBranches }
        }
    }

    /// The commit `step` would be combined into when the history has merges (its first parent).
    public static func combineTarget(of step: RebaseStep, in steps: [RebaseStep]) -> RebaseStep? {
        guard let parent = step.commit.parents.first else { return nil }
        return steps.first { $0.commit.sha == parent }
    }

    static func canCombine(_ step: RebaseStep, in steps: [RebaseStep]) -> Bool {
        guard !step.commit.isMerge, let target = combineTarget(of: step, in: steps),
              !target.commit.isMerge, target.action != .drop else { return false }
        let children = steps.count { $0.commit.parents.contains(target.commit.sha) }
        return children == 1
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
        try RebasePlanRules.validate(steps)
        let preservesMerges = RebasePlanRules.hasMerges(steps)

        // Kept inside .git so a rebase that stops on a conflict can still find the messages later.
        let fileManager = FileManager.default
        for old in (try? fileManager.contentsOfDirectory(at: gitDirectoryURL, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix("gitdesk-rebase-") {
            try? fileManager.removeItem(at: old)
        }
        let work = gitDirectoryURL.appending(path: "gitdesk-rebase-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)

        if preservesMerges {
            try await rebasePreservingMerges(steps, base: first.commit.parents.first, work: work)
            try? fileManager.removeItem(at: work)
            return
        }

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
                todo.append(Self.amendMessageCommand(messageFile))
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

    /// With merges, git writes the todo itself (labels, resets and merges that recreate the shape of
    /// the history) and a small script maps each commit's action onto it. Commits stay in git's order.
    /// The script refuses (and the rebase stops before changing anything) if a squash/fixup would not
    /// directly follow its parent, so a combine can never land on the wrong commit.
    func rebasePreservingMergesForTesting(_ steps: [RebaseStep], work: URL) async throws {
        try await rebasePreservingMerges(steps, base: steps.first?.commit.parents.first, work: work)
    }

    private func rebasePreservingMerges(_ steps: [RebaseStep], base: String?, work: URL) async throws {
        // One tab-separated line per commit: sha, action, exec line (reword) or required parent (combine).
        var map: [String] = []
        for step in steps {
            let sha = step.commit.sha
            var extra = ""
            switch step.action {
            case .reword:
                let messageFile = work.appending(path: "message-\(sha)")
                try Data(step.message.utf8).write(to: messageFile)
                extra = Self.amendMessageCommand(messageFile)
                if step.commit.isMerge {
                    // If every commit the merge brought in was dropped, git skips the merge; then
                    // there is nothing to reword (and the previous commit must not be amended).
                    extra = "exec if git rev-parse --quiet --verify HEAD^2 >/dev/null; then "
                        + extra.dropFirst("exec ".count) + "; fi"
                }
            case .squash, .fixup:
                extra = step.commit.parents.first ?? ""
            case .pick, .drop:
                break
            }
            map.append([sha, step.action.rawValue, extra].joined(separator: "\t"))
        }
        let mapFile = work.appending(path: "actions")
        try Data((map.joined(separator: "\n") + "\n").utf8).write(to: mapFile)
        let refusedMarker = work.appending(path: "refused")
        let scriptFile = work.appending(path: "rewrite.awk")
        try Data(Self.rebaseMergesScript.utf8).write(to: scriptFile)

        let editorFile = work.appending(path: "editor.sh")
        let editor = """
        #!/bin/sh
        awk -F '\t' -f \(Self.shellQuoted(scriptFile.path(percentEncoded: false))) \
            \(Self.shellQuoted(mapFile.path(percentEncoded: false))) "$1" > "$1.gitdesk" || {
            touch \(Self.shellQuoted(refusedMarker.path(percentEncoded: false))); rm -f "$1.gitdesk"; exit 1; }
        mv "$1.gitdesk" "$1"

        """
        try Data(editor.utf8).write(to: editorFile)

        var arguments = ["rebase", "--interactive", "--rebase-merges", "--no-autosquash"]
        if let base { arguments.append(base) } else { arguments.append("--root") }
        do {
            _ = try await git.run(arguments, isQuery: false,
                                  environment: ["GIT_SEQUENCE_EDITOR": "sh " + Self.shellQuoted(editorFile.path(percentEncoded: false))])
        } catch let error as GitError {
            if FileManager.default.fileExists(atPath: refusedMarker.path(percentEncoded: false)) {
                throw InteractiveRebaseError.cannotCombineAcrossBranches
            }
            throw error
        }
    }

    /// Applies the actions file (first input) to git's todo (second input). Todo lines use
    /// abbreviated SHAs, matched as prefixes of the full ones. Exits 1 to refuse the plan.
    static let rebaseMergesScript = #"""
    FNR == NR { action[$1] = $2; extra[$1] = $3; next }
    function full(abbrev,   sha) {
        for (sha in action) if (index(sha, abbrev) == 1) return sha
        return ""
    }
    {
        n = split($0, word, " ")
        command = word[1]
        if (n == 0 || substr(command, 1, 1) == "#") { print; next }
        rest = substr($0, length(command) + 2)
        if (command == "pick" || command == "p") {
            sha = full(word[2])
            todo = sha == "" ? "pick" : action[sha]
            if (todo == "squash" || todo == "fixup") {
                if (last != extra[sha]) exit 1
            }
            if (todo == "reword") {
                print "pick " rest
                print extra[sha]
            } else {
                print todo " " rest
            }
            last = (todo == "drop") ? "" : sha
            next
        }
        if ((command == "merge" || command == "m") && word[2] == "-C") {
            print
            sha = full(word[3])
            if (sha != "" && action[sha] == "reword") print extra[sha]
            last = ""
            next
        }
        last = ""
        print
    }
    """#

    static func amendMessageCommand(_ messageFile: URL) -> String {
        "exec git commit --amend --only --no-verify --allow-empty --cleanup=strip -F "
            + shellQuoted(messageFile.path(percentEncoded: false))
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
