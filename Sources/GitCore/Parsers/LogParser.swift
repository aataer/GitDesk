import Foundation

/// Parses `git log -z --decorate=full --format=<LogParser.format>`.
public enum LogParser {
    /// Unit separator (0x1F) between fields; `-z` puts NUL between commits.
    /// The subject is last so a stray separator in it can't shift other fields.
    public static let format = "%H%x1f%P%x1f%aN%x1f%aE%x1f%at%x1f%D%x1f%s"

    public static func parse(_ output: String) -> [Commit] {
        output.split(separator: "\0", omittingEmptySubsequences: true).compactMap(parseRecord)
    }

    static func parseRecord(_ record: Substring) -> Commit? {
        let fields = record.split(separator: "\u{1F}", maxSplits: 6, omittingEmptySubsequences: false)
        guard fields.count == 7 else { return nil }
        let sha = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sha.isEmpty else { return nil }
        return Commit(
            sha: sha,
            parents: fields[1].split(separator: " ").map(String.init),
            authorName: String(fields[2]),
            authorEmail: String(fields[3]),
            authorDate: Date(timeIntervalSince1970: TimeInterval(fields[4]) ?? 0),
            subject: String(fields[6]),
            refs: parseDecorations(fields[5])
        )
    }

    /// `HEAD -> refs/heads/main, refs/remotes/origin/main, tag: refs/tags/v1`
    public static func parseDecorations(_ text: Substring) -> [RefLabel] {
        guard !text.isEmpty else { return [] }
        var labels: [RefLabel] = []
        for rawItem in text.split(separator: ",") {
            let item = rawItem.trimmingCharacters(in: .whitespaces)
            if item == "HEAD" {
                labels.append(RefLabel(name: "HEAD", kind: .head))
            } else if item.hasPrefix("HEAD -> ") {
                let ref = item.dropFirst("HEAD -> ".count)
                labels.append(RefLabel(name: shortName(ref), kind: .localBranch, isCurrent: true))
            } else if item.hasPrefix("tag: ") {
                labels.append(RefLabel(name: shortName(item.dropFirst("tag: ".count)), kind: .tag))
            } else if item.hasPrefix("refs/remotes/") {
                if item.hasSuffix("/HEAD") { continue } // origin/HEAD is noise
                labels.append(RefLabel(name: shortName(Substring(item)), kind: .remoteBranch))
            } else if item.hasPrefix("refs/heads/") {
                labels.append(RefLabel(name: shortName(Substring(item)), kind: .localBranch))
            }
        }
        return labels
    }

    private static func shortName(_ ref: Substring) -> String {
        for prefix in ["refs/heads/", "refs/remotes/", "refs/tags/"] where ref.hasPrefix(prefix) {
            return String(ref.dropFirst(prefix.count))
        }
        return String(ref)
    }
}
