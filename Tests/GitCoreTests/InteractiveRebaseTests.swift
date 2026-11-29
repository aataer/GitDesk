import Foundation
import Testing
@testable import GitCore

struct InteractiveRebaseTests {
    let directory: URL
    let repository: Repository

    init() async throws {
        directory = URL.temporaryDirectory.appending(path: "GitCoreRebase-\(UUID().uuidString)")
        repository = try await Repository.initialize(at: directory)
        for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")] {
            _ = try await repository.git.run(["config", key, value], isQuery: false)
        }
        for name in ["A", "B", "C", "D"] {
            try Data("\(name)\n".utf8).write(to: directory.appending(path: "\(name).txt"))
            try await repository.stageAll()
            try await repository.commit(message: "Add \(name)", amend: false)
        }
    }

    private func subjects() async throws -> [String] {
        try await repository.log().map(\.subject)
    }

    @Test func reordersRewordsFixesUpAndDrops() async throws {
        let history = try await repository.log() // D, C, B, A
        let b = try #require(history.first { $0.subject == "Add B" })
        var steps = try await repository.commitsForRebase(from: b).map { RebaseStep(commit: $0) }
        #expect(steps.map(\.commit.subject) == ["Add B", "Add C", "Add D"])

        // B → reworded, D moved above C, C folded into D.
        steps[0].action = .reword
        steps[0].message = "Add B (renamed)\n\nWith a body."
        steps.swapAt(1, 2)
        steps[2].action = .fixup

        try await repository.interactiveRebase(steps)

        #expect(try await subjects() == ["Add D", "Add B (renamed)", "Add A"])
        let head = try #require(try await repository.log(limit: 1).first)
        let files = try await repository.commitDetail(sha: head.sha).changedFiles.map(\.path)
        #expect(Set(files) == ["C.txt", "D.txt"])
        let reworded = try #require(try await repository.log().first { $0.subject.hasPrefix("Add B") })
        #expect(try await repository.commitDetail(sha: reworded.sha).message == "Add B (renamed)\n\nWith a body.")
        #expect(try await repository.status().operation == nil)
    }

    @Test func squashKeepsBothMessagesAndDropRemovesTheCommit() async throws {
        let history = try await repository.log()
        let c = try #require(history.first { $0.subject == "Add C" })
        var steps = try await repository.commitsForRebase(from: c).map { RebaseStep(commit: $0) }
        steps[1].action = .squash // D into C

        try await repository.interactiveRebase(steps)
        let head = try #require(try await repository.log(limit: 1).first)
        let message = try await repository.commitDetail(sha: head.sha).message
        #expect(message.contains("Add C") && message.contains("Add D"))
        #expect(message.contains("#") == false) // git's comment lines are stripped

        let b = try #require(try await repository.log().first { $0.subject == "Add B" })
        let dropSteps = try await repository.commitsForRebase(from: b).map {
            RebaseStep(commit: $0, action: $0.subject == "Add B" ? .drop : .pick)
        }
        try await repository.interactiveRebase(dropSteps)
        #expect(try await subjects().contains("Add B") == false)
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "B.txt").path(percentEncoded: false)) == false)
    }

    @Test func rejectsPlansThatCannotWork() async throws {
        let first = try #require(try await repository.log().last) // root commit
        let steps = try await repository.commitsForRebase(from: first).map { RebaseStep(commit: $0) }
        #expect(steps.count == 4)

        var combinesFirst = steps
        combinesFirst[0].action = .squash
        await #expect(throws: InteractiveRebaseError.firstStepCombines) {
            try await repository.interactiveRebase(combinesFirst)
        }
        let allDropped = steps.map { RebaseStep(commit: $0.commit, action: .drop) }
        await #expect(throws: InteractiveRebaseError.nothingLeft) {
            try await repository.interactiveRebase(allDropped)
        }
        // Rewording the root commit works (uses --root).
        var rewordRoot = steps
        rewordRoot[0].action = .reword
        rewordRoot[0].message = "Initial"
        try await repository.interactiveRebase(rewordRoot)
        #expect(try await subjects().last == "Initial")
    }
}

/// History: Base ─ A ─ B ─ M ─ D ─ E, where M merges a side branch (C, branched off Base).
struct InteractiveRebaseMergeTests {
    let directory: URL
    let repository: Repository

