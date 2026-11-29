#if DEBUG
import AppKit
import SwiftUI

/// Development aid, DEBUG builds only. Lets scripts check the UI without Screen Recording
/// permission, because the app renders its own window:
///
///     open --env GITDESK_SNAPSHOT=/tmp/shot.png --env GITDESK_SECTION=history -a GitDesk.app <repo>
///
/// Limitations of `cacheDisplay`: system materials (sidebar vibrancy, Liquid Glass toolbar) come out
/// blank, and so does the welcome screen. Repository windows (lists, tables, diffs) render faithfully.
enum DebugSnapshot {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static var initialSection: SidebarItem? {
        switch environment["GITDESK_SECTION"] {
        case "history", "history-all": .history
        case "pulls": .pullRequests
        case "changes": .changes
        default: nil
        }
    }

    /// `GITDESK_FILE=LoginView.swift` selects the first changed file whose path ends with it.
    static var initialFileSuffix: String? { environment["GITDESK_FILE"] }

    /// `GITDESK_BLAME=README.md` opens the Blame and History window for that file.
    static var blamePath: String? { environment["GITDESK_BLAME"].flatMap { $0.isEmpty ? nil : $0 } }

    /// `GITDESK_SECTION=rebase` opens Edit History from the third-newest commit.
    static var showsRebase: Bool { environment["GITDESK_SECTION"] == "rebase" }

    static var showsFirstStash: Bool { environment["GITDESK_SECTION"] == "stash" }

    static var showsAllBranches: Bool { environment["GITDESK_SECTION"] == "history-all" }

    /// Writes a PNG of `window` if `GITDESK_SNAPSHOT` is set.
    static func capture(_ window: NSWindow) {
        guard let path = environment["GITDESK_SNAPSHOT"],
              let view = window.contentView?.superview ?? window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        do {
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
            Log.app.info("Debug snapshot written to \(path, privacy: .public)")
        } catch {
            Log.app.error("Debug snapshot failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Put in the background of a window's root view: once it's in a window, snapshots *that* window.
struct DebugSnapshotAnchor: NSViewRepresentable {
    let isEnabled: Bool

    func makeNSView(context: Context) -> NSView { AnchorView(isEnabled: isEnabled) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class AnchorView: NSView {
        private let isEnabled: Bool
        private var didStart = false

        init(isEnabled: Bool) {
            self.isEnabled = isEnabled
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard isEnabled, !didStart, let window else { return }
            didStart = true
            Task { [weak window] in
                try? await Task.sleep(for: .seconds(3)) // let content load; debug-only, single sleep
                if let window { DebugSnapshot.capture(window) }
            }
        }
    }
}
#endif
