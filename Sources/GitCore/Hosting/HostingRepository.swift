import Foundation

/// Where a repository is hosted, derived from its remote URL.
public struct HostingRepository: Sendable, Hashable {
    public enum Provider: String, Sendable, Hashable, CaseIterable {
        case github, gitlab, bitbucket, azureDevOps

        public var displayName: String {
            switch self {
            case .github: "GitHub"
            case .gitlab: "GitLab"
            case .bitbucket: "Bitbucket"
            case .azureDevOps: "Azure DevOps"
            }
        }

        public var newRequestTitle: String {
            switch self {
            case .gitlab: String(localized: "New Merge Request")
            default: String(localized: "New Pull Request")
            }
        }

        /// What the provider calls a pull request.
        public var requestName: String {
            switch self {
            case .gitlab: String(localized: "Merge Requests")
            default: String(localized: "Pull Requests")
            }
        }

        /// GitLab has approvals but no "request changes" verdict in its REST API.
        public var supportsRequestingChanges: Bool { self != .gitlab }
    }

    public let provider: Provider
    /// The web host: "github.com", "gitlab.example.com", "bitbucket.org", "dev.azure.com".
    public let host: String
    /// Owner / group path ("apple", "group/subgroup"); for Azure DevOps "organization/project".
    public let namespace: String
    public let name: String

    public var fullName: String { "\(namespace)/\(name)" }

    public var webURL: URL {
        switch provider {
        case .azureDevOps: Self.url(host: host, path: [azureOrganization, azureProject, "_git", name])
        default: Self.url(host: host, path: fullName.split(separator: "/").map(String.init))
        }
    }

    /// The API root; requests for this repository go below `repositoryAPIPath`.
    public var apiRootURL: URL {
        switch provider {
        case .github: host == "github.com" ? URL(string: "https://api.github.com")!
                                           : URL(string: "https://\(host)/api/v3")!
        case .gitlab: URL(string: "https://\(host)/api/v4")!
        case .bitbucket: URL(string: "https://api.bitbucket.org/2.0")!
        case .azureDevOps: Self.url(host: "dev.azure.com", path: [azureOrganization])
        }
    }

    /// Path of this repository below `apiRootURL`, already percent-encoded.
    public var repositoryAPIPath: String {
        switch provider {
        case .github: "repos/\(Self.encoded(namespace))/\(Self.encoded(name))"
        case .gitlab: "projects/\(fullName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? fullName)"
        case .bitbucket: "repositories/\(Self.encoded(namespace))/\(Self.encoded(name))"
        case .azureDevOps: "\(Self.encoded(azureProject))/_apis/git/repositories/\(Self.encoded(name))"
        }
    }

    /// Where an API token for this repository is kept (git's credential store, keyed by host), in the
    /// order to try. Bitbucket API tokens are kept apart from the git password for bitbucket.org,
    /// because the API wants the Atlassian email as user name and git doesn't.
    public var credentialHosts: [String] {
        switch provider {
        case .bitbucket: ["api.bitbucket.org", "bitbucket.org"]
        default: [host]
        }
    }

    /// The host an account is saved for in Settings ▸ Accounts.
    public var accountHost: String { credentialHosts[0] }

    var azureOrganization: String { String(namespace.split(separator: "/").first ?? "") }
    var azureProject: String { String(namespace.split(separator: "/").dropFirst().first ?? "") }

