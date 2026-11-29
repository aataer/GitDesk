import Foundation
import Testing
@testable import GitCore

struct StatusParserTests {
    @Test func parsesBranchHeadersAndAllEntryKinds() throws {
        let output = [
            "# branch.oid 1234abcd",
            "# branch.head main",
            "# branch.upstream origin/main",
            "# branch.ab +2 -3",
            "1 M. N... 100644 100644 100644 aaaa bbbb staged only.txt",
            "1 .M N... 100644 100644 100644 aaaa bbbb unstaged.txt",
            "1 MM N... 100644 100644 100644 aaaa bbbb both.txt",
            "2 R. N... 100644 100644 100644 aaaa bbbb R100 new name.txt",
            "old name.txt",
            "u UU N... 100644 100644 100644 100644 aaaa bbbb cccc conflict.txt",
            "? untracked dir/file.txt",
        ].joined(separator: "\0") + "\0"

        let status = StatusParser.parse(output)

        #expect(status.branch == BranchStatus(headOID: "1234abcd", headName: "main",
                                              upstream: "origin/main", ahead: 2, behind: 3))
        #expect(status.staged.map(\.path) == ["both.txt", "new name.txt", "staged only.txt"])
        #expect(status.unstaged.map(\.path) == ["both.txt", "unstaged.txt", "untracked dir/file.txt"])
        #expect(status.conflicted.map(\.path) == ["conflict.txt"])

        let rename = try #require(status.staged.first { $0.path == "new name.txt" })
        #expect(rename.kind == .renamed)
        #expect(rename.originalPath == "old name.txt")
        #expect(status.unstaged.last?.kind == .untracked)
    }

    @Test func initialCommitAndDetachedHead() {
        let initial = StatusParser.parse("# branch.oid (initial)\0# branch.head main\0")
        #expect(initial.branch.hasCommits == false)
        #expect(initial.branch.headName == "main")

        let detached = StatusParser.parse("# branch.oid abc\0# branch.head (detached)\0")
        #expect(detached.branch.isDetached)
        #expect(detached.isClean)
    }
}

struct LogParserTests {
    @Test func parsesCommitsAndDecorations() throws {
        let sep = "\u{1F}"
        let output = [
            ["aaa", "bbb ccc", "Ada", "ada@example.com", "1700000000",
             "HEAD -> refs/heads/main, refs/remotes/origin/main, refs/remotes/origin/HEAD, tag: refs/tags/v1.0",
             "Merge branch 'feature'"].joined(separator: sep),
            ["bbb", "", "Bob", "bob@example.com", "1690000000", "", "Initial commit"].joined(separator: sep),
        ].joined(separator: "\0")

        let commits = LogParser.parse(output)

        #expect(commits.count == 2)
        let merge = try #require(commits.first)
        #expect(merge.isMerge)
        #expect(merge.authorDate == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(merge.refs == [
            RefLabel(name: "main", kind: .localBranch, isCurrent: true),
            RefLabel(name: "origin/main", kind: .remoteBranch),
            RefLabel(name: "v1.0", kind: .tag),
        ])
        #expect(commits[1].parents.isEmpty)
        #expect(commits[1].refs.isEmpty)
    }

    @Test func detachedHeadDecoration() {
        #expect(LogParser.parseDecorations("HEAD, tag: refs/tags/v2") == [
            RefLabel(name: "HEAD", kind: .head),
            RefLabel(name: "v2", kind: .tag),
        ])
    }
}

struct BranchParserTests {
    @Test func parsesLocalAndRemoteBranches() {
        let output = [
            "refs/heads/main\0main\0aaa\0origin/main\0[ahead 1, behind 2]\0*",
            "refs/heads/feature/x\0feature/x\0bbb\0\0\0 ",
            "refs/remotes/origin/HEAD\0origin\0aaa\0\0\0 ",
            "refs/remotes/origin/main\0origin/main\0aaa\0\0\0 ",
        ].joined(separator: "\n")

        let branches = BranchParser.parse(output)

        #expect(branches.map(\.name) == ["main", "feature/x", "origin/main"])
        #expect(branches[0].isCurrent)
        #expect(branches[0].ahead == 1)
        #expect(branches[0].behind == 2)
        #expect(branches[1].upstream == nil)
        #expect(branches[2].kind == .remote)
        #expect(branches[2].remoteName == "origin")
        #expect(branches[2].nameWithoutRemote == "main")
    }

