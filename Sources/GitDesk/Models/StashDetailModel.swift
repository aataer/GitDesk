import GitCore
import Observation

/// Files and diffs of the stash selected in the sidebar.
@Observable
final class StashDetailModel {
    private let repository: Repository

    private(set) var stashSHA: String?
    private(set) var files: [FileChange] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    var selectedFileID: FileChange.ID?
    private(set) var fileDiff: DiffState = .none

    init(repository: Repository) {
        self.repository = repository
    }

    /// Called from `.task(id: stash.sha)`.
    func show(_ stash: Stash) async {
        if stashSHA != stash.sha {
            stashSHA = stash.sha
            files = []
            selectedFileID = nil
            fileDiff = .none
        }
        isLoading = true
        defer { isLoading = false }
        do {
            files = try await repository.stashFiles(stash)
            errorMessage = nil
            if selectedFileID == nil || !files.contains(where: { $0.id == selectedFileID }) {
                selectedFileID = files.first?.id
            }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Called from `.task(id: selectedFileID)`.
    func loadFileDiff(for stash: Stash) async {
        guard let id = selectedFileID, let file = files.first(where: { $0.id == id }) else {
            fileDiff = .none
            return
        }
        fileDiff = .loading(file)
        do {
            fileDiff = .loaded(try await repository.diff(forStash: stash, file: file), file)
        } catch is CancellationError {
        } catch {
            fileDiff = .failed(file, error.localizedDescription)
        }
    }
}
