import Foundation

/// Parses `git status --porcelain=2 --branch -z`.
/// Format reference: https://git-scm.com/docs/git-status#_porcelain_format_version_2
public enum StatusParser {
    public static func parse(_ output: String) -> RepositoryStatus {
        var branch = BranchStatus()
        var changes: [FileChange] = []

        var tokens = output.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let token = tokens.next() {
            guard let type = token.first else { continue }
            switch type {
            case "#":
                parseHeader(token, into: &branch)

            case "1":
                // 1 XY sub mH mI mW hH hI <path>
                let fields = token.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                guard fields.count == 9 else { continue }
                appendChanges(xy: fields[1], path: String(fields[8]), originalPath: nil, to: &changes)

            case "2":
                // 2 XY sub mH mI mW hH hI Xscore <path>\0<origPath>
                let fields = token.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                guard fields.count == 10 else { continue }
                let original = tokens.next().map(String.init)
                appendChanges(xy: fields[1], path: String(fields[9]), originalPath: original, to: &changes)

            case "u":
                // u XY sub m1 m2 m3 mW h1 h2 h3 <path>
                let fields = token.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                guard fields.count == 11 else { continue }
                changes.append(FileChange(path: String(fields[10]), kind: .conflicted, area: .conflicted))

            case "?":
                let path = String(token.dropFirst(2))
                changes.append(FileChange(path: path, kind: .untracked, area: .untracked))

            default:
                continue // "!" ignored files are not requested
            }
        }
        return RepositoryStatus(branch: branch, changes: changes)
    }

    private static func parseHeader(_ token: Substring, into branch: inout BranchStatus) {
        let parts = token.split(separator: " ", maxSplits: 2)
        guard parts.count == 3 else { return }
        let value = String(parts[2])
        switch parts[1] {
        case "branch.oid":
            branch.headOID = value == "(initial)" ? nil : value
        case "branch.head":
            branch.headName = value == "(detached)" ? nil : value
        case "branch.upstream":
            branch.upstream = value
        case "branch.ab":
            for item in value.split(separator: " ") {
                if item.hasPrefix("+") { branch.ahead = Int(item.dropFirst()) ?? 0 }
                if item.hasPrefix("-") { branch.behind = Int(item.dropFirst()) ?? 0 }
            }
        default:
            break
        }
    }

    private static func appendChanges(xy: Substring, path: String, originalPath: String?,
                                      to changes: inout [FileChange]) {
        let codes = Array(xy)
        guard codes.count == 2 else { return }
        if let indexKind = ChangeKind(statusCode: codes[0]) {
            changes.append(FileChange(path: path, originalPath: originalPath, kind: indexKind, area: .staged))
        }
        if let worktreeKind = ChangeKind(statusCode: codes[1]) {
            changes.append(FileChange(path: path, kind: worktreeKind, area: .unstaged))
        }
    }
}
