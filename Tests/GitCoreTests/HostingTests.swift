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
        ("https://ada@bitbucket.org/team/app.git", .bitbucket, "bitbucket.org", "team", "app"),
        ("git@bitbucket.org:team/app.git", .bitbucket, "bitbucket.org", "team", "app"),
        ("https://org@dev.azure.com/org/My%20Project/_git/app", .azureDevOps, "dev.azure.com", "org/My Project", "app"),
        ("git@ssh.dev.azure.com:v3/org/proj/app", .azureDevOps, "dev.azure.com", "org/proj", "app"),
        ("https://org.visualstudio.com/DefaultCollection/proj/_git/app", .azureDevOps, "dev.azure.com", "org/proj", "app"),
        ("org@vs-ssh.visualstudio.com:v3/org/proj/app", .azureDevOps, "dev.azure.com", "org/proj", "app"),
    ] as [(String, HostingRepository.Provider, String, String, String)])
    func parsesRemoteURLs(url: String, provider: HostingRepository.Provider, host: String, namespace: String, name: String) throws {
        let repository = try #require(HostingRepository(remoteURL: url))
        #expect(repository.provider == provider)
        #expect(repository.host == host)
        #expect(repository.namespace == namespace)
        #expect(repository.name == name)
    }

    @Test func rejectsUnknownHostsAndOddRemotes() {
        #expect(HostingRepository(remoteURL: "https://example.com/a/b.git") == nil)
        #expect(HostingRepository(remoteURL: "/local/path/repo") == nil)
        // A remote URL comes from the repository's config: it must not smuggle extra lines into
        // credential lookups or change where API requests go.
        #expect(HostingRepository(remoteURL: "git@evil.example\nhost=github.com:a/b.git") == nil)
        #expect(HostingRepository(remoteURL: "git@github.com/x:a/b.git") == nil)
        #expect(HostingRepository(remoteURL: "https://github.com/a/../b") == nil)
        #expect(HostingRepository(remoteURL: "https://dev.azure.com/org/proj/app") == nil)
    }

    @Test func buildsWebAndAPIURLs() throws {
        let github = try #require(HostingRepository(remoteURL: "git@github.com:apple/swift.git"))
        #expect(github.apiRootURL.absoluteString == "https://api.github.com")
        #expect(github.repositoryAPIPath == "repos/apple/swift")
        #expect(github.commitURL("abc").absoluteString == "https://github.com/apple/swift/commit/abc")
        #expect(github.newRequestURL(branch: "feature", base: "main").absoluteString
                == "https://github.com/apple/swift/compare/main...feature?expand=1")
        let enterprise = try #require(HostingRepository(remoteURL: "https://github.mycorp.com/t/a"))
        #expect(enterprise.apiRootURL.absoluteString == "https://github.mycorp.com/api/v3")

        let gitlab = try #require(HostingRepository(remoteURL: "https://gitlab.com/g/sub/p.git"))
        #expect(gitlab.apiRootURL.absoluteString == "https://gitlab.com/api/v4")
        #expect(gitlab.repositoryAPIPath == "projects/g%2Fsub%2Fp")
        #expect(gitlab.commitURL("abc").absoluteString == "https://gitlab.com/g/sub/p/-/commit/abc")
        #expect(gitlab.fetchRef(forRequest: 7) == "merge-requests/7/head")

        let bitbucket = try #require(HostingRepository(remoteURL: "git@bitbucket.org:team/app.git"))
        #expect(bitbucket.apiRootURL.absoluteString == "https://api.bitbucket.org/2.0")
        #expect(bitbucket.repositoryAPIPath == "repositories/team/app")
        #expect(bitbucket.credentialHosts == ["api.bitbucket.org", "bitbucket.org"])
        #expect(bitbucket.fetchRef(forRequest: 1) == nil)

        let azure = try #require(HostingRepository(remoteURL: "https://dev.azure.com/org/My%20Project/_git/app"))
        #expect(azure.webURL.absoluteString == "https://dev.azure.com/org/My%20Project/_git/app")
        #expect(azure.apiRootURL.absoluteString == "https://dev.azure.com/org")
        #expect(azure.repositoryAPIPath == "My%20Project/_apis/git/repositories/app")
        #expect(azure.newRequestURL(branch: "f", base: "main").absoluteString
                == "https://dev.azure.com/org/My%20Project/_git/app/pullrequestcreate?sourceRef=f&targetRef=main")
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

struct HostingReviewDecodingTests {
    @Test func decodesGitHubStatusesAndCheckRuns() throws {
        let statuses = """
        {"state": "pending", "statuses": [{"context": "ci/lint", "state": "success", "description": "ok",
          "target_url": "javascript:alert(1)"}]}
        """
        let runs = """
        {"check_runs": [{"name": "build", "status": "completed", "conclusion": "failure",
          "html_url": "https://github.com/a/b/runs/1", "output": {"title": "2 errors"}},
          {"name": "test", "status": "in_progress", "conclusion": null, "html_url": null, "output": null}]}
        """
        let status = try HostingClient.decodeGitHubStatus(Data(statuses.utf8), checkRuns: Data(runs.utf8))
        #expect(status.overall == .failure)
        #expect(status.checks.map(\.name) == ["build", "test", "ci/lint"]) // failures first
        #expect(status.checks.last?.url == nil) // only https links survive
        #expect(status.checks.first?.detail == "2 errors")
    }

