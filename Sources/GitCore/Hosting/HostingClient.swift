import Foundation

/// Talks to the GitHub or GitLab REST API for one repository.
public struct HostingClient: Sendable {
    public let repository: HostingRepository
    private let token: String?
    private let session: URLSession

    public init(repository: HostingRepository, token: String?, session: URLSession? = nil) {
        self.repository = repository
        self.token = token
        self.session = session ?? Self.secureSession
    }

    /// No disk cache or cookies for API traffic, and redirects only within the same host so a token
    /// is never forwarded to another server.
    static let secureSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: configuration, delegate: SameHostRedirects(), delegateQueue: nil)
    }()

    public var isAuthenticated: Bool { token != nil }

    // MARK: Requests

    public func openPullRequests() async throws -> [PullRequest] {
        switch repository.provider {
        case .github:
            let data = try await get("repos/\(repository.fullName)/pulls", query: ["state": "open", "per_page": "50"])
            return try Self.decodeGitHubPullRequests(data, baseRepository: repository.fullName)
        case .gitlab:
            let data = try await get("projects/\(projectID)/merge_requests",
                                     query: ["state": "opened", "per_page": "50"])
            return try Self.decodeGitLabMergeRequests(data)
        }
    }

    public func defaultBranch() async throws -> String {
        let path = repository.provider == .github ? "repos/\(repository.fullName)" : "projects/\(projectID)"
        let object = try JSONSerialization.jsonObject(with: try await get(path)) as? [String: Any]
        guard let branch = object?["default_branch"] as? String else {
            throw HostingError.server(status: 200, message: "no default branch")
        }
        return branch
    }

    /// The signed-in user's login, to show which account is used.
    public func currentUser() async throws -> String {
        let object = try JSONSerialization.jsonObject(with: try await get("user")) as? [String: Any]
        return (object?["login"] as? String) ?? (object?["username"] as? String) ?? ""
    }

    public func createPullRequest(_ request: NewPullRequest) async throws -> PullRequest {
        switch repository.provider {
        case .github:
            let body: [String: Any] = ["title": request.title, "body": request.body, "head": request.headBranch,
                                       "base": request.baseBranch, "draft": request.isDraft]
            let data = try await send("POST", "repos/\(repository.fullName)/pulls", json: body)
            return try Self.decodeGitHubPullRequest(data, baseRepository: repository.fullName)
        case .gitlab:
            let title = request.isDraft ? "Draft: \(request.title)" : request.title
            let body: [String: Any] = ["title": title, "description": request.body,
                                       "source_branch": request.headBranch, "target_branch": request.baseBranch]
            let data = try await send("POST", "projects/\(projectID)/merge_requests", json: body)
            return try Self.decodeGitLabMergeRequest(data)
        }
    }

    // MARK: HTTP

    private var projectID: String {
        repository.fullName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? repository.fullName
    }

    private func get(_ path: String, query: [String: String] = [:]) async throws -> Data {
        try await send("GET", path, query: query)
    }

    private func send(_ method: String, _ path: String, query: [String: String] = [:],
                      json: [String: Any]? = nil) async throws -> Data {
        // Built as a string: `projectID` is already percent-encoded and must stay that way.
        var components = URLComponents(string: repository.apiBaseURL.absoluteString + "/" + path)!
        guard components.scheme == "https" else { throw HostingError.server(status: 0, message: "HTTPS only") }
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map(URLQueryItem.init) }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("GitDesk", forHTTPHeaderField: "User-Agent")
        switch repository.provider {
        case .github:
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        case .gitlab:
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        case 401: throw HostingError.unauthorized
        case 403 where (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0":
            throw HostingError.rateLimited
        case 404: throw HostingError.notFound
        default:
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = (object?["message"] as? String) ?? HTTPURLResponse.localizedString(forStatusCode: status)
            throw HostingError.server(status: status, message: message)
        }
    }

    // MARK: Decoding (static, so tests can feed fixtures)

    private struct GitHubPull: Decodable {
        struct User: Decodable { let login: String }
        struct Ref: Decodable {
            struct Repo: Decodable { let fullName: String }
            let ref: String
            let repo: Repo?
        }
        let number: Int
        let title: String
        let user: User?
        let head: Ref
        let base: Ref
        let draft: Bool?
        let htmlUrl: URL
        let updatedAt: Date
    }

    private struct GitLabMergeRequest: Decodable {
        struct Author: Decodable { let username: String }
        let iid: Int
        let title: String
        let author: Author?
        let sourceBranch: String
        let targetBranch: String
        let draft: Bool?
        let workInProgress: Bool?
        let webUrl: URL
        let updatedAt: Date
        let sourceProjectId: Int?
        let targetProjectId: Int?
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(text, strategy: .iso8601) { return date }
            // GitLab includes fractional seconds.
            let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            return try Date(text, strategy: fractional)
        }
        return decoder
    }

    private static func convert(_ pull: GitHubPull, baseRepository: String) -> PullRequest {
        PullRequest(number: pull.number, title: pull.title, author: pull.user?.login ?? "",
                    headBranch: pull.head.ref, baseBranch: pull.base.ref, isDraft: pull.draft ?? false,
                    webURL: pull.htmlUrl, updatedAt: pull.updatedAt,
                    isFromFork: pull.head.repo?.fullName.lowercased() != baseRepository.lowercased())
    }

    private static func convert(_ request: GitLabMergeRequest) -> PullRequest {
        PullRequest(number: request.iid, title: request.title, author: request.author?.username ?? "",
                    headBranch: request.sourceBranch, baseBranch: request.targetBranch,
                    isDraft: request.draft ?? request.workInProgress ?? false, webURL: request.webUrl,
                    updatedAt: request.updatedAt,
                    isFromFork: request.sourceProjectId != nil && request.sourceProjectId != request.targetProjectId)
    }

    static func decodeGitHubPullRequests(_ data: Data, baseRepository: String) throws -> [PullRequest] {
        try decoder().decode([GitHubPull].self, from: data).map { convert($0, baseRepository: baseRepository) }
    }

    static func decodeGitHubPullRequest(_ data: Data, baseRepository: String) throws -> PullRequest {
        convert(try decoder().decode(GitHubPull.self, from: data), baseRepository: baseRepository)
    }

    static func decodeGitLabMergeRequests(_ data: Data) throws -> [PullRequest] {
        try decoder().decode([GitLabMergeRequest].self, from: data).map(convert)
    }

    static func decodeGitLabMergeRequest(_ data: Data) throws -> PullRequest {
        convert(try decoder().decode(GitLabMergeRequest.self, from: data))
    }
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
