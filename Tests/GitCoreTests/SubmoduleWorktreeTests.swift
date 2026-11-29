import Foundation
import Testing
@testable import GitCore

struct SubmoduleWorktreeParserTests {
    @Test func parsesSubmoduleStatusWithNamesAndURLs() {
        let sha = String(repeating: "a", count: 40)
        let status = """
         \(sha) vendor/lib (heads/main)
        -\(sha) vendor/not cloned
        +\(sha) tools/x (v1.0-2-gabc)
        """
        let gitmodules = "submodule.lib.path\nvendor/lib\0submodule.lib.url\nhttps://example.com/lib.git\0"
        let submodules = SubmoduleParser.parse(status: status, gitmodules: gitmodules)
        #expect(submodules.map(\.path) == ["vendor/lib", "vendor/not cloned", "tools/x"])
        #expect(submodules.map(\.state) == [.upToDate, .uninitialized, .outOfSync])
        #expect(submodules[0].name == "lib")
        #expect(submodules[0].url == "https://example.com/lib.git")
    }

    @Test func parsesWorktreeList() {
        let output = "worktree /src/app\0HEAD abc\0branch refs/heads/main\0\0worktree /src/app-fix\0HEAD def\0detached\0locked moving disks\0\0"
        let worktrees = WorktreeParser.parse(output)
        #expect(worktrees.count == 2)
        #expect(worktrees[0].isMain)
        #expect(worktrees[0].branch == "main")
        #expect(worktrees[1].isDetached)
        #expect(worktrees[1].isLocked)
        #expect(worktrees[1].lockReason == "moving disks")
        #expect(worktrees[1].name == "app-fix")
    }
}

struct SubmoduleWorktreeIntegrationTests {
    let base: URL
    let repository: Repository

    init() async throws {
        base = URL.temporaryDirectory.appending(path: "GitCoreSub-\(UUID().uuidString)")
        repository = try await Repository.initialize(at: base.appending(path: "main"))
        for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")] {
            _ = try await repository.git.run(["config", key, value], isQuery: false)
        }
        try Data("x\n".utf8).write(to: repository.rootURL.appending(path: "x.txt"))
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)
    }

    @Test func addsAndRemovesWorktrees() async throws {
        let folder = base.appending(path: "main-feature", directoryHint: .isDirectory)
        try await repository.addWorktree(at: folder, branch: "feature", newBranch: true)
        var worktrees = try await repository.worktrees()
        #expect(worktrees.count == 2)
        let linked = try #require(worktrees.first { !$0.isMain })
        #expect(linked.branch == "feature")

        let opened = try await Repository.open(at: folder)
        #expect(try await opened.status().branch.headName == "feature")

        try await repository.removeWorktree(linked, force: false)
        worktrees = try await repository.worktrees()
        #expect(worktrees.count == 1)
    }

    @Test func listsAndInitializesSubmodules() async throws {
        let library = try await Repository.initialize(at: base.appending(path: "lib"))
        for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")] {
            _ = try await library.git.run(["config", key, value], isQuery: false)
        }
        try Data("lib\n".utf8).write(to: library.rootURL.appending(path: "lib.txt"))
        try await library.stageAll()
        try await library.commit(message: "Lib", amend: false)

        // Local-path submodules need file transport, which git (rightly) only allows when asked.
        _ = try await repository.git.run(["-c", "protocol.file.allow=always", "submodule", "add", "--quiet",
                                          library.rootURL.path(percentEncoded: false), "vendor/lib"], isQuery: false)
        try await repository.commit(message: "Add lib", amend: false)
        var submodules = try await repository.submodules()
        #expect(submodules.map(\.path) == ["vendor/lib"])
        #expect(submodules.first?.state == .upToDate)

        _ = try await repository.git.run(["submodule", "deinit", "--force", "--quiet", "vendor/lib"], isQuery: false)
        submodules = try await repository.submodules()
        #expect(submodules.first?.state == .uninitialized)
        // deinit keeps the clone in .git/modules, so initializing again needs no network.
        try await repository.updateSubmodules()
        #expect(try await repository.submodules().first?.state == .upToDate)
    }
}

struct StagedChangesSummaryTests {
    @Test func limitsThePatchAtFileBoundaries() async throws {
        let directory = URL.temporaryDirectory.appending(path: "GitCoreSummary-\(UUID().uuidString)")
        let repository = try await Repository.initialize(at: directory)
        for name in ["a", "b", "c"] {
            try Data(String(repeating: "\(name) line\n", count: 40).utf8).write(to: directory.appending(path: "\(name).txt"))
        }
        try await repository.stageAll()

        let all = try await repository.stagedChangesSummary(characterLimit: 100_000)
        #expect(all.totalFiles == 3 && all.includedFiles == 3 && !all.isTruncated)
        #expect(all.stat.contains("a.txt") && all.patch.contains("+c line"))

        let limited = try await repository.stagedChangesSummary(characterLimit: all.patch.count / 2)
        #expect(limited.isTruncated)
        #expect(limited.includedFiles == 1)
        #expect(limited.patch.hasPrefix("diff --git a/a.txt"))
        #expect(!limited.patch.contains("b.txt"))
        #expect(limited.stat.contains("c.txt")) // the overview still lists every file
    }
}
