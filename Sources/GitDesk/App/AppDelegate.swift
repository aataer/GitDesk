import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let windows = WindowRegistry()

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppSettings.applyToGit()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (`swift run`); harmless inside an .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
