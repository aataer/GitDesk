import Foundation
import GitCore
import Testing
@testable import GitDesk

/// Undo for git actions, against a real throwaway repository.
@MainActor
struct UndoTests {
    let directory: URL
    let model: RepositoryModel

    init() async throws {
        directory = URL.temporaryDirectory.appending(path: "GitDeskUndo-\(UUID().uuidString)")
        let repository = try await Repository.initialize(at: directory)
        let runner = GitRunner(executableURL: try GitLocator.locate(), workingDirectory: directory)
        for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")] {
            _ = try await runner.run(["config", key, value], isQuery: false)
        }
        try Data("base\n".utf8).write(to: directory.appending(path: "a.txt"))
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)
        model = try await RepositoryModel.open(at: directory)
    }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: directory.appending(path: "a.txt"))
    }

    @Test func undoingACommitRestoresStagedChangesAndMessage() async throws {
        let base = model.status.branch.headOID
        try write("changed\n")
        try await model.repository.stageAll()
        await model.refresh(reloadHistory: false)

        model.commitSummary = "Change a"
        model.commitDescription = "Details"
        await model.commit()?.value

        let entry = try #require(model.undoToast)
        #expect(entry.message == "Committed “Change a”")
        #expect(model.status.branch.headOID != base)
        #expect(model.commitSummary.isEmpty)

        await model.undo(entry).value
        #expect(model.status.branch.headOID == base)
        #expect(model.status.staged.map(\.path) == ["a.txt"])
        #expect(model.commitSummary == "Change a")
        #expect(model.commitDescription == "Details")
        #expect(model.presentedError == nil)
    }

    @Test func undoRefusesWhenHeadMovedSince() async throws {
        try write("one\n")
        try await model.repository.stageAll()
        await model.refresh(reloadHistory: false)
        model.commitSummary = "One"
        await model.commit()?.value
        let entry = try #require(model.undoToast)

        // Someone commits again (e.g. in Terminal); undoing "One" now would discard "Two".
        try write("two\n")
        try await model.repository.stageAll()
        try await model.repository.commit(message: "Two", amend: false)

        await model.undo(entry).value
        #expect(model.presentedError?.title == "Couldn't undo")
        #expect(try await model.repository.log(limit: 1).first?.subject == "Two")
    }

    @Test func undoingABranchDeletionRestoresIt() async throws {
        let created = await model.createBranch(named: "feature", from: nil, switchToIt: false)
        #expect(created)
        let branch = try #require(model.localBranches.first { $0.name == "feature" })

        model.branchPendingDeletion = branch
        await model.confirmDeleteBranch()?.value
        #expect(model.localBranches.contains { $0.name == "feature" } == false)

        await model.undo(try #require(model.undoToast)).value
        #expect(model.localBranches.first { $0.name == "feature" }?.sha == branch.sha)
    }

    @Test func undoingAStashDropBringsItBack() async throws {
        try write("wip\n")
        try await model.repository.stash(message: "WIP")
        await model.refresh(reloadHistory: false)
        let stash = try #require(model.stashes.first)

        model.stashPendingDrop = stash
        await model.confirmDropStash()?.value
        #expect(model.stashes.isEmpty)

        await model.undo(try #require(model.undoToast)).value
        #expect(model.stashes.map(\.sha) == [stash.sha])
    }
}

@MainActor
struct InteractiveRebaseModelTests {
    @Test func rewritingHistoryCanBeUndone() async throws {
        let directory = URL.temporaryDirectory.appending(path: "GitDeskRebase-\(UUID().uuidString)")
        let repository = try await Repository.initialize(at: directory)
        for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")] {
            _ = try await GitRunner(executableURL: try GitLocator.locate(), workingDirectory: directory)
                .run(["config", key, value], isQuery: false)
        }
        for name in ["A", "B", "C"] {
            try Data(name.utf8).write(to: directory.appending(path: name))
            try await repository.stageAll()
            try await repository.commit(message: "Add \(name)", amend: false)
        }
        let model = try await RepositoryModel.open(at: directory)
        let original = model.status.branch.headOID
        let b = try #require(try await repository.log().first { $0.subject == "Add B" })
        var steps = try await repository.commitsForRebase(from: b).map { RebaseStep(commit: $0) }
        steps[1].action = .drop // drop C

        await model.runInteractiveRebase(steps).value
        #expect(try await repository.log().map(\.subject) == ["Add B", "Add A"])

        await model.undo(try #require(model.undoToast)).value
        #expect(model.status.branch.headOID == original)
        #expect(try await repository.log().map(\.subject) == ["Add C", "Add B", "Add A"])
    }
}
