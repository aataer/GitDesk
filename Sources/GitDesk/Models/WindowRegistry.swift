import Foundation
import Observation

/// Which repositories have a window, so opening one that's already open focuses its window instead
/// of creating a duplicate (e.g. opening a subfolder that resolves to an open repository's root).
@Observable
final class WindowRegistry {
    private var claimedPaths: [String: Int] = [:]

    /// A window started showing (or loading) `url`.
    func claim(_ url: URL) { claim(key: url.normalizedDirectoryPath) }
    func release(_ url: URL) { release(key: url.normalizedDirectoryPath) }
    func isOpen(_ url: URL) -> Bool { isOpen(key: url.normalizedDirectoryPath) }

    /// Any other kind of window, e.g. "blame:<repo>|<file>".
    func claim(key: String) { claimedPaths[key, default: 0] += 1 }

    func release(key: String) {
        guard let count = claimedPaths[key] else { return }
        claimedPaths[key] = count > 1 ? count - 1 : nil
    }

    func isOpen(key: String) -> Bool { claimedPaths[key] != nil }
}
