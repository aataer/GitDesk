import Foundation
import Testing
@testable import GitCore

struct StashAndTagParserTests {
    @Test func parsesStashList() throws {
        let stashes = StashParser.parse("stash@{0}\u{1F}abc\u{1F}On main: WIP login\u{1F}1700000000\0stash@{1}\u{1F}def\u{1F}WIP on feature/x: 1234 Subject\u{1F}1690000000\0")
        #expect(stashes.map(\.reference) == ["stash@{0}", "stash@{1}"])
        #expect(stashes[0].title == "WIP login")
        #expect(stashes[0].branchName == "main")
        #expect(stashes[1].branchName == "feature/x")
        #expect(stashes[1].title == "1234 Subject")
    }

    @Test func parsesLightweightAndAnnotatedTags() {
        let tags = TagParser.parse("v2\0tagobj\0commit2\0Release 2\01700000000\nv1\0commit1\0\0Initial\01690000000")
        #expect(tags.map(\.name) == ["v2", "v1"])
        #expect(tags[0].commitSHA == "commit2")
        #expect(tags[0].isAnnotated)
        #expect(tags[1].commitSHA == "commit1")
        #expect(tags[1].isAnnotated == false)
    }
}

struct StashTagUndoIntegrationTests {
    let directory: URL
    let repository: Repository

    init() async throws {
        directory = URL.temporaryDirectory.appending(path: "GitCoreStash-\(UUID().uuidString)")
        repository = try await Repository.initialize(at: directory)
        for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("commit.gpgsign", "false"),
                             ("tag.gpgsign", "false")] {
            _ = try await repository.git.run(["config", key, value], isQuery: false)
        }
        try write("base\n", to: "a.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)
    }

    private func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: directory.appending(path: name))
    }

    @Test func stashRoundTripIncludingUntrackedAndRestoreAfterDrop() async throws {
        try write("changed\n", to: "a.txt")
        try write("new\n", to: "new.txt")
        try await repository.stash(message: "WIP test")
        #expect(try await repository.status().isClean)

        let stash = try #require(try await repository.stashes().first)
        #expect(stash.title == "WIP test")
        let files = try await repository.stashFiles(stash)
        #expect(Set(files.map(\.path)) == ["a.txt", "new.txt"])
        let untracked = try #require(files.first { $0.path == "new.txt" })
        #expect(try await repository.diff(forStash: stash, file: untracked).additions == 1)

        try await repository.dropStash(stash)
        #expect(try await repository.stashes().isEmpty)
        try await repository.restoreStash(sha: stash.sha, message: stash.message)
        let restored = try #require(try await repository.stashes().first)
        #expect(restored.sha == stash.sha)

        try await repository.applyStash(restored, pop: true)
        #expect(try await repository.stashes().isEmpty)
        let status = try await repository.status()
        #expect(Set((status.unstaged).map(\.path)) == ["a.txt", "new.txt"])
    }

    @Test func tagsCanBeCreatedListedAndDeleted() async throws {
        let head = try #require(await repository.resolve("HEAD"))
        try await repository.createTag(named: "v1.0", at: head, message: "First release")
        try await repository.createTag(named: "light", at: head, message: nil)
        let tags = try await repository.tags()
        #expect(Set(tags.map(\.name)) == ["v1.0", "light"])
        #expect(tags.first { $0.name == "v1.0" }?.isAnnotated == true)
        #expect(tags.allSatisfy { $0.commitSHA == head })

        await #expect(throws: RepositoryError.self) {
            try await repository.createTag(named: "bad name", at: head, message: nil)
        }
        try await repository.deleteTag(named: "light")
        #expect(try await repository.tags().map(\.name) == ["v1.0"])
    }

    @Test func undoingACommitKeepsItsChangesStaged() async throws {
        let before = try #require(await repository.resolve("HEAD"))
        try write("second\n", to: "a.txt")
        try await repository.stageAll()
        try await repository.commit(message: "Second", amend: false)

        try await repository.reset(to: before, mode: .soft)
        #expect(await repository.resolve("HEAD") == before)
        #expect(try await repository.status().staged.map(\.path) == ["a.txt"])
        #expect(await repository.resolve("does-not-exist") == nil)
    }
}
