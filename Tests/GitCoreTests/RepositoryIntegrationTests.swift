import Foundation
import Synchronization
import Testing
@testable import GitCore

/// Runs real git against a throwaway repository in the temporary directory.
struct RepositoryIntegrationTests {
    let directory: URL
    let repository: Repository

    init() async throws {
        directory = URL.temporaryDirectory.appending(path: "GitCoreTests-\(UUID().uuidString)")
        repository = try await Repository.initialize(at: directory)
        // Identity is local to the throwaway repo, never the user's global config.
        _ = try await repository.git.run(["config", "user.name", "Test"], isQuery: false)
        _ = try await repository.git.run(["config", "user.email", "test@example.com"], isQuery: false)
        _ = try await repository.git.run(["config", "commit.gpgsign", "false"], isQuery: false)
    }

    private func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: directory.appending(path: name))
    }

    @Test func stageCommitAndReadHistory() async throws {
        try write("hello\n", to: "a.txt")

        var status = try await repository.status()
        #expect(status.branch.hasCommits == false)
        #expect(status.unstaged.map(\.kind) == [.untracked])

        try await repository.stage(paths: ["a.txt"])
        status = try await repository.status()
        #expect(status.staged.map(\.path) == ["a.txt"])

        try await repository.commit(message: "First commit\n\nWith a body.", amend: false)
        status = try await repository.status()
        #expect(status.isClean)
        #expect(status.branch.hasCommits)

        let commits = try await repository.log()
        #expect(commits.map(\.subject) == ["First commit"])
        let detail = try await repository.commitDetail(sha: try #require(commits.first).sha)
        #expect(detail.message == "First commit\n\nWith a body.")
        #expect(detail.changedFiles.map(\.path) == ["a.txt"])
    }

    @Test func stagesAndUnstagesASingleHunk() async throws {
        let original = (1...30).map { "line \($0)" }.joined(separator: "\n") + "\n"
        try write(original, to: "file.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)

        // Two edits far apart → two hunks.
        var lines = original.split(separator: "\n").map(String.init)
        lines[1] = "changed top"
        lines[27] = "changed bottom"
        try write(lines.joined(separator: "\n") + "\n", to: "file.txt")

        let change = FileChange(path: "file.txt", kind: .modified, area: .unstaged)
        let diff = try await repository.diff(for: change)
        #expect(diff.hunks.count == 2)

        try await repository.apply(patch: try #require(diff.patch(for: diff.hunks[0])), target: .stage)

        let staged = try await repository.diff(for: FileChange(path: "file.txt", kind: .modified, area: .staged))
        #expect(staged.hunks.count == 1)
        #expect(staged.hunks[0].lines.contains { $0.text == "changed top" })
        let remaining = try await repository.diff(for: change)
        #expect(remaining.hunks.count == 1)
        #expect(remaining.hunks[0].lines.contains { $0.text == "changed bottom" })

        try await repository.apply(patch: try #require(staged.patch(for: staged.hunks[0])), target: .unstage)
        let status = try await repository.status()
        #expect(status.staged.isEmpty)
    }

    @Test func stagesUnstagesAndDiscardsIndividualLines() async throws {
        try write("a\nb\nc\n", to: "lines.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)
        try write("a\nB1\nB2\nc\nnew\n", to: "lines.txt") // b → B1, B2 and a new last line

        let unstaged = FileChange(path: "lines.txt", kind: .modified, area: .unstaged)
        let diff = try await repository.diff(for: unstaged)
        let hunk = try #require(diff.hunks.first)
        let b1 = try #require(hunk.lines.first { $0.text == "B1" })
        let removedB = try #require(hunk.lines.first { $0.text == "b" && $0.kind == .deletion })

        // Stage only "-b" and "+B1": the index becomes a, B1, c.
        let stagePatch = try #require(diff.patch(for: hunk, selecting: [b1.id, removedB.id], direction: .forward))
        try await repository.apply(patch: stagePatch, target: .stage)
        let index = try await repository.git.run(["show", ":lines.txt"])
        #expect(index.text == "a\nB1\nc\n")

        // Unstage "+B1" again from the staged diff: the index becomes a, c.
        let staged = try await repository.diff(for: FileChange(path: "lines.txt", kind: .modified, area: .staged))
        let stagedHunk = try #require(staged.hunks.first)
        let stagedB1 = try #require(stagedHunk.lines.first { $0.text == "B1" })
        let unstagePatch = try #require(staged.patch(for: stagedHunk, selecting: [stagedB1.id], direction: .reverse))
        try await repository.apply(patch: unstagePatch, target: .unstage)
        #expect(try await repository.git.run(["show", ":lines.txt"]).text == "a\nc\n")

        // Discard only "+new" from the working tree.
        let current = try await repository.diff(for: unstaged)
        let currentHunk = try #require(current.hunks.last)
        let newLine = try #require(currentHunk.lines.first { $0.text == "new" })
        let discardPatch = try #require(current.patch(for: currentHunk, selecting: [newLine.id], direction: .reverse))
        try await repository.apply(patch: discardPatch, target: .discard)
        let file = try String(contentsOf: directory.appending(path: "lines.txt"), encoding: .utf8)
        #expect(file == "a\nB1\nB2\nc\n")
    }

    @Test func createsAndSwitchesBranches() async throws {
        try write("x\n", to: "x.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)

        try await repository.createBranch(named: "feature/login", from: nil, switchToIt: true)
        var branches = try await repository.branches()
        #expect(branches.first(where: \.isCurrent)?.name == "feature/login")

        await #expect(throws: RepositoryError.self) {
            try await repository.createBranch(named: "bad..name", from: nil, switchToIt: false)
        }

        let main = try #require(branches.first { $0.name != "feature/login" })
        try await repository.switchTo(branch: main)
        branches = try await repository.branches()
        #expect(branches.first(where: \.isCurrent)?.name == main.name)
    }

    @Test func untrackedDiffAndFailingCommandReportsStderr() async throws {
        try write("new\n", to: "new.txt")
        let diff = try await repository.diff(for: FileChange(path: "new.txt", kind: .untracked, area: .untracked))
        #expect(diff.isNewFile)
        #expect(diff.additions == 1)

        let error = await #expect(throws: GitError.self) {
            try await repository.commit(message: "nothing staged", amend: false)
        }
        #expect(error?.exitCode == 1)
    }

    /// Editors often create a file empty and fill it a moment later; the status line stays `??`
    /// both times, so only the diff tells them apart.
    @Test func emptyNewFileThenFilled() async throws {
        try write("", to: "index.html")
        let change = FileChange(path: "index.html", kind: .untracked, area: .untracked)
        let empty = try await repository.diff(for: change)
        #expect(empty.isNewFile && empty.isEmpty)
        let statusBefore = try await repository.status()

        try write("<html>\n</html>\n", to: "index.html")
        #expect(try await repository.status() == statusBefore)
        #expect(try await repository.diff(for: change).additions == 2)
    }

    @Test func cloneReportsProgress() async throws {
        try write("x\n", to: "x.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)

        let updates = Mutex<[GitProgress]>([])
        let destination = URL.temporaryDirectory.appending(path: "GitCoreClone-\(UUID().uuidString)")
        // file:// forces the real transport (a plain path would just hard-link objects, silently).
        let clone = try await Repository.clone(from: directory.absoluteString, to: destination,
                                               progress: { update in updates.withLock { $0.append(update) } })
        #expect(try await clone.log().map(\.subject) == ["Base"])
        #expect(updates.withLock { $0 }.contains { $0.phase == "Receiving objects" })
    }

    @Test func cancellationTerminatesTheProcess() async throws {
        let clock = ContinuousClock()
        let start = clock.now
        let task = Task {
            // A shell alias: the orphaned `sleep` keeps the pipes open after git is terminated,
            // which is exactly the situation that must not hang the app.
            try await repository.git.run(["-c", "alias.slow=!sleep 30", "slow"])
        }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(clock.now - start < .seconds(5))
    }
}
