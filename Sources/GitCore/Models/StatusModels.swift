import Foundation

/// What happened to a file, from one side (index or working tree) of `git status`.
public enum ChangeKind: Sendable, Hashable {
    case added, modified, deleted, renamed, copied, typeChanged, untracked, conflicted

    init?(statusCode: Character) {
        switch statusCode {
        case "A": self = .added
        case "M": self = .modified
        case "D": self = .deleted
        case "R": self = .renamed
        case "C": self = .copied
        case "T": self = .typeChanged
        case "U": self = .conflicted
        case "?": self = .untracked
        default: return nil // "." = unchanged
        }
    }

    /// Single-letter badge, matching what git users already know.
    public var badge: String {
        switch self {
        case .added: "A"
        case .modified: "M"
        case .deleted: "D"
        case .renamed: "R"
        case .copied: "C"
        case .typeChanged: "T"
        case .untracked: "U"
        case .conflicted: "!"
        }
    }

    public var displayName: String {
        switch self {
        case .added: String(localized: "Added")
        case .modified: String(localized: "Modified")
        case .deleted: String(localized: "Deleted")
        case .renamed: String(localized: "Renamed")
        case .copied: String(localized: "Copied")
        case .typeChanged: String(localized: "Type changed")
        case .untracked: String(localized: "New file")
        case .conflicted: String(localized: "Conflict")
        }
    }
}

/// Which area a change lives in. A file can appear in both `.staged` and `.unstaged`.
public enum ChangeArea: String, Sendable, Hashable {
    case staged, unstaged, untracked, conflicted
}

/// One row of the Changes list.
public struct FileChange: Sendable, Hashable, Identifiable {
    /// Unique per area, because the same path can be staged *and* unstaged.
    public var id: String { "\(area.rawValue):\(path)" }
    public let path: String
    /// For renames/copies: the path before the change.
    public let originalPath: String?
    public let kind: ChangeKind
    public let area: ChangeArea

    public init(path: String, originalPath: String? = nil, kind: ChangeKind, area: ChangeArea) {
        self.path = path
        self.originalPath = originalPath
        self.kind = kind
        self.area = area
    }

    public var fileName: String { (path as NSString).lastPathComponent }

    public var directory: String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir.isEmpty ? "" : dir + "/"
    }
}

public struct BranchStatus: Sendable, Equatable {
    /// `nil` before the first commit.
    public var headOID: String?
    /// `nil` when HEAD is detached.
    public var headName: String?
    public var upstream: String?
    public var ahead: Int
    public var behind: Int

    public init(headOID: String? = nil, headName: String? = nil, upstream: String? = nil, ahead: Int = 0, behind: Int = 0) {
        self.headOID = headOID
        self.headName = headName
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
    }

    public var hasCommits: Bool { headOID != nil }
    public var isDetached: Bool { headName == nil }
}

/// Parsed `git status`, with the per-area lists precomputed so views never filter.
public struct RepositoryStatus: Sendable, Equatable {
    public let branch: BranchStatus
    public let staged: [FileChange]
    public let unstaged: [FileChange]
    public let conflicted: [FileChange]
    /// A merge / rebase / cherry-pick / revert that is waiting to be continued or aborted.
    public var operation: InProgressOperation?

    public init(branch: BranchStatus, changes: [FileChange]) {
        self.branch = branch
        staged = changes.filter { $0.area == .staged }.sorted(using: KeyPathComparator(\.path))
        unstaged = changes.filter { $0.area == .unstaged || $0.area == .untracked }
            .sorted(using: KeyPathComparator(\.path))
        conflicted = changes.filter { $0.area == .conflicted }.sorted(using: KeyPathComparator(\.path))
    }

    public static let empty = RepositoryStatus(branch: BranchStatus(), changes: [])

    public var isClean: Bool { staged.isEmpty && unstaged.isEmpty && conflicted.isEmpty }
    public var changeCount: Int { Set((staged + unstaged + conflicted).map(\.path)).count }
}