    /// Recognizes GitHub, GitLab, Bitbucket Cloud and Azure DevOps remotes:
    /// `https://host/owner/repo(.git)`, `git@host:owner/repo(.git)`, `ssh://git@host[:port]/owner/repo(.git)`,
    /// `https://dev.azure.com/org/project/_git/repo`, `git@ssh.dev.azure.com:v3/org/project/repo`,
    /// `https://org.visualstudio.com/project/_git/repo`. Unknown hosts return nil.
    public init?(remoteURL: String) {
        let text = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var host: String
        var path: String
        if let url = URL(string: text), let scheme = url.scheme, ["https", "http", "ssh", "git"].contains(scheme),
           let urlHost = url.host() {
            host = urlHost
            path = url.path(percentEncoded: false)
        } else if let at = text.firstIndex(of: "@"), let colon = text[at...].firstIndex(of: ":") {
            // scp-like: git@github.com:owner/repo.git
            host = String(text[text.index(after: at)..<colon])
            path = String(text[text.index(after: colon)...])
        } else {
            return nil
        }
        host = host.lowercased()
        // The host comes from the repository's config: it ends up in credential lookups and API URLs,
        // so anything but a plain host name (newlines, spaces, slashes…) is refused.
        guard !host.isEmpty, host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
        else { return nil }
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix(".git") { path.removeLast(4) }
        var components = path.split(separator: "/").map(String.init)
        guard components.count >= 2,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains(where: \.isNewline) })
        else { return nil }

        let provider: Provider
        if host == "github.com" || host.hasPrefix("github.") || host.contains(".github.") {
            provider = .github
        } else if host == "gitlab.com" || host.hasPrefix("gitlab.") || host.contains(".gitlab.") || host.contains("gitlab") {
            provider = .gitlab
        } else if host == "bitbucket.org" {
            provider = .bitbucket
        } else if host == "dev.azure.com" || host == "ssh.dev.azure.com" || host.hasSuffix(".visualstudio.com") {
            provider = .azureDevOps
        } else {
            return nil
        }

        switch provider {
        case .github, .bitbucket:
            // Always owner/name.
            guard components.count == 2 else { return nil }
        case .gitlab:
            break // nested groups
        case .azureDevOps:
            guard let parsed = Self.azureComponents(host: host, path: components) else { return nil }
            components = parsed
            host = "dev.azure.com"
        }
        self.provider = provider
        self.host = host
        self.namespace = components.dropLast().joined(separator: "/")
        self.name = components[components.count - 1]
    }

    public init(provider: Provider, host: String, namespace: String, name: String) {
        self.provider = provider
        self.host = host
        self.namespace = namespace
        self.name = name
    }

    /// `[organization, project, repository]` from the forms Azure DevOps uses.
    private static func azureComponents(host: String, path: [String]) -> [String]? {
        var path = path
        if host == "dev.azure.com" {
            // org/project/_git/repo
            guard path.count == 4, path[2] == "_git" else { return nil }
            return [path[0], path[1], path[3]]
        }
        if host == "ssh.dev.azure.com" || host == "vs-ssh.visualstudio.com" {
            // v3/org/project/repo
            guard path.count == 4, path[0] == "v3" else { return nil }
            return Array(path[1...])
        }
        // org.visualstudio.com/[DefaultCollection/]project/_git/repo
        guard let organization = host.split(separator: ".").first.map(String.init) else { return nil }
        if path.first == "DefaultCollection" { path.removeFirst() }
        guard path.count == 3, path[1] == "_git" else { return nil }
        return [organization, path[0], path[2]]
    }

    private static func encoded(_ component: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("/")
        return component.addingPercentEncoding(withAllowedCharacters: allowed) ?? component
    }

    private static func url(host: String, path: [String]) -> URL {
        URL(string: "https://\(host)/" + path.map(encoded).joined(separator: "/"))!
    }

    // MARK: Web links (no token needed)

    public func commitURL(_ sha: String) -> URL {
        switch provider {
        case .github: webURL.appending(path: "commit/\(sha)")
        case .gitlab: webURL.appending(path: "-/commit/\(sha)")
        case .bitbucket: webURL.appending(path: "commits/\(sha)")
        case .azureDevOps: webURL.appending(path: "commit/\(sha)")
        }
    }

    public func branchURL(_ branch: String) -> URL {
        switch provider {
        case .github: webURL.appending(path: "tree/\(branch)")
        case .gitlab: webURL.appending(path: "-/tree/\(branch)")
        case .bitbucket: webURL.appending(path: "branch/\(branch)")
        case .azureDevOps: Self.withQuery(webURL, [URLQueryItem(name: "version", value: "GB\(branch)")])
        }
    }

    /// The provider's own "open a pull request" page for `branch` (works without a token).
    public func newRequestURL(branch: String, base: String?) -> URL {
        switch provider {
        case .github:
            let compare = base.map { "\($0)...\(branch)" } ?? branch
            return Self.withQuery(webURL.appending(path: "compare/\(compare)"), [URLQueryItem(name: "expand", value: "1")])
        case .gitlab:
            return Self.withQuery(webURL.appending(path: "-/merge_requests/new"),
                                  [URLQueryItem(name: "merge_request[source_branch]", value: branch)]
                                  + (base.map { [URLQueryItem(name: "merge_request[target_branch]", value: $0)] } ?? []))
        case .bitbucket:
            return Self.withQuery(webURL.appending(path: "pull-requests/new"),
                                  [URLQueryItem(name: "source", value: branch)]
                                  + (base.map { [URLQueryItem(name: "dest", value: $0)] } ?? []))
        case .azureDevOps:
            return Self.withQuery(webURL.appending(path: "pullrequestcreate"),
                                  [URLQueryItem(name: "sourceRef", value: branch)]
                                  + (base.map { [URLQueryItem(name: "targetRef", value: $0)] } ?? []))
        }
    }

    private static func withQuery(_ url: URL, _ items: [URLQueryItem]) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = items
        return components.url!
    }

    /// The ref to fetch a pull request's head from, even when it comes from a fork. Bitbucket and
    /// Azure DevOps don't publish the head of a fork's pull request in the target repository.
    public func fetchRef(forRequest number: Int) -> String? {
        switch provider {
        case .github: "pull/\(number)/head"
        case .gitlab: "merge-requests/\(number)/head"
        case .bitbucket, .azureDevOps: nil
        }
    }
}
