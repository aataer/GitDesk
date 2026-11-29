import Foundation
import Synchronization

/// Finds the git executable. Homebrew git is preferred because it is usually newer than Apple's.
public enum GitLocator {
    public static let candidatePaths = [
        "/opt/homebrew/bin/git",
        "/usr/local/bin/git",
        "/usr/bin/git",
    ]

    private static let preferred = Mutex<String?>(nil)

    /// A git the user picked in Settings; `nil` = automatic.
    public static func setPreferredPath(_ path: String?) {
        preferred.withLock { $0 = path?.isEmpty == true ? nil : path }
    }

    public static func locate(fileManager: FileManager = .default) throws -> URL {
        if let path = preferred.withLock({ $0 }), fileManager.isExecutableFile(atPath: path) {
            return URL(filePath: path)
        }
        guard let path = candidatePaths.first(where: fileManager.isExecutableFile(atPath:)) else {
            throw RepositoryError.gitNotFound
        }
        return URL(filePath: path)
    }

    /// `git version 2.50.1` → "2.50.1", for Settings.
    @concurrent
    public static func version(of executable: URL) async -> String? {
        let runner = GitRunner(executableURL: executable, workingDirectory: .homeDirectory)
        guard let output = try? await runner.run(["--version"]) else { return nil }
        return output.text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing("git version ", with: "")
    }
}
