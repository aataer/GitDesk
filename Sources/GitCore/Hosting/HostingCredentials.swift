import Foundation

/// A user name and token (or password) for a hosting provider.
public struct HostingCredential: Sendable, Hashable {
    public let username: String
    public let secret: String

    public init(username: String, secret: String) {
        self.username = username
        self.secret = secret
    }
}

public enum HostingCredentialError: Error, Sendable, Equatable {
    /// Values in git's credential protocol are lines; a line break would add or change fields.
    case invalidCharacters
}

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

    static func isSafe(_ value: String) -> Bool {
        !value.contains { $0 == "\n" || $0 == "\r" || $0 == "\0" }
    }

    /// The first credential git has for any of `hosts`.
    @concurrent
    public func credential(forAnyOf hosts: [String]) async -> HostingCredential? {
        for host in hosts {
            if let credential = await credential(for: host) { return credential }
        }
        return nil
    }

    @concurrent
    public func credential(for host: String) async -> HostingCredential? {
        guard Self.isSafe(host) else { return nil }
        let input = "protocol=https\nhost=\(host)\n\n"
        guard let output = try? await runner.run(extraArguments + ["credential", "fill"], input: Data(input.utf8),
                                                 environment: Self.silent) else { return nil }
        var fields: [String: String] = [:]
        for line in output.text.split(separator: "\n") {
            guard let equals = line.firstIndex(of: "=") else { continue }
            fields[String(line[..<equals])] = String(line[line.index(after: equals)...])
        }
        guard let secret = fields["password"], !secret.isEmpty else { return nil }
        return HostingCredential(username: fields["username"] ?? "", secret: secret)
    }

    @concurrent
    public func token(for host: String) async -> String? {
        await credential(for: host)?.secret
    }

    @concurrent
    public func save(token: String, username: String, for host: String) async throws {
        guard [token, username, host].allSatisfy(Self.isSafe) else { throw HostingCredentialError.invalidCharacters }
        let input = "protocol=https\nhost=\(host)\nusername=\(username)\npassword=\(token)\n\n"
        _ = try await runner.run(extraArguments + ["credential", "approve"], input: Data(input.utf8),
                                 isQuery: false, environment: Self.silent)
    }

    @concurrent
    public func remove(for host: String) async throws {
        guard let credential = await credential(for: host) else { return }
        let user = credential.username.isEmpty ? "" : "username=\(credential.username)\n"
        let input = "protocol=https\nhost=\(host)\n\(user)password=\(credential.secret)\n\n"
        _ = try await runner.run(extraArguments + ["credential", "reject"], input: Data(input.utf8),
                                 isQuery: false, environment: Self.silent)
    }
}
