import Foundation
import GitCore
import Observation

/// Pull requests (GitHub) / merge requests (GitLab) of the repository's origin.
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

    init(hosting: HostingRepository) {
        self.hosting = hosting
    }

    var openCount: Int {
        if case .loaded(let requests) = state { requests.count } else { 0 }
    }

    /// A client with the token git already has for this host (if any).
    func makeClient() async -> HostingClient {
        let token = await (try? HostingCredentials())?.token(for: hosting.host)
        isAuthenticated = token != nil
        return HostingClient(repository: hosting, token: token)
    }

    func load() async {
        if state != .loading, case .loaded = state {} else { state = .loading }
        let client = await makeClient()
        do {
            async let requests = client.openPullRequests()
            async let branch = try? client.defaultBranch()
            let (loaded, base) = try await (requests, branch)
            state = .loaded(loaded.sorted { $0.updatedAt > $1.updatedAt })
            defaultBranch = base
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
}
