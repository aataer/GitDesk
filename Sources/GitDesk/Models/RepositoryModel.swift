import AppKit
import GitCore
import Observation

/// State and actions for one repository window. MainActor (module default isolation).
@Observable
final class RepositoryModel {
    let repository: Repository
    let console = ConsoleModel()
    let history: HistoryModel
    let stashDetail: StashDetailModel
    @ObservationIgnored let commandRecords: AsyncStream<GitCommandRecord>

    // MARK: Repository state

    private(set) var status: RepositoryStatus = .empty
    private(set) var localBranches: [Branch] = []
    private(set) var remoteBranches: [Branch] = []
    private(set) var remotes: [String] = []
    private(set) var stashes: [Stash] = []
    private(set) var tags: [Tag] = []
    private(set) var submodules: [Submodule] = []
    /// All worktrees of the repository, the main one first (just one unless the user added some).
    private(set) var worktrees: [Worktree] = []
    /// Set when origin is on GitHub, GitLab, Bitbucket or Azure DevOps.
    var pullRequests: PullRequestsModel?
    /// Bumped after every refresh; the diff pane reloads on it. Not only when `status` changes:
    /// editing a file that is already modified (or new) leaves `git status` exactly the same.
    private(set) var statusGeneration = 0
    /// A background refresh failed (shown as a banner, never as a modal alert).
    private(set) var refreshErrorMessage: String?

    // MARK: UI state

    var sidebarSelection: SidebarItem? = .changes
    /// A long-running remote operation ("Pushing…"); the toolbar shows it with a cancel button.
    private(set) var activeOperation: String?
    /// Latest progress of `activeOperation` ("Receiving objects 45%").
    private(set) var operationProgress: GitProgress?
    var presentedError: UserFacingError?
    var newBranchRequest: NewBranchRequest?
    var branchPendingDeletion: Branch?
    var changesPendingDiscard: [FileChange]?
    var hunkPendingDiscard: DiffHunk?
    /// Asked before rebasing, because it rewrites the current branch's commits.
    var branchPendingRebase: Branch?
    /// A branch dropped onto the current branch: merge or rebase?
    var branchPendingCombine: Branch?
    var isConfirmingAbort = false
    var isPresentingStashSheet = false
    var stashPendingDrop: Stash?
    var tagRequest: NewTagRequest?
    /// Open "Edit History" (interactive rebase) sheet.
    var rebasePlan: InteractiveRebasePlan?
    var isPresentingNewPullRequest = false
    var tagPendingDeletion: Tag?
    var worktreePendingRemoval: Worktree?
    /// The last undoable action, shown in a toast with an Undo button.
    var undoToast: UndoEntry?
    /// The window's undo manager, so ⌘Z (Edit ▸ Undo) works for git actions.
    @ObservationIgnored weak var undoManager: UndoManager?
    /// Choices made in the conflict editor for the selected file, by conflict block id.
    private(set) var conflictChoices: [Int: ConflictResolution] = [:]

    // Changes screen
    var selectedChangeIDs: Set<FileChange.ID> = []
    private(set) var selectedDiff: DiffState = .none
    /// `+`/`-` lines picked in the diff (gutter click). Hunk actions then apply to just these lines.
    private(set) var selectedDiffLineIDs: Set<Int> = []
    var commitSummary = ""
    var commitDescription = ""
    /// An AI suggestion for the commit message is being written.
    var isSuggestingMessage = false
    /// Shown under the message after a suggestion (e.g. "based on 3 of 12 files").
    var suggestionNote: String?
    /// Asked once before staged changes are first sent to Anthropic.
    var isConfirmingAIUpload = false
    @ObservationIgnored var suggestionTask: Task<Void, Never>?
    var isAmending = false {
        didSet { if isAmending, !oldValue { prefillAmendMessage() } }
    }

    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var pendingChange: RepositoryChange = []
    @ObservationIgnored private var remoteTask: Task<Void, Never>?
    @ObservationIgnored private var hasAutoSelectedChange = false
    @ObservationIgnored private var lineSelectionAnchor: Int?

