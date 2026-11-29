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
