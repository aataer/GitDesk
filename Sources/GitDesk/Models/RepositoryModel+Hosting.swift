import AppKit
import GitCore

extension RepositoryModel {
    /// Reads origin's URL and sets up pull requests when it's GitHub, GitLab, Bitbucket or Azure DevOps.
    func refreshHosting() async {
        let hosting = await repository.remoteURL().flatMap(HostingRepository.init(remoteURL:))
        guard hosting != pullRequests?.hosting else { return }
        pullRequests = hosting.map(PullRequestsModel.init(hosting:))
    }

    func openOnHost(commit sha: String) {
        if let url = pullRequests?.hosting.commitURL(sha) { SystemActions.openWebPage(url) }
    }

    func openOnHost(branch name: String) {
        if let url = pullRequests?.hosting.branchURL(name) { SystemActions.openWebPage(url) }
    }

    func openRepositoryOnHost() {
        if let url = pullRequests?.hosting.webURL { SystemActions.openWebPage(url) }
    }

    /// The current branch's upstream name on origin (e.g. "feature/login"), if it was published.
    var publishedBranchName: String? {
        guard let upstream = status.branch.upstream, let slash = upstream.firstIndex(of: "/") else { return nil }
        return String(upstream[upstream.index(after: slash)...])
    }

    func requestNewPullRequest() {
        isPresentingNewPullRequest = true
    }

    func checkOut(_ request: PullRequest) {
        guard let hosting = pullRequests?.hosting else { return }
        run(.switchBranch(Branch(refName: "refs/heads/\(request.headBranch)", name: request.headBranch, kind: .local,
                                 sha: "", upstream: nil, ahead: 0, behind: 0, isCurrent: false)),
            reloadHistory: true) {
            _ = try await self.repository.checkOutRequest(request, from: hosting)
            self.sidebarSelection = .changes
        }
    }
}
