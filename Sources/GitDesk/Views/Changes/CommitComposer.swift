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

            HStack {
                Toggle("Amend last commit", isOn: $model.isAmending)
                    .toggleStyle(.checkbox)
                    .disabled(!model.status.branch.hasCommits)
                    .help("Replace the last commit with these changes and this message")
                Spacer()
                SummaryLengthHint(length: model.commitSummary.count)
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
