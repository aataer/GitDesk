import Foundation

/// What is staged, as text for writing a commit message (by a person or a language model).
public struct StagedChangesSummary: Sendable, Equatable {
    /// `git diff --cached --stat` for every staged file.
    public let stat: String
    /// The staged patch, cut at a file boundary to fit the requested size.
    public let patch: String
    /// Files whose patch is included / all staged files.
    public let includedFiles: Int
    public let totalFiles: Int

    public init(stat: String, patch: String, includedFiles: Int, totalFiles: Int) {
        self.stat = stat
        self.patch = patch
        self.includedFiles = includedFiles
        self.totalFiles = totalFiles
    }

    public var isTruncated: Bool { includedFiles < totalFiles }
    public var isEmpty: Bool { totalFiles == 0 }
}

extension Repository {
    /// The staged changes, with the patch limited to about `characterLimit` characters. Whole files
    /// are left out rather than cut in the middle; callers tell the user when that happens.
    @concurrent
    public func stagedChangesSummary(characterLimit: Int) async throws -> StagedChangesSummary {
        let base = ["diff", "--cached", "--no-color", "--no-ext-diff", "--no-textconv", "-M"]
        async let statOutput = git.run(base + ["--stat=100"])
        async let patchOutput = git.run(base + ["--patch", "--unified=2"])
        let stat = try await statOutput.text
        let full = try await patchOutput.text

        // Split into per-file chunks at "diff --git" headers.
        var files: [Substring] = []
        var start = full.startIndex
        var searchFrom = full.startIndex
        while let range = full.range(of: "\ndiff --git ", range: searchFrom..<full.endIndex) {
            files.append(full[start...range.lowerBound])
            start = full.index(after: range.lowerBound)
            searchFrom = range.upperBound
        }
        if start < full.endIndex { files.append(full[start...]) }

        var patch = ""
        var included = 0
        for file in files {
            if patch.count + file.count > characterLimit {
                // Always include something: the start of the first file is better than nothing.
                if included == 0 { patch = String(file.prefix(characterLimit)); included = 0 }
                break
            }
            patch += file
            included += 1
        }
        return StagedChangesSummary(stat: stat.trimmingCharacters(in: .newlines), patch: patch,
                                    includedFiles: included, totalFiles: files.count)
    }

    /// Recent commit titles, so a suggestion can follow the repository's style.
    @concurrent
    public func recentCommitSubjects(limit: Int = 10) async -> [String] {
        guard let output = try? await git.run(["log", "-\(limit)", "--no-merges", "--format=%s"]) else { return [] }
        return output.text.split(separator: "\n").map(String.init)
    }
}
