import Foundation

public struct BlameCommit: Sendable, Hashable {
    public let sha: String
    public let author: String
    public let authorEmail: String
    public let date: Date
    public let summary: String
    /// The commit (and path) before this one, for "blame the previous version".
    public let previousSHA: String?
    public let previousPath: String?

    /// Lines changed in the working tree but not committed yet.
    public var isUncommitted: Bool { sha.allSatisfy { $0 == "0" } }
    public var shortSHA: String { String(sha.prefix(8)) }
}

public struct BlameLine: Sendable, Hashable, Identifiable {
    public var id: Int { lineNumber }
    public let lineNumber: Int
    public let sha: String
    public let text: String
    /// First line of a run of lines from the same commit (where the annotation is shown).
    public let startsBlock: Bool
}

public struct BlameResult: Sendable, Hashable {
    public let lines: [BlameLine]
    public let commits: [String: BlameCommit]

    /// Oldest and newest commit dates, for coloring lines by age.
    public var dateRange: ClosedRange<Date>? {
        let dates = commits.values.filter { !$0.isUncommitted }.map(\.date)
        guard let oldest = dates.min(), let newest = dates.max() else { return nil }
        return oldest...newest
    }
}

/// Parses `git blame --porcelain`.
public enum BlameParser {
    public static func parse(_ output: String) -> BlameResult {
        var lines: [BlameLine] = []
        var commits: [String: BlameCommit] = [:]

        var currentSHA: String?
        var currentLine = 0
        var fields: [String: String] = [:]
        var previousSHA: String?

        for rawLine in output.components(separatedBy: "\n") {
            if rawLine.hasPrefix("\t") {
                // Content line: closes the current entry.
                guard let sha = currentSHA else { continue }
                if commits[sha] == nil {
                    let previous = fields["previous"]?.split(separator: " ", maxSplits: 1)
                    commits[sha] = BlameCommit(
                        sha: sha,
                        author: fields["author"] ?? "",
                        authorEmail: (fields["author-mail"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "<>")),
                        date: Date(timeIntervalSince1970: TimeInterval(fields["author-time"] ?? "") ?? 0),
                        summary: fields["summary"] ?? "",
                        previousSHA: previous?.first.map(String.init),
                        previousPath: previous?.dropFirst().first.map(String.init))
                }
                var text = String(rawLine.dropFirst())
                if text.hasSuffix("\r") { text.removeLast() }
                lines.append(BlameLine(lineNumber: currentLine, sha: sha, text: text,
                                       startsBlock: sha != previousSHA))
                previousSHA = sha
                currentSHA = nil
                fields = [:]
                continue
            }

            let parts = rawLine.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false)
            if currentSHA == nil, parts.count >= 3, parts[0].count == 40,
               parts[0].allSatisfy(\.isHexDigit), let final = Int(parts[2]) {
                currentSHA = String(parts[0])
                currentLine = final
                continue
            }
            if currentSHA != nil, let space = rawLine.firstIndex(of: " ") {
                fields[String(rawLine[..<space])] = String(rawLine[rawLine.index(after: space)...])
            }
        }
        return BlameResult(lines: lines, commits: commits)
    }
}
