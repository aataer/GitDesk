import GitCore
import Observation

/// A commit plus how to draw its graph row.
struct HistoryRow: Identifiable, Hashable {
    let commit: Commit
    let graph: GraphRow
    var id: String { commit.sha }
}

/// Commit list + commit detail for the History screen (and for browsing a branch from the sidebar).
@Observable
final class HistoryModel {
    enum DetailState: Equatable {
        case none
        case loading
        case loaded(Commit, CommitDetail)
        case failed(String)
    }

    enum Scope: String, CaseIterable, Identifiable {
        case currentBranch, allBranches
        var id: Self { self }
    }

    private let repository: Repository

    private(set) var rows: [HistoryRow] = []
    /// Widest graph so far; the graph column uses it so subjects line up.
    private(set) var maxLaneCount = 1
    private(set) var isLoading = false
    private(set) var canLoadMore = false
    /// The revision being shown (`HEAD` or a full ref name).
    private(set) var revision = "HEAD"
    /// Only applies to `HEAD`: show just the current branch, or every branch with the graph.
    var scope: Scope = .currentBranch
    private(set) var loadErrorMessage: String?

    var selectedCommitID: Commit.ID?
    private(set) var detail: DetailState = .none
    var selectedFileID: FileChange.ID?
    private(set) var fileDiff: DiffState = .none

    @ObservationIgnored private var layoutState = CommitGraphLayout()
    @ObservationIgnored private var pageTask: Task<Void, Never>?
    private static let pageSize = 300

    init(repository: Repository) {
        self.repository = repository
    }

    isolated deinit { pageTask?.cancel() }

    var isShowingHead: Bool { revision == "HEAD" }

    func commit(withID id: Commit.ID) -> Commit? {
        rows.first { $0.id == id }?.commit
    }

    private var revisions: [String] {
        isShowingHead && scope == .allBranches ? Repository.allBranchesRevisions : [revision]
    }

    // MARK: Commit list

    /// Called from `.task(id:)` with the revision and scope.
    func show(revision: String) async {
        let isNewRevision = revision != self.revision || rows.isEmpty
        if revision != self.revision {
            self.revision = revision
            rows = []
            selectedCommitID = nil
        }
        await reload()
        // Opening a history shows its latest commit instead of an empty detail pane.
        if isNewRevision, selectedCommitID == nil { selectedCommitID = rows.first?.id }
    }

    /// Reloads the first page, keeping the selection if the commit is still there.
    func reload() async {
        pageTask?.cancel()
        pageTask = nil
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await repository.log(revisions: revisions, skip: 0, limit: Self.pageSize)
            let layout = await CommitGraphLayout.layout(page, continuing: CommitGraphLayout())
            let newRows = zip(page, layout.rows).map { HistoryRow(commit: $0, graph: $1) }
            if newRows != rows { rows = newRows }
            layoutState = layout.state
            maxLaneCount = max(1, layout.rows.map(\.laneCount).max() ?? 1)
            canLoadMore = page.count == Self.pageSize
            loadErrorMessage = nil
            if let selected = selectedCommitID, !newRows.contains(where: { $0.id == selected }) {
                selectedCommitID = nil
            }
        } catch is CancellationError {
        } catch let error as GitError where error.message.contains("does not have any commits yet") {
            rows = []
            canLoadMore = false
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    /// Infinite scrolling: the last row asks for the next page.
    func rowAppeared(_ row: HistoryRow) {
        guard canLoadMore, pageTask == nil, row.id == rows.last?.id else { return }
        let skip = rows.count
        let revisions = revisions
        let state = layoutState
        pageTask = Task(name: "Load more commits") {
            defer { pageTask = nil }
            do {
                let page = try await repository.log(revisions: revisions, skip: skip, limit: Self.pageSize)
                let layout = await CommitGraphLayout.layout(page, continuing: state)
                guard revisions == self.revisions, rows.count == skip else { return }
                rows.append(contentsOf: zip(page, layout.rows).map { HistoryRow(commit: $0, graph: $1) })
                layoutState = layout.state
                maxLaneCount = max(maxLaneCount, layout.rows.map(\.laneCount).max() ?? 1)
                canLoadMore = page.count == Self.pageSize
            } catch is CancellationError {
            } catch {
                loadErrorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Detail

    /// Called from `.task(id: selectedCommitID)`.
    func loadDetail() async {
        guard let id = selectedCommitID, let commit = commit(withID: id) else {
            detail = .none
            fileDiff = .none
            selectedFileID = nil
            return
        }
        detail = .loading
        do {
            let loaded = try await repository.commitDetail(sha: commit.sha)
            detail = .loaded(commit, loaded)
            selectedFileID = loaded.changedFiles.first?.id
        } catch is CancellationError {
        } catch {
            detail = .failed(error.localizedDescription)
        }
    }

    /// Called from `.task(id: selectedFileID)`.
    func loadFileDiff() async {
        guard case .loaded(let commit, let commitDetail) = detail,
              let id = selectedFileID,
              let file = commitDetail.changedFiles.first(where: { $0.id == id }) else {
            fileDiff = .none
            return
        }
        fileDiff = .loading(file)
        do {
            fileDiff = .loaded(try await repository.diff(forCommit: commit.sha, file: file), file)
        } catch is CancellationError {
        } catch {
            fileDiff = .failed(file, error.localizedDescription)
        }
    }
}