    init() async throws {
        directory = URL.temporaryDirectory.appending(path: "GitCoreRebaseMerges-\(UUID().uuidString)")
        repository = try await Repository.initialize(at: directory)
        for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")] {
            _ = try await repository.git.run(["config", key, value], isQuery: false)
        }
        try await add("Base")
        _ = try await repository.git.run(["branch", "side"], isQuery: false)
        try await add("A")
        try await add("B")
        _ = try await repository.git.run(["switch", "--quiet", "side"], isQuery: false)
        try await add("C")
        _ = try await repository.git.run(["switch", "--quiet", "-"], isQuery: false)
        _ = try await repository.git.run(["merge", "--no-ff", "--quiet", "-m", "Merge side", "side"], isQuery: false)
        try await add("D")
        try await add("E")
    }

    private func add(_ name: String) async throws {
        try Data("\(name)\n".utf8).write(to: directory.appending(path: "\(name).txt"))
        try await repository.stageAll()
        try await repository.commit(message: "Add \(name)", amend: false)
    }

    private func steps() async throws -> [RebaseStep] {
        let a = try #require(try await repository.log().first { $0.subject == "Add A" })
        return try await repository.commitsForRebase(from: a).map { RebaseStep(commit: $0) }
    }

    @Test func rewordsAndFixesUpWhileKeepingTheMerge() async throws {
        var plan = try await steps()
        #expect(Set(plan.map(\.commit.subject)) == ["Add A", "Add B", "Add C", "Merge side", "Add D", "Add E"])
        func index(_ subject: String) throws -> Int { try #require(plan.firstIndex { $0.commit.subject == subject }) }

        plan[try index("Add A")].action = .reword
        plan[try index("Add A")].message = "Add A, renamed"
        plan[try index("Merge side")].action = .reword
        plan[try index("Merge side")].message = "Merge the side branch"
        plan[try index("Add E")].action = .fixup // into D
        plan[try index("Add B")].action = .drop

        try await repository.interactiveRebase(plan)

        let firstParent = try await repository.git.run(["log", "--first-parent", "--format=%s"]).text
            .split(separator: "\n").map(String.init)
        #expect(firstParent == ["Add D", "Merge the side branch", "Add A, renamed", "Add Base"])
        let merge = try #require(try await repository.log().first { $0.subject == "Merge the side branch" })
        #expect(merge.isMerge)
        #expect(try await repository.log().contains { $0.subject == "Add C" })
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "E.txt").path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "B.txt").path(percentEncoded: false)) == false)
        #expect(try await repository.status().operation == nil)
    }

    @Test func droppingAllOfAMergedBranchNeverRewordsAnotherCommit() async throws {
        var plan = try await steps()
        plan[plan.firstIndex { $0.commit.subject == "Add C" }!].action = .drop
        plan[plan.firstIndex { $0.commit.isMerge }!].action = .reword
        plan[plan.firstIndex { $0.commit.isMerge }!].message = "Renamed merge"

        try await repository.interactiveRebase(plan)
        let subjects = try await repository.log().map(\.subject)
        #expect(subjects == ["Add E", "Add D", "Add B", "Add A", "Add Base"])
    }

    @Test func refusesCombiningAcrossBranches() async throws {
        let plan = try await steps()
        let merge = try #require(plan.first { $0.commit.isMerge })
        let d = try #require(plan.first { $0.commit.subject == "Add D" })
        let b = try #require(plan.first { $0.commit.subject == "Add B" })
        let e = try #require(plan.first { $0.commit.subject == "Add E" })
        #expect(RebasePlanRules.allowedActions(for: merge, in: plan) == [.pick, .reword])
        #expect(RebasePlanRules.allowedActions(for: d, in: plan).contains(.fixup) == false) // parent is the merge
        #expect(RebasePlanRules.allowedActions(for: b, in: plan).contains(.squash))
        #expect(RebasePlanRules.allowedActions(for: e, in: plan).contains(.squash))

        var bad = plan
        bad[bad.firstIndex { $0.id == d.id }!].action = .fixup
        await #expect(throws: InteractiveRebaseError.cannotCombineAcrossBranches) {
            try await repository.interactiveRebase(bad)
        }
        var droppedMerge = plan
        droppedMerge[droppedMerge.firstIndex { $0.id == merge.id }!].action = .drop
        await #expect(throws: InteractiveRebaseError.mergeCanOnlyBeKeptOrReworded) {
            try await repository.interactiveRebase(droppedMerge)
        }
    }

    @Test func editorScriptRefusesACombineThatDoesNotFollowItsParent() async throws {
        // Bypass the Swift-side rules: the script must still stop git before anything changes.
        let before = try await repository.resolve("HEAD")
        let plan = try await steps()
        let c = try #require(plan.first { $0.commit.subject == "Add C" })
        // C's parent (Base) is the rebase base, not a pick in the todo.
        let work = repository.gitDirectoryURL.appending(path: "gitdesk-rebase-test", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        var forced = plan
        forced[forced.firstIndex { $0.id == c.id }!].action = .fixup
        await #expect(throws: InteractiveRebaseError.cannotCombineAcrossBranches) {
            try await repository.rebasePreservingMergesForTesting(forced, work: work)
        }
        #expect(try await repository.resolve("HEAD") == before)
        #expect(try await repository.status().operation == nil)
    }
}
