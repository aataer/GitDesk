import Foundation

/// Parses `git diff-tree -r -z --name-status`: `M\0path\0R100\0old\0new\0…`.
public enum NameStatusParser {
    public static func parse(_ output: String) -> [FileChange] {
        var changes: [FileChange] = []
        var tokens = output.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let status = tokens.next() {
            guard let code = status.first else { continue }
            if code == "R" || code == "C" {
                guard let old = tokens.next(), let new = tokens.next() else { break }
                changes.append(FileChange(path: String(new), originalPath: String(old),
                                          kind: code == "R" ? .renamed : .copied, area: .staged))
            } else {
                guard let path = tokens.next() else { break }
                let kind = ChangeKind(statusCode: code) ?? .modified
                changes.append(FileChange(path: String(path), kind: kind, area: .staged))
            }
        }
        return changes
    }
}
