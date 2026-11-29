import Foundation

/// Reads and writes `git config --global` (the user's ~/.gitconfig).
public enum GitGlobalConfig {
    @concurrent
    public static func value(for key: String) async -> String? {
        guard let runner = try? runner(),
              let output = try? await runner.run(["config", "--global", "--get", key]) else { return nil }
        let value = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    @concurrent
    public static func setValue(_ value: String, for key: String) async throws {
        _ = try await runner().run(["config", "--global", key, value], isQuery: false)
    }

    private static func runner() throws -> GitRunner {
        GitRunner(executableURL: try GitLocator.locate(), workingDirectory: .homeDirectory)
    }
}
