import Foundation
import GitCore

/// App preferences (shown in Settings) and how they reach git.
enum AppSettings {
    static let gitExecutablePathKey = "gitExecutablePath"
    static let defaultCloneFolderKey = "defaultCloneFolder"

    /// Called at launch and whenever a git-related setting changes.
    static func applyToGit(defaults: UserDefaults = .standard) {
        GitLocator.setPreferredPath(defaults.string(forKey: gitExecutablePathKey))
        if let executable = Bundle.main.executableURL {
            GitRunner.setAdditionalEnvironment(AskPass.gitEnvironment(executable: executable))
        }
    }

    static var defaultCloneFolder: URL {
        if let path = UserDefaults.standard.string(forKey: defaultCloneFolderKey), !path.isEmpty {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        let developer = URL.homeDirectory.appending(path: "Developer", directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: developer.path(percentEncoded: false)) ? developer : .homeDirectory
    }
}
