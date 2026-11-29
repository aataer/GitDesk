import Foundation

// Provider-specific requests and response shapes. Decoding is static where tests feed fixtures.

// MARK: - GitHub

extension HostingClient {
    struct GitHubPull: Decodable {
        struct User: Decodable { let login: String }
        struct Ref: Decodable {
            struct Repo: Decodable { let fullName: String }
            let ref: String
            let sha: String?
            let repo: Repo?
        }
        let number: Int
        let title: String
        let body: String?
        let user: User?
        let head: Ref
        let base: Ref
        let draft: Bool?
        let htmlUrl: URL
        let updatedAt: Date
    }

    private var gitHubPath: String { repository.repositoryAPIPath }

    func gitHubPullRequests() async throws -> [PullRequest] {
        let data = try await get("\(gitHubPath)/pulls", query: ["state": "open", "per_page": "50"])
        return try Self.decodeGitHubPullRequests(data, baseRepository: repository.fullName)
    }

    func createGitHubPullRequest(_ request: NewPullRequest) async throws -> PullRequest {
        let body: [String: any Sendable] = ["title": request.title, "body": request.body, "head": request.headBranch,
                                            "base": request.baseBranch, "draft": request.isDraft]
        let data = try await send("POST", "\(gitHubPath)/pulls", json: body)
        return try Self.decodeGitHubPullRequest(data, baseRepository: repository.fullName)
    }

    static func convert(_ pull: GitHubPull, baseRepository: String) -> PullRequest {
        PullRequest(number: pull.number, title: pull.title, author: pull.user?.login ?? "",
                    headBranch: pull.head.ref, baseBranch: pull.base.ref, isDraft: pull.draft ?? false,
                    webURL: pull.htmlUrl, updatedAt: pull.updatedAt,
                    isFromFork: pull.head.repo?.fullName.lowercased() != baseRepository.lowercased(),
                    headSHA: pull.head.sha, body: pull.body ?? "")
    }

    static func decodeGitHubPullRequests(_ data: Data, baseRepository: String) throws -> [PullRequest] {
        try decoder().decode([GitHubPull].self, from: data).map { convert($0, baseRepository: baseRepository) }
    }

    static func decodeGitHubPullRequest(_ data: Data, baseRepository: String) throws -> PullRequest {
        convert(try decoder().decode(GitHubPull.self, from: data), baseRepository: baseRepository)
    }

    // Status API (older integrations) + Checks API (GitHub Actions and apps).
    func gitHubStatus(_ sha: String) async throws -> CIStatus {
        async let statusData = get("\(gitHubPath)/commits/\(sha)/status", query: ["per_page": "100"])
        // Fine-grained tokens may lack the Checks permission: statuses alone still help.
        async let checksData = try? get("\(gitHubPath)/commits/\(sha)/check-runs", query: ["per_page": "100"])
        return try Self.decodeGitHubStatus(await statusData, checkRuns: await checksData)
    }

    static func decodeGitHubStatus(_ data: Data, checkRuns: Data?) throws -> CIStatus {
        struct Combined: Decodable {
            struct Status: Decodable { let context: String; let state: String; let description: String?; let targetUrl: String? }
            let statuses: [Status]
        }
        struct Runs: Decodable {
            struct Run: Decodable {
                struct Output: Decodable { let title: String? }
                let name: String; let status: String; let conclusion: String?; let htmlUrl: String?; let output: Output?
            }
            let checkRuns: [Run]
        }
        var checks = try decoder().decode(Combined.self, from: data).statuses.map { status in
            Check(name: status.context, state: status.state == "success" ? .success
                    : status.state == "pending" ? .pending : .failure,
                  detail: status.description, url: webLink(status.targetUrl))
        }
        if let checkRuns, let runs = try? decoder().decode(Runs.self, from: checkRuns) {
            checks += runs.checkRuns.map { run in
                let state: CheckState = switch (run.status, run.conclusion) {
                case ("completed", "success"): .success
                case ("completed", "failure"), ("completed", "timed_out"), ("completed", "action_required"),
                     ("completed", "startup_failure"): .failure
                case ("completed", _): .neutral
                default: .pending
                }
                return Check(name: run.name, state: state, detail: run.output?.title, url: webLink(run.htmlUrl))
            }
        }
        return CIStatus(checks: checks)
    }

