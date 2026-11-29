import Foundation

/// Parses unified diff output (`git diff`, `git show`) for a single file.
public enum DiffParser {
    /// - Parameters:
    ///   - data: raw diff bytes.
    ///   - path: the path that was requested; used when the header can't be parsed reliably.
    public static func parse(_ data: Data, path: String) -> FileDiff {
        if let text = String(data: data, encoding: .utf8) {
            return parse(text, path: path, isLossless: true)
        }
        // Not UTF-8 (e.g. Latin-1 source files): still display it, but never write it back as a patch.
        return parse(String(decoding: data, as: UTF8.self), path: path, isLossless: false)
    }

    public static func parse(_ text: String, path: String, isLossless: Bool = true) -> FileDiff {
        var headerLines: [String] = []
        var hunks: [DiffHunk] = []
        var isBinary = false
        var isNewFile = false
        var isDeletedFile = false
        var oldPath: String?

        var current: HunkBuilder?
        var nextLineID = 0
        var seenFileHeader = false

        func flushHunk() {
            if let builder = current { hunks.append(builder.build(id: hunks.count)) }
            current = nil
        }

        // Split on the "\n" code unit. `String.split(separator: "\n")` would NOT split CRLF files,
        // because Swift treats "\r\n" as a single Character.
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }

        for lineString in lines {
            let line = Substring(lineString)
            if line.hasPrefix("diff --git ") {
                // Only the first file is used; we always ask git for one file.
                if seenFileHeader { break }
                seenFileHeader = true
                headerLines.append(String(line))
                continue
            }

            if line.hasPrefix("@@ ") {
                flushHunk()
                current = HunkBuilder(header: line)
                continue
            }

            if var builder = current {
                guard let marker = line.first else {
                    // A truly empty line inside a hunk is a context line with lost trailing space.
                    builder.append(kind: .context, text: "", raw: line, id: &nextLineID)
                    current = builder
                    continue
                }
                switch marker {
                case " ": builder.append(kind: .context, text: line.dropFirst(), raw: line, id: &nextLineID)
                case "+": builder.append(kind: .addition, text: line.dropFirst(), raw: line, id: &nextLineID)
                case "-": builder.append(kind: .deletion, text: line.dropFirst(), raw: line, id: &nextLineID)
                case "\\": builder.append(kind: .noNewlineMarker, text: line.dropFirst(2), raw: line, id: &nextLineID)
                default: break
                }
                current = builder
                continue
            }

            // File header area.
            headerLines.append(String(line))
            if line.hasPrefix("new file mode") { isNewFile = true }
            if line.hasPrefix("deleted file mode") { isDeletedFile = true }
            if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") { isBinary = true }
            if line.hasPrefix("rename from ") { oldPath = String(line.dropFirst("rename from ".count)) }
        }
        flushHunk()

        return FileDiff(
            path: path,
            oldPath: oldPath,
            headerLines: headerLines,
            hunks: hunks,
            isBinary: isBinary,
            isNewFile: isNewFile,
            isDeletedFile: isDeletedFile,
            canBuildPatches: isLossless && !isBinary
        )
    }

    /// Parses `@@ -12,7 +12,8 @@ optional context`.
    static func parseHunkHeader(_ header: Substring) -> (oldStart: Int, oldCount: Int, newStart: Int, newCount: Int)? {
        let parts = header.split(separator: " ")
        guard parts.count >= 3, parts[0] == "@@",
              parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else { return nil }
        func range(_ token: Substring) -> (Int, Int)? {
            let numbers = token.dropFirst().split(separator: ",")
            guard let start = numbers.first.flatMap({ Int($0) }) else { return nil }
            let count = numbers.count > 1 ? Int(numbers[1]) ?? 1 : 1
            return (start, count)
        }
        guard let old = range(parts[1]), let new = range(parts[2]) else { return nil }
        return (old.0, old.1, new.0, new.1)
    }
}

private struct HunkBuilder {
    private struct PendingLine {
        let kind: DiffLine.Kind
        let oldLineNumber: Int?
        let newLineNumber: Int?
        let text: String
        let raw: String
    }

    let header: Substring
    let oldStart: Int
    let oldCount: Int
    let newStart: Int
    let newCount: Int
    private var pending: [PendingLine] = []
    private var firstID = 0
    private var rawLines: [Substring]
    private var oldLine: Int
    private var newLine: Int

