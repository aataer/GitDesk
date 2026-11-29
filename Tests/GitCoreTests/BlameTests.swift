import Foundation
import Testing
@testable import GitCore

struct BlameParserTests {
    @Test func groupsLinesAndReadsCommitInfo() throws {
        let sha1 = String(repeating: "a", count: 40)
        let sha2 = String(repeating: "b", count: 40)
        let output = """
        \(sha1) 1 1 2
        author Ada
        author-mail <ada@example.com>
        author-time 1700000000
        summary First
        boundary
        filename f.txt
        \tline one
        \(sha1) 2 2
        \tline two\r
        \(sha2) 3 3 1
        author Bob
        author-mail <bob@example.com>
        author-time 1710000000
        summary Second
        previous \(sha1) old name.txt
        filename f.txt
        \tline three

        """
        let blame = BlameParser.parse(output)
        #expect(blame.lines.map(\.text) == ["line one", "line two", "line three"])
        #expect(blame.lines.map(\.startsBlock) == [true, false, true])
        let second = try #require(blame.commits[sha2])
        #expect(second.author == "Bob")
        #expect(second.authorEmail == "bob@example.com")
        #expect(second.previousSHA == sha1)
        #expect(second.previousPath == "old name.txt")
        #expect(blame.dateRange?.lowerBound == Date(timeIntervalSince1970: 1_700_000_000))
    }
}

struct BlameIntegrationTests {
    @Test func blamesCommittedAndUncommittedLinesAndFollowsRenames() async throws {
        let directory = URL.temporaryDirectory.appending(path: "GitCoreBlame-\(UUID().uuidString)")
        let repository = try await Repository.initialize(at: directory)
        for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")] {
            _ = try await repository.git.run(["config", key, value], isQuery: false)
        }
        try Data("one\ntwo\n".utf8).write(to: directory.appending(path: "a.txt"))
        try await repository.stageAll()
        try await repository.commit(message: "Add a", amend: false)
        _ = try await repository.git.run(["mv", "a.txt", "b.txt"], isQuery: false)
        try await repository.commit(message: "Rename", amend: false)
        try Data("one\nTWO\nthree\n".utf8).write(to: directory.appending(path: "b.txt"))

        let blame = try await repository.blame(path: "b.txt")
        #expect(blame.lines.count == 3)
        #expect(blame.commits[blame.lines[0].sha]?.summary == "Add a")
        #expect(blame.commits[blame.lines[1].sha]?.isUncommitted == true)

        let history = try await repository.fileHistory(path: "b.txt")
        #expect(history.map(\.subject) == ["Rename", "Add a"])
        let committed = try await repository.blame(path: "b.txt", at: "HEAD")
        #expect(committed.lines.map(\.text) == ["one", "two"])
    }
}