    func gitHubConversation(_ number: Int) async throws -> [PullRequestComment] {
        async let issueComments = get("\(gitHubPath)/issues/\(number)/comments", query: ["per_page": "100"])
        async let reviews = get("\(gitHubPath)/pulls/\(number)/reviews", query: ["per_page": "100"])
        async let lineComments = get("\(gitHubPath)/pulls/\(number)/comments", query: ["per_page": "100"])
        return try await Self.decodeGitHubConversation(issueComments: issueComments, reviews: reviews,
                                                        lineComments: lineComments)
    }

    static func decodeGitHubConversation(issueComments: Data, reviews: Data, lineComments: Data) throws
        -> [PullRequestComment] {
        struct User: Decodable { let login: String }
        struct Comment: Decodable {
            let id: Int; let user: User?; let body: String?; let createdAt: Date; let path: String?; let line: Int?
        }
        struct Review: Decodable { let id: Int; let user: User?; let body: String?; let state: String; let submittedAt: Date? }

        let decoder = decoder()
        var items = try decoder.decode([Comment].self, from: issueComments).map {
            PullRequestComment(id: "c\($0.id)", author: $0.user?.login ?? "", body: $0.body ?? "", date: $0.createdAt)
        }
        items += try decoder.decode([Comment].self, from: lineComments).map {
            PullRequestComment(id: "l\($0.id)", author: $0.user?.login ?? "", body: $0.body ?? "", date: $0.createdAt,
                               filePath: $0.path, line: $0.line)
        }
        for review in try decoder.decode([Review].self, from: reviews) {
            let kind: PullRequestComment.Kind
            switch review.state {
            case "APPROVED": kind = .approved
            case "CHANGES_REQUESTED": kind = .changesRequested
            case "COMMENTED":
                // Wrapper of line comments, already listed.
                guard let body = review.body, !body.isEmpty else { continue }
                kind = .reviewed
            default: continue // PENDING (someone's unsent draft), DISMISSED
            }
            items.append(PullRequestComment(id: "r\(review.id)", author: review.user?.login ?? "",
                                            body: review.body ?? "", date: review.submittedAt, kind: kind))
        }
        return items
    }

    func addGitHubComment(_ body: String, to number: Int) async throws {
        _ = try await send("POST", "\(gitHubPath)/issues/\(number)/comments", json: ["body": body])
    }

    func submitGitHubReview(_ verdict: ReviewVerdict, body: String, number: Int) async throws {
        var json: [String: any Sendable] = ["event": verdict == .approve ? "APPROVE" : "REQUEST_CHANGES"]
        if !body.isEmpty { json["body"] = body }
        _ = try await send("POST", "\(gitHubPath)/pulls/\(number)/reviews", json: json)
    }
}

// MARK: - GitLab

extension HostingClient {
    struct GitLabMergeRequest: Decodable {
        struct Author: Decodable { let username: String }
        let iid: Int
        let title: String
        let description: String?
        let author: Author?
        let sourceBranch: String
        let targetBranch: String
        let draft: Bool?
        let workInProgress: Bool?
        let webUrl: URL
        let updatedAt: Date
        let sourceProjectId: Int?
        let targetProjectId: Int?
        let sha: String?
    }

    private var gitLabPath: String { repository.repositoryAPIPath }

    func gitLabMergeRequests() async throws -> [PullRequest] {
        let data = try await get("\(gitLabPath)/merge_requests", query: ["state": "opened", "per_page": "50"])
        return try Self.decodeGitLabMergeRequests(data)
    }

