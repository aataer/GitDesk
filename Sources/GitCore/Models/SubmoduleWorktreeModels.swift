import Foundation

public struct Submodule: Sendable, Hashable, Identifiable {
    public enum State: Sendable, Hashable {
        /// Checked out at the commit the parent repository records.
        case upToDate
        /// Not cloned yet (`git submodule update --init` fetches it).
        case uninitialized
        /// Checked out at a different commit than the parent records.
        case outOfSync
        /// Merge conflict on the recorded commit.
        case conflicted
    }

    public var id: String { path }
    public let name: String
    public let path: String
    public let url: String?
    /// The commit currently checked out (or recorded, when uninitialized).
    public let sha: String
    public let state: State
}

public struct Worktree: Sendable, Hashable, Identifiable {
    public var id: String { path }
    public let path: String
    public let headSHA: String?
    /// Short branch name; nil when detached or bare.
    public let branch: String?
    public let isMain: Bool
    public let isBare: Bool
    public let isDetached: Bool
    public let lockReason: String?
    public let isLocked: Bool
    public let isPrunable: Bool

    public var url: URL { URL(filePath: path, directoryHint: .isDirectory) }
    public var name: String { url.lastPathComponent }
}

public enum SubmoduleParser {
    /// Parses `git submodule status` plus `.gitmodules` (`git config -f .gitmodules --list -z`).
    public static func parse(status: String, gitmodules: String) -> [Submodule] {
        var names: [String: String] = [:] // path → name
        var urls: [String: String] = [:]  // name → url
        for entry in gitmodules.split(separator: "\0") {
            let parts = entry.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]), value = String(parts[1])
            guard key.hasPrefix("submodule.") else { continue }
            if key.hasSuffix(".path") {
                names[value] = String(key.dropFirst("submodule.".count).dropLast(".path".count))
            } else if key.hasSuffix(".url") {
                urls[String(key.dropFirst("submodule.".count).dropLast(".url".count))] = value
            }
        }

        return status.split(separator: "\n").compactMap { line in
            guard let marker = line.first, line.count > 42 else { return nil }
            let state: Submodule.State = switch marker {
            case "-": .uninitialized
            case "+": .outOfSync
            case "U": .conflicted
            default: .upToDate
            }
            let rest = line.dropFirst()
            let sha = String(rest.prefix(40))
            var path = rest.dropFirst(41)
            // Trailing " (describe-output)" for checked-out submodules.
            if path.hasSuffix(")"), let open = path.range(of: " (", options: .backwards) {
                path = path[..<open.lowerBound]
            }
            let pathString = String(path)
            let name = names[pathString] ?? pathString
            return Submodule(name: name, path: pathString, url: urls[name], sha: sha, state: state)
        }
    }
}

public enum WorktreeParser {
    /// Parses `git worktree list --porcelain -z`: NUL-separated fields, an empty field ends a record.
    public static func parse(_ output: String) -> [Worktree] {
        var worktrees: [Worktree] = []
        var fields: [String: String] = [:]
        var flags = Set<String>()

        func flush() {
            guard let path = fields["worktree"] else { return }
            let branch = fields["branch"].map { $0.hasPrefix("refs/heads/") ? String($0.dropFirst(11)) : $0 }
            worktrees.append(Worktree(
                path: path, headSHA: fields["HEAD"], branch: branch, isMain: worktrees.isEmpty,
                isBare: flags.contains("bare"), isDetached: flags.contains("detached"),
                lockReason: fields["locked"].flatMap { $0.isEmpty ? nil : $0 },
                isLocked: flags.contains("locked") || fields["locked"] != nil,
                isPrunable: flags.contains("prunable") || fields["prunable"] != nil))
            fields = [:]
            flags = []
        }

        for token in output.split(separator: "\0", omittingEmptySubsequences: false) {
            if token.isEmpty {
                flush()
                continue
            }
            if let space = token.firstIndex(of: " ") {
                fields[String(token[..<space])] = String(token[token.index(after: space)...])
            } else {
                flags.insert(String(token))
            }
        }
        flush()
        return worktrees
    }
}
