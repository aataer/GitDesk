import Foundation
import GitCore

/// The starting point of an "Edit History" sheet.
struct InteractiveRebasePlan: Identifiable {
    let id = UUID()
    /// Oldest first, as git replays them.
    let steps: [RebaseStep]
    /// Commits not on the upstream yet; `nil` when the branch has no upstream (nothing is pushed).
    let unpushedSHAs: Set<String>?
    let branchName: String

    func isPushed(_ step: RebaseStep) -> Bool {
        guard let unpushedSHAs else { return false }
        return !unpushedSHAs.contains(step.commit.sha)
    }
}
