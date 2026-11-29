import Foundation

/// Things in a repository that make git run programs: config keys pointing at commands, and hooks.
///
/// A repository you cloned can't contain these (clone never copies .git/config or hooks), but one you
/// downloaded as an archive, got on a USB stick, or that another app prepared can. Running even
/// `git status` in such a repository can execute them, so GitDesk asks before running any git
/// command there (like VS Code's workspace trust).
public struct RepositoryTrustReport: Sendable, Hashable {
    /// `key = value` lines from the repository's own config that can run programs.
    public let riskyConfig: [String]
    /// Executable hook files in the repository (`.git/hooks` or `core.hooksPath`).
    public let hooks: [String]

    public var isEmpty: Bool { riskyConfig.isEmpty && hooks.isEmpty }

    /// Stable identity of what was reviewed: trust is asked again if any of it changes.
    public var fingerprint: String { (riskyConfig + hooks.map { "hook:\($0)" }).sorted().joined(separator: "\n") }

    public init(riskyConfig: [String], hooks: [String]) {
        self.riskyConfig = riskyConfig
        self.hooks = hooks
    }
}

public enum RepositoryTrust {
    /// Config keys (lowercased; three-part patterns match any subsection) whose value is a program
    /// git may run, or that pull in other config files.
    static let riskyKeyPatterns: [String] = [
        "core.fsmonitor", "core.sshcommand", "core.hookspath", "core.pager", "core.editor", "core.askpass",
        "core.gitproxy", "sequence.editor", "gpg.program", "gpg.*.program", "credential.helper",
        "credential.*.helper", "diff.external", "diff.*.textconv", "diff.*.command", "merge.*.driver",
        "filter.*.clean", "filter.*.smudge", "filter.*.process", "uploadpack.packobjectshook",
        "remote.*.uploadpack", "remote.*.receivepack", "protocol.allow", "protocol.*.allow",
        "include.path", "includeif.*.path",
    ]

    static func isRisky(key: String, value: String) -> Bool {
        let key = key.lowercased()
        // `core.fsmonitor = true/false` selects git's built-in daemon; only a path runs a program.
        if key == "core.fsmonitor", ["true", "false", "yes", "no", "1", "0", ""].contains(value.lowercased()) {
            return false
        }
        return riskyKeyPatterns.contains { matches(key, pattern: $0) }
    }

    private static func matches(_ key: String, pattern: String) -> Bool {
        let keyParts = key.split(separator: ".", omittingEmptySubsequences: false)
        let patternParts = pattern.split(separator: ".", omittingEmptySubsequences: false)
        guard let first = patternParts.first, let last = patternParts.last,
              keyParts.first == first, keyParts.last == last else { return false }
        if patternParts.count == 2 { return keyParts.count == 2 }
        return keyParts.count >= 3 // section.<any subsection>.name
    }

    /// Reads the repository's own config and hooks. Never runs anything from the repository:
    /// `git config --list` only parses files.
    ///
    /// Both the repository config and the per-worktree `config.worktree` count (the latter applies
    /// when `extensions.worktreeConfig` is on, also in the main worktree). Hooks live in the common
    /// git directory, which for a linked worktree is not the worktree's own git directory.
    @concurrent
    public static func report(for repository: Repository) async throws -> RepositoryTrustReport {
        let output = try await repository.git.run(["config", "--list", "--show-scope", "-z"])
        var risky: [String] = []
        let fields = output.text.split(separator: "\0", omittingEmptySubsequences: false)
        var index = 0
        while index + 1 < fields.count {
            let scope = fields[index], entry = fields[index + 1]
            index += 2
            guard scope == "local" || scope == "worktree" else { continue }
            let parts = entry.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            let key = String(parts[0])
            let value = parts.count > 1 ? String(parts[1]) : ""
            if isRisky(key: key, value: value) { risky.append("\(key) = \(value)") }
        }

        var hookDirectories = [repository.commonDirectoryURL.appending(path: "hooks", directoryHint: .isDirectory)]
        if let custom = risky.first(where: { $0.lowercased().hasPrefix("core.hookspath = ") }) {
            let path = String(custom.dropFirst("core.hookspath = ".count))
            let url = path.hasPrefix("/") ? URL(filePath: path) : repository.rootURL.appending(path: path)
            hookDirectories.append(url)
        }
        let fileManager = FileManager.default
        var hooks: [String] = []
        for directory in hookDirectories {
            let files = (try? fileManager.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
            for file in files where !file.hasSuffix(".sample") {
                let path = directory.appending(path: file).path(percentEncoded: false)
                if fileManager.isExecutableFile(atPath: path) { hooks.append(path) }
            }
        }
        return RepositoryTrustReport(riskyConfig: risky.sorted(), hooks: hooks.sorted())
    }
}
