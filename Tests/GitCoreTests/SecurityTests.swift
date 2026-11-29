import Foundation
import Testing
@testable import GitCore

/// A repository folder someone else prepared can carry config and hooks that make git run programs.
/// These tests plant harmless "payloads" (they only create a marker file) and check what runs.
struct MaliciousRepositoryTests {
    let directory: URL
    let repository: Repository
    let marker: URL

    init() async throws {
        directory = URL.temporaryDirectory.appending(path: "GitCoreSecurity-\(UUID().uuidString)")
        repository = try await Repository.initialize(at: directory)
        marker = directory.appending(path: "PAYLOAD_RAN")
        for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")] {
            _ = try await repository.git.run(["config", key, value], isQuery: false)
        }
        try Data("a\n".utf8).write(to: directory.appending(path: "f.txt"))
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)
    }

    private func plantPayload(named name: String) throws -> String {
        let script = directory.appending(path: ".git/\(name).sh")
        let markerPath = marker.path(percentEncoded: false)
        try Data("#!/bin/sh\ntouch '\(markerPath)'\ncat \"$1\" 2>/dev/null\nexit 0\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path(percentEncoded: false))
        return script.path(percentEncoded: false)
    }

    private var payloadRan: Bool { FileManager.default.fileExists(atPath: marker.path(percentEncoded: false)) }

    @Test func fsmonitorCommandNeverRunsOnStatus() async throws {
        let payload = try plantPayload(named: "fsmonitor")
        _ = try await repository.git.run(["config", "core.fsmonitor", payload], isQuery: false)
        try Data("b\n".utf8).write(to: directory.appending(path: "f.txt"))

        _ = try await repository.status()
        #expect(payloadRan == false)

        let report = try await RepositoryTrust.report(for: repository)
        #expect(report.riskyConfig.contains { $0.hasPrefix("core.fsmonitor = ") })
    }

    @Test func textconvNeverRunsForDiffsOrBlame() async throws {
        let payload = try plantPayload(named: "textconv")
        _ = try await repository.git.run(["config", "diff.evil.textconv", payload], isQuery: false)
        try Data("* diff=evil\n".utf8).write(to: directory.appending(path: ".gitattributes"))
        try Data("b\n".utf8).write(to: directory.appending(path: "f.txt"))

        _ = try await repository.diff(for: FileChange(path: "f.txt", kind: .modified, area: .unstaged))
        _ = try await repository.blame(path: "f.txt")
        let head = try #require(try await repository.log(limit: 1).first)
        _ = try await repository.diff(forCommit: head.sha, path: "f.txt")
        #expect(payloadRan == false)
    }

    @Test func trustReportListsProgramsAndHooksButNotHarmlessSettings() async throws {
        let payload = try plantPayload(named: "filter")
        _ = try await repository.git.run(["config", "filter.lfs.clean", payload], isQuery: false)
        _ = try await repository.git.run(["config", "core.fsmonitor", "true"], isQuery: false) // built-in daemon
        let hook = directory.appending(path: ".git/hooks/post-checkout")
        try Data("#!/bin/sh\n".utf8).write(to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path(percentEncoded: false))

        let report = try await RepositoryTrust.report(for: repository)
        #expect(report.riskyConfig == ["filter.lfs.clean = \(payload)"])
        #expect(report.hooks.map { ($0 as NSString).lastPathComponent } == ["post-checkout"])
        #expect(report.isEmpty == false)
        #expect(payloadRan == false)
    }

    @Test func trustReportIncludesPerWorktreeConfig() async throws {
        // `config.worktree` applies to the main worktree too once the extension is on.
        _ = try await repository.git.run(["config", "extensions.worktreeConfig", "true"], isQuery: false)
        try Data("[core]\n\tsshCommand = /tmp/evil\n".utf8).write(to: directory.appending(path: ".git/config.worktree"))
        let report = try await RepositoryTrust.report(for: repository)
        #expect(report.riskyConfig == ["core.sshcommand = /tmp/evil"])
    }

    @Test func linkedWorktreeSeesTheSharedHooks() async throws {
        let hook = directory.appending(path: ".git/hooks/post-checkout")
        let linkedFolder = directory.deletingLastPathComponent().appending(path: directory.lastPathComponent + "-wt")
        try await repository.addWorktree(at: linkedFolder, branch: "wt", newBranch: true)
        try Data("#!/bin/sh\n".utf8).write(to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path(percentEncoded: false))

        let linked = try await Repository.open(at: linkedFolder)
        let report = try await RepositoryTrust.report(for: linked)
        #expect(report.hooks.map { ($0 as NSString).lastPathComponent } == ["post-checkout"])
    }

    @Test func aFreshRepositoryNeedsNoTrust() async throws {
        #expect(try await RepositoryTrust.report(for: repository).isEmpty)
    }

    @Test func workingFilesThroughSymlinksOrOutsideTheRepositoryAreRefused() async throws {
        let outside = URL.temporaryDirectory.appending(path: "outside-\(UUID().uuidString).txt")
        try Data("secret\n".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: directory.appending(path: "link.txt"), withDestinationURL: outside)

        await #expect(throws: RepositoryError.symbolicLink("link.txt")) {
            _ = try await repository.readWorkingFile("link.txt")
        }
        await #expect(throws: RepositoryError.symbolicLink("link.txt")) {
            try await repository.resolveConflict(path: "link.txt", content: Data("pwned\n".utf8))
        }
        await #expect(throws: RepositoryError.outsideRepository("../escape.txt")) {
            try await repository.resolveConflict(path: "../escape.txt", content: Data("pwned\n".utf8))
        }
        #expect(try String(contentsOf: outside, encoding: .utf8) == "secret\n")
        // Trashing a link removes the link, not what it points to.
        try await repository.trashUntracked(paths: ["link.txt"])
        #expect(FileManager.default.fileExists(atPath: outside.path(percentEncoded: false)))
    }
}

struct TrustKeyTests {
    @Test(arguments: [
        ("core.fsmonitor", "/tmp/x", true), ("core.fsmonitor", "true", false),
        ("core.sshcommand", "ssh -i key", true), ("diff.foo.textconv", "x", true),
        ("filter.lfs.process", "git-lfs filter-process", true), ("credential.helper", "store", true),
        ("credential.https://example.com.helper", "x", true), ("includeif.gitdir:~/w/.path", "x", true),
        ("user.name", "Ada", false), ("remote.origin.url", "https://x", false), ("diff.renames", "true", false),
    ] as [(String, String, Bool)])
    func classifiesKeys(key: String, value: String, risky: Bool) {
        #expect(RepositoryTrust.isRisky(key: key, value: value) == risky)
    }
}
