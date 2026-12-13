import GitCore
import SwiftUI

struct RepositoryWindow: View {
    @Bindable var model: RepositoryModel
    @SceneStorage("isConsoleVisible") private var isConsoleVisible = false
    @SceneStorage("consoleWidth") private var consoleWidth = 360.0
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var window = WindowReference()
    @Environment(\.undoManager) private var undoManager
    #if DEBUG
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    // A VStack, not safeAreaInset: the AppKit-backed lists below ignore safe-area insets.
                    VStack(spacing: 0) {
                        OperationBanner(model: model)
                        RepositoryDetail(model: model)
                    }
                    .frame(minWidth: Self.detailMinWidth, maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottom) { UndoToast(model: model) }

                    if isConsoleVisible {
                        // The console gives up width before the screen next to it does.
                        ConsolePanel(console: model.console, width: $consoleWidth,
                                     maxWidth: geometry.size.width - Self.detailMinWidth)
                            .transition(.move(edge: .trailing))
                    }
                }
            }
            .frame(minWidth: Self.detailMinWidth + (isConsoleVisible ? Self.consoleMinWidth : 0))
        }
        .background(WindowReader(reference: window))
        .onChange(of: isConsoleVisible, initial: true) {
            if isConsoleVisible { makeRoomForConsole() }
        }
        .toolbar {
            RepositoryToolbar(model: model, isConsoleVisible: $isConsoleVisible)
        }
        .navigationTitle(model.name)
        .navigationSubtitle(model.currentBranchName)
        .alert(model.presentedError?.title ?? "", isPresented: $model.isShowingError,
               presenting: model.presentedError) { error in
            ForEach(error.recoveries) { recovery in
                Button(recovery.title, role: recovery.isDestructive ? .destructive : nil) {
                    model.recover(with: recovery)
                }
            }
            Button("OK", role: .cancel) {}
        } message: { error in
            Text(error.alertMessage)
        }
        .confirmationDialog("Rebase “\(model.currentBranchName)” onto “\(model.branchPendingRebase?.name ?? "")”?",
                            isPresented: $model.isConfirmingRebase, titleVisibility: .visible) {
            Button("Rebase", action: model.confirmRebase)
        } message: {
            Text("Your commits are replayed on top of it, for a straight history. If you already pushed them, you'll need to force-push afterwards.")
        }
        .confirmationDialog("Combine “\(model.branchPendingCombine?.name ?? "")” with “\(model.currentBranchName)”",
                            isPresented: $model.isChoosingCombine, titleVisibility: .visible) {
            Button("Merge into “\(model.currentBranchName)”") {
                if let branch = model.branchPendingCombine { model.merge(branch) }
            }
            Button("Rebase “\(model.currentBranchName)” onto It") {
                model.branchPendingRebase = model.branchPendingCombine
            }
        } message: {
            Text("Merge keeps both histories and adds a merge commit. Rebase replays your commits on top for a straight line.")
        }
        .sheet(isPresented: $model.isPresentingStashSheet) { StashSheet(model: model) }
        .sheet(item: $model.tagRequest) { request in NewTagSheet(model: model, request: request) }
        .sheet(item: $model.rebasePlan) { plan in InteractiveRebaseSheet(model: model, plan: plan) }
        .sheet(isPresented: $model.isPresentingNewPullRequest) {
            if let pullRequests = model.pullRequests {
                NewPullRequestSheet(model: model, pullRequests: pullRequests)
            }
        }
        .confirmationDialog("Delete stash “\(model.stashPendingDrop?.title ?? "")”?",
                            isPresented: $model.isConfirmingStashDrop, titleVisibility: .visible) {
            Button("Delete Stash", role: .destructive) { model.confirmDropStash() }
        } message: {
            Text("You can still undo this right after (⌘Z).")
        }
        .confirmationDialog("Delete tag “\(model.tagPendingDeletion?.name ?? "")”?",
                            isPresented: $model.isConfirmingTagDeletion, titleVisibility: .visible) {
            Button("Delete Tag", role: .destructive, action: model.confirmDeleteTag)
        } message: {
            Text("Only the local tag is deleted. A tag already pushed stays on the remote.")
        }
        .onChange(of: undoManager, initial: true) { model.undoManager = undoManager }
        .sheet(item: $model.newBranchRequest) { request in
            NewBranchSheet(model: model, request: request)
        }
        .focusedSceneValue(\.repositoryModel, model)
        .task { await model.watchFileSystem() }
        .task { await model.console.consume(model.commandRecords) }
        #if DEBUG
        .task {
            if let section = DebugSnapshot.initialSection { model.sidebarSelection = section }
            if DebugSnapshot.showsAllBranches { model.history.scope = .allBranches }
            if DebugSnapshot.showsFirstStash, let stash = model.stashes.first { model.sidebarSelection = .stash(stash.sha) }
            if let path = DebugSnapshot.blamePath { openWindow(value: model.fileWindowTarget(for: path)) }
            if DebugSnapshot.showsRebase {
                await model.history.reload()
                if model.history.rows.count > 2 { model.prepareInteractiveRebase(from: model.history.rows[2].commit) }
            }
            try? await Task.sleep(for: .milliseconds(300)) // let the window reader find the window
            if let width = DebugSnapshot.windowWidth, let window = window.window {
                var frame = window.frame
                frame.size.width = width
                window.setFrame(frame, display: true)
            }
            if DebugSnapshot.showsConsole {
                try? await Task.sleep(for: .milliseconds(500))
                isConsoleVisible = true
                try? await Task.sleep(for: .seconds(2))
                if let window = window.window { DebugSnapshot.dumpViews(of: window) }
            }
            if let suffix = DebugSnapshot.initialFileSuffix,
               let change = (model.status.staged + model.status.unstaged).first(where: { $0.path.hasSuffix(suffix) }) {
                model.selectedChangeIDs = [change.id]
            }

        }
        #endif
    }

    static let consoleMinWidth = CGFloat(ConsolePanel.widthRange.lowerBound)
    /// The widest minimum of the two-pane screens (History: 240 + 320).
    static let detailMinWidth: CGFloat = 560
    /// The sidebar column takes 250 points (240 plus its inset).
    static let sidebarWidth: CGFloat = 250
    static let minimumWidthWithConsole: CGFloat = sidebarWidth + detailMinWidth + consoleMinWidth

    /// Opening the console must not squeeze the screens off the window's edge: the window grows
    /// when the screen has room (like Xcode's inspectors); otherwise the console narrows down to its
    /// minimum and, if that's still too wide, the sidebar folds away (it can be shown again any time).
    private func makeRoomForConsole() {
        // Deferred: on launch (console restored as open) the view isn't in its window yet.
        Task {
            guard let window = window.window else { return }
            let sidebar = columnVisibility == .detailOnly ? 0 : Self.sidebarWidth
            let console = min(max(consoleWidth, ConsolePanel.widthRange.lowerBound), ConsolePanel.widthRange.upperBound)
            window.growToFit(width: sidebar + Self.detailMinWidth + console)
            if window.frame.width < sidebar + Self.detailMinWidth + Self.consoleMinWidth {
                columnVisibility = .detailOnly
            }
        }
    }
}

