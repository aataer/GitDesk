import Foundation

/// A git command exited with an unexpected status.
public struct GitError: Error, Sendable, LocalizedError {
    public let arguments: [String]
    public let exitCode: Int32
    public let standardError: String
    public let standardOutput: String

    public var subcommand: String { arguments.first ?? "git" }

    /// The most useful message git printed, trimmed.
    public var message: String {
        let stderr = standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stderr.isEmpty { return stderr }
        let stdout = standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stdout.isEmpty { return stdout }
        return String(localized: "git \(subcommand) failed with exit code \(exitCode).")
    }

    public var errorDescription: String? { message }
}

public enum RepositoryError: Error, Sendable, Equatable, LocalizedError {
    case gitNotFound
    case notARepository(URL)
    case invalidBranchName(String)
    case outsideRepository(String)
    case symbolicLink(String)

    public var errorDescription: String? {
        switch self {
        case .gitNotFound:
            String(localized: "Git could not be found. Install the Xcode Command Line Tools or Git from Homebrew.")
        case .notARepository(let url):
            String(localized: "“\(url.lastPathComponent)” is not a Git repository.")
        case .invalidBranchName(let name):
            String(localized: "“\(name)” is not a valid name.")
        case .outsideRepository(let path):
            String(localized: "“\(path)” is outside the repository, so GitDesk won't touch it.")
        case .symbolicLink(let path):
            String(localized: "“\(path)” is a symbolic link. For safety, GitDesk doesn't edit files through links; resolve it in an editor.")
        }
    }
}
