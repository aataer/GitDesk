import Foundation

/// One progress update from `git clone/fetch/pull/push --progress`.
public struct GitProgress: Sendable, Equatable {
    /// "Receiving objects", "Resolving deltas", "Counting objects"…
    public let phase: String
    /// 0…1 for the current phase, nil when git didn't print a percentage.
    public let fraction: Double?

    /// Parses lines like `remote: Counting objects:  45% (45/100)` or
    /// `Receiving objects:  12% (120/1000), 1.20 MiB | 2.40 MiB/s`.
    public static func parse(_ line: String) -> GitProgress? {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("remote:") { text = text.dropFirst("remote:".count).trimmingCharacters(in: .whitespaces) }
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let phase = String(text[..<colon])
        // Only real progress phases ("Receiving objects"), not errors like "fatal: …".
        guard phase.contains(" "), phase.first?.isUppercase == true, phase.count < 40 else { return nil }
        let rest = text[text.index(after: colon)...]
        let percent = rest.split(separator: "%").first.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return GitProgress(phase: phase, fraction: percent.map { min(max($0 / 100, 0), 1) })
    }
}
