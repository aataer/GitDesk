import Foundation
import GitCore
import Observation

/// Blame and history of one file, for its own window.
@Observable
final class FileInspectorModel {
    enum Mode: String, CaseIterable, Identifiable {
        case blame, history
        var id: Self { self }
    }

    enum BlameState: Equatable {
        case loading
        case loaded(BlameResult)
        case failed(String)
    }

    let target: FileWindowTarget
    var mode: Mode = .blame

    private(set) var repository: Repository?
    private(set) var openError: String?

    /// Blame of `blamePath` at `blameRevision` (nil = working copy).
    private(set) var blameRevision: String?
    private(set) var blamePath: String
    private(set) var blame: BlameState = .loading

    private(set) var history: [Commit] = []
    var selectedCommitID: Commit.ID?
    private(set) var commitDiff: DiffState = .none

    init(target: FileWindowTarget) {
        self.target = target
        self.blamePath = target.filePath
    }

    var fileName: String { (target.filePath as NSString).lastPathComponent }

    func open() async {
        do {
            let opened = try await Repository.open(at: URL(filePath: target.repositoryPath, directoryHint: .isDirectory))
            let report = try await RepositoryTrust.report(for: opened)
            guard TrustStore.isTrusted(report, at: opened.rootURL) else {
                openError = String(localized: "Open this repository in GitDesk first and review its settings.")
                return
            }
            repository = opened
        } catch is CancellationError {
        } catch {
            openError = error.localizedDescription
        }
    }

    // MARK: Blame

    /// Called from `.task(id:)` with the revision and path.
    func loadBlame() async {
        guard let repository else { return }
        blame = .loading
        do {
            blame = .loaded(try await repository.blame(path: blamePath, at: blameRevision))
        } catch is CancellationError {
        } catch {
            blame = .failed(error.localizedDescription)
        }
    }

    /// "Blame before this change": go to the version just before `commit` touched these lines.
    func blameBefore(_ commit: BlameCommit) {
        guard let previous = commit.previousSHA else { return }
        blameRevision = previous
        blamePath = commit.previousPath ?? blamePath
    }

    func blameWorkingCopy() {
        blameRevision = nil
        blamePath = target.filePath
    }

    // MARK: History

    func loadHistory() async {
        guard let repository else { return }
        do {
            history = try await repository.fileHistory(path: target.filePath)
            if selectedCommitID == nil { selectedCommitID = history.first?.id }
        } catch is CancellationError {
        } catch {
            commitDiff = .failed(FileChange(path: target.filePath, kind: .modified, area: .staged),
                                 error.localizedDescription)
        }
    }

    func loadCommitDiff() async {
        guard let repository, let id = selectedCommitID else {
            commitDiff = .none
            return
        }
        let file = FileChange(path: target.filePath, kind: .modified, area: .staged)
        commitDiff = .loading(file)
        do {
            // With --follow the file may have had another name in older commits; let git find it.
            var diff = try await repository.diff(forCommit: id, path: target.filePath)
            if diff.isEmpty, let commit = history.first(where: { $0.id == id }) {
                let files = try await repository.commitDetail(sha: commit.sha).changedFiles
                if let renamed = files.first(where: { $0.path == target.filePath || $0.originalPath == target.filePath })
                    ?? files.first(where: { ($0.path as NSString).lastPathComponent == fileName }) {
                    diff = try await repository.diff(forCommit: id, file: renamed)
                }
            }
            commitDiff = .loaded(diff, file)
        } catch is CancellationError {
        } catch {
            commitDiff = .failed(file, error.localizedDescription)
        }
    }
}