    // MARK: Lifecycle

    private init(repository: Repository, commandRecords: AsyncStream<GitCommandRecord>) {
        self.repository = repository
        self.commandRecords = commandRecords
        self.history = HistoryModel(repository: repository)
        self.stashDetail = StashDetailModel(repository: repository)
    }

    static func open(at url: URL) async throws -> RepositoryModel {
        let (records, continuation) = AsyncStream.makeStream(
            of: GitCommandRecord.self, bufferingPolicy: .bufferingNewest(200))
        let repository = try await Repository.open(at: url, observer: { continuation.yield($0) })
        // Before running anything that could execute the repository's own programs, make sure the
        // user agreed to them (rev-parse and `config --list` above/below only read files).
        let report = try await RepositoryTrust.report(for: repository)
        guard TrustStore.isTrusted(report, at: repository.rootURL) else {
            throw RepositoryTrustRequired(rootURL: repository.rootURL, report: report)
        }
        let model = RepositoryModel(repository: repository, commandRecords: records)
        await model.refresh(reloadHistory: false)
        // `refresh` swallows cancellation; a cancelled open must not hand back a half-loaded model.
        try Task.checkCancellation()
        Log.repository.info("Opened repository at \(repository.rootURL.path(percentEncoded: false), privacy: .private)")
        return model
    }

    isolated deinit {
        refreshTask?.cancel()
        remoteTask?.cancel()
    }

    // MARK: Derived values (cheap; no collection scans)

    var name: String { repository.name }

    var currentBranchName: String {
        status.branch.headName ?? String(localized: "Detached HEAD")
    }

    var currentBranch: Branch? { localBranches.first(where: \.isCurrent) }

    /// Branch has an upstream to pull from / push to.
    var hasUpstream: Bool { status.branch.upstream != nil }

    var isBusy: Bool { activeOperation != nil }

    var hasConflicts: Bool { !status.conflicted.isEmpty }

