import Foundation

/// A multi-step git operation that stopped half way (usually because of conflicts).
public struct InProgressOperation: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case merge, rebase, cherryPick, revert }

    public let kind: Kind
    /// Merge: the first line of MERGE_MSG ("Merge branch 'x' into main"). Rebase: the branch being
    /// rebased. Cherry-pick / revert: the commit being applied.
    public let subject: String?
    /// Rebase only: current step and total.
    public let step: Int?
    public let totalSteps: Int?

    public init(kind: Kind, subject: String? = nil, step: Int? = nil, totalSteps: Int? = nil) {
        self.kind = kind
        self.subject = subject
        self.step = step
        self.totalSteps = totalSteps
    }

    /// Reads the state files git leaves in the git directory.
    static func detect(in gitDirectory: URL, fileManager: FileManager = .default) -> InProgressOperation? {
        func path(_ name: String) -> String { gitDirectory.appending(path: name).path(percentEncoded: false) }
        func read(_ name: String) -> String? {
            (try? String(contentsOfFile: path(name), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        for directory in ["rebase-merge", "rebase-apply"] where fileManager.fileExists(atPath: path(directory)) {
            // `rebase-apply` is also used by `git am`; only treat it as a rebase if it says so.
            if directory == "rebase-apply", !fileManager.fileExists(atPath: path("rebase-apply/rebasing")) { continue }
            let head = read("\(directory)/head-name")?.replacing("refs/heads/", with: "")
            let step = read("\(directory)/msgnum").flatMap { Int($0) } ?? read("\(directory)/next").flatMap { Int($0) }
            let total = read("\(directory)/end").flatMap { Int($0) } ?? read("\(directory)/last").flatMap { Int($0) }
            return InProgressOperation(kind: .rebase, subject: head, step: step, totalSteps: total)
        }
        if fileManager.fileExists(atPath: path("MERGE_HEAD")) {
            let message = read("MERGE_MSG")?.split(separator: "\n").first.map(String.init)
            return InProgressOperation(kind: .merge, subject: message)
        }
        if let sha = read("CHERRY_PICK_HEAD") {
            return InProgressOperation(kind: .cherryPick, subject: String(sha.prefix(8)))
        }
        if let sha = read("REVERT_HEAD") {
            return InProgressOperation(kind: .revert, subject: String(sha.prefix(8)))
        }
        return nil
    }
}
