import Foundation
import Observation

struct RecentRepository: Identifiable, Hashable {
    var id: String { url.normalizedDirectoryPath }
    let url: URL
    var name: String { url.lastPathComponent }
    var parentPath: String {
        (url.deletingLastPathComponent().path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
    }
}

/// Recently opened repositories, shared by every window.
@Observable
final class RecentRepositoriesStore {
    private(set) var repositories: [RecentRepository] = []

    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "recentRepositories"
    private static let limit = 12

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let paths = defaults.stringArray(forKey: Self.key) ?? []
        repositories = paths.map { RecentRepository(url: URL(filePath: $0, directoryHint: .isDirectory)) }
    }

    func add(_ url: URL) {
        let entry = RecentRepository(url: url)
        repositories.removeAll { $0.id == entry.id }
        repositories.insert(entry, at: 0)
        if repositories.count > Self.limit { repositories.removeLast(repositories.count - Self.limit) }
        save()
    }

    func remove(_ url: URL) {
        let id = url.normalizedDirectoryPath
        repositories.removeAll { $0.id == id }
        save()
    }

    func clear() {
        repositories = []
        save()
    }

    private func save() {
        defaults.set(repositories.map(\.id), forKey: Self.key)
    }
}
