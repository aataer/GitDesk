import Foundation

/// A GitHub pull request or GitLab merge request.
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

    public init(number: Int, title: String, author: String, headBranch: String, baseBranch: String,
                isDraft: Bool, webURL: URL, updatedAt: Date, isFromFork: Bool) {
        self.number = number
        self.title = title
        self.author = author
        self.headBranch = headBranch
        self.baseBranch = baseBranch
        self.isDraft = isDraft
        self.webURL = webURL
        self.updatedAt = updatedAt
        self.isFromFork = isFromFork
    }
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

    public var errorDescription: String? {
        switch self {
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
