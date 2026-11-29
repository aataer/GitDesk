import SwiftUI

/// Menu bar commands. Everything here acts on the focused window's repository.
struct RepositoryCommands: Commands {
    let recents: RecentRepositoriesStore
    @FocusedValue(\.repositoryModel) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open Repository…", action: openRepository)
                .keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(recents.repositories) { recent in
                    Button(recent.name) { openWindow(value: recent.url.canonicalDirectoryURL) }
                }
                Divider()
                Button("Clear Menu", action: recents.clear)
                    .disabled(recents.repositories.isEmpty)
            }
        }

        CommandMenu("Repository") {
            Button("Refresh") { model?.refreshNow() }
                .keyboardShortcut("r")
                .disabled(model == nil)

            Divider()

            Button("Fetch") { model?.fetch() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(model == nil || model?.isBusy == true)
            Button("Pull") { model?.pull() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .shift])
                .disabled(model?.hasUpstream != true || model?.isBusy == true)
            Button(model?.hasUpstream == false ? "Publish Branch" : "Push") { model?.push() }
                .keyboardShortcut(.upArrow, modifiers: [.command, .shift])
                .disabled(model == nil || model?.isBusy == true)

            Divider()

            Button("Continue Merge or Rebase") { model?.continueOperation() }
                .keyboardShortcut("c", modifiers: [.command, .option, .shift])
                .disabled(model?.status.operation == nil || model?.hasConflicts == true)
            Button("Abort Merge or Rebase…") { model?.isConfirmingAbort = true }
                .disabled(model?.status.operation == nil)

            Divider()

            Button("New Branch…") { model?.requestNewBranch() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model?.status.branch.hasCommits != true)
            Button("Stash Changes…") { model?.isPresentingStashSheet = true }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(model?.status.isClean != false)
            Button("Stage All Changes") { model?.stageAll() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(model?.status.unstaged.isEmpty != false)
            Button("Commit") { model?.commit() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model?.canCommit != true)

            Divider()

            Button("Show Changes") { model?.sidebarSelection = .changes }
                .keyboardShortcut("1")
                .disabled(model == nil)
            Button("Show History") { model?.sidebarSelection = .history }
                .keyboardShortcut("2")
                .disabled(model == nil)

            Divider()

            Button("Create Pull Request…") { model?.requestNewPullRequest() }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(model?.pullRequests == nil || model?.status.branch.isDetached != false)
            Button("Open on GitHub or GitLab") { model?.openRepositoryOnHost() }
                .disabled(model?.pullRequests == nil)

            Divider()

            Button("Reveal in Finder") {
                if let model { SystemActions.revealInFinder(model.repository.rootURL) }
            }
            .disabled(model == nil)
            Button("Open in Terminal") {
                if let model { SystemActions.openInTerminal(model.repository.rootURL) }
            }
            .keyboardShortcut("t", modifiers: [.command, .option])
            .disabled(model == nil)
        }
    }

    private func openRepository() {
        guard let url = SystemActions.chooseFolder(
            message: String(localized: "Choose a folder that contains a Git repository."),
            prompt: String(localized: "Open")) else { return }
        openWindow(value: url.canonicalDirectoryURL)
    }
}
