import Foundation
import GitCore

/// Repositories the user allowed to run programs (from their own config or hooks), remembered with
/// exactly what was reviewed: if the settings change, GitDesk asks again.
enum TrustStore {
    private static let key = "trustedRepositories"

    static func isTrusted(_ report: RepositoryTrustReport, at root: URL, defaults: UserDefaults = .standard) -> Bool {
        report.isEmpty || stored(defaults)[root.normalizedDirectoryPath] == report.fingerprint
    }

    static func trust(_ report: RepositoryTrustReport, at root: URL, defaults: UserDefaults = .standard) {
        var all = stored(defaults)
        all[root.normalizedDirectoryPath] = report.fingerprint
        defaults.set(all, forKey: key)
    }

    private static func stored(_ defaults: UserDefaults) -> [String: String] {
        defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }
}

/// Thrown when a repository needs the user's OK before GitDesk runs git in it.
struct RepositoryTrustRequired: Error {
    let rootURL: URL
    let report: RepositoryTrustReport
}
