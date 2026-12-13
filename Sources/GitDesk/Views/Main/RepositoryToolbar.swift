import GitCore
import SwiftUI

struct RepositoryToolbar: ToolbarContent {
    let model: RepositoryModel
    @Binding var isConsoleVisible: Bool

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            BranchMenu(model: model)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            OperationProgress(model: model)

            Button("Fetch", systemImage: "arrow.triangle.2.circlepath", action: model.fetch)
                .help("Download new commits from all remotes without changing your files (⇧⌘F)")
                .disabled(model.isBusy)

            Button(action: { model.pull() }) {
                Label(pullTitle, systemImage: "arrow.down.circle")
            }
            .help("Bring the remote's new commits into this branch (⇧⌘↓)")
            .disabled(model.isBusy || !model.hasUpstream)

            Button(action: model.push) {
                Label(pushTitle, systemImage: model.hasUpstream ? "arrow.up.circle" : "icloud.and.arrow.up")
            }
            .help(model.hasUpstream
                  ? "Send your commits to the remote (⇧⌘↑)"
                  : "Publish this branch to the remote so others can see it (⇧⌘↑)")
            .disabled(model.isBusy || !model.status.branch.hasCommits)
        }

        ToolbarItem(placement: .primaryAction) {
            Button(isConsoleVisible ? "Hide Git Console" : "Show Git Console", systemImage: "terminal") {
                withAnimation(.snappy(duration: 0.25)) { isConsoleVisible.toggle() }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .help("Show every git command GitDesk runs (⇧⌘C)")
        }
    }

    private var pullTitle: String {
        let behind = model.status.branch.behind
        return behind > 0 ? String(localized: "Pull \(behind)") : String(localized: "Pull")
    }

    private var pushTitle: String {
        guard model.hasUpstream else { return String(localized: "Publish Branch") }
        let ahead = model.status.branch.ahead
        return ahead > 0 ? String(localized: "Push \(ahead)") : String(localized: "Push")
    }
}

/// The current branch, with a menu to switch or create one: the most common action in a git client.
private struct BranchMenu: View {
    let model: RepositoryModel

    var body: some View {
        Menu {
            Section("Switch Branch") {
                ForEach(model.localBranches) { branch in
                    Button { model.switchTo(branch) } label: {
                        Label(branch.name, systemImage: "checkmark")
                            .labelStyle(BranchMenuItemLabelStyle(isCurrent: branch.isCurrent))
                    }
                }
            }
            Divider()
            Button("New Branch…", systemImage: "plus") { model.requestNewBranch() }
                .disabled(!model.status.branch.hasCommits)
        } label: {
            Label(model.currentBranchName, systemImage: "arrow.triangle.branch")
                .labelStyle(.titleAndIcon)
        }
        .help("Current branch — click to switch or create a branch")
        .disabled(model.isBusy)
    }
}

/// Menu item that shows a checkmark only for the current branch.
private struct BranchMenuItemLabelStyle: LabelStyle {
    let isCurrent: Bool

    func makeBody(configuration: Configuration) -> some View {
        if isCurrent {
            Label { configuration.title } icon: { configuration.icon }
        } else {
            configuration.title
        }
    }
}

private struct OperationProgress: View {
    let model: RepositoryModel

    var body: some View {
        HStack(spacing: 6) {
            OperationProgressIndicator(progress: model.operationProgress)
            Text(statusText)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Button("Cancel", systemImage: "xmark.circle.fill", action: model.cancelRemoteOperation)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Cancel")
        }
        .opacity(model.isBusy ? 1 : 0)
        .accessibilityHidden(!model.isBusy)
    }

    /// "Pushing…" or "Receiving objects 45%".
    private var statusText: String {
        guard let progress = model.operationProgress else { return model.activeOperation ?? "" }
        guard let fraction = progress.fraction else { return progress.phase }
        return "\(progress.phase) \(fraction.formatted(.percent.precision(.fractionLength(0))))"
    }
}

/// Determinate when git reports a percentage, spinning otherwise.
private struct OperationProgressIndicator: View {
    let progress: GitProgress?

    var body: some View {
        if let fraction = progress?.fraction {
            ProgressView(value: fraction)
                .progressViewStyle(.circular)
                .controlSize(.small)
        } else {
            ProgressView().controlSize(.small)
        }
    }
}
