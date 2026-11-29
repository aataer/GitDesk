import Foundation

/// Word-level differences between two versions of a line, for highlighting what changed inside it.
public enum WordDiff {
    /// Lines longer than this aren't compared (minified files would be slow and unreadable anyway).
    static let maxLineLength = 1_000

    /// Character ranges that differ, in `old` and in `new`. Returns empty arrays when the lines are
    /// too different for highlighting to help (then the whole line is the change).
    public static func changedRanges(old: String, new: String) -> (old: [Range<Int>], new: [Range<Int>]) {
        guard old.count <= maxLineLength, new.count <= maxLineLength, old != new else { return ([], []) }
        let oldTokens = tokenize(old)
        let newTokens = tokenize(new)
        let difference = newTokens.map(\.text).difference(from: oldTokens.map(\.text))

        var removed: [Range<Int>] = []
        var inserted: [Range<Int>] = []
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.append(oldTokens[offset].range)
            case .insert(let offset, _, _): inserted.append(newTokens[offset].range)
            }
        }

        // If most of the line changed, highlighting individual words is just noise.
        let changedOld = removed.reduce(0) { $0 + $1.count }
        let changedNew = inserted.reduce(0) { $0 + $1.count }
        if Double(changedOld) > Double(old.count) * 0.7 || Double(changedNew) > Double(new.count) * 0.7 {
            return ([], [])
        }
        return (merge(removed), merge(inserted))
    }

    struct Token {
        let text: Substring
        let range: Range<Int>
    }

    /// Words (letters, digits, `_`), runs of whitespace, and single punctuation characters.
    static func tokenize(_ line: String) -> [Token] {
        var tokens: [Token] = []
        var index = line.startIndex
        var offset = 0
        while index < line.endIndex {
            let character = line[index]
            var end = line.index(after: index)
            var length = 1
            if character.isLetter || character.isNumber || character == "_" {
                while end < line.endIndex, line[end].isLetter || line[end].isNumber || line[end] == "_" {
                    end = line.index(after: end)
                    length += 1
                }
            } else if character.isWhitespace {
                while end < line.endIndex, line[end].isWhitespace {
                    end = line.index(after: end)
                    length += 1
                }
            }
            tokens.append(Token(text: line[index..<end], range: offset..<(offset + length)))
            index = end
            offset += length
        }
        return tokens
    }

    /// Joins touching ranges so a changed phrase is one highlight.
    static func merge(_ ranges: [Range<Int>]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = result.last, last.upperBound >= range.lowerBound {
                result[result.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        return result
    }
}
