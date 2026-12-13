import SwiftUI

/// Shows the welcome screen until a repository is opened in this window.
struct RootView: View {
    @Binding var repositoryURL: URL?
    @State private var model: RepositoryModel?
    @State private var openingError: String?
    /// A repository waiting for the user to review the programs its settings would run.
    @State private var pendingTrust: RepositoryTrustRequired?
    /// Bumped to load the same URL again (after the user trusted it).
    @State private var loadGeneration = 0
    /// The URL this window currently claims in the registry.
    @State private var claimedURL: URL?
    /// Shared with `RepositoryWindow` (same scene, same key).
    @SceneStorage("isConsoleVisible") private var isConsoleVisible = false

    @Environment(RecentRepositoriesStore.self) private var recents
    @Environment(WindowRegistry.self) private var windows
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    private var isEmptyWindow: Bool { model == nil && repositoryURL == nil }

    var body: some View {
        RootContent(model: model, repositoryURL: repositoryURL, openingError: openingError,
                    pendingTrust: pendingTrust, open: open, trust: trustPending, cancelTrust: cancelPending)
            // The only minimum width of the window (an outer frame would hide this one): with the Git
            // console open the window can't get narrower than sidebar + screen + console.
            .frame(minWidth: model != nil && isConsoleVisible ? RepositoryWindow.minimumWidthWithConsole : 900)
            .task(id: LoadRequest(url: repositoryURL, generation: loadGeneration)) { await loadRepository() }
            .onOpenURL(perform: handleOpenRequest)
            .onDisappear { claim(nil) }
            // Route "open folder" events to an existing window (an empty one first) instead of letting
            // SwiftUI create a new window for every event.
            .handlesExternalEvents(preferring: isEmptyWindow ? ["*"] : [], allowing: ["*"])
            #if DEBUG
            // With GITDESK_BLAME the Blame window takes the snapshot instead.
            .background(DebugSnapshotAnchor(isEnabled: DebugSnapshot.blamePath == nil && !DebugSnapshot.showsRebase
                                                && repositoryURL != nil))
            #endif
    }

    /// Opens `url` here, unless another window already shows it; then that window comes to the front.
    private func open(_ url: URL) {
        let canonical = url.canonicalDirectoryURL
        if windows.isOpen(canonical), canonical.normalizedDirectoryPath != claimedURL?.normalizedDirectoryPath {
            openWindow(value: canonical)
            return
        }
        openingError = nil
        repositoryURL = canonical
    }

    /// Folders from the Dock, Finder "Open With" or `open -a GitDesk <folder>`. SwiftUI routes the
    /// event to an empty window when there is one (see `handlesExternalEvents`), otherwise to this one.
    private func handleOpenRequest(_ url: URL) {
        guard url.isFileURL else { return }
        if isEmptyWindow {
            open(url)
        } else {
            openWindow(value: url.canonicalDirectoryURL)
        }
    }

    private func trustPending() {
        guard let pending = pendingTrust else { return }
        TrustStore.trust(pending.report, at: pending.rootURL)
        pendingTrust = nil
        loadGeneration += 1 // load again, now trusted
    }

    private func cancelPending() {
        pendingTrust = nil
        claim(nil)
        repositoryURL = nil
    }

    private func claim(_ url: URL?) {
        if let claimedURL { windows.release(claimedURL) }
        if let url { windows.claim(url) }
        claimedURL = url
    }

    private func loadRepository() async {
        guard let url = repositoryURL else {
            model = nil
            claim(nil)
            return
        }
        if model?.repository.rootURL.normalizedDirectoryPath == url.normalizedDirectoryPath { return }
        // A restored duplicate of a repository another window already shows: just close this one.
        // (No openWindow here: this window has the same value, so SwiftUI could hand it back to us
        // or create yet another copy.)
        if claimedURL?.normalizedDirectoryPath != url.normalizedDirectoryPath, windows.isOpen(url) {
            dismiss()
            return
        }
        claim(url)
        openingError = nil
        do {
            let opened = try await RepositoryModel.open(at: url)
            // A newer request replaced this one while it was loading.
            guard !Task.isCancelled, repositoryURL == url else { return }
            let root = opened.repository.rootURL.canonicalDirectoryURL
            recents.add(root)
            // A subfolder resolved to a repository another window already shows: use that window.
            if root != url, windows.isOpen(root) {
                claim(nil)
                openWindow(value: root)
                dismiss()
                return
            }
            model = opened
            // Opening a subfolder resolves to the repository root; that root is this window's value,
            // so it is restored on relaunch and recognized as "already open".
            if root != url {
                claim(root)
                repositoryURL = root
            }
        } catch is CancellationError {
        } catch let trust as RepositoryTrustRequired {
            pendingTrust = trust
        } catch {
            Log.app.error("Couldn't open repository: \(error.localizedDescription, privacy: .private)")
            openingError = error.localizedDescription
            claim(nil)
            repositoryURL = nil
        }
    }
}

private struct LoadRequest: Hashable {
    let url: URL?
    let generation: Int
}

private struct RootContent: View {
    let model: RepositoryModel?
    let repositoryURL: URL?
    let openingError: String?
    let pendingTrust: RepositoryTrustRequired?
    let open: (URL) -> Void
    let trust: () -> Void
    let cancelTrust: () -> Void

    var body: some View {
        if let pendingTrust {
            TrustPromptView(rootURL: pendingTrust.rootURL, report: pendingTrust.report,
                            trust: trust, cancel: cancelTrust)
                .navigationTitle(pendingTrust.rootURL.lastPathComponent)
        } else if let model {
            RepositoryWindow(model: model)
                .id(model.repository.rootURL)
        } else {
            WelcomeView(
                isOpening: repositoryURL != nil && openingError == nil,
                errorMessage: openingError,
                open: open
            )
            .navigationTitle("GitDesk")
        }
    }
}
