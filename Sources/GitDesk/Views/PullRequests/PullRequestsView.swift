import GitCore
import SwiftUI

/// Open pull / merge requests of origin: review (checks, conversation, files), check out and create.
struct PullRequestsView: View {
    let model: RepositoryModel
    let pullRequests: PullRequestsModel

    var body: some View {
        VStack(spacing: 0) {
            PullRequestsHeader(model: model, pullRequests: pullRequests)
            Divider()
            PullRequestsContent(model: model, pullRequests: pullRequests)
        }
        .task(id: pullRequests.hosting) { await pullRequests.load() }
    }
}

private struct PullRequestsHeader: View {
    let model: RepositoryModel
    let pullRequests: PullRequestsModel

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(pullRequests.hosting.fullName).font(.headline)
                Text(pullRequests.isAuthenticated
                     ? String(localized: "Signed in to \(pullRequests.hosting.host)")
                     : String(localized: "Not signed in — public information only"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await pullRequests.load() } }
                .labelStyle(.iconOnly)
                .help("Refresh")
            Button("Open in Browser", systemImage: "safari", action: model.openRepositoryOnHost)
            Button(pullRequests.hosting.provider.newRequestTitle + "…",
                   systemImage: "plus", action: model.requestNewPullRequest)
                .buttonStyle(.borderedProminent)
                .disabled(model.status.branch.isDetached)
        }
        .padding(12)
    }
}

private struct PullRequestsContent: View {
    let model: RepositoryModel
    let pullRequests: PullRequestsModel

    var body: some View {
        switch pullRequests.state {
        case .idle, .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message, let needsToken):
            ContentUnavailableView {
                Label("Couldn't Load \(pullRequests.hosting.provider.requestName)", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                if needsToken {
                    SettingsLink { Text("Add a Token in Settings…") }
                }
                Button("Try Again") { Task { await pullRequests.load() } }
            }
        case .loaded(let requests) where requests.isEmpty:
            ContentUnavailableView("Nothing Open", systemImage: "checkmark.circle",
                                   description: Text("There are no open \(pullRequests.hosting.provider.requestName.lowercased())."))
        case .loaded(let requests):
            HStack(spacing: 0) {
                PullRequestList(model: model, pullRequests: pullRequests, requests: requests)
                    .frame(minWidth: 260, idealWidth: 320, maxWidth: 380)
                Divider()
                Group {
                    if let detail = pullRequests.detail {
                        PullRequestDetailView(model: model, detail: detail)
                            .id(detail.request.id)
                    } else {
                        ContentUnavailableView(pullRequests.hosting.provider == .gitlab ? "Select a Merge Request" : "Select a Pull Request",
                                               systemImage: "arrow.triangle.pull",
                                               description: Text("See its checks and conversation, review its changes, and approve it."))
                    }
                }
                .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
            }
        }
    }
}

private struct PullRequestList: View {
    let model: RepositoryModel
    @Bindable var pullRequests: PullRequestsModel
    let requests: [PullRequest]

    var body: some View {
        List(requests, selection: $pullRequests.selectedRequestID) { request in
            PullRequestRow(request: request, isCurrentBranch: request.headBranch == model.status.branch.headName)
        }
        .contextMenu(forSelectionType: PullRequest.ID.self) { ids in
            if ids.count == 1, let request = requests.first(where: { ids.contains($0.id) }) {
                Button("Open in Browser") { SystemActions.openWebPage(request.webURL) }
                Button("Check Out Branch") { model.checkOut(request) }
                    .disabled(!model.status.isClean)
                Divider()
                Button("Copy Link") { SystemActions.copyToPasteboard(request.webURL.absoluteString) }
            }
        } primaryAction: { ids in
            if let id = ids.first, let request = requests.first(where: { $0.id == id }) {
                SystemActions.openWebPage(request.webURL)
            }
        }
    }
}

private struct PullRequestRow: View {
    let request: PullRequest
    let isCurrentBranch: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: request.isDraft ? "circle.dashed" : "arrow.triangle.pull")
                .foregroundStyle(request.isDraft ? AnyShapeStyle(.secondary) : AnyShapeStyle(.green))
                .accessibilityLabel(request.isDraft ? "Draft" : "Open")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(request.title).font(.body.weight(.medium)).lineLimit(2)
                    if request.isDraft {
                        Text("Draft")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .background(.quaternary, in: .capsule)
                    }
                }
                HStack(spacing: 6) {
                    Text(verbatim: "#\(request.number)")
                    Text(request.author)
                    Label("\(request.headBranch) → \(request.baseBranch)", systemImage: "arrow.triangle.branch")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if request.isFromFork { Text("fork") }
                    Text(request.updatedAt, format: .relative(presentation: .named))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if isCurrentBranch {
                Label("Current branch", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
