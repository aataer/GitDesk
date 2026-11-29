import Foundation

public struct DiffLine: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable { case context, addition, deletion, noNewlineMarker }

    /// Position in the parsed diff, assigned once at parse time. A diff is an immutable snapshot,
    /// so this is a stable identity for the lifetime of that snapshot.
    public let id: Int
    public let kind: Kind
    public let oldLineNumber: Int?
    public let newLineNumber: Int?
    /// Line content without the leading `+`/`-`/space marker and without a trailing `\r`.
    public let text: String
    /// The line exactly as git printed it (marker included, `\r` kept), for building patches.
    public let raw: String
    /// Character offsets in `text` that differ from the paired line (word-level highlighting).
    public let changedRanges: [Range<Int>]

    public var isChange: Bool { kind == .addition || kind == .deletion }
}

/// One row of the side-by-side view: old on the left, new on the right.
public struct SplitDiffRow: Sendable, Hashable, Identifiable {
    public let id: Int
    public let left: DiffLine?
    public let right: DiffLine?
}

public struct DiffHunk: Sendable, Hashable, Identifiable {
    public let id: Int
    /// The full `@@ -a,b +c,d @@ context` line.
    public let header: String
    public let oldStart: Int
    public let oldCount: Int
    public let newStart: Int
    public let newCount: Int
    public let lines: [DiffLine]
    /// The same lines arranged for the side-by-side view (computed once, at parse time).
    public let splitRows: [SplitDiffRow]
    /// The hunk exactly as git printed it (header + lines), used to build patches.
    public let rawText: String

    public var additions: Int { lines.count(where: { $0.kind == .addition }) }
    public var deletions: Int { lines.count(where: { $0.kind == .deletion }) }
}

public struct FileDiff: Sendable, Hashable {
    public let path: String
    public let oldPath: String?
    /// `diff --git`, `index`, `---`, `+++` … lines before the first hunk.
    public let headerLines: [String]
    public let hunks: [DiffHunk]
    public let isBinary: Bool
    public let isNewFile: Bool
    public let isDeletedFile: Bool
    /// Only text that round-trips losslessly may be turned back into a patch.
    public let canBuildPatches: Bool

    public var additions: Int { hunks.reduce(0) { $0 + $1.additions } }
    public var deletions: Int { hunks.reduce(0) { $0 + $1.deletions } }
    public var isEmpty: Bool { hunks.isEmpty && !isBinary }

    public static func empty(path: String) -> FileDiff {
        FileDiff(path: path, oldPath: nil, headerLines: [], hunks: [], isBinary: false,
                 isNewFile: false, isDeletedFile: false, canBuildPatches: false)
    }

    /// A patch containing only `hunk`, ready for `git apply`.
    public func patch(for hunk: DiffHunk) -> String? {
        guard canBuildPatches, !headerLines.isEmpty else { return nil }
        var text = headerLines.joined(separator: "\n") + "\n" + hunk.rawText
        if !text.hasSuffix("\n") { text += "\n" }
        return text
    }

    /// Which way the patch will be applied.
    public enum PatchDirection: Sendable {
        /// `git apply --cached`: staging lines from the unstaged diff.
        case forward
        /// `git apply --reverse` (optionally `--cached`): unstaging from the staged diff, or discarding
        /// from the unstaged diff.
        case reverse
    }

    /// A patch containing only the selected `+`/`-` lines of `hunk` (git-gui's algorithm).
    ///
    /// Unselected lines are rewritten so the patch still applies to the side git will look at:
    /// going forward an unselected deletion stays as context and an unselected addition is dropped;
    /// in reverse it's the other way around.
    public func patch(for hunk: DiffHunk, selecting lineIDs: Set<Int>, direction: PatchDirection) -> String? {
        guard canBuildPatches, !headerLines.isEmpty,
              hunk.lines.contains(where: { $0.isChange && lineIDs.contains($0.id) }) else { return nil }

        var body: [String] = []
        var oldCount = 0
        var newCount = 0
        var previousLineKept = false

        for line in hunk.lines {
            let selected = lineIDs.contains(line.id)
            switch line.kind {
            case .context:
                body.append(line.raw)
                oldCount += 1
                newCount += 1
                previousLineKept = true
            case .addition:
                if selected {
                    body.append(line.raw)
                    newCount += 1
                    previousLineKept = true
                } else if direction == .reverse {
                    body.append(" " + line.raw.dropFirst())
                    oldCount += 1
                    newCount += 1
                    previousLineKept = true
                } else {
                    previousLineKept = false
                }
            case .deletion:
                if selected {
                    body.append(line.raw)
                    oldCount += 1
                    previousLineKept = true
                } else if direction == .forward {
                    body.append(" " + line.raw.dropFirst())
                    oldCount += 1
                    newCount += 1
                    previousLineKept = true
                } else {
                    previousLineKept = false
                }
            case .noNewlineMarker:
                // Belongs to the line before it; only meaningful if that line is still in the patch.
                if previousLineKept { body.append(line.raw) }
            }
        }

        // Forward application matches the old side, reverse the new side; keep both starts accurate.
        let header = "@@ -\(hunk.oldStart),\(oldCount) +\(hunk.newStart),\(newCount) @@"
        return headerLines.joined(separator: "\n") + "\n" + header + "\n" + body.joined(separator: "\n") + "\n"
    }
}
