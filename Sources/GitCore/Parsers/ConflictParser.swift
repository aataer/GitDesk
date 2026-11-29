import Foundation

/// How the user resolved one conflict block.
public enum ConflictResolution: Sendable, Hashable, CaseIterable {
    case ours, theirs, oursThenTheirs, theirsThenOurs
}

public struct ConflictBlock: Sendable, Hashable, Identifiable {
    public let id: Int
    public let ours: String
    /// Only present with `merge.conflictStyle = diff3` / `zdiff3`.
    public let base: String?
    public let theirs: String
    /// Text after `<<<<<<<` / `>>>>>>>` (e.g. "HEAD", "feature/login", a commit subject).
    public let oursLabel: String
    public let theirsLabel: String

    public func text(for resolution: ConflictResolution) -> String {
        switch resolution {
        case .ours: ours
        case .theirs: theirs
        case .oursThenTheirs: ours + theirs
        case .theirsThenOurs: theirs + ours
        }
    }
}

/// A file with conflict markers, split into unchanged text and conflict blocks.
public struct ConflictDocument: Sendable, Hashable {
    public enum Segment: Sendable, Hashable {
        case common(String)
        case conflict(ConflictBlock)
    }

    public let segments: [Segment]

    public var conflicts: [ConflictBlock] {
        segments.compactMap { if case .conflict(let block) = $0 { block } else { nil } }
    }

    /// The resolved file, or nil while some conflict has no resolution yet.
    public func resolved(with choices: [Int: ConflictResolution]) -> String? {
        var output = ""
        for segment in segments {
            switch segment {
            case .common(let text):
                output += text
            case .conflict(let block):
                guard let choice = choices[block.id] else { return nil }
                output += block.text(for: choice)
            }
        }
        return output
    }
}

/// Parses git's conflict markers. Line endings are preserved exactly.
public enum ConflictParser {
    public static func parse(_ text: String) -> ConflictDocument {
        enum State { case common, ours, base, theirs }

        var segments: [ConflictDocument.Segment] = []
        var state = State.common
        var common = "", ours = "", base: String?, theirs = ""
        var oursLabel = "", theirsLabel = ""

        for line in lines(of: text) {
            let content = line.trimmingCharacters(in: .newlines)
            switch state {
            case .common:
                if isMarker(content, "<") {
                    if !common.isEmpty { segments.append(.common(common)) }
                    common = ""
                    ours = ""; base = nil; theirs = ""
                    oursLabel = label(content)
                    state = .ours
                } else {
                    common += line
                }
            case .ours:
                if isMarker(content, "|") {
                    base = ""
                    state = .base
                } else if isMarker(content, "=") {
                    state = .theirs
                } else {
                    ours += line
                }
            case .base:
                if isMarker(content, "=") { state = .theirs } else { base = (base ?? "") + line }
            case .theirs:
                if isMarker(content, ">") {
                    theirsLabel = label(content)
                    let id = segments.count { if case .conflict = $0 { true } else { false } }
                    segments.append(.conflict(ConflictBlock(id: id, ours: ours, base: base, theirs: theirs,
                                                            oursLabel: oursLabel, theirsLabel: theirsLabel)))
                    state = .common
                } else {
                    theirs += line
                }
            }
        }
        // An unterminated conflict is not a conflict: keep its text as-is.
        if state != .common {
            common += "<<<<<<< \(oursLabel)\n" + ours + (base.map { "|||||||\n" + $0 } ?? "") + "=======\n" + theirs
        }
        if !common.isEmpty { segments.append(.common(common)) }
        return ConflictDocument(segments: segments)
    }

    /// Splits keeping each line's terminator ("\n" or "\r\n").
    static func lines(of text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for scalar in text.unicodeScalars {
            current.unicodeScalars.append(scalar)
            if scalar == "\n" {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func isMarker(_ line: String, _ character: Character) -> Bool {
        let marker = String(repeating: character, count: 7)
        guard line.hasPrefix(marker) else { return false }
        let rest = line.dropFirst(7)
        return rest.isEmpty || rest.first == " "
    }

    private static func label(_ line: String) -> String {
        line.dropFirst(7).trimmingCharacters(in: .whitespaces)
    }
}
