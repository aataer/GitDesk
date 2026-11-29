import Foundation

public struct Stash: Sendable, Hashable, Identifiable {
    /// The stash commit; stable while the stash exists (unlike `stash@{n}`, which shifts).
    public var id: String { sha }
    /// `stash@{0}`
    public let reference: String
    public let sha: String
    /// "On main: WIP login"
    public let message: String
    public let date: Date

    /// The message without git's "On <branch>: " / "WIP on <branch>: " prefix.
    public var title: String {
        guard let colon = message.firstIndex(of: ":") else { return message }
        let prefix = message[..<colon]
        guard prefix.hasPrefix("On ") || prefix.hasPrefix("WIP on ") else { return message }
        return message[message.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }

    /// The branch the stash was made on, if git recorded it.
    public var branchName: String? {
        guard let colon = message.firstIndex(of: ":") else { return nil }
        let prefix = message[..<colon]
        if prefix.hasPrefix("WIP on ") { return String(prefix.dropFirst("WIP on ".count)) }
        if prefix.hasPrefix("On ") { return String(prefix.dropFirst("On ".count)) }
        return nil
    }
}

public struct Tag: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    /// The commit the tag points to (peeled for annotated tags).
    public let commitSHA: String
    public let isAnnotated: Bool
    /// Annotation subject, or the commit subject for lightweight tags.
    public let subject: String
    public let date: Date?
}

public enum StashParser {
    public static let format = "%gd%x1f%H%x1f%gs%x1f%ct"

    /// Parses `git stash list -z --format=<format>`.
    public static func parse(_ output: String) -> [Stash] {
        output.split(separator: "\0", omittingEmptySubsequences: true).compactMap { record in
            let fields = record.split(separator: "\u{1F}", maxSplits: 3, omittingEmptySubsequences: false)
            guard fields.count == 4 else { return nil }
            return Stash(reference: String(fields[0]), sha: String(fields[1]), message: String(fields[2]),
                         date: Date(timeIntervalSince1970: TimeInterval(fields[3]) ?? 0))
        }
    }
}

public enum TagParser {
    public static let format =
        "%(refname:short)%00%(objectname)%00%(*objectname)%00%(contents:subject)%00%(creatordate:unix)"

    /// Parses `git for-each-ref --format=<format> refs/tags`.
    public static func parse(_ output: String) -> [Tag] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard fields.count == 5, !fields[0].isEmpty else { return nil }
            let peeled = fields[2]
            return Tag(name: String(fields[0]),
                       commitSHA: String(peeled.isEmpty ? fields[1] : peeled),
                       isAnnotated: !peeled.isEmpty,
                       subject: String(fields[3]),
                       date: TimeInterval(fields[4]).map { Date(timeIntervalSince1970: $0) })
        }
    }
}
