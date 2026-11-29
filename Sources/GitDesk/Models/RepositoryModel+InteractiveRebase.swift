import GitCore

extension RepositoryModel {
    /// Loads the commits from `commit` up to HEAD and opens the "Edit History" sheet.
    func prepareInteractiveRebase(from commit: Commit) {
        Task(name: "Prepare interactive rebase") {
            do {
                guard await repository.isAncestor(commit.sha) else {
                    presentedError = UserFacingError(
                        title: String(localized: "This commit isn't on the current branch"),
                        message: String(localized: "Switch to the branch that contains it, then edit its history."))
                    return
                }
                let commits = try await repository.commitsForRebase(from: commit)
                if commits.contains(where: \.isMerge) {
                    presentedError = UserFacingError(InteractiveRebaseError.containsMerges, context: .rebase)
                    return
                }
                let unpushed = await repository.unpushedCommitSHAs()
                rebasePlan = InteractiveRebasePlan(steps: commits.map { RebaseStep(commit: $0) },
                                                   unpushedSHAs: hasUpstream ? unpushed : nil,
                                                   branchName: currentBranchName)
            } catch is CancellationError {
            } catch {
                presentedError = UserFacingError(error, context: .rebase)
            }
        }
    }

    @discardableResult
    func runInteractiveRebase(_ steps: [RebaseStep]) -> Task<Void, Never> {
        rebasePlan = nil
        let changed = steps.count { $0.action != .pick }
        return run(.rebase, reloadHistory: true,
                   undo: Self.undoMovingHead(String(localized: "Edit History"),
                                             String(inflecting: "Rewrote history (^[\(changed) change](inflect: true))"))) {
            try await self.repository.interactiveRebase(steps)
        }
    }
}
