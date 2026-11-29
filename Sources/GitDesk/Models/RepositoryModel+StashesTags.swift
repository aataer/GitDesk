import GitCore

// MARK: Stashes

extension RepositoryModel {
    var selectedStash: Stash? {
        guard case .stash(let sha) = sidebarSelection else { return nil }
        return stashes.first { $0.sha == sha }
    }

    /// Puts all local changes aside so the working tree is clean.
    func stashChanges(message: String, includeUntracked: Bool) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        run(.stash) {
            try await self.repository.stash(message: text.isEmpty ? String(localized: "Work in progress") : text,
                                            includeUntracked: includeUntracked)
        }
    }

    func applyStash(_ stash: Stash, pop: Bool) {
        run(.stash) {
            try await self.repository.applyStash(stash, pop: pop)
            if pop, case .stash(stash.sha) = self.sidebarSelection { self.sidebarSelection = .changes }
        }
    }

    @discardableResult
    func confirmDropStash() -> Task<Void, Never>? {
        guard let stash = stashPendingDrop else { return nil }
        stashPendingDrop = nil
        return run(.stash, undo: { _, _ in
            UndoEntry(actionName: String(localized: "Delete Stash"),
                      message: String(localized: "Deleted stash “\(stash.title)”"),
                      expectedHead: nil, action: .restoreStash(sha: stash.sha, message: stash.message))
        }) {
            try await self.repository.dropStash(stash)
            if case .stash(stash.sha) = self.sidebarSelection { self.sidebarSelection = .changes }
        }
    }
}

// MARK: Tags

extension RepositoryModel {
    func requestNewTag(at commit: Commit) {
        tagRequest = NewTagRequest(commitSHA: commit.sha, commitTitle: "\(commit.shortSHA) \(commit.subject)")
    }

    func isValidTagName(_ name: String) async -> Bool {
        await repository.isValidTagName(name)
    }

    func createTag(named name: String, at sha: String, message: String?, pushTo remote: String?) async -> Bool {
        let created = await perform(.tag, reloadHistory: true) {
            try await self.repository.createTag(named: name, at: sha, message: message)
        }
        guard created else { return false }
        registerUndo(UndoEntry(actionName: String(localized: "New Tag"),
                               message: String(localized: "Created tag “\(name)”"),
                               expectedHead: nil, action: .deleteTag(name: name)))
        if let remote {
            pushTag(named: name, to: remote)
        }
        return true
    }

    func pushTag(named name: String, to remote: String) {
        run(.push) { try await self.repository.pushTag(named: name, to: remote) }
    }

    func confirmDeleteTag() {
        guard let tag = tagPendingDeletion else { return }
        tagPendingDeletion = nil
        run(.tag, reloadHistory: true, undo: { _, _ in
            UndoEntry(actionName: String(localized: "Delete Tag"),
                      message: String(localized: "Deleted tag “\(tag.name)”"),
                      expectedHead: nil,
                      action: .restoreTag(name: tag.name, sha: tag.commitSHA,
                                          message: tag.isAnnotated ? tag.subject : nil))
        }) {
            try await self.repository.deleteTag(named: tag.name)
            if case .tag(tag.name) = self.sidebarSelection { self.sidebarSelection = .history }
        }
    }

    /// The remote to push tags to by default.
    var defaultRemote: String? { remotes.contains("origin") ? "origin" : remotes.first }
}