    func createGitLabMergeRequest(_ request: NewPullRequest) async throws -> PullRequest {
        let title = request.isDraft ? "Draft: \(request.title)" : request.title
        let body: [String: any Sendable] = ["title": title, "description": request.body,
                                            "source_branch": request.headBranch, "target_branch": request.baseBranch]
        let data = try await send("POST", "\(gitLabPath)/merge_requests", json: body)
        return try Self.decodeGitLabMergeRequest(data)
    }

    static func convert(_ request: GitLabMergeRequest) -> PullRequest {
        PullRequest(number: request.iid, title: request.title, author: request.author?.username ?? "",
                    headBranch: request.sourceBranch, baseBranch: request.targetBranch,
                    isDraft: request.draft ?? request.workInProgress ?? false, webURL: request.webUrl,
                    updatedAt: request.updatedAt,
                    isFromFork: request.sourceProjectId != nil && request.sourceProjectId != request.targetProjectId,
                    headSHA: request.sha, body: request.description ?? "")
    }

    static func decodeGitLabMergeRequests(_ data: Data) throws -> [PullRequest] {
        try decoder().decode([GitLabMergeRequest].self, from: data).map(convert)
    }

    static func decodeGitLabMergeRequest(_ data: Data) throws -> PullRequest {
        convert(try decoder().decode(GitLabMergeRequest.self, from: data))
    }

    func gitLabStatus(_ sha: String) async throws -> CIStatus {
        try Self.decodeGitLabStatus(await get("\(gitLabPath)/repository/commits/\(sha)/statuses",
                                              query: ["per_page": "100"]))
    }

    static func decodeGitLabStatus(_ data: Data) throws -> CIStatus {
        struct Status: Decodable { let name: String; let status: String; let targetUrl: String?; let description: String? }
        return CIStatus(checks: try decoder().decode([Status].self, from: data).map { status in
            let state: CheckState = switch status.status {
            case "success": .success
            case "failed": .failure
            case "canceled", "skipped", "manual": .neutral
            default: .pending
            }
            return Check(name: status.name, state: state, detail: status.description, url: webLink(status.targetUrl))
        })
    }

    func gitLabConversation(_ number: Int) async throws -> [PullRequestComment] {
        try Self.decodeGitLabNotes(await get("\(gitLabPath)/merge_requests/\(number)/notes",
                                             query: ["sort": "asc", "order_by": "created_at", "per_page": "100"]))
    }

    static func decodeGitLabNotes(_ data: Data) throws -> [PullRequestComment] {
        struct Note: Decodable {
            struct Author: Decodable { let username: String }
            struct Position: Decodable { let newPath: String?; let newLine: Int? }
            let id: Int; let body: String; let author: Author?; let createdAt: Date; let system: Bool?
            let position: Position?
        }
        return try decoder().decode([Note].self, from: data).compactMap { note in
            var kind = PullRequestComment.Kind.comment
            if note.system == true {
                // System notes describe events; approvals are the ones a reviewer cares about.
                guard note.body.hasPrefix("approved this merge request") else { return nil }
                kind = .approved
            }
            return PullRequestComment(id: "n\(note.id)", author: note.author?.username ?? "",
                                      body: kind == .approved ? "" : note.body, date: note.createdAt, kind: kind,
                                      filePath: note.position?.newPath, line: note.position?.newLine)
        }
    }

    func addGitLabNote(_ body: String, to number: Int) async throws {
        _ = try await send("POST", "\(gitLabPath)/merge_requests/\(number)/notes", json: ["body": body])
    }
}

// MARK: - Bitbucket Cloud

extension HostingClient {
    struct BitbucketPull: Decodable {
        struct User: Decodable { let displayName: String?; let nickname: String? }
        struct Endpoint: Decodable {
            struct Branch: Decodable { let name: String }
            struct Repo: Decodable { let fullName: String }
            struct Commit: Decodable { let hash: String }
            let branch: Branch
            let repository: Repo?
            let commit: Commit?
        }
        struct Links: Decodable {
            struct Link: Decodable { let href: URL }
            let html: Link
        }
        let id: Int
        let title: String
        let description: String?
        let author: User?
        let source: Endpoint
        let destination: Endpoint
        let draft: Bool?
        let links: Links
        let updatedOn: Date
    }

