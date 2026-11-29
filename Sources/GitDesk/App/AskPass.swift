import AppKit

/// Credential prompt mode. Git and ssh run `$GIT_ASKPASS "<prompt>"` / `$SSH_ASKPASS "<prompt>"` and
/// read the answer from stdout. We point both at this app's own executable with `GITDESK_ASKPASS=1`,
/// so it shows a small native dialog instead of the app. After a successful sign-in, git's
/// osxkeychain credential helper remembers it.
enum AskPass {
    static let environmentKey = "GITDESK_ASKPASS"

    static var isRequested: Bool { ProcessInfo.processInfo.environment[environmentKey] != nil }

    /// Environment for git processes so they ask through this app.
    static func gitEnvironment(executable: URL) -> [String: String] {
        let path = executable.path(percentEncoded: false)
        return [
            "GIT_ASKPASS": path,
            "SSH_ASKPASS": path,
            "SSH_ASKPASS_REQUIRE": "force",
            environmentKey: "1",
        ]
    }

    enum Kind: Equatable {
        case secret, text, confirmation
    }

    static func kind(of prompt: String) -> Kind {
        let lowered = prompt.lowercased()
        if lowered.contains("(yes/no") { return .confirmation }
        if lowered.contains("password") || lowered.contains("passphrase") || lowered.contains("token")
            || lowered.contains("pin") {
            return .secret
        }
        return .text
    }

    /// Shows the dialog and exits: status 0 with the answer on stdout, or 1 when cancelled.
    static func run() -> Never {
        let prompt = CommandLine.arguments.dropFirst().joined(separator: " ")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate()

        let alert = NSAlert()
        alert.messageText = String(localized: "Git needs to sign in")
        alert.informativeText = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        alert.icon = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil)

        let kind = kind(of: prompt)
        var field: NSTextField?
        switch kind {
        case .confirmation:
            alert.messageText = String(localized: "Trust this server?")
            alert.addButton(withTitle: String(localized: "Trust"))
            alert.addButton(withTitle: String(localized: "Cancel"))
        case .secret, .text:
            let input = kind == .secret ? NSSecureTextField() : NSTextField()
            input.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
            input.placeholderString = kind == .secret ? String(localized: "Password or token") : ""
            alert.accessoryView = input
            alert.window.initialFirstResponder = input
            field = input
            alert.addButton(withTitle: String(localized: "Sign In"))
            alert.addButton(withTitle: String(localized: "Cancel"))
        }

        guard alert.runModal() == .alertFirstButtonReturn else { exit(1) }
        let answer = kind == .confirmation ? "yes" : (field?.stringValue ?? "")
        FileHandle.standardOutput.write(Data((answer + "\n").utf8))
        exit(0)
    }
}