/// Picks the detail screen for the sidebar selection.
private struct RepositoryDetail: View {
    let model: RepositoryModel

    var body: some View {
        switch model.sidebarSelection ?? .changes {
        case .changes:
            ChangesView(model: model)
        case .history:
            HistoryView(model: model, history: model.history, revision: "HEAD")
        case .branch(let refName):
            HistoryView(model: model, history: model.history, revision: refName)
        case .pullRequests:
            if let pullRequests = model.pullRequests {
                PullRequestsView(model: model, pullRequests: pullRequests)
            } else {
                ContentUnavailableView("No Supported Remote", systemImage: "network.slash",
                                       description: Text("Pull requests appear when “origin” points to GitHub, GitLab, Bitbucket or Azure DevOps."))
            }
        case .tag(let name):
            HistoryView(model: model, history: model.history, revision: "refs/tags/\(name)")
        case .submodule(let path):
            if let submodule = model.submodules.first(where: { $0.path == path }) {
                SubmoduleDetailView(model: model, submodule: submodule)
            } else {
                ContentUnavailableView("Submodule Not Found", systemImage: "shippingbox",
                                       description: Text("It may have been removed."))
            }
        case .worktree(let path):
            if let worktree = model.worktrees.first(where: { $0.path == path }) {
                WorktreeDetailView(model: model, worktree: worktree)
            } else {
                ContentUnavailableView("Worktree Not Found", systemImage: "folder",
                                       description: Text("It may have been removed."))
            }
        case .stash(let sha):
            if let stash = model.stashes.first(where: { $0.sha == sha }) {
                StashDetailView(model: model, detail: model.stashDetail, stash: stash)
            } else {
                ContentUnavailableView("Stash Not Found", systemImage: "tray",
                                       description: Text("It may have been applied or deleted."))
            }
        }
    }
}

#Preview("Minimum") {
    Text(verbatim: "RepositoryWindow needs a real repository; run the app to see it.")
        .frame(width: 900, height: 560)
}