    var canCommit: Bool {
        !isBusy && !hasConflicts
            && !commitSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!status.staged.isEmpty || isAmending)
    }

    // Bool views of the optional "pending" values, for alert / dialog `isPresented:` bindings.

    var isShowingError: Bool {
        get { presentedError != nil }
        set { if !newValue { presentedError = nil } }
    }

    var isConfirmingBranchDeletion: Bool {
        get { branchPendingDeletion != nil }
        set { if !newValue { branchPendingDeletion = nil } }
    }

    var isConfirmingDiscard: Bool {
        get { changesPendingDiscard != nil }
        set { if !newValue { changesPendingDiscard = nil } }
    }

    var isConfirmingRebase: Bool {
        get { branchPendingRebase != nil }
        set { if !newValue { branchPendingRebase = nil } }
    }

    var isChoosingCombine: Bool {
        get { branchPendingCombine != nil }
        set { if !newValue { branchPendingCombine = nil } }
    }

    var isConfirmingStashDrop: Bool {
        get { stashPendingDrop != nil }
        set { if !newValue { stashPendingDrop = nil } }
    }

    var isConfirmingTagDeletion: Bool {
        get { tagPendingDeletion != nil }
        set { if !newValue { tagPendingDeletion = nil } }
    }

    var isConfirmingWorktreeRemoval: Bool {
        get { worktreePendingRemoval != nil }
        set { if !newValue { worktreePendingRemoval = nil } }
    }

    var isConfirmingHunkDiscard: Bool {
        get { hunkPendingDiscard != nil }
        set { if !newValue { hunkPendingDiscard = nil } }
    }

    // MARK: Refreshing

    /// Watches the file system for the lifetime of the calling task (the window's `.task`).
    func watchFileSystem() async {
        let changes = RepositoryWatcher.changes(
            rootURL: repository.rootURL, gitDirectoryURL: repository.gitDirectoryURL,
            commonDirectoryURL: repository.commonDirectoryURL)
        for await change in changes {
            noteChange(change)
        }
    }

    /// Coalesces bursts of file events (saving a file, `git checkout`…) into one refresh.
    private func noteChange(_ change: RepositoryChange) {
        pendingChange.formUnion(change)
        refreshTask?.cancel()
        refreshTask = Task(name: "Debounced refresh") {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            let change = pendingChange
            await refresh(reloadHistory: change.contains(.refs), includeRefs: change.contains(.refs))
            if !Task.isCancelled { pendingChange.subtract(change) }
        }
    }

    func refreshNow() {
        refreshTask?.cancel()
        refreshTask = Task(name: "Manual refresh") { await refresh(reloadHistory: true) }
    }

    /// - Parameter includeRefs: also reload branches, remotes, stashes and tags. Plain file edits
    ///   don't need that, so the file watcher skips it unless refs changed.
    func refresh(reloadHistory: Bool, includeRefs: Bool = true) async {
        do {
            async let newStatus = repository.status()
            if includeRefs {
                async let branches = repository.branches()
                async let remoteNames = repository.remotes()
                async let stashList = repository.stashes()
                async let tagList = repository.tags()
                // Secondary lists: a problem with them must not hide the main state.
                async let submoduleList = try? repository.submodules()
                async let worktreeList = try? repository.worktrees()
                let (allBranches, remotes, stashes, tags) = try await (branches, remoteNames, stashList, tagList)
                let (submodules, worktrees) = await (submoduleList ?? [], worktreeList ?? [])
                if submodules != self.submodules { self.submodules = submodules }
                if worktrees != self.worktrees { self.worktrees = worktrees }
                let local = allBranches.filter { $0.kind == .local }
                let remote = allBranches.filter { $0.kind == .remote }
                if local != localBranches { localBranches = local }
                if remote != remoteBranches { remoteBranches = remote }
                if remotes != self.remotes { self.remotes = remotes }
                if stashes != self.stashes { self.stashes = stashes }
                if tags != self.tags { self.tags = tags }
                await refreshHosting()
            }
            apply(try await newStatus)
            statusGeneration += 1
            refreshErrorMessage = nil

            if reloadHistory { await history.reload() }
        } catch is CancellationError {
            // A newer refresh replaced this one.
        } catch {
            Log.repository.error("Refresh failed: \(error.localizedDescription, privacy: .private)")
            refreshErrorMessage = error.localizedDescription
        }
    }

    private func apply(_ newStatus: RepositoryStatus) {
        guard newStatus != status else { return }
        status = newStatus

        // Keep the selection meaningful: a file that moved between Staged and Changes stays selected.
        let all = newStatus.staged + newStatus.unstaged + newStatus.conflicted
        let validIDs = Set(all.map(\.id))
        var selection = selectedChangeIDs.filter(validIDs.contains)
        if selection.isEmpty, let previous = selectedChangeIDs.first,
           let path = previous.split(separator: ":", maxSplits: 1).last,
           let moved = all.first(where: { $0.path == path }) {
            selection = [moved.id]
        }
        // On first load, show something useful instead of an empty diff pane.
        if !hasAutoSelectedChange, selection.isEmpty, let first = all.first {
            selection = [first.id]
        }
        hasAutoSelectedChange = true
        if selection != selectedChangeIDs { selectedChangeIDs = selection }
    }

    // MARK: Changes: selection & diff

    func changes(for ids: Set<FileChange.ID>) -> [FileChange] {
        (status.conflicted + status.staged + status.unstaged).filter { ids.contains($0.id) }
    }

    /// Called from the diff pane's `.task(id:)`, which cancels a previous load.
    func loadSelectedDiff() async {
        guard selectedChangeIDs.count == 1,
              let change = changes(for: selectedChangeIDs).first else {
            selectedDiff = .none
            return
        }
        // Keep showing the old diff of the same file while reloading, to avoid flicker.
        if selectedDiff.change?.id != change.id {
            selectedDiff = .loading(change)
            clearLineSelection()
        }
        if change.area == .conflicted {
            await loadConflict(change)
            return
        }
        do {
            let diff = try await repository.diff(for: change)
            if case .loaded(let old, _) = selectedDiff, old != diff { clearLineSelection() }
            selectedDiff = .loaded(diff, change)
        } catch is CancellationError {
        } catch {
            selectedDiff = .failed(change, error.localizedDescription)
        }
    }

    // MARK: Changes: staging

    func toggleStage(_ changes: [FileChange]) {
        let toUnstage = changes.filter { $0.area == .staged }.map(\.path)
        let toStage = changes.filter { $0.area != .staged }.map(\.path)
        run(.stage) {
            try await self.repository.unstage(paths: toUnstage)
            try await self.repository.stage(paths: toStage)
        }
    }

    func stageAll() {
        run(.stage) { try await self.repository.stageAll() }
    }

    func unstageAll() {
        run(.stage) { try await self.repository.unstageAll() }
    }

    // MARK: Conflicts

    private func loadConflict(_ change: FileChange) async {
        do {
            let data = try await repository.readWorkingFile(change.path)
            guard let text = String(data: data, encoding: .utf8) else {
                selectedDiff = .conflict(nil, change)
                return
            }
            let document = ConflictParser.parse(text)
            if case .conflict(let old, let oldChange) = selectedDiff, old == document, oldChange.id == change.id {
                return // unchanged on disk: keep the user's choices
            }
            conflictChoices = [:]
            selectedDiff = .conflict(document, change)
        } catch is CancellationError {
        } catch {
            // Deleted on one side: only whole-file choices make sense.
            conflictChoices = [:]
            selectedDiff = .conflict(nil, change)
        }
    }

    func choose(_ resolution: ConflictResolution, for block: ConflictBlock) {
        conflictChoices[block.id] = resolution
    }

    /// Writes the file with the chosen side of every conflict and stages it.
    func saveConflictResolution() {
        guard case .conflict(let document?, let change) = selectedDiff,
              let resolved = document.resolved(with: conflictChoices) else { return }
        run(.resolveConflict) {
            try await self.repository.resolveConflict(path: change.path, content: Data(resolved.utf8))
        }
    }

    func resolveWholeFile(_ change: FileChange, takingOurs: Bool) {
        run(.resolveConflict) {
            try await self.repository.resolveConflict(path: change.path, takingOurs: takingOurs)
        }
    }

    /// For files fixed in an external editor.
    func markResolved(_ changes: [FileChange]) {
        run(.resolveConflict) {
            try await self.repository.markResolved(paths: changes.map(\.path))
        }
    }

    // MARK: Merge, rebase, cherry-pick, revert

    func merge(_ branch: Branch) {
        run(.merge, reloadHistory: true, undo: Self.undoMovingHead(String(localized: "Merge"),
                                                                    String(localized: "Merged “\(branch.name)”"))) {
            try await self.repository.merge(branch.name)
        }
    }

    func confirmRebase() {
        guard let branch = branchPendingRebase else { return }
        branchPendingRebase = nil
        run(.rebase, reloadHistory: true, undo: Self.undoMovingHead(String(localized: "Rebase"),
                                                                     String(localized: "Rebased onto “\(branch.name)”"))) {
            try await self.repository.rebase(onto: branch.name)
        }
    }

    func cherryPick(_ commit: Commit) {
        run(.cherryPick, reloadHistory: true, undo: Self.undoMovingHead(String(localized: "Cherry-pick"),
                                                                         String(localized: "Cherry-picked \(commit.shortSHA)"))) {
            try await self.repository.cherryPick(commit)
        }
    }

    func revert(_ commit: Commit) {
        run(.revert, reloadHistory: true, undo: Self.undoMovingHead(String(localized: "Revert"),
                                                                     String(localized: "Reverted \(commit.shortSHA)"))) {
            try await self.repository.revert(commit)
        }
    }

    func continueOperation() {
        guard let kind = status.operation?.kind else { return }
        run(.continueOperation, reloadHistory: true) { try await self.repository.continueOperation(kind) }
    }

    func confirmAbortOperation() {
        guard let kind = status.operation?.kind else { return }
        run(.abortOperation, reloadHistory: true) { try await self.repository.abortOperation(kind) }
    }

    func skipRebaseCommit() {
        run(.continueOperation, reloadHistory: true) { try await self.repository.skipRebaseCommit() }
    }

    // MARK: Changes: hunks and lines

    /// Click a line's gutter to select it; Shift-click selects the range from the last clicked line.
    func toggleLineSelection(_ line: DiffLine, in hunk: DiffHunk, extendingRange: Bool) {
        guard line.isChange else { return }
        if extendingRange, let anchor = lineSelectionAnchor,
           let anchorIndex = hunk.lines.firstIndex(where: { $0.id == anchor }),
           let lineIndex = hunk.lines.firstIndex(where: { $0.id == line.id }) {
            let range = min(anchorIndex, lineIndex)...max(anchorIndex, lineIndex)
            selectedDiffLineIDs.formUnion(hunk.lines[range].filter(\.isChange).map(\.id))
        } else if selectedDiffLineIDs.contains(line.id) {
            selectedDiffLineIDs.remove(line.id)
        } else {
            selectedDiffLineIDs.insert(line.id)
        }
        lineSelectionAnchor = line.id
    }

    func clearLineSelection() {
        if !selectedDiffLineIDs.isEmpty { selectedDiffLineIDs = [] }
        lineSelectionAnchor = nil
    }

    /// Selected lines of `hunk`, or nil when the action should apply to the whole hunk.
    private func selectedLines(in hunk: DiffHunk) -> Set<Int>? {
        let selected = selectedDiffLineIDs.intersection(hunk.lines.map(\.id))
        return selected.isEmpty ? nil : selected
    }

    func stage(_ hunk: DiffHunk, of diff: FileDiff) {
        let patch = selectedLines(in: hunk).map { diff.patch(for: hunk, selecting: $0, direction: .forward) }
            ?? diff.patch(for: hunk)
        guard let patch else { return }
        clearLineSelection()
        run(.stage) { try await self.repository.apply(patch: patch, target: .stage) }
    }

    func unstage(_ hunk: DiffHunk, of diff: FileDiff) {
        let patch = selectedLines(in: hunk).map { diff.patch(for: hunk, selecting: $0, direction: .reverse) }
            ?? diff.patch(for: hunk)
        guard let patch else { return }
        clearLineSelection()
        run(.stage) { try await self.repository.apply(patch: patch, target: .unstage) }
    }

    func confirmDiscardHunk(of diff: FileDiff) {
        guard let hunk = hunkPendingDiscard else { return }
        hunkPendingDiscard = nil
        let patch = selectedLines(in: hunk).map { diff.patch(for: hunk, selecting: $0, direction: .reverse) }
            ?? diff.patch(for: hunk)
        guard let patch else { return }
        clearLineSelection()
        run(.discard) { try await self.repository.apply(patch: patch, target: .discard) }
    }

    /// Tracked files are restored; new files go to the Trash so nothing is lost for good.
    func confirmDiscard() {
        guard let changes = changesPendingDiscard else { return }
        changesPendingDiscard = nil
        let untracked = changes.filter { $0.area == .untracked }.map(\.path)
        let tracked = changes.filter { $0.area == .unstaged }.map(\.path)
        run(.discard) {
            try await self.repository.discardChanges(paths: tracked)
            try await self.repository.trashUntracked(paths: untracked)
        }
    }

    func fileWindowTarget(for path: String) -> FileWindowTarget {
        FileWindowTarget(repositoryPath: repository.rootURL.normalizedDirectoryPath, filePath: path)
    }

    func fileURL(for change: FileChange) -> URL {
        repository.rootURL.appending(path: change.path)
    }

    // MARK: Commit

    @discardableResult
    func commit() -> Task<Void, Never>? {
        guard canCommit else { return nil }
        let summary = commitSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = commitDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = body.isEmpty ? summary : summary + "\n\n" + body
        let amend = isAmending
        return run(.commit, reloadHistory: true, undo: { before, after in
            guard let before else { return nil } // the first commit has nothing to go back to
            return UndoEntry(actionName: amend ? String(localized: "Amend") : String(localized: "Commit"),
                             message: amend ? String(localized: "Amended the last commit")
                                            : String(localized: "Committed “\(summary)”"),
                             expectedHead: after,
                             action: .resetSoft(to: before, restoreMessage: amend ? nil : message))
        }) {
            try await self.repository.commit(message: message, amend: amend)
            self.commitSummary = ""
            self.commitDescription = ""
            self.isAmending = false
            AccessibilityNotification.Announcement(String(localized: "Committed")).post()
        }
    }

    private func prefillAmendMessage() {
        guard commitSummary.isEmpty, commitDescription.isEmpty, status.branch.hasCommits else { return }
        Task(name: "Load last commit message") {
            do {
                let message = try await repository.lastCommitMessage()
                guard isAmending, commitSummary.isEmpty else { return }
                let parts = message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                commitSummary = parts.first.map(String.init) ?? ""
                commitDescription = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            } catch {
                Log.repository.error("Couldn't read last commit message: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    // MARK: Branches

    func switchTo(_ branch: Branch) {
        guard !branch.isCurrent else { return }
        let previous = status.branch.headName
        run(.switchBranch(branch), reloadHistory: true, undo: { _, _ in
            previous.map {
                UndoEntry(actionName: String(localized: "Switch Branch"),
                          message: String(localized: "Switched to “\(branch.nameWithoutRemote)”"),
                          expectedHead: nil, action: .switchBranch(name: $0))
            }
        }) {
            try await self.repository.switchTo(branch: branch)
        }
    }

    func createBranch(named name: String, from startPoint: String?, switchToIt: Bool) async -> Bool {
        let previous = status.branch.headName
        let created = await perform(.createBranch, reloadHistory: true) {
            try await self.repository.createBranch(named: name, from: startPoint, switchToIt: switchToIt)
        }
        if created {
            registerUndo(UndoEntry(actionName: String(localized: "New Branch"),
                                   message: String(localized: "Created branch “\(name)”"),
                                   expectedHead: nil,
                                   action: .deleteBranch(name: name, switchBackTo: switchToIt ? previous : nil)))
        }
        return created
    }

    func isValidBranchName(_ name: String) async -> Bool {
        await repository.isValidBranchName(name)
    }

    @discardableResult
    func confirmDeleteBranch() -> Task<Void, Never>? {
        guard let branch = branchPendingDeletion else { return nil }
        branchPendingDeletion = nil
        return run(.deleteBranch(branch.name), reloadHistory: true, undo: { _, _ in
            Self.undoDeletingBranch(branch.name, sha: branch.sha)
        }) {
            try await self.repository.deleteBranch(named: branch.name, force: false)
        }
    }

    func requestNewBranch(from startPoint: String? = nil, title: String? = nil) {
        newBranchRequest = NewBranchRequest(startPoint: startPoint, startPointTitle: title ?? currentBranchName)
    }

    // MARK: Remotes

    func fetch() {
        runRemote(String(localized: "Fetching…"), context: .fetch) { progress in
            try await self.repository.fetch(progress: progress)
        }
    }

    func pull(strategy: Repository.PullStrategy = .fastForwardOnly) {
        runRemote(String(localized: "Pulling…"), context: .pull,
                  undo: Self.undoMovingHead(String(localized: "Pull"), String(localized: "Pulled new commits"))) { progress in
            try await self.repository.pull(strategy: strategy, progress: progress)
        }
    }

    /// Pushes, or publishes the branch when it has no upstream yet.
    func push() {
        let publishTarget = hasUpstream ? nil : (remotes.contains("origin") ? "origin" : remotes.first)
        if !hasUpstream && publishTarget == nil {
            presentedError = UserFacingError(
                title: String(localized: "No remote to push to"),
                message: String(localized: "This repository has no remotes. Add one in Terminal with git remote add origin <url>."))
            return
        }
        runRemote(hasUpstream ? String(localized: "Pushing…") : String(localized: "Publishing…"), context: .push) { progress in
            try await self.repository.push(setUpstreamTo: publishTarget, progress: progress)
        }
    }

    func cancelRemoteOperation() {
        remoteTask?.cancel()
    }

    // MARK: Recovery

    func recover(with recovery: Recovery) {
        presentedError = nil
        switch recovery {
        case .pullWithRebase:
            pull(strategy: .rebase)
        case .pullWithMerge:
            pull(strategy: .merge)
        case .stashAndSwitch(let branch):
            run(.switchBranch(branch), reloadHistory: true) {
                try await self.repository.stash(message: "GitDesk: before switching to \(branch.name)")
                try await self.repository.switchTo(branch: branch)
            }
        case .forceDeleteBranch(let name):
            let sha = localBranches.first { $0.name == name }?.sha
            run(.deleteBranch(name), reloadHistory: true, undo: { _, _ in
                sha.map { Self.undoDeletingBranch(name, sha: $0) }
            }) {
                try await self.repository.deleteBranch(named: name, force: true)
            }
        case .forceRemoveWorktree(let worktree):
            removeWorktree(worktree, force: true)
        }
    }

    // MARK: Running operations

    /// Builds an undo entry from HEAD before and after a successful operation (nil = not undoable).
    typealias UndoBuilder = (_ headBefore: String?, _ headAfter: String?) -> UndoEntry?

    /// Entry point for button actions. Errors are presented, never dropped. Returns the task so
    /// tests (and callers that need to) can await completion.
    @discardableResult
    func run(_ context: OperationContext, reloadHistory: Bool = false, undo: UndoBuilder? = nil,
             _ operation: @escaping () async throws -> Void) -> Task<Void, Never> {
        Task(name: "Repository operation") {
            let before = undo == nil ? nil : await repository.resolve("HEAD")
            let succeeded = await perform(context, reloadHistory: reloadHistory, operation)
            if succeeded, let undo, let entry = undo(before, await repository.resolve("HEAD")) {
                registerUndo(entry)
            }
        }
    }

    /// Remote operations can take a while: they show progress and can be cancelled.
    typealias ProgressReporter = @Sendable (GitProgress) -> Void

    func runRemote(_ title: String, context: OperationContext, undo: UndoBuilder? = nil,
                           _ operation: @escaping (_ progress: @escaping ProgressReporter) async throws -> Void) {
        guard !isBusy else { return }
        activeOperation = title
        operationProgress = nil
        remoteTask = Task(name: title) {
            // Progress arrives on git's pipe thread; only the newest update matters.
            let (updates, continuation) = AsyncStream.makeStream(of: GitProgress.self,
                                                                 bufferingPolicy: .bufferingNewest(1))
            async let showProgress: Void = showOperationProgress(updates)
            let before = undo == nil ? nil : await repository.resolve("HEAD")
            let succeeded = await perform(context, reloadHistory: true) {
                try await operation { continuation.yield($0) }
            }
            continuation.finish()
            await showProgress
            operationProgress = nil
            if succeeded, let undo, let entry = undo(before, await repository.resolve("HEAD")) {
                registerUndo(entry)
            }
            activeOperation = nil
            remoteTask = nil
        }
    }

    private func showOperationProgress(_ updates: AsyncStream<GitProgress>) async {
        for await update in updates { operationProgress = update }
    }

    @discardableResult
    func perform(_ context: OperationContext, reloadHistory: Bool,
                         _ operation: () async throws -> Void) async -> Bool {
        do {
            try await operation()
            await refresh(reloadHistory: reloadHistory)
            return true
        } catch is CancellationError {
            await refresh(reloadHistory: reloadHistory)
            return false
        } catch let error as GitError where GitFailure(error) == .mergeConflict {
            // Not an error from the user's point of view: show the conflicts and how to finish.
            await refresh(reloadHistory: reloadHistory)
            sidebarSelection = .changes
            selectedChangeIDs = status.conflicted.first.map { [$0.id] } ?? []
            AccessibilityNotification.Announcement(String(localized: "There are conflicts to resolve")).post()
            return false
        } catch {
            Log.repository.error("Operation failed: \(error.localizedDescription, privacy: .private)")
            presentedError = UserFacingError(error, context: context)
            await refresh(reloadHistory: reloadHistory)
            return false
        }
    }
}
