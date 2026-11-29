import GitCore
import SwiftUI

struct SidebarView: View {
    @Bindable var model: RepositoryModel
    @State private var showsRemoteBranches = false
    @State private var showsStashes = true
    @State private var showsTags = false

    var body: some View {
        List(selection: $model.sidebarSelection) {
            Section("Workspace") {
                Label("Changes", systemImage: "square.and.pencil")
                    .badge(model.status.changeCount)
                    .tag(SidebarItem.changes)
                Label("History", systemImage: "clock.arrow.circlepath")
                    .tag(SidebarItem.history)
                if let pullRequests = model.pullRequests {
                    Label(pullRequests.hosting.provider.requestName, systemImage: "arrow.triangle.pull")
                        .badge(pullRequests.openCount)
                        .tag(SidebarItem.pullRequests)
                }
            }

            Section("Branches") {
                ForEach(model.localBranches) { branch in
                    BranchRow(branch: branch)
                        .tag(SidebarItem.branch(branch.refName))
                        .draggable(branch.refName)
                        .dropDestination(for: String.self) { refNames, _ in
                            combine(refNames.first, into: branch)
                        }
                }
            }

            if !model.stashes.isEmpty {
                Section("Stashes", isExpanded: $showsStashes) {
                    ForEach(model.stashes) { stash in
                        StashRow(stash: stash)
                            .tag(SidebarItem.stash(stash.sha))
                    }
                }
            }

            if !model.tags.isEmpty {
                Section("Tags", isExpanded: $showsTags) {
                    ForEach(model.tags) { tag in
                        Label(tag.name, systemImage: "tag")
                            .lineLimit(1)
                            .help(tag.subject)
                            .tag(SidebarItem.tag(tag.name))
                    }
                }
            }

            Section("Remote Branches", isExpanded: $showsRemoteBranches) {
                ForEach(model.remoteBranches) { branch in
                    BranchRow(branch: branch)
                        .tag(SidebarItem.branch(branch.refName))
                        .draggable(branch.refName)
                }
            }
        }
        .listStyle(.sidebar)
        .contextMenu(forSelectionType: SidebarItem.self) { items in
            if let branch = branch(for: items) {
                BranchContextMenu(model: model, branch: branch)
            } else if items.count == 1, case .stash(let sha) = items.first,
                      let stash = model.stashes.first(where: { $0.sha == sha }) {
                Button("Apply") { model.applyStash(stash, pop: false) }
                Button("Apply and Delete") { model.applyStash(stash, pop: true) }
                Divider()
                Button("Delete…", role: .destructive) { model.stashPendingDrop = stash }
            } else if items.count == 1, case .tag(let name) = items.first,
                      let tag = model.tags.first(where: { $0.name == name }) {
                if let remote = model.defaultRemote {
                    Button("Push to “\(remote)”") { model.pushTag(named: tag.name, to: remote) }
                }
                Button("New Branch from “\(tag.name)”…") {
                    model.requestNewBranch(from: "refs/tags/\(tag.name)", title: tag.name)
                }
                Button("Copy Tag Name") { SystemActions.copyToPasteboard(tag.name) }
                Divider()
                Button("Delete “\(tag.name)”…", role: .destructive) { model.tagPendingDeletion = tag }
            }
        } primaryAction: { items in
            // Double-click / Return on a branch switches to it.
            if let branch = branch(for: items) { model.switchTo(branch) }
        }
        .confirmationDialog(
            "Delete branch “\(model.branchPendingDeletion?.name ?? "")”?",
            isPresented: $model.isConfirmingBranchDeletion,
            titleVisibility: .visible
        ) {
            Button("Delete Branch", role: .destructive) { model.confirmDeleteBranch() }
        } message: {
            Text("Only the local branch is deleted. If it has commits that aren't on another branch, GitDesk will ask again.")
        }
        .safeAreaInset(edge: .bottom) {
            RefreshErrorBanner(message: model.refreshErrorMessage)
        }
    }