    struct BitbucketPage<Item: Decodable>: Decodable { let values: [Item] }
    struct BitbucketRepository: Decodable {
        struct Branch: Decodable { let name: String }
        let mainbranch: Branch
    }
    struct BitbucketUser: Decodable { let displayName: String?; let nickname: String? }

    private var bitbucketPath: String { repository.repositoryAPIPath }

    func bitbucketPullRequests() async throws -> [PullRequest] {
        let data = try await get("\(bitbucketPath)/pullrequests", query: ["state": "OPEN", "pagelen": "50"])
        return try Self.decodeBitbucketPullRequests(data, baseRepository: repository.fullName)
    }

    func createBitbucketPullRequest(_ request: NewPullRequest) async throws -> PullRequest {
        let body: [String: any Sendable] = [
            "title": request.title, "description": request.body, "draft": request.isDraft,
            "source": ["branch": ["name": request.headBranch]],
            "destination": ["branch": ["name": request.baseBranch]],
        ]
        let data = try await send("POST", "\(bitbucketPath)/pullrequests", json: body)
        return Self.convert(try decode(BitbucketPull.self, from: data), baseRepository: repository.fullName)
    }

    static func convert(_ pull: BitbucketPull, baseRepository: String) -> PullRequest {
        let sourceRepository = pull.source.repository?.fullName.lowercased()
        return PullRequest(number: pull.id, title: pull.title,
                           author: pull.author?.displayName ?? pull.author?.nickname ?? "",
                           headBranch: pull.source.branch.name, baseBranch: pull.destination.branch.name,
                           isDraft: pull.draft ?? false, webURL: pull.links.html.href, updatedAt: pull.updatedOn,
                           isFromFork: sourceRepository != nil && sourceRepository != baseRepository.lowercased(),
                           headSHA: pull.source.commit?.hash, body: pull.description ?? "")
    }

    static func decodeBitbucketPullRequests(_ data: Data, baseRepository: String) throws -> [PullRequest] {
        try decoder().decode(BitbucketPage<BitbucketPull>.self, from: data).values
            .map { convert($0, baseRepository: baseRepository) }
    }

    func bitbucketStatus(_ sha: String) async throws -> CIStatus {
        try Self.decodeBitbucketStatus(await get("\(bitbucketPath)/commit/\(sha)/statuses", query: ["pagelen": "100"]))
    }

    static func decodeBitbucketStatus(_ data: Data) throws -> CIStatus {
        struct Status: Decodable { let key: String; let name: String?; let state: String; let url: String?; let description: String? }
        return CIStatus(checks: try decoder().decode(BitbucketPage<Status>.self, from: data).values.map { status in
            let state: CheckState = switch status.state {
            case "SUCCESSFUL": .success
            case "FAILED": .failure
            case "STOPPED": .neutral
            default: .pending
            }
            return Check(name: status.name ?? status.key, state: state, detail: status.description,
                         url: webLink(status.url))
        })
    }

    func bitbucketConversation(_ number: Int) async throws -> [PullRequestComment] {
        async let comments = get("\(bitbucketPath)/pullrequests/\(number)/comments", query: ["pagelen": "100"])
        async let activity = try? get("\(bitbucketPath)/pullrequests/\(number)/activity", query: ["pagelen": "50"])
        return try await Self.decodeBitbucketConversation(comments: comments, activity: activity)
    }

