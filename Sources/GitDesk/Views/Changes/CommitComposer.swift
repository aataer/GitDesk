import SwiftUI

/// Commit message + commit button, under the file list.
struct CommitComposer: View {
    @Bindable var model: RepositoryModel
    @FocusState private var focusedField: Field?

    private enum Field { case summary, description }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Summary (required)", text: $model.commitSummary)
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: .summary)
                .onSubmit { focusedField = .description }

            TextField("Description", text: $model.commitDescription, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...8)
                .focused($focusedField, equals: .description)

            if let note = model.suggestionNote {
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Toggle("Amend last commit", isOn: $model.isAmending)
                    .toggleStyle(.checkbox)
                    .disabled(!model.status.branch.hasCommits)
                    .help("Replace the last commit with these changes and this message")
                Spacer()
                SummaryLengthHint(length: model.commitSummary.count)
                SuggestMessageButton(model: model)
            }

            Button(action: { model.commit() }) {
                CommitButtonTitle(model: model)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canCommit)
            .help("Commit (⌘↩)")

            CommitHint(model: model)
        }
        .padding(12)
        .confirmationDialog("Send your staged changes to Anthropic?", isPresented: $model.isConfirmingAIUpload,
                            titleVisibility: .visible) {
            Button("Send and Suggest") { model.confirmAIUpload(remember: false) }
            Button("Always Send for Suggestions") { model.confirmAIUpload(remember: true) }
        } message: {
            Text("To write a suggestion, GitDesk sends the staged diff and your recent commit titles to Anthropic's API with your key. Don't use this for code you may not share. You can switch to on-device suggestions in Settings ▸ AI.")
        }
    }
}

/// ✨ Fills the summary and description from the staged changes (only when the user clicks).
private struct SuggestMessageButton: View {
    let model: RepositoryModel
    /// Observed so the button appears / disappears as soon as the setting changes.
    @AppStorage(AIProvider.defaultsKey) private var providerSetting: String?

    var body: some View {
        if model.aiProvider != .off {
            if model.isSuggestingMessage {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.small)
                    Button("Stop", action: model.cancelSuggestion)
                        .buttonStyle(.borderless)
                }
            } else {
                Button("Suggest Message", systemImage: "sparkles") { model.suggestCommitMessage() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(!model.canSuggestMessage)
                    .help(model.aiProvider == .claude
                          ? "Suggest a message for the staged changes with Claude (sends them to Anthropic)"
                          : "Suggest a message for the staged changes (on this Mac)")
            }
        }
    }
}

private struct CommitButtonTitle: View {
    let model: RepositoryModel

    var body: some View {
        if model.isAmending {
            Text("Amend Last Commit")
        } else if model.status.staged.isEmpty {
            Text("Commit to \(model.currentBranchName)")
                .lineLimit(1)
                .truncationMode(.middle)
        } else {
            Text("Commit ^[\(model.status.staged.count) file](inflect: true) to \(model.currentBranchName)")
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// Git convention: summaries up to ~50 characters read best in logs.
private struct SummaryLengthHint: View {
    let length: Int

    var body: some View {
        Text(verbatim: "\(length)/72")
            .font(.caption.monospacedDigit())
            .foregroundStyle(length > 72 ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary))
            .opacity(length > 50 ? 1 : 0)
            .help("Short summaries (50 characters or less) are easiest to read in history")
            .accessibilityHidden(length <= 50)
    }
}

/// Explains, in words, why the commit button is disabled.
private struct CommitHint: View {
    let model: RepositoryModel

    var body: some View {
        if model.hasConflicts {
            Label("Resolve the conflicts, then stage those files.", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
        } else if model.status.staged.isEmpty && !model.isAmending && !model.status.unstaged.isEmpty {
            HStack(spacing: 4) {
                Label("Stage the files you want to commit.", systemImage: "info.circle")
                Button("Stage All", action: model.stageAll)
                    .buttonStyle(.link)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if !model.status.staged.isEmpty && model.commitSummary.trimmingCharacters(in: .whitespaces).isEmpty {
            Label("Write a short summary of what you changed.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
