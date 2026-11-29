import Foundation

/// Where a repository is hosted, derived from its remote URL.
public struct HostingRepository: Sendable, Hashable {
    public enum Provider: String, Sendable, Hashable {
        case github, gitlab

        public var displayName: String {
            switch self {
            case .github: "GitHub"
            case .gitlab: "GitLab"
            }
        }

        public var newRequestTitle: String {
            switch self {
            case .github: String(localized: "New Pull Request")
            case .gitlab: String(localized: "New Merge Request")
            }
        }

        /// What the provider calls a pull request.
        public var requestName: String {
            switch self {
            case .github: String(localized: "Pull Requests")
            case .gitlab: String(localized: "Merge Requests")
            }
        }
    }

    public let provider: Provider
    /// "github.com", "gitlab.example.com"
    public let host: String
    /// Owner / group path ("apple", "group/subgroup").
    public let namespace: String
    public let name: String

    public var fullName: String { "\(namespace)/\(name)" }
    public var webURL: URL { URL(string: "https://\(host)/\(fullName)")! }

    public var apiBaseURL: URL {
        switch provider {
        case .github: host == "github.com" ? URL(string: "https://api.github.com")!
                                           : URL(string: "https://\(host)/api/v3")!
        case .gitlab: URL(string: "https://\(host)/api/v4")!
        }
    }

    /// Recognizes `https://host/owner/repo(.git)`, `git@host:owner/repo(.git)` and
    /// `ssh://git@host[:port]/owner/repo(.git)`. Unknown hosts return nil.
    public init?(remoteURL: String) {
        var text = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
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
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix(".git") { path.removeLast(4) }
        text = path
        let components = text.split(separator: "/").map(String.init)
        guard components.count >= 2 else { return nil }

        if host == "github.com" || host.hasPrefix("github.") || host.contains(".github.") {
            provider = .github
        } else if host == "gitlab.com" || host.hasPrefix("gitlab.") || host.contains(".gitlab.") || host.contains("gitlab") {
            provider = .gitlab
        } else {
            return nil
        }
        // GitHub repos are always owner/name; GitLab allows nested groups.
        if provider == .github, components.count != 2 { return nil }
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

    // MARK: Web links (no token needed)

    public func commitURL(_ sha: String) -> URL {
        switch provider {
        case .github: webURL.appending(path: "commit/\(sha)")
        case .gitlab: webURL.appending(path: "-/commit/\(sha)")
        }
    }

    public func branchURL(_ branch: String) -> URL {
        switch provider {
        case .github: webURL.appending(path: "tree/\(branch)")
        case .gitlab: webURL.appending(path: "-/tree/\(branch)")
        }
    }

    /// The provider's own "open a pull request" page for `branch` (works without a token).
    public func newRequestURL(branch: String, base: String?) -> URL {
        switch provider {
        case .github:
            let compare = base.map { "\($0)...\(branch)" } ?? branch
            var components = URLComponents(url: webURL.appending(path: "compare/\(compare)"),
                                           resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "expand", value: "1")]
            return components.url!
        case .gitlab:
            var components = URLComponents(url: webURL.appending(path: "-/merge_requests/new"),
                                           resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "merge_request[source_branch]", value: branch)]
                + (base.map { [URLQueryItem(name: "merge_request[target_branch]", value: $0)] } ?? [])
            return components.url!
        }
    }

    /// The ref to fetch a pull request's head from, even when it comes from a fork.
    public func fetchRef(forRequest number: Int) -> String {
        switch provider {
        case .github: "pull/\(number)/head"
        case .gitlab: "merge-requests/\(number)/head"
        }
    }
}
