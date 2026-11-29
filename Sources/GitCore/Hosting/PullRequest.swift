import Foundation

/// A pull request (GitHub, Bitbucket, Azure DevOps) or merge request (GitLab).
public struct PullRequest: Sendable, Hashable, Identifiable {
    public var id: Int { number }
    public let number: Int
    public let title: String
    public let author: String
    public let headBranch: String
    public let baseBranch: String
    public let isDraft: Bool
    public let webURL: URL
    public let updatedAt: Date
    /// The source branch lives in another repository (a fork).
    public let isFromFork: Bool
    /// The newest commit of the source branch, for its CI status.
    public let headSHA: String?
    public let body: String

    public init(number: Int, title: String, author: String, headBranch: String, baseBranch: String,
                isDraft: Bool, webURL: URL, updatedAt: Date, isFromFork: Bool, headSHA: String? = nil,
                body: String = "") {
        self.number = number
        self.title = title
        self.author = author
        self.headBranch = headBranch
        self.baseBranch = baseBranch
        self.isDraft = isDraft
        self.webURL = webURL
        self.updatedAt = updatedAt
        self.isFromFork = isFromFork
        self.headSHA = headSHA
        self.body = body
    }
}

// MARK: CI status

public enum CheckState: Sendable, Hashable, Comparable {
    // Ordered by how much they matter in a summary.
    case neutral, success, pending, failure
}

/// One CI job / status context reported for a commit.
public struct Check: Sendable, Hashable, Identifiable {
    public var id: String { name + "\u{0}" + (url?.absoluteString ?? "") }
    public let name: String
    public let state: CheckState
    public let detail: String?
    /// Only https links are kept (they come from the server).
    public let url: URL?

    public init(name: String, state: CheckState, detail: String?, url: URL?) {
        self.name = name
        self.state = state
        self.detail = detail.flatMap { $0.isEmpty ? nil : $0 }
        self.url = url?.scheme?.lowercased() == "https" ? url : nil
    }
}

public struct CIStatus: Sendable, Hashable {
    public let checks: [Check]

    public init(checks: [Check]) {
        self.checks = checks.sorted { ($0.state, $1.name) > ($1.state, $0.name) }
    }

    /// Failure if anything failed, else pending if anything runs, else success; nil without checks.
    public var overall: CheckState? { checks.map(\.state).max() }
}

// MARK: Review

public struct PullRequestComment: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case comment, approved, changesRequested, reviewed
    }

    public let id: String
    public let author: String
    public let body: String
    public let date: Date?
    public let kind: Kind
    /// For comments on a line of the diff.
    public let filePath: String?
    public let line: Int?

    public init(id: String, author: String, body: String, date: Date?, kind: Kind = .comment,
                filePath: String? = nil, line: Int? = nil) {
        self.id = id
        self.author = author
        self.body = body
        self.date = date
        self.kind = kind
        self.filePath = filePath
        self.line = line
    }
}

public enum ReviewVerdict: Sendable, Hashable {
    case approve, requestChanges, comment
}

public struct NewPullRequest: Sendable, Hashable {
    public var title: String
    public var body: String
    public var headBranch: String
    public var baseBranch: String
    public var isDraft: Bool

    public init(title: String, body: String, headBranch: String, baseBranch: String, isDraft: Bool) {
        self.title = title
        self.body = body
        self.headBranch = headBranch
        self.baseBranch = baseBranch
        self.isDraft = isDraft
    }
}

public enum HostingError: Error, Sendable, LocalizedError, Equatable {
    case unauthorized
    case notFound
    case rateLimited
    case server(status: Int, message: String)
    /// The provider doesn't offer this (e.g. "request changes" on GitLab).
    case unsupported
    /// The pull request comes from a fork whose branch can't be fetched from this repository.
    case forkNotFetchable

    public var errorDescription: String? {
        switch self {
        case .unsupported:
            String(localized: "This isn't available for this provider.")
        case .forkNotFetchable:
            String(localized: "This pull request comes from a fork, which can't be fetched from this repository. Open it in the browser instead.")
        case .unauthorized:
            String(localized: "The server rejected your token. Add a valid one in Settings ▸ Accounts.")
        case .notFound:
            String(localized: "Repository not found. If it's private, add a token in Settings ▸ Accounts.")
        case .rateLimited:
            String(localized: "Too many requests without signing in. Add a token in Settings ▸ Accounts, or try again later.")
        case .server(let status, let message):
            String(localized: "The server answered \(status): \(message)")
        }
    }
}
