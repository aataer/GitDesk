import Foundation
import GitCore
import Observation

/// State for the Settings window: which git is used, and the user's git identity.
@Observable
final class SettingsModel {
    var userName = ""
    var userEmail = ""
    private(set) var savedUserName = ""
    private(set) var savedUserEmail = ""
    private(set) var gitPath: String?
    private(set) var gitVersion: String?
    private(set) var identityMessage: String?

    var hasIdentityChanges: Bool { userName != savedUserName || userEmail != savedUserEmail }

    var isIdentityValid: Bool {
        !userName.trimmingCharacters(in: .whitespaces).isEmpty && userEmail.contains("@")
    }

    func load() async {
        async let name = GitGlobalConfig.value(for: "user.name")
        async let email = GitGlobalConfig.value(for: "user.email")
        let (loadedName, loadedEmail) = await (name, email)
        savedUserName = loadedName ?? ""
        savedUserEmail = loadedEmail ?? ""
        userName = savedUserName
        userEmail = savedUserEmail
        await refreshGitInfo()
    }

    func refreshGitInfo() async {
        guard let executable = try? GitLocator.locate() else {
            gitPath = nil
            gitVersion = nil
            return
        }
        gitPath = executable.path(percentEncoded: false)
        gitVersion = await GitLocator.version(of: executable)
    }

    func saveIdentity() async {
        let name = userName.trimmingCharacters(in: .whitespaces)
        let email = userEmail.trimmingCharacters(in: .whitespaces)
        do {
            try await GitGlobalConfig.setValue(name, for: "user.name")
            try await GitGlobalConfig.setValue(email, for: "user.email")
            savedUserName = name
            savedUserEmail = email
            identityMessage = String(localized: "Saved. New commits will use this name and email.")
        } catch is CancellationError {
        } catch {
            identityMessage = error.localizedDescription
        }
    }
}
