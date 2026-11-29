import Foundation

/// Parses `git for-each-ref --format=<BranchParser.format> refs/heads refs/remotes`.
public enum BranchParser {
    public static let format =
        "%(refname)%00%(refname:short)%00%(objectname)%00%(upstream:short)%00%(upstream:track)%00%(HEAD)"

    public static func parse(_ output: String) -> [Branch] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard fields.count == 6 else { return nil }
            let refName = String(fields[0])
            // `refs/remotes/origin/HEAD` is a symbolic pointer, not a branch.
            guard !refName.hasSuffix("/HEAD") else { return nil }
            let kind: Branch.Kind = refName.hasPrefix("refs/remotes/") ? .remote : .local
            let (ahead, behind) = parseTrack(fields[4])
            return Branch(
                refName: refName,
                name: String(fields[1]),
                kind: kind,
                sha: String(fields[2]),
                upstream: fields[3].isEmpty ? nil : String(fields[3]),
                ahead: ahead,
                behind: behind,
                isCurrent: fields[5] == "*"
            )
        }
    }

    /// `[ahead 1, behind 2]`, `[ahead 3]`, `[gone]` or empty.
    static func parseTrack(_ track: Substring) -> (ahead: Int, behind: Int) {
        var ahead = 0
        var behind = 0
        let inner = track.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        for part in inner.split(separator: ",") {
            let words = part.split(separator: " ")
            guard words.count == 2, let value = Int(words[1]) else { continue }
            if words[0] == "ahead" { ahead = value }
            if words[0] == "behind" { behind = value }
        }
        return (ahead, behind)
    }
}