    @Test func decodesGitHubConversation() throws {
        let issue = #"[{"id": 1, "user": {"login": "ada"}, "body": "Looks good", "created_at": "2026-11-20T10:00:00Z"}]"#
        let line = #"[{"id": 2, "user": {"login": "bob"}, "body": "Typo", "created_at": "2026-11-20T11:00:00Z", "path": "a.swift", "line": 3}]"#
        let reviews = #"""
        [{"id": 3, "user": {"login": "bob"}, "body": "", "state": "COMMENTED", "submitted_at": "2026-11-20T11:00:00Z"},
         {"id": 4, "user": {"login": "cy"}, "body": "Ship it", "state": "APPROVED", "submitted_at": "2026-11-20T12:00:00Z"},
         {"id": 5, "user": {"login": "dee"}, "body": "", "state": "PENDING", "submitted_at": null}]
        """#
        let items = try HostingClient.decodeGitHubConversation(issueComments: Data(issue.utf8), reviews: Data(reviews.utf8),
                                                                lineComments: Data(line.utf8))
        #expect(items.map(\.id).sorted() == ["c1", "l2", "r4"])
        #expect(items.first { $0.id == "r4" }?.kind == .approved)
        #expect(items.first { $0.id == "l2" }?.filePath == "a.swift")
    }

    @Test func decodesGitLabBitbucketAndAzure() throws {
        let gitlab = #"[{"name": "test", "status": "running", "target_url": "https://gitlab.com/j/1"}, {"name": "lint", "status": "success"}]"#
        #expect(try HostingClient.decodeGitLabStatus(Data(gitlab.utf8)).overall == .pending)

        let notes = #"""
        [{"id": 1, "body": "approved this merge request", "author": {"username": "ada"}, "created_at": "2026-11-20T10:00:00.000Z", "system": true},
         {"id": 2, "body": "added 1 commit", "author": {"username": "ada"}, "created_at": "2026-11-20T10:00:00.000Z", "system": true},
         {"id": 3, "body": "Nice", "author": {"username": "bob"}, "created_at": "2026-11-20T10:00:00.000Z", "system": false}]
        """#
        #expect(try HostingClient.decodeGitLabNotes(Data(notes.utf8)).map(\.kind) == [.approved, .comment])

        let pulls = #"""
        {"values": [{"id": 9, "title": "Fix", "author": {"display_name": "Ada"}, "draft": false,
          "source": {"branch": {"name": "fix"}, "repository": {"full_name": "team/app"}, "commit": {"hash": "abc123"}},
          "destination": {"branch": {"name": "main"}, "repository": {"full_name": "team/app"}},
          "links": {"html": {"href": "https://bitbucket.org/team/app/pull-requests/9"}},
          "updated_on": "2026-11-20T10:00:00.123456+00:00"}]}
        """#
        let pull = try #require(try HostingClient.decodeBitbucketPullRequests(Data(pulls.utf8), baseRepository: "team/app").first)
        #expect(pull.number == 9 && pull.headSHA == "abc123" && !pull.isFromFork)
        let bitbucketStatus = #"{"values": [{"key": "b", "name": "Build", "state": "SUCCESSFUL", "url": "https://ci/1"}]}"#
        #expect(try HostingClient.decodeBitbucketStatus(Data(bitbucketStatus.utf8)).overall == .success)

        let azure = #"""
        {"value": [{"pullRequestId": 4, "title": "Feature", "createdBy": {"displayName": "Ada"},
          "sourceRefName": "refs/heads/feature/x", "targetRefName": "refs/heads/main", "isDraft": true,
          "creationDate": "2026-11-20T10:00:00.1234567Z", "lastMergeSourceCommit": {"commitId": "def"}}]}
        """#
        let web = URL(string: "https://dev.azure.com/org/proj/_git/app")!
        let azurePull = try #require(try HostingClient.decodeAzurePullRequests(Data(azure.utf8), webURL: web).first)
        #expect(azurePull.headBranch == "feature/x" && azurePull.isDraft)
        #expect(azurePull.webURL.absoluteString == "https://dev.azure.com/org/proj/_git/app/pullrequest/4")
        let azureStatus = #"""
        {"value": [{"state": "failed", "context": {"name": "build", "genre": "ci"}},
                   {"state": "succeeded", "context": {"name": "build", "genre": "ci"}}]}
        """#
        let decoded = try HostingClient.decodeAzureStatus(Data(azureStatus.utf8))
        #expect(decoded.checks.count == 1 && decoded.overall == .failure) // newest per context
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

    @Test func refusesLineBreaksThatWouldInjectCredentialFields() async throws {
        let credentials = try HostingCredentials(extraArguments: ["-c", "credential.helper="])
        await #expect(throws: HostingCredentialError.invalidCharacters) {
            try await credentials.save(token: "t\nhost=evil.example", username: "ada", for: "example.test")
        }
        #expect(await credentials.credential(for: "example.test\nhost=evil.example") == nil)
    }
}