    static func decodeBitbucketConversation(comments: Data, activity: Data?) throws -> [PullRequestComment] {
        struct Comment: Decodable {
            struct Content: Decodable { let raw: String }
            struct Inline: Decodable { let path: String?; let to: Int? }
            let id: Int; let content: Content; let user: BitbucketUser?; let createdOn: Date; let deleted: Bool?
            let inline: Inline?
        }
        struct Activity: Decodable {
            struct Event: Decodable { let date: Date; let user: BitbucketUser? }
            let approval: Event?
            let changesRequested: Event?
        }
        let decoder = decoder()
        var items = try decoder.decode(BitbucketPage<Comment>.self, from: comments).values
            .filter { $0.deleted != true }
            .map {
                PullRequestComment(id: "c\($0.id)", author: $0.user?.displayName ?? "", body: $0.content.raw,
                                   date: $0.createdOn, filePath: $0.inline?.path, line: $0.inline?.to)
            }
        if let activity, let events = try? decoder.decode(BitbucketPage<Activity>.self, from: activity).values {
            for (index, event) in events.enumerated() {
                if let approval = event.approval {
                    items.append(PullRequestComment(id: "a\(index)", author: approval.user?.displayName ?? "",
                                                    body: "", date: approval.date, kind: .approved))
                } else if let request = event.changesRequested {
                    items.append(PullRequestComment(id: "x\(index)", author: request.user?.displayName ?? "",
                                                    body: "", date: request.date, kind: .changesRequested))
                }
            }
        }
        return items
    }

    func addBitbucketComment(_ body: String, to number: Int) async throws {
        _ = try await send("POST", "\(bitbucketPath)/pullrequests/\(number)/comments", json: ["content": ["raw": body]])
    }
}

// MARK: - Azure DevOps

extension HostingClient {
    struct AzurePull: Decodable {
        struct Identity: Decodable { let displayName: String?; let uniqueName: String? }
        struct Commit: Decodable { let commitId: String }
        struct Reviewer: Decodable { let displayName: String?; let vote: Int? }
        struct Fork: Decodable { let name: String? }
        let pullRequestId: Int
        let title: String
        let description: String?
        let createdBy: Identity?
        let sourceRefName: String
        let targetRefName: String
        let isDraft: Bool?
        let creationDate: Date
        let lastMergeSourceCommit: Commit?
        let forkSource: Fork?
        let reviewers: [Reviewer]?
    }

    struct AzureList<Item: Decodable>: Decodable { let value: [Item] }
    struct AzureRepository: Decodable { let defaultBranch: String }
    struct AzureConnection: Decodable {
        struct User: Decodable { let id: String; let providerDisplayName: String? }
        let authenticatedUser: User
    }

    private var azurePath: String { repository.repositoryAPIPath }

    func azurePullRequests() async throws -> [PullRequest] {
        let data = try await get("\(azurePath)/pullrequests", query: ["searchCriteria.status": "active", "$top": "50"])
        return try Self.decodeAzurePullRequests(data, webURL: repository.webURL)
    }

    func createAzurePullRequest(_ request: NewPullRequest) async throws -> PullRequest {
        let body: [String: any Sendable] = [
            "title": request.title, "description": request.body, "isDraft": request.isDraft,
            "sourceRefName": "refs/heads/\(request.headBranch)", "targetRefName": "refs/heads/\(request.baseBranch)",
        ]
        let data = try await send("POST", "\(azurePath)/pullrequests", json: body)
        return Self.convert(try decode(AzurePull.self, from: data), webURL: repository.webURL)
    }

    static func convert(_ pull: AzurePull, webURL: URL) -> PullRequest {
        PullRequest(number: pull.pullRequestId, title: pull.title,
                    author: pull.createdBy?.displayName ?? pull.createdBy?.uniqueName ?? "",
                    headBranch: shortBranch(pull.sourceRefName), baseBranch: shortBranch(pull.targetRefName),
                    isDraft: pull.isDraft ?? false,
                    webURL: webURL.appending(path: "pullrequest/\(pull.pullRequestId)"),
                    updatedAt: pull.creationDate, isFromFork: pull.forkSource != nil,
                    headSHA: pull.lastMergeSourceCommit?.commitId, body: pull.description ?? "")
    }

    static func decodeAzurePullRequests(_ data: Data, webURL: URL) throws -> [PullRequest] {
        try decoder().decode(AzureList<AzurePull>.self, from: data).value.map { convert($0, webURL: webURL) }
    }

    func azureConnection() async throws -> AzureConnection {
        try decode(AzureConnection.self, from: await get("_apis/connectionData", query: ["api-version": "7.1-preview"]))
    }

