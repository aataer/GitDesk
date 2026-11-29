import OSLog

enum Log {
    /// Constant, because `Bundle.main.bundleIdentifier` is nil when running via `swift run`.
    static let subsystem = "dev.gitdesk.GitDesk"

    static let repository = Logger(subsystem: subsystem, category: "repository")
    static let watcher = Logger(subsystem: subsystem, category: "watcher")
    static let app = Logger(subsystem: subsystem, category: "app")
}
