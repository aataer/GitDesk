import GitCore
import SwiftUI

/// Shown above every screen while a merge / rebase / cherry-pick / revert is waiting:
/// what's going on, how many conflicts are left, and the buttons to finish or undo it.
struct OperationBanner: View {
    @Bindable var model: RepositoryModel

    var body: some View {
        if let operation = model.status.operation {
            let conflicts = model.status.conflicted.count
            HStack(spacing: 10) {
                Image(systemName: conflicts > 0 ? "exclamationmark.triangle.fill" : "arrow.triangle.merge")
                    .foregroundStyle(conflicts > 0 ? .orange : .accentColor)
                    .font(.title3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(for: operation)).font(.headline)
                    Text(conflicts > 0
                         ? String(inflecting: "^[\(conflicts) file](inflect: true) with conflicts. Resolve them in Changes, then continue.")
                         : String(localized: "All conflicts are resolved. Continue to finish."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if operation.kind == .rebase {
                    Button("Skip This Commit", action: model.skipRebaseCommit)
                        .help("Drop the commit that stopped the rebase and go on with the next one")
                }
                Button("Abort…", role: .destructive) { model.isConfirmingAbort = true }
                    .help("Go back to how things were before")
                Button("Continue", action: model.continueOperation)
                    .buttonStyle(.borderedProminent)
                    .disabled(conflicts > 0 || model.isBusy)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.orange.opacity(0.12))
            .overlay(alignment: .bottom) { Divider() }
            .confirmationDialog(abortTitle(for: operation), isPresented: $model.isConfirmingAbort,
                                titleVisibility: .visible) {
                Button("Abort", role: .destructive, action: model.confirmAbortOperation)
            } message: {
                Text("Your branch goes back to how it was before. Conflict resolutions you made are discarded.")
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func title(for operation: InProgressOperation) -> String {
        switch operation.kind {
        case .merge:
            operation.subject ?? String(localized: "Merge in progress")
        case .rebase:
            if let step = operation.step, let total = operation.totalSteps {
                String(localized: "Rebasing \(operation.subject ?? "branch") — commit \(step) of \(total)")
            } else {
                String(localized: "Rebasing \(operation.subject ?? "branch")")
            }
        case .cherryPick:
            String(localized: "Cherry-picking \(operation.subject ?? "a commit")")
        case .revert:
            String(localized: "Reverting \(operation.subject ?? "a commit")")
        }
    }

    private func abortTitle(for operation: InProgressOperation) -> String {
        switch operation.kind {
        case .merge: String(localized: "Abort the merge?")
        case .rebase: String(localized: "Abort the rebase?")
        case .cherryPick: String(localized: "Abort the cherry-pick?")
        case .revert: String(localized: "Abort the revert?")
        }
    }
}
