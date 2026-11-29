import Foundation

public struct RefLabel: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable { case head, localBranch, remoteBranch, tag }

    public var id: String { "\(kind):\(name)" }
    public let name: String
    public let kind: Kind
    /// The branch HEAD points to (`HEAD -> main`).
    public let isCurrent: Bool

    public init(name: String, kind: Kind, isCurrent: Bool = false) {
        self.name = name
        self.kind = kind
        self.isCurrent = isCurrent
    }
}

public struct Commit: Sendable, Hashable, Identifiable {
    public var id: String { sha }
    public let sha: String
    public let parents: [String]
    public let authorName: String
    public let authorEmail: String
    public let authorDate: Date
    public let subject: String
    public let refs: [RefLabel]

    public init(sha: String, parents: [String], authorName: String, authorEmail: String,
                authorDate: Date, subject: String, refs: [RefLabel]) {
        self.sha = sha
        self.parents = parents
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.authorDate = authorDate
        self.subject = subject
        self.refs = refs
    }

    public var shortSHA: String { String(sha.prefix(8)) }
    public var isMerge: Bool { parents.count > 1 }
}

/// Everything shown in the commit detail pane.
public struct CommitDetail: Sendable, Equatable {
    public let sha: String
    public let message: String
    public let changedFiles: [FileChange]
}

public struct Branch: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable { case local, remote }

    /// Full ref name, e.g. `refs/heads/main`.
    public var id: String { refName }
    public let refName: String
    /// Short name, e.g. `main` or `origin/main`.
    public let name: String
    public let kind: Kind
    public let sha: String
    public let upstream: String?
    public let ahead: Int
    public let behind: Int
    public let isCurrent: Bool

    public init(refName: String, name: String, kind: Kind, sha: String, upstream: String?,
                ahead: Int, behind: Int, isCurrent: Bool) {
        self.refName = refName
        self.name = name
        self.kind = kind
        self.sha = sha
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.isCurrent = isCurrent
    }

    /// For remote branches: `origin/feature/x` → `feature/x`.
    public var nameWithoutRemote: String {
        guard kind == .remote, let slash = name.firstIndex(of: "/") else { return name }
        return String(name[name.index(after: slash)...])
    }

    /// For remote branches: `origin`.
    public var remoteName: String? {
        guard kind == .remote, let slash = name.firstIndex(of: "/") else { return nil }
        return String(name[..<slash])
    }
}