    @Test(arguments: [
        ("[ahead 3]", 3, 0),
        ("[behind 4]", 0, 4),
        ("[gone]", 0, 0),
        ("", 0, 0),
    ])
    func parsesTrackingInfo(track: String, ahead: Int, behind: Int) {
        let result = BranchParser.parseTrack(Substring(track))
        #expect(result.ahead == ahead)
        #expect(result.behind == behind)
    }
}

struct NameStatusParserTests {
    @Test func parsesRenamesAndPlainChanges() {
        let changes = NameStatusParser.parse("M\0a.txt\0R087\0old.txt\0new.txt\0D\0gone.txt\0")
        #expect(changes.map(\.path) == ["a.txt", "new.txt", "gone.txt"])
        #expect(changes.map(\.kind) == [.modified, .renamed, .deleted])
        #expect(changes[1].originalPath == "old.txt")
    }
}

struct DiffParserTests {
    static let sample = """
    diff --git a/hello.swift b/hello.swift
    index 1111111..2222222 100644
    --- a/hello.swift
    +++ b/hello.swift
    @@ -1,3 +1,4 @@ struct Hello {
     let a = 1
    -let b = 2
    +let b = 3
    +let c = 4
     let d = 5
    @@ -10 +11 @@
    -old
    +new
    \\ No newline at end of file

    """

    @Test func parsesHunksAndLineNumbers() throws {
        let diff = DiffParser.parse(Self.sample, path: "hello.swift")

        #expect(diff.headerLines.count == 4)
        #expect(diff.hunks.count == 2)
        #expect(diff.additions == 3)
        #expect(diff.deletions == 2)

        let first = try #require(diff.hunks.first)
        #expect(first.oldStart == 1)
        #expect(first.oldCount == 3)
        #expect(first.newStart == 1)
        #expect(first.newCount == 4)
        #expect(first.lines.map(\.kind) == [.context, .deletion, .addition, .addition, .context])
        #expect(first.lines.map(\.oldLineNumber) == [1, 2, nil, nil, 3])
        #expect(first.lines.map(\.newLineNumber) == [1, nil, 2, 3, 4])

        let second = diff.hunks[1]
        #expect(second.oldCount == 1)
        #expect(second.lines.last?.kind == .noNewlineMarker)
    }

    @Test func patchForHunkContainsHeaderAndOnlyThatHunk() throws {
        let diff = DiffParser.parse(Self.sample, path: "hello.swift")
        let patch = try #require(diff.patch(for: diff.hunks[1]))
        #expect(patch.hasPrefix("diff --git a/hello.swift b/hello.swift\n"))
        #expect(patch.contains("@@ -10 +11 @@\n-old\n+new\n\\ No newline at end of file\n"))
        #expect(patch.contains("@@ -1,3") == false)
    }

    @Test func detectsBinaryAndNewFiles() {
        let binary = DiffParser.parse("""
        diff --git a/img.png b/img.png
        new file mode 100644
        index 0000000..1234567
        Binary files /dev/null and b/img.png differ

        """, path: "img.png")
        #expect(binary.isBinary)
        #expect(binary.isNewFile)
        #expect(binary.canBuildPatches == false)
        #expect(binary.patch(for: DiffHunk(id: 0, header: "", oldStart: 0, oldCount: 0, newStart: 0,
                                           newCount: 0, lines: [], splitRows: [], rawText: "")) == nil)
    }

    @Test func stripsCarriageReturnsForDisplayButKeepsThemInPatch() throws {
        let diff = DiffParser.parse("diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\r\n+b\r\n", path: "x")
        let hunk = try #require(diff.hunks.first)
        #expect(hunk.lines.map(\.text) == ["a", "b"])
        #expect(hunk.rawText.contains("-a\r\n+b\r\n"))
    }
}

struct ChangeClassifierTests {
    let classifier = ChangeClassifier(gitDirectory: "/repo/.git")

    @Test(arguments: [
        ("/repo/src/main.swift", RepositoryChange.workingTree),
        ("/repo/.git/index", .workingTree),
        ("/repo/.git/HEAD", [.refs, .workingTree]),
        ("/repo/.git/refs/heads/main", [.refs, .workingTree]),
        ("/repo/.git/objects/ab/cdef", []),
        ("/repo/.git/index.lock", []),
    ] as [(String, RepositoryChange)])
    func classifiesPaths(path: String, expected: RepositoryChange) {
        #expect(classifier.classify(path) == expected)
    }

