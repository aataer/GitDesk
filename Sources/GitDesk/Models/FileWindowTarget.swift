import Foundation

/// What a "Blame and History" window shows. Codable so the window is restored on relaunch.
struct FileWindowTarget: Codable, Hashable {
    let repositoryPath: String
    let filePath: String
}
