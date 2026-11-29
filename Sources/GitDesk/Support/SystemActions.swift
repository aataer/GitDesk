import AppKit

/// Thin wrappers around AppKit/Finder integration, so views don't talk to NSWorkspace directly.
enum SystemActions {
    static func copyToPasteboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func openWithDefaultApp(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    static func openInTerminal(_ url: URL) {
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Standard folder picker. `runModal` is the normal way to present an open panel; it runs a nested
    /// event loop rather than blocking the main thread.
    static func chooseFolder(message: String, prompt: String, canCreateDirectories: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = canCreateDirectories
        panel.message = message
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}

extension URL {
    /// Path without a trailing slash, for comparing folder URLs from different sources.
    var normalizedDirectoryPath: String {
        let path = standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// One spelling per folder (`/a/b/` with a trailing slash), used as the window's value so SwiftUI
    /// recognizes a repository that is already open and focuses that window instead of adding one.
    var canonicalDirectoryURL: URL {
        URL(filePath: normalizedDirectoryPath, directoryHint: .isDirectory)
    }
}