    func azureStatus(_ sha: String) async throws -> CIStatus {
        try Self.decodeAzureStatus(await get("\(azurePath)/commits/\(sha)/statuses"))
    }

    static func decodeAzureStatus(_ data: Data) throws -> CIStatus {
        struct Status: Decodable {
            struct Context: Decodable { let name: String; let genre: String? }
            let state: String; let description: String?; let context: Context; let targetUrl: String?
        }
        // Statuses are listed newest first, one per update: keep the latest per context.
        var seen = Set<String>()
        var checks: [Check] = []
        for status in try decoder().decode(AzureList<Status>.self, from: data).value {
            let name = [status.context.genre, status.context.name].compactMap { $0 }.joined(separator: "/")
            guard seen.insert(name).inserted else { continue }
            let state: CheckState = switch status.state {
            case "succeeded": .success
            case "failed", "error": .failure
            case "pending": .pending
            default: .neutral
            }
            checks.append(Check(name: name, state: state, detail: status.description, url: webLink(status.targetUrl)))
        }
        return CIStatus(checks: checks)
    }

    func azureConversation(_ number: Int) async throws -> [PullRequestComment] {
        async let threads = get("\(azurePath)/pullRequests/\(number)/threads")
        async let pull = try? get("\(azurePath)/pullrequests/\(number)")
        return try await Self.decodeAzureConversation(threads: threads, pull: pull)
    }

    static func decodeAzureConversation(threads: Data, pull: Data?) throws -> [PullRequestComment] {
        struct Thread: Decodable {
            struct Comment: Decodable {
                let id: Int; let content: String?; let author: AzurePull.Identity?; let publishedDate: Date?
                let commentType: String?; let isDeleted: Bool?
            }
            struct Context: Decodable {
                struct Position: Decodable { let line: Int }
                let filePath: String?; let rightFileStart: Position?
            }
            let id: Int; let comments: [Comment]; let threadContext: Context?; let isDeleted: Bool?
        }
        let decoder = decoder()
        var items: [PullRequestComment] = []
        for thread in try decoder.decode(AzureList<Thread>.self, from: threads).value where thread.isDeleted != true {
            for comment in thread.comments where comment.isDeleted != true && comment.commentType != "system" {
                guard let content = comment.content, !content.isEmpty else { continue }
                items.append(PullRequestComment(id: "t\(thread.id)-\(comment.id)",
                                                author: comment.author?.displayName ?? "", body: content,
                                                date: comment.publishedDate, filePath: thread.threadContext?.filePath,
                                                line: thread.threadContext?.rightFileStart?.line))
            }
        }
        // Votes have no date in the API: they are listed last.
        if let pull, let detail = try? decoder.decode(AzurePull.self, from: pull) {
            for (index, reviewer) in (detail.reviewers ?? []).enumerated() {
                let kind: PullRequestComment.Kind? = switch reviewer.vote ?? 0 {
                case 5, 10: .approved
                case -5, -10: .changesRequested
                default: nil
                }
                if let kind {
                    items.append(PullRequestComment(id: "v\(index)", author: reviewer.displayName ?? "", body: "",
                                                    date: nil, kind: kind))
                }
            }
        }
        return items
    }

    func addAzureComment(_ body: String, to number: Int) async throws {
        let json: [String: any Sendable] = [
            "comments": [["parentCommentId": 0, "content": body, "commentType": 1] as [String: any Sendable]],
            "status": 1,
        ]
        _ = try await send("POST", "\(azurePath)/pullRequests/\(number)/threads", json: json)
    }

    /// 10 = approve, -5 = waiting for author (Azure's "request changes").
    func voteOnAzurePullRequest(_ number: Int, vote: Int) async throws {
        let user = try await azureConnection().authenticatedUser.id
        guard user.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { throw HostingError.notFound }
        _ = try await send("PUT", "\(azurePath)/pullRequests/\(number)/reviewers/\(user)", json: ["vote": vote])
    }
}
