import Foundation

/// API tokens, stored where git keeps its HTTPS credentials (the osxkeychain helper → macOS Keychain).
/// A token saved here also works for `git push` over HTTPS, and a token git already has works for the
/// API, so the user signs in once.
public struct HostingCredentials: Sendable {
    private let runner: GitRunner
    private let extraArguments: [String]

    /// - Parameter extraArguments: global git options, e.g. a different credential helper in tests.
    public init(extraArguments: [String] = []) throws {
        runner = GitRunner(executableURL: try GitLocator.locate(), workingDirectory: .homeDirectory)
        self.extraArguments = extraArguments
    }

    /// Never prompt: looking up a token must not pop up a sign-in dialog.
    private static let silent = ["GIT_ASKPASS": "/usr/bin/false", "SSH_ASKPASS": "/usr/bin/false",
                                 "GIT_TERMINAL_PROMPT": "0", "GCM_INTERACTIVE": "never"]

    @concurrent
    public func token(for host: String) async -> String? {
        let input = "protocol=https\nhost=\(host)\n\n"
        guard let output = try? await runner.run(extraArguments + ["credential", "fill"], input: Data(input.utf8),
                                                 environment: Self.silent) else { return nil }
        return output.text.split(separator: "\n")
            .first { $0.hasPrefix("password=") }
            .map { String($0.dropFirst("password=".count)) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    @concurrent
    public func save(token: String, username: String, for host: String) async throws {
        let input = "protocol=https\nhost=\(host)\nusername=\(username)\npassword=\(token)\n\n"
        _ = try await runner.run(extraArguments + ["credential", "approve"], input: Data(input.utf8),
                                 isQuery: false, environment: Self.silent)
    }

    @concurrent
    public func remove(for host: String) async throws {
        guard let token = await token(for: host) else { return }
        let input = "protocol=https\nhost=\(host)\npassword=\(token)\n\n"
        _ = try await runner.run(extraArguments + ["credential", "reject"], input: Data(input.utf8),
                                 isQuery: false, environment: Self.silent)
    }
}
