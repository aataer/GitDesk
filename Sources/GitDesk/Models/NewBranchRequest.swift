import Foundation

struct NewBranchRequest: Identifiable {
    let id = UUID()
    /// Commit or ref to start from; `nil` = current HEAD.
    let startPoint: String?
    /// Human-readable description of the start point, e.g. "main" or "a1b2c3d4".
    let startPointTitle: String
}