    /// Dropping a branch onto the current branch offers merge or rebase.
    private func combine(_ refName: String?, into target: Branch) -> Bool {
        guard target.isCurrent, let refName, refName != target.refName,
              let source = (model.localBranches + model.remoteBranches).first(where: { $0.refName == refName })
        else { return false }
        model.branchPendingCombine = source
        return true
    }

    private func branch(for items: Set<SidebarItem>) -> Branch? {
        guard items.count == 1, case .branch(let refName) = items.first else { return nil }
        return (model.localBranches + model.remoteBranches).first { $0.refName == refName }
    }
}

private struct StashRow: View {
    let stash: Stash

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(stash.title).lineLimit(1)
                Text(stash.date, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "tray.full")
        }
        .help(stash.message)
    }
}

private struct BranchRow: View {
    let branch: Branch

    var body: some View {
        HStack(spacing: 6) {
            Label {
                Text(branch.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .bold(branch.isCurrent)
            } icon: {
                Image(systemName: branch.isCurrent ? "checkmark.circle.fill" : iconName)
                    .foregroundStyle(branch.isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 4)
            AheadBehindText(ahead: branch.ahead, behind: branch.behind)
        }
        .help(helpText)
        .accessibilityElement(children: .combine)
        .accessibilityValue(accessibilityValue)
    }

    private var iconName: String { branch.kind == .remote ? "cloud" : "arrow.triangle.branch" }

    private var helpText: String {
        if let upstream = branch.upstream {
            String(localized: "\(branch.name) tracks \(upstream). Double-click to switch.")
        } else {
            String(localized: "Double-click to switch to \(branch.name).")
        }
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        if branch.isCurrent { parts.append(String(localized: "Current branch")) }
        if branch.ahead > 0 { parts.append(String(localized: "\(branch.ahead) ahead")) }
        if branch.behind > 0 { parts.append(String(localized: "\(branch.behind) behind")) }
        return parts.formatted(.list(type: .and))
    }
}

/// `↑2 ↓1` — commits to push / to pull.
struct AheadBehindText: View {
    let ahead: Int
    let behind: Int

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: "↑\(ahead)").opacity(ahead > 0 ? 1 : 0)
            Text(verbatim: "↓\(behind)").opacity(behind > 0 ? 1 : 0)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .opacity(ahead > 0 || behind > 0 ? 1 : 0)
        .accessibilityHidden(true)
    }
}

private struct BranchContextMenu: View {
    let model: RepositoryModel
    let branch: Branch

    var body: some View {
        switch branch.kind {
        case .local:
            Button("Switch to “\(branch.name)”") { model.switchTo(branch) }
                .disabled(branch.isCurrent)
        case .remote:
            Button("Check Out “\(branch.nameWithoutRemote)” Locally") { model.switchTo(branch) }
                .disabled(model.localBranches.contains { $0.name == branch.nameWithoutRemote })
        }
        if !branch.isCurrent {
            Divider()
            Button("Merge “\(branch.name)” into “\(model.currentBranchName)”") { model.merge(branch) }
                .disabled(model.status.operation != nil)
            Button("Rebase “\(model.currentBranchName)” onto “\(branch.name)”…") {
                model.branchPendingRebase = branch
            }
            .disabled(model.status.operation != nil || model.status.branch.isDetached)
            Divider()
        }
        Button("New Branch from “\(branch.name)”…") {
            model.requestNewBranch(from: branch.refName, title: branch.name)
        }
        Divider()
        Button("Copy Branch Name") { SystemActions.copyToPasteboard(branch.name) }
        if let hosting = model.pullRequests?.hosting {
            Button("Open on \(hosting.provider.displayName)") { model.openOnHost(branch: branch.nameWithoutRemote) }
        }
        if branch.kind == .local {
            Divider()
            Button("Delete “\(branch.name)”…", role: .destructive) {
                model.branchPendingDeletion = branch
            }
            .disabled(branch.isCurrent)
        }
    }
}

private struct RefreshErrorBanner: View {
    let message: String?

    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(3)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
        }
    }
}