    @Test(arguments: [
        ("/repo/.git/worktrees/wt/HEAD", [.refs, .workingTree]),
        ("/repo/.git/worktrees/wt/index", .workingTree),
        ("/repo/.git/refs/heads/feature", .refs),
        ("/repo/.git/HEAD", []),                    // the main worktree's HEAD
        ("/repo/.git/worktrees/other/index", []),
        ("/repo-wt/file.txt", .workingTree),
    ] as [(String, RepositoryChange)])
    func classifiesLinkedWorktreePaths(path: String, expected: RepositoryChange) {
        let linked = ChangeClassifier(gitDirectory: "/repo/.git/worktrees/wt", commonDirectory: "/repo/.git")
        #expect(linked.classify(path) == expected)
    }
}

struct GitFailureTests {
    @Test(arguments: [
        (" ! [rejected]        main -> main (fetch first)\nerror: failed to push some refs", GitFailure.pushRejectedRemoteHasNewCommits),
        ("fatal: Not possible to fast-forward, aborting.", .pullBranchesDiverged),
        ("error: Your local changes to the following files would be overwritten by checkout:\n\ta.txt", .localChangesWouldBeOverwritten),
        ("CONFLICT (content): Merge conflict in a.txt\nAutomatic merge failed", .mergeConflict),
        ("fatal: The current branch feature has no upstream branch.", .noUpstream),
        ("git@github.com: Permission denied (publickey).", .sshPermissionDenied),
        ("fatal: could not read Username for 'https://github.com': terminal prompts disabled", .authenticationFailed),
        ("ssh: Could not resolve hostname github.com", .hostUnreachable),
        ("error: The branch 'x' is not fully merged.", .branchNotFullyMerged),
        ("fatal: a branch named 'x' already exists", .branchAlreadyExists),
        ("nothing to commit, working tree clean", .nothingToCommit),
        ("Author identity unknown\n*** Please tell me who you are.", .identityUnknown),
        ("fatal: Unable to create '/r/.git/index.lock': File exists.", .repositoryLocked),
        ("something odd", .unknown),
    ] as [(String, GitFailure)])
    func classifiesKnownMessages(stderr: String, expected: GitFailure) {
        #expect(GitFailure.classify(stderr) == expected)
    }
}

struct WordDiffTests {
    @Test func highlightsOnlyTheChangedWord() {
        let ranges = WordDiff.changedRanges(old: "let total = price * 2", new: "let total = price * 3")
        #expect(ranges.old == [20..<21])
        #expect(ranges.new == [20..<21])
    }

    @Test func mergesAdjacentChangesAndSkipsRewrites() {
        let ranges = WordDiff.changedRanges(old: "foo(a, b)", new: "foo(x, y)")
        #expect(ranges.old == [4..<5, 7..<8])
        let rewrite = WordDiff.changedRanges(old: "completely different", new: "nothing alike here")
        #expect(rewrite.old.isEmpty && rewrite.new.isEmpty)
    }

    @Test func diffParserAttachesHighlightsAndSplitRows() throws {
        let diff = DiffParser.parse("""
        diff --git a/a b/a
        --- a/a
        +++ b/a
        @@ -1,3 +1,3 @@
         keep
        -let value = 1
        +let value = 2
        +added
        
        """, path: "a")
        let hunk = try #require(diff.hunks.first)
        #expect(hunk.lines[1].changedRanges == [12..<13])
        #expect(hunk.lines[2].changedRanges == [12..<13])
        #expect(hunk.splitRows.count == 3)
        #expect(hunk.splitRows[1].left?.text == "let value = 1")
        #expect(hunk.splitRows[1].right?.text == "let value = 2")
        #expect(hunk.splitRows[2].left == nil)
        #expect(hunk.splitRows[2].right?.text == "added")
    }
}

struct GitProgressTests {
    @Test(arguments: [
        ("Receiving objects:  45% (450/1000), 1.20 MiB | 2.40 MiB/s", "Receiving objects", 0.45),
        ("remote: Counting objects: 100% (10/10), done.", "Counting objects", 1.0),
        ("Resolving deltas:   0% (0/3)", "Resolving deltas", 0.0),
    ] as [(String, String, Double)])
    func parsesProgressLines(line: String, phase: String, fraction: Double) {
        #expect(GitProgress.parse(line) == GitProgress(phase: phase, fraction: fraction))
    }

    @Test func ignoresNonProgressLines() {
        #expect(GitProgress.parse("fatal: repository not found") == nil)
        #expect(GitProgress.parse("Cloning into 'repo'...") == nil)
        #expect(GitProgress.parse("Enumerating objects: 5, done.")?.fraction == nil)
    }
}
