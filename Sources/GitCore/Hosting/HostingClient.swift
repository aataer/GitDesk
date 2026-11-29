import Foundation

/// Talks to the GitHub, GitLab, Bitbucket Cloud or Azure DevOps REST API for one repository.
///
/// Privacy: requests go only to the repository's own provider, over HTTPS, without cookies or a cache,
/// and never follow a redirect to another host (so a token can't leak). Nothing from responses is
/// rendered as HTML or loaded from other servers (no avatars or images).
public struct HostingClient: Sendable {
    public let repository: HostingRepository
    private let credential: HostingCredential?
    private let session: URLSession

    public init(repository: HostingRepository, credential: HostingCredential?, session: URLSession? = nil) {
        self.repository = repository
        self.credential = credential
        self.session = session ?? Self.secureSession
    }

    public init(repository: HostingRepository, token: String?, session: URLSession? = nil) {
        self.init(repository: repository, credential: token.map { HostingCredential(username: "", secret: $0) },
                  session: session)
    }

    /// No disk cache or cookies for API traffic, and redirects only within the same host so a token
    /// is never forwarded to another server.
    static let secureSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration, delegate: SameHostRedirects(), delegateQueue: nil)
    }()

    public var isAuthenticated: Bool { credential != nil }

    // MARK: Pull requests

    public func openPullRequests() async throws -> [PullRequest] {
        switch repository.provider {
        case .github: try await gitHubPullRequests()
        case .gitlab: try await gitLabMergeRequests()
        case .bitbucket: try await bitbucketPullRequests()
        case .azureDevOps: try await azurePullRequests()
        }
    }

    public func defaultBranch() async throws -> String {
        switch repository.provider {
        case .github, .gitlab:
            try await decode(DefaultBranch.self, from: get(repository.repositoryAPIPath)).defaultBranch
        case .bitbucket:
            try await decode(BitbucketRepository.self, from: get(repository.repositoryAPIPath)).mainbranch.name
        case .azureDevOps:
            try await Self.shortBranch(decode(AzureRepository.self, from: get(repository.repositoryAPIPath)).defaultBranch)
        }
    }

    /// The signed-in user's name, to show which account is used.
    public func currentUser() async throws -> String {
        switch repository.provider {
        case .github, .gitlab:
            let user = try await decode(GitUser.self, from: get("user"))
            return user.login ?? user.username ?? ""
        case .bitbucket:
            let user = try await decode(BitbucketUser.self, from: get("user"))
            return user.nickname ?? user.displayName ?? ""
        case .azureDevOps:
            return try await azureConnection().authenticatedUser.providerDisplayName ?? ""
        }
    }

    public func createPullRequest(_ request: NewPullRequest) async throws -> PullRequest {
        switch repository.provider {
        case .github: try await createGitHubPullRequest(request)
        case .gitlab: try await createGitLabMergeRequest(request)
        case .bitbucket: try await createBitbucketPullRequest(request)
        case .azureDevOps: try await createAzurePullRequest(request)
        }
    }

    // MARK: CI and review

    /// CI jobs / statuses reported for a commit.
    public func ciStatus(for sha: String) async throws -> CIStatus {
        guard sha.allSatisfy(\.isHexDigit) else { throw HostingError.notFound }
        return switch repository.provider {
        case .github: try await gitHubStatus(sha)
        case .gitlab: try await gitLabStatus(sha)
        case .bitbucket: try await bitbucketStatus(sha)
        case .azureDevOps: try await azureStatus(sha)
        }
    }

    /// Comments, reviews and approvals, oldest first.
    public func conversation(for request: PullRequest) async throws -> [PullRequestComment] {
        let items = switch repository.provider {
        case .github: try await gitHubConversation(request.number)
        case .gitlab: try await gitLabConversation(request.number)
        case .bitbucket: try await bitbucketConversation(request.number)
        case .azureDevOps: try await azureConversation(request.number)
        }
        return items.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    public func addComment(_ body: String, to request: PullRequest) async throws {
        switch repository.provider {
        case .github: try await addGitHubComment(body, to: request.number)
        case .gitlab: try await addGitLabNote(body, to: request.number)
        case .bitbucket: try await addBitbucketComment(body, to: request.number)
        case .azureDevOps: try await addAzureComment(body, to: request.number)
        }
    }

    /// Approves, requests changes or comments. `body` is optional for approvals.
    public func submitReview(_ verdict: ReviewVerdict, body: String, for request: PullRequest) async throws {
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if verdict == .comment {
            try await addComment(body, to: request)
            return
        }
        switch repository.provider {
        case .github: try await submitGitHubReview(verdict, body: body, number: request.number)
        case .gitlab:
            guard verdict == .approve else { throw HostingError.unsupported }
            _ = try await send("POST", "\(repository.repositoryAPIPath)/merge_requests/\(request.number)/approve")
            if !body.isEmpty { try await addGitLabNote(body, to: request.number) }
        case .bitbucket:
            let action = verdict == .approve ? "approve" : "request-changes"
            _ = try await send("POST", "\(repository.repositoryAPIPath)/pullrequests/\(request.number)/\(action)")
            if !body.isEmpty { try await addBitbucketComment(body, to: request.number) }
        case .azureDevOps:
            try await voteOnAzurePullRequest(request.number, vote: verdict == .approve ? 10 : -5)
            if !body.isEmpty { try await addAzureComment(body, to: request.number) }
        }
    }

    // MARK: HTTP

    func get(_ path: String, query: [String: String] = [:]) async throws -> Data {
        try await send("GET", path, query: query)
    }

    /// - Parameter path: below `apiRootURL`, already percent-encoded.
    func send(_ method: String, _ path: String, query: [String: String] = [:],
              json: [String: any Sendable]? = nil) async throws -> Data {
        var query = query
        if repository.provider == .azureDevOps, query["api-version"] == nil { query["api-version"] = "7.1" }
        // Built as a string: the path is already percent-encoded and must stay that way.
        let base = repository.apiRootURL.absoluteString
        guard var components = URLComponents(string: path.isEmpty ? base : base + "/" + path),
              components.scheme == "https", components.host == repository.apiRootURL.host()
        else { throw HostingError.server(status: 0, message: "HTTPS only") }
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map(URLQueryItem.init) }
        guard let url = components.url else { throw HostingError.server(status: 0, message: "Bad URL") }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("GitDesk", forHTTPHeaderField: "User-Agent")
        switch repository.provider {
        case .github:
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        case .gitlab, .bitbucket, .azureDevOps:
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        }
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        switch status {
        // Azure DevOps answers 203 with a sign-in page when the token isn't accepted.
        case 203 where repository.provider == .azureDevOps: throw HostingError.unauthorized
        case 200..<300: return data
        // A refused redirect (to a sign-in page on another host) means "not signed in".
        case 300..<400: throw HostingError.unauthorized
        case 401: throw HostingError.unauthorized
        case 403 where http?.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0": throw HostingError.rateLimited
        case 429: throw HostingError.rateLimited
        case 404: throw HostingError.notFound
        default: throw HostingError.server(status: status, message: Self.errorMessage(in: data, status: status))
        }
    }

    private var authorization: String? {
        guard let credential else { return nil }
        switch repository.provider {
        case .github, .gitlab:
            return "Bearer \(credential.secret)"
        case .bitbucket where credential.username.isEmpty:
            return "Bearer \(credential.secret)" // repository / workspace access token
        case .bitbucket, .azureDevOps:
            // Atlassian email + API token; Azure DevOps personal access token (any user name).
            return "Basic " + Data("\(credential.username):\(credential.secret)".utf8).base64EncodedString()
        }
    }

    static func errorMessage(in data: Data, status: Int) -> String {
        struct Message: Decodable {
            struct Nested: Decodable { let message: String? }
            let message: String?
            let error: Nested?
            let errorDescription: String?
        }
        if let decoded = try? decoder().decode(Message.self, from: data),
           let text = decoded.message ?? decoded.error?.message ?? decoded.errorDescription {
            return String(text.prefix(300))
        }
        if let text = String(data: data, encoding: .utf8), !text.isEmpty, !text.contains("<") {
            return String(text.prefix(300))
        }
        return HTTPURLResponse.localizedString(forStatusCode: status)
    }

    // MARK: Decoding

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try Self.decoder().decode(type, from: data)
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = parseDate(text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(text)"))
        }
        return decoder
    }

    /// ISO 8601 with or without fractional seconds (Azure DevOps sends seven digits) and offsets.
    static func parseDate(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        // Drop the fraction: second precision is plenty for "3 hours ago".
        let trimmed = text.replacing(/\.\d+/, with: "")
        if let date = try? Date(trimmed, strategy: .iso8601) { return date }
        return try? Date(trimmed, strategy: Date.ISO8601FormatStyle(timeZoneSeparator: .colon))
    }

    static func shortBranch(_ ref: String) -> String {
        ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
    }

    /// Only https links from the server are kept; anything else (javascript:, file:, app schemes) is dropped.
    static func webLink(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    private struct DefaultBranch: Decodable { let defaultBranch: String }
    private struct GitUser: Decodable { let login: String?; let username: String? }
}

/// Follows a redirect only when it stays on the same https host (and so keeps the token there).
private final class SameHostRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    // Completion-handler form: the async overload of this Objective-C delegate method crashes the
    // Swift 6.3 compiler.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let from = task.originalRequest?.url
        let to = request.url
        let sameHost = to?.scheme == "https" && from?.host()?.lowercased() == to?.host()?.lowercased()
        completionHandler(sameHost ? request : nil)
    }
}
