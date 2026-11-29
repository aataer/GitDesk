import Foundation
import Testing
@testable import GitCore

struct HostingRepositoryTests {
    @Test(arguments: [
        ("https://github.com/apple/swift.git", HostingRepository.Provider.github, "github.com", "apple", "swift"),
        ("git@github.com:apple/swift.git", .github, "github.com", "apple", "swift"),
        ("ssh://git@github.com/apple/swift", .github, "github.com", "apple", "swift"),
        ("https://gitlab.com/group/sub/project.git", .gitlab, "gitlab.com", "group/sub", "project"),
        ("git@gitlab.example.com:team/app.git", .gitlab, "gitlab.example.com", "team", "app"),
        ("https://github.mycorp.com/team/app", .github, "github.mycorp.com", "team", "app"),
    ] as [(String, HostingRepository.Provider, String, String, String)])
    func parsesRemoteURLs(url: String, provider: HostingRepository.Provider, host: String, namespace: String, name: String) throws {
        let repository = try #require(HostingRepository(remoteURL: url))
        #expect(repository.provider == provider)
        #expect(repository.host == host)
        #expect(repository.namespace == namespace)
        #expect(repository.name == name)
    }

    @Test func rejectsUnknownHosts() {
        #expect(HostingRepository(remoteURL: "https://bitbucket.org/a/b.git") == nil)
        #expect(HostingRepository(remoteURL: "/local/path/repo") == nil)
    }

    @Test func buildsWebAndAPIURLs() throws {
        let github = try #require(HostingRepository(remoteURL: "git@github.com:apple/swift.git"))
        #expect(github.apiBaseURL.absoluteString == "https://api.github.com")
        #expect(github.commitURL("abc").absoluteString == "https://github.com/apple/swift/commit/abc")
        #expect(github.newRequestURL(branch: "feature", base: "main").absoluteString
                == "https://github.com/apple/swift/compare/main...feature?expand=1")
        let enterprise = try #require(HostingRepository(remoteURL: "https://github.mycorp.com/t/a"))
        #expect(enterprise.apiBaseURL.absoluteString == "https://github.mycorp.com/api/v3")

        let gitlab = try #require(HostingRepository(remoteURL: "https://gitlab.com/g/p.git"))
        #expect(gitlab.apiBaseURL.absoluteString == "https://gitlab.com/api/v4")
        #expect(gitlab.commitURL("abc").absoluteString == "https://gitlab.com/g/p/-/commit/abc")
        #expect(gitlab.fetchRef(forRequest: 7) == "merge-requests/7/head")
    }
}

struct HostingDecodingTests {
    @Test func decodesGitHubPullRequests() throws {
        let json = """
        [{"number": 12, "title": "Add login", "user": {"login": "ada"}, "draft": true,
          "head": {"ref": "feature/login", "repo": {"full_name": "fork/swift"}},
          "base": {"ref": "main", "repo": {"full_name": "apple/swift"}},
          "html_url": "https://github.com/apple/swift/pull/12", "updated_at": "2026-11-20T10:00:00Z"}]
        """
        let pulls = try HostingClient.decodeGitHubPullRequests(Data(json.utf8), baseRepository: "apple/swift")
        let pull = try #require(pulls.first)
        #expect(pull.number == 12)
        #expect(pull.author == "ada")
        #expect(pull.headBranch == "feature/login")
        #expect(pull.isDraft)
        #expect(pull.isFromFork)
    }

    @Test func decodesGitLabMergeRequests() throws {
        let json = """
        [{"iid": 3, "title": "Draft: Fix crash", "author": {"username": "bob"}, "source_branch": "fix",
          "target_branch": "main", "draft": true, "web_url": "https://gitlab.com/g/p/-/merge_requests/3",
          "updated_at": "2026-11-20T10:00:00.123Z", "source_project_id": 1, "target_project_id": 1}]
        """
        let requests = try HostingClient.decodeGitLabMergeRequests(Data(json.utf8))
        let request = try #require(requests.first)
        #expect(request.number == 3)
        #expect(request.author == "bob")
        #expect(request.isDraft)
        #expect(request.isFromFork == false)
    }
}

struct HostingCredentialsTests {
    @Test func savesReadsAndRemovesTokensThroughGit() async throws {
        let store = URL.temporaryDirectory.appending(path: "creds-\(UUID().uuidString)")
        // Isolated store instead of the user's Keychain.
        let credentials = try HostingCredentials(extraArguments: [
            "-c", "credential.helper=", "-c", "credential.helper=store --file=\(store.path(percentEncoded: false))",
        ])
        #expect(await credentials.token(for: "example.test") == nil)
        try await credentials.save(token: "secret-token", username: "ada", for: "example.test")
        #expect(await credentials.token(for: "example.test") == "secret-token")
        try await credentials.remove(for: "example.test")
        #expect(await credentials.token(for: "example.test") == nil)
    }
}
