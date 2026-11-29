import AppKit
import GitCore

// MARK: Submodules

extension RepositoryModel {
    func submoduleURL(_ submodule: Submodule) -> URL {
        repository.rootURL.appending(path: submodule.path, directoryHint: .isDirectory).canonicalDirectoryURL
    }

    /// Clones missing submodules and checks all of them out at the commits this repository records.
    func updateSubmodules(_ submodules: [Submodule] = []) {
        runRemote(String(localized: "Updating Submodules…"), context: .submodules) { _ in
            try await self.repository.updateSubmodules(paths: submodules.map(\.path))
        }
    }
}

// MARK: Worktrees

extension RepositoryModel {
    /// Branches checked out in another worktree; git refuses to check them out here too.
    var branchesInOtherWorktrees: Set<String> {
        Set(worktrees.filter { !isThisWorktree($0) }.compactMap(\.branch))
    }

    func isThisWorktree(_ worktree: Worktree) -> Bool {
        worktree.url.normalizedDirectoryPath == repository.rootURL.normalizedDirectoryPath
    }

    /// Asks where to put a new worktree for `branch`, creates it, and returns its folder.
    /// A remote branch gets a local branch of the same name that tracks it.
    func addWorktree(for branch: Branch) async -> URL? {
        let localName = branch.kind == .remote ? branch.nameWithoutRemote : branch.name
        let folderName = "\(repository.name)-\(localName.replacing("/", with: "-"))"
        guard let folder = SystemActions.chooseNewFolderLocation(
            message: String(localized: "Choose where to check out “\(localName)”. GitDesk creates a new folder there."),
            prompt: String(localized: "Create Worktree"),
            defaultName: folderName,
            directory: repository.rootURL.deletingLastPathComponent())
        else { return nil }

        let created = await perform(.worktree, reloadHistory: false) {
            if branch.kind == .remote {
                try await self.repository.addWorktree(at: folder, branch: localName, newBranch: true,
                                                      startPoint: branch.name)
            } else {
                try await self.repository.addWorktree(at: folder, branch: branch.name, newBranch: false)
            }
        }
        return created ? folder.canonicalDirectoryURL : nil
    }

    func confirmRemoveWorktree() {
        guard let worktree = worktreePendingRemoval else { return }
        worktreePendingRemoval = nil
        removeWorktree(worktree, force: false)
    }

    func removeWorktree(_ worktree: Worktree, force: Bool) {
        run(.removeWorktree(worktree)) {
            try await self.repository.removeWorktree(worktree, force: force)
            if case .worktree(worktree.path) = self.sidebarSelection { self.sidebarSelection = .changes }
        }
    }

    /// Forgets worktrees whose folder was deleted or moved.
    func pruneWorktrees() {
        run(.worktree) { try await self.repository.pruneWorktrees() }
    }
}
