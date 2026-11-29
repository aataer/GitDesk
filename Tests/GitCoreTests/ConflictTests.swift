import Foundation
import Testing
@testable import GitCore

struct ConflictParserTests {
    @Test func parsesBlocksLabelsAndBase() throws {
        let text = """
        top
        <<<<<<< HEAD
        ours 1
        ||||||| base
        original
        =======
        theirs 1
        theirs 2
        >>>>>>> feature/x
        bottom

        """
        let document = ConflictParser.parse(text)
        let block = try #require(document.conflicts.first)
        #expect(document.conflicts.count == 1)
        #expect(block.oursLabel == "HEAD")
        #expect(block.theirsLabel == "feature/x")
        #expect(block.ours == "ours 1\n")
        #expect(block.base == "original\n")
        #expect(block.theirs == "theirs 1\ntheirs 2\n")

        #expect(document.resolved(with: [:]) == nil)
        #expect(document.resolved(with: [0: .theirs]) == "top\ntheirs 1\ntheirs 2\nbottom\n")
        #expect(document.resolved(with: [0: .oursThenTheirs]) == "top\nours 1\ntheirs 1\ntheirs 2\nbottom\n")
    }

    @Test func keepsCRLFAndIgnoresLookalikes() throws {
        let text = "a\r\n<<<<<<< HEAD\r\nx\r\n=======\r\ny\r\n>>>>>>> b\r\n======== not a marker\r\n"
        let document = ConflictParser.parse(text)
        #expect(document.conflicts.count == 1)
        #expect(document.resolved(with: [0: .ours]) == "a\r\nx\r\n======== not a marker\r\n")
    }

    @Test func fileWithoutMarkersHasNoConflicts() {
        #expect(ConflictParser.parse("just text\n").conflicts.isEmpty)
    }
}

/// Real merges, rebases, cherry-picks and reverts in a throwaway repository.
struct OperationIntegrationTests {
    let directory: URL
    let repository: Repository

    init() async throws {
        directory = URL.temporaryDirectory.appending(path: "GitCoreOps-\(UUID().uuidString)")
        repository = try await Repository.initialize(at: directory)
        for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")] {
            _ = try await repository.git.run(["config", key, value], isQuery: false)
        }
        try write("line\n", to: "f.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)
        _ = try await repository.git.run(["branch", "-M", "main"], isQuery: false)
    }

    private func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: directory.appending(path: name))
    }

    private func commitOnBranch(_ branch: String, text: String, message: String) async throws {
        _ = try await repository.git.run(["switch", "-c", branch], isQuery: false)
        try write(text, to: "f.txt")
        try await repository.stageAll()
        try await repository.commit(message: message, amend: false)
        _ = try await repository.git.run(["switch", "main"], isQuery: false)
    }

    @Test func mergeConflictCanBeResolvedAndContinued() async throws {
        try await commitOnBranch("feature", text: "feature\n", message: "Feature")
        try write("main\n", to: "f.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Main", amend: false)

        let error = await #expect(throws: GitError.self) { try await repository.merge("feature") }
        #expect(error.map(GitFailure.init) == .mergeConflict)

        var status = try await repository.status()
        #expect(status.operation?.kind == .merge)
        #expect(status.conflicted.map(\.path) == ["f.txt"])

        let text = String(decoding: try await repository.readWorkingFile("f.txt"), as: UTF8.self)
        let document = ConflictParser.parse(text)
        let resolved = try #require(document.resolved(with: [0: .theirsThenOurs]))
        try await repository.resolveConflict(path: "f.txt", content: Data(resolved.utf8))

        status = try await repository.status()
        #expect(status.conflicted.isEmpty)
        try await repository.continueOperation(.merge)

        status = try await repository.status()
        #expect(status.operation == nil)
        let head = try #require(try await repository.log(limit: 1).first)
        #expect(head.isMerge)
        #expect(String(decoding: try await repository.readWorkingFile("f.txt"), as: UTF8.self) == "feature\nmain\n")
    }

    @Test func rebaseConflictIsDetectedAndAborted() async throws {
        try await commitOnBranch("feature", text: "feature\n", message: "Feature")
        try write("main\n", to: "f.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Main", amend: false)
        _ = try await repository.git.run(["switch", "feature"], isQuery: false)

        await #expect(throws: GitError.self) { try await repository.rebase(onto: "main") }
        let status = try await repository.status()
        #expect(status.operation?.kind == .rebase)
        #expect(status.operation?.subject == "feature")
        #expect(status.operation?.step == 1)
        #expect(status.operation?.totalSteps == 1)

        try await repository.abortOperation(.rebase)
        #expect(try await repository.status().operation == nil)
        #expect(String(decoding: try await repository.readWorkingFile("f.txt"), as: UTF8.self) == "feature\n")
    }

    @Test func cherryPickAndRevert() async throws {
        _ = try await repository.git.run(["switch", "-c", "feature"], isQuery: false)
        try write("new\n", to: "g.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Add g", amend: false)
        let picked = try #require(try await repository.log(limit: 1).first)
        _ = try await repository.git.run(["switch", "main"], isQuery: false)

        try await repository.cherryPick(picked)
        #expect(try await repository.log(limit: 1).first?.subject == "Add g")

        let head = try #require(try await repository.log(limit: 1).first)
        try await repository.revert(head)
        #expect(try await repository.log(limit: 1).first?.subject.hasPrefix("Revert") == true)
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "g.txt").path(percentEncoded: false)) == false)
    }

    @Test func wholeFileResolutionTakesOneSide() async throws {
        try await commitOnBranch("feature", text: "feature\n", message: "Feature")
        try write("main\n", to: "f.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Main", amend: false)
        await #expect(throws: GitError.self) { try await repository.merge("feature") }

        try await repository.resolveConflict(path: "f.txt", takingOurs: false)
        #expect(try await repository.status().conflicted.isEmpty)
        #expect(String(decoding: try await repository.readWorkingFile("f.txt"), as: UTF8.self) == "feature\n")
    }
}