    init(header: Substring) {
        self.header = header
        let range = DiffParser.parseHunkHeader(header) ?? (0, 0, 0, 0)
        oldStart = range.oldStart
        oldCount = range.oldCount
        newStart = range.newStart
        newCount = range.newCount
        oldLine = range.oldStart
        newLine = range.newStart
        rawLines = [header]
    }

    mutating func append(kind: DiffLine.Kind, text: Substring, raw: Substring, id: inout Int) {
        if pending.isEmpty { firstID = id }
        var content = text
        if content.last == "\r" { content = content.dropLast() }
        let numbers: (old: Int?, new: Int?)
        switch kind {
        case .context:
            numbers = (oldLine, newLine)
            oldLine += 1
            newLine += 1
        case .addition:
            numbers = (nil, newLine)
            newLine += 1
        case .deletion:
            numbers = (oldLine, nil)
            oldLine += 1
        case .noNewlineMarker:
            numbers = (nil, nil)
        }
        pending.append(PendingLine(kind: kind, oldLineNumber: numbers.old, newLineNumber: numbers.new,
                                   text: String(content), raw: String(raw)))
        id += 1
        rawLines.append(raw)
    }

    func build(id: Int) -> DiffHunk {
        let highlights = wordHighlights()
        let lines = pending.enumerated().map { index, line in
            DiffLine(id: firstID + index, kind: line.kind, oldLineNumber: line.oldLineNumber,
                     newLineNumber: line.newLineNumber, text: line.text, raw: line.raw,
                     changedRanges: highlights[index] ?? [])
        }
        return DiffHunk(
            id: id,
            header: String(header),
            oldStart: oldStart,
            oldCount: oldCount,
            newStart: newStart,
            newCount: newCount,
            lines: lines,
            splitRows: Self.splitRows(for: lines),
            rawText: rawLines.joined(separator: "\n") + "\n"
        )
    }

    /// Pairs each block of deletions with the additions right after it, line by line, and computes
    /// word-level differences for each pair.
    private func wordHighlights() -> [Int: [Range<Int>]] {
        var result: [Int: [Range<Int>]] = [:]
        var index = 0
        while index < pending.count {
            guard pending[index].kind == .deletion else {
                index += 1
                continue
            }
            var deletions: [Int] = []
            while index < pending.count, pending[index].kind != .addition, pending[index].kind != .context {
                if pending[index].kind == .deletion { deletions.append(index) }
                index += 1
            }
            var additions: [Int] = []
            while index < pending.count, pending[index].kind != .deletion, pending[index].kind != .context {
                if pending[index].kind == .addition { additions.append(index) }
                index += 1
            }
            for (old, new) in zip(deletions, additions) {
                let ranges = WordDiff.changedRanges(old: pending[old].text, new: pending[new].text)
                if !ranges.old.isEmpty { result[old] = ranges.old }
                if !ranges.new.isEmpty { result[new] = ranges.new }
            }
        }
        return result
    }

    /// Context lines appear on both sides; a deletion block sits next to the addition block after it.
    static func splitRows(for lines: [DiffLine]) -> [SplitDiffRow] {
        var rows: [SplitDiffRow] = []
        var deletions: [DiffLine] = []
        var additions: [DiffLine] = []

        func flush() {
            for index in 0..<max(deletions.count, additions.count) {
                let left = index < deletions.count ? deletions[index] : nil
                let right = index < additions.count ? additions[index] : nil
                rows.append(SplitDiffRow(id: (left ?? right)?.id ?? rows.count, left: left, right: right))
            }
            deletions = []
            additions = []
        }

        for line in lines {
            switch line.kind {
            case .deletion:
                if !additions.isEmpty { flush() }
                deletions.append(line)
            case .addition:
                additions.append(line)
            case .context:
                flush()
                rows.append(SplitDiffRow(id: line.id, left: line, right: line))
            case .noNewlineMarker:
                // Attach to whichever side the previous line was on.
                if let last = additions.last ?? deletions.last, last.kind == .addition {
                    additions.append(line)
                } else if !deletions.isEmpty {
                    deletions.append(line)
                } else {
                    flush()
                    rows.append(SplitDiffRow(id: line.id, left: line, right: line))
                }
            }
        }
        flush()
        return rows
    }
}
