import Foundation
import GitCore

extension RepositoryModel {
    var aiProvider: AIProvider { AIProvider.current }

    var canSuggestMessage: Bool {
        aiProvider != .off && !status.staged.isEmpty && !isSuggestingMessage
    }

    /// Writes a suggested message into the composer. Runs only when the user asks; with Claude the
    /// user first confirms (once) that staged changes go to Anthropic.
    func suggestCommitMessage(confirmed: Bool = false) {
        let provider = aiProvider
        if provider == .claude, !confirmed, !UserDefaults.standard.bool(forKey: AIProvider.claudeUploadConfirmedKey) {
            isConfirmingAIUpload = true
            return
        }
        suggestionTask?.cancel()
        isSuggestingMessage = true
        suggestionNote = nil
        suggestionTask = Task(name: "Suggest commit message") {
            defer { isSuggestingMessage = false }
            do {
                let suggestion = try await CommitMessageSuggester.suggest(using: provider, repository: repository)
                try Task.checkCancellation()
                commitSummary = suggestion.summary
                commitDescription = suggestion.description
                suggestionNote = suggestion.note
            } catch is CancellationError {
            } catch {
                presentedError = UserFacingError(title: String(localized: "Couldn't suggest a message"),
                                                 message: error.localizedDescription)
            }
        }
    }

    func confirmAIUpload(remember: Bool) {
        if remember { UserDefaults.standard.set(true, forKey: AIProvider.claudeUploadConfirmedKey) }
        suggestCommitMessage(confirmed: true)
    }

    func cancelSuggestion() {
        suggestionTask?.cancel()
        isSuggestingMessage = false
    }
}
