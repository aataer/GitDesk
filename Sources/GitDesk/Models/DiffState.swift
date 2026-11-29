import GitCore

/// State of a diff pane.
enum DiffState: Equatable {
    case none
    case loading(FileChange)
    case loaded(FileDiff, FileChange)
    case failed(FileChange, String)
    /// A conflicted file. `nil` document: not editable here (binary, or deleted on one side).
    case conflict(ConflictDocument?, FileChange)

    var change: FileChange? {
        switch self {
        case .none: nil
        case .loading(let change), .loaded(_, let change), .failed(let change, _), .conflict(_, let change): change
        }
    }
}
