import Foundation
import GitCore
import Observation

/// Pull requests (merge requests on GitLab) of the repository's origin.
@Observable
final class PullRequestsModel {
    enum State: Equatable {
        case idle, loading
        case loaded([PullRequest])
        case failed(String, needsToken: Bool)
    }

    let hosting: HostingRepository
    private(set) var state: State = .idle
    private(set) var isAuthenticated = false
    private(set) var defaultBranch: String?
    var selectedRequestID: PullRequest.ID? {
        didSet { if selectedRequestID != oldValue { updateDetail() } }
    }
    private(set) var detail: PullRequestDetailModel?
    /// CI status of commits shown in History, by SHA.
    private(set) var commitStatuses: [String: CIStatus] = [:]

    init(hosting: HostingRepository) {
        self.hosting = hosting
    }

    var openCount: Int {
        if case .loaded(let requests) = state { requests.count } else { 0 }
    }

    var requests: [PullRequest] {
        if case .loaded(let requests) = state { requests } else { [] }
    }

    @ObservationIgnored private var cachedCredential: (value: HostingCredential?, time: ContinuousClock.Instant)?

    /// A client with the credential git already has for this host (if any). The lookup runs git, so
    /// it's reused for a few seconds (selecting commits in History asks often).
    func makeClient(refreshingCredential: Bool = false) async -> HostingClient {
        let credential: HostingCredential?
        if !refreshingCredential, let cachedCredential, ContinuousClock.now - cachedCredential.time < .seconds(30) {
            credential = cachedCredential.value
        } else {
            credential = await (try? HostingCredentials())?.credential(forAnyOf: hosting.credentialHosts)
            cachedCredential = (credential, .now)
        }
        isAuthenticated = credential != nil
        return HostingClient(repository: hosting, credential: credential)
    }

    func load() async {
        if state != .loading, case .loaded = state {} else { state = .loading }
        let client = await makeClient(refreshingCredential: true)
        do {
            async let requests = client.openPullRequests()
            async let branch = try? client.defaultBranch()
            let (loaded, base) = try await (requests, branch)
            state = .loaded(loaded.sorted { $0.updatedAt > $1.updatedAt })
            defaultBranch = base
            updateDetail()
        } catch is CancellationError {
        } catch let error as HostingError {
            let needsToken = error == .unauthorized || error == .notFound || error == .rateLimited
            state = .failed(error.localizedDescription, needsToken: needsToken && !client.isAuthenticated)
        } catch {
            state = .failed(error.localizedDescription, needsToken: false)
        }
    }

    func create(_ request: NewPullRequest) async throws -> PullRequest {
        let created = try await makeClient().createPullRequest(request)
        await load()
        return created
    }

    private func updateDetail() {
        guard let id = selectedRequestID, let request = requests.first(where: { $0.id == id }) else {
            if selectedRequestID == nil || state != .loading { detail = nil }
            return
        }
        if detail?.request == request { return }
        detail = PullRequestDetailModel(request: request, owner: self)
    }

    // MARK: Commit checks

    /// Loads a commit's CI status. Without a saved account this only happens when `force` is set
    /// (the user asked), so browsing history doesn't send requests on its own.
    func loadStatus(for sha: String, force: Bool) async throws -> CIStatus? {
        if let cached = commitStatuses[sha] { return cached }
        let client = await makeClient()
        guard client.isAuthenticated || force else { return nil }
        let status = try await client.ciStatus(for: sha)
        commitStatuses[sha] = status
        return status
    }
}

/// One pull request's checks, conversation and changed files.
@Observable
final class PullRequestDetailModel {
    enum Loadable<Value: Equatable>: Equatable {
        case idle, loading, loaded(Value), failed(String)

        var value: Value? { if case .loaded(let value) = self { value } else { nil } }
    }

    struct Files: Equatable {
        let base: String
        let head: String
        let changes: [FileChange]
    }

    let request: PullRequest
    @ObservationIgnored private weak var owner: PullRequestsModel?
    private(set) var checks: Loadable<CIStatus> = .idle
    private(set) var conversation: Loadable<[PullRequestComment]> = .idle
    private(set) var files: Loadable<Files> = .idle
    var selectedFileID: FileChange.ID?
    private(set) var fileDiff: Loadable<FileDiff> = .idle
    var draft = ""
    private(set) var isSubmitting = false
    var submitError: String?

    init(request: PullRequest, owner: PullRequestsModel) {
        self.request = request
        self.owner = owner
    }

    var hosting: HostingRepository? { owner?.hosting }
    var isAuthenticated: Bool { owner?.isAuthenticated ?? false }

    var hasSubmitError: Bool {
        get { submitError != nil }
        set { if !newValue { submitError = nil } }
    }

    func load() async {
        guard let owner else { return }
        let client = await owner.makeClient()
        if checks.value == nil { checks = .loading }
        if conversation.value == nil { conversation = .loading }
        async let status: Void = loadChecks(client)
        async let comments: Void = loadConversation(client)
        _ = await (status, comments)
    }

    private func loadChecks(_ client: HostingClient) async {
        guard let sha = request.headSHA else {
            checks = .loaded(CIStatus(checks: []))
            return
        }
        do { checks = .loaded(try await client.ciStatus(for: sha)) }
        catch is CancellationError {}
        catch { checks = .failed(error.localizedDescription) }
    }

    private func loadConversation(_ client: HostingClient) async {
        do { conversation = .loaded(try await client.conversation(for: request)) }
        catch is CancellationError {}
        catch { conversation = .failed(error.localizedDescription) }
    }

    func submit(_ verdict: ReviewVerdict) async {
        guard let owner, !isSubmitting else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            try await owner.makeClient().submitReview(verdict, body: draft, for: request)
            draft = ""
            await loadConversation(owner.makeClient())
        } catch {
            submitError = error.localizedDescription
        }
    }

    /// Fetches the pull request's commits from origin and lists what it changes.
    func loadFiles(in repository: Repository) async {
        guard let hosting = owner?.hosting else { return }
        files = .loading
        do {
            let (base, head) = try await repository.fetchForReview(request, from: hosting)
            let changes = try await repository.changedFiles(from: base, to: head)
            files = .loaded(Files(base: base, head: head, changes: changes))
            if selectedFileID == nil { selectedFileID = changes.first?.id }
        } catch is CancellationError {
            files = .idle
        } catch {
            files = .failed(error.localizedDescription)
        }
    }

    func loadSelectedFileDiff(in repository: Repository) async {
        guard let files = files.value, let id = selectedFileID,
              let file = files.changes.first(where: { $0.id == id }) else {
            fileDiff = .idle
            return
        }
        if fileDiff.value?.path != file.path { fileDiff = .loading }
        do { fileDiff = .loaded(try await repository.diff(from: files.base, to: files.head, file: file)) }
        catch is CancellationError {}
        catch { fileDiff = .failed(error.localizedDescription) }
    }
}
